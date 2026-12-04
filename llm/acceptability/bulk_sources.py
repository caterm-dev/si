"""Bounded-memory selection from hash-verified existing dialogue snapshots."""

from collections import Counter
import heapq
from itertools import zip_longest
import json
from pathlib import Path
import re

from .build_pilot import evaluation_exclusions, read_rows, signature, verify
from .collect import checked, split_for
from .common import digest, file_digest, read_json


def source_inventory(repo, settings):
    repo = Path(repo)
    zh = repo / "corpus/chinese/prepared/raw-text-v2"
    en = repo / "corpus/english/prepared/dialogue-v1"
    chinese = read_json(zh / "lccc/manifest.json")
    english = read_json(en / "manifest.json")
    files = {zh / "lccc" / name: item["sha256"] for name, item in chinese["files"].items()}
    notices = {}
    for key in ("license_document", "dataset_card"):
        item = chinese["source"][key]
        path = zh / item["path"]
        files[path] = item["sha256"]
        notices["lccc-" + path.name] = path
    sources = {"lccc": {"origin": json.dumps(chinese["source"], sort_keys=True), "license": chinese["source"]["license"]}}
    selected = []
    for name in settings["english_sources"]:
        item = next(source for source in english["sources"] if source["id"] == name)
        if "train.jsonl" not in item["files"]:
            raise ValueError("Selected English source has no upstream train split")
        path = en / name / "train.jsonl"
        files[path] = item["files"]["train.jsonl"]["sha256"]
        selected.append((name, path))
        sources[name] = {"origin": json.dumps(item["source"], sort_keys=True), "license": item["source"]["license"]}
        for notice in item["source"]["documents"]:
            path = en / notice["path"]
            files[path] = notice["sha256"]
            notices[name + "-" + path.name] = path
    files[zh / "lccc/manifest.json"] = file_digest(zh / "lccc/manifest.json")
    files[en / "manifest.json"] = file_digest(en / "manifest.json")
    return zh, selected, files, notices, sources


def select(repo, settings, log):
    repo = Path(repo)
    zh, english, files, notices, sources = source_inventory(repo, settings)
    log("verify-source-files", files=len(files))
    for path, checksum in files.items():
        checked(path, checksum)
    snapshots = {path: (path.stat().st_size, path.stat().st_mtime_ns) for path in files}
    pilot = repo / settings["pilot"]
    verify(pilot, "si-acceptability-pilot-v1")
    pilot_rows = read_rows(pilot / "labeled.jsonl")
    blocked, eval_files = evaluation_exclusions(repo)
    blocked.update(signature(row["text"]) for row in pilot_rows)
    held_groups = {row["group"] for row in pilot_rows if row["split"] != "train"}
    # Include the complete old expansion queue's held-out source conversations,
    # even when their text has not been reviewed yet.
    pending_path = pilot / "pending.jsonl"
    for row in read_rows(pending_path):
        if row.get("split") in ("validation", "test") and row.get("group"):
            held_groups.add(row["group"])
    heaps = {"chinese": [], "english": []}
    limits = {"chinese": settings["chinese_originals"], "english": settings["english_originals"]}
    counters, per_group, seen = Counter(), Counter(), set()

    def add(bucket, source, group, origin, text):
        counters[source + "_utterances_scanned"] += 1
        if group in held_groups:
            counters["pilot_heldout_group_excluded"] += 1
            return
        if not isinstance(text, str) or len(text) < settings["min_characters"] or len(text.encode("utf-8")) > settings["max_utf8_bytes"]:
            counters["length_excluded"] += 1
            return
        if any(ord(char) < 32 for char in text) or re.search(r"https?://|www\.|[\w.+-]+@[\w.-]+\.[A-Za-z]+|\d{7,}", text):
            counters["control_contact_excluded"] += 1
            return
        han = bool(re.search(r"[\u3400-\u9fff]", text))
        ascii_word = bool(re.search(r"[A-Za-z]{2,}", text))
        if bucket == "chinese" and not han or bucket == "english" and not ascii_word:
            counters["language_excluded"] += 1
            return
        key = signature(text)
        if key in blocked:
            counters["heldout_text_excluded"] += 1
            return
        if per_group[group] >= settings["max_per_conversation"]:
            counters["conversation_cap_excluded"] += 1
            return
        text_hash = digest(key)
        if text_hash in seen:
            counters["duplicate_original_excluded"] += 1
            return
        seen.add(text_hash)
        per_group[group] += 1
        identifier = source + ":" + digest([origin, text])[:24]
        rank = int(digest([settings["seed"], identifier])[:16], 16)
        row = {"id": identifier, "group": group, "origin": origin, "source": source,
               "upstream_split": "train", "split": split_for(group), "context": "", "text": text,
               "language": "mixed" if han and ascii_word else "zh-Hans" if han else "en",
               "naturalness_label": None}
        heap = heaps[bucket]
        entry = (-rank, identifier, row)
        if len(heap) < limits[bucket]:
            heapq.heappush(heap, entry)
        elif rank < -heap[0][0]:
            heapq.heapreplace(heap, entry)

    with (zh / "lccc/documents.jsonl").open(encoding="utf-8") as docs, \
            (zh / "lccc/text.txt").open(encoding="utf-8") as texts:
        for index, pair in enumerate(zip_longest(docs, texts)):
            if index >= settings["chinese_scan_records"]:
                break
            metadata, text = pair
            if metadata is None or text is None:
                raise ValueError("LCCC metadata/text length mismatch")
            item = json.loads(metadata)
            if item["lines"] != 1 or item["first_line"] != index + 1:
                raise ValueError("Unsupported LCCC source span")
            add("chinese", "lccc", "lccc:" + item["origin"].split("/turn:", 1)[0], item["origin"], text.removesuffix("\n"))
            if (index + 1) % 100000 == 0:
                log("scan-chinese", records=index + 1, retained=len(heaps["chinese"]))
    for source, path in english:
        with path.open(encoding="utf-8") as stream:
            for line in stream:
                item = json.loads(line)
                if item["split"] != "train":
                    raise ValueError("Nontraining English record in selected train file")
                for turn in item["turns"]:
                    add("english", source, source + ":" + item["group"], item["origin"] + "/turn:" + turn["id"], turn["text"])
        log("scan-english", source=source, retained=len(heaps["english"]))
    rows = [entry[2] for bucket in ("chinese", "english") for entry in sorted(heaps[bucket], key=lambda entry: (-entry[0], entry[1]))]
    if any((path.stat().st_size, path.stat().st_mtime_ns) != snapshot for path, snapshot in snapshots.items()):
        raise ValueError("Source changed during sampling")
    input_files = {str(path.relative_to(repo)): checksum for path, checksum in files.items()}
    input_files.update(eval_files)
    for name in ("manifest.json", "labeled.jsonl", "pending.jsonl"):
        input_files[str((pilot / name).relative_to(repo))] = file_digest(pilot / name)
    return rows, counters, sources, notices, input_files, blocked, pilot_rows

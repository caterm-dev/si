"""Collect an unlabeled, source-verified review queue from existing local corpora."""

from collections import Counter
import json
from pathlib import Path
import re
import shutil
import tempfile

from .common import ROOT, digest, file_digest, read_json, write_json
from .data import normalized

REPO = ROOT.parent.parent


def checked(path, checksum):
    if file_digest(path) != checksum:
        raise ValueError(f"Source checksum mismatch: {path.name}")


def split_for(group):
    value = int(digest(["acceptability-pilot-v1", group])[:8], 16) % 100
    return "train" if value < 80 else "validation" if value < 90 else "test"


def write_jsonl(path, rows):
    with Path(path).open("w", encoding="utf-8") as stream:
        for row in rows:
            stream.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")


def collect(output, limit=500, scan_limit=10000, repo=REPO):
    output, repo = Path(output), Path(repo)
    if output.exists() or limit < 1 or scan_limit < limit:
        raise ValueError("Choose a fresh output, positive limit and scan-limit >= limit")
    chinese = repo / "corpus/chinese/prepared/raw-text-v2"
    english = repo / "corpus/english/prepared/dialogue-v1"
    zh_manifest = read_json(chinese / "lccc/manifest.json")
    en_manifest = read_json(english / "manifest.json")
    source = next(item for item in en_manifest["sources"] if item["id"] == "bst")
    paths = {chinese / "lccc" / name: item["sha256"] for name, item in zh_manifest["files"].items()}
    paths[english / "bst/train.jsonl"] = source["files"]["train.jsonl"]["sha256"]
    notices = {
        "lccc-LICENSE.txt": (chinese / "licenses/lccc-LICENSE.txt", zh_manifest["source"]["license_document"]["sha256"]),
        "lccc-DATASET_CARD.md": (chinese / "licenses/lccc-DATASET_CARD.md", zh_manifest["source"]["dataset_card"]["sha256"]),
    }
    for item in source["source"]["documents"]:
        notices["bst-" + Path(item["path"]).name] = (english / item["path"], item["sha256"])
    paths.update({path: checksum for path, checksum in notices.values()})
    for path, checksum in paths.items():
        checked(path, checksum)
    snapshots = {path: (path.stat().st_size, path.stat().st_mtime_ns) for path in paths}
    candidates = {"zh-Hans": [], "en": []}
    counts = Counter()

    def add(language, source_id, group, origin, text):
        counts[f"{language}_seen"] += 1
        if not 6 <= len(text) <= 80 or len(text.encode("utf-8")) > 120 or any(ord(c) < 32 for c in text):
            return
        if re.search(r"https?://|www\.|[\w.+-]+@[\w.-]+\.[A-Za-z]+|\d{7,}", text):
            return
        if language == "zh-Hans" and not re.search(r"[\u3400-\u9fff]", text):
            return
        row = {"id": source_id + ":" + digest([origin, text])[:20], "group": group,
               "split": split_for(group), "language": language, "source": source_id,
               "origin": origin, "context": "", "text": text, "label": None,
               "upstream_split": "train", "review_status": "unreviewed"}
        candidates[language].append(row)

    with (chinese / "lccc/documents.jsonl").open(encoding="utf-8") as metadata, \
            (chinese / "lccc/text.txt").open(encoding="utf-8") as text:
        for number, (record, line) in enumerate(zip(metadata, text)):
            if number >= scan_limit:
                break
            item = json.loads(record)
            if item["lines"] != 1 or item["first_line"] != number + 1:
                raise ValueError("Unsupported LCCC line mapping")
            group = "lccc:" + item["origin"].split("/turn:", 1)[0]
            add("zh-Hans", "lccc", group, item["origin"], line.removesuffix("\n"))
    with (english / "bst/train.jsonl").open(encoding="utf-8") as stream:
        for number, line in enumerate(stream):
            if number >= scan_limit:
                break
            item = json.loads(line)
            for turn in item["turns"]:
                add("en", "bst", "bst:" + item["group"], item["origin"] + "/turn:" + turn["id"], turn["text"])
    selected = []
    for language, rows in candidates.items():
        seen_text, seen_group = set(), set()
        for row in sorted(rows, key=lambda row: digest(["queue-v1", row["id"]])):
            identity = normalized(row["text"])
            if identity in seen_text or row["group"] in seen_group:
                continue
            seen_text.add(identity)
            seen_group.add(row["group"])
            selected.append(row)
            if len(seen_group) == limit:
                break
        counts[f"{language}_selected"] = len(seen_group)
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        write_jsonl(staging / "pending.jsonl", selected)
        (staging / "attribution").mkdir()
        for name, (path, _) in notices.items():
            shutil.copyfile(path, staging / "attribution" / name)
        provenance = {"sources": {
            "lccc": {"origin": zh_manifest["source"], "license": "MIT"},
            "bst": {"origin": source["source"], "license": "CC-BY-4.0"}},
            "scope": "Local unlabeled review queue; no acceptability labels inferred from corpus membership"}
        write_json(staging / "provenance.json", provenance)
        files = {str(path.relative_to(staging)): file_digest(path) for path in staging.rglob("*") if path.is_file()}
        manifest = {"format": "si-acceptability-review-queue-v1", "files": files, "counts": dict(counts),
                    "input_files": {str(path.relative_to(repo)): checksum for path, checksum in paths.items()},
                    "scan_limit": scan_limit, "limit_per_language": limit,
                    "code_sha256": file_digest(Path(__file__)),
                    "limitations": "Prefix-bounded deterministic sample; not representative; PII screening is incomplete"}
        if any((path.stat().st_size, path.stat().st_mtime_ns) != snapshot for path, snapshot in snapshots.items()):
            raise ValueError("Source changed during collection")
        write_json(staging / "manifest.json", manifest)
        staging.rename(output)
    finally:
        if staging.exists():
            shutil.rmtree(staging)
    return manifest


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--limit", type=int, default=500)
    parser.add_argument("--scan-limit", type=int, default=10000)
    args = parser.parse_args()
    result = collect(args.output, args.limit, args.scan_limit)
    print(json.dumps(result["counts"], sort_keys=True))

"""Verify every frozen bulk example, its UTF-8 edit and token-label boundaries."""

from collections import Counter
import json
from pathlib import Path

import numpy as np

from .build_pilot import evaluation_exclusions, read_rows, signature, verify
from .bulk_dataset import EditDataset, IGNORE
from .collect import REPO
from .common import file_digest, read_json, write_json
from .data import load_data
from llm.pinyin_to_text.tokenizer import BOS, EOS, Tokenizer


def validate(directory, repo=REPO, progress=False):
    directory, repo = Path(directory), Path(repo)
    manifest = verify(directory, "si-acceptability-bulk-v1")
    tokenizer = Tokenizer.load(directory / "tokenizer.json")
    edit_manifest = read_json(directory / "pretraining/manifest.json")
    if edit_manifest["tokenizer_sha256"] != file_digest(directory / "tokenizer.json"):
        raise ValueError("Edit data and tokenizer identities differ")
    originals = read_rows(directory / "originals.jsonl")
    by_id = {row["id"]: row for row in originals}
    if len(by_id) != len(originals) or any(row["naturalness_label"] is not None for row in originals):
        raise ValueError("Invalid original IDs or unexpected naturalness labels")
    groups, texts = {}, set()
    for row in originals:
        if groups.setdefault(row["group"], row["split"]) != row["split"]:
            raise ValueError("An original conversation crosses splits")
    checked = spans = max_tokens = 0
    by_language_tokens = Counter()
    for split in ("train", "validation", "test"):
        dataset = EditDataset(directory / "pretraining", split)
        with (directory / "pretraining" / f"{split}.rows.jsonl").open(encoding="utf-8") as stream:
            count = 0
            for count, line in enumerate(stream, 1):
                record = json.loads(line)
                original = by_id[record["original_id"]]
                if record["row"] != count - 1 or record["naturalness_label"] is not None or record["split"] != split or \
                        any(record[key] != original[key] for key in ("group", "split", "source", "language")):
                    raise ValueError("Edit record identity or supervision disagrees")
                key = signature(record["text"])
                if key in texts:
                    raise ValueError("Duplicate target in bulk edit splits")
                texts.add(key)
                item = dataset[count - 1]
                tokens, labels, segments = (item[name] for name in ("tokens", "labels", "segments"))
                if len(tokens) > edit_manifest["max_tokens"] or list(tokens[:2]) != [BOS, EOS] or tokens[-1] != EOS or \
                        list(labels[:2]) + [labels[-1]] != [IGNORE] * 3 or \
                        not np.all((labels[2:-1] == 0) | (labels[2:-1] == 1)) or \
                        list(segments[:2]) != [0, 0] or not np.all(segments[2:] == 1) or \
                        tokenizer.decode(tokens[2:]) != record["text"]:
                    raise ValueError("Token bytes, special labels or model budget disagree")
                if record["kind"] == "original":
                    if record["text"] != original["text"] or np.any(labels[2:-1] != 0) or record["edit"] is not None:
                        raise ValueError("Unchanged source example contains an edit")
                else:
                    edit = record["edit"]
                    source, output = original["text"].encode(), record["text"].encode()
                    start, end = edit["source_start_byte"], edit["source_end_byte"]
                    out_start, out_end = edit["output_start_byte"], edit["output_end_byte"]
                    if source[start:end].decode("utf-8") != edit["removed"] or output[out_start:out_end].decode("utf-8") != edit["inserted"] or \
                            source[:start] + edit["inserted"].encode() + source[end:] != output or out_start != start:
                        raise ValueError("UTF-8 edit does not reconstruct its exact source and output")
                    prefix = output[:out_start].decode("utf-8")
                    through_edit = output[:out_end].decode("utf-8")
                    begin_token = 2 + len(tokenizer.encode(prefix)[1:-1])
                    end_token = 2 + len(tokenizer.encode(through_edit)[1:-1])
                    if np.any(labels[2:begin_token] != 0) or np.any(labels[end_token:-1] != 0) or not np.any(labels == 1):
                        raise ValueError("Edit labels escape the actual edit or contain no edited target")
                    spans += 1
                by_language_tokens[record["language"]] += len(tokens) - 3
                max_tokens = max(max_tokens, len(tokens))
                checked += 1
                if progress and checked % 50000 == 0:
                    print(json.dumps({"stage": "verify-bulk-rows", "checked": checked}), flush=True)
            if count != len(dataset):
                raise ValueError("Edit metadata and binary row counts differ")
    _, _, weak = load_data(directory / "weak-model-data")
    pilot_path = repo / manifest["settings"]["pilot"] / "labeled.jsonl"
    if file_digest(pilot_path) != manifest["inputs"][str(pilot_path.relative_to(repo))]:
        raise ValueError("Pilot holdout parent identity changed")
    pilot = read_rows(pilot_path)
    blocked, evaluation_files = evaluation_exclusions(repo)
    for name, checksum in evaluation_files.items():
        if checksum != manifest["inputs"][name]:
            raise ValueError("External evaluation identity changed since preparation")
    blocked.update(signature(row["text"]) for row in pilot)
    held_groups = {row["group"] for row in pilot if row["split"] != "train"}
    pending_path = pilot_path.parent / "pending.jsonl"
    if file_digest(pending_path) != manifest["inputs"][str(pending_path.relative_to(repo))]:
        raise ValueError("Pilot pending-queue identity changed")
    held_groups.update(row["group"] for row in read_rows(pending_path)
                       if row.get("split") in ("validation", "test") and row.get("group"))
    if texts & blocked or set(groups) & held_groups:
        raise ValueError("Bulk data overlaps protected text or a pilot held-out conversation")
    for split in ("validation", "test"):
        if weak[split] != [row for row in pilot if row["split"] == split]:
            raise ValueError("Weak naturalness data changed the retained pilot holdout")
    audit = read_json(directory / "audit.json")
    if checked != audit["examples"]:
        raise ValueError("Bulk example audit count disagrees")
    return {"format": "si-acceptability-bulk-validation-v1", "manifest_sha256": file_digest(directory / "manifest.json"),
            "originals": len(originals), "examples_checked": checked, "utf8_edits_checked": spans,
            "max_packed_tokens": max_tokens, "target_tokens_by_language": dict(by_language_tokens),
            "cross_split_target_duplicates": 0, "edit_labels_outside_actual_edit": 0,
            "weak_model_rows_by_language_label": {split: dict(Counter(f"{row['language']}:{row['label']}" for row in rows))
                                                  for split, rows in weak.items()},
            "pilot_holdouts_unchanged": True, "naturalness_labels_in_edit_data": 0,
            "protected_eval_target_overlap": 0, "pilot_heldout_conversation_overlap": 0,
            "model_training_performed": False}


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    result = validate(args.data, progress=True)
    if args.report:
        write_json(args.report, result)
    print(json.dumps(result, ensure_ascii=False, sort_keys=True))

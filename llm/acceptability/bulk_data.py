"""Explicit bulk data stage: synthetic edit supervision plus separate weak naturalness pairs."""

from collections import Counter
import json
from pathlib import Path
import shutil
import sqlite3
import tempfile
import time

from .bulk_dataset import Writer, encode_example
from .bulk_rules import WORD, homophones, variants
from .bulk_sources import select
from .build_pilot import signature
from .collect import REPO, write_jsonl
from .common import ROOT, file_digest, load_config, read_json, write_json
from .data import prepare
from llm.reranker_small.tokenizer import fit_counts


def log(stage, **values):
    print(json.dumps({"stage": stage, **values}, sort_keys=True), flush=True)


def load_settings(path):
    value = read_json(path)
    expected = {"seed", "chinese_scan_records", "chinese_originals", "english_originals", "english_sources",
                "max_per_conversation", "min_characters", "max_utf8_bytes", "variants_per_original", "model_config", "pilot"}
    if not isinstance(value, dict) or set(value) != expected:
        raise ValueError("Unexpected bulk-data configuration fields")
    for name in expected - {"english_sources", "model_config", "pilot"}:
        if type(value[name]) is not int or value[name] <= 0:
            raise ValueError("Bulk-data counts and seed must be positive integers")
    if value["max_utf8_bytes"] > 125 or value["variants_per_original"] > 8:
        raise ValueError("Bulk-data byte/variant limits exceed supported bounds")
    if not isinstance(value["english_sources"], list) or not value["english_sources"] or \
            any(name not in ("convai2", "bst", "abcd", "taskmaster") for name in value["english_sources"]) or \
            len(set(value["english_sources"])) != len(value["english_sources"]):
        raise ValueError("Use distinct existing reviewed English sources")
    for key in ("model_config", "pilot"):
        if not isinstance(value[key], str) or Path(value[key]).is_absolute() or ".." in Path(value[key]).parts:
            raise ValueError("Bulk-data inputs must be repository-relative paths")
    return value


def build(output, settings_path=ROOT / "configs/bulk-data-v1.json", repo=REPO):
    output, repo = Path(output), Path(repo)
    if output.exists():
        raise ValueError("Bulk output already exists; choose a fresh immutable path")
    started = time.monotonic()
    settings = load_settings(settings_path)
    config_path = repo / settings["model_config"]
    config = load_config(config_path)
    originals, counters, sources, notices, inputs, blocked, pilot_rows = select(repo, settings, log)
    if not originals or {row["split"] for row in originals} != {"train", "validation", "test"}:
        raise ValueError("Insufficient selected conversations for all splits")
    log("fit-train-only-tokenizer", originals=len(originals))
    training_text = [row["text"] for row in originals if row["split"] == "train"]
    training_text.extend(text for row in pilot_rows if row["split"] == "train" for text in (row["context"], row["text"]))
    tokenizer = fit_counts(Counter(char for text in training_text for char in text if ord(char) > 127), config["model"]["vocab_size"])
    word_counts = Counter(match[0].lower() for text in training_text for match in WORD.finditer(text))
    word_pool = sorted(word for word, count in word_counts.items() if count >= 5 and 2 <= len(word) <= 20 and word.isascii())
    dictionary = repo / "Data/Chinese/base.csv"
    inputs[str(dictionary.relative_to(repo))] = file_digest(dictionary)
    alternatives = homophones(dictionary)
    inputs[str(Path(settings_path).resolve().relative_to(repo.resolve()))] = file_digest(settings_path)
    inputs[str(config_path.relative_to(repo))] = file_digest(config_path)
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    writers, streams, database = {}, {}, None
    try:
        tokenizer.save(staging / "tokenizer.json")
        write_jsonl(staging / "originals.jsonl", originals)
        (staging / "attribution").mkdir()
        for name, path in notices.items():
            shutil.copyfile(path, staging / "attribution" / name)
        pilot_provenance = read_json(repo / settings["pilot"] / "provenance.json")
        provenance = {"sources": {**pilot_provenance["sources"], **sources},
                      "pilot_lineage": pilot_provenance,
                      "label_policy": {"edit_labels": "Known synthetic edit regions, not naturalness judgments",
                                       "corpus_originals": "Unlabeled for naturalness",
                                       "weak_pairs": "Assumed source-positive / local-rule-negative; automatic weak labels, not human gold",
                                       "validation_test": "Unchanged pilot naturalness labels; no weak rows added"}}
        write_json(staging / "provenance.json", provenance)
        pretraining = staging / "pretraining"
        pretraining.mkdir()
        writers = {split: Writer(pretraining, split) for split in ("train", "validation", "test")}
        streams = {split: (pretraining / f"{split}.rows.jsonl").open("w", encoding="utf-8") for split in writers}
        weak_rows, weak_annotations = list(pilot_rows), []
        database = sqlite3.connect(staging / "collision-index.sqlite3")
        database.execute("CREATE TABLE seen (signature TEXT PRIMARY KEY)")
        database.executemany("INSERT INTO seen VALUES (?)", ((signature(row["text"]),) for row in originals))
        by_rule, by_language, examples_by_rule = Counter(), Counter(), Counter()

        def write_example(source, output_text, kind, edit=None):
            try:
                tokens, segments, labels = encode_example(tokenizer, source["text"], output_text, config["model"]["max_tokens"], edit)
            except ValueError:
                counters["over_budget_variant_excluded"] += 1
                return False
            if kind != "original" and 1 not in labels:
                counters["no_output_edit_target_excluded"] += 1
                return False
            split = source["split"]
            writer = writers[split]
            record = {"row": writer.rows, "original_id": source["id"], "group": source["group"], "split": split,
                      "language": source["language"], "source": source["source"], "kind": kind,
                      "text": output_text, "edit": edit, "naturalness_label": None}
            streams[split].write(json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n")
            writer.append(tokens, segments, labels)
            by_rule[kind] += 1
            by_language[source["language"]] += 1
            return True

        for index, row in enumerate(originals):
            if not write_example(row, row["text"], "original"):
                raise ValueError("Selected original unexpectedly exceeds its complete-output budget")
            weak_added = False
            for variant in variants(row["text"], row["id"], settings["seed"], settings["variants_per_original"], alternatives, word_pool):
                key = signature(variant["text"])
                if key in blocked:
                    counters["heldout_variant_excluded"] += 1
                    continue
                try:
                    database.execute("INSERT INTO seen VALUES (?)", (key,))
                except sqlite3.IntegrityError:
                    counters["variant_collision_excluded"] += 1
                    continue
                if not write_example(row, variant["text"], variant["kind"], variant["edit"]):
                    continue
                if variant["weak_negative"] and row["split"] == "train" and not weak_added:
                    weak_added = True
                    for label, text in ((1, row["text"]), (0, variant["text"])):
                        item = {key: row[key] for key in ("group", "split", "language", "source", "context")}
                        item.update(id=f"weak:{row['id']}:{label}", text=text, label=label)
                        weak_rows.append(item)
                        weak_annotations.append({"id": item["id"], "original_id": row["id"], "label": label,
                                                 "quality": "automatic-weak", "rule": variant["kind"], "human_review": False})
                    examples_by_rule[variant["kind"]] += 1
            if (index + 1) % 10000 == 0:
                database.commit()
                log("generate-edits", originals=index + 1, examples=sum(writer.rows for writer in writers.values()), weak_pairs=sum(examples_by_rule.values()))
        for writer in writers.values():
            writer.close()
        for stream in streams.values():
            stream.close()
        database.close()
        database = None
        (staging / "collision-index.sqlite3").unlink()
        pretraining_manifest = {"format": "si-acceptability-edit-data-v1", "max_tokens": config["model"]["max_tokens"],
                                "tokenizer_sha256": file_digest(staging / "tokenizer.json"),
                                "splits": {split: writer.counts() for split, writer in writers.items()},
                                "label_units": "One int8 per model token: -100 ignored, 0 untouched output scalar, 1 inserted/replaced output scalar",
                                "offset_units": "Index pairs are token offset/length; edit source/output ranges are UTF-8 bytes",
                                "files": {path.name: file_digest(path) for path in pretraining.iterdir()}}
        write_json(pretraining / "manifest.json", pretraining_manifest)
        write_jsonl(staging / "weak-labels.jsonl", weak_rows)
        write_jsonl(staging / "weak-annotations.jsonl", weak_annotations)
        log("freeze-weak-naturalness-data", rows=len(weak_rows))
        weak_manifest = prepare([staging / "weak-labels.jsonl"], staging / "provenance.json", staging / "weak-model-data", config, staging / "tokenizer.json")
        audit = {"originals": len(originals), "originals_by_source": dict(Counter(row["source"] for row in originals)),
                 "originals_by_language": dict(Counter(row["language"] for row in originals)),
                 "originals_by_split": dict(Counter(row["split"] for row in originals)),
                 "groups": len({row["group"] for row in originals}), "examples": sum(writer.rows for writer in writers.values()),
                 "examples_by_rule": dict(by_rule), "examples_by_language": dict(by_language),
                 "edit_splits": pretraining_manifest["splits"], "weak_naturalness_rows": len(weak_rows),
                 "weak_new_pairs": sum(examples_by_rule.values()), "weak_pairs_by_rule": dict(examples_by_rule),
                 "weak_model_splits": weak_manifest["counts"], "filters": dict(counters),
                 "human_review": False, "seconds": round(time.monotonic() - started, 3),
                 "limitations": ["Prefix-bounded Chinese scan and capped conversation turns; not representative full-corpus sampling",
                                 "Synthetic edit labels identify edits, not whether an alternative sentence is acceptable",
                                 "Automatic naturalness pairs contain label noise and generator artifacts",
                                 "Existing pilot holdouts remain small and agent-reviewed; not independent human gold",
                                 "Exact-text/group exclusion does not prove absence of semantic overlap or all personal information",
                                 "This stage prepares data only; no pretraining, model training or app deployment"]}
        write_json(staging / "audit.json", audit)
        log("verify-inputs-before-publication", files=len(inputs))
        for name, checksum in inputs.items():
            if file_digest(repo / name) != checksum:
                raise ValueError("Input changed during bulk preparation")
        manifest = {"format": "si-acceptability-bulk-v1", "settings": settings, "inputs": inputs,
                    "weak_data_identity": weak_manifest["identity"],
                    "code": {path.name: file_digest(path) for path in ROOT.glob("*.py")},
                    "files": {str(path.relative_to(staging)): file_digest(path) for path in staging.rglob("*") if path.is_file()}}
        write_json(staging / "manifest.json", manifest)
        staging.rename(output)
        log("published", originals=audit["originals"], examples=audit["examples"], weak_pairs=audit["weak_new_pairs"])
        return audit
    finally:
        if database is not None:
            database.close()
        for writer in writers.values():
            writer.close()
        for stream in streams.values():
            stream.close()
        if staging.exists():
            shutil.rmtree(staging)


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--config", type=Path, default=ROOT / "configs/bulk-data-v1.json")
    args = parser.parse_args()
    build(args.output, args.config)

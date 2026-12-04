"""Freeze an agent-reviewed starter dataset and a separate unlabeled expansion queue."""

from collections import Counter, defaultdict
import hashlib
import json
from pathlib import Path
import re
import shutil
import tempfile

from .authoring import families
from .collect import REPO, split_for, write_jsonl
from .common import ROOT, digest, file_digest, load_config, read_json, write_json
from .data import load_data, normalized, pack, prepare


def signature(text):
    # English word boundaries carry labels: "please save" and "pleases ave"
    # share spelling bytes but are not the same classifier input.
    return " ".join(re.sub(r"[^\w\s]", "", normalized(text)).split())


def verify(directory, format_name):
    directory = Path(directory)
    manifest = read_json(directory / "manifest.json")
    if manifest.get("format") != format_name:
        raise ValueError("Unexpected source artifact format")
    for name, checksum in manifest["files"].items():
        if Path(name).is_absolute() or ".." in Path(name).parts or file_digest(directory / name) != checksum:
            raise ValueError("Invalid source artifact path or checksum")
    return manifest


def read_rows(path):
    return [json.loads(line) for line in Path(path).read_text(encoding="utf-8").splitlines() if line.strip()]


def evaluation_exclusions(repo):
    paths = [repo / name for name in (
        "eval/recall/test.jsonl", "eval/ranking/context.jsonl", "eval/ranking/context-free.jsonl",
        "eval/ranking/test.jsonl", "eval/regression/window-ranking.jsonl", "eval/hard-case/case.jsonl")]
    strings = set()

    def visit(value):
        if isinstance(value, str) and len(signature(value)) >= 4:
            strings.add(signature(value))
        elif isinstance(value, dict):
            for item in value.values():
                visit(item)
        elif isinstance(value, list):
            for item in value:
                visit(item)

    for path in paths:
        for row in read_rows(path):
            visit(row)
    return strings, {str(path.relative_to(repo)): file_digest(path) for path in paths}


def shortcut_audit(rows):
    # A deliberately weak baseline checks whether labels can be guessed by length.
    buckets, totals = defaultdict(Counter), Counter()
    for row in rows:
        if row["split"] == "train":
            buckets[(row["language"], len(row["text"]) // 8)][row["label"]] += 1
            totals[row["label"]] += 1
    majority = int(totals[1] >= totals[0])
    result = {}
    for split in ("validation", "test"):
        selected = [row for row in rows if row["split"] == split]
        correct = 0
        for row in selected:
            counts = buckets[(row["language"], len(row["text"]) // 8)]
            predicted = int(counts[1] >= counts[0]) if counts else majority
            correct += predicted == row["label"]
        result[split] = {"rows": len(selected), "length_language_baseline_accuracy": correct / len(selected),
                         "majority_baseline_accuracy": sum(row["label"] == majority for row in selected) / len(selected)}
    return result


def build(output, queue, native, config_path=ROOT / "configs/base.json", repo=REPO,
          source_review=ROOT / "data/reviews/source-pilot-v1.json",
          native_review=ROOT / "data/reviews/native-pilot-v1.json"):
    output, queue, native, repo = map(Path, (output, queue, native, repo))
    if output.exists():
        raise ValueError("Pilot output already exists; choose a fresh directory")
    config = load_config(config_path)
    queue_manifest = verify(queue, "si-acceptability-review-queue-v1")
    native_manifest = verify(native, "si-acceptability-native-pools-v1")
    exclusions, evaluation_files = evaluation_exclusions(repo)
    provenance = {"sources": {
        "si-authored-v1": {"origin": "SI authored bilingual acceptability pilot families, authoring.py",
                            "license": "GPL-3.0-only", "label_origin": "agent-authored and template-reviewed; not human gold"},
        "si-native-v1": {"origin": "Exact whole-input outputs from the pinned local Rust engine and synthetic requests",
                          "license": "Generated candidate text; retain underlying dictionary terms from docs/DICTIONARIES.md and resource notices; no blanket redistribution grant asserted",
                          "label_origin": "agent-reviewed, no labels inferred from native scores",
                          "resources": native_manifest["resources"]}},
                  "reviewer": "Codex", "human_review": False, "notices": {},
                  "limitations": "Authored/agent-reviewed pilot, not representative independent human gold. No training or deployment implied."}
    for name, source in read_json(queue / "provenance.json")["sources"].items():
        provenance["sources"][name] = {**source, "origin": json.dumps(source["origin"], sort_keys=True),
                                        "label_origin": "agent review of specifically listed original strings"}
    for path in sorted((queue / "attribution").iterdir()):
        provenance["notices"][path.name] = {"sha256": file_digest(path), "text": path.read_text(encoding="utf-8")}
    rows, annotations, counters = [], [], Counter()

    def add(row, category, rationale, status, origin, spelling=None):
        rows.append(row)
        annotations.append({"id": row["id"], "group": row["group"], "split": row["split"],
                            "label": row["label"], "category": category, "rationale": rationale,
                            "review_status": status, "reviewer": "Codex", "human_review": False,
                            "origin": origin, "spelling": spelling,
                            "text_sha256": hashlib.sha256(row["text"].encode()).hexdigest()})

    for family in families():
        cases = [(text, label) for pair in family["pairs"] for label, text in ((1, pair[0]), (0, pair[1]))]
        cases += [(text, 1) for text in family["positives"]]
        for index, (text, label) in enumerate(cases):
            identifier = "authored:" + digest([family["group"], family["language"], index, text])[:20]
            row = {"id": identifier, "group": family["group"], "split": family["split"],
                   "language": family["language"], "source": "si-authored-v1", "context": family["context"],
                   "text": text, "label": label}
            add(row, family["category"], family["rationale"], "agent-authored-template-reviewed", "authoring.py")

    pending = {row["id"]: row for row in read_rows(queue / "pending.jsonl")}
    reviewed_sources = read_json(source_review)
    consumed_pending = set()
    for decision in reviewed_sources["decisions"]:
        item = pending[decision["id"]]
        row = {key: item[key] for key in ("id", "group", "split", "language", "source", "context", "text")}
        row["label"] = decision["label"]
        add(row, "corpus-conversation", decision["rationale"], "agent-reviewed-source", item["origin"])
        consumed_pending.add(item["id"])

    pools = {item["id"]: item for item in read_rows(native / "pools.jsonl")}
    reviewed_native = read_json(native_review)
    if reviewed_native["pools_sha256"] != file_digest(native / "pools.jsonl"):
        raise ValueError("Native review decisions do not match frozen candidate bytes")
    consumed_native, uncertain = set(), []
    # Explicitly related syntax/template variants stay with their authored training family.
    shared_groups = {"zh-address": "authored:zh-address-homophone", "zh-materials": "authored:zh-progressive-linker",
                     "en-page": "authored:syntax-modal-base", "en-receipt": "authored:syntax-perfect-participle",
                     "en-question": "authored:syntax-modal-base", "en-ready": "authored:syntax-singular-agreement",
                     "en-docs": "authored:syntax-infinitive-base", "en-work": "authored:syntax-singular-agreement"}
    for decision in reviewed_native["decisions"]:
        pool = pools[decision["query_id"]]
        index = decision["candidate_index"]
        candidate = pool["candidates"][index]
        if hashlib.sha256(candidate["text"].encode()).hexdigest() != decision["text_sha256"]:
            raise ValueError("Reviewed native candidate changed")
        consumed_native.add((pool["id"], index))
        if decision["label"] is None:
            uncertain.append({**decision, "text": candidate["text"], "context": pool["context"]})
            continue
        group = shared_groups.get(pool["id"], "native:" + pool["id"])
        split = "train" if group.startswith("authored:") else split_for(group)
        row = {"id": f"native:{pool['id']}:{index}", "group": group, "split": split,
               "language": candidate["language"], "source": "si-native-v1", "context": pool["context"],
               "text": candidate["text"], "label": decision["label"]}
        add(row, "native-same-spelling", decision["rationale"], "agent-reviewed-native", pool["id"], pool["spelling"])

    # Conservatively exclude target bytes independently of context and punctuation/case.
    kept, identities, dropped_ids, excluded = [], {}, set(), []
    for row in rows:
        key = signature(row["text"])
        if key in exclusions:
            counters["external_eval_exact_overlap_excluded"] += 1
            dropped_ids.add(row["id"])
            excluded.append({"id": row["id"], "reason": "external_eval_exact_overlap"})
            continue
        previous = identities.get(key)
        if previous and (previous["split"] != row["split"] or previous["label"] != row["label"]):
            raise ValueError(f"Cross-split target duplicate or conflicting pilot label: {previous['id']} / {row['id']}")
        if previous and previous["context"] == row["context"]:
            counters["same_split_duplicate_excluded"] += 1
            dropped_ids.add(row["id"])
            excluded.append({"id": row["id"], "reason": "same_split_duplicate"})
            continue
        identities[key] = row
        kept.append(row)
    annotations = [item for item in annotations if item["id"] not in dropped_ids]
    unreviewed = [item for key, item in pending.items() if key not in consumed_pending]
    for pool in pools.values():
        for index, candidate in enumerate(pool["candidates"]):
            if (pool["id"], index) not in consumed_native:
                unreviewed.append({"id": f"native:{pool['id']}:{index}", "text": candidate["text"],
                                   "context": pool["context"], "source": "si-native-v1", "label": None,
                                   "review_status": "unreviewed", "spelling": pool["spelling"]})
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        write_jsonl(staging / "labeled.jsonl", kept)
        write_jsonl(staging / "annotations.jsonl", annotations)
        write_jsonl(staging / "pending.jsonl", unreviewed)
        write_jsonl(staging / "uncertain.jsonl", uncertain)
        write_jsonl(staging / "excluded.jsonl", excluded)
        write_json(staging / "provenance.json", provenance)
        prepared = prepare([staging / "labeled.jsonl"], staging / "provenance.json", staging / "model-data", config)
        _, tokenizer, _ = load_data(staging / "model-data")
        truncated_contexts = 0
        max_input_tokens = 0
        for row in kept:
            tokens, segments = pack(tokenizer, row["context"], row["text"], config["model"]["max_tokens"])
            max_input_tokens = max(max_input_tokens, len(tokens))
            prefix = [token for token, segment in zip(tokens, segments) if segment == 0]
            truncated_contexts += tokenizer.decode(prefix) != row["context"]
        stats = {split: {language: dict(Counter(str(row["label"]) for row in kept
                      if row["split"] == split and row["language"] == language))
                      for language in ("zh-Hans", "en", "mixed")} for split in ("train", "validation", "test")}
        report = {"labeled": len(kept), "pending": len(unreviewed), "uncertain": len(uncertain),
                  "groups": len({row["group"] for row in kept}), "by_split_language_label": stats,
                  "by_source": dict(Counter(row["source"] for row in kept)),
                  "by_review_status": dict(Counter(item["review_status"] for item in annotations)),
                  "by_category": dict(Counter(item["category"] for item in annotations)),
                  "exclusions": dict(counters), "shortcut_baselines": shortcut_audit(kept),
                  "context_truncated_rows": truncated_contexts, "max_packed_tokens": max_input_tokens,
                  "independent_human_gold": False,
                  "limitations": ["Small authored/agent-reviewed starter; not representative natural error frequencies",
                                  "Synthetic template artifacts and semantic near-duplicates remain possible",
                                  "Validation/test are family-grouped, not human-annotated independent gold",
                                  "Partial phrases and plausible alternative intentions are acceptable; uncertain labels excluded",
                                  "No model training, automatic negative labels or deployment performed"]}
        write_json(staging / "audit.json", report)
        manifest = {"format": "si-acceptability-pilot-v1", "prepared_identity": prepared["identity"],
                    "files": {str(path.relative_to(staging)): file_digest(path) for path in staging.rglob("*") if path.is_file()},
                    "inputs": {"queue_manifest": file_digest(queue / "manifest.json"),
                               "native_manifest": file_digest(native / "manifest.json"),
                               "source_review": file_digest(source_review),
                               "native_review": file_digest(native_review),
                               "authoring": file_digest(ROOT / "authoring.py"), "config": file_digest(config_path)},
                    "external_eval_exclusions": evaluation_files,
                    "code_sha256": file_digest(Path(__file__))}
        write_json(staging / "manifest.json", manifest)
        staging.rename(output)
    finally:
        if staging.exists():
            shutil.rmtree(staging)
    return report


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--queue", type=Path, default=ROOT / "data/generated/review-pool-v1")
    parser.add_argument("--native", type=Path, default=ROOT / "data/generated/native-pools-v1")
    args = parser.parse_args()
    result = build(args.output, args.queue, args.native)
    print(json.dumps({key: result[key] for key in ("labeled", "pending", "uncertain", "groups", "by_source", "exclusions")}, sort_keys=True))

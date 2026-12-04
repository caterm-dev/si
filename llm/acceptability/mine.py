"""Freeze real SI conversion alternatives for review; never assign labels."""

import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from .collect import REPO, write_jsonl
from .common import ROOT, file_digest, read_json, write_json


def unescape(text):
    return re.sub(r"\\([\\tnr])", lambda match: {"\\": "\\", "t": "\t", "n": "\n", "r": "\r"}[match[1]], text)


def mine(output, queries=ROOT / "data/native-queries-v1.json", repo=REPO):
    output, repo = Path(output), Path(repo)
    if output.exists():
        raise ValueError("Native pool output already exists")
    queries_sha256 = file_digest(queries)
    requests = read_json(queries)["queries"]
    if any(any(c in item[key] for c in "\t\r\n") for item in requests for key in ("spelling", "context")):
        raise ValueError("Native requests cannot contain TSV control characters")
    binary, lexicon, grams, config = (repo / name for name in (
        "target/release/si-cli", "Data/Engine/main.silex", "Data/Engine/words.sigram", "config/si.conf"))
    identities = {str(path.relative_to(repo)): file_digest(path) for path in (binary, lexicon, grams, config)}
    process = subprocess.run([str(binary), "--config", str(config), "candidates", str(lexicon),
                              "--grams", str(grams), "--languages", "zh-Hans,en",
                              "--pinyin-correction", "off", "--search", "full",
                              "--request-format", "context-tsv", "--output-format", "model-tsv"],
                             input="".join(item["spelling"] + "\t" + item["context"] + "\n" for item in requests),
                             text=True, encoding="utf-8", stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                             timeout=180, check=True)
    frames = process.stdout.rstrip("\n").split("\n\n")
    if len(frames) != len(requests):
        raise ValueError("Native pool request/response count mismatch")
    rows = []
    for item, frame in zip(requests, frames):
        lines = frame.splitlines()
        if not lines[0].startswith("context\t"):
            raise ValueError("Native exporter did not return its context header")
        candidates = []
        for line in lines[1:]:
            selected, adjusted, base, language, consumed, kind, lexical, text = line.split("\t", 7)
            if kind == "exact":
                candidates.append({"text": unescape(text), "language": language, "label": None,
                                   "review_status": "unreviewed", "native_score_bits": float(base),
                                   "native_model_pool": selected == "1"})
        rows.append({**item, "context_used_by_native_engine": unescape(lines[0].split("\t", 1)[1]),
                     "candidates": candidates, "gold_injected": False})
    if queries_sha256 != file_digest(queries) or identities != {
            str(path.relative_to(repo)): file_digest(path) for path in (binary, lexicon, grams, config)}:
        raise ValueError("Native resources changed while mining")
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        write_jsonl(staging / "pools.jsonl", rows)
        manifest = {"format": "si-acceptability-native-pools-v1", "requests": len(rows),
                    "candidates": sum(len(row["candidates"]) for row in rows), "labeled": 0,
                    "resources": identities, "queries_sha256": queries_sha256,
                    "files": {"pools.jsonl": file_digest(staging / "pools.jsonl")},
                    "code_sha256": file_digest(Path(__file__)),
                    "scope": "Empty personal profile; no neural model; exact whole-input candidates only; labels remain null"}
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
    args = parser.parse_args()
    result = mine(args.output)
    print(json.dumps({key: result[key] for key in ("requests", "candidates", "labeled")}))

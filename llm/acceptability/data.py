"""Explicit labeled data, grouped splits and lossless candidate-preserving packing."""

from collections import Counter
import json
from pathlib import Path
import shutil
import tempfile
import unicodedata

import torch

from llm.pinyin_to_text.tokenizer import BOS, EOS, PAD, Tokenizer
from llm.reranker_small.tokenizer import fit_counts
from .common import digest, file_digest, read_json, write_json

SPLITS = ("train", "validation", "test")
LANGUAGES = ("zh-Hans", "en", "mixed")


def pack(tokenizer, context, text, max_tokens):
    if not isinstance(context, str) or not isinstance(text, str) or not text.strip():
        raise ValueError("Context must be text and candidate must be nonblank")
    candidate = tokenizer.encode(text)[1:-1]
    if len(candidate) + 3 > max_tokens:
        raise ValueError("Complete candidate exceeds the model token budget")
    available = max_tokens - len(candidate) - 3
    suffix = []
    # Keep a contiguous suffix and never cut a fallback scalar's UTF-8 bytes.
    for char in reversed(context[-available:] if available else ""):
        tokens = tokenizer.encode(char)[1:-1]
        if len(suffix) + len(tokens) > available:
            break
        suffix.extend(reversed(tokens))
    prefix = list(reversed(suffix))
    tokens = [BOS, *prefix, EOS, *candidate, EOS]
    segments = [0] * (len(prefix) + 2) + [1] * (len(candidate) + 1)
    return tokens, segments


def batch(rows, tokenizer, max_tokens, device):
    pairs = [pack(tokenizer, row.get("context", ""), row["text"], max_tokens) for row in rows]
    length = max(len(tokens) for tokens, _ in pairs)
    tokens = torch.tensor([tokens + [PAD] * (length - len(tokens)) for tokens, _ in pairs], device=device)
    segments = torch.tensor([segments + [0] * (length - len(segments)) for _, segments in pairs], device=device)
    return tokens, segments


def normalized(text):
    return " ".join(unicodedata.normalize("NFKC", text).casefold().split())


def validate_rows(rows, provenance):
    sources = provenance.get("sources", {}) if isinstance(provenance, dict) else {}
    if not isinstance(sources, dict) or not sources or any(not isinstance(item, dict) or any(
            not isinstance(item.get(key), str) or not item[key].strip() for key in ("origin", "license"))
            for item in sources.values()):
        raise ValueError("Provenance requires sources with origin and license strings")
    ids, groups, texts = set(), {}, {}
    for number, row in enumerate(rows, 1):
        required = {"id", "group", "split", "language", "source", "text", "label"}
        if not isinstance(row, dict) or not required <= set(row) or set(row) - required - {"context"}:
            raise ValueError(f"Row {number}: invalid fields")
        if any(not isinstance(row[key], str) or not row[key].strip() for key in required - {"label"}):
            raise ValueError(f"Row {number}: nonblank string fields required")
        if not isinstance(row.get("context", ""), str) or type(row["label"]) is not int or row["label"] not in (0, 1):
            raise ValueError(f"Row {number}: invalid context or binary label")
        if row["split"] not in SPLITS or row["language"] not in LANGUAGES or row["source"] not in sources:
            raise ValueError(f"Row {number}: unknown split, language or source")
        if row["id"] in ids:
            raise ValueError(f"Row {number}: duplicate row ID")
        ids.add(row["id"])
        if groups.setdefault(row["group"], row["split"]) != row["split"]:
            raise ValueError(f"Row {number}: group crosses splits")
        identity = (normalized(row.get("context", "")), normalized(row["text"]))
        previous = texts.setdefault(identity, (row["split"], row["label"]))
        if previous != (row["split"], row["label"]):
            raise ValueError(f"Row {number}: duplicate text crosses splits or has conflicting labels")
    for split in SPLITS:
        if {row["label"] for row in rows if row["split"] == split} != {0, 1}:
            raise ValueError(f"{split} requires both labels")


def prepare(inputs, provenance_path, output, config, tokenizer_path=None):
    output = Path(output)
    if output.exists():
        raise ValueError("Prepared output already exists; choose a fresh directory")
    provenance = read_json(provenance_path)
    rows = []
    for path in inputs:
        with Path(path).open(encoding="utf-8") as stream:
            for line in stream:
                if line.strip():
                    rows.append(json.loads(line))
    validate_rows(rows, provenance)
    tokenizer = Tokenizer.load(tokenizer_path) if tokenizer_path else fit_counts(Counter(
        char for row in rows if row["split"] == "train" for text in (row.get("context", ""), row["text"])
        for char in text if ord(char) > 127), config["model"]["vocab_size"])
    if tokenizer.vocab_size != config["model"]["vocab_size"]:
        raise ValueError("Tokenizer vocabulary differs from model configuration")
    for number, row in enumerate(rows, 1):
        try:
            pack(tokenizer, row.get("context", ""), row["text"], config["model"]["max_tokens"])
        except ValueError as error:
            raise ValueError(f"Row {number}: {error}") from error
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        tokenizer.save(staging / "tokenizer.json")
        write_json(staging / "provenance.json", provenance)
        for split in SPLITS:
            with (staging / f"{split}.jsonl").open("w", encoding="utf-8") as stream:
                for row in rows:
                    if row["split"] == split:
                        stream.write(json.dumps(row, ensure_ascii=False) + "\n")
        files = {path.name: file_digest(path) for path in staging.iterdir()}
        manifest = {"format": "si-acceptability-data-v1", "files": files,
                    "counts": dict(Counter(row["split"] for row in rows)),
                    "inputs": [file_digest(path) for path in inputs], "model": config["model"]}
        manifest["identity"] = digest(manifest)
        write_json(staging / "manifest.json", manifest)
        staging.rename(output)
    finally:
        if staging.exists():
            shutil.rmtree(staging)
    return manifest


def load_data(path):
    path = Path(path)
    manifest = read_json(path / "manifest.json")
    if manifest.get("format") != "si-acceptability-data-v1" or manifest["identity"] != digest(
            {key: value for key, value in manifest.items() if key != "identity"}):
        raise ValueError("Invalid prepared manifest identity")
    expected = {"tokenizer.json", "provenance.json", *(f"{split}.jsonl" for split in SPLITS)}
    if set(manifest["files"]) != expected or any(file_digest(path / name) != checksum
                                                for name, checksum in manifest["files"].items()):
        raise ValueError("Prepared data checksum mismatch")
    rows = {split: [json.loads(line) for line in (path / f"{split}.jsonl").read_text(encoding="utf-8").splitlines()]
            for split in SPLITS}
    return manifest, Tokenizer.load(path / "tokenizer.json"), rows

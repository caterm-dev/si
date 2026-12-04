"""Configuration and immutable artifact identities for the offline experiment."""

import hashlib
import json
import math
import os
from pathlib import Path
import tempfile

ROOT = Path(__file__).resolve().parent


def read_json(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def digest(value):
    return hashlib.sha256(json.dumps(value, ensure_ascii=False, sort_keys=True,
                                     separators=(",", ":"), allow_nan=False).encode()).hexdigest()


def file_digest(path):
    with Path(path).open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def atomic_write(path, writer):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    descriptor, temporary = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    os.close(descriptor)
    try:
        writer(Path(temporary))
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


def write_json(path, value):
    atomic_write(path, lambda target: target.write_text(
        json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8"))


def code_identity():
    from llm.pinyin_to_text import tokenizer, common
    paths = [*sorted(ROOT.glob("*.py")), Path(tokenizer.__file__), Path(common.__file__)]
    return digest({str(path.relative_to(ROOT.parent.parent)): file_digest(path) for path in paths})


def load_config(path):
    return validate_config(read_json(path))


def validate_config(value):
    expected = {
        "model": {"vocab_size", "width", "layers", "heads", "feedforward", "head_width",
                  "max_tokens", "dropout"},
        "training": {"seed", "steps", "batch_size", "learning_rate", "weight_decay",
                     "gradient_clip", "evaluate_every", "threads"},
        "decision": {"reject_below", "accept_above"},
    }
    if not isinstance(value, dict) or set(value) != set(expected) or any(
            not isinstance(value[key], dict) or set(value[key]) != keys for key, keys in expected.items()):
        raise ValueError("Configuration requires exactly the documented keys")
    model, training, decision = (value[key] for key in expected)
    for section, names in ((model, expected["model"] - {"dropout"}),
                           (training, {"steps", "batch_size", "evaluate_every", "threads"})):
        for name in names:
            if type(section[name]) is not int or section[name] <= 0:
                raise ValueError(f"{name} must be a positive integer")
    if type(training["seed"]) is not int or not 0 <= training["seed"] < 2**32:
        raise ValueError("seed must be an integer in 0..2^32-1")
    if model["vocab_size"] < 260 or model["width"] % model["heads"] or model["max_tokens"] < 4:
        raise ValueError("Invalid vocabulary, attention dimensions or token budget")
    for section, names in ((model, ["dropout"]),
                           (training, ["learning_rate", "weight_decay", "gradient_clip"]),
                           (decision, ["reject_below", "accept_above"])):
        for name in names:
            if type(section[name]) not in (int, float) or not math.isfinite(section[name]):
                raise ValueError(f"{name} must be finite")
    if not 0 <= model["dropout"] < 1 or training["learning_rate"] <= 0 \
            or training["weight_decay"] < 0 or training["gradient_clip"] <= 0:
        raise ValueError("Invalid dropout or optimizer settings")
    if not 0 <= decision["reject_below"] < decision["accept_above"] <= 1:
        raise ValueError("Decision thresholds must satisfy 0 <= reject < accept <= 1")
    return value

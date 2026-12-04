"""Atomic training state and explicit transfer across the two classification tasks."""

from pathlib import Path

import torch

from .common import atomic_write


def save_checkpoint(path, value):
    atomic_write(path, lambda target: torch.save(value, target))


def load_edit_checkpoint(path):
    value = torch.load(Path(path), map_location="cpu", weights_only=True)
    if value.get("format") != "si-acceptability-edit-checkpoint-v1":
        raise ValueError("Expected an edit-pretraining checkpoint")
    return value


def initialize_encoder(model, checkpoint, tokenizer, data_manifest):
    if checkpoint["config"]["model"] != model.config or checkpoint["tokenizer"] != tokenizer.to_dict():
        raise ValueError("Pretrained encoder requires the same architecture and frozen tokenizer")
    expected = checkpoint["naturalness_holdouts"]
    if any(data_manifest["files"].get(name) != checksum for name, checksum in expected.items()):
        raise ValueError("Fine-tuning requires the paired protected naturalness holdouts")
    state = {key: value for key, value in checkpoint["model"].items() if not key.startswith("edit_head.")}
    current = model.state_dict()
    expected_keys = {key for key in current if not key.startswith("head.")}
    if set(state) != expected_keys:
        raise ValueError("Pretraining checkpoint does not contain the exact shared encoder")
    # Sentence head remains freshly initialized: edit confidence is not naturalness.
    current.update(state)
    model.load_state_dict(current, strict=True)

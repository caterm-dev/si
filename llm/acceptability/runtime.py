"""Independent scores and aggregate-only evaluation; no candidate generation."""

import math
from pathlib import Path

import torch
from torch.nn import functional as F

from llm.pinyin_to_text.tokenizer import Tokenizer
from .common import file_digest, read_json
from .data import batch, pack
from .model import AcceptabilityModel


def device_for(name):
    if name == "auto":
        name = "mps" if torch.backends.mps.is_available() else "cpu"
    if name not in ("cpu", "mps") or name == "mps" and not torch.backends.mps.is_available():
        raise ValueError("Requested device unavailable; supported devices are CPU and MPS")
    return torch.device(name)


def load_checkpoint(path):
    path = Path(path)
    if path.is_dir():
        manifest = read_json(path / "manifest.json")
        if manifest.get("format") != "si-acceptability-export-v1" or manifest.get("weights_sha256") != file_digest(path / "model.pt"):
            raise ValueError("Invalid inference bundle or weight checksum")
        path = path / "model.pt"
    value = torch.load(path, map_location="cpu", weights_only=True)
    if value.get("format") != "si-acceptability-checkpoint-v1":
        raise ValueError("Unsupported acceptability checkpoint")
    return value


def restore(value, device):
    torch.set_num_threads(value["config"]["training"]["threads"])
    tokenizer_value = value["tokenizer"]
    tokenizer = Tokenizer(tokenizer_value["vocab_size"], tokenizer_value["characters"])
    model = AcceptabilityModel(value["config"]["model"]).to(device)
    model.load_state_dict(value["model"], strict=True)
    return model.eval(), tokenizer


@torch.inference_mode()
def probabilities(model, tokenizer, rows, device, batch_size=32):
    scores = [None] * len(rows)
    eligible = []
    for index, row in enumerate(rows):
        try:
            pack(tokenizer, row.get("context", ""), row["text"], model.config["max_tokens"])
        except ValueError:
            continue
        eligible.append(index)
    for offset in range(0, len(eligible), batch_size):
        indices = eligible[offset:offset + batch_size]
        tokens, segments = batch([rows[index] for index in indices], tokenizer, model.config["max_tokens"], device)
        values = model(tokens, segments).sigmoid().cpu().tolist()
        for index, score in zip(indices, values):
            if not math.isfinite(score):
                raise ValueError("Nonfinite classifier output")
            scores[index] = score
    return scores


def metrics(rows, scores, decision):
    pairs = [(row["label"], score) for row, score in zip(rows, scores) if score is not None]
    tp = sum(label == 1 and score >= 0.5 for label, score in pairs)
    tn = sum(label == 0 and score < 0.5 for label, score in pairs)
    fp = sum(label == 0 and score >= 0.5 for label, score in pairs)
    fn = sum(label == 1 and score < 0.5 for label, score in pairs)
    denominator = math.sqrt((tp + fp) * (tp + fn) * (tn + fp) * (tn + fn))
    positives = sum(label == 1 for label, _ in pairs)
    negatives = sum(label == 0 for label, _ in pairs)
    rejected = sum(label == 1 and score < decision["reject_below"] for label, score in pairs)
    accepted_errors = sum(label == 0 and score >= decision["accept_above"] for label, score in pairs)
    loss = sum(-math.log(max(min(score if label else 1 - score, 1.0), 1e-15)) for label, score in pairs)
    return {"rows": len(rows), "scored": len(pairs), "abstained": len(rows) - len(pairs),
            "accuracy_at_0_5": (tp + tn) / len(pairs) if pairs else None,
            "bce": loss / len(pairs) if pairs else None,
            "mcc": (tp * tn - fp * fn) / denominator if denominator else None,
            "tp": tp, "tn": tn, "fp": fp, "fn": fn,
            "positive_rows_scored": positives, "false_rejections": rejected,
            "false_rejection_rate": rejected / positives if positives else None,
            "negative_rows_scored": negatives, "false_acceptances": accepted_errors,
            "false_acceptance_rate": accepted_errors / negatives if negatives else None,
            "uncertain": sum(decision["reject_below"] <= score < decision["accept_above"] for _, score in pairs)}


def report(rows, scores, decision):
    result = {"overall": metrics(rows, scores, decision), "by_language": {}}
    for language in sorted({row["language"] for row in rows}):
        indices = [i for i, row in enumerate(rows) if row["language"] == language]
        result["by_language"][language] = metrics([rows[i] for i in indices], [scores[i] for i in indices], decision)
    return result


@torch.inference_mode()
def validation_loss(model, tokenizer, rows, device, batch_size):
    model.eval()
    total = 0.0
    for offset in range(0, len(rows), batch_size):
        selected = rows[offset:offset + batch_size]
        tokens, segments = batch(selected, tokenizer, model.config["max_tokens"], device)
        labels = torch.tensor([row["label"] for row in selected], dtype=torch.float32, device=device)
        total += float(F.binary_cross_entropy_with_logits(model(tokens, segments), labels, reduction="sum"))
    return total / len(rows)

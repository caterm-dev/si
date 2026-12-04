"""Edit-detection pretraining with bounded validation and explicit encoder transfer."""

from collections import Counter, defaultdict
import json
import math
from pathlib import Path
import platform
import random

import torch
from torch.nn import functional as F

from .build_pilot import verify
from .bulk_dataset import EditDataset, IGNORE
from .checkpoint import load_edit_checkpoint, save_checkpoint
from .common import ROOT, code_identity, digest, file_digest, read_json, validate_config, write_json
from .model import EditDetectionModel
from .runtime import device_for
from llm.pinyin_to_text.tokenizer import Tokenizer


def load_config(path):
    value = read_json(path)
    if not isinstance(value, dict) or set(value) != {"model", "training", "decision", "pretraining"}:
        raise ValueError("Expected model, training, decision and pretraining configuration")
    validate_config({key: value[key] for key in ("model", "training", "decision")})
    extra = value["pretraining"]
    if not isinstance(extra, dict) or set(extra) != {"positive_weight_cap", "warmup_steps", "minimum_lr_ratio",
                                                   "validation_rows", "early_stopping_patience", "log_every"}:
        raise ValueError("Unexpected pretraining options")
    for key in ("warmup_steps", "validation_rows", "early_stopping_patience", "log_every"):
        if type(extra[key]) is not int or extra[key] < 0:
            raise ValueError("Pretraining counts must be nonnegative integers")
    for key in ("positive_weight_cap", "minimum_lr_ratio"):
        if type(extra[key]) not in (int, float) or not math.isfinite(extra[key]):
            raise ValueError("Pretraining weights must be finite")
    if extra["positive_weight_cap"] < 1 or not 0 <= extra["minimum_lr_ratio"] <= 1 or \
            extra["warmup_steps"] > value["training"]["steps"] or extra["log_every"] < 1:
        raise ValueError("Invalid pretraining weight, warmup or log interval")
    return value


def learning_rate(config, step):
    total = config["training"]["steps"]
    extra = config["pretraining"]
    warmup = extra["warmup_steps"]
    if warmup and step <= warmup:
        fraction = step / warmup
    else:
        progress = (step - warmup) / max(1, total - warmup)
        fraction = 1 - min(1.0, progress) * (1 - extra["minimum_lr_ratio"])
    return config["training"]["learning_rate"] * fraction


def loss_parts(logits, labels, positive_weight):
    if logits.shape != labels.shape or not torch.all((labels == IGNORE) | (labels == 0) | (labels == 1)):
        raise ValueError("Edit targets must match logits and contain only -100, 0 and 1")
    valid = labels.ne(IGNORE)
    counts = valid.sum(-1)
    if torch.any(counts == 0):
        raise ValueError("Edit examples must contain supervised output tokens")
    target = labels.clamp_min(0).to(logits.dtype)
    raw = F.binary_cross_entropy_with_logits(logits, target, reduction="none")
    weights = 1 + target * (positive_weight - 1)
    # Normalize each row by its valid length before combining class-weighted
    # losses, so longer English rows do not determine the language mixture.
    numerator = (raw * weights * valid).sum(-1) / counts
    mass = (weights * valid).sum(-1) / counts
    unweighted = (raw * valid).sum(-1) / counts
    return numerator, mass, unweighted


def objective(logits, labels, positive_weight):
    numerator, mass, _ = loss_parts(logits, labels, positive_weight)
    return numerator.sum() / mass.sum()


def tensors(dataset, indices, device):
    return {key: torch.from_numpy(value).to(device) for key, value in dataset.batch(indices).items()}


def finish_metrics(value):
    tp, tn, fp, fn = (value[key] for key in ("tp", "tn", "fp", "fn"))
    positives, negatives = tp + fn, tn + fp
    return {"rows": value["rows"], "tokens": positives + negatives,
            "balanced_loss": value["numerator"] / value["mass"],
            "unweighted_row_bce": value["unweighted"] / value["rows"],
            "accuracy": (tp + tn) / (positives + negatives),
            "all_untouched_baseline_accuracy": negatives / (positives + negatives),
            "balanced_accuracy": (tp / positives + tn / negatives) / 2 if positives and negatives else None,
            "edited_precision": tp / (tp + fp) if tp + fp else 0.0,
            "edited_recall": tp / positives if positives else None,
            "edited_f1": 2 * tp / (2 * tp + fp + fn) if 2 * tp + fp + fn else 0.0,
            "tp": tp, "tn": tn, "fp": fp, "fn": fn}


@torch.inference_mode()
def evaluate(model, dataset, indices, languages, device, batch_size, positive_weight):
    model.eval()
    totals = defaultdict(Counter)
    for offset in range(0, len(indices), batch_size):
        selected = indices[offset:offset + batch_size]
        values = tensors(dataset, selected, device)
        logits = model(values["tokens"], values["segments"])
        numerator, mass, unweighted = loss_parts(logits, values["labels"], positive_weight)
        logits, labels = logits.cpu(), values["labels"].cpu()
        if not torch.isfinite(logits).all():
            raise ValueError("Nonfinite edit validation logits")
        nums, masses, plain = (item.cpu().tolist() for item in (numerator, mass, unweighted))
        for i, index in enumerate(selected):
            valid = labels[i] != IGNORE
            expected = labels[i][valid].bool()
            predicted = logits[i][valid] >= 0
            stats = {"rows": 1, "numerator": nums[i], "mass": masses[i], "unweighted": plain[i],
                     "tp": int((predicted & expected).sum()), "tn": int((~predicted & ~expected).sum()),
                     "fp": int((predicted & ~expected).sum()), "fn": int((~predicted & expected).sum())}
            totals["overall"].update(stats)
            totals[languages[index]].update(stats)
    return {"overall": finish_metrics(totals.pop("overall")),
            "by_language": {key: finish_metrics(value) for key, value in sorted(totals.items())}}


def validation_selection(directory, dataset, config):
    limit = config["pretraining"]["validation_rows"] or len(dataset)
    limit = min(limit, len(dataset))
    indices = sorted(random.Random(config["training"]["seed"] + 7103).sample(range(len(dataset)), limit))
    wanted = set(indices)
    languages = {}
    with (directory / "pretraining/validation.rows.jsonl").open(encoding="utf-8") as stream:
        for index, line in enumerate(stream):
            if index in wanted:
                languages[index] = json.loads(line)["language"]
    if len(languages) != len(indices):
        raise ValueError("Validation metadata does not cover the frozen selection")
    return indices, languages


def pretrain(data, run, config, device_name="cpu", resume=False, stop_after=None):
    data, run = Path(data), Path(run)
    settings, extra = config["training"], config["pretraining"]
    if stop_after is not None and not 1 <= stop_after <= settings["steps"]:
        raise ValueError("stop-after must be inside the configured run budget")
    if not resume and run.exists():
        raise ValueError("Pretraining run already exists; use --resume or choose a fresh run")
    verify(data, "si-acceptability-bulk-v1")
    edit_manifest = read_json(data / "pretraining/manifest.json")
    weak_manifest = read_json(data / "weak-model-data/manifest.json")
    tokenizer = Tokenizer.load(data / "tokenizer.json")
    if tokenizer.vocab_size != config["model"]["vocab_size"] or edit_manifest["max_tokens"] != config["model"]["max_tokens"] or \
            weak_manifest["model"] != config["model"] or edit_manifest["tokenizer_sha256"] != file_digest(data / "tokenizer.json") or \
            file_digest(data / "weak-model-data/tokenizer.json") != file_digest(data / "tokenizer.json"):
        raise ValueError("Pretraining architecture or shared tokenizer differs from the frozen data")
    device = device_for(device_name)
    torch.set_num_threads(settings["threads"])
    random.seed(settings["seed"])
    torch.manual_seed(settings["seed"])
    training = EditDataset(data / "pretraining", "train")
    validation = EditDataset(data / "pretraining", "validation")
    positives, negatives = int((training.labels == 1).sum()), int((training.labels == 0).sum())
    if not positives or not negatives:
        raise ValueError("Pretraining requires both edited and untouched training targets")
    weight = min(negatives / positives, extra["positive_weight_cap"])
    indices, languages = validation_selection(data, validation, config)
    identity = {"stage": "edit-pretraining", "data": file_digest(data / "manifest.json"), "config": digest(config),
                "code": code_identity(), "torch": str(torch.__version__), "python": platform.python_version(),
                "device": str(device), "threads": torch.get_num_threads(), "validation_indices": digest(indices)}
    previous = load_edit_checkpoint(run / "last.pt") if resume else None
    if previous and previous["identity"] != identity:
        raise ValueError("Strict pretraining resume requires identical code, data, configuration, environment and validation selection")
    if previous and previous["stopped_early"]:
        raise ValueError("This run early-stopped; use its best encoder for fine-tuning or start a new experiment")
    target = stop_after or settings["steps"]
    if previous and target < previous["step"]:
        raise ValueError("Cannot resume backwards")
    model = EditDetectionModel(config["model"]).to(device)
    optimizer = torch.optim.AdamW(model.parameters(), lr=settings["learning_rate"], weight_decay=settings["weight_decay"])
    start, best, bad, history, last_metrics, last_batch = 0, None, 0, [], None, None
    if previous:
        model.load_state_dict(previous["model"], strict=True)
        optimizer.load_state_dict(previous["optimizer"])
        start, best, bad = previous["step"], previous["best_validation_loss"], previous["bad_evaluations"]
        history, last_metrics, last_batch = previous["events"], previous["last_validation"], previous["last_batch_loss"]
        random.setstate(previous["python_rng"])
        torch.set_rng_state(previous["torch_rng"])
        if device.type == "mps":
            torch.mps.set_rng_state(previous["mps_rng"])
    lineage = previous["lineage"] if previous else {"source_provenance": read_json(data / "provenance.json"),
                                                   "bulk_manifest_sha256": identity["data"]}
    run.mkdir(parents=True, exist_ok=resume)
    write_json(run / "config.json", config)
    tokenizer.save(run / "tokenizer.json")
    write_json(run / "provenance.json", lineage)
    print(json.dumps({"stage": "edit-pretraining", "device": str(device), "training_rows": len(training),
                      "validation_rows": len(indices), "positive_weight": weight, "start_step": start,
                      "training_all_untouched_accuracy": negatives / (negatives + positives)}), flush=True)
    stopped, actual = False, start
    for step in range(start + 1, target + 1):
        model.train()
        selected = torch.randint(len(training), (settings["batch_size"],)).tolist()
        values = tensors(training, selected, device)
        for group in optimizer.param_groups:
            group["lr"] = learning_rate(config, step)
        optimizer.zero_grad(set_to_none=True)
        loss = objective(model(values["tokens"], values["segments"]), values["labels"], weight)
        if not torch.isfinite(loss):
            raise ValueError("Nonfinite edit training loss; last saved state preserved")
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), settings["gradient_clip"], error_if_nonfinite=True)
        optimizer.step()
        actual, last_batch = step, float(loss.detach())
        if step % extra["log_every"] == 0:
            print(json.dumps({"stage": "edit-training", "step": step, "batch_loss": last_batch,
                              "learning_rate": optimizer.param_groups[0]["lr"]}), flush=True)
        due = step % settings["evaluate_every"] == 0 or step == settings["steps"]
        improved = False
        if due:
            last_metrics = evaluate(model, validation, indices, languages, device, settings["batch_size"], weight)
            measured = last_metrics["overall"]["balanced_loss"]
            if not math.isfinite(measured):
                raise ValueError("Nonfinite edit validation loss")
            improved = best is None or measured < best
            best = measured if improved else best
            bad = 0 if improved else bad + 1
            stopped = bool(extra["early_stopping_patience"] and bad >= extra["early_stopping_patience"])
            event = {"step": step, "batch_loss": last_batch, "validation": last_metrics, "bad_evaluations": bad}
            history.append(event)
            print(json.dumps({"stage": "edit-validation", **event}), flush=True)
        if due or step == target:
            checkpoint = {"format": "si-acceptability-edit-checkpoint-v1", "config": config, "identity": identity,
                          "tokenizer": tokenizer.to_dict(), "step": step, "model": model.state_dict(),
                          "optimizer": optimizer.state_dict(), "best_validation_loss": best, "bad_evaluations": bad,
                          "stopped_early": stopped, "last_validation": last_metrics, "last_batch_loss": last_batch,
                          "events": history, "lineage": lineage, "positive_weight": weight,
                          "naturalness_holdouts": {name: weak_manifest["files"][name] for name in ("validation.jsonl", "test.jsonl")},
                          "python_rng": random.getstate(), "torch_rng": torch.get_rng_state(),
                          "mps_rng": torch.mps.get_rng_state() if device.type == "mps" else None}
            save_checkpoint(run / "last.pt", checkpoint)
            if improved:
                save_checkpoint(run / "best.pt", checkpoint)
        if stopped:
            break
    result = {"step": actual, "planned_steps": settings["steps"], "device": str(device), "stopped_early": stopped,
              "best_validation_loss": best, "last_batch_loss": last_batch, "events": history}
    write_json(run / "training-summary.json", result)
    return result


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--data", type=Path, required=True)
    parser.add_argument("--run", type=Path, required=True)
    parser.add_argument("--config", type=Path, default=ROOT / "configs/pretrain-v1.json")
    parser.add_argument("--device", choices=("cpu", "mps", "auto"), default="cpu")
    parser.add_argument("--resume", action="store_true")
    parser.add_argument("--stop-after", type=int)
    args = parser.parse_args()
    result = pretrain(args.data, args.run, load_config(args.config), args.device, args.resume, args.stop_after)
    print(json.dumps({key: value for key, value in result.items() if key != "events"}, sort_keys=True))

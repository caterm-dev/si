"""Separate, explicit stages for the offline acceptability classifier."""

import argparse
import json
from pathlib import Path
import shutil
import tempfile

import torch

from .common import ROOT, file_digest, load_config, write_json
from .data import load_data, prepare
from .model import parameter_report
from .runtime import device_for, load_checkpoint, probabilities, report, restore
from .train import save_checkpoint, train


def emit(value):
    print(json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False))


def export(checkpoint_path, output):
    output = Path(output)
    if output.exists():
        raise ValueError("Export already exists; choose a fresh directory")
    checkpoint = load_checkpoint(checkpoint_path)
    payload = {key: checkpoint[key] for key in ("format", "config", "identity", "data_files", "tokenizer",
                                               "step", "lineage", "model")}
    payload["model"] = {key: value.detach().cpu().float() for key, value in checkpoint["model"].items()}
    output.parent.mkdir(parents=True, exist_ok=True)
    staging = Path(tempfile.mkdtemp(prefix=f".{output.name}.", dir=output.parent))
    try:
        save_checkpoint(staging / "model.pt", payload)
        manifest = {"format": "si-acceptability-export-v1", "weights_sha256": file_digest(staging / "model.pt"),
                    "step": payload["step"], "identity": payload["identity"], "lineage": payload["lineage"],
                    "precision": "float32", "runtime": "PyTorch only; Rust/app integration is not implemented"}
        write_json(staging / "manifest.json", manifest)
        staging.rename(output)
    finally:
        if staging.exists():
            shutil.rmtree(staging)
    return manifest


def evaluate(checkpoint_path, data_path, split, device_name, baseline=None):
    manifest, _, all_rows = load_data(data_path)
    rows = all_rows[split]
    device = device_for(device_name)
    checkpoint = load_checkpoint(checkpoint_path)
    model, tokenizer = restore(checkpoint, device)
    scores = probabilities(model, tokenizer, rows, device)
    result = {"split": split, "data_identity": manifest["identity"], "step": checkpoint["step"],
              "decision": checkpoint["config"]["decision"],
              **report(rows, scores, checkpoint["config"]["decision"])}
    if baseline:
        old = load_checkpoint(baseline)
        old_model, old_tokenizer = restore(old, device)
        old_scores = probabilities(old_model, old_tokenizer, rows, device)
        result["baseline"] = report(rows, old_scores, old["config"]["decision"])
        comparable = [(row, new, previous) for row, new, previous in zip(rows, scores, old_scores)
                      if new is not None and previous is not None]
        def changes(selected):
            return {"comparable": len(selected),
                    "fixed": sum((previous >= 0.5) != bool(row["label"]) and (new >= 0.5) == bool(row["label"])
                                 for row, new, previous in selected),
                    "regressed": sum((previous >= 0.5) == bool(row["label"]) and (new >= 0.5) != bool(row["label"])
                                     for row, new, previous in selected)}
        result["comparison_at_0_5"] = {"overall": changes(comparable), "by_language": {
            language: changes([item for item in comparable if item[0]["language"] == language])
            for language in sorted({row["language"] for row in rows})}}
    return result


def infer(checkpoint_path, context, text, device_name):
    checkpoint = load_checkpoint(checkpoint_path)
    device = device_for(device_name)
    model, tokenizer = restore(checkpoint, device)
    score = probabilities(model, tokenizer, [{"context": context, "text": text}], device)[0]
    if score is None:
        return {"score": None, "judgment": "abstain", "reason": "empty_or_over_budget_candidate"}
    decision = checkpoint["config"]["decision"]
    judgment = "unacceptable" if score < decision["reject_below"] else (
        "acceptable" if score >= decision["accept_above"] else "uncertain")
    return {"score": score, "judgment": judgment, "calibration": "Thresholds require independent validation"}


def parser():
    result = argparse.ArgumentParser(description=__doc__)
    sub = result.add_subparsers(dest="command", required=True)
    size = sub.add_parser("size", help="Report parameter/storage arithmetic without training")
    size.add_argument("--config", type=Path, default=ROOT / "configs/base.json")
    data = sub.add_parser("prepare", help="Validate explicit labeled JSONL and freeze grouped data")
    data.add_argument("--input", type=Path, action="append", required=True)
    data.add_argument("--provenance", type=Path, required=True)
    data.add_argument("--output", type=Path, required=True)
    data.add_argument("--config", type=Path, default=ROOT / "configs/base.json")
    data.add_argument("--tokenizer", type=Path, help="Freeze the previous tokenizer for continuation")
    training = sub.add_parser("train", help="Start supervised training or strictly resume an existing run")
    training.add_argument("--data", type=Path, required=True)
    training.add_argument("--run", type=Path, required=True)
    training.add_argument("--config", type=Path, default=ROOT / "configs/base.json")
    training.add_argument("--device", choices=("cpu", "mps", "auto"), default="cpu")
    mode = training.add_mutually_exclusive_group()
    mode.add_argument("--resume", action="store_true")
    mode.add_argument("--init", type=Path, help="New optimizer/run from compatible old weights")
    mode.add_argument("--pretrained-encoder", type=Path, help="Transfer only the edit-pretrained encoder; initialize a new sentence head")
    training.add_argument("--stop-after", type=int, help="Checkpoint early without changing the planned run budget")
    evaluation = sub.add_parser("evaluate", help="Report held-out metrics and optional baseline regressions")
    evaluation.add_argument("--checkpoint", type=Path, required=True)
    evaluation.add_argument("--data", type=Path, required=True)
    evaluation.add_argument("--split", choices=("validation", "test"), default="validation")
    evaluation.add_argument("--device", choices=("cpu", "mps", "auto"), default="cpu")
    evaluation.add_argument("--baseline", type=Path)
    evaluation.add_argument("--report", type=Path)
    inference = sub.add_parser("infer", help="Judge one explicit text, without echoing the source")
    inference.add_argument("--checkpoint", type=Path, required=True)
    inference.add_argument("--text", required=True)
    inference.add_argument("--context", default="")
    inference.add_argument("--device", choices=("cpu", "mps", "auto"), default="cpu")
    exporting = sub.add_parser("export", help="Export FP32 PyTorch inference weights without optimizer state")
    exporting.add_argument("--checkpoint", type=Path, required=True)
    exporting.add_argument("--output", type=Path, required=True)
    return result


def main():
    args = parser().parse_args()
    try:
        if args.command == "size":
            value = parameter_report(load_config(args.config)["model"])
        elif args.command == "prepare":
            value = prepare(args.input, args.provenance, args.output, load_config(args.config), args.tokenizer)
        elif args.command == "train":
            value = train(args.data, args.run, load_config(args.config), args.device, args.resume, args.init, args.stop_after, args.pretrained_encoder)
        elif args.command == "evaluate":
            value = evaluate(args.checkpoint, args.data, args.split, args.device, args.baseline)
            if args.report:
                write_json(args.report, value)
        elif args.command == "infer":
            value = infer(args.checkpoint, args.context, args.text, args.device)
        else:
            value = export(args.checkpoint, args.output)
        emit(value)
    except (ValueError, KeyError, OSError) as error:
        raise SystemExit(f"Acceptability stage failed: {error}") from error


if __name__ == "__main__":
    main()

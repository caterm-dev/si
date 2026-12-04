"""Explicit supervised training, strict resume and separate weight initialization."""

import json
from pathlib import Path
import random

import torch
from torch.nn import functional as F

from .common import code_identity, digest, file_digest, read_json, write_json
from .checkpoint import initialize_encoder, load_edit_checkpoint, save_checkpoint
from .data import batch, load_data
from .model import AcceptabilityModel
from .runtime import device_for, load_checkpoint, validation_loss


def train(data_path, run, config, device_name="cpu", resume=False, initialize=None, stop_after=None, pretrained_encoder=None):
    if sum(bool(mode) for mode in (resume, initialize, pretrained_encoder)) > 1:
        raise ValueError("Resume and weight initialization are separate operations")
    manifest, tokenizer, rows = load_data(data_path)
    if manifest["model"] != config["model"]:
        raise ValueError("Prepared model configuration differs; prepare a matching fresh bundle")
    device = device_for(device_name)
    settings = config["training"]
    torch.set_num_threads(settings["threads"])
    random.seed(settings["seed"])
    torch.manual_seed(settings["seed"])
    run = Path(run)
    identity = {"config": digest(config), "data": manifest["identity"], "code": code_identity(),
                "torch": str(torch.__version__), "device": str(device), "threads": torch.get_num_threads()}
    if stop_after is not None and (stop_after <= 0 or stop_after > settings["steps"]):
        raise ValueError("stop-after must be in 1..configured steps")
    target = stop_after or settings["steps"]
    previous = None
    if resume:
        previous = load_checkpoint(run / "last.pt")
        if previous["identity"] != identity:
            raise ValueError("Strict resume requires unchanged code, configuration, data, device and PyTorch")
        if target < previous["step"]:
            raise ValueError("Cannot resume backwards")
    elif run.exists():
        raise ValueError("Run directory already exists; use --resume or choose a fresh directory")
    initial = load_checkpoint(initialize) if initialize else None
    if initial and (initial["config"]["model"] != config["model"] or initial["tokenizer"] != tokenizer.to_dict()):
        raise ValueError("Initialization requires identical model configuration and frozen tokenizer")
    if initial and any(initial["data_files"].get(f"{split}.jsonl") != manifest["files"][f"{split}.jsonl"]
                       for split in ("validation", "test")):
        raise ValueError("Continuation requires unchanged held-out validation/test files")
    model = AcceptabilityModel(config["model"]).to(device)
    if previous or initial:
        model.load_state_dict((previous or initial)["model"], strict=True)
    pretrained = load_edit_checkpoint(pretrained_encoder) if pretrained_encoder else None
    if pretrained:
        initialize_encoder(model, pretrained, tokenizer, manifest)
    optimizer = torch.optim.AdamW(model.parameters(), lr=settings["learning_rate"], weight_decay=settings["weight_decay"])
    start, best = 0, float("inf")
    if previous:
        optimizer.load_state_dict(previous["optimizer"])
        start, best = previous["step"], previous["best_validation_loss"]
        random.setstate(previous["python_rng"])
        torch.set_rng_state(previous["torch_rng"])
        if device.type == "mps":
            torch.mps.set_rng_state(previous["mps_rng"])
    lineage = previous["lineage"] if previous else {
        "parent_checkpoint_sha256": file_digest(Path(initialize) / "model.pt" if Path(initialize).is_dir()
                                                 else initialize) if initialize else None,
        "source_provenance": read_json(Path(data_path) / "provenance.json"),
        "parent_lineage": initial["lineage"] if initial else None}
    if pretrained:
        lineage["pretrained_encoder"] = {"sha256": file_digest(pretrained_encoder), "step": pretrained["step"],
                                          "identity": pretrained["identity"], "lineage": pretrained["lineage"]}
    run.mkdir(parents=True, exist_ok=resume)
    write_json(run / "config.json", config)
    tokenizer.save(run / "tokenizer.json")
    write_json(run / "provenance.json", {"data_identity": manifest["identity"], **lineage})
    events = []
    last_loss = None
    for step in range(start + 1, target + 1):
        model.train()
        indices = torch.randint(len(rows["train"]), (settings["batch_size"],)).tolist()
        selected = [rows["train"][index] for index in indices]
        tokens, segments = batch(selected, tokenizer, config["model"]["max_tokens"], device)
        labels = torch.tensor([row["label"] for row in selected], dtype=torch.float32, device=device)
        optimizer.zero_grad(set_to_none=True)
        loss = F.binary_cross_entropy_with_logits(model(tokens, segments), labels)
        if not torch.isfinite(loss):
            raise ValueError("Nonfinite training loss; last saved checkpoint preserved")
        loss.backward()
        torch.nn.utils.clip_grad_norm_(model.parameters(), settings["gradient_clip"], error_if_nonfinite=True)
        optimizer.step()
        last_loss = float(loss.detach())
        if step % settings["evaluate_every"] == 0 or step == target:
            measured = validation_loss(model, tokenizer, rows["validation"], device, settings["batch_size"])
            if not torch.isfinite(torch.tensor(measured)):
                raise ValueError("Nonfinite validation loss")
            improved = measured < best
            best = min(best, measured)
            checkpoint = {"format": "si-acceptability-checkpoint-v1", "config": config,
                          "identity": identity, "data_files": manifest["files"], "tokenizer": tokenizer.to_dict(),
                          "step": step, "best_validation_loss": best, "lineage": lineage,
                          "model": model.state_dict(),
                          "optimizer": optimizer.state_dict(), "python_rng": random.getstate(),
                          "torch_rng": torch.get_rng_state(),
                          "mps_rng": torch.mps.get_rng_state() if device.type == "mps" else None}
            save_checkpoint(run / "last.pt", checkpoint)
            if improved:
                save_checkpoint(run / "best.pt", checkpoint)
            event = {"step": step, "train_loss": last_loss, "validation_loss": measured}
            events.append(event)
            print(json.dumps(event), flush=True)
    # No source text is written to training reports.
    result = {"step": target, "device": str(device), "last_training_loss": last_loss,
              "best_validation_loss": best, "events_this_invocation": events}
    write_json(run / "training-summary.json", result)
    return result

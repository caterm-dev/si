from contextlib import redirect_stdout
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import torch

from llm.acceptability.bulk_dataset import IGNORE, Writer, encode_example
from llm.acceptability.checkpoint import initialize_encoder, load_edit_checkpoint
from llm.acceptability.collect import write_jsonl
from llm.acceptability.common import ROOT, file_digest, read_json, write_json
from llm.acceptability.data import load_data, prepare
from llm.acceptability.model import AcceptabilityModel, EditDetectionModel
from llm.acceptability.pretrain import evaluate, learning_rate, load_config, objective, pretrain
from llm.acceptability.runtime import load_checkpoint
from llm.acceptability.train import train
from llm.pinyin_to_text.tokenizer import Tokenizer


class PretrainingTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.config = load_config(ROOT / "configs/pretrain-v1.json")
        self.config["model"] = read_json(ROOT / "configs/smoke.json")["model"]
        self.config["training"].update(steps=6, batch_size=4, evaluate_every=3, learning_rate=0.003)
        self.config["pretraining"].update(warmup_steps=2, validation_rows=4, early_stopping_patience=0, log_every=3)
        torch.set_num_threads(2)

    def dataset(self):
        root = self.root / "data"
        root.mkdir()
        tokenizer = Tokenizer(512, [])
        tokenizer.save(root / "tokenizer.json")
        provenance = {"sources": {"si-authored-synthetic": {"origin": "Synthetic test", "license": "GPL-3.0-only"}}}
        write_json(root / "provenance.json", provenance)
        natural = {key: self.config[key] for key in ("model", "training", "decision")}
        prepare([ROOT / "fixtures/synthetic.jsonl"], root / "provenance.json", root / "weak-model-data", natural, root / "tokenizer.json")
        edits = root / "pretraining"
        edits.mkdir()
        counts = {}
        pairs = [("we can play", "we can play"), ("we can play", "we can plays"),
                 ("they are here", "they is here"), ("books", "books")]
        for split in ("train", "validation", "test"):
            writer = Writer(edits, split)
            for original, output in pairs:
                writer.append(*encode_example(tokenizer, original, output, self.config["model"]["max_tokens"]))
            writer.close()
            counts[split] = writer.counts()
            write_jsonl(edits / f"{split}.rows.jsonl", [{"language": "en"} for _ in pairs])
        write_json(edits / "manifest.json", {"format": "si-acceptability-edit-data-v1", "splits": counts,
                   "max_tokens": self.config["model"]["max_tokens"], "tokenizer_sha256": file_digest(root / "tokenizer.json"),
                   "files": {path.name: file_digest(path) for path in edits.iterdir()}})
        write_json(root / "manifest.json", {"format": "si-acceptability-bulk-v1",
                   "files": {str(path.relative_to(root)): file_digest(path) for path in root.rglob("*") if path.is_file()}})
        return root

    def test_masked_loss_ignores_special_tokens_and_padding(self):
        labels = torch.tensor([[IGNORE, 0, 1, IGNORE], [IGNORE, 1, 0, IGNORE]])
        logits = torch.tensor([[99., -1., 1., -99.], [-99., 1., -1., 99.]], requires_grad=True)
        loss = objective(logits, labels, 4.0)
        padded = torch.nn.functional.pad(logits.detach(), (0, 5), value=999.)
        padded_labels = torch.nn.functional.pad(labels, (0, 5), value=IGNORE)
        torch.testing.assert_close(loss.detach(), objective(padded, padded_labels, 4.0))
        loss.backward()
        self.assertTrue(torch.equal(logits.grad[:, (0, 3)], torch.zeros(2, 2)))
        with self.assertRaises(ValueError):
            objective(torch.zeros(1, 2), torch.full((1, 2), IGNORE), 4.0)

    def test_schedule_and_pretraining_configuration_validation(self):
        self.assertLess(learning_rate(self.config, 1), learning_rate(self.config, 2))
        self.assertGreater(learning_rate(self.config, 2), learning_rate(self.config, 6))
        invalid = copy.deepcopy(self.config)
        invalid["pretraining"]["minimum_lr_ratio"] = float("nan")
        path = self.root / "invalid.json"
        path.write_text(json.dumps(invalid))
        with self.assertRaises(ValueError):
            load_config(path)

    def test_cpu_resume_matches_even_when_stop_is_between_evaluations(self):
        data = self.dataset()
        with redirect_stdout(io.StringIO()):
            pretrain(data, self.root / "full", self.config)
            pretrain(data, self.root / "partial", self.config, stop_after=2)
            partial = load_edit_checkpoint(self.root / "partial/last.pt")
            self.assertIsNone(partial["best_validation_loss"])
            self.assertFalse((self.root / "partial/best.pt").exists())
            pretrain(data, self.root / "partial", self.config, resume=True)
        full = load_edit_checkpoint(self.root / "full/last.pt")
        resumed = load_edit_checkpoint(self.root / "partial/last.pt")
        for key, value in full["model"].items():
            torch.testing.assert_close(value, resumed["model"][key], atol=0, rtol=0)
        self.assertEqual(full["events"], resumed["events"])
        torch.testing.assert_close(full["torch_rng"], resumed["torch_rng"], atol=0, rtol=0)
        changed = copy.deepcopy(self.config)
        changed["training"]["learning_rate"] /= 2
        with self.assertRaises(ValueError):
            pretrain(data, self.root / "partial", changed, resume=True)

    def test_encoder_transfer_keeps_new_sentence_head_and_binds_holdouts(self):
        data = self.dataset()
        with redirect_stdout(io.StringIO()):
            pretrain(data, self.root / "pretrain", self.config)
        checkpoint = load_edit_checkpoint(self.root / "pretrain/best.pt")
        manifest, tokenizer, _ = load_data(data / "weak-model-data")
        sentence = AcceptabilityModel(self.config["model"])
        head = {key: value.clone() for key, value in sentence.head.state_dict().items()}
        initialize_encoder(sentence, checkpoint, tokenizer, manifest)
        for key, value in head.items():
            torch.testing.assert_close(value, sentence.head.state_dict()[key], atol=0, rtol=0)
        for key, value in sentence.state_dict().items():
            if not key.startswith("head."):
                torch.testing.assert_close(value, checkpoint["model"][key], atol=0, rtol=0)
        wrong = copy.deepcopy(manifest)
        wrong["files"]["validation.jsonl"] = "wrong"
        with self.assertRaises(ValueError):
            initialize_encoder(sentence, checkpoint, tokenizer, wrong)
        with self.assertRaises(ValueError):
            initialize_encoder(sentence, checkpoint, Tokenizer(512, ["甲"]), manifest)
        config = {key: copy.deepcopy(self.config[key]) for key in ("model", "training", "decision")}
        config["training"].update(steps=1, evaluate_every=1)
        with redirect_stdout(io.StringIO()):
            train(data / "weak-model-data", self.root / "finetune", config,
                  pretrained_encoder=self.root / "pretrain/best.pt")
        fine = load_checkpoint(self.root / "finetune/last.pt")
        self.assertIn("pretrained_encoder", fine["lineage"])
        self.assertFalse(any(key.startswith("edit_head.") for key in fine["model"]))
        with self.assertRaises(ValueError):
            load_checkpoint(self.root / "pretrain/last.pt")
        with self.assertRaises(ValueError):
            load_edit_checkpoint(self.root / "finetune/last.pt")

    def test_validation_does_not_change_training_rng_and_reports_both_classes(self):
        from llm.acceptability.bulk_dataset import EditDataset
        data = self.dataset()
        dataset = EditDataset(data / "pretraining", "validation")
        model = EditDetectionModel(self.config["model"])
        state = torch.get_rng_state().clone()
        result = evaluate(model, dataset, [0, 1, 2, 3], {i: "en" for i in range(4)}, "cpu", 2, 4.0)
        torch.testing.assert_close(state, torch.get_rng_state(), atol=0, rtol=0)
        self.assertGreater(result["overall"]["tokens"], 0)
        self.assertIn("edited_f1", result["overall"])
        self.assertIn("all_untouched_baseline_accuracy", result["overall"])

    def test_early_stopping_preserves_best_and_last(self):
        data = self.dataset()
        config = copy.deepcopy(self.config)
        config["training"]["evaluate_every"] = 1
        config["pretraining"]["early_stopping_patience"] = 1
        fixed = {"overall": {"balanced_loss": 0.5}, "by_language": {}}
        with patch("llm.acceptability.pretrain.evaluate", return_value=fixed), redirect_stdout(io.StringIO()):
            result = pretrain(data, self.root / "early", config)
        self.assertTrue(result["stopped_early"])
        self.assertEqual(result["step"], 2)
        self.assertEqual(load_edit_checkpoint(self.root / "early/best.pt")["step"], 1)
        self.assertEqual(load_edit_checkpoint(self.root / "early/last.pt")["step"], 2)
        with self.assertRaises(ValueError):
            pretrain(data, self.root / "early", config, resume=True)

    def test_edit_training_learns_the_supplied_toy_labels(self):
        self.config["model"]["dropout"] = 0.0
        self.config["training"].update(steps=60, evaluate_every=30)
        data = self.dataset()
        with redirect_stdout(io.StringIO()):
            pretrain(data, self.root / "learn", self.config)
        checkpoint = load_edit_checkpoint(self.root / "learn/best.pt")
        self.assertLess(checkpoint["last_validation"]["overall"]["balanced_loss"], 0.4)
        self.assertGreater(checkpoint["last_validation"]["overall"]["edited_f1"], 0.7)


if __name__ == "__main__":
    unittest.main()

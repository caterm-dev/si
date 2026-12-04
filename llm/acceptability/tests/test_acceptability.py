from contextlib import redirect_stdout
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest

import torch
from torch.nn import functional as F

from llm.pinyin_to_text.tokenizer import BOS, EOS, PAD, Tokenizer
from llm.acceptability.cli import evaluate, export, infer
from llm.acceptability.common import ROOT, load_config, read_json
from llm.acceptability.data import batch, load_data, pack, prepare, validate_rows
from llm.acceptability.model import AcceptabilityModel, parameter_report
from llm.acceptability.runtime import load_checkpoint, metrics, probabilities, restore
from llm.acceptability.train import train


class AcceptabilityTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.config = load_config(ROOT / "configs/smoke.json")
        torch.set_num_threads(2)
        torch.manual_seed(12)
        self.rows = [json.loads(line) for line in (ROOT / "fixtures/synthetic.jsonl").read_text().splitlines()]
        self.provenance = read_json(ROOT / "fixtures/provenance.json")

    def prepare(self, name="data", config=None, rows=None, tokenizer=None):
        source = self.root / f"{name}.jsonl"
        source.write_text("".join(json.dumps(row, ensure_ascii=False) + "\n" for row in (rows or self.rows)), encoding="utf-8")
        output = self.root / name
        prepare([source], ROOT / "fixtures/provenance.json", output, config or self.config, tokenizer)
        return output

    def trained(self, steps=6):
        self.config["training"].update(steps=steps, evaluate_every=steps)
        data = self.prepare()
        with redirect_stdout(io.StringIO()):
            train(data, self.root / "run", self.config)
        return data, self.root / "run/last.pt"

    def test_config_rejects_nan_invalid_heads_and_extra_keys(self):
        for mutate in (lambda c: c["model"].update(dropout=float("nan")),
                       lambda c: c["model"].update(heads=3),
                       lambda c: c["decision"].update(reject_below=0.9),
                       lambda c: c.update(unknown=1)):
            config = copy.deepcopy(self.config)
            mutate(config)
            path = self.root / "invalid.json"
            path.write_text(json.dumps(config))
            with self.assertRaises(ValueError):
                load_config(path)

    def test_base_parameter_storage_report(self):
        result = parameter_report(load_config(ROOT / "configs/base.json")["model"])
        self.assertGreater(result["parameters"], 6_000_000)
        self.assertLess(result["parameters"], 8_000_000)
        self.assertEqual(result["fp16_weight_bytes"], result["parameters"] * 2)

    def test_decision_metrics_distinguish_errors_uncertainty_and_abstention(self):
        rows = [{"label": label} for label in (1, 0, 1, 0, 1)]
        result = metrics(rows, [0.1, 0.9, 0.6, 0.4, None], self.config["decision"])
        self.assertEqual(result["abstained"], 1)
        self.assertEqual(result["false_rejections"], 1)
        self.assertEqual(result["false_acceptances"], 1)
        self.assertEqual(result["uncertain"], 2)
        self.assertEqual(result["accuracy_at_0_5"], 0.5)

    def test_base_model_full_budget_forward_and_backward(self):
        model = AcceptabilityModel(load_config(ROOT / "configs/base.json")["model"])
        tokens = torch.randint(4, 260, (2, 128))
        tokens[:, 0] = BOS
        segments = torch.zeros_like(tokens)
        segments[:, 64:] = 1
        loss = F.binary_cross_entropy_with_logits(model(tokens, segments), torch.tensor([1.0, 0.0]))
        loss.backward()
        self.assertTrue(torch.isfinite(loss))
        self.assertTrue(all(parameter.grad is not None and torch.isfinite(parameter.grad).all()
                            for parameter in model.parameters()))

    def test_full_attention_padding_and_independent_batch_scores(self):
        tokenizer = Tokenizer(512, list("甲乙丙"))
        model = AcceptabilityModel(self.config["model"]).eval()
        row = {"context": "甲", "text": "乙"}
        tokens, segments = batch([row], tokenizer, 96, "cpu")
        with torch.inference_mode():
            original = model(tokens, segments)
            changed = tokens.clone()
            changed[0, -2] = tokenizer.encode("丙")[1]
            self.assertGreater(float((model(changed, segments) - original).abs()), 1e-7)
            torch.testing.assert_close(original, model(F.pad(tokens, (0, 5), value=PAD), F.pad(segments, (0, 5))), atol=1e-6, rtol=1e-5)
        alone = probabilities(model, tokenizer, [row], "cpu")[0]
        together = probabilities(model, tokenizer, [row, {"text": "丙" * 30}], "cpu")[0]
        self.assertAlmostEqual(alone, together, places=6)

    def test_scalar_safe_context_truncation_and_complete_candidate(self):
        tokenizer = Tokenizer(512, [])
        tokens, segments = pack(tokenizer, "z🧪", "A", 6)
        self.assertEqual(tokens, [BOS, EOS, *tokenizer.encode("A")[1:-1], EOS])
        text = "Üu:e\u0301𠮷"
        tokens, segments = pack(tokenizer, "old", text, 96)
        selected = [token for token, segment in zip(tokens, segments) if segment]
        self.assertEqual(tokenizer.decode(selected), text)
        self.assertEqual(tokenizer.decode(tokenizer.encode(text)), text)
        with self.assertRaises(ValueError):
            pack(tokenizer, "", text, 5)

    def test_group_leakage_conflicting_labels_and_normalized_leakage_rejected(self):
        for field, value in (("group", "tea"), ("text", "我想喝茶。")):
            rows = copy.deepcopy(self.rows)
            rows[6][field] = value
            with self.assertRaises(ValueError):
                validate_rows(rows, self.provenance)
        rows = copy.deepcopy(self.rows)
        rows[3]["text"] = rows[2]["text"]
        with self.assertRaises(ValueError):
            validate_rows(rows, self.provenance)
        rows = copy.deepcopy(self.rows)
        rows[8]["text"] = "  i CAN read. "
        with self.assertRaises(ValueError):
            validate_rows(rows, self.provenance)

    def test_train_only_vocabulary_and_immutable_checksums(self):
        data = self.prepare()
        _, tokenizer, _ = load_data(data)
        self.assertNotIn("蝶", tokenizer.characters)
        self.assertIn("茶", tokenizer.characters)
        with self.assertRaises(ValueError):
            prepare([ROOT / "fixtures/synthetic.jsonl"], ROOT / "fixtures/provenance.json", data, self.config)
        (data / "test.jsonl").write_text("modified")
        with self.assertRaises(ValueError):
            load_data(data)

    def test_cpu_resume_is_bitwise_equal_with_dropout(self):
        self.config["training"].update(steps=6, evaluate_every=3)
        data = self.prepare()
        with redirect_stdout(io.StringIO()):
            train(data, self.root / "full", self.config)
            train(data, self.root / "partial", self.config, stop_after=3)
            train(data, self.root / "partial", self.config, resume=True)
        full = load_checkpoint(self.root / "full/last.pt")
        resumed = load_checkpoint(self.root / "partial/last.pt")
        for key in full["model"]:
            torch.testing.assert_close(full["model"][key], resumed["model"][key], rtol=0, atol=0)
        self.assertEqual(full["best_validation_loss"], resumed["best_validation_loss"])
        torch.testing.assert_close(full["torch_rng"], resumed["torch_rng"], rtol=0, atol=0)
        changed = copy.deepcopy(self.config)
        changed["training"]["learning_rate"] *= 0.5
        with self.assertRaises(ValueError):
            train(data, self.root / "partial", changed, resume=True)

    def test_training_learns_and_continuation_preserves_heldout_files(self):
        data, checkpoint = self.trained(40)
        value = load_checkpoint(checkpoint)
        model, tokenizer = restore(value, "cpu")
        rows = load_data(data)[2]["train"]
        scores = probabilities(model, tokenizer, rows, "cpu")
        self.assertTrue(all((score >= 0.5) == bool(row["label"]) for row, score in zip(rows, scores)))
        next_config = copy.deepcopy(self.config)
        next_config["training"].update(steps=2, evaluate_every=2, learning_rate=0.0001)
        rows = copy.deepcopy(self.rows)
        rows.append({**rows[0], "id": "extra-positive", "group": "extra", "text": "请喝茶。"})
        new_data = self.prepare("new-data", next_config, rows, self.root / "run/tokenizer.json")
        with redirect_stdout(io.StringIO()):
            train(new_data, self.root / "continuation", next_config, initialize=checkpoint)
        self.assertEqual(load_checkpoint(self.root / "continuation/last.pt")["step"], 2)
        rows[6]["text"] = "另一个验证样本。"
        changed_data = self.prepare("changed-data", next_config, rows, self.root / "run/tokenizer.json")
        with self.assertRaises(ValueError):
            train(changed_data, self.root / "invalid-continuation", next_config, initialize=checkpoint)

    def test_export_parity_abstention_and_baseline_comparison(self):
        data, checkpoint = self.trained()
        output = self.root / "export"
        export(checkpoint, output)
        self.assertNotIn("optimizer", load_checkpoint(output))
        original = infer(checkpoint, "今天", "修复 API 超时", "cpu")
        self.assertEqual(original, infer(output, "今天", "修复 API 超时", "cpu"))
        self.assertEqual(infer(output, "", "a" * 1000, "cpu")["judgment"], "abstain")
        result = evaluate(output, data, "test", "cpu", baseline=checkpoint)
        self.assertEqual(result["comparison_at_0_5"]["overall"], {"comparable": 6, "fixed": 0, "regressed": 0})
        with (output / "model.pt").open("ab") as stream:
            stream.write(b"tampered")
        with self.assertRaises(ValueError):
            load_checkpoint(output)


if __name__ == "__main__":
    unittest.main()

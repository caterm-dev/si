import hashlib
import json
from pathlib import Path
import tempfile
import unittest

from llm.acceptability.authoring import families
from llm.acceptability.build_pilot import build, read_rows, signature, verify
from llm.acceptability.collect import collect, write_jsonl
from llm.acceptability.common import ROOT, file_digest, read_json, write_json
from llm.acceptability.data import load_data
from llm.acceptability.mine import unescape


class PilotDataTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def artifact(self, path, format_name, extra=None):
        files = {str(file.relative_to(path)): file_digest(file) for file in path.rglob("*") if file.is_file()}
        write_json(path / "manifest.json", {"format": format_name, "files": files, **(extra or {})})

    def test_word_boundaries_survive_overlap_detection_and_tsv_unescaping(self):
        self.assertNotEqual(signature("please save the file"), signature("pleases ave the file"))
        self.assertEqual(signature("  HELLO, world! "), signature("hello world"))
        self.assertEqual(unescape(r"甲\tBeta\n\\"), "甲\tBeta\n\\")

    def test_authored_families_keep_english_mixed_variants_in_one_split(self):
        groups = {}
        for family in families():
            self.assertEqual(groups.setdefault(family["group"], family["split"]), family["split"])
            for good, bad in family["pairs"]:
                self.assertNotEqual(good, bad)
        self.assertEqual(sum(len(f["pairs"]) * 2 + len(f["positives"]) for f in families()), 684)

    def test_collection_preserves_unlabeled_text_and_checks_full_source_hashes(self):
        zh = self.root / "corpus/chinese/prepared/raw-text-v2"
        en = self.root / "corpus/english/prepared/dialogue-v1"
        (zh / "lccc").mkdir(parents=True)
        (zh / "licenses").mkdir()
        (en / "bst").mkdir(parents=True)
        texts = ["今天下午我们一起去散步。", "晚上记得早点休息。", "这个办法看起来不错。"]
        (zh / "lccc/text.txt").write_text("\n".join(texts) + "\n")
        write_jsonl(zh / "lccc/documents.jsonl", [{"origin": f"row:{i + 1}/turn:0", "first_line": i + 1, "lines": 1}
                                                        for i in range(len(texts))])
        for name in ("lccc-LICENSE.txt", "lccc-DATASET_CARD.md"):
            (zh / "licenses" / name).write_text("Synthetic test notice, not acquired corpus text.\n")
        write_json(zh / "lccc/manifest.json", {"source": {
            "license_document": {"sha256": file_digest(zh / "licenses/lccc-LICENSE.txt")},
            "dataset_card": {"sha256": file_digest(zh / "licenses/lccc-DATASET_CARD.md")}},
            "files": {name: {"sha256": file_digest(zh / "lccc" / name)} for name in ("text.txt", "documents.jsonl")}})
        write_jsonl(en / "bst/train.jsonl", [
            {"group": f"train:{i}", "origin": f"train.json:{i}", "turns": [{"id": "0", "text": text}]}
            for i, text in enumerate(("That sounds like a great idea.", "Please take your time.", "I will check again tomorrow."))])
        write_json(en / "manifest.json", {"sources": [{"id": "bst", "source": {"documents": []},
            "files": {"train.jsonl": {"sha256": file_digest(en / "bst/train.jsonl")}}}]})
        output = self.root / "queue"
        result = collect(output, 2, 10, self.root)
        rows = read_rows(output / "pending.jsonl")
        self.assertEqual(len(rows), 4)
        self.assertTrue(all(row["label"] is None and row["review_status"] == "unreviewed" for row in rows))
        self.assertEqual(len({row["group"] for row in rows}), 4)
        verify(output, "si-acceptability-review-queue-v1")
        (zh / "lccc/text.txt").write_text("changed")
        with self.assertRaises(ValueError):
            collect(self.root / "bad-queue", 2, 10, self.root)

    def test_build_separates_uncertainty_pending_and_labeled_data(self):
        queue, native = self.root / "queue", self.root / "native"
        (queue / "attribution").mkdir(parents=True)
        native.mkdir()
        (queue / "attribution/license.txt").write_text("Synthetic test terms\n")
        write_json(queue / "provenance.json", {"sources": {"lccc": {"origin": "Synthetic fixture", "license": "GPL-3.0-only"}}})
        write_jsonl(queue / "pending.jsonl", [
            {"id": "review-me", "group": "corpus-a", "split": "train", "language": "zh-Hans",
             "source": "lccc", "text": "这条合成测试消息是正常表达。", "context": "", "origin": "test:1", "label": None},
            {"id": "leave-pending", "text": "另一条尚未审核的测试消息。", "label": None}])
        self.artifact(queue, "si-acceptability-review-queue-v1")
        candidates = [{"text": text, "language": "en", "label": None} for text in (
            "She can opens this archive.", "An ambiguous fragment", "Another pending alternative")]
        write_jsonl(native / "pools.jsonl", [{"id": "synthetic-query", "spelling": "synthetic", "context": "",
                                               "candidates": candidates}])
        self.artifact(native, "si-acceptability-native-pools-v1", {"resources": {}})
        source_review, native_review = self.root / "source-review.json", self.root / "native-review.json"
        write_json(source_review, {"decisions": [{"id": "review-me", "label": 1, "rationale": "Synthetic positive"}]})
        write_json(native_review, {"pools_sha256": file_digest(native / "pools.jsonl"), "decisions": [
            {"query_id": "synthetic-query", "candidate_index": i,
             "text_sha256": hashlib.sha256(candidates[i]["text"].encode()).hexdigest(),
             "label": label, "rationale": "Synthetic review"} for i, label in ((0, 0), (1, None))]})
        for name in ("recall/test.jsonl", "ranking/context.jsonl", "ranking/context-free.jsonl", "ranking/test.jsonl",
                     "regression/window-ranking.jsonl", "hard-case/case.jsonl"):
            path = self.root / "eval" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            write_jsonl(path, [{"target": "我觉得这个"}])
        output = self.root / "pilot"
        report = build(output, queue, native, ROOT / "configs/base.json", self.root, source_review, native_review)
        self.assertEqual(report["labeled"], 685)
        self.assertEqual(report["pending"], 2)
        self.assertEqual(report["uncertain"], 1)
        self.assertEqual(report["exclusions"]["external_eval_exact_overlap_excluded"], 1)
        manifest, tokenizer, rows = load_data(output / "model-data")
        self.assertEqual(sum(map(len, rows.values())), 685)
        self.assertFalse(any(signature(row["text"]) == signature("我觉得这个") for split in rows.values() for row in split))
        self.assertFalse(any(row["label"] is None for split in rows.values() for row in split))
        self.assertTrue(read_json(output / "provenance.json")["notices"])
        verify(output, "si-acceptability-pilot-v1")
        with self.assertRaises(ValueError):
            build(output, queue, native, ROOT / "configs/base.json", self.root, source_review, native_review)


if __name__ == "__main__":
    unittest.main()

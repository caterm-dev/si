from pathlib import Path
import tempfile
import unittest
from contextlib import redirect_stdout
import io

import numpy as np

from llm.acceptability.bulk_data import build, load_settings
from llm.acceptability.bulk_dataset import EditDataset, IGNORE, Writer, encode_example
from llm.acceptability.bulk_rules import changed, edit_mask, variants, weak_edits
from llm.acceptability.bulk_validate import validate
from llm.acceptability.build_pilot import read_rows, verify
from llm.acceptability.collect import split_for, write_jsonl
from llm.acceptability.common import ROOT, file_digest, read_json, write_json
from llm.acceptability.data import load_data
from llm.pinyin_to_text.tokenizer import Tokenizer


class BulkDataTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_edits_preserve_bytes_and_do_not_claim_naturalness(self):
        original = "前缀𠮷 e\u0301 test"
        value = changed(original, 2, 3, "🧪", "test")
        edit = value["edit"]
        self.assertEqual(original.encode()[edit["source_start_byte"]:edit["source_end_byte"]].decode(), "𠮷")
        self.assertEqual(value["text"].encode()[edit["output_start_byte"]:edit["output_end_byte"]].decode(), "🧪")
        self.assertFalse(value["weak_negative"])
        tokenizer = Tokenizer(512, [])
        tokens, segments, labels = encode_example(tokenizer, original, value["text"], 128)
        self.assertEqual(tokenizer.decode(tokens[2:]), value["text"])
        self.assertEqual(labels[:2] + labels[-1:], [IGNORE] * 3)
        self.assertEqual(sum(label == 1 for label in labels), 4)
        self.assertEqual(len(tokens), len(segments))
        self.assertNotIn(1, encode_example(tokenizer, original, original, 128)[2])

    def test_deterministic_variants_and_weak_rule_scope(self):
        first = variants("I can open the file.", "sample", 42, 3, {}, ["book", "door", "report"])
        self.assertEqual(first, variants("I can open the file.", "sample", 42, 3, {}, ["book", "door", "report"]))
        self.assertEqual(len({row["text"] for row in first}), len(first))
        self.assertTrue(first[0]["weak_negative"])
        self.assertTrue(all(not row["weak_negative"] for row in first[1:]))
        self.assertEqual(weak_edits('The example says "I can open it".'), [])
        self.assertEqual(weak_edits("我正在的地方"), [])
        self.assertTrue(weak_edits("我正在准备资料。"))

    def test_repeated_words_do_not_move_edit_labels_outside_the_edit(self):
        original = "abc xyz abc"
        value = changed(original, 4, 4, "abc ", "word-insertion")
        mask = edit_mask(original, value["text"], value["edit"])
        self.assertEqual(mask, [0] * 4 + [1] * 4 + [0] * 7)
        tokenizer = Tokenizer(512, [])
        _, _, labels = encode_example(tokenizer, original, value["text"], 128, value["edit"])
        self.assertEqual(labels[2:-1], mask)
        invalid = {**value["edit"], "output_end_byte": 999}
        with self.assertRaises(ValueError):
            edit_mask(original, value["text"], invalid)

    def test_memory_mapped_labels_and_padding(self):
        tokenizer = Tokenizer(512, [])
        writer = Writer(self.root, "train")
        for original, output in (("hello", "hello"), ("hello world", "hello worlds")):
            writer.append(*encode_example(tokenizer, original, output, 128))
        writer.close()
        write_json(self.root / "manifest.json", {"format": "si-acceptability-edit-data-v1",
            "splits": {"train": writer.counts()}, "files": {p.name: file_digest(p) for p in self.root.glob("*.bin")}})
        dataset = EditDataset(self.root)
        self.assertEqual(len(dataset), 2)
        batch = dataset.batch([0, 1])
        self.assertTrue(np.all(batch["labels"][0, len(dataset[0]["labels"]):] == IGNORE))
        self.assertIn(1, dataset[1]["labels"])
        with (self.root / "train.labels.bin").open("ab") as stream:
            stream.write(b"x")
        with self.assertRaises(ValueError):
            EditDataset(self.root)

    def fake_repository(self):
        zh = self.root / "corpus/chinese/prepared/raw-text-v2"
        en = self.root / "corpus/english/prepared/dialogue-v1"
        (zh / "lccc").mkdir(parents=True)
        (zh / "licenses").mkdir()
        (en / "bst").mkdir(parents=True)
        texts, documents, english = [], [], []
        for source in ("lccc", "bst"):
            for split in ("train", "validation", "test"):
                groups = [f"g{i}" for i in range(1000) if split_for(source + ":g" + str(i)) == split][:6]
                for group in groups:
                    index = len(texts) if source == "lccc" else len(english)
                    if source == "lccc":
                        # LCCC row origins must use the same namespace as its group key.
                        origin = group + "/turn:0"
                        texts.append(f"我正在保存第{index}个文件。")
                        documents.append({"origin": origin, "first_line": len(texts), "lines": 1})
                    else:
                        english.append({"group": group, "origin": group, "split": "train",
                                        "turns": [{"id": "0", "text": f"Actually I can open report number {index}."}]})
        (zh / "lccc/text.txt").write_text("\n".join(texts) + "\n")
        write_jsonl(zh / "lccc/documents.jsonl", documents)
        for name in ("license.txt", "card.md"):
            (zh / "licenses" / name).write_text("Synthetic test notice.\n")
        write_json(zh / "lccc/manifest.json", {"source": {"license": "GPL-3.0-only",
            "license_document": {"path": "licenses/license.txt", "sha256": file_digest(zh / "licenses/license.txt")},
            "dataset_card": {"path": "licenses/card.md", "sha256": file_digest(zh / "licenses/card.md")}},
            "files": {name: {"sha256": file_digest(zh / "lccc" / name)} for name in ("text.txt", "documents.jsonl")}})
        write_jsonl(en / "bst/train.jsonl", english)
        write_json(en / "manifest.json", {"sources": [{"id": "bst", "source": {"license": "GPL-3.0-only", "documents": []},
            "files": {"train.jsonl": {"sha256": file_digest(en / "bst/train.jsonl")}}}]})
        dictionary = self.root / "Data/Chinese/base.csv"
        dictionary.parent.mkdir(parents=True)
        dictionary.write_text("text,reading,weight\n文,wen,1\n闻,wen,1\n")
        pilot = self.root / "pilot"
        pilot.mkdir()
        rows = [{"id": f"pilot-{split}-{label}", "group": "pilot-" + split, "split": split, "language": "en",
                 "source": "test", "context": "", "text": f"Fixture {split} example {label}.", "label": label}
                for split in ("train", "validation", "test") for label in (0, 1)]
        write_jsonl(pilot / "labeled.jsonl", rows)
        write_jsonl(pilot / "pending.jsonl", [])
        write_json(pilot / "provenance.json", {"sources": {"test": {"origin": "Synthetic", "license": "GPL-3.0-only"}}})
        write_json(pilot / "manifest.json", {"format": "si-acceptability-pilot-v1",
                   "files": {p.name: file_digest(p) for p in pilot.iterdir()}})
        for name in ("recall/test.jsonl", "ranking/context.jsonl", "ranking/context-free.jsonl", "ranking/test.jsonl",
                     "regression/window-ranking.jsonl", "hard-case/case.jsonl"):
            path = self.root / "eval" / name
            path.parent.mkdir(parents=True, exist_ok=True)
            write_jsonl(path, [])
        model = self.root / "model.json"
        write_json(model, read_json(ROOT / "configs/base.json"))
        settings = read_json(ROOT / "configs/bulk-data-v1.json")
        settings.update(chinese_scan_records=100, chinese_originals=100, english_originals=100,
                        english_sources=["bst"], model_config="model.json", pilot="pilot")
        path = self.root / "settings.json"
        write_json(path, settings)
        return path, rows

    def test_bulk_publication_and_separate_supervision(self):
        settings, pilot_rows = self.fake_repository()
        output = self.root / "bulk"
        with redirect_stdout(io.StringIO()):
            audit = build(output, settings, self.root)
        self.assertEqual(audit["originals"], 36)
        self.assertGreater(audit["examples"], 80)
        self.assertGreater(audit["weak_new_pairs"], 0)
        verify(output, "si-acceptability-bulk-v1")
        _, tokenizer, weak = load_data(output / "weak-model-data")
        for split in ("validation", "test"):
            self.assertEqual(weak[split], [row for row in pilot_rows if row["split"] == split])
        for split in ("train", "validation", "test"):
            dataset = EditDataset(output / "pretraining", split)
            records = read_rows(output / "pretraining" / f"{split}.rows.jsonl")
            self.assertEqual(len(dataset), len(records))
            self.assertTrue(all(row["naturalness_label"] is None for row in records))
            self.assertEqual(tokenizer.decode(dataset[0]["tokens"][2:]), records[0]["text"])
        validated = validate(output, self.root)
        self.assertEqual(validated["examples_checked"], audit["examples"])
        self.assertTrue(validated["pilot_holdouts_unchanged"])
        with self.assertRaises(ValueError):
            build(output, settings, self.root)


if __name__ == "__main__":
    unittest.main()

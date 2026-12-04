"""Memory-mapped synthetic edit labels. These labels do not mean ungrammatical."""

from array import array
from pathlib import Path
import sys

import numpy as np

from .common import file_digest, read_json
from .bulk_rules import edit_mask
from llm.pinyin_to_text.tokenizer import BOS, EOS

IGNORE = -100


def encode_example(tokenizer, original, output, max_tokens, edit=None):
    mask = edit_mask(original, output, edit)
    tokens, labels = [BOS, EOS], [IGNORE, IGNORE]
    for char, flag in zip(output, mask):
        encoded = tokenizer.encode(char)[1:-1]
        tokens.extend(encoded)
        labels.extend([flag] * len(encoded))
    tokens.append(EOS)
    labels.append(IGNORE)
    if len(tokens) > max_tokens:
        raise ValueError("Synthetic example exceeds the complete-output token budget")
    return tokens, [0, 0] + [1] * (len(tokens) - 2), labels


def write_array(stream, kind, values):
    data = array(kind, values)
    if sys.byteorder != "little" and data.itemsize > 1:
        data.byteswap()
    stream.write(data.tobytes())


class Writer:
    def __init__(self, directory, split):
        self.files = {name: (directory / f"{split}.{name}.bin").open("wb")
                      for name in ("tokens", "segments", "labels", "index")}
        self.rows = self.tokens = self.edited = self.original = 0

    def append(self, tokens, segments, labels):
        write_array(self.files["index"], "Q", [self.tokens, len(tokens)])
        write_array(self.files["tokens"], "H", tokens)
        write_array(self.files["segments"], "B", segments)
        write_array(self.files["labels"], "b", labels)
        self.rows += 1
        self.tokens += len(tokens)
        self.edited += labels.count(1)
        self.original += labels.count(0)

    def close(self):
        for stream in self.files.values():
            stream.close()

    def counts(self):
        return {"rows": self.rows, "tokens": self.tokens, "edited_target_tokens": self.edited,
                "original_target_tokens": self.original}


class EditDataset:
    def __init__(self, directory, split="train"):
        directory = Path(directory)
        manifest = read_json(directory / "manifest.json")
        if manifest.get("format") != "si-acceptability-edit-data-v1":
            raise ValueError("Not a synthetic edit-detection dataset")
        if split not in ("train", "validation", "test"):
            raise ValueError("Unknown dataset split")
        for name in ("tokens", "segments", "labels", "index"):
            filename = f"{split}.{name}.bin"
            if file_digest(directory / filename) != manifest["files"][filename]:
                raise ValueError("Edit dataset checksum mismatch")
        counts = manifest["splits"][split]
        if counts["rows"] < 1:
            raise ValueError("Empty edit dataset split")
        self.index = np.memmap(directory / f"{split}.index.bin", mode="r", dtype="<u8").reshape(-1, 2)
        self.tokens = np.memmap(directory / f"{split}.tokens.bin", mode="r", dtype="<u2")
        self.segments = np.memmap(directory / f"{split}.segments.bin", mode="r", dtype="u1")
        self.labels = np.memmap(directory / f"{split}.labels.bin", mode="r", dtype="i1")
        if len(self.index) != counts["rows"] or len(self.tokens) != counts["tokens"] or \
                len(self.tokens) != len(self.labels) or len(self.tokens) != len(self.segments):
            raise ValueError("Edit dataset array sizes disagree")
        expected = np.cumsum(np.concatenate((np.array([0], dtype=np.uint64), self.index[:-1, 1])))
        if not np.array_equal(self.index[:, 0], expected) or int(self.index[-1].sum()) != len(self.tokens):
            raise ValueError("Invalid edit dataset offsets")

    def __len__(self):
        return len(self.index)

    def __getitem__(self, index):
        if not -len(self) <= index < len(self):
            raise IndexError(index)
        offset, length = map(int, self.index[index])
        return {name: np.array(values[offset:offset + length], dtype=np.int64, copy=True)
                for name, values in (("tokens", self.tokens), ("segments", self.segments), ("labels", self.labels))}

    def batch(self, indices):
        rows = [self[index] for index in indices]
        length = max(len(row["tokens"]) for row in rows)
        result = {name: np.full((len(rows), length), IGNORE if name == "labels" else 0, dtype=np.int64)
                  for name in ("tokens", "segments", "labels")}
        for index, row in enumerate(rows):
            for name in result:
                result[name][index, :len(row[name])] = row[name]
        return result

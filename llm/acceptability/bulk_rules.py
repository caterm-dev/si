"""Deterministic synthetic edits, with edit labels separate from language judgments."""

from collections import defaultdict
import csv
from difflib import SequenceMatcher
import random
import re

from .common import digest

WORD = re.compile(r"[A-Za-z]+(?:['’][A-Za-z]+)?")
HAN = re.compile(r"[\u3400-\u9fff]")
FORMS = {
    "be": "is", "have": "has", "do": "does", "go": "goes", "come": "comes", "make": "makes",
    "take": "takes", "get": "gets", "give": "gives", "know": "knows", "think": "thinks",
    "want": "wants", "need": "needs", "like": "likes", "see": "sees", "use": "uses", "work": "works",
    "play": "plays", "help": "helps", "read": "reads", "write": "writes", "open": "opens", "close": "closes",
    "check": "checks", "save": "saves", "find": "finds", "send": "sends", "call": "calls", "tell": "tells",
    "say": "says", "look": "looks", "wait": "waits", "learn": "learns", "buy": "buys", "eat": "eats",
    "drink": "drinks", "move": "moves", "walk": "walks", "run": "runs", "try": "tries", "watch": "watches",
    "visit": "visits", "cook": "cooks", "talk": "talks", "ask": "asks", "keep": "keeps", "change": "changes",
    "bring": "brings", "leave": "leaves", "start": "starts", "stop": "stops", "feel": "feels", "hear": "hears",
    "meet": "meets", "build": "builds", "create": "creates", "return": "returns", "share": "shares",
    "finish": "finishes", "remember": "remembers", "understand": "understands"}
MODAL = re.compile(r"\b(?:can|could|should|would|must|may|might)\s+(" + "|".join(FORMS) + r")\b", re.I)


def homophones(path):
    readings, counts = defaultdict(set), {}
    with path.open(encoding="utf-8-sig", newline="") as stream:
        for row in csv.DictReader(stream):
            text = row["text"]
            if len(text) == 1 and HAN.fullmatch(text) and re.fullmatch(r"[a-züv]+", row["reading"]):
                readings[text].add(row["reading"])
                counts[text] = counts.get(text, 0) + int(row["weight"])
    groups = defaultdict(list)
    for text, values in readings.items():
        if len(values) == 1:
            groups[next(iter(values))].append(text)
    result = {}
    for chars in groups.values():
        chars.sort(key=lambda char: (-counts[char], ord(char)))
        for char in chars:
            alternatives = [other for other in chars[:24] if other != char]
            if alternatives:
                result[char] = alternatives
    return result


def changed(text, start, end, replacement, kind, weak=False):
    output = text[:start] + replacement + text[end:]
    if output == text or not output.strip():
        return None
    return {"text": output, "kind": kind, "weak_negative": weak,
            "edit": {"source_start_byte": len(text[:start].encode()), "source_end_byte": len(text[:end].encode()),
                     "output_start_byte": len(text[:start].encode()),
                     "output_end_byte": len((text[:start] + replacement).encode()),
                     "removed": text[start:end], "inserted": replacement}}


def weak_edits(text):
    # Weak local judgments only. Corpus membership and replacement provenance are
    # never silently promoted to human-verified sentence acceptability labels.
    if re.search(r'["“”「」『』`]', text):
        return []
    results = []
    match = MODAL.search(text)
    if match:
        original = match[1]
        replacement = FORMS[original.lower()]
        if original[0].isupper():
            replacement = replacement.capitalize()
        results.append(changed(text, match.start(1), match.end(1), replacement, "weak-modal-inflection", True))
    match = re.search(r"\b(I)\s+(am)\b|\b(we|they|you)\s+(are)\b", text, re.I)
    if match:
        index = 2 if match[2] is not None else 4
        results.append(changed(text, match.start(index), match.end(index), "is", "weak-pronoun-agreement", True))
    match = re.search(r"正在(?=[\u3400-\u9fff]{2})", text)
    if match and text[match.end():match.end() + 1] != "的":
        results.append(changed(text, match.end(), match.end(), "的", "weak-progressive-linker", True))
    for original, replacement in (("文件", "文见"), ("地址", "地止"), ("正确", "正却"),
                                  ("保存", "保寸"), ("问题", "问提"), ("准备", "准被"), ("所以", "所已")):
        start = text.find(original)
        if start >= 0:
            results.append(changed(text, start, start + len(original), replacement, "weak-orthographic-" + original, True))
            break
    return [item for item in results if item]


def variants(text, identifier, seed, count, character_alternatives, word_pool):
    rng = random.Random(int(digest([seed, identifier])[:16], 16))
    result, seen = [], {text}

    def add(item):
        if item and item["text"] not in seen:
            seen.add(item["text"])
            result.append(item)

    weak = weak_edits(text)
    if weak:
        add(rng.choice(weak))
    words = list(WORD.finditer(text))
    positions = [i for i, char in enumerate(text) if char in character_alternatives]
    for attempt in range(count * 8):
        if len(result) >= count:
            break
        mode = attempt % 5
        if mode == 0 and positions:
            index = rng.choice(positions)
            add(changed(text, index, index + 1, rng.choice(character_alternatives[text[index]]), "homophone-character"))
        elif mode == 1 and words and word_pool:
            word = rng.choice(words)
            replacement = rng.choice(word_pool)
            if word[0][0].isupper():
                replacement = replacement.capitalize()
            add(changed(text, word.start(), word.end(), replacement, "word-replacement"))
        elif mode == 2 and len(words) >= 2:
            first = rng.randrange(len(words) - 1)
            left, right = words[first:first + 2]
            replacement = right[0] + text[left.end():right.start()] + left[0]
            add(changed(text, left.start(), right.end(), replacement, "adjacent-word-swap"))
        elif mode == 3 and words:
            word = rng.choice(words)
            add(changed(text, word.end(), word.end(), " " + word[0], "word-insertion"))
        elif mode == 4:
            han = [i for i, char in enumerate(text) if HAN.fullmatch(char)]
            if len(han) >= 2:
                index = rng.choice(han[:-1])
                if index + 1 < len(text) and HAN.fullmatch(text[index + 1]):
                    add(changed(text, index, index + 2, text[index:index + 2][::-1], "adjacent-character-swap"))
    return result[:count]


def edit_mask(original, output, edit=None):
    """Flags scalars in inserted/replaced output regions; deletions have no output label."""
    if edit is not None:
        source = original.encode("utf-8")
        start, end = edit["source_start_byte"], edit["source_end_byte"]
        prefix = source[:start].decode("utf-8", errors="strict")
        suffix = source[end:].decode("utf-8", errors="strict")
        removed = source[start:end].decode("utf-8", errors="strict")
        inserted = edit["inserted"]
        if removed != edit["removed"] or prefix + inserted + suffix != output or \
                edit["output_start_byte"] != start or edit["output_end_byte"] != start + len(inserted.encode("utf-8")):
            raise ValueError("Synthetic edit bytes do not reconstruct the supplied output")
        # Align only inside the actual edit. A whole-sentence longest match can
        # relocate labels onto an unchanged occurrence of a repeated word.
        return [0] * len(prefix) + edit_mask(removed, inserted) + [0] * len(suffix)
    mask = [0] * len(output)
    for kind, _, _, start, end in SequenceMatcher(a=original, b=output, autojunk=False).get_opcodes():
        if kind in ("replace", "insert"):
            mask[start:end] = [1] * (end - start)
    return mask

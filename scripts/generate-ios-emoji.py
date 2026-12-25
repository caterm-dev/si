"""Build the offline iOS palette from Unicode Emoji 17.0 emoji-test.txt."""

import hashlib
from pathlib import Path
import re
import sys

SOURCE_HASH = "1d8a944f88d7952f7ef7c5167fef3c67995bcae24543949710231b03a201acda"
OUTPUT = Path(__file__).resolve().parents[1] / "iOS/SIInput/Shared/Emoji.txt"


def family(name):
    # The neutral kiss and couple have a short name without the two people.
    name = name.replace(": person, person, ", ": ")
    name = re.sub(r"(: |, )((medium-)?(light|dark)|medium) skin tone", "", name)
    if ": " not in name:
        name = name.replace(", ", ": ", 1)
    return name


def generate(source):
    if hashlib.sha256(source).hexdigest() != SOURCE_HASH:
        raise ValueError("Expected the pinned Unicode 17.0 emoji-test.txt")
    groups = {}
    for line in source.decode("utf-8").splitlines():
        if line.startswith("# group: "):
            group = line.removeprefix("# group: ")
        if "; fully-qualified " not in line:
            continue
        codes, annotation = line.split(";", 1)
        glyph = "".join(chr(int(code, 16)) for code in codes.split())
        name = annotation.split("# ", 1)[1].split(" ", 2)[2]
        groups.setdefault(group, {}).setdefault(family(name), []).append(glyph)

    sections = []
    for entries in groups.values():
        for choices in entries.values():
            if len(choices) not in (1, 6, 26) or re.search("[🏻-🏿]", choices[0]):
                raise ValueError(f"Unexpected emoji family {choices}")
        sections.append("\n".join(" ".join(row) for row in entries.values()))
    return "\n\n".join(sections) + "\n"


if __name__ == "__main__":
    OUTPUT.write_text(generate(Path(sys.argv[1]).read_bytes()), encoding="utf-8")

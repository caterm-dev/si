# iOS emoji palette

The keyboard extension and practice keyboard bundle the same
[offline palette](SIInput/Shared/Emoji.txt). Its source is the Unicode
Consortium's [Emoji 17.0 keyboard data](https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt)
dated August 4, 2025, © 2025 Unicode, Inc. The [Unicode License v3](SIInput/Shared/Unicode-Emoji-License.txt)
permits modification and redistribution with the copyright and permission
notice. Both bundles include the notice. This permissive data license is
compatible with distribution alongside SI's GPLv3 code. iOS renders the
characters using the device font. SI redistributes no Apple images or fonts.

## Regeneration

From the repository root, use Python 3.9 or newer. Only regeneration needs
a download. The generator verifies the pinned SHA-256 before writing.

```sh
mkdir -p .build
curl -fsSL https://www.unicode.org/Public/17.0.0/emoji/emoji-test.txt -o .build/emoji-test-17.0.txt
python3 scripts/generate-ios-emoji.py .build/emoji-test-17.0.txt
git diff -- iOS/SIInput/Shared/Emoji.txt
```

The [generator](../scripts/generate-ios-emoji.py) keeps the 3,944
fully qualified sequences in nine groups. It skips nine standalone
components and duplicate presentation forms. A blank line separates
groups. Each of the 1,914 rows starts with a base emoji followed by
its supported tone combinations, including mixed tones for pairs.
The group order matches the tabs in [EmojiPanel](SIInput/Shared/EmojiPanel.swift).
The palette is independent of the Pinyin entries in
[emoji.csv](../Data/Chinese/emoji.csv).

For a version update, review the Unicode terms and notice, update the
source URL and digest, check grouping and the [coverage tests](../Tests/SIKeyboardTests/EmojiTests.swift),
then run the [iOS checks](../docs/TESTING.md#ios-keyboard-checks).

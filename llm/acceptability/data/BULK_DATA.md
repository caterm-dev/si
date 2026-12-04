# Automatic bulk data production

The local `data/prepared/bulk-v1/` bundle is complete. It contains **100,000
different source texts**, **399,772 synthetic edit-detection examples** and a
separate **15,761-row naturalness dataset**. These are different supervision
tasks. Synthetic edits are not automatically labeled as unnatural sentences.
This preparation performs no model training or app deployment.

## Outputs

| Path under `bulk-v1/` | Contents |
| --- | --- |
| `originals.jsonl` | Exact selected utterances, source/conversation/turn identities, split, language; naturalness labels are null |
| `tokenizer.json` | 8K lossless character/byte vocabulary fitted on training material only |
| `pretraining/` | Memory-mapped token/segment/edit-label arrays, row metadata and a checksummed manifest |
| `weak-model-data/` | Existing classifier-compatible labeled dataset: 15,472 train, 147 validation, 142 test |
| `weak-labels.jsonl`, `weak-annotations.jsonl` | Admitted naturalness rows and explicit automatic-weak label provenance for new pairs |
| `attribution/`, `provenance.json` | Copied source notices/licenses and inherited pilot provenance |
| `audit.json`, `manifest.json` | Counts, exclusions, source/output/code hashes and limitations |

The 7,463 new weak pairs contribute 14,926 training rows. They are added to the
existing 546 pilot training rows. The pilot's 147 validation and 142 test rows
are preserved exactly and receive no automatic weak labels. The new tokenizer
is shared by both data tasks; it differs from the old pilot tokenizer, so old
pilot checkpoints cannot silently initialize or resume against it.

The bulk data and prepared arrays are ignored by Git. Only code, configurations,
documentation and the small measured [summary](bulk-v1-summary.json) are tracked.

## Reproduce and verify

Run from the repository root, using a fresh output directory:

```sh
./llm/acceptability/scripts/bulk-data.sh \
  --output llm/acceptability/data/prepared/bulk-v1

llm/.venv/bin/python -m llm.acceptability.bulk_validate \
  --data llm/acceptability/data/prepared/bulk-v1 \
  --report llm/acceptability/reports/bulk-v1-validation.json
```

The existing `bulk-v1` is immutable; to run preparation again, choose `bulk-v2`
or another fresh name. `--config PATH` selects a separate data configuration.
The default `configs/bulk-data-v1.json` requests 50,000 Chinese-source and 50,000
English-source originals, up to three variants per original, a maximum of three
eligible turns per conversation and 120 UTF-8 bytes per original. It scans the
first one million LCCC utterances and all upstream-training conversations in
the four selected English sources. Hash priorities select the final samples.
This bounded scan is not a uniform sample of the complete upstream corpora.

All selected source data and license/metadata files are verified against existing
snapshot hashes. Input identities are checked again before atomic publication.
No network download, dependency installation, private archive read, live host
read, teacher inference or source-dictionary edit is performed.

The verifier checks every example, not just a sample: complete output bytes,
UTF-8 edit reconstruction, token offsets, special-token masks, edit labels inside
their actual edit regions, unique target texts across splits, and unchanged
pilot naturalness holdouts. Source and derived text are not printed in logs.

## Sources and splitting

The selected local sources are LCCC (MIT), PersonaChat/ConvAI2, BST and
Taskmaster (CC BY 4.0), and ABCD (MIT). Each retains its original source terms;
SI's GPLv3 software license does not replace them. Only original upstream
training files are read. Source notices and pinned origins accompany the bundle.
Chinese homophone alternatives reuse the maintained `Data/Chinese/base.csv`;
its bytes are hash-bound and underlying dictionary notices remain applicable.
No blanket redistribution license for generated data or future weights is
asserted by this preparation.

Conversation groups receive the existing stable pilot hash split before any
derived variants. All variants inherit their source group and split. The
builder excludes the pilot validation/test source conversations, including
held-out conversations in its pending queue. All admitted pilot target texts
and the maintained external `eval/` targets are excluded from bulk originals
and variants. Case/punctuation matching preserves English word boundaries.
Exact duplicate originals and generated targets are removed globally.

The selected 100,000 originals span 72,772 conversations. They include 49,671
Chinese, 50,000 English and 329 naturally mixed utterances. No template-generated
code-switch examples are counted as natural mixed originals. The mixed slice is
small and should not be presented as broad mixed-language coverage.

## Edit-detection supervision

Each original is kept once and receives up to three different bounded edits:
same-Pinyin character replacement, observed English word replacement, adjacent
word/character exchange, word insertion or a local weak grammar/orthography edit.
Replacement words are selected from training text only. Homophone candidates
use dictionary readings, not a neural score. This is deterministic synthetic
edit detection; it is not a complete ELECTRA implementation with a learned
generator, and it supplies no sentence-naturalness answer for arbitrary edits.

The binary format under `pretraining/` has these files per split:

| File | Encoding |
| --- | --- |
| `<split>.tokens.bin` | Little-endian uint16 model token IDs |
| `<split>.segments.bin` | uint8 segment IDs |
| `<split>.labels.bin` | int8: `-100` ignored, `0` unchanged output scalar, `1` inserted/replaced output scalar |
| `<split>.index.bin` | Little-endian uint64 `(token_offset, token_length)` pairs |
| `<split>.rows.jsonl` | One metadata record per index row, including original ID and exact edited text |

Inputs use `[CLS] [SEP] target [SEP]` with no host context. Labels ignore special
tokens and are expanded over all UTF-8 byte-fallback tokens of the same scalar.
Each edit records original and output ranges in **UTF-8 bytes**, along with exact
removed/inserted text. Alignment is restricted to the recorded edit span;
repeated text elsewhere cannot move an edit label outside that span. Unchanged
scalars within a replacement retain label zero. Deletion-only alternatives with
no edited output token are excluded from this objective. Over-budget outputs are
excluded and counted rather than partially scored or clipped.

Use the supplied reader without loading all examples into memory:

```python
from llm.acceptability.bulk_dataset import EditDataset

dataset = EditDataset("llm/acceptability/data/prepared/bulk-v1/pretraining", "train")
batch = dataset.batch([0, 1, 2])
# NumPy int64 arrays: batch["tokens"], batch["segments"], batch["labels"].
# Padding labels are -100; data files and offsets are verified on open.
```

The separate token-level pretraining head/runner is implemented; use
`./llm/acceptability/scripts/pretrain.sh`, followed by the independent
`./llm/acceptability/scripts/finetune.sh` stage. The sentence-classifier trainer
does not consume edit-label arrays directly. See the
[pretraining guide](../PRETRAINING.md) for loss weighting and encoder-only transfer.
Untouched token labels dominate this objective; future training must explicitly
evaluate class imbalance rather than report an all-zero predictor as useful.
Although source counts are close to balanced by language, English utterances
are longer: the frozen target tokens are about 79% English, 21% Chinese and
0.2% mixed. The verification report records exact counts for later sampling/loss
decisions; equal row counts do not imply equal token exposure.

## Naturalness weak labels

Only a separate, explicitly marked subset supplies naturalness pairs. Local
rules introduce incompatible English modal/pronoun inflections, a malformed
Mandarin progressive linker, or selected ordinary orthographic errors. Quoted
examples are excluded from these rules. Only training-split originals contribute
new weak pairs. An observed original is assumed positive **for that weak pair**;
the local corruption is assumed negative. Other errors may already exist in the
source, and an unusual context can make a rule wrong. These labels are not gold.

Arbitrary homophone alternatives, swapped text and inserted words retain
`naturalness_label: null` in edit data. A plausible alternative such as replacing
买 with 卖 must not become a naturalness negative solely because it was edited.
The new weak annotations identify the rule, original ID, quality and lack of
human review. The unchanged pilot labels retain their separate parent lineage.

`weak-model-data/` is compatible with the existing sentence classifier's
`train --data` interface. Its current weak-label expansion is English-heavy;
see the measured summary and per-language label counts in the verification
report. The bulk stage does not select sampling weights, training budgets,
decision thresholds, checkpoints or a deployment candidate.

## Quality limits

Data volume is not evidence of model quality. This bundle provides 100,000
different originals rather than multiplying a few hundred templates, but its
synthetic edit patterns remain learnable shortcuts. The Chinese prefix scan,
turn cap, short-text byte budget, source styles and automatic weak rules all
shape the distribution. Exact exclusion does not detect all paraphrases or
semantic leakage. Contact/control screening is incomplete and does not certify
absence of personal information in public source text.

Natural mixed-language coverage and independently human-reviewed holdouts remain
limited. Keep validation/test isolated, review errors by language and category,
and verify a trained model against both the majority baseline and valid rare
expressions before any app replacement. Preparing this bundle does not establish
that the new model improves the input method.

# Bilingual text acceptability classifier

An independent offline experiment that judges whether supplied Chinese, English
or mixed text is a natural sentence **or fragment**. It does not generate text,
predict the next character, compute sequence likelihoods or compare candidates
with a pool softmax. Each request receives one independent classification logit.

**Status:** the architecture, explicit labeled-data preparation, supervised
training, strict resume, continued fine-tuning, evaluation, inference and FP32
PyTorch export are implemented. Synthetic CPU checks do not establish language
quality, calibrated confidence, representative latency or freedom from regression.
There is no Rust inference adapter or app replacement. The existing app models
and settings are unchanged. Masked-language pretraining, teacher labeling,
distillation and a production corpus are not implemented here. A local
[835-row agent-reviewed pilot](data/README.md) is ready, with separate pending
and uncertain review material. A local pilot MPS run has completed; its ignored
reports show overfitting rather than production quality. The separate
[bulk data workflow](data/BULK_DATA.md) now provides 100,000 different originals,
399,772 edit-detection examples and 15,761 naturalness rows. The separate
[edit-pretraining and encoder-transfer workflow](PRETRAINING.md) is implemented
and checked on CPU; complete training quality remains unverified.

## Architecture

| Component | Base configuration |
| --- | --- |
| Encoding | Existing SI lossless character/UTF-8-byte tokenizer; vocabulary fit on train only |
| Vocabulary | 8,192 entries; four reserved markers, 256 bytes, up to 7,932 non-ASCII scalars |
| Input | `[CLS] context [SEP] text [SEP]`, with position and two segment embeddings |
| Encoder | Six bidirectional pre-LayerNorm blocks, width 256, four heads, FFN 1,024, GELU |
| Classification | Final CLS LayerNorm, linear 256→128, GELU/dropout, linear 128→1 |
| Length | 128 tokens including markers; preserve all candidate text, then fit a trailing context suffix |
| Parameters | 6,902,529; 13,805,058 FP16 or 27,610,116 FP32 weight bytes, excluding runtime tensors |

Padding keys are masked in every attention layer. ASCII letters, spaces and
casing retain their exact bytes; one English letter normally occupies one token.
Unknown non-ASCII scalars use byte fallback. Context truncation never splits a
scalar's fallback bytes. An empty or over-budget candidate abstains; it is never
partially scored. No trailing completion or sentence-final punctuation is required.
Context is evidence; labels evaluate the supplied target text in that context,
not whether every preceding character is error-free or factually correct.

Training uses binary cross entropy with logits. Inference uses sigmoid only on
that one logit. The provisional thresholds in `configs/base.json` are 0.2 and
0.8: below 0.2 is unacceptable, at least 0.8 is acceptable, and the middle is
uncertain. These are experiment defaults, not calibrated probabilities or app
policy. Language acceptability does not identify a user's intended homophone,
establish factual truth or guarantee equivalent treatment of rare expressions.

## Environment and stage commands

Run from the repository root. Python 3.12, PyTorch 2.6.0 and NumPy 2.2.6 reuse
the existing shared pins and `llm/.venv`; there are no additional dependencies.
The implementation uses SI code and newly authored fixtures under the repository
GPLv3 license. No pretrained third-party weights or network downloads are added.
The explicit pilot-data stages reuse selected existing local LCCC/BST snapshots
under their separate retained source terms.

```sh
./llm/acceptability/scripts/setup.sh --offline
./llm/acceptability/scripts/check.sh
./llm/acceptability/scripts/stage.sh size
./llm/acceptability/scripts/smoke.sh
```

Setup verifies an already matching environment without reinstalling packages.
For a fresh online environment, omit `--offline`. Alternative Python/environment
and local wheel sources use `--python`, `--venv`, `--find-links`; set
`SI_ACCEPTABILITY_PYTHON=/absolute/venv/bin/python` for later stage commands.
Only setup installs packages. Only smoke chains stages, using a temporary
directory that it removes on exit. All other stages require explicit inputs and
perform only their named task. `make -C llm/acceptability help` lists aliases.

CPU is the default. Training/inference also accept `--device mps` or `auto`;
an explicitly unavailable device fails. CPU dropout/resume is checked bitwise.
A local pilot MPS training run completed; exact MPS resume remains unverified.
No cross-device or accelerator determinism is promised. CUDA support is not included.

## Labeled data contract

Supply UTF-8 JSONL. Each record has exactly these required keys and optional
`context`; labels are integer 1 (acceptable) or 0 (unacceptable):

```json
{"id":"api-positive","group":"api-family","split":"train","language":"mixed","source":"reviewed-source","context":"下一步，","text":"修复 API 超时","label":1}
```

`language` is `zh-Hans`, `en` or `mixed`; `split` is `train`, `validation` or
`test`. Every split must include both labels. Group related source documents,
conversations, templates and all derived positive/negative variants together.
Every group belongs to exactly one split. IDs are unique. Normalized identical
context/text pairs cannot cross splits or have conflicting labels; normalization
is for leakage detection only and never changes stored or scored text. This
exact-duplicate check cannot detect all paraphrases or near-duplicate documents.

Provenance is an explicit JSON file:

```json
{"sources":{"reviewed-source":{"origin":"Description and pinned source identity","license":"Actual source terms"}}}
```

Choose sources and review rights deliberately; this metadata does not grant
permission or certify labels. Positive text must be reviewed for the intended
acceptability standard. A nonobserved alternative is not automatically negative.
Use realistic same-spelling confusions, segmentation errors, repetitions and
word-order errors, plus acceptable alternatives, names, code identifiers,
technical text, partial sentences and mixed-language fragments. Synthetic fixture
labels are only for exercising the workflow, not a linguistic benchmark.

```sh
./llm/acceptability/scripts/stage.sh prepare \
  --input llm/acceptability/data/raw/reviewed.jsonl \
  --provenance llm/acceptability/data/raw/provenance.json \
  --output llm/acceptability/data/prepared/bilingual-v1
```

Preparation never assigns splits or invents labels. It checks candidate lengths,
fits the tokenizer on train only, and publishes a fresh immutable bundle with
checksums, source provenance and input identities. Existing outputs are refused.
Acquired/generated datasets, runs, reports and exports are ignored by Git.
No live fields, personal phrases, learning archives or input history are read.
Private/shared exports need their own rights, label and grouped-split review;
placing a file in this workspace does not authorize training with it.

## Train, evaluate, infer and export

For the larger two-stage experiment, start with
`./llm/acceptability/scripts/pretrain.sh`, then independently run
`./llm/acceptability/scripts/finetune.sh` after pretraining. See the
[training guide](PRETRAINING.md) for checkpoint/resume behavior and metrics.

For the prepared local pilot, use the dedicated first-run preset:

```sh
./llm/acceptability/scripts/train-pilot.sh
# Continue from the most recent saved checkpoint after an interruption:
./llm/acceptability/scripts/train-pilot.sh --resume
```

This uses `configs/pilot-v1.json`: 300 optimizer steps, batch size 16 and a
validation/checkpoint every 10 steps. It reads only the admitted `model-data`
rows, with no automatic test evaluation. The default run is `runs/pilot-v1/`;
`best.pt` has the lowest observed validation BCE and `last.pt` supports strict
resume. The same command refuses an existing run unless `--resume` is supplied.
`--device auto` (the default) selects MPS when available and otherwise CPU;
`--device cpu` selects the tested CPU path explicitly. MPS remains unverified.
`--run PATH` chooses a separate experiment. These are initial experiment settings,
not validated optimal hyperparameters or a production-quality training budget.

The base run starts from random weights and trains only on supplied labels.
A useful language model needs substantially more representative data than the
18 authored smoke rows. No quality claim follows from fitting those rows.

```sh
./llm/acceptability/scripts/stage.sh train \
  --data llm/acceptability/data/prepared/bilingual-v1 \
  --run llm/acceptability/runs/bilingual-v1

./llm/acceptability/scripts/stage.sh evaluate \
  --data llm/acceptability/data/prepared/bilingual-v1 \
  --checkpoint llm/acceptability/runs/bilingual-v1/best.pt \
  --split validation --report llm/acceptability/reports/bilingual-v1.json

./llm/acceptability/scripts/stage.sh infer \
  --checkpoint llm/acceptability/runs/bilingual-v1/best.pt \
  --context '下一步，' --text '修复 API 超时'

./llm/acceptability/scripts/stage.sh export \
  --checkpoint llm/acceptability/runs/bilingual-v1/best.pt \
  --output llm/acceptability/exports/bilingual-v1
```

Training chooses `best.pt` by complete validation BCE, never final-test metrics.
`last.pt` includes optimizer, RNG, step, code/config/data/device identities and
source/parent lineage. Writes replace checkpoints atomically. Logs contain
aggregate losses, not source text. `--stop-after N` stops at a saved checkpoint
without changing the configured total budget. Resume uses the same invocation
plus `--resume`; it requires unchanged code, config, prepared data, device,
thread count and PyTorch. A failed/interrupted run resumes from its last saved
checkpoint, not necessarily its most recent optimizer step.

Evaluation reports coverage/abstentions, BCE, accuracy/confusion at 0.5, MCC and
false rejections/acceptances at the configured decision thresholds, overall and
by language.
Metrics exclude abstained rows and show their count separately. An optional
`--baseline /path/to/old/best.pt` reports fixed/regressed decisions at 0.5 among
jointly scored rows, overall and by language. A higher total accuracy can hide
subgroup regressions. Retain an independent final test (`--split test`), and
do not repeatedly tune against it. Threshold calibration, confidence intervals,
representative case review and eventual SI ranking/latency checks remain separate.

Export contains FP32 inference state plus config/tokenizer and source/parent
lineage, with checksums and no optimizer/RNG. `infer --checkpoint` accepts either
a training checkpoint or an exported directory. Export is PyTorch-only; it does
not produce a compatible `Data/RerankerLarge` bundle or install anything.

## Correct cases without silently replacing the baseline

Keep old runs. Add reviewed new **train** families and replay old training
examples; provide separate unseen related validation families. The first version
has no automatic negative generation, replay weighting or teacher distillation:
the explicitly supplied training mixture is sampled uniformly by row.

For another dataset/run, freeze the parent's tokenizer with
`prepare --tokenizer llm/acceptability/runs/bilingual-v1/tokenizer.json`.
Include unchanged validation and test records, and retain the base model
configuration. Then start a fresh run using `train --init /path/to/old/best.pt`
and a separately named config with a deliberately chosen learning rate/budget.
This resets optimizer/RNG and records parent lineage; it is different from strict
resume. Changed held-out files or an incompatible tokenizer/architecture are
rejected. Once a validation case becomes a training case, it cannot continue to
count as independent evaluation; create a new, documented experiment instead.

Compare the new checkpoint to the old one on the same held-out data. Fixing
known cases does not guarantee no regression on unseen language, and this
experiment performs no automatic promotion or app deployment.

# Edit pretraining and sentence fine-tuning

The two stages are implemented and explicit. Pretraining learns to identify
synthetic edits in the frozen bulk data. Fine-tuning transfers the shared
encoder into a sentence/fragment acceptability classifier with a **new sentence
head**. Neither stage changes the app or starts the other automatically.

## Run pretraining

The existing environment and `data/prepared/bulk-v1/` are sufficient. From the
repository root:

```sh
./llm/acceptability/scripts/pretrain.sh
```

The script works from other directories too when invoked by absolute path. It
selects MPS when available, otherwise CPU. Add `--device cpu` to select the tested
CPU path explicitly. The new pretraining/transfer path has not been verified on
MPS; the previous sentence-only pilot completed an MPS run.

The initial `configs/pretrain-v1.json` experiment uses:

| Setting | Value |
| --- | --- |
| Model | Same six-layer, width-256 bidirectional encoder as the sentence model |
| Head | Per-token linear 256→128, GELU/dropout, linear 128→1 |
| Training split | 320,515 frozen edit examples |
| Budget | Up to 10,000 steps, batch size 32 |
| Optimizer | AdamW, peak learning rate 0.0003, weight decay 0.01, gradient clip 1 |
| Learning rate | Linear warmup for 200 steps, then linear decay to 10% of peak |
| Class weighting | Training-only untouched/edited token ratio, capped at 16 |
| Logs | Current batch loss and learning rate every 20 steps |
| Validation | A fixed seeded selection of 4,096 validation rows every 200 steps and at the configured final step |
| Early stopping | 12 consecutive configured validations without lower balanced loss |

These are initial experiment settings, not validated optimal budgets or quality
targets. A zero validation-row limit selects the full validation split. A zero
early-stopping patience disables early stopping. The final test split is not
evaluated or used to choose checkpoints; its frozen file identity may be checked.

For each row, the loss ignores `-100` labels (special tokens and padding), applies
the training-derived positive edit weight, and normalizes valid token terms by
row length before combining weighted mass. This limits the influence of longer
English rows. The effective class weight is printed at startup; it is about
13.875 for the current training data. No host text or source sentences are logged.

`best.pt` is chosen by normalized, class-weighted validation loss. Validation
also reports edited precision/recall/F1, balanced accuracy, ordinary token
accuracy, the all-untouched baseline and per-language counts/metrics. Ordinary
accuracy alone is misleading: the current train split is about 93.3% untouched
tokens. These metrics evaluate synthetic edit detection, not naturalness or SI
candidate ranking.

## Outputs and recovery

The default output is `runs/pretrain-v1/`:

- `last.pt`: latest saved model/optimizer/RNG/step, scheduler inputs, validation
  selection identity, patience state and complete validation history.
- `best.pt`: lowest observed validation-loss checkpoint. It appears only after
  a configured validation, normally first at step 200.
- `training-summary.json`: run history and early-stop status.
- `config.json`, `tokenizer.json`, `provenance.json`: frozen configuration,
  tokenizer and bulk/source lineage.

Resume an interrupted run with:

```sh
./llm/acceptability/scripts/pretrain.sh --resume
```

Resume requires the same code, data, configuration, validation selection,
PyTorch/Python versions, thread count and device. CPU continuation with dropout
is tested bitwise, including a checkpoint between validations. MPS exact resume
is unverified. Interruptions can lose steps after the last saved checkpoint.
An early-stopped run refuses further resume; its best encoder remains usable.

`--run PATH`, `--config PATH`, `--device cpu|mps|auto` and `--stop-after N` override
defaults. An existing run is refused unless explicitly resumed. `--stop-after`
saves an early consistent `last.pt` without changing the total schedule or
adding an unscheduled validation/patience event. It may leave no `best.pt` if
stopped before the first validation.

## Fine-tune the sentence classifier

After a pretraining checkpoint has been selected:

```sh
./llm/acceptability/scripts/finetune.sh
```

This reads `runs/pretrain-v1/best.pt` and
`data/prepared/bulk-v1/weak-model-data/`, and writes a separate
`runs/finetune-v1/`. The initial preset uses up to 1,000 steps, batch size 32,
learning rate 0.00002 and validation every 50 steps. The existing sentence
trainer retains the lowest complete validation BCE as `best.pt`.

All shared encoder parameters are transferred and remain trainable. The token
edit head is discarded; the sentence head and optimizer are newly initialized.
Edit confidence is never copied into a sentence-naturalness answer. Architecture,
exact frozen tokenizer and paired naturalness holdout hashes must match before
transfer. The old pilot's different tokenizer is rejected. Parent checkpoint
hash, pretraining step/data/code identity and actual source lineage are recorded
in the sentence checkpoint.

Options include `--encoder PATH`, `--run PATH`, `--config PATH`, `--device` and
`--stop-after`. A separate `--resume` restores sentence training directly and
does not reload the encoder checkpoint; combining it with `--encoder` is rejected.

The equivalent explicit interface is:

```sh
./llm/acceptability/scripts/stage.sh train \
  --data llm/acceptability/data/prepared/bulk-v1/weak-model-data \
  --config llm/acceptability/configs/finetune-v1.json \
  --pretrained-encoder llm/acceptability/runs/pretrain-v1/best.pt \
  --run llm/acceptability/runs/finetune-v1 --device auto
```

Inspect the sentence model on validation with:

```sh
./llm/acceptability/scripts/stage.sh evaluate \
  --data llm/acceptability/data/prepared/bulk-v1/weak-model-data \
  --checkpoint llm/acceptability/runs/finetune-v1/best.pt \
  --split validation --report llm/acceptability/reports/finetune-v1-validation.json
```

The edit checkpoint is a separate format and cannot be accidentally used by the
sentence inference/export commands. Only a sentence checkpoint provides that
interface. Sentence thresholds remain provisional and uncalibrated.

## What has been verified

Focused CPU tests cover masked/weighted loss, padding independence, deterministic
resume and schedule, RNG-independent validation, early stopping, learning supplied
toy edit labels, task-format rejection and exact encoder-only transfer with a
fresh sentence head and protected holdouts. On the actual bulk data, a temporary
CPU check ran two pretraining steps, evaluated 16 validation examples and ran one
sentence fine-tuning step. Its ignored aggregate report is
`reports/pretraining-smoke-v1.json`; temporary checkpoints were removed.

Those checks establish wiring, not language quality. No complete pretraining or
fine-tuning run has been executed by this setup. Naturalness training is still
weakly labeled and English-heavy, mixed-language coverage is limited, and the
retained pilot holdouts have no independent human gold. Compare sentence errors,
false rejection and language/category results with baselines before considering
an app replacement. The app's current ranking models remain separate.

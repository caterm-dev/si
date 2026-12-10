# Cumulative authored ranking examples

`catalog.json` explicitly lists every maintained batch and its SHA-256. The
initial batch contains 140 train, 32 validation and 88 test intentions recovered
from the local score-retention experiment. These are agent-authored synthetic
intentions, not independently human-reviewed labels. The test examples were
already evaluated before this catalog existed; do not describe them as blind.

Write each addition as a new UTF-8 JSONL file in this directory. Each line needs
an explicit desired answer, split, family and label provenance, for example:

```json
{"id":"technical-debug-001","family":"technical-debug","split":"train","input":"zhenjitiaoshi","context":"","target":"真机调试","language":"zh-Hans","label_status":"agent-authored-intention"}
```

That example already exists in the initial batch; do not register it twice.
Keep related variants in one family and one split. `context` may be empty.
Languages are `zh-Hans`, `en` and `mixed`. IDs are globally unique. Spelling,
context and target retain exact bytes and cannot contain tabs/newlines. The same
spelling/context cannot have two preferences or appear in multiple splits.
An actual correction to an earlier label requires explicitly editing that source
and its catalog checksum, then preparing a new dataset; appending a contradictory
answer is rejected.

Use `scripts/retention.sh register --id <unique-batch> --file <path> --origin
'<source description>'` from the Large workspace or use the repository-root
path in the [training guide](../../../README.md#retrain-with-cumulative-authored-examples).
The command calculates the checksum and validates all batches before replacing
the catalog. Use `--human-reviewed` and row `label_status: human-reviewed` only
after actual human review. No observed commit/history is inferred to be gold.
These public source files must contain only deliberately authored shareable
examples. Private history, personal phrases and private-derived examples do not
belong here and must remain out of Git and this public training workflow.

`prepare` reads every catalog batch, including additions made across many rounds.
Its output manifest records counts and identities, and checks family/query split
isolation. Generated candidate pools, prepared snapshots, checkpoints, reports
and exports remain ignored. Neither registration nor preparation trains a model.
Frozen old runs remain reproducible after later additions; start a fresh prepared
snapshot/run to train the new union. Preserve ignored artifacts separately when
you need to resume a particular run.

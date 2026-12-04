# Acceptability pilot data

`pilot-v1` is a local, reproducible **starter dataset**, not a production corpus
or independent human gold. It combines authored controlled contrasts with
specific agent-reviewed local source utterances and real SI alternatives.
No live typing, private profiles, input history, network service or teacher
model is used. Data preparation does not train a model.

For larger automatic production, use the separate [bulk data guide](BULK_DATA.md).
It provides 100,000 different originals, synthetic edit labels and a distinct
weak naturalness dataset; it does not overwrite this pilot.

## Local artifacts

The completed local bundle is under ignored `data/prepared/pilot-v1/`:

| File | Purpose |
| --- | --- |
| `model-data/` | Ready for the classifier's `train --data` argument; frozen train-only tokenizer and labeled splits |
| `labeled.jsonl` | All admitted rows in the explicit classifier schema |
| `annotations.jsonl` | Label, category, rationale, reviewer/status, origin and exact text hash per admitted row |
| `pending.jsonl` | Unreviewed text/alternatives, with null labels; excluded from training/evaluation |
| `uncertain.jsonl` | Specifically reviewed but unresolved alternatives; excluded from binary labels |
| `excluded.jsonl` | Any rows excluded for external-eval overlap or duplicate text |
| `provenance.json` | Actual source terms, pinned origins, full copied source notices and non-human review status |
| `audit.json`, `manifest.json` | Counts, shortcut baselines, length/context checks, input/output identities and checksums |

The first local publication has **835 labeled rows in 120 groups**:

| Split | Chinese | English | Mixed | Total |
| --- | ---: | ---: | ---: | ---: |
| Train | 196 | 181 | 169 | 546 |
| Validation | 50 | 50 | 47 | 147 |
| Test | 49 | 49 | 44 | 142 |

There are 497 acceptable and 338 unacceptable labels overall. Source breakdown:
684 authored rows, 30 reviewed LCCC utterances, 41 reviewed BST utterances and
80 reviewed native SI candidates. The separate expansion material has 1,823
unreviewed rows and 44 uncertain rows. These counts are not independent sentence
counts: authored families include related controlled variants.

All admitted targets fit completely. The largest packed input is 83 of 128
tokens, and none of the selected contexts is truncated. Counts and hashes are
also retained in [pilot-v1-summary.json](pilot-v1-summary.json).

## Labeling standard

Judge ordinary language acceptability of the target in its supplied context,
including useful fragments and code switching. Do not label a rare name,
missing final punctuation, informal casing, an omitted conversational apostrophe,
laughter or a fictional statement as wrong solely for that reason. English
grammar contrasts use an ordinary neutral written reading, not quoted errors or
an unstated dialect/character name. Competing plausible intentions can both be
positive. A nonfirst candidate is never automatically negative.

The families cover Mandarin homophonic/orthographic confusions, classifiers,
aspect/function-word order and malformed predicates; English auxiliary forms,
agreement, count nouns, complement forms and pronoun case; mixed versions of
English syntactic families; and positive controls for names, fragments,
identifiers, technical terminology, informal language and fictional statements.
English and mixed variants of each authored syntactic family share a group and
split. Explicitly related native variants share their authored training group.

`authoring.py` supplies reviewed synthetic templates and slot lists. These are
agent-authored labels, not observed native-speaker judgments. `reviews/` stores
the specific source/native review decisions, including uncertain decisions.
Source review IDs bind original origin/text hashes; native decisions additionally
bind candidate text hashes and the exact frozen pool file. No current model
score or teacher winner is a label. The two reviewed source errors are not
evidence that other source utterances are error-free.

## Reproduction from existing local resources

Run from the repository root; choose fresh output directories. No stage
downloads data or installs dependencies. `collect` verifies complete local file
hashes against inherited manifests before prefix-bounded sampling; it is not a
uniform whole-corpus sample. It considers the first 10,000 LCCC utterance records
and available BST training conversations, then hash-orders and selects at most
one utterance per conversation, up to 500 per language. All queue labels stay
null. Only original upstream train material is considered; group hashes assign
new pilot splits before any review or derived variants.

```sh
llm/.venv/bin/python -m llm.acceptability.collect \
  --output llm/acceptability/data/generated/review-pool-v1

llm/.venv/bin/python -m llm.acceptability.mine \
  --output llm/acceptability/data/generated/native-pools-v1

./llm/acceptability/scripts/data.sh \
  --output llm/acceptability/data/prepared/pilot-v1
```

The native miner runs 24 authored requests from `native-queries-v1.json` through
the existing Release `si-cli`, with both languages, correction off, an empty
private profile and no neural scorer. It freezes 1,018 exact whole-input
candidates, without gold injection. Their scores are audit metadata only.
Compiler binary, lexicon, grams, embedded/requested configuration and queries
are hash-bound. Rebuilding resources can change pools; old review decisions
cannot silently apply to changed candidate bytes.

The builder verifies both frozen inputs, applies only listed review decisions,
keeps unresolved/unreviewed rows separate, checks target overlap against the
existing authored `eval/` fixtures without changing them, and publishes a new
bundle atomically. Overlap matching folds case/punctuation but preserves English
word boundaries: `please save` and `pleases ave` must remain distinct inputs.
No target text can cross pilot splits even under a different context.
Family grouping and exact matching do not prove absence of semantic leakage.

The ready data path for a future explicit training command is:

```text
llm/acceptability/data/prepared/pilot-v1/model-data
```

The dedicated first-run command is `./llm/acceptability/scripts/train-pilot.sh`;
it uses the 300-step pilot preset. Add `--resume` to continue from a saved
checkpoint. Preparing this dataset does not invoke that command.

The inherited LCCC terms are MIT; BST uses CC BY 4.0. The bundle retains pinned
source metadata, attribution and full selected license notices. Authored SI
templates use GPL-3.0-only. Native generated text retains links to underlying
dictionary notices rather than claiming a blanket new license. This preparation
does not determine a future weight redistribution license. Source text and all
prepared/derived blobs remain ignored by Git; code, explicit review decisions,
query definitions and the small measured summary remain tracked.

## Limits and next additions

This is deliberately small. About 82% of rows are template variants. Train-only
length/language buckets achieve about 69.4% validation accuracy and 64.8% test
accuracy, compared with majority baselines of 64.6% and 66.2%. These are **data
shortcut checks**, not model accuracy or a quality target. Report confusion,
false rejection, per-language and per-category performance; the positive control
rows make aggregate accuracy alone inadequate.

The corpus selection is prefix-bounded, code-switch examples are largely
authored, and template/genre artifacts remain possible. Agent review can be
wrong. No independent human annotation, inter-annotator agreement or representative
production quality has been established. Do not repeatedly tune against the
test split. Before scaling or deployment, independently review a larger diverse
sample, add natural mixed-language material, expand realistic lexical/segmentation
errors, and retain rare-but-valid controls. Uncertain rows are useful review
material and must not be converted to negatives merely to enlarge the dataset.

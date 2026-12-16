# SI conversion evaluation

The [SI Input Quality Benchmark](quality/README.md) replays these sources
through live decoding, window selection and commits. Its [baseline](quality/baseline.md)
uses a separate protocol from the component evaluations below.

| Task | Dataset | Unit under test |
| --- | --- | --- |
| Recall | [1,020 queries](recall/test.jsonl) | Full Rust decoding before model or window filtering |
| Ranking with preceding text | [442 queries in 221 paired contrasts](ranking/context.jsonl) | Character scorer on an identical ordered pool for each pair |
| Ranking at the start of a field | [543 queries](ranking/context-free.jsonl) | Character scorer on fixed, phonetically compatible alternatives |
| Window regressions | [17 product fixtures](regression/README.md) | Candidate selection and presentation using App policy |

### Recall

The recall suite contains 780 Chinese, 120 English and 120 mixed-language
targets. It covers conversation, short commands, long compositions, named
places, specialized vocabulary, typed casing, explicit syllable boundaries and
umlaut aliases. The reference is the intended exact output. Each reference
also identifies its expected language and includes the typed Latin runs and
Pinyin syllables for reviewing alignment. Both languages are enabled, there is
no preceding text or personal state, and Pinyin correction is off.

The evaluator records every candidate returned by Rust with its language,
consumed UTF-8 bytes, match kind and score. Recall counts the first exact
language-matched whole result in the eligible pool. Prefixes, completions,
corrections and the literal do not count as hits. The report includes full
returned-pool recall and Recall@9, @27 and
@32 within eligible candidates. A miss stays in the denominator. There is no
gold injection in recall. The returned pool is bounded by the decoder's
production search, so this measures the deployed search policy, including
pruning, rather than theoretical lexicon reachability.

### Ranking

Each contextual pair holds the typed spelling and candidate order fixed.
The two authored snippets make different same-spelling continuations
appropriate. Neither surface appears verbatim in either preceding snippet.
For example, an e-mail can require a new `登录`, while a boat needs a place to
`登陆`. The evaluator reruns the exact same pairs with empty context. It
reports individual Top-1 and MRR, and how many pairs place both context-specific
references first.

The context-free suite contains 364 utterances with localized homophonic
distractors from a pinned, correction-off Rust export, three explicitly marked
repairs of unnatural source wording, 145 authored orthography contrasts and 31
recent input regressions/controls. Candidate order is frozen independently of
gold status and model scores. Acceptable alternate outputs identified in
review are carried as additional references. A ranking reference is in its
fixed pool by design, including when the original engine did not return it.
This isolates scoring from decoder recall. The reports include Top-1, Top-3,
Top-5 and MRR by category. Two-choice cases saturate Top-3 and Top-5, so use
Top-1 and MRR when comparing those slices.

[The manifest](conversion-manifest.json) pins exact dataset bytes and the
decoder binary and snapshots used for the fixed Rust alternatives. The query
files are the versioned authored sources. The fixtures are synthetic and
AI-authored. Validation checks the syllables against maintained Chinese
readings and rejects exact spelling, context and target overlaps with the
maintained Pinyin training fixtures. Exact context-plus-reference text was
also audited against three frozen character-LM training bundles, with matches
recorded below. Semantic overlap and unsnapshotted corpora remain unverified.
Independent human annotation and representative typing samples are unavailable. Keep these
test suites outside training and model selection. The new regression additions
have not had the earlier LM training-text overlap audit; its recorded hashes
apply to the historical revision only.

### Ranking replacement on 2026-11-26

The current identity is `conversion-v4-creatine-regression-20261126` with
**985 ranking queries**. The initial v3 replacement had 984 queries. At the user's request, all 27 Qwen mismatches from the
previous revision were retired, including genuine model failures as well as
ambiguous or defective items. Their eight contextual partners were also
retired to preserve complete pairs. Thirty new context-free cases replace
those 35 rows. A follow-up adds `chijisuan → 吃肌酸` with the four user-supplied
candidates 吃肌酸, 吃计算, 迟计算 and 池计算, in their supplied order. Its empty
context and three-syllable readings are explicit. The review records the
preceding v3 hash; existing 30-case reports still describe v3, not v4. The recall
suite and historical 220-query suite are unchanged.

[The review archive](ranking/review-20261126.json) preserves every retired row,
its original line and old dataset hashes, and all new cases with provenance.
The exact old ranking files can be reconstructed and verified against their
original SHA-256 values. Earlier model reports continue to describe that old
revision and must not be relabeled as results for the new suite.

The additions include the current report `bazhegezuowan → 把这个做完`, fifteen
adaptations of earlier project/window cases, one adaptation of a reviewed
cache-removal failure and thirteen new synthetic project controls. They cover
做完/昨晚, 按照, 字幕, 语料, page ordinals, 候选池, 二倍做多, 伤感情,
continuous-spelling boundaries and input-method actions. Only the first is
claimed as the exact current user report. Families have at most two additions;
these are not slot- or number-expanded series.

Each new pool uses actual whole Chinese candidates from a pinned local
statistical Rust export, with linguistic review of the selected distractors
before inspecting new model scores. A final text-only QA pass replaced two
potentially plausible distractors and removed two more before the final uniform
evaluation; preliminary reports use superseded hashes. The follow-up
`chijisuan` pool is supplied directly by the user rather than exported from Rust.
References are inserted when absent, as in
the existing isolated-ranking protocol. Three targets were missing from that
export (cases 06, 10 and 11); their scoring results cannot establish decoder
recall. Candidate order uses a deterministic hash independent of reference
position and model scores. Per-candidate syllables preserve alternative
segmentation such as `qie` versus `qi'e`; additional fluent outputs, including
行李箱/行李厢, are accepted explicitly.

The new cases evaluate ordinary literal **complete compositions**, without
inventing unstated names, missing punctuation or trailing words to justify a
distractor. The archive records the local binary/resource hashes and each
candidate's origin. Existing token/character checks remain necessary but do
not prove contextual pronunciation correctness or linguistic uniqueness.

This is a **post-evaluation regression revision**, not a new independent
held-out test: Qwen's observed errors helped choose which old rows to retire.
Report the thirty additions separately and compare all models on the same
new hashes. A higher aggregate score after removing observed errors is not
evidence of model improvement. Independent human review and representative
typing coverage remain open.

### Historical ranking review on 2026-11-24

The reviewed identity is `conversion-v2-reviewed-20261124`. Review covered all
229 context pairs, all 539 original context-free pools, and the separate
historical query-only suite. Format, unique identities, language readings,
spelling alignment, ordered pair invariants and maintained Pinyin training
separation pass the validators.

The review expanded 53 context-free reference sets to accept additional fluent
readings. Examples include unspecified `他`/`她`, `打车`/`搭车`, `背面`/`北面`,
and `记录`/`纪录`. Conversational questions can accept `吗` and `嘛` where both
make sense. Candidates and their ordering were preserved for these changes.
Three rows now use natural wording with aligned input and candidates, including
retracting a pole to its shortest position and using `一份清单`. Seven contextual
snippets were clarified while retaining their original paired pools and labels.

Eight context-free rows were removed because their judgments depended on
unspecified names/locations, missing clause punctuation, alternative spellings,
or entirely plausible competing announcements. Their IDs and individual reasons
are retained in `ranking_review` in the manifest. IDs of retained rows remain
stable. For example, the dictionary records `莫名其妙` and `莫明其妙` as variants,
and records `钮扣` alongside `纽扣`. This review removed the two-choice idiom
item and accepted the button variant in the four-choice sentence. [Education
Ministry idiom entry](https://dict.idioms.moe.edu.tw/idiomView.jsp?ID=6922&la=0&webMd=2),
[Education Ministry button entry](https://dict.revised.moe.edu.tw/dictView.jsp?ID=57946&q=1&word=%E6%89%A3)

The 531 retained context-free cases include 60 with multiple accepted outputs.
Uniform random choice over each case's pool averages about 35.1% Top-1, and
always taking the first candidate yields about 35.2%. Contextual labels are
balanced 229/229 across the two candidate positions. Report contextual and
context-free scores separately. Two-choice spelling items remain easier and
more constrained than natural candidate retrieval. The historical 220 queries
retain their authored intended targets and regression purpose.

An exact text audit scanned the training documents in the frozen
`small-character-v1`, `small-chat-v2` and `small-si-v3` bundles. It applies NFKC,
case folding and whitespace removal, then searches each context-plus-reference
as a substring within a training document. No complete contextual query matched
in any of the three bundles. Context-free matches were common idioms and terms:

| Training bundle | Training documents scanned | Matched context-free queries |
| --- | ---: | ---: |
| `small-character-v1` | 1,394,936 | 33 |
| `small-chat-v2` | 981,821 | 18 |
| `small-si-v3` | 2,589,409 | 24 |

The chat-v2 model inherits the original model's training as well. The union is
33 seen-text queries for its lineage and 35 after including the SI-v3 bundle.
The manifest retains matched IDs, corpus identities, document hashes and exact
audit method. These unsupervised text matches do not contain ranking labels.
They show that these vocabulary items are already familiar to the model, and
scores on them cannot establish unseen-text generalization. Short terminology
and spelling regressions remain part of the stated test coverage.

This was AI-assisted linguistic review. Independent human annotation,
paraphrase leakage checks and representative typing coverage remain open.
Related vocabulary and templates can recur, and the contextual task includes
short collocation completions. Test membership and references were revised
without consulting per-case model scores. Re-run model comparisons against
these new hashes; older accuracy reports describe the previous dataset.

### Run the new suites

From the repository root, with a paired local lexicon and word-gram snapshot
and a local FP32 character scorer export:

```sh
cargo build --release --locked -p si-cli -p si-neural
python3 scripts/evaluate_conversion.py check
python3 -m unittest discover -s Tests/RankingEvalTests -v
mkdir -p .build/conversion-eval
python3 scripts/evaluate_conversion.py recall \
  --output .build/conversion-eval/recall.json
python3 scripts/evaluate_conversion.py ranking \
  --model Data/RerankerSmall \
  --output .build/conversion-eval/ranking.json
```

Use `--lexicon` and `--grams` to select a different paired decoder snapshot.
Use a fresh report path for each run. Reports include hashes for the data,
binary and resources. The recall report contains every candidate per query.
The ranking report contains every score and ranked index against the candidate
order in the authored JSONL. Both commands operate offline and use no personal
profile.

## Historical compact ranking suite

The original [220-query ranking test set](ranking/test.jsonl) is retained for
historical comparisons.

| File | Purpose |
| --- | --- |
| `ranking/test.jsonl` | Exact source spelling and intended accepted outputs, one query per line |
| `ranking/manifest.json` | Seed, counts, categories, provenance, limitations and file/generator SHA-256 |

All cases enable Chinese and English with empty personal state and no preceding
context. References are exact complete outputs; a matching prefix is not a hit.
The data contains no frozen candidates. Generate candidates with the engine
version being evaluated, keep missing targets in the denominator and distinguish
retrieval from ranking. Do not insert reference answers into candidate pools.

## Contents and provenance

- 22 documented regression queries, including continuous/separated spellings of
  `找几处句子`, `二倍做多`, `我想按照`, `和上次比`, `现在添加字幕`,
  `词出现的`, `语料`, `泰国`, `零`, `吗` and a full-sentence query.
  Page regressions retain only `第二页` and `第七页`, without spelling duplicates.
- One explicitly requested technical term: `houxuanchi → 候选池`.
- One explicitly requested sentence: `dajiaxiazhouxiangqubeihaiguzhen → 大家下周想去北海古镇`.
- Six explicitly requested English hard cases: `goon → go on`, `into`, `also`,
  `maybe`, `cannot` and `myself`.
- Four other ordinal examples: `第十一章`, `第三节`, `第四段`, `第六行`.
- Two source encodings (`ü` and `u:`) of the single target `我想买绿色背包`.
- Two instances of each of 36 Chinese sentence structures (72 total), two
  continuous-English examples, and two of each of five mixed structures (10 total).
- 100 authored short Chinese queries of four to eight characters, with 60
  homophone cases such as `收拾行李` and `试戴首饰`, 25 cross-word segmentation
  cases such as `用心学习` (`用心 / 学习` and `心血`), and 15 syllable-boundary
  cases such as `方案已经定了` (`fang'an` and `fan'gan`). Each note identifies
  a competing reading for a span of the input.

The initial 5,000-row draft was replaced at the user's request because slot and
number substitutions overwhelmed distinct coverage. The current compact-v5 identity
contains 131 families, **at most two cases per family**. Changing a subject, time,
object, tool name or ordinal does not justify a long series. The generator and
validator enforce this cap; there is no quota-filling loop. Future additions
should introduce distinct problems rather than restore combinatorial padding.

The generator's authored short cases, text/reading fragments and grammar-compatible
slot pools are SI-authored material under GPL-3.0-only. No retired eval
rows, language-model outputs, training CSVs, corpus sentences, host text, private
history or personal phrases supply these generated targets. The one-time
replacement audit found zero exact input/reference-pair overlaps with the retired
public eval suites for the original 120 rows. The maintained dictionary was used
to verify character readings and the competing readings documented for the new
short cases. No candidate reachability filter was applied.

Each row has `id`, `input`, `references`, `category`, `origin`, `family`,
`languages` and `context`. Chinese-only rows also retain canonical per-character
`syllables` for reviewing spelling alignment. Source aliases and apostrophes
remain exact bytes in `input`. References preserve English casing and mixed
language boundary spaces. `family` identifies a shared template or regression;
it is not a claim of independent sampling. Inspect category/family results as
well as the overall result.

This is a single synthetic regression test set, with AI-assisted labels and no
independent human annotation or model-corpus overlap audit. Its 220 rows are
representative synthetic cases, not independent natural typing observations.
Ambiguous cases record intended targets; other homophones may also be valid.
Do not train on it or select model/ranking settings against its answers. There
is no fresh heldout generalization claim, and no runtime accuracy is measured
merely by validating the data. It does not test host events, learning or latency.

## Validate and evaluate

```sh
python3 scripts/generate_ranking_eval.py --check
python3 -m unittest discover -s Tests/RankingEvalTests -v

# Reproduce into a new directory; existing test bytes are never overwritten.
python3 scripts/generate_ranking_eval.py --output /tmp/si-ranking-reproduction

# Blind requests omit references, categories, syllables and target notes.
python3 scripts/ranking_eval.py requests --output /tmp/si-ranking-requests.jsonl
si_rust="$PWD/.build/rust-app/eval"
export SI_ENGINE_RESOURCE_DIRECTORY="$si_rust/SIEngine"
bash scripts/prepare-rust-app.sh --fixtures "$si_rust" "$SI_ENGINE_RESOURCE_DIRECTORY"
swift build --scratch-path .build/swift --configuration release \
  -Xlinker "-L$si_rust" --product SICandidateExport
.build/swift/release/SICandidateExport < /tmp/si-ranking-requests.jsonl > /tmp/si-ranking-predictions.jsonl
python3 scripts/ranking_eval.py score --predictions /tmp/si-ranking-predictions.jsonl \
  --output /tmp/si-ranking-report.json
```

The exporter emits the first 32 eligible complete nonliteral,
noncompletion candidates from dictionary-only bilingual Rust engine ranking.
It uses the resource directory prepared by the command above. The scorer reports **exported-pool
recall**, Top-1/Top-5 and MRR for that explicit protocol, not full-engine recall
or native-window accuracy. Empty/missing-gold pools stay in the denominator.
Reports bind the dataset and prediction hashes; separately record the exact code
revision, dirty patch, exporter binary and dictionary/model identities with any
experiment. No old model adapter, frozen-pool comparison or `python -m eval`
command remains. Model-specific training and token-loss tools stay under `llm/`.

# SI Input Quality Benchmark

[Initial baseline](baseline.md) · [Per-query observations](baseline.json) · [Supplement](supplement.jsonl)

Run locally on macOS with the repository toolchain, Python 3.10+ and the
[paired app snapshots](../../Data/Engine/README.md). The lexicon is local and
the gram file needs its Git LFS contents. Use one run per checkout at a time.

```sh
./scripts/input-quality.sh
./scripts/input-quality.sh --watch
```

The first command builds the optimized bridge and shared Swift core, replays
all queries and compares against `eval/quality/baseline.json`. Read
`.build/quality/latest.md` for metrics and per-query differences,
`latest.json` for raw observations and `changes.json` for changed ranks and
selection counts. Successful comparisons replace these three local outputs.
A failed run leaves previous results on disk. Check the timestamp in the JSON.
Watch mode runs immediately and repeats after local engine, core, selection,
replay or paired snapshot changes. Stop with Control-C. No Git hooks, host
input capture, network service or background agent are installed.

To compare other revisions, save the first run under an unused name, switch
engine versions while retaining the harness and fixtures, then run the second
command. Keep both the JSON and Markdown. No baseline is promoted automatically.

```sh
./scripts/input-quality.sh --new-baseline .build/quality/before.json
./scripts/input-quality.sh --baseline .build/quality/before.json
```

The JSON records the Git revision, dirty engine flag, executable and paired
resource SHA-256 hashes, query hash, protocol, start time and platform. Keep a
copy of any uncommitted engine patch for reproduction. CPU identification is
optional. Use the same machine under comparable load for timing. Resource
changes are flagged and allowed for dictionary experiments. Protocol or query
changes require a new baseline. Bump the protocol for changes in measurement
or matching semantics. Preserve old baselines with their original fixtures.

## Query population

Each of the 2,050 query IDs has equal weight. The 1,020 recall, 543 context-free
and 442 contextual ranking queries, 17 window regressions and 3 hard cases
retain their existing references. Each contextual contrast runs separately.
Overlaps across suites are retained. We discard frozen alternatives, known
miss flags and prior choices. The 25 supplementary cases include both spellings
of the documented sentence and synthetic probes for initials, typos, names,
rare words, English conflicts and programming. The sentence comes from the
project's historical regression. The other probes are AI-authored for SI.
No personal profile or live input is read. Keep the fixtures outside training.
These are regression measurements with small diagnostic slices, incomplete
training-overlap audits and no independent human annotation. They cannot
estimate the distribution of real user input.

Scenarios overlap. Long inputs contain at least 30 letters, excluding separators.
Mixed inputs use the source language label. Other slices use source categories
and an explicit ambiguous spelling list in [the scorer](../../scripts/input_quality.py).
Source suite rows use the same end-to-end protocol as the overall report.

## Four-choice quality target

The window admits constructed results only in the first four engine ranks.
Use Engine Top-4 and Window Top-4 to assess long sentences. The report lists
long inputs outside Top-4 and distinguishes recall misses, results ranked below
four and references inside engine Top-4 that fail window Top-4. Investigate the
corresponding decoder, scoring or presentation stage. Expanding the window does
not count as improving these metrics. The historical Top-5 metric remains for
component comparisons and ordinary word candidates.

## Protocol v1

- Start a fresh bilingual deferred session each time. Supply authored preceding
  text, append the complete spelling and resolve full search. Use statistical
  ranking, empty learning and dictionary state, no AI reranker and conservative
  correction only on the five typo probes. The harness uses the same
  `CandidateSelection` implementation as the app with its default six columns.
- Engine recall requires a whole matching result. Window metrics use actual
  unfiltered shortlist positions, including positions occupied by other kinds
  of candidates. Any supplied reference counts by exact UTF-8 bytes and target
  language. Literal fallback, verbatim spans and completions cannot earn credit.
  A corrected candidate can count. A missing result contributes zero to Top-k,
  first-page success and reciprocal rank. One selection means any window row
  can commit the entire reference in one step.
- Prefer the first matching whole choice. Otherwise take the longest matching
  output prefix by UTF-8 length, breaking ties by window order. Commit through
  the session, refresh preceding text with the committed output and resolve
  the remainder. Mixed references allow component languages in multiple steps.
  Stop at the first dead end. No backtracking, manual spelling edits, automatic
  spaces or page navigation costs. Count confirmations only. Completion uses all
  queries as denominator. Mean selections uses successes only, so interpret
  these two metrics together. This reference-guided simulation measures one
  strategy, not minimum effort or observed human behavior.
- Warm up with one synthetic query. Measure once per query from preceding text
  setup through the first full shortlist with a monotonic clock, excluding
  resource loading, reference checks, subsequent selections and file I/O.
  Percentiles use nearest ranks. This excludes per-key previews, UI scheduling,
  rendering and InputMethodKit host behavior.
- Paired comparisons count gains and losses separately. The detail list includes
  rank shifts even inside the same Top-k band and changes in selection count.
  Timing variation alone never creates a changed case. Missing optional JSON
  fields for engine rank, window rank or selections indicate a miss at that stage.

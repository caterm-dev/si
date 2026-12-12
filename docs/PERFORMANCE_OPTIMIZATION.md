# Conversion performance work

The work follows the synthetic profile recorded on 2026-12-02. The measured
hot path is synchronous Rust candidate search on the input controller's main
actor. Local raw results and pre-change candidate exports are ignored under
`.build/profiling/` and `.build/performance-optimization/before/`.

## Scope and acceptance

1. Share request-local dictionary matches, suffix reachability and identical
   correction probes between sentence-opening preparation and decoding. Keep
   each traversal's original work budget and enumeration order. Reuse completion
   bounds while a source frontier is unchanged.
2. Add a bounded client-owned incremental search cache. Reuse ordinary source
   frontiers whose complete dependencies remain valid across append, deletion or
   middle edits. Rebuild affected destinations and revalidate correction paths
   against current thresholds. Preserve exact Unicode source/output bytes.
3. Run native candidate requests on a bounded worker with one active and one
   replaceable pending request. Cooperatively cancel obsolete work. Reject
   obsolete results after edits, commits, settings changes, cancellation and
   focus changes. Keep literal submission and host routing correct.
4. Evaluate model optimization after the search changes. Existing neural scoring
   shares candidate prefixes within a request. Any cross-request neural cache or
   compression experiment must retain model identity, context and score parity;
   no new dependency, training or model replacement is implied.

Candidate contents, scores, order, source/confirmation boundaries and enabled
language coexistence must match uncached conversion. Every nonempty input keeps
its exact literal. No hypothetical suffix learning, profile reads in the key
path, telemetry or persistent composition caches are introduced.

## Validation

Use synthetic complete typing/edit traces, not only repeated final spellings.
Compare cached and fresh engines, and compare the saved pre-change exports.
Measure latency distributions, obsolete work and bounded retained memory.
Run the documented Cargo checks, shared Swift tests and app build for changes
under `mac/`. Native host event/focus behavior still requires the relevant
manual checks in `TESTING.md`; record only checks actually performed.

## Measured results (2026-12-02)

All measurements below use synthetic input, both languages, conservative Pinyin
correction, the bundled Large reranker, the fixed synthetic preceding text
`正在讨论输入法的性能问题。`, and empty personal state. Release native libraries
use the same packaged `main.silex` (53,527,684 bytes, SHA-256
`4192a6339cfba984c32d6c443443b3b5fc526b1ebe001eaaf47f6c6c6f716feb`)
and `words.sigram` (22,063,090 bytes, SHA-256
`52350fef7af343918395ef90dcfab61205f9df02cbde6fd111ad2835be44cef2`).
These are in-process timings on this development machine, excluding host IPC,
marked-text rendering and candidate-window rendering. Initialization remains
about 1.1 seconds and is outside the key-event path.

### Request-local reuse

The pre-change static library was saved before implementation, including the
unrelated memory work already present in the checkout. Each library was run
sequentially with 30 measured conversions per spelling, after an initial query.
These queries do not use the new cross-edit frontier cache.

| Input | Before P50 (ms) | After P50 (ms) | Reduction |
| --- | ---: | ---: | ---: |
| `shi` | 7.59 | 4.06 | 46.5% |
| `nihao` | 4.90 | 4.14 | 15.6% |
| `niha` | 13.17 | 8.31 | 36.9% |
| `womenxuexizhongwen` | 27.70 | 24.41 | 11.9% |
| `woxianganzhao` | 21.79 | 21.53 | 1.2% |
| `woxiangyaodeploy` | 68.97 | 65.60 | 4.9% |
| `woaiSwiftshurufa` | 11.84 | 8.52 | 28.1% |
| `iwanttobuild` | 11.80 | 9.25 | 21.6% |
| `xianshi` | 13.12 | 9.56 | 27.1% |
| `nihaoa` | 10.38 | 7.41 | 28.6% |
| repeated `shi` (57 letters) | 105.33 | 103.33 | 1.9% |

Long repeated input benefits little: this is bounded search reuse, not a new
decoding algorithm or a latency guarantee. The unchanged candidate counts alone
are not the parity check; full exports are checked separately below.

### Incremental frontiers

The following comparison uses the new engine on both sides, with and without its
client cache. Each trace appends every scalar, then deletes back to empty; the
separate middle-edit trace changes spelling and explicit separators. There are
10 measured traces after two warmups per mode. Full candidate/evidence equality
is checked before timing. P95 and P99 per-edit distributions are retained in the
local CSV; a trace median is cumulative CPU time, not user-perceived key latency.

| Trace | Fresh P50 (ms) | Incremental P50 (ms) | Reduction |
| --- | ---: | ---: | ---: |
| `nihaopengyou` | 374.99 | 348.11 | 7.2% |
| `woxiangyaodeploy` | 779.07 | 681.10 | 12.6% |
| `womenxuexizhongwen` | 873.92 | 796.43 | 8.9% |
| `wobuzhdaonishibushiyigex` | 1461.68 | 1427.55 | 2.3% |
| `woaiSwiftshurufa` | 301.38 | 274.77 | 8.8% |
| `lu:se` | 68.05 | 65.83 | 3.3% |
| `lüse` | 65.91 | 68.74 | -4.3% |
| `xi'an` | 79.95 | 74.42 | 6.9% |
| `middle edits` | 67.31 | 64.96 | 3.5% |

The highest retained cache accounting in these traces is 1,652,231 bytes against
a 4 MiB cap. Some short inputs have no reusable ordinary frontier; the combining
scalar trace regressed, so these results do not imply every edit becomes faster.
Corrected paths are reconstructed for each request rather than reused with stale
confidence thresholds.

### Main-actor edit work

The Release Swift `--edits` fixture, with 5,000 preferences and 1,000 personal
phrases, measured a complete 16-character edit trace at a median 137.540 ms with
synchronous generation versus 0.0158 ms with deferred generation (P95 140.649 ms
versus 0.0182 ms). Both modes produced the same final candidate fingerprint.
The deferred measurement covers request preparation only; conversion still runs
in the worker and these figures are not a native input-to-display latency result.
Explicit fast Space/number/navigation actions may still resolve synchronously.

The subsequent candidate-card fix retains the already visible card while a new
revision is pending, disabling old row/prediction/expansion actions until current
results replace it in place. This removes the per-edit hide/show policy without
changing decoder results or the timing measurements above.

### Neural experiments not enabled

Conditional whole-sequence score memoization reused only 10 candidate scores
across four authored typing traces, with no changed score bits in the Small or
Large run. A partial per-prefix KV prototype reused 741 nodes in the Large run,
but changed one score by about 0.00129 because skipping rows changed FP16 batch
shapes. It was rejected. A stricter entire-prefix-graph forward cache preserved
score bits but had zero hits in the authored Small/Large traces. It was also
removed. The production neural scorer, model weights and precision are unchanged.
A per-edge statistical-score hash cache was likewise removed after a smoke
comparison regressed throughput. No unmeasured cache or model compression ships.

The retained whole-sequence score experiment is reproducible with
`cargo run --release --locked -p si-benchmark -- model-reuse Data/Engine/main.silex Data/Engine/words.sigram Data/RerankerLarge`.
It fails if the authored pool changes score bits; it is not a general proof of
pool-independent numerical behavior or a ranking-quality benchmark.

## Verification and limits

- `cargo test --workspace --locked`: passed, 300 tests.
- `cargo clippy --workspace --all-targets --locked -- -D warnings` and
  `cargo fmt --all --check`: passed.
- Swift focused worker/session/deferred tests (23 tests) and
  `./scripts/build.sh`: passed.
- The full `./scripts/test.sh` run has existing ranking, vocabulary, Settings and
  storage failures, including an Input History storage trap. Every observed
  failing source location also occurs when the original Swift code/tests are
  rebuilt against the saved original native library. The full suite is not green;
  unrelated failures were not changed to make this task pass.
- Pre-change versus optimized exports compare every candidate's exact output,
  language, score bits, bonuses, flags, consumed span, source/confirmation
  boundaries and correction evidence over 123 authored spellings. No-model
  base/correction/context runs match. Final comparisons with no model, Small and
  Large also match byte for byte, with the optimized exporter retaining one
  client cache across the authored spellings.
- Request cancellation is checked both during generation and immediately before
  acceptance; a computed result cancelled before delivery is rejected. Worker
  gate tests cover one active/one latest pending job and cancellation/resumption.
- No installation or live InputMethodKit host test was performed. Rapid selection,
  focus changes, reentrant callbacks, VoiceOver and actual display latency still
  require the manual checks in [TESTING.md](TESTING.md#incremental-conversion-and-background-candidate-delivery).

Local raw CSVs, logs, original binaries, exact candidate exports and rejected
prototype artifacts remain ignored under `.build/performance-optimization/`.

The [decoder follow-up plan](DECODER_OPTIMIZATION_PLAN.md) records additional
incremental-path sampling, primary-source research and the next implementation
sequence. Its proposed changes are not implemented by this report.



## Decoder follow-up implementation (2026-12-02)

The first two search steps in [the follow-up plan](DECODER_OPTIMIZATION_PLAN.md)
are implemented. This comparison uses the saved **immediately preceding**
optimized decoder, with its client cache already enabled, as the baseline. It
must not be compared numerically with earlier runs as if machine conditions
were identical. Resources, both languages, conservative correction, Large model,
fixed synthetic context and empty personal state remain identical within this
comparison. No complete-result cache, smaller beam or changed model is involved.

### Changes retained

- Completion expansion groups equal `(History, corrected)` states per frontier.
  A word/edge's exact score is computed once per group through dense local
  arrays; path insertion remains in its original order. Ordinary masks work
  independently of corrected lanes. Bounds include token preferences and round
  outward. Personalized whole-span paths remain unpruned because even a losing
  path can update a correction floor.
- Stable exact nonterminal lexical facts are retained before opening preparation
  using owner-checked, safely resolved opaque immutable-row identities. Original
  source units and normalized spelling guard reuse across edits. Current
  completions and correction probes are still evaluated.
- Complete opening-column effects replay only when ordered incoming states,
  lexical edges and terminal status match, and replay cannot encounter a current
  work/state cutoff. Original transition counts are charged. Other columns run
  normally. Snapshots dominated by changing terminal completions are skipped.
- The client cap stays 4 MiB: 3 MiB for ordinary frontiers and 1 MiB for lexical/
  opening state. An initial ungated experiment showed small repeatable costs on
  short and mixed-case identifier traces. Early snapshots now bypass inputs
  below eight normalized units or containing uppercase characters; ordinary
  frontier reuse and ordinary conversion remain available.

### Final paired measurements

The final optimized binary and the frozen baseline each run all authored traces
sequentially, with eight measured repetitions after two warmups per mode.
Both cached and fresh paths first verify full-vector parity. The table uses
cached mode on both sides. An earlier baseline/ungated-new/new/baseline sequence
showed the same heavy-input improvement direction and exposed short-trace
regressions; its raw files are retained separately. The final pair uses the
short-input gate and is run after compilation and exact-export verification have
finished, without concurrent tests or profiling.

| Trace | Append phase P50, before → after (ms) | Delete phase P50, before → after (ms) | Combined trace P50, before → after (ms) | Combined reduction |
| --- | ---: | ---: | ---: | ---: |
| `nihaopengyou` | 177.66 → 148.99 | 164.97 → 137.72 | 342.51 → 287.15 | 16.2% |
| `woxiangyaodeploy` | 362.65 → 308.73 | 300.69 → 259.04 | 663.36 → 567.84 | 14.4% |
| `womenxuexizhongwen` | 397.70 → 311.27 | 374.71 → 290.90 | 770.54 → 601.80 | 21.9% |
| `wobuzhdaonishibushiyigex` | 709.27 → 573.19 | 662.88 → 534.46 | 1373.28 → 1108.34 | 19.3% |
| `woaiSwiftshurufa` | 138.63 → 138.67 | 129.77 → 130.55 | 268.31 → 269.27 | -0.4% |
| `lu:se` | 34.04 → 34.78 | 30.71 → 31.50 | 64.76 → 66.27 | -2.3% |
| `lüse` | 33.94 → 34.74 | 30.56 → 31.50 | 64.53 → 66.31 | -2.8% |
| `xi'an` | 41.55 → 42.09 | 32.19 → 32.65 | 73.76 → 74.80 | -1.4% |

The separate five-edit middle-replacement/revisit trace measured 61.83 → 52.64 ms
P50 (14.9% reduction). Phase medians are independent; their sum need not equal
the median of complete traces. These are cumulative conversion times, not the
response time of one key or a native input-to-display measurement.

| Trace | Edit phase | P50 before → after (ms) | P95 before → after (ms) | P99 before → after (ms) |
| --- | --- | ---: | ---: | ---: |
| `woxiangyaodeploy` | append | 15.57 → 13.93 | 59.97 → 47.92 | 61.15 → 48.34 |
| `woxiangyaodeploy` | delete | 12.95 → 12.49 | 59.93 → 47.83 | 60.81 → 48.26 |
| `womenxuexizhongwen` | append | 19.36 → 16.02 | 41.63 → 31.00 | 73.80 → 51.01 |
| `womenxuexizhongwen` | delete | 16.79 → 14.80 | 44.64 → 35.37 | 73.32 → 51.01 |
| `wobuzhdaonishibushiyigex` | append | 26.35 → 23.97 | 58.34 → 42.12 | 58.93 → 47.19 |
| `wobuzhdaonishibushiyigex` | delete | 25.52 → 21.85 | 58.49 → 42.20 | 59.35 → 47.21 |

Retained-memory accounting peaked at 2,181,167 bytes in this final run, below
the 4 MiB cap. The counters show actual lexical/opening reuse on eligible traces;
they include measured and warmup iterations. Temporary in-flight allocations
and process footprint are not represented by that retained-cache counter.

The result is workload-dependent. Heavy authored traces improve about 14–22%;
short alias/separator traces remain about 1–2 ms slower over an entire trace
(roughly 0.1–0.2 ms per edit), and the mixed-case identifier trace is effectively
flat. The gate reduces snapshot overhead but does not remove all grouping/row
metadata costs. These measured small trade-offs are retained explicitly; no
all-input speedup or native latency guarantee is claimed.

### Accuracy and validation

The final native library is compared against the saved previous library over
508 synthetic requests, including complete append/delete traces, seeded typos,
case changes, aliases, separators, repeats and empty resets. Eleven configurations
cover correction off/conservative/higher, preview/full, enabled-language sets,
Small/Large/off and synthetic personal phrases/token/whole-path preferences.
All **5,588 request comparisons match byte for byte** in the exact exporter:
output, language, order, f64 score/bonus bits, flags, source/confirmation boundaries
and correction evidence. This is an equivalence check to the previous decoder,
not an independent linguistic-accuracy score.

`cargo test --workspace --locked` passes all 302 tests; strict workspace Clippy
and formatting checks pass. New lexical replay and dense opening/correction/
preference tests assert actual reuse, bounded retention and exact score bits.
The existing state-budget regression now also checks cached requests at cutoff.
The Release benchmark and native static library build succeeds. This follow-up
changes Rust, benchmarks and documentation; no Swift/app code is changed as part
of this follow-up, and no app build, installation or native host test is claimed.

Reproduce the final trace benchmark with the documented `si-benchmark conversion`
command. Its optional model `off`, context `none` and correction mode arguments
support separate matrix runs. `SI_BENCHMARK_TRACE=woxiangyaodeploy` selects one
trace. Raw before/after CSVs, prior binaries/sources, native exporters, seeded
request list, checksums and verification JSON are ignored under
`.build/decoder-optimization/`. The final paired files are `before-final.csv` and
`after-final.csv`; `comparison-summary.json` contains their parsed results.


## Correction scoring follow-up (2026-12-02)

This round optimizes correction scoring without changing correction discovery,
recall budgets or admission policy. The baseline is the immediately preceding
lexical/opening/completion-optimized decoder, not the original synchronous
implementation. The pre-change native library SHA-256 is
`4d3bd248b748eb1fbc7b4e10b818073e6007dcf1f09df28084683fa7135ace21`.

### Retained implementation

1. Keep the existing cheap probability-one/edit-cost gate. If an extension can
   still pass it, lazily prepare a tighter lexical/gram upper bound for the
   current source frontier. Ordinary Chinese histories taking an edited edge
   and already-corrected histories taking a normal edge have separate bounds.
   The bound includes base, user and app evidence plus the existing spelling
   cost. Optimistic sums round outward; actual scores retain their original
   arithmetic and insertion order.
2. Apply a separate terminal-completion mask to already-corrected continuations,
   using the current correction beam and confidence floors. These floors are
   monotonic during this expansion. Ties remain eligible, and whole-path
   preference evaluations retain their existing side effects. This avoids
   visiting combinations that cannot pass the original admission rules.

No probe limit, terminal limit, edit cost, confidence threshold, beam width,
model weight or language rule changes. The request-local probe cache remains
unchanged. New bound maps are transient per conversion/frontier; the existing
4 MiB retained client-cache budget is unchanged. Full cross-keystroke correction
probe-state caching and incremental suffix reachability are not implemented.

A bounded resource-local reading-geometry memo was also prototyped, including a
same-reading homophone fast path. It preserved candidate outputs, but repeated
runs showed inconsistent gains and regressions on the missing-key trace. The
prototype was removed, including its runtime fields and helper; rejected code
and raw measurements remain only in the ignored experiment directory.

### Measurements

Use the same production lexicon/grams, both languages, conservative correction,
Large model, fixed synthetic context and empty personal state described above.
The trace suite adds `nihaopengyuo` and `womenxuexizhongwne` to exercise adjacent
swaps; the existing long `wobuzhdao…` trace exercises a missing key. These are
synthetic spelling/edit traces, not recorded user input.

The frozen baseline and optimized Release binaries each use six measured
repetitions after two warmups per mode. Run order is baseline/new/new/baseline;
compilation, exact export verification and tests finish before timing. The
expanded baseline harness is built in an isolated local copy using the exact
saved pre-change decoder and identical new trace definitions.

For each table cell below, take the arithmetic mean of the two independent
runs' reported medians (or P95/P99 in the second table). These are not pooled
percentiles. Use cached mode on both sides. Complete-trace and phase summaries
are independent, so adding phase summaries need not reproduce the trace summary.

| Trace | Append phase before → after (ms) | Delete phase before → after (ms) | Combined before → after (ms) | Combined reduction |
| --- | ---: | ---: | ---: | ---: |
| `nihaopengyou` | 150.24 → 133.02 | 139.77 → 121.70 | 289.55 → 254.94 | 12.0% |
| `nihaopengyuo` | 150.68 → 135.35 | 137.20 → 123.00 | 288.29 → 258.58 | 10.3% |
| `womenxuexizhongwne` | 319.38 → 259.52 | 304.92 → 244.27 | 625.12 → 505.35 | 19.2% |
| `woxiangyaodeploy` | 311.48 → 267.17 | 260.21 → 224.07 | 570.95 → 491.82 | 13.9% |
| `womenxuexizhongwen` | 313.60 → 253.55 | 292.59 → 231.88 | 607.14 → 484.75 | 20.2% |
| `wobuzhdaonishibushiyigex` | 578.63 → 466.03 | 539.16 → 431.63 | 1120.48 → 898.26 | 19.8% |
| `woaiSwiftshurufa` | 138.92 → 142.12 | 130.27 → 132.76 | 269.99 → 275.08 | -1.9% |
| `lu:se` | 35.14 → 35.25 | 31.73 → 31.93 | 66.89 → 67.20 | -0.5% |
| `lüse` | 35.85 → 35.63 | 32.40 → 32.18 | 68.16 → 67.83 | 0.5% |
| `xi'an` | 42.18 → 43.94 | 32.73 → 34.17 | 75.02 → 78.22 | -4.3% |

The separate five-edit middle replacement/revisit trace measures
**53.27 → 57.99 ms**, an 8.9% regression (about 0.94 ms per authored edit on average
across the trace). The mixed-case identifier and some short separator cases
also regress slightly. Thus this is a measured heavy-correction trade-off,
not an all-input speedup. First/second runs and each synthetic input position
remain available in the raw CSVs so variability is visible.

| Trace | Edit phase | P50 before → after (ms) | P95 before → after (ms) | P99 before → after (ms) |
| --- | --- | ---: | ---: | ---: |
| `nihaopengyuo` | append | 10.42 → 9.49 | 44.25 → 33.74 | 44.85 → 34.27 |
| `nihaopengyuo` | delete | 10.83 → 9.38 | 44.15 → 33.92 | 44.45 → 34.31 |
| `womenxuexizhongwne` | append | 18.69 → 15.20 | 32.11 → 21.44 | 51.58 → 36.39 |
| `womenxuexizhongwne` | delete | 14.97 → 11.23 | 36.16 → 26.89 | 51.46 → 36.20 |
| `woxiangyaodeploy` | append | 14.47 → 14.06 | 48.25 → 35.45 | 51.17 → 36.16 |
| `woxiangyaodeploy` | delete | 12.71 → 12.17 | 48.36 → 35.13 | 50.23 → 36.49 |
| `wobuzhdaonishibushiyigex` | append | 24.55 → 16.32 | 43.44 → 34.78 | 47.45 → 36.96 |
| `wobuzhdaonishibushiyigex` | delete | 23.15 → 15.46 | 43.54 → 34.57 | 47.50 → 37.60 |

The single correction-off control run on `woxiangyaodeploy` measures
375.50 → 380.36 ms for the complete append/delete trace (1.3% slower).
It does not establish zero overhead when correction is off. All these times
are in-process candidate-generation work, excluding host IPC, key delivery,
marked text and AppKit rendering. They are not native input-to-display latency.

### Exact-result checks

The final old/new native exporters compare **692 requests × 13 configurations =
8,996 matching full candidate exports**. Requests include complete append/delete
traces, seeded typos, repeats, empty resets, casing, `u:`, decomposed umlauts and
explicit separators. Configurations cover correction off/conservative/higher,
full/preview, core language subsets/all disabled, Small/Large/off, synthetic
personal phrases and token/whole-path preferences, fixed/empty/unavailable
context. Exact outputs, order, language identity, f64 score/bonus bits, flags,
source/confirmation boundaries and correction kinds/spans all match.
The exports actually contain all three supported correction kinds: missing key,
neighbor key and adjacent swap. This is equivalence to the previous decoder,
not an independent language-quality score.

`cargo test --workspace --locked` passes all 303 tests. Strict workspace Clippy,
formatting, and Release benchmark/native-library builds pass. The new scoring
bound regression covers independent base trigram and user/app five-gram
probabilities, default/stronger weights, missing spelling costs, corrected status
and optimistic rounded sums. This round changes only Rust, synthetic benchmark
traces and documentation; no app build, installation or live host verification
is claimed.

Local artifacts are ignored under `.build/correction-optimization/`: saved
sources/libraries, isolated baseline build, exact exporters and requests,
`verification.json`, `correction-evidence-counts.json`, `comparison-summary.json`,
the four `before-1`/`after-1`/`after-2`/`before-2` CSVs and correction-off controls.
The retained source changes are in search pruning; the correction enumerator
and lookup implementation match the saved pre-change source byte for byte.

## Intel conversion path (2026-12-12)

Release x86_64 binaries ran under Rosetta on Apple Silicon. These measurements
cover in-process conversion only. They exclude host IPC, key handling and
candidate rendering. Native latency on a 2019 Intel Mac remains unverified.

The comparison uses the engine at `ae0f3d1` and the optimized engine with the
same synthetic benchmark inputs, both languages, conservative correction and
empty personal state. The `fragment` mode supplies `正在讨论输入法的性能问题`.
The sentence-start control appends `。`, allowing warm unconditional score
reuse. The Large model, lexicon and gram snapshots were unchanged.

| Trace | Context and model | Before P50 ms | After P50 ms | Before P95 ms | After P95 ms |
| --- | --- | ---: | ---: | ---: | ---: |
| `nihaopengyou` | fragment, Large | 41.59 | 30.39 | 79.89 | 64.77 |
| `womenxuexizhongwen` | fragment, Large | 35.53 | 27.80 | 81.91 | 57.27 |
| `woaiSwiftshurufa` | fragment, Large | 32.25 | 24.82 | 120.87 | 110.60 |
| `nihaopengyou` | fragment, off | 12.82 | 7.48 | 36.10 | 12.19 |
| `womenxuexizhongwen` | fragment, off | 16.67 | 9.07 | 49.51 | 22.71 |
| `woaiSwiftshurufa` | fragment, off | 8.64 | 4.44 | 34.21 | 20.61 |
| `nihaopengyou` | sentence start, Large | 17.85 | 10.65 | 56.35 | 23.51 |

Each row reports incremental edits over five full append/delete traces after
two warmups. Each trace ends with an empty reset. The six fragment cases
also matched across builds on all 184 edit results, comparing full synthetic
candidate exports including scores, ordering and confirmation boundaries.
Each build checks cached and fresh results before timing. See the
[benchmark commands](TESTING.md#incremental-conversion-and-background-candidate-delivery).

The largest remaining delays occur when scoring mixed input. A separate
cancellation check used 16 synthetic candidates with different initial Chinese
characters followed by ` Swift 输入法`. Over 20 measured pairs after two warmups,
the median full forward pass took 112.77 ms. With cancellation requested at
20 ms the median time from start to interruption was 22.01 ms. Every following
full pass reproduced the original score vector. Cancellation remains cooperative
and does not preempt a running matrix operation.

The separate `model-reuse` experiment detected 10 score-bit differences among
12 reused scores on the original x86_64 build and again with accelerated weight
conversion. Reusing conditional scores across different pool shapes remains
disabled. The conversion path keeps the same candidate pool and matrix shapes.

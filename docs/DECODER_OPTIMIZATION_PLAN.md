# Decoder optimization follow-up

Research date: 2026-12-02. Status: the lexical/opening reuse and completion
expansion steps are implemented; complete-result reuse and path-arena changes
remain proposals. This follows the measurements in
[PERFORMANCE_OPTIMIZATION.md](PERFORMANCE_OPTIMIZATION.md).

## Decision

Keep the cancellable worker, but prioritize less decoder work per edit. Extend
reuse to lexical graph construction and sentence-opening preparation, then
reduce the completion edge/path cross-product. Add bounded exact-result reuse
for revisited spellings so deletion does not require another full conversion.
Do not use the combined append/delete total as the sole success metric.

The existing frontier cache is useful but covers only part of conversion. Adding
capacity to that cache alone does not address the two largest remaining stages.
Model replacement, KV caching and narrower search beams are not prerequisites.

## Evidence from the current engine

An additional Release C-ABI harness uses `si_engine_candidates_with_work`, one
client cache per composition, both languages, conservative correction, Large
reranking and the same synthetic context as the earlier benchmark. It repeatedly
appends `woxiangyaodeploy` and deletes back through its prefixes; empty queries
are omitted. No installed input method or private profile is used.

An eight-second, nominal 1 ms CPU sample contains 6,392 conversion stacks:

| Mutually exclusive call-site group | Samples | Share |
| --- | ---: | ---: |
| Completion expansion | 2,626 | 41.08% |
| Sentence-opening preparation, including its suffix-reachability work | 1,939 | 30.33% |
| Other search, lookup and ordinary expansion | 1,823 | 28.52% |
| Final ranking and neural scoring | 4 | 0.06% |

These are stack-sample shares for one authored workload, not exact stage wall
times, a general model-cost claim or an end-to-end input latency measurement.
Inlining hides some cache-management work inside the broader groups. The C
harness runs on its own main thread; this does not mean the app's background
worker has moved back onto the UI thread.

Local artifacts are ignored under `.build/decoder-research/`: `profile.c`,
`incremental.sample.txt`, `profile.log` and `profile-summary.json`. The harness
links the saved optimized `target/release/libsi_macos_bridge.a`; it is not a new
app build. Resource identity is the same as the earlier performance report.

Inspection explains the limited reuse:

- `search.rs::run` calls `start_competition::prepare`, prepares mixed exact spans
  and does some lookup before `incremental::Reuse::new` restores any frontier.
- `RequestLookup` shares matches and correction probes within one request. Its
  match cache is recreated for the next edit; resource-level prefix/context
  caches already exist and should not be duplicated.
- The current cache keeps one previous search snapshot. It reconstructs current
  corrections and terminal completions. It does not retain a previous spelling's
  complete result for a later Backspace.
- `extend_completions` already has upper bounds and per-frontier bound reuse.
  Its stronger prefix mask is unavailable when there are Chinese corrected paths
  or applicable token/path preferences. A proposal must improve these cases,
  rather than merely add the bounds that already exist.
- `Path` keeps a full output `String` as well as an `Arc<Trace>`. A surviving
  extension copies its accumulated text. `WordScore` is already prepared outside
  the path loop, and boundary details already use lazy initialization.

## What other engines actually do

| Engine and inspected source | Verified mechanism | Application to SI |
| --- | --- | --- |
| [Fcitx/libime context](https://github.com/fcitx/libime/blob/53df6a248793f9a00c1769e658630de313f3e419/src/libime/pinyin/pinyincontext.cpp#L674-L710), [graph merge](https://github.com/fcitx/libime/blob/53df6a248793f9a00c1769e658630de313f3e419/src/libime/core/segmentgraph.cpp), [decoder](https://github.com/fcitx/libime/blob/53df6a248793f9a00c1769e658630de313f3e419/src/libime/core/decoder.cpp) | It parses a new segment graph, merges it with the old graph and discards affected lattice/match nodes. Decode skips retained graph nodes; frame and beam limits bound work. This is selective reuse, not a claim that parsing itself is fully incremental. | Retain lexical facts and dependency identities before scoring, not just already-scored paths. Preserve SI's own limits and ranking rules. |
| [msime decoder](https://github.com/metasequoiaime/msime/blob/b594beb7ef7cb93c44cb810ded4fec2619b98c1a/crates/engine/src/lattice/decode.rs#L630-L822), [dictionary caches](https://github.com/metasequoiaime/msime/blob/b594beb7ef7cb93c44cb810ded4fec2619b98c1a/crates/engine/src/quanpin/dictionary.rs#L76-L155), [merge call](https://github.com/metasequoiaime/msime/blob/b594beb7ef7cb93c44cb810ded4fec2619b98c1a/crates/engine/src/lattice/merge.rs) | It has separate raw-row, span and sentence-result caches. `BeamPrefixCache` retains up to 32 graphs' nonterminal columns and resumes a compatible shared prefix. Its documented prefix route excludes added correction edges. Hypotheses keep predecessor/edge references. | Separate reusable facts, search state and full results. Keep several useful checkpoints under a byte cap. The ordinary-prefix principle resembles SI's existing cache; adopting the number 32 alone would not solve SI's hot paths. |
| [Mozc N-best generator](https://github.com/google/mozc/blob/022575cac15d137e593cda8899f9aeeaecde8c90/src/converter/nbest_generator.cc#L325-L366) | It uses a heap-backed agenda and obtains further candidates through `Next` until the requested expansion is filled. | Consider demand-driven candidate extraction after lattice construction. This does not establish that SI can skip arbitrary lattice work or truncate its full API results. |
| [Rime translation](https://github.com/rime/librime/blob/492eec0fb6201fa0cf07fe0efd817398392525aa/src/rime/gear/script_translator.cc#L518-L558), [sentence construction](https://github.com/rime/librime/blob/492eec0fb6201fa0cf07fe0efd817398392525aa/src/rime/gear/poet.cc#L252-L318) | Translation exposes `Peek`/`Next`; sentence construction uses a bounded beam and rejects low-scoring extensions before constructing a new line. Sentence generation can already happen in `Evaluate`, so candidate iteration is not proof that all computation is lazy. | Separate path scoring from text materialization. Treat paging as a later optimization with explicit ordering proofs. |

These repositories provide design evidence, not an apples-to-apples speed
comparison. Their languages, dictionaries, candidate semantics and scoring
policies differ. No third-party implementation, dictionary or dependency is
introduced by this proposal.

## Implementation sequence

### 0. Make append and deletion independently measurable

Extend the synthetic benchmark to identify append, backward deletion, middle
replacement and revisit separately. Add benchmark-only counters/timers for
lexical enumeration, opening preparation, correction discovery, completion
edge/path pairs, exact scoring, output allocations and materialized bytes.
Record cache hits, invalidated spans, budget cutoffs and retained/peak memory.
Product typing must not log input or add stage diagnostics.

Use the current implementation as baseline and compare alternating runs. Keep
Large/Small/off, context present/absent, correction modes and empty/capacity
personal-state cases separate. A total-time improvement driven by deletion must
not be described as an append improvement. Retain the slow individual prefixes.

### 1. Retain lexical facts before the expensive preparation pass

Introduce a small Rust client-owned decoding state through the existing
`ConversionCache`/`ConversionWork` boundary. It owns source mapping, immutable
lexical edges and dependency versions. Both opening preparation and ordinary
decoding consume this graph; lookup remains independent of scoring policy.

Persist IDs and owned metadata rather than borrowed `Match` values. Anchor IDs
to the owning base/user/app snapshots, including alias/reading identity. Keep
terminal/completion views separate from stable exact-span facts: appending a
letter changes which edges are completions even when an earlier span is equal.

Determine invalidation from dependencies and open matching states, not a fixed
"last syllable" or fixed-character window. Mixed identifiers, long words,
abbreviations, separators and combining scalars can affect earlier decisions.
When a scalar joins an earlier grapheme, invalidate that source unit too.

Retain completed ordinary opening states/maxima by consumed span; recompute
affected destinations and terminal views. Preserve the existing
`final_start_words` optimization. Keep ordered transition counts and charge the
original work against existing preparation budgets when replaying cached work.
If a budget-dependent boundary cannot be reproduced, run the original pass.
Never use an unfinished partial maximum as a finished opening score.

Keep current correction evaluation initially. Later, reuse only its structural
edit matches; current suffix reachability, probe/terminal charges, confidence
floors and admission decisions must still be evaluated for the current request.
An old accepted correction is not a reusable current decision.

### 2. Reduce completion edge/path pairs, not beam width

Build on the existing completion bounds. Partition ordinary, corrected and
private lanes so one corrected path need not disable every ordinary-path mask.
Any new bound must include the applicable current context and consumed-spelling
preferences; it must not estimate the pending suffix or suppress another
enabled language. Personal, direct lexical and exact literal availability stay
independent.

Group identical `History` values within the current frontier and batch the
same exact word/history score once per group. Use compact local IDs/arrays and
bounded score blocks, not a new general-purpose per-pair HashMap: that experiment
already regressed. Include every `step` dependency, notably missing spelling,
consumed end and corrected status. Retain the original f64 operation order.

Separate score computation from semantic insertion. Replay path admission in
the existing source/edge order, preserve ties and duplicate confirmation
evidence, and retain any correction-floor side effects needed by later search.
A cheap bound may skip expensive scoring/materialization only when those
effects are also proven irrelevant. Reordering edges to fill a beam earlier is
not automatically equivalent to the current bounded search.

### 3. Make Backspace a result lookup when the exact request was seen

Keep a bounded ring of immutable completed Rust results for the current
composition. Look for an exact request hit before opening preparation. Deletion
or a middle-edit undo can then return a previous complete candidate vector,
including its scores and evidence, instead of solving the same request again.

The key must include exact source bytes, resource/config/model identity,
languages, correction/preview mode, context, phrases and all effective preference
score bits. A preference revision is sufficient only if it also covers any
time-derived score change. Normalized spelling alone is insufficient because
casing, aliases, source spans and the literal candidate differ. Cache complete
pool-relative neural results only for an identical complete request, not a
candidate string in isolation.

Use one byte-accounted client budget across retained graph/checkpoint/result
state, initially the existing 4 MiB cap. Evict deterministically and fall back
to ordinary conversion on a miss; do not multiply the cap by the number of
snapshots. Reset, focus loss and configuration/privacy changes release state.
Cancellation must prevent publishing an old result into a replacement session.
The frontend must still validate the current request and client on a hit.

This step can be developed independently after measurement; report its deletion
benefit separately. It cannot make the first visit to a spelling faster.

### 4. Remove full-prefix text copying where counters justify it

Use a compact per-session path arena with parent/edge indices and accumulated
length/spacing metadata. Reconstruct text and source/confirmation boundaries
for retained output candidates, or lazily where exact preference comparison
requires text. Do not replace exact identity with a hash: collisions must resolve
through exact comparison, canonical behavior and Unicode fallback must remain
valid, and normalization must not be assumed to stop at token boundaries.

Measure allocation/copy costs first. The existing trace sharing and lazy edge
details already avoid some allocations. Preserve the 4,096-byte constructed
output bound without building oversized strings, and retain resource ownership
and deterministic traceback evidence across edits.

Demand-driven N-best extraction is a later experiment. The engine and Settings
must still expose the full current result set. A native shortlist of 27 is not
permission to keep only 27 paths or reserve language slots. Publishing an early
page requires bounds covering every remaining path and model/preference
adjustment; an unresolved preview must not silently replace a selectable result.

## Verification and adoption

For each independent change, compare against an unmodified current decoder over
authored and seeded synthetic traces. Require exact candidate order, source and
output bytes, language identity, f64 bits, flags and source/confirmation evidence.
Cover direct/composed duplicates, corrected completions, prefixes with changing
remainders, both languages/all disabled, casing, `u:`, decomposed umlauts,
apostrophes, personal phrases, nonfirst preferences and resource/model changes.
Exercise budget exhaustion and cache eviction, not only successful hits.

Keep the uncached path as an oracle/fallback. Run the documented Cargo checks
for Rust changes and the required Swift checks/build when bridge/app code changes.
Native rapid confirmation, focus changes, shortcuts and candidate selection
still require the relevant [host checks](TESTING.md). The follow-up implementation
changes Rust conversion and synthetic benchmarks; no installation is performed.

Adopt a change only after exact-result parity and measured relevant per-edit
improvement; measure and disclose trade-offs in the other trace classes. The
final implementation bypasses early snapshots on short/uppercase inputs to
limit their maintenance cost, but retains the small residual short-trace costs
recorded in the results. No result-equivalence exception is accepted. Report
append/delete P50/P95/P99, slow-prefix cases, cancellations, retained/peak memory
and full parity together. Set no promised latency or speedup from another
engine's implementation. If exact reuse misses or new bounds remain loose,
record that result before considering any separately designed approximation.

## Implemented scope

The first implementation retains stable exact nonterminal lexical rows before
opening preparation and replays complete opening-column effects only when their
full ordered dependencies and current traversal budgets allow it. Terminal views
remain current. Expensive column snapshots dominated by changing terminal
completions are not retained. Measured short and mixed-case identifier traces
use normal preparation rather than paying for early snapshots: early lexical/
opening caching applies from eight normalized source units and skips input with
uppercase characters. Ordinary-frontier reuse remains available in those cases;
this is an optimization eligibility rule, not a language or ranking rule. The existing 4 MiB client cap is split 3 MiB for
ordinary frontiers and 1 MiB for lexical/opening evidence. There is no full-result
cache, checkpoint ring or path-arena conversion in this change.

Completion expansion uses dense per-frontier equal-history groups. It retains
original admission order, current corrected-lane evaluation and personalized
whole-path evaluation, including correction-floor effects of losing paths.
Ordinary lanes can use masks independently of those unbounded lanes, with
conservative token-bonus bounds and outward rounding. Widths and model scoring
are unchanged. See [the results](PERFORMANCE_OPTIMIZATION.md) for measurements
and exact-output verification; reuse counters are not latency guarantees.


The correction follow-up adds separate terminal masks for already-corrected
continuations and lazy source-specific lexical/gram bounds for edited extensions.
The ordinary-versus-corrected source histories stay separate. Actual score math,
probe budgets and confidence policy remain unchanged. A cross-request reading-
geometry memo experiment was rejected after inconsistent or regressed timings;
full correction-probe state and suffix-reachability reuse remain future work.

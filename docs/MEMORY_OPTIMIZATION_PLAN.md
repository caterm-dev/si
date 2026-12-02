# Memory optimization: mapped base resources and hot-page layout

Status: proposed follow-up, recorded on 2026-12-02. Read-only resource mapping,
hot-page placement and background prewarming are not implemented. This document
does not authorize installation, resource regeneration or a format migration.

## Objective and current evidence

Reduce SI's private memory while preserving the complete vocabulary, raw counts,
candidate availability, deterministic ranking and source-span behavior. Continue
from compact runtime indexes toward a base resource representation that can be
queried without fully expanding it into private heap arrays.

The current implementation uses [SILEX v4](SILEX_FORMAT.md),
[SIGRAM v5](SIGRAM_FORMAT.md), compact lookup records and compact written-text
segmentation records. Loaded primary readings share lookup keys. Base indexes
are shared across sparse user/app overlays. These changes do not yet provide
mapped-file queries. See [runtime architecture](ARCHITECTURE.md#rust-conversion)
and [verification](TESTING.md#compact-runtime-indexes-and-shared-loaded-readings).

The latest local process comparison measured:

| Measurement | SI | WeType 3.0.3 |
| --- | ---: | ---: |
| Current physical footprint | 316.3 MiB | 146.1 MiB |
| Peak physical footprint | 372.5 MiB | 275.4 MiB |
| Live malloc allocation size | 281.2 MiB | 28.6 MiB |

WeType's bundled dictionary/model mappings totaled approximately 236.6 MiB of
address space, with 103.8 MiB resident and no dirty pages in the sampled regions.
This establishes extensive read-only mapping, not its complete internal query
architecture. Resource sizes, activity and process ages differ. Do not add mapped
resident bytes directly to physical footprint or infer a matching SI memory
target from this comparison. Local metadata-only reports are under
`.build/memory-comparison-20261202/`; they are generated evidence, not required
repository inputs.

The previous isolated SI engine comparison measured 561.1 to 305.7 MiB footprint
with Large selected. This is distinct from an installed app measurement. The
goal remains lower sustained application memory; matching WeType's footprint is
not an established result or guarantee.

## Chosen direction

Map the complete immutable base resources read-only. Arrange frequently accessed
data into nearby pages, then prewarm a bounded subset on a background worker.
Keep cold data mapped and fully queryable; let the OS load it on demand.

```text
Validated immutable base resource generation
  -> one shared read-only mapping
       -> small directories and frequently used paths: clustered and prewarmed
       -> less-used candidate/text/gram blocks: loaded when accessed

User/app updates -> existing independent in-memory incremental overlays
```

Mapping the entire file reserves address space; it does not require every page
to be resident. Prewarming loads pages but does not pin them. Under memory
pressure the OS can reclaim clean pages, including previously warmed pages.
Do not introduce locked/pinned pages or a second persistent copy of the hot
dictionary in the initial implementation.

## Frequency, locality and page granularity

The OS brings pages into memory, not individual words. Determine the supported
platform's page size at runtime rather than assuming one fixed size. A layout
that mixes hot and cold records on each page defeats selective loading.

Use maintained dictionary/gram counts and synthetic query fixtures as the
initial heat evidence. Raw word frequency alone is insufficient:

| Data | Placement/prewarming considerations |
| --- | --- |
| Section directories and top-level spelling/syllable transitions | Frequently shared by unrelated queries; prioritize their access paths |
| Candidate groups | Keep a spelling's candidates and required metadata local; include index paths needed to reach them |
| Output text and primary readings | Place related referenced data nearby without duplicating exact text or identity |
| Gram histories and successor blocks | Consider history/transition counts and observed synthetic access, not only each word's unigram count |
| Long-tail words and gram groups | Keep reachable through the same exact query interface; load their pages on demand |

Select a byte/page budget, not a permanent top-N-word cutoff. Measure several
budgets before choosing a default. Frequency determines physical locality and
prewarming priority only; it must not introduce a new scoring component.

Preserve trie child ordering and group lookup invariants when arranging pages.
Sorting all existing records by frequency would break current binary searches
and cumulative offsets. Prototype section/block placement and logical-to-physical
references explicitly. Physical word placement need not equal WordId order. If
IDs change, rebuild/remap and validate the paired grams together; matching old
IDs is not a reason to retain a worse layout.

Initial product work does not collect real typing traces. Any later adaptive
heat experiment must be separately scoped, bounded and transient, without
persisting/logging input, token identities, host text or per-app typing traces,
and without network telemetry. Existing learning/history consent is unchanged.

## Direct access and resource ownership

Mapping alone is insufficient if loading still expands every key, count and
derived index into heap memory. Begin with base lexical conversion and reverse
written-text lookup; provide narrow read interfaces for exact matches, prefix
traversal, candidate iteration and word/text metadata. Rust remains responsible
for conversion and ranking. Keep language normalization in the engine and
storage independent of scoring policy.

Evaluate whether current v4 sections can serve these access patterns directly.
If additional navigation metadata or a derived base index is needed, measure its
total disk/resident cost and bind it to resource identity and build parameters.
Do not commit to a new version or file structure before the prototype shows its
actual memory and query behavior. Keep editable/offline tools and mutable
user/app stores usable through their existing boundaries.

Retain each immutable mapping and its validated generation for every borrowed
query view. Replacing a resource must not truncate or mutate a file still mapped
by readers. Use new files and the established atomic publication/ownership
scheme; old views remain valid until their last owner releases them. Mapping
and validation errors must be explicit. Validate lengths, offsets, alignment,
byte encodings and lexicon/gram pairing before exposing the reader.

Gram v5 currently deliberately trades compact disk storage for runtime direct/hash
directories. Keep that implementation as the baseline while evaluating mapped
gram sections separately. Do not replace it with an unmeasured compact query
path merely to reduce allocations. Model weight mapping is another later
experiment: backend alignment, operand ownership and actual copying must be
verified before claiming savings.

## Prewarming and performance expectations

Perform mapping, model/resource setup, validation and planned prewarming off the
key-event path. Bound the warm set and background work; avoid a full-file scan
or repeated warm pass on ordinary keystrokes, focus changes or every session.
Prewarming must not cause stale results or retain obsolete resource generations.

Already resident mapped pages can be read through memory addresses without a
per-query file-read system call. First access or access after reclamation can
fault and require storage I/O. Those faults may occur during a query even though
the query issues no explicit file-read call. Tight layouts can improve cache
locality, while packed integers and pointer navigation can add computation or
random accesses. Neither lower memory nor mapping proves faster typing.

Do not avoid cold faults by excluding cold candidates, changing recall limits or
silently returning only hot results. Measure cold and pressure-recovery tails;
rework layout/prewarming or reject a configuration with unacceptable stalls.

## Implementation sequence

1. Freeze a resource pair and baseline candidate outputs, process memory and
   latency measurements. Record build, resource hashes, enabled languages,
   selected model, learning configuration and active cache state.
2. Prototype an immutable mapped base reader with ordinary placement. Remove
   duplicate expanded storage from the measured path; verify exact behavior
   before adding heat-based placement.
3. Add clustered hot-page layout and bounded background prewarming. Compare
   no prewarming and multiple warm budgets using the same query fixtures.
4. Exercise existing user/app overlays, model switching, resource replacement,
   idle-session release and deletion. Check that mappings are shared once and
   obsolete generations release after their final owner.
5. Evaluate mapped grams and model operands only after the base reader's gains,
   costs and compatibility have been established. Update the implemented
   architecture and format documents when an approach actually ships.

## Acceptance and measurements

Use the same data and settings for every comparison. Report these separately:

- Physical footprint, RSS, live heap allocations, clean file-backed residency,
  loading peak, cache growth and post-idle memory. Include long-running sessions
  and controlled memory-pressure recovery; virtual mapping size is not usage.
- Startup and first composition, cold long-tail queries, warmed queries, and
  p50/p95/p99 request latency after pressure. Warm-file-cache opens are not cold
  startup tests. Do not globally flush the user's caches or stress the user's
  live input method as routine verification.
- Index-only lookup, prepared-context lookup and complete candidate generation
  with model inference; distinguish first history lookup from cache reuse.
- Both Small and Large, enabled/disabled languages, ambiguous Pinyin and spelling
  aliases, unfinished syllables, corrections, prefixes, mixed input, exact literal
  fallback and cold words promoted by preceding context or user/app evidence.

Require unchanged exact output bytes, IDs/pairing or an explicitly validated
remap, raw counts, language-aware identities, candidate availability, ordering
and consumed source boundaries. Compare complete engine results as well as
window lists. Run the relevant Cargo/bridge/resource checks and the host checks
in [TESTING.md](TESTING.md) before claiming native typing compatibility.

Choose numerical memory, warm-budget and tail-latency gates from the measured
prototype and product requirements. No specific 150 MB footprint or latency
improvement is promised by this proposal. Preserve the existing measured path
as a comparison/fallback while the experiment is unverified.

# SIGRAM version 5

New `si-gram` snapshots use a grouped physical representation and a separate
runtime history directory. All orders from two through five retain exact word
IDs and positive unsigned 64-bit occurrence counts. There is no pruning,
quantization, frequency decay, vocabulary change or ranking-policy change in
the codec. Existing versions 1–4 remain readable, including surface-token
models and legacy text-only pairing checksums.

## Disk representation

A snapshot contains a 32-byte header, one 32-byte section descriptor per order
through the highest nonempty order (at least order two), and those sections in
ascending order. Empty intermediate orders have an empty descriptor/payload.
Integers are unsigned, little endian, with no implicit padding.

| Header field | Bytes |
| --- | ---: |
| Magic `SIGRAM\x05\0` | 8 |
| Word-order checksum; zero means unbound | 8 |
| Flags: bit 0 surface tokens, bit 1 legacy text-only checksum | 4 |
| Highest serialized order, 2–5 | 4 |
| Reserved, must be zero | 8 |

Each section descriptor contains:

| Field | Bytes |
| --- | ---: |
| Row count, history count, maximum history word ID, maximum successor ID | 4 × 4 |
| Packed count byte length | 8 |
| History-ID, successor-ID, group-end and count-offset widths | 4 × 1 |
| Reserved, must be zero | 4 |

Word IDs and group ends select widths of 1–4 bytes; count offsets select
1–8 bytes. The body consists of:

1. Unique histories in lexicographic word-ID order, each with `order - 1` IDs.
2. Cumulative successor ends, one per history; each range is nonempty.
3. Consecutive successor IDs, strictly increasing within each history.
4. Starting byte offsets for fixed blocks of 256 row counts.
5. One width byte per count block, selecting 1, 2, 4 or 8 bytes.
6. Packed raw counts in row order, each using its block's fixed width.

A count can therefore be read directly from its block descriptor and position,
without decoding earlier counts. Larger observed values widen the affected
block on the next build; even `u64::MAX` is exact. Hash slots, empty hash
capacity and dense runtime offsets are not saved to disk.

The reader validates flags, widths, exact file size, sorted unique histories,
complete group coverage, ordered successors, declared ID maxima, count block
offsets/widths and positive counts before exposing the table. `BigramModel`
validates the complete directory/size but reads only the bigram payload, as
with legacy formats; invalid higher-order payload values are not checked by
that partial reader. Full `GramModel` loading validates every order.

## Runtime representation

Each order owns native u32 successor IDs and the packed count blocks. Loading
reconstructs the following private history directory:

- Bigrams use direct indexing when the first-word ordinal span is sufficiently
  dense. The offset array is capped at 2,097,152 entries and is also bounded by
  the observed history count. Sparse/high ordinals use the hash fallback.
- Other orders use deterministic open-addressed history hashing. Every lookup
  checks the complete history after selecting a slot. Hash collisions cannot
  produce a false gram match. Keys contain all history words, up to four.
- A group-to-slot map preserves efficient deterministic ordinal-order iteration
  for offline counting, learning, discovery, export and capacity pruning.

A prepared context borrows a contiguous native successor slice and a view of
the count blocks. Lookup binary searches only that successor slice. Ordinary
queries perform no allocation or I/O. The sorted temporary history arrays used
to construct the runtime directory are released before `open` returns; the
compact snapshot is not retained as an additional full model copy.

Builders and legacy readers produce this same runtime representation. Moving
counts back into a builder, incremental learning and pruning preserve exact
counts and deterministic iteration. The existing lexicon pairing checks remain
mandatory: this format does not make different word-ID assignments compatible.
Regenerating a lexicon with different IDs still requires its corresponding new
gram observations or an explicit remap.

## Writers and capacity limits

All existing build, ingest, add, learn, user-model and save paths write v5.
Reading a legacy file does not silently rewrite it. Saves retain the existing
owner-only temporary file, flush/sync and atomic rename behavior. App/user
transactions continue to publish their lexicon/gram pairs together. Older
executables cannot read v5 resources.

`GramModel::serialized_size` reports the exact current encoding size. Capacity
pruning measures candidate snapshots instead of subtracting a fixed byte cost
per row. Moving rows between count blocks can make compressed sizes locally
nonmonotonic. The capacity search keeps a verified fitting removal-prefix bound;
it preserves frequency/order priority, but does not promise the smallest number
of removed rows. Lexicon words are considered only after all gram rows have
been removed, retaining the previous capacity priority.

No automatic source-resource rebuild or deletion is implied. Rebuilding the
base lexicon and corpus with the existing maintenance commands writes SILEX v4
and SIGRAM v5. Existing local user profiles can continue to open old snapshots
and will write v5 on their next normal authorized save.

## Verification and measured fixture

Codec tests cover two through five word histories, deterministic ordered
iteration and save/reopen, empty and sparse-ID tables, `u32::MAX` ordinals,
block boundaries, all count widths through `u64::MAX`, builder reuse, exact and
prepared queries, legacy flags/pairing and malformed/truncated files. Capacity
regression tests include count-block shifts that invalidate fixed per-row size
estimates. Full engine/CLI tests exercise shared resources and persistence.

On 2026-12-01, a generated validation copy of the current 3,214,827 bigram and
778,655 trigram snapshot measured:

| Measurement | Value |
| --- | ---: |
| Original v3 file | 67,010,360 bytes |
| New v5 file | 24,242,185 bytes |
| Retained requested runtime allocations | 44,244,840 bytes |
| Peak requested allocations during v5 load | 47,758,240 bytes |

Every raw row/ID/count was checked against the original file's canonical
payload. The production representation is slightly larger than the preliminary
42.4 MB runtime prototype because it also retains the group-to-slot ordering map
and full-width block metadata. The reported allocation sizes exclude allocator
rounding, RSS, other engine indexes, model weights and app/UI memory. They are
not Activity Monitor footprint. The probe verifies that dropping the model
releases all retained model allocations.

The original snapshot SHA-256 is
`0d64b40a1ee2b8e719d6da8695e86bd0d5b904be4ca9b7e72d71a9595b566ecc`.
Sizes depend on vocabulary IDs, history sharing and count distributions; a
freshly regenerated corpus need not have these exact sizes.

Earlier layout microbenchmarks showed faster fresh-history lookup but some
regressions for already prepared-context hits with packed counts. This format
adopts that explicit tradeoff. Resource parity and a successful build do not
establish faster full candidate generation or live typing latency.

## Linked profile version 6

Registered User and App profiles start with `SIGRAM\x06\0`, the paired
linked SILEX checksum (u64), word count (u32) and one u32 public ID per
dense word code. A complete v5 word payload follows, with its usual
ordered-identity checksum. The payload uses dense codes into that table,
keeping integer widths independent of the ID partition. The reader verifies
the entire table against [linked SILEX](SILEX_FORMAT.md#linked-profile-version-5)
and rejects surface tokens, unbound or legacy checksums and out-of-range codes.
All integers are little endian. Standalone v5 files remain unchanged.

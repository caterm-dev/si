# SILEX version 4

SILEX is the language-independent lexicon snapshot format implemented by
`crates/si-lexicon`. New saves use version 4; versions 1–3 remain readable.
The file stores exact output UTF-8, opaque lookup bytes, primary readings,
alias associations and lossless unsigned 64-bit counts. No vocabulary is
removed, output normalized, frequency quantized or query result truncated.

Version 4 replaces repeated complete primary readings and key records with
shared component tries. The component codec splits opaque keys on the byte
`0x27` (apostrophe), preserving empty components and every original byte.
This gives full-Pinyin keys their syllable paths without making the lexicon
responsible for Pinyin validation, normalization or language IDs. Arbitrary
binary keys and indexes retain the same semantics. A key without apostrophes
is a single component; English currently uses this representation, without
adding a separate hash table.

## Layout

All integers are unsigned and little endian. Arrays have no implicit padding.
An integer array's width is stored explicitly and values are decoded without
assuming aligned native integer loads. Widths for offsets, labels and IDs are
1–4 bytes. Counts use 1, 2, 4 or 8 bytes selected by the largest stored count;
future larger counts widen the next snapshot rather than saturating or failing.
Widths describe the whole corresponding array, not individual values.

The file contains a 40-byte header, an ascending-index partition directory,
the word sections, and then each partition's trie and candidate sections.
There is no outer archive compression or whole-file decompression step.

| Header field | Bytes |
| --- | ---: |
| Magic `SILEX\0\x04\0` | 8 |
| Word count, text byte count, partition count, key count, posting count, total node count | 6 × 4 |
| Text-end, count, word-ID and primary-reference array widths | 4 × 1 |
| Reserved, must be zero | 4 |

Each directory record is 32 bytes:

| Partition field | Bytes |
| --- | ---: |
| Index ID, component count, component byte count, node count, terminal/key count, posting count | 6 × 4 |
| Component-end, component-label, child-end and posting-end widths | 4 × 1 |
| Total byte length of all reconstructed complete keys | 4 |

Directory counts and widths determine every section's position and size. All
partition totals must agree with the header, and the calculated file size must
match exactly before payload arrays are allocated.

The word sections, each in original `WordId` order except the text-order array:

1. Cumulative UTF-8 text ends, using the text-end width.
2. Raw occurrence counts, using the count width.
3. Text-order word IDs, using the word-ID width; this permutation orders exact
   text and primary identity for reverse lookup.
4. Primary-reading references, using the reference width. Zero means no primary
   reading. Other values are one plus the global terminal ordinal across
   partitions in directory order and nodes in breadth-first order.
5. Concatenated exact UTF-8 output text, without normalization.

Each index partition contains:

1. Cumulative component ends and concatenated component bytes. Components are
   unique and sorted by exact bytes; an empty component is permitted.
2. A component label for every trie node, in breadth-first order. Node zero is
   the root, with label zero as a reserved placeholder.
3. Cumulative child ends for every node. If the previous end is `p` and this
   node's end is `e`, its children occupy node indexes `[p+1, e+1)`. Siblings
   have increasing component labels; children always follow their parent.
4. A terminal bitmap, low bit first, padded with zero bits to a byte boundary.
   The root is not terminal. Set bits identify keys in breadth-first order.
5. Cumulative candidate/posting ends, one per terminal.
6. Contiguous word-ID postings, using the global word-ID width. Each terminal's
   IDs are strictly increasing. Aliases can reference the same word from other
   terminals or index partitions.

A terminal's parent chain reconstructs its exact key by joining component
bytes with `0x27`. Each word's primary reference identifies both its exact
reading and its index, so no second reading string or per-word index ID is
stored. Referenced primary keys must include that word in their postings.
Candidate blocks remain independently accessible and do not embed copies of
output text, counts or primary readings.

## Identity, editing and loading

The implementation preserves public `WordId` order on save; tree terminal order
is independent of word order. This is an implementation choice, not a requirement
that future format changes retain physical word placement. The current re-encode
therefore does not require rebuilding grams: the paired checksum is over word
identities rather than SILEX bytes.

The editable `Lexicon` API uses packed byte-key arrays and pending edit maps.
Opening v4 validates and reconstructs byte-ordered exact/prefix iteration, but
loaded primary readings remain u32 references into those shared lookup keys;
no per-word duplicate reading byte pool is reconstructed. Appended words retain
their own pending reading suffix. Key compaction remaps the loaded references
before publishing a changed index, preserving primary/alias distinction.
Loaded vectors are trimmed and reconstruction buffers reserve validated sizes.
`words_by_text` streams the sorted word-ID directory while merging pending IDs;
`text` borrows exact output bytes without decoding reading/count metadata.

The engine builds compact ID-based lookup and written-text records over these
resources. The editable reader reconstructs arrays in memory. The macOS app
can map those decoded arrays from a separate build-time index. Neither reader
queries the on-disk trie directly. File bytes, IDs, counts and ranking policy
are unchanged. Runtime
allocation reductions must be measured independently of file-size reductions.

Saving and in-place repacking use the existing synced sibling temporary file and
atomic rename. The CLI's in-place operation holds the normal sidecar writer lock
and rejects a pending corpus publication. A distinct output must not exist.
Versions 1–3 are never silently overwritten on read. A later authorized save
writes v4. Older executables cannot read v4 files.

`serialized_size` measures the actual v4 encoding. Capacity pruning measures
retained snapshots because shared paths and selected integer widths make
per-word byte costs nonadditive. It still removes lowest counts first, breaking
ties by old word ID, without changing any surviving frequency.

## Re-encode and verify

Use a new output for an inspectable conversion:

```sh
cargo run --release --locked -p si-cli -- lexicon repack Data/Engine/main.silex .build/si-data/main-v4.silex
cargo run --release --locked -p si-cli -- check-resources .build/si-data/main-v4.silex Data/Engine/words.sigram
```

To atomically upgrade the source after review, pass the same path twice:

```sh
cargo run --release --locked -p si-cli -- lexicon repack Data/Engine/main.silex Data/Engine/main.silex
```

Full snapshot exports from before and after should be byte-identical, including
IDs, exact output, primary reading, counts and aliases. Tests additionally cover
binary keys, repeated/leading/trailing separators, multiple readings, canonical
Unicode distinctions, count and ID width boundaries, deep paths, corruption,
truncation, editing, legacy reads, pruning and atomic replacement.

## Measured base snapshot

On 2026-12-01, the current local base snapshot re-encoded as follows:

| Measurement | V3 | V4 |
| --- | ---: | ---: |
| File bytes | 105,007,315 | 53,533,211 |
| Decimal MB | 105.01 | 53.53 |
| MiB | 100.14 | 51.05 |
| Words | 1,336,508 | 1,336,508 |
| Lookup keys | 1,150,258 | 1,150,258 |
| Postings | 1,336,504 | 1,336,504 |

This is a 49.02% file-size reduction with identical complete snapshot exports.
The Pinyin partition has 437 distinct components and 2,298,535 nodes; its label
and child-end arrays use 2 and 3 bytes per node, plus the terminal bitmap.
Word arrays use 3-byte text ends, 4-byte counts, 3-byte word IDs and 3-byte
primary references. The existing word-gram resource validates unchanged.

The measured source SHA-256 is
`d33c96e6b9c75f920b76e791394c9ea267edccc5dc85bbff73a014e7fbbfa014`;
the v4 SHA-256 is
`c2557d916537ad475f1a0e42a0e00b6b5ff2413355fa6a01cefe6e62f29c4355`.
These describe this generated snapshot, not every future vocabulary build.

## Linked profile version 5

The engine stores registered learning profiles in a separate little-endian
format. The first eight bytes are `SILEX\0\x05U` for User or `SILEX\0\x05A`
for App. Two u64 fields identify the Main namespace and the ordered resolved
identities, followed by a u32 word count. Rows appear in dense code order.
Each contains a u32 persistent ID and one count byte. A byte of 255 signals
a following u64 carrying the full count. A high-bit ID also carries an
inline identity, consisting of u32 byte length and UTF-8 text, u32 index,
then u32 key length and exact primary bytes. Index zero and zero key length
indicate a missing reading. Main references omit the inline identity.

Extra aliases follow the word rows. Each has a u32 dense code, u32 index,
u32 key length and key bytes. The final u64 is FNV-1a over all preceding
bytes. Resolve with the matching [Main registry](ARCHITECTURE.md#persistent-main-word-ids)
and check the paired SIGRAM dictionary before accepting the result.

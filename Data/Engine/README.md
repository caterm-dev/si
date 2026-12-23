# App conversion resources

SI packages these paired base snapshots in both Debug and Release builds.
The build copies them to
`SI.app/Contents/Resources/SIEngine/`.

| File | Contents |
| --- | --- |
| `main.silex` | Git LFS-tracked base lexicon |
| `main.siids` | Version-controlled stable word-ID registry for the paired lexicon |
| `words.sigram` | Git LFS-tracked word-gram counts keyed by the paired lexicon's word IDs |

Install Git LFS and retrieve both snapshots before building or validating:

```sh
git lfs install
git lfs pull
```

The repository's `.gitattributes` rules store both files as LFS pointers.
The working copy must contain both downloaded binaries.

These snapshots were moved byte-for-byte from the existing local
`.build/si-data/` resources. The
[resource workflow](../../README.md#rust-engine-workspace) documents dictionary
compilation, corpus ingestion and word discovery.

## Maintaining stable IDs

Keep the last released `main.silex` and `main.siids` together until the new
pair has passed validation. Preserve a single registry lineage across releases.
The in-place merge, add, learn, delete and paragraph ingest commands maintain
the registry under the lexicon writer lock. Count changes keep the same IDs.
Commit the updated registry with any base changes. The app build checks
the registry against the exact ordered identities before packaging.

For a full rebuild, stage new files in a separate directory. Run the following
from the repository root while `Data/Engine` still contains the previous release.

```sh
work="$(mktemp -d)"
./scripts/si-lexicon-build.sh "$work/main.silex"
cargo run --release --locked -p si-cli -- word-ids "$work/main.silex" "$work/main.siids" Data/Engine/main.silex
cargo run --release --locked -p si-cli -- check-resources "$work/main.silex"
```

Omitting the previous lexicon initializes a new namespace. Use that form only
for an independent dictionary. Never reset the released registry or use a
private lexicon as its source. Generate the paired grams in the staging
directory, validate all three files and replace them together. A fresh lexicon must use the dense ordinals expected by the gram
snapshot. Regenerate its word grams when the pair fails compatibility checks.

```sh
cargo run --release --locked -p si-cli -- check-resources Data/Engine/main.silex Data/Engine/words.sigram
```

The maintenance scripts use this directory for base resources. For routine
CSV additions, run `./scripts/si-lexicon-merge.sh` to merge all maintained
Chinese and English CSVs into the existing lexicon without changing old IDs,
counts or gram bytes. Pass `--overwrite-weight` only to explicitly replace
existing counts with the summed CSV weights. Entries missing from the CSVs
remain available. New words do not gain historical gram observations.
Use `si-cli lexicon delete main.silex <index> <reading> <text> --grams words.sigram`
for one exact primary identity and its aliases; run it with the full resource
paths from the repository root. It removes dependent gram rows and remaps the
surviving IDs and grams without reprocessing the corpus or changing other counts.
Remove the corresponding CSV row too. Retry the same command after an interrupted
publication. `--standalone` is only for lexicons with no paired grams.
For bulk removals from CSVs, generate a fresh lexicon at a temporary path,
regenerate its registry and word grams, then validate and replace all three files. Incremental imports
preserve existing word IDs. Generated exports, review CSVs and lock files remain ignored.
Local user dictionaries and profiles belong in ignored paths such as
`.build/si-data/`.

New dictionary saves use [SILEX v4](../../docs/SILEX_FORMAT.md). To re-encode
an existing base without changing its word IDs, vocabulary, counts or paired
grams, use `si-cli lexicon repack main.silex main-v4.silex` with a new output,
then validate the pair. Passing the same source and output path upgrades it
atomically under the normal writer lock. Reading an older snapshot alone does
not rewrite it. Older SI executables cannot open a v4 file.

New gram writes use [SIGRAM v5](../../docs/SIGRAM_FORMAT.md). A fresh corpus
build/ingest writes grouped compact data and the engine constructs its query
directory when opening it. Runtime hash slots are not stored in the file.
Versions 1–4 remain readable, but older executables cannot open v5. Rebuild the
gram resource together with a freshly rebuilt lexicon when word IDs change;
this code change does not automatically replace the current base resources.

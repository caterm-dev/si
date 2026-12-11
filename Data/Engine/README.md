# App conversion resources

SI packages these paired base snapshots in both Debug and Release builds.
The build copies them to
`SI.app/Contents/Resources/SIEngine/`.

| File | Contents |
| --- | --- |
| `main.silex` | Locally generated base lexicon, ignored by Git |
| `words.sigram` | Git LFS-tracked word-gram counts keyed by the paired lexicon's word IDs |

Install Git LFS and retrieve the snapshot before building or validating:

```sh
git lfs install
git lfs pull
```

The repository's `.gitattributes` rule stores this file as an LFS pointer in
Git; the working copy must contain the downloaded binary snapshot.

These snapshots were moved byte-for-byte from the existing local
`.build/si-data/` resources. Source notices and license texts accompany the
app under [Chinese notices](../../mac/SI/Core/Resources/Chinese/) and
[English notices](../../mac/SI/Core/Resources/English/). The
[resource workflow](../../README.md#rust-engine-workspace) documents dictionary
compilation, corpus ingestion and word discovery.

Generate a missing base lexicon from the maintained CSVs with
`./scripts/si-lexicon-build.sh`. Validate the pair after generating or updating
either snapshot. A fresh lexicon must use the word IDs expected by the gram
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
regenerate its word grams, then replace and validate the pair together. Incremental imports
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

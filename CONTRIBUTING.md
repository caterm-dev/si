# Contributing to SI

Thanks for helping build SI. The product principle is simple: Chinese and English are always enabled together through one input source. Ambiguous input should expose choices from both languages.

## Development

1. Install Xcode 26 or later and select it as the active developer directory.
2. Install Rust 1.89 or later and add the Apple Silicon and Intel macOS targets for universal builds. Generate `Data/Engine/main.silex` from the maintained CSVs with `./scripts/si-lexicon-build.sh` and validate it against the tracked `words.sigram`. Open `mac/SI.xcodeproj` and choose the shared SI scheme.
3. For macOS app code changes beyond vocabulary maintenance, run `./scripts/test.sh` and `./scripts/build.sh` before submitting.
4. For input-method changes, complete the relevant checks in [docs/TESTING.md](docs/TESTING.md).

The Swift package tests the same core files compiled by the macOS app. Use Swift 6 language mode. Keep language providers independent of AppKit and SwiftUI. Add focused tests for candidate ranking, ambiguity, state transitions, or regressions when behavior changes.

For Rust changes, run the [Cargo checks](README.md#rust-engine-workspace).
Use `si-cli` in the same guide for local Rust lexicon and corpus imports.
Use synthetic data for the performance benchmark.

New gram saves use [SIGRAM v5](docs/SIGRAM_FORMAT.md), with grouped disk storage
and runtime direct/hash directories. Preserve exact u64 counts, word-ID pairing,
ordered iteration, old-profile reads and capacity checks when changing this
format. Compressed row sizes are not a fixed per-order constant.

New dictionary saves use [SILEX v4](docs/SILEX_FORMAT.md). Legacy snapshots
remain readable and can be re-encoded with `si-cli lexicon repack <source>
<output>`. Preserve complete snapshot exports when validating format changes;
matching file sizes or word counts alone does not prove data equivalence.

For dictionary changes, edit `Data/Chinese/*.csv` and `Data/English/*.csv`.
Keep the `text,reading,weight` header and explicit nonnegative integer counts;
repeated exact identities sum across all files in the import. Use
`si-cli lexicon build` to validate a fresh dictionary. For a targeted offline
frequency edit, use `si-cli lexicon update <lexicon.silex> <index> <reading> <text> <count>`;
it sets one existing primary identity's absolute count and preserves other
entries and gram compatibility. To append one new primary identity, use
`si-cli lexicon add <lexicon.silex> <index> <reading> <text> <count>`;
an existing identity is an error. It preserves existing IDs and paired grams.
For bulk additions, use `./scripts/si-lexicon-merge.sh` or
`si-cli lexicon merge <lexicon.silex> <index> <csv-or-dir> ...`. Existing IDs,
aliases and counts are preserved; duplicate CSV identities sum before merging.
Use `lexicon merge --overwrite-weight ...` only to explicitly replace existing
counts with the CSV totals, including any corpus-derived frequency. Missing
CSV entries are not deleted. Use `si-cli lexicon delete <lexicon.silex> <index>
<reading> <text> --grams <grams.sigram>` for one exact primary identity and its
aliases. It remaps surviving IDs and gram rows, drops rows containing that word
and preserves other counts. Use `--standalone` only without paired grams. Remove
the CSV row as well to prevent re-import; repeat the same deletion command to
resume interrupted publication. Bulk removal from CSVs or rebuilding historical
corpus segmentation requires a fresh `lexicon build` and regenerated paired grams. See
[vocabulary maintenance](README.md#vocabulary-maintenance).
Retain source attribution/licenses with the dictionary resources. New external
sources still require the review below. Private phrases, learning and history
are never ordinary dictionary inputs. For vocabulary-only changes, validate
the data and regenerate resources as needed; do not run app regression suites
or builds unless requested.

## Local corpus and model artifacts

Keep the maintained dictionary CSVs, manifests and attribution in Git.
Keep the app's base word-gram snapshot under Git LFS in `Data/Engine/`.
Install Git LFS and run `git lfs install` once, then `git lfs pull` after
checkout to retrieve the snapshot. Preserve its `.gitattributes` tracking rule.
Generate `main.silex` locally from the maintained CSVs. It is ignored by Git.
Validate the pair with `si-cli check-resources` after updates.
Review snapshot changes together with their
vocabulary or corpus changes and existing source notices.

The app's Large FP16 inference bundle is tracked in `Data/RerankerLarge/` with
its checkpoint identity and selected-source notices. `Data/RerankerSmall/` remains
an offline experiment resource and is not packaged in the app.
Keep its weights, tokenizer metadata and provenance together when updating it.
Use `scripts/convert-reranker-fp16.py` on a verified FP32 resource bundle to
reproduce the FP16 derivation; preserve source checksums and report ranking changes.

Keep maintained [Pinyin training CSVs](llm/pinyin_to_text/data/README.md) and their provenance declarations in Git.

Downloaded archives, generated lexical tables, prepared training bundles, virtual environments, caches, checkpoints, exports and reports stay local under the ignored paths. Recreate them with the explicit commands in [the corpus guide](corpus/README.md#download-prepare-and-verify) and each [model guide](llm/README.md). Use a fresh output directory when preparing an immutable bundle. Reviewed corpus metadata referenced by `sources.lock.json` stays tracked so a fresh checkout can validate sources before downloading.

To stop tracking an artifact accidentally added earlier, use `git rm --cached` with its exact path and commit the removal together with its ignore rule. This preserves the local copy; later downloads or regeneration remain ignored. It does not remove blobs from earlier commits or shrink existing Git history. Do not use `git add -f` for these artifacts. Before committing, `git ls-files -ci --exclude-standard -- corpus llm` should return no paths.

## Pull requests

- Describe the user-visible problem, resulting behavior, and validation performed.
- Keep changes focused and use English for code identifiers, comments, documentation, source localization keys, issues, and pull requests. Keep app translations in the matching `Localizable.strings` resources with identical keys and format arguments. Translations, language examples and lexicons use their native scripts.
- Do not introduce a current-language mode, a language toggle shortcut, or a ranking rule that silently hides other enabled languages.
- Keep the original input available, including unknown words and identifiers.
- Keep typed content out of diagnostic logs. Keep input and host context local. Input History retains SI submissions under its own opt-in. [Sentence Learning](docs/PRIVACY.md#sentence-learning) uses transient active-field snapshots around Return and stores derived vocabulary and word counts in the local Rust model. Keep Input History separate from ranking and learning. Preserve secure-input, deletion and storage-error safeguards. Explicitly shared exports may become private offline candidate data through the documented receiver workflow. Never commit contributions, infer redistribution rights or silently append them to maintained datasets.
- Discuss third-party engines, dictionaries, models, and large dependencies in an issue first. Include their license and data provenance.
- Leave signing identities, provisioning profiles, user-specific Xcode state, and build products out of commits.

By contributing, you agree that your contribution will be distributed under the repository's existing GPLv3 license. Do not include material you lack permission to distribute.

## Bug reports and ideas

Use the GitHub issue templates. For typing bugs, include macOS/Xcode versions, host application, a non-sensitive input example, the expected candidates or output, and the actual result.

Treat other contributors respectfully. Discuss technical decisions with concrete examples and reproducible evidence.

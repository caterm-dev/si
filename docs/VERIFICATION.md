# Implementation verification

## Input History removal — December 11, 2026

- Removed submission recording, history settings/views, SQLite storage and
  export, history-specific tests, obsolete commit reasons and receiver-workflow
  documentation. No Input History implementation remains in the app or package.
- `./scripts/build.sh` passed for the unsigned Debug app.
- `./scripts/test.sh --disable-sandbox --filter
  'SentenceLearningSettingsTests|CompositionLearningTests|ApplicationVocabularyLearningTests|InputSessionTests|LocalizationTests|InterfaceLanguageSettingsTests|LanguageSettingsTests|CandidateAppearanceSettingsTests|PunctuationSettingsTests|ControlInput|DirectInputShortcutTests'`
  passed all 90 selected tests. The Sentence Learning test also checks explicit
  deletion of the retired Sentence History archive and all SQLite sidecars.
- The full `./scripts/test.sh --disable-sandbox` run did not pass. Failures in
  App Learning storage/settings, candidate presentation and vocabulary/ranking,
  including the storage index-out-of-range crash, were reproduced using the
  pre-change `HEAD` Swift sources and the same synthetic Rust resources.
- Website generation, localized links/anchors/assets, candidate animation,
  release-refresh fixtures, localization plist validation and local Markdown
  link-target checks passed.
- Existing Input History files and exports remain on disk; the app no longer
  opens or writes them. No installation, native host typing, Settings appearance,
  keyboard or VoiceOver verification was performed.

## Rust conversion cleanup — November 13, 2026

- Cargo formatting, Clippy with warnings denied, and the Rust workspace tests
  passed.
- SwiftPM ran 388 tests using `./scripts/test.sh --disable-sandbox`. The run
  recorded eight known assertions for the same missing composed Chinese
  candidate. [Known recall miss](TESTING.md#known-rust-recall-misses)
- The arm64/x86_64 Release app built and passed resource inspection. The
  standalone lexicon compiled from the tracked CSVs matched the bundled
  dictionary byte for byte.
- Packaging and installer fixtures (65), vocabulary fixtures (13), offline
  corpus fixtures (63), ranking dataset fixtures (4), input-history tool
  fixtures (7) and small-model fixtures (19) passed. The 220-query dataset
  reproduced byte for byte.
- Native InputMethodKit typing, registration, focus changes, VoiceOver and
  host-app compatibility remain open. [Host checklist](TESTING.md#manual-input-method-verification)

Earlier measurements and migration records are available from the Git
revision that removed the Swift conversion stack.

```sh
git show 0509cb3:docs/TESTING.md
git show 0509cb3:docs/VERIFICATION.md
git show 0509cb3:docs/IMPLEMENTATION_PLAN.md
```

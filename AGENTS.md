# Agent instructions for SI

These instructions apply to the entire repository. Follow more specific instructions in a nested `AGENTS.md` when present. Keep changes focused on the requested task and preserve unrelated work.

## Project and product contract

SI is a macOS input method using Swift, AppKit, InputMethodKit, and SwiftUI. It is currently a development preview with maintained Chinese and English vocabularies, bounded Pinyin/mixed decoding, personal phrases, caret editing, and opt-in Personal Learning. Production vocabulary coverage and host-app compatibility remain unproven.

- Expose one input source. Chinese and English are always enabled together; Settings and the input menu have no language-enable controls, active-language mode or language-switch shortcut. Shift and Caps Lock must not become language toggles.
- Query every enabled provider for a composition. Keep ambiguous matches from different languages available; ranking must not silently suppress another enabled language.
- Preserve the exact original input as an explicit candidate for every nonempty composition, including unknown words, capitalization and identifiers. Core/library fixtures may still request explicit language subsets, including none. Empty input yields no candidates.
- Keep candidate ordering deterministic. Candidate identity includes language, so identical text from different languages remains distinguishable. The input window may shortlist up to 27 merged results, preserving the exact original input. Chinese, English and mixed candidates qualify by score under the same presentation limits; do not reserve a language's first candidate or first complete word. The engine and Settings preview retain full results.
- Do not present unchecked roadmap items, such as internal pair/sentence context, fuzzy decoding, or broad vocabulary coverage, as implemented features. Keep implemented capabilities and their limits distinct.

Read `README.md`, `CONTRIBUTING.md`, and the relevant sections of `docs/ARCHITECTURE.md` before changing behavior. Use `docs/TESTING.md` for integration checks and `docs/ROADMAP.md` for planned capabilities. Inspect the implementation when documentation and code disagree; report or resolve discrepancies relevant to the task.

## Repository map and boundaries

| Path | Responsibility |
| --- | --- |
| `mac/SI/Core/` | Shared candidate models, providers, merging, and composition state |
| `mac/SI/InputMethod/` | InputMethodKit events, marked text, candidate presentation, and client commits |
| `mac/SI/App/` | Application lifecycle, retained IMKServer, and Settings presentation |
| `mac/SI/Settings/` | SwiftUI settings, fixed bilingual configuration, and candidate preview |
| `mac/SI/Storage/` | Actor-isolated private learning archive and revision-ordered writes |
| `mac/Support/Info.plist` | Input-source registration and bundle metadata |
| `mac/SI.xcodeproj/` | macOS app target and shared SI scheme |
| `Package.swift`, `Tests/` | Shared core/storage/settings models and Swift Testing tests |
| `Tools/SIBenchmark/` | Synthetic Release-mode candidate-generation measurements |
| `crates/si-cli/` | Local lexicon and corpus build commands backed by `si-engine` |
| `crates/si-engine/` | Platform-independent Rust conversion engine under development |
| `crates/si-lexicon/` | Language-independent lexicon, word IDs, and exact and prefix lookup |
| `crates/si-gram/` | N-gram occurrence counts and lookup keyed by lexicon word IDs |
| `crates/si-benchmark/` | Synthetic Rust benchmarks |
| `scripts/` | Supported build, test, icon-generation, and local-install entry points |

- The Swift package and Xcode app share the Swift core and Rust conversion bridge. Keep app conversion and engine tests on the shared implementation.
- Keep the core independent of AppKit, SwiftUI, InputMethodKit, UserDefaults, and application lifecycle. Providers produce candidates; the engine merges them; `InputSession` owns composition state; the controller adapts host events.
- Keep composition state per client session. Do not move buffers or candidate selection into process-wide shared state.
- Keep the app's fixed bilingual language set in `LanguageSettings`; ignore retired language-enable preferences. Do not scatter preference keys or preference reads throughout the core.
- Prefer small changes within these boundaries over new frameworks, generic infrastructure, or unrelated refactors.

## Rust engine architecture and app integration

The macOS app uses the Rust engine for lexical conversion. Describe Rust capabilities and app integration according to what has shipped or been verified.

- Keep the conversion pipeline in Rust. It owns lexicon and n-gram lookup, input normalization and segmentation, decoding and candidate generation, scoring, and final ranking. Keep any future Transformer scoring or reranking inside the engine and within the existing privacy and responsiveness boundaries.
- Design for high cohesion and low coupling. Give each module a clear responsibility, keep implementation details private, and expose small, typed interfaces for the data that crosses boundaries. Keep dependencies acyclic. Use Rust modules by default and split out a crate when it needs a distinct dependency boundary or independent reuse.
- Keep lexicon and n-gram storage independent of decoding and ranking policy. Reuse the word IDs from the paired lexicon file for n-gram lookup. Store each lexicon, including a user lexicon, in a separate file. Keep normalization and source-span mapping together, candidate generation responsible for producing candidate paths, and ranking responsible for combining scores and applying deterministic tie-breaks. Keep pipeline orchestration in `si-engine`.
- Make scoring components independently testable and replaceable behind narrow interfaces. Future Transformer integration should plug into the engine's scoring or reranking stage, with the existing ranking path available when the model is disabled or unavailable. Keep model-specific dependencies local to that component.
- Keep the Rust core platform-independent. Integrate it through a thin Swift bridge that translates requests and results and defines ownership, errors, and offset units across the boundary. Swift continues to own InputMethodKit event handling, per-client session lifecycle, marked text, candidate presentation, host commits, settings, and privacy checks. Preserve exact source and output bytes and convert to UTF-16 offsets at the AppKit/InputMethodKit boundary.
- Before switching the app to Rust, verify the existing product and input-method contracts with synthetic fixtures and the relevant host-app checks in `docs/TESTING.md`. Run the Cargo checks documented in `README.md` for Rust code changes.

## Input-method correctness

- Treat key handling as a host-application contract. Returning `true` consumes an event; returning `false` lets it continue. Avoid dropped keys, duplicate commits, and accidental insertion of control characters.
- Preserve Space/number/mouse selection (including prefix confirmation), Return committing exact remaining spelling, Escape cancelling, and shortcuts retaining literal text. Punctuation/Tab follow `PunctuationBehavior`; never duplicate a key when inserting a replacement. English/code safeguards apply in both candidate-confirming policies. Punctuation candidates are independently opt-in and off by default. Outside composition, mapped common punctuation starts language-labeled candidates only when that option and a language are enabled; other punctuation passes through. Punctuation candidates never train vocabulary/context or append an automatic space.
- Prefix commits consume exact source-character boundaries, including normalized ü/u: spellings and trailing syllable separators, and leave the rest marked/editable. Do not append an English space while a remainder is pending. Whole candidates and prefixes compete using only the spelling each candidate consumes. Do not estimate pending-suffix conversions, charge extra prefix confirmation costs or scale prefix preferences by total input length; only consumed spelling can receive prefix learning/context preferences. Production coverage ordering groups complete candidates ahead of prefixes and orders prefix spans by consumed length before comparing scores within a span. Within a span, do not reserve positions by lexical-unit count or word/character type. The input window preserves engine order when shortlisting; explicit personal pins retain their own contract.
- Keep prefix scores independent of the pending remainder. Apply whole/prefix and eligible previous-word preferences before their presentation limits, using only consumed source spelling for prefixes. Preserve bounded terminal base/personalized alternatives and two distinct prefix results per language combination/span; low-cost direct paths must not erase higher-scoring equivalent composed candidates. Prefix commits and automatic-confirmation evidence must validate exact source and output-byte boundaries, preserve explicit spelling separators and aliases, remain bounded and avoid persisting hypothetical suffixes.
- Keep buffer, marked text, selected candidate, and candidate-window visibility consistent after edits, commits, cancellation, configuration changes, and focus changes. Stale selections must not replace current input.
- Use UTF-16 offsets for AppKit/InputMethodKit `NSRange` values. Do not substitute Swift character counts for UTF-16 lengths. Keep user-visible deletion character-aware.
- Preserve composition-caret editing, including scalars that join into graphemes. Left/Right and Home/End edit marked text; Up/Down and page keys navigate the client-local candidate selection. The nonactivating AppKit window, displayed numbers, mouse clicks, and keyboard confirmation must use that same page/index without taking host focus. Navigation outside composition must break previous-word context.
- Candidate labels are presentation data. Commit only candidate text, without language labels or other UI decoration.
- Retain the `IMKServer` for the process lifetime. Closing Settings must not terminate the input-method server.
- Keep the Objective-C name `SIInputController`, the controller entry in `Info.plist`, the connection name, and bundle settings consistent. Registration changes require explicit consideration of existing installations.

## Concurrency and responsiveness

- Use Swift 6 language mode and preserve explicit actor isolation. UI and mutable controller state belong on the main actor.
- The existing Objective-C callback bridge uses `MainActor.assumeIsolated`, narrowly scoped `nonisolated(unsafe)` locals, and `@unchecked Sendable`. These rely on InputMethodKit's callback threading behavior; they are not general solutions to concurrency errors. Do not expand their use without documenting and validating the isolation assumption.
- Keep the keystroke path responsive. Do not add synchronous file access, dictionary loading, model initialization, or other expensive work to each key event.
- If asynchronous candidate generation is introduced, reject results from obsolete compositions or client sessions, and prevent delayed results from restoring cancelled state. Add focused regression coverage.
- Do not invent a latency target or claim a performance improvement without measurements. Use synthetic input for profiling.
- Comparison/hash optimizations must preserve canonical identity, deterministic order, and exact committed bytes. Preserve the guarded ASCII/CJK comparison path and Unicode fallback; do not normalize output text or assume normalization stops at token boundaries.

## Privacy, dependencies, and data

- Input is sensitive. Keep input and committed text out of diagnostic logs. Keep composition and host context local. Do not record a chronological history of composition submissions. Limit host reads to local candidate context and Return field learning. Never collect raw keystroke events or clipboard contents. Do not add analytics. Use synthetic examples in tests and reports.
- Sentence Learning requests the first 2,048 UTF-16 units from the active IMK client before a passed-through Return or Command–Return. If that range is unavailable, use available text from the field start to the caret within the same limit. Skip secure/direct input and revalidate the client and settings. Immediately queue the snapshot for learning without delayed readback or checking whether the host cleared or changed the field. Return that inserts a newline also learns the snapshot; repeated eligible Returns can count unchanged text again. Focus changes do not independently submit learning text. Return consumed by an active SI composition keeps normal spelling submission. Batch transient text in memory, update the private Rust user model off the key-event path, and persist only derived vocabulary, word grams and batch IDs. Remove obsolete recent sample files on profile open, without loading them. Never migrate raw Sentence History or reuse its consent. Personal Phrases provides Delete All for the shared profile, including pending learning; keep Personal Learning independent. Keep private profiles out of Git and network paths.
- Production ranking uses Rust dictionary counts, paired word grams, the local user model and independently opted-in Personal Learning. The app build packages `Data/Engine/main.silex` and `Data/Engine/words.sigram`. For local ranking, pass the complete preceding text from the active IMK text client at composition start and after prefix commits. Rust owns last-sentence selection and statistical scoring. Keep the text and its adjustment transient, revalidate the client and ranges, and skip secure/direct input. Requests with unavailable context still convert normally.
- Personal Learning requires an independent opt-in, off by default, and shares one global profile across eligible apps. Use the IMK client's bundle identifier for the independent direct-input boundary, never the foreground process; Personal Learning has no app scope or per-app controls. Remove the retired per-app learning exclusion key without changing existing learning consent. Count first/nonfirst confirmations as usage, but do not raise ranking strength or change remembered selection for a displayed first choice (including number/mouse selection). One explicit nonfirst choice becomes the first ordinary candidate for the next exact normalized whole spelling; newer corrections replace it, and explicit personal pins retain priority. Do not force-prefix/completion placement for shorter/longer input. Every three nonfirst choices also add one frequency point with a 32-point cap. Neither app-learning strength nor records decay or expire with age. Retain at most 5,000 global records with deterministic least-recently-used capacity eviction. Preserve the global learning switch, per-entry/global deletion, secure-input suppression and storage-error feedback. Do not restore per-app learning pause, deletion, clear or filtering. The former App History draft/completion feature remains retired: no source/output draft buffers, Return-delimited passthrough units or history completions. Schema-1/2/3 app archives migrate atomically to global vocabulary-only schema 4 at the existing path, dropping app identity/history, merging bounded counts and maximum strength, retaining schema-3 ranking evidence and neutralizing older ambiguous evidence. Do not invent selection markers from old last-use timestamps. Failed decoding preserves the original file. Old history consent/exclusion keys cannot enable vocabulary and are removed. Do not read documents or clipboard content.
- The former separate Personal learning archive and previous-word pair product options remain retired. Do not restore that archive or use old consent flags to enable current global vocabulary. Old `preferences-v1.json` files are not loaded, migrated or automatically deleted; preserve the separate explicit legacy-delete control and its error feedback. Core ranking/context APIs may remain for library fixtures, including their historical decay policy, but product vocabulary uses persistent noncontextual preferences. Never treat enabling a language as consent to recording.
- Explicit personal phrases retain until user deletion, with a 1,000-entry cap. Keep them separate from learned preferences and exclude them from automatic learning/context. Imports must validate atomically, preserve local data, respect size/capacity limits, and not apply over intervening edits or clear. Export requires a user-selected destination; exported text is personal data.
- Exclude every derived path containing personal phrases or unrecognized verbatim spans from learning/context. Learn only consumed spelling after prefix selection, never the pending remainder. Delimiter confirmations do not train.
- Reuse existing single-language frequency records for token ranking without automatically saving decomposed sentence tokens. Length-weighted token and whole-input preferences share a 32-point cap using their maximum, with at most 12 additional previous-word points. Preserve base and personalized search beams; disabling learning, secure input, deletion, capacity eviction, and clear must also stop token effects.
- Preserve bounded lattice states, cached immutable candidate IDs, fractional ranking, explicit transition costs, personal-node fanout, and the 4,096-byte constructed-output bound. All direct lexical/personal matches and exact literal fallback remain independently available.
- Keep persistence off the main actor and key-event path. Older queued writes must not undo newer deletions. User dictionaries and any extension to retained data require an explicit retention/deletion design within the requested scope.
- Accessibility requests are explicit Settings actions. System grants alone do not change ordinary input behavior, enabled languages, learning or history. AX inspection and automatic field-based input rules remain unimplemented. Do not request permissions automatically while typing, add Input Monitoring/global event taps, or add app-specific field detection. Normal SI conversion and application-wide direct input require neither permission.
- App Sandbox is currently disabled for the legacy InputMethodKit connection. Do not enable it as an unrelated hardening change; any change must validate server/client communication.
- Preserve the repository's GPLv3 license. Before introducing a third-party engine, dictionary, model, or large dependency, follow the discussion requirement in `CONTRIBUTING.md` unless the user has already explicitly authorized that choice. Document origin, version, license compatibility, redistribution rights, and any generated-data steps. Do not assume installed system dictionaries can be redistributed.

## Build and validation

The documented toolchain is macOS 14+, Xcode 26+, and Swift 6.2+. The package tests use Swift Testing, not an Xcode test target. Run commands from the repository root:

```sh
./scripts/test.sh                         # All shared-core tests
./scripts/test.sh --filter InputSessionTests  # Focused composition tests
./scripts/build.sh                       # Debug app, signing disabled
./scripts/build.sh Release               # Release app
./scripts/benchmark.sh                   # Synthetic in-process engine timings
```

- For vocabulary-only changes, including targeted import exclusions, validate the changed data and regenerate the dictionary resources as needed. Skip regression suites and app builds unless requested.
- Run `./scripts/test.sh` and `./scripts/build.sh` only when the task changes code under `mac/`, unless the user explicitly requests these checks. For changes confined to scripts, tools, tests, data or documentation outside `mac/`, run only validation relevant to those changes. When an app build is required, use the Release build when changing release configuration or preparing distribution. GitHub Actions runs the website workflow. App checks run locally.
- Add focused tests for changed core behavior and regressions. Relevant cases include ambiguous input, disabled languages, literal preservation, deterministic ordering, language-aware deduplication, normalization, editing, stale selections, and commit/reset transitions. Avoid tests that merely repeat implementation details.
- InputMethodKit, event routing, actor callback assumptions, candidate positioning, and host compatibility require relevant manual checks from `docs/TESTING.md`. Core tests and a successful build do not establish runtime compatibility.
- For input-method behavior changes, exercise synthetic input in representative host apps, including focus changes and shortcuts. For candidate/settings UI changes, check keyboard use, VoiceOver, and appearance as relevant. Record what was actually verified and what remains unverified.
- Documentation-only changes need link, command, and consistency checks; do not run builds or install the input method solely for a prose edit.
- If the toolchain or login session is unavailable, report the limitation precisely. Do not claim a check passed or change product behavior merely to satisfy an unsuitable environment.

## Local installation and system state

- Build products are under `.build/xcode/Build/Products/<configuration>/SI.app`. The Xcode Run scheme passes `--settings` to open Settings.
- Use `./scripts/install.sh` when local installation is part of the requested task. It requires a valid Developer ID Application identity (auto-selected or `SI_SIGN_IDENTITY`), builds, stages and verifies the signed app, replaces an existing installation without retaining a backup, and installs to `~/Library/Input Methods/SI.app` without `sudo`.
- Installation is not a prerequisite for ordinary code or documentation edits. Do not modify the user's enabled input sources, force logout, or kill input-method processes as a routine verification step.
- Respect the installer's running-process guard and temporary rollback behavior. Do not bypass them to replace an active input method.
- Do not run built and installed copies together: they share an InputMethodKit connection name. Registration may require the user to log out and back in; report that requirement instead of forcing it.
- Keep personal signing teams, certificates, provisioning profiles, secrets, Xcode user state, caches, and build outputs out of commits. Keep local installation on Developer ID Application signing with no silent ad hoc fallback; the Xcode project and build-only script retain their existing local/unsigned defaults.

## Style and handoff

- Follow `.editorconfig` and nearby Swift conventions. Use English for identifiers, comments, documentation, UI copy, commit messages, issues, and pull requests. Language data and input examples retain their native scripts. Reply to the user in their preferred language.
- Use installed SDK headers to verify imported InputMethodKit signatures. Consult official Apple documentation when needed; do not guess Objective-C callback names or silently weaken compiler checks.
- When adding a language, update its stable identifier/display name, provider registration, enabled preference and Settings UI, tests, and data provenance documentation together. Avoid changing existing persisted identifiers without a migration plan.
- Update `README.md` and relevant architecture/testing documentation when behavior, setup, or verification changes. Keep roadmap claims accurate.
- Before handing off, inspect the diff for unrelated changes and accidental sensitive data. Summarize the resulting behavior, checks actually run, and remaining limitations. Do not commit, publish, or install unless the task calls for it.

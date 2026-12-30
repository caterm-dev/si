# SI

**One input. Every language.**

SI is an open-source macOS input method with Chinese and English always enabled together. Type through one input source without language switches. Chinese, English and mixed candidates appear together, including ambiguous matches. The original text always remains available.

> **Status: development preview.** macOS conversion uses the Rust SI engine through a native bridge. Live host compatibility and ranking quality still need verification.

The [iOS keyboard preview](#ios-keyboard-preview) shares the Rust engine and Swift input session. Device compatibility and memory use remain unverified.

The English dictionary includes the article `a` for exact lookup and continuous word segmentation, such as `sendaenglish` → `send a english`. Existing ranking and candidate-window limits still apply; see [common English additions](docs/ENGLISH_VOCABULARY.md#common-english-additions).

## How it works

SI always searches **English** and **Chinese (Simplified)** for each composition:

| Input | Example candidates |
| --- | --- |
| `shi` | `是`, `时`, `事`, `十`, `ship`, `shirt`, `shi` (as typed) |
| `he` | `he`, `和`, `喝`, `河`, `hello`, `help`, `her`, `he` (as typed) |
| `nihao` | `你好`, `nihao` (as typed) |
| `three-years-old` | `three-years-old`, `three-years-older` |
| `nihao-world` | `你好-world`, `nihao-world` |
| `iwanttobuild` | `I want to build`, `iwanttobuild` (as typed) |
| `woxiangyaodeploy` | `我想要 deploy`, `woxiangyaodeploy` (as typed) |

The Rust engine searches a bounded word lattice over full Pinyin and English
spelling, including mixed paths and final-word completion. Apostrophes
constrain Pinyin syllable boundaries. The `lue/lve` and `nue/nve` aliases
match the same dictionary syllables, including ü and `u:` spellings:
`gonglve` and `gonglue` both match `攻略`. Prefix choices consume the exact
original spelling, including umlaut aliases and trailing separators. The
engine calculates word frequency as the word's count divided by the total
count across the dictionary, including Chinese and English. Word grams score
continuations across languages using the same rule. At each word position, the
base model evaluates the matching trigram and discounted bigram independently
and uses the larger reward without adding them together.
When neither exists, a confidence-gated backoff can subtract up to one bit.
It requires more than 32 observations of both the preceding word's continuations
and the exact next word's incoming bigrams; sparse or unseen tokenizations stay neutral.
Its nonnegative observed log-probability-ratio reward is capped
at 8 bits and weighted by the joint count `c/(c+10)`. Bigram rewards are multiplied
by 0.7. Set these defaults under `[statistical_scoring]` in `config/si.conf`.
Spelling costs
apply to incomplete or edited matches. Complete candidates precede prefixes.
Prefixes sort by decreasing consumed length, then by score within the same
range. The exact original input stays available for every nonempty
composition. [Rust conversion architecture](docs/ARCHITECTURE.md#rust-conversion)

The offline `si-cli candidate-pool` command inspects an expanded full-spelling
lexical k-best and applies structure limits and word-count quotas only after
search. It preserves the original native pool and reports budget exhaustion,
per-token scores and each selection stage. It does not change app conversion or
run neural inference. See [pool inspection](docs/ranking-architecture.md#offline-k-best-and-scoring-pool-inspection).

The local Sentence Learning model uses the same count rule within its own
dictionary. User word frequencies and word grams contribute bounded increases
to the underlying statistical score.

Rust library callers can opt into bounded, single-edit Pinyin suggestions
with `CandidateEngine::with_pinyin_correction(true)`. For a CLI preview, add
`--pinyin-correction on` to `si-cli candidates`. In the macOS app,
**Pinyin correction** is on by default and can be turned off under Typing.
The first displayed candidate gets the default highlight, including a spelling
correction. Space confirms the highlighted candidate.
When 你好 leads for `nihoa`, the Mac input field displays `ni hoa`.
Return still inserts the original `nihoa`.
Contextual statistical scoring runs in both correction modes. With correction
enabled, a suggestion must clear the engine's conservative confidence margin
after its spelling-edit cost. Whole spelling suggestions, completions and
ordinary whole candidates then compete by score. Resource-local caches reuse
dictionary transitions and prepared word-gram contexts across edits. Corrected
extensions use conservative lexical/gram upper bounds for their eligible source
histories; corrected completions also use the current correction-beam and
confidence floors. Probe budgets, edit costs, confidence rules and actual scoring
remain unchanged.

Native typing uses one cancellable background conversion worker per client, with
only the latest pending spelling retained. A bounded transient cache reuses valid
ordinary search frontiers across edits; current correction paths and thresholds
are revalidated. A presentation refresh during the initial host-context read
discards that context without passing through the first letter, provided the
same key, client, composition and conversion settings remain current.
Marked text updates while conversion is pending, retaining
display-only segmentation spaces in unchanged source runs instead of removing
them on every keypress. Fresh results supply the current segmentation. The last
published candidate card stays visible with its old buttons disabled until the
current results replace it in place. Fast explicit
candidate confirmation can still wait for the current result. No composition
cache is persisted. The 4 MiB client budget covers stable lexical facts and
completed sentence-opening columns as well as ordinary frontiers. Completion
expansion shares equal-history scoring and prunes provably ineligible ordinary
paths independently of corrected lanes; search widths and ranking remain the
same. See [performance work](docs/PERFORMANCE_OPTIMIZATION.md).

A correction in an earlier completed word can continue into a bounded final-word
completion. For example, `wobuzhdaonishibushiyige` can suggest
`我不知道你是不是一个`; appending `x` keeps that correction available while
completing the last word, such as `我不知道你是不是一个新`. Corrected
completions must also beat ordinary whole-input completions by the correction
confidence margin. They keep exact typed source spans and require explicit
acceptance; Return still submits the original spelling.

**AI ranking** is on by default and can be turned off under Typing. The app
packages only the 15.6M Large score-retention student (top-two-layer checkpoint,
step 60), whose FP16 weight file is 31,184,640 bytes. There is no model selector.
See the [selected Large model](Data/RerankerLarge/README.md) for its parent lineage
and limited offline checks. It uses FP16 matrix operands with FP32 outputs on
Apple Silicon. Normalization and attention reductions retain FP32 precision;
candidate log probabilities accumulate in FP64. Rust retains one copy of each
matrix in its file precision. Requested embedding rows become FP32 states, and
fallback computation widens at most 64 weight rows at a time. Small normalization
and bias vectors remain FP32. Intel Macs use Accelerate to widen each tile
before FP32 multiplication. Other platforms and portable builds use scalar
widening. No full FP32 matrix copy remains resident.
[Large model provenance](Data/RerankerLarge/NOTICE.md)

After the input-method server starts, SI loads Large on a background worker,
and only when AI ranking is enabled. Enabling ranking in Settings requests it
again; ordinary typing never loads weights. Until loading succeeds, conversion
uses statistical ranking. Disabling ranking releases weights on the worker after
any in-flight scoring finishes. Obsolete loads cannot become active. Completion
does not reorder an already displayed list; the model is used on the next
candidate generation. A failed load keeps statistical ranking; toggle ranking
off/on or restart SI to retry. Existing saved ranking on/off choices survive the
rename; the retired Small/Large selection preference is removed.

The model scores up to 16 eligible whole-input
candidates in statistical order, without a score-gap cutoff. The setting is independent
of Pinyin correction. With preceding text, it scores each complete candidate's
summed conditional log2 probability `s = log2 P(candidate | context)`, preserving
all dependencies inside the candidate without dividing by output length.
The adjustment is `0.8 * clamp(s - max_pool_score, -8, 0)` bits: the best model
score gets zero, and other scored candidates can lose at most 6.4 bits.
Pure-English candidates have an additional 4-bit gap cap before weighting, so
their adjustment cannot be below -3.2 bits. Chinese and mixed candidates retain
the general cap. This English cap also applies to BOS scoring and unscored
fallbacks; it does not remove English candidates from model scoring.
No unconditional probability is subtracted and no lift bonus is added.
With empty or unavailable context, the model seeds its native sentence-start
token and applies the same relative-score rule to whole-candidate BOS probabilities.
A zero or truncated-away context budget uses this branch too.
After successful pool scoring, other ordinary whole-input candidates receive the
pool's worst adjustment, including completions, corrections and over-budget
outputs. An identical output already scored in the pool reuses its actual
adjustment across languages before the English cap is applied. Prefixes, exact
original input, personal phrases and verbatim paths remain exempt. Missing or
unscorable model results preserve the statistical order without penalties.
SI uses the statistical order whenever model scoring is unavailable.
Set model adjustment and scoring-pool limits under `[local_model_ranking]` in
[config/si.conf](config/si.conf), including `model_english_score_gap_limit_bits`
(default 4, range 0..32; zero removes only English penalties). Older supplied
ranking sections without this key inherit the bundled English cap.
These defaults are embedded in Rust at build time; rebuild and reinstall SI to
apply changes to the input method.

The separate [15.6M student workspace](llm/reranker_large/README.md) prepares
offline pretraining and Qwen 0.5B candidate-level distillation. Synthetic tests
and local offline experiments are recorded separately; representative typing
quality and live host responsiveness require additional verification.
Its [cumulative authored-example workflow](llm/reranker_large/README.md#retrain-with-cumulative-authored-examples)
registers persistent example batches and freezes their union for explicit
continuation from a verified Large bundle, with old-score preservation,
resume, separate evaluation and export. New batches require a new dataset/run;
existing runs retain their frozen inputs. Exports do not promote or install a model.
Its [distillation sample generator](llm/reranker_large/README.md#source-linked-candidate-pools)
accepts frozen corpus documents and a pinned local SI dialogue inventory,
and reports context-free, short/long-context, partial-input and typo cases.
An [additional-corpus preparation command](llm/reranker_large/README.md#prepare-an-additional-unused-batch)
keeps the student's tokenizer and excludes prior public corpus groups/text
without changing an active training run. Its [separate continuation command](llm/reranker_large/README.md#continue-pretraining-on-the-additional-batch)
initializes from preserved student weights and trains the additional batch
for at most one pass in a new run.
The [selected distillation pilot](llm/reranker_large/README.md#train-and-distill-only-when-requested)
can reuse the Qwen score cache from a lineage-verified continued checkpoint;
its explicit `--check-only` mode validates compatibility without starting training.
The [sequence-KL experiment](llm/reranker_large/README.md#sequence-kl-with-unchanged-app-v4-inference)
keeps App v4 inference while avoiding hard clipping in the training loss. It
prepares verified active teacher pools and a frozen runtime; formal training
starts only when the operator invokes `distill-sequence-kd.sh`.
The [coverage preparation stage](llm/reranker_large/README.md#targeted-coverage-and-score-blind-validation)
mines new same-spelling contrasts while excluding legacy regression cases and
reserves a score-blind, separately authored validation collection. Its intended
answers are not human-reviewed gold; preparation does not score or train models.
The [matched replay experiment](llm/reranker_large/README.md#matched-lm-replay-experiment)
compares unchanged sequence distillation with 25% old-LM replay, selecting only
native validation improvements within a 0.1-nat LM-loss budget and retaining
the pretrained weights when no update qualifies.
The [App-aligned retraining stages](llm/reranker_large/README.md#app-aligned-replacement-protocol)
match native conditional-probability/BOS adjustments and statistical-score fusion, retaining
the older conditional-mean experiment as a separate baseline.
[Scoring and bounds](docs/ranking-architecture.md#local-model-ranking)

In compatible macOS text fields, SI requests at most the last 96 UTF-16 units
before the composition and passes the host's returned text unchanged to Rust
for word grams and local model ranking. Swift does not trim spaces or classify
sentence boundaries. Set `preceding_text_utf16_limit` under `[field_context]` in
[config/si.conf](config/si.conf), then rebuild and reinstall to change this
compile-time limit. The Rust engine uses word grams from the fragment after
the last explicit sentence/fragment delimiter to help rank candidates. A
confirmed empty prefix or a boundary followed only by whitespace starts a new
fragment and uses base `<s>` statistics. Each supported boundary order competes
with the same order from enabled language candidates consuming the same source
span. Let `r` be the opening's probability divided by the highest probability
among those competitors; the shared global denominator cancels, so counts can
be compared directly. Each order's reward is `2.5*r*r*(3-2*r)` bits.
The engine takes the strongest reward without adding orders together; a missing
or weaker trigram cannot erase a stronger bigram. The maximum is 2.5 bits,
and an opening unseen at every order receives zero, without subtracting from
the ordinary score. Set the limit under `[statistical_scoring]` in
`config/si.conf`, then rebuild and reinstall to apply it. Exact matches,
completions and corrected spellings
use separate comparison groups so unfinished suffixes cannot change an exact
prefix's reward. This context stays in memory. Unavailable host text does not
imply sentence start; conversion uses the composition and local resources as
usual. Boundary statistics must be present in the paired base resources.

For preceding word-gram scoring, Rust keeps up to three distinct terminal
word-ID histories from the highest-scoring written-text segmentations of the
last fragment. Repeated terminal histories keep only their strongest path;
their weights are not accumulated. With path scores in bits, the weight is
`2^((score - best_score) / T)`, normalized over retained histories. The default
`T` is 4. Rust mixes each history's gram-rewarded candidate probability before
converting back to a log score. Set `segmentation_history_limit` and
`segmentation_temperature` under `[field_context]` in `config/si.conf`.
These settings affect field context only; corpus ingestion keeps its single-best
segmentation. `K=1` restores single-history field scoring.

Each input session owns a transient Rust cache of its latest prepared fragment,
terminal histories and weights. Typing edits reuse it; different fragment bytes
or a different dictionary/user-model/configuration instance require preparation
again. Cancellation and context removal release the session's cache. Cache state
is neither logged nor saved. The CLI also reuses a request-local cache across
input lines. This does not cache final candidates or local-model predictions.

The Rust engine owns final candidate merging, ordering and window shortlisting; Swift owns window layout and client-local selection. The window uses one 27-choice ordinary shortlist, including the exact original input, and additionally retains every generated exact Chinese dictionary character. Constructed sentences, multiword prefixes, corrections and completions qualify only within the original first four ranked positions, regardless of output length. Lower-ranked sentences do not fill spare slots. The window retains up to nine exact words including prefixes and personal phrases. Candidates are shortlisted without checking system font coverage; rare characters remain pageable. The engine keeps retained choices in rank order without language reservations and places the original input last. The macOS window moves an exact enabled [quick command](#quick-commands) to the front. Prefix choices consume only their exact source spelling. For example, choosing `比如` from `biruzhege` leaves `zhege` editable. With `sheguofennudehai`, generated character choices remain pageable, allowing `涉` → `过` → `愤怒` → `的` → `海` to be selected individually. Tooltips and accessibility descriptions retain the exact consumed spelling. Return commits exact remaining spelling. Live host compatibility remains unverified.

The macOS window measures candidate buttons against the available screen width.
It reduces each page from six choices down to one before truncating an oversized
single choice. Candidates that do not fit on the current page remain selectable
by paging or expanding the list; their ranking and exact commit text stay intact.
There is no character-count sentence limit. Exact words and Chinese dictionary
characters retain their existing budgets, and the exact original input stays
available. Full engine and Settings previews retain all conversion results.

For `cichuxiande`, the single-character prefix `词` has the same lexical score as standalone `ci`, regardless of how `chuxiande` could convert. Choosing `词` leaves that exact remainder editable; the intended full sentence is not guaranteed as the first choice.

Ordinary conversion runs locally. SI has no analytics, raw-keystroke logging, or cloud dependency for ordinary typing. Optional, user-initiated software update checks contact SI's download service without sending input or personal phrases. Language and learning settings are saved in UserDefaults. Personal Learning is off by default. Personal Learning retains aggregate candidate preferences. Sentence Learning builds a local user model from eligible input fields passed through Return or Command–Return. SI does not record a chronological history of composition submissions. See [personalization and privacy](docs/PRIVACY.md) for retained fields, retention, pause, deletion, and storage limitations.

Debug and Release bundle `Data/Engine/main.silex`, `Data/Engine/words.sigram`
and their version-controlled `main.siids` registry. Xcode validates the registry and snapshots before
staging them, and SI opens them before starting the input-method server.
Each snapshot is tracked with Git LFS. Install Git LFS, run
`git lfs install` once, and run `git lfs pull` after checkout to retrieve both. See
[engine resources](Data/Engine/README.md) for validation and maintenance.

After marked-text layout, every candidate-panel refresh samples `attributes(forCharacterIndex: 0, lineHeightRectangle:)` at the current composition start. SI does not use document `firstRect` geometry for candidate placement. Rectangles must be on-screen and have at least one point of line height. Unavailable geometry clears the old anchor and hides the panel until a later refresh succeeds. The latest sample replaces the previous screen position, including after host layout changes and prefix confirmations; caret movement still queries the composition start, not the caret. Moving or scrolling the host is reflected on the next candidate-panel refresh, without polling. Full commit, cancellation and client/focus changes reset the sample. The panel has a hard 480-point minimum width. It measures space to the display's visible right edge and shifts left when necessary, without changing the sampled anchor. On a display narrower than 480 points, the window keeps its width at the visible left edge and can extend beyond the right edge. Rows fit from six choices down to one before truncating a single oversized label; complete text remains in tooltips, accessibility and commits. Candidates containing unconverted text have no ellipsis source icon. Visible text and panel size update together using the latest sample before deferred placement resamples it. The panel leaves a five-point gap below the line, flips above it when needed, and stays within the display's visible vertical bounds. See the [native positioning checks](docs/TESTING.md#candidate-positioning); live search-field compatibility still requires verification.

Inline spelling uses InputMethodKit's thin, unselected underline style, with display-only spaces between decoded syllables or words. The spelling remains a composition until confirmation, so candidates, caret editing and cancellation remain available. Hosts control the final appearance and any suggestions or autocomplete during composition; live behavior in ChatGPT and browser address bars requires verification. See [inline composition checks](docs/TESTING.md#inline-composition-presentation).

## Input languages

Chinese (Simplified) and English are always enabled together, including mixed conversion. Settings and the input menu have no input-language switches. Previous language-enable preferences are ignored. Per-application English mode still takes precedence; to convert in an app such as Terminal, first turn off its English mode rule under Typing. Interface display language remains a separate preference.

## SI Settings

On first opening, Settings centers its naturally sized window in the pointer display's usable area. Closing and reopening it keeps its position for the current SI process.

SI's own controls, including **Search Settings**, are excluded from AX-based input-area English mode memory. This exclusion is separate from App Learning's self-exclusion.

Open **SI Settings…** from the input menu. **Typing** opens first, with English mode and composition controls. English mode includes its shortcut, automatic input-area memory and per-application configuration; it has no separate sidebar page. **General Settings** (**通用设置**) contains **Appearance** (**界面**) for display language and theme, and **Punctuation** (**标点符号**) for default and per-key punctuation styles. Use the sidebar or search for a setting such as “punctuation”, “appearance” or “accessibility”. **Personal Data** groups Personal Phrases, Personal Learning and App Learning into separate pages. Experimental permissions and software updates are under **System**.

## Interface language

The app supports English and Simplified Chinese. Open **SI Settings → General Settings → Appearance** and choose **Follow System**, **中文（简体）**, or **English** under **Display language**. **Follow System** is the default and uses the macOS preferred app language, with English as the fallback. Changes take effect immediately across Settings and its open data windows, input-menu actions, candidate descriptions and accessibility labels. The choice is saved for future launches; no restart is needed.

Interface language is independent of the fixed Chinese/English conversion configuration. Changing it does not change candidates, committed text, personal phrases, learning consent or saved data. The compact E/C/A punctuation badges retain their existing identifiers; their full descriptions are localized.

## Appearance

Open **SI Settings → General Settings → Appearance → Theme** and choose **System**, **Dark**, or **Light** under **Color scheme**. System is the default and follows macOS, including automatic appearance changes. Dark and Light override the appearance of SI's Settings, data windows and candidate panel immediately. The choice is saved for future launches and is independent of display/input languages and learning/history consent. Returning to System removes the override. The candidate panel keeps its content, selection, page and position when appearance changes.

Under **Appearance → Candidate window**, choose an installed font and a 12–32 point size. Enable **Custom candidate colors** to set the background, text, selection background and selected text. The inline preview and candidate panel update immediately; window sizing and page fitting use the selected font. Default colors follow the chosen color scheme. Missing fonts fall back to the system font, and **Restore Candidate Defaults** restores the system font at 15 points and automatic colors. These settings persist across launches and do not change the host field’s font or colors.

## Vocabulary maintenance

The English vocabulary includes stock symbols with
uppercase output and lowercase spelling, such as `aapl` → `AAPL`.
See [stock symbol maintenance](docs/ENGLISH_VOCABULARY.md#stock-symbols).

Edit the `text,reading,weight` CSVs in [Data/Chinese](Data/Chinese/) and
[Data/English](Data/English/). The `weight` field is an explicit nonnegative
integer count. Every flat category CSV is compiled; identical exact
text/reading pairs sum their counts across rows and files. Different readings,
case variants and byte-distinct outputs remain separate.

The Rust resource tools compile and update the snapshots that Xcode packages.
Use `./scripts/si-lexicon-build.sh` to build
a standalone Rust dictionary, or pass a new output path as its argument.
For a targeted frequency change in an existing snapshot, use
`si-cli lexicon update <lexicon.silex> <index> <reading> <text> <count>`.
For example, `lexicon update Data/Engine/main.silex 0 ba 把 120000000` sets
only that primary word identity's count. It does not modify the source CSVs,
other entries, word IDs, lookup aliases or paired word grams. A missing identity
fails instead of adding a word. The count is absolute, including zero; it is
not an increment. To append one new primary identity, use
`si-cli lexicon add <lexicon.silex> <index> <reading> <text> <count>`.
It assigns a new word ID while preserving existing entries and paired grams.
An existing index/reading/text identity fails without changing its count.
Both commands require an existing snapshot and leave source CSVs unchanged.

To delete one existing primary identity and its lookup aliases, supply the paired
word-gram file. This remaps surviving IDs and gram rows without reprocessing the
corpus; rows containing the deleted word are removed, and other counts remain
unchanged:

```sh
cargo run --release --locked -p si-cli -- lexicon delete Data/Engine/main.silex 1 claude 'claude+' --grams Data/Engine/words.sigram
```

Use `--standalone` instead of `--grams <path>` only for a lexicon with no paired
grams. One of these options is required. Deletion matches the exact primary
index, reading and output text, so other readings or language identities remain.
Remove the source CSV row too, or a later merge/build can add it again. An
interrupted paired deletion resumes by repeating the same command; finish it
before using the resources or performing other edits. Already loaded engines
retain their previous snapshot until recreated.

To merge CSVs in bulk into an existing snapshot, use
`si-cli lexicon merge [--overwrite-weight] <lexicon.silex> <index> <csv-or-dir> ...`.
Existing identities retain their IDs, aliases and counts by default, including
counts accumulated from corpus ingestion. New identities receive appended IDs
and the CSV count. Repeated identities across all supplied CSVs are summed
before merging. With `--overwrite-weight`, existing counts are replaced by
those absolute CSV totals, including zero; counts are never incremented by a
merge. Entries absent from the CSVs remain untouched. Invalid input or count
overflow rejects the entire batch without publishing changes.

Merge all maintained Chinese and English CSVs into `Data/Engine/main.silex`:

```sh
./scripts/si-lexicon-merge.sh
# Explicitly replace existing counts with CSV totals:
./scripts/si-lexicon-merge.sh --overwrite-weight
cargo run --release --locked -p si-cli -- check-resources Data/Engine/main.silex Data/Engine/words.sigram
```

The script requires an existing lexicon and leaves the paired grams unchanged.
New words do not acquire historical gram observations automatically; reprocess
the corpus from fresh snapshots only when historical segmentation/counts need
to reflect the updated vocabulary. The former CSV form of `lexicon add` and
`lexicon import` are still rejected. A fresh `lexicon build` takes its
counts from the supplied sources; it does not retain offline frequency edits
unless they are reflected in those sources. Rebuild/reinstall the app
to package an offline snapshot change; already loaded engines do not reload it.
Use `lexicon delete` above for individual removals. To rebuild from a reduced
CSV vocabulary in bulk, build a fresh lexicon at a new path and regenerate its
paired word grams from the selected corpus before using them in the app.

## Manual prefix confirmation

Typing and pauses keep the entire composition marked and editable until an
explicit confirmation. Select a prefix with Space, a displayed number or a
mouse click to commit only its exact source spelling and leave the remainder
editable without an extra English space. Return submits the exact remaining
spelling. Automatic stable-prefix confirmation has been removed; the retired
preference is discarded without changing language or learning consent.

<a id="direct-input-by-application"></a>

## English mode

SI declares support for macOS Caps Lock (中／英) input-source switching through
[`TICapsLockLanguageSwitchCapable`](https://developer.apple.com/documentation/bundleresources/information-property-list/ticapslocklanguageswitchcapable).
After installing a build with this declaration, add a Latin input source such
as **ABC** and enable **Use the Caps Lock key to switch to and from…** under
**System Settings → Keyboard → Text Input → Edit…**. macOS manages the switch
between SI and the Latin input source; this does not toggle SI's internal
English mode. Existing installations may need System Settings reopened or a
logout/login to refresh registration. Live switching still requires verification.
If standalone Shift causes accidental English-mode changes, replace it under
**SI Settings → Typing → English Mode → Record Shortcut…** with a less easily
triggered combination, such as **Control–Option–I**, subject to host/system
shortcut conflicts. Recording a replacement removes the standalone Shift
binding; **Reset Shortcut** restores it.

Open **SI Settings → Typing → English Mode → Configure Applications…** and turn on English mode for apps such as Terminal. Every app uses normal SI conversion by default. The searchable list discovers apps in the standard system, local and user Applications folders, plus running apps, and displays each app's system icon beside its name. **Add Application…** lets you select an `.app` stored elsewhere; **Refresh** rescans the list. Rules are saved locally by bundle identifier, and enabled rules remain listed with a generic application icon when an app is no longer installed.

With input-area memory off, **tap and release Shift on its own** while SI is selected to toggle English mode for the current IMK client application, including turning conversion back on. Either Shift key works. The same app rule is saved and synchronized with Settings. A modifier tap must finish within 300 ms; longer holds, other keys or modifiers, mouse-button actions, dragging and scrolling cancel it. Duplicate notifications of the same held modifier are ignored until its actual release, without restarting that time limit. Modifier presses/releases and mouse events still pass through to the host. Change the shortcut with **Typing → English Mode → Record Shortcut…**: tap Control, Option, Command or Shift, or record a printable key with Control/Option/Command. **Reset Shortcut** restores a Shift tap. Existing saved shortcuts, including standalone Control and Control–Shift–I, remain unchanged until explicitly edited or reset. Printable combinations use a physical key and exact modifiers, ignore Caps Lock and toggle only once on repeat. No global keyboard monitor or additional permission is used; system or host-reserved shortcuts may take precedence.

In a selected app, SI passes key events to the host without composition, candidates, punctuation conversion or automatic spacing. Space, Tab, Return, navigation and shortcuts belong to the host. If the rule takes effect during composition, SI inserts only the exact pending spelling once and rejects old candidate results. SI does not learn vocabulary while English mode is enabled; existing saved data remains until deleted. Turning English mode off restores ordinary conversion and the app's independently configured learning consent.

Conversion and input-field learning apply the rule to the InputMethodKit client. Independent App Learning sampling applies the same application-wide rule to the foreground app. A browser rule applies to every tab and input field; an editor rule includes its embedded terminal. It cannot distinguish an address from a search in a combined address bar. Application-wide rules need no Accessibility or Input Monitoring permission, and SI remains the selected system input source.

**Automatically Remember English Mode** (**自动记忆**) is independently off by default under **Typing → English Mode**. With this switch on, the shortcut changes the current input state immediately, then makes one asynchronous attempt to save the choice for the focused area instead of changing the app rule. An unavailable or invalid identity ends that attempt without a write or retry. Switching does not wait for Accessibility permission or input-area recognition. Grant Accessibility through the explicit Settings action to allow remembering; returning to a recognized area restores its saved choice. Whole-app English mode rules take priority until changed. The shortcut can turn that app rule off immediately too, and removes the focused area’s English choice only after revalidating its identity.

SI derives a `v4:` SHA-256 identity from the app bundle ID, the focused control’s role/identifier (or DOM classes/position fallback), the nearest ancestor with an explicit AX/DOM identifier, and the ordered nonempty `AXTitle` values from window to focus. The title array preserves string boundaries rather than concatenating ambiguously. Empty, unlabelled layout wrappers do not contribute roles, classes or indices to the key; adding or restyling them leaves the effective identity unchanged. A positional fallback for an unlabelled input remains sensitive to that input’s sibling placement. The reader can walk up to 128 parent nodes while retaining at most 32 nonempty titles of up to 1,024 UTF-8 bytes each. This supports deep Electron paths without retaining every layout layer in the key. Non-browser apps retain this generic rule. Recognized browsers use the shared browser policy below. Field values, selected text, sibling titles and descendant text are not read. Raw metadata stays transient and only identity digests are saved. Turning English mode off removes the area’s override. At most 1,000 overrides are retained, replacing the least recently saved choice at capacity; **Clear Remembered Input Areas…** deletes them without changing app rules or other consent. Disabling memory keeps saved choices but stops using them and restores the app-wide shortcut.

Path titles and parent links are revalidated for each save or focus-triggered restoration even when the AX host/window objects stay the same. Unsupported/absent titles contribute no title; real read failures skip the result. Equal title/control metadata can still share a choice, and changing a nonempty title or named scope selects a different identity. The rule does not guarantee a permanent session/conversation identity. Old `v1:`/`v2:`/`v3:` keys remain clearable and bounded but are not matched or automatically migrated: re-enable English mode in each desired input area after updating. Application-wide rules are unchanged. The generic policy remains unchanged for other apps.

Recognized Safari, Chrome/Chromium, Edge, Brave, Firefox, Arc, Vivaldi and Opera bundle identifiers use one shared browser policy with `v5:` keys. Choices remain separate for each browser. Page fields are scoped to their HTTP(S) origin (scheme, hostname and nondefault port) and focused-control metadata; URL paths, queries, credentials, fragments and page/window titles do not enter the key. Subdomains remain separate. The nearest named ancestor within the web area scopes the control; fields without an explicit ID require a bounded positional path through that anchor or web-area boundary, even when DOM classes are available. Nested web areas include each exposed frame origin and the embedding page origin; any unavailable/non-HTTP(S) origin skips recognition. Address/search bars with an exposed toolbar ancestor use browser-local control identities independent of the active website. A browser field with neither a web area nor a toolbar ancestor skips recognition rather than acquire a website-independent rule. Browser metadata and origins are captured afresh and revalidated for each save or restoration request, even when AX objects are reused. Raw URLs remain transient and only origin contributions to identity digests persist. Existing browser `v4:` choices are not reused or migrated; toggle each desired area again. This is metadata-based matching, not automatic classification of fields by purpose. Browser AX availability, navigation timing and native compatibility still require manual verification.

Unreadable or unsupported identities and missing Accessibility permission prevent remembering, but do not block manual switching. The current choice remains transient; a failed read or an unconfirmed focus notification cannot undo it or create an app-wide rule. A new client, a confirmed different area, memory clear or disable discards the transient choice. Secure input still blocks shortcut changes and metadata reads. Layout changes can invalidate structural identities, and structurally identical areas can share a choice. Client activation and AX focus/window/title notifications trigger one bounded asynchronous restoration attempt. There is no periodic polling or automatic retry. Hosts that omit these notifications can retain the current mode until the next client/focus event; restoration does not guarantee immediate first-key routing. Focus/client changes, permission loss, clear and disable reject obsolete reads and pending saves. Native coverage, pending-composition behavior and Settings accessibility still require the manual checks below. Native host behavior still requires the [English mode manual checks](docs/TESTING.md#direct-input-by-application).

## Experimental permissions

**SI Settings → Permissions** shows the current status for Accessibility. Click **Open Settings…** on the row for the permission you want to grant. The button opens its Privacy & Security pane and shows a floating panel. Drag SI from the panel into the system list, then enable the permission. You can also click **+** in the system list, press **Shift-Command-G**, go to `~/Library/Input Methods/` and select the installed `SI.app`. After granting permission, refresh the status in SI Settings. If macOS asks for a restart, restart the installed SI.

Granting system permission by itself leaves ordinary conversion, enabled languages and Personal Learning unchanged. Accessibility is used only by independently enabled features such as App Learning and input-area English mode memory; its authorization remains a separate Settings action. Input Monitoring and global event taps are not used. Native permission dialogs still require [manual verification](docs/TESTING.md#experimental-permissions).

### Debug AX export

Debug builds restore **Export Current App AX Data…** in the macOS SI input-source menu. Keep the target app and input area focused, open the SI menu and choose this action. SI exports one local JSON file and reveals it in Finder. Repeat in another session to compare the two files. The menu item and exporter are compiled out of Release builds; use `./scripts/build.sh` to build Debug and, only when installation is intended, `./scripts/install.sh Debug`. Do not run built and installed SI copies together.

The export requires existing Accessibility permission and never requests it automatically. It briefly waits for menu-dismissal focus changes to settle before capture; keep the same app and input area focused until capture finishes. App changes and window/control focus changes have separate errors. It records the app’s exposed AX attributes, references, action names and parameterized-attribute names; parameterized attributes and actions are not invoked. The data can include visible or editable text, titles, paths and URLs. Secure/protected or unreadable-protection elements are redacted. Inspect the file before sharing it. Node IDs and `elementHash` are local diagnostic references, not persistent session IDs. Files stay in the owner-only `~/Library/Application Support/SI/AXExports/` directory until you delete them. Export is manually triggered, independent of learning/history/AI consent, and never uploads data.

## App Learning

App Learning automatically excludes SI's own Settings and data windows, including other copies using SI's current or legacy app identity. No per-app English mode rule is needed for this exclusion.

Open **SI Settings → Personal Data → App Learning** and turn on **Enable App Learning**. This independent switch defaults to off. If Accessibility is missing, the page explains how to grant it and provides **Open Accessibility Settings…** and **Refresh Permission Status**. Permission checks never prompt while typing, and a system grant alone does not enable sampling.

While enabled, SI checks the system HID input idle time once every 30 seconds. If mouse movement, scrolling or keyboard activity occurred within the preceding 30 seconds, it performs one asynchronous foreground-window AX read. Activity during the interval qualifies at the next check; there is no separate capture cooldown. An idle computer is not sampled. The first check runs 30 seconds after the sampler starts or restarts. Captures never overlap; delayed checks still use only the most recent 30 seconds, and missed ticks are skipped without catch-up captures. Sampling continues with Settings closed. Only aggregate idle time and transient scheduling timestamps are used; no input events, key identities or mouse positions are read or stored, and no Input Monitoring or global event tap is added. **While SI is running, sampling can continue with another input source selected or no text field focused.** SI identifies the foreground app directly, skips missing identities, SI itself, excluded apps, secure input and application-wide direct input, and rechecks the app, window, permission and consent before accepting a read. A focused input area’s English/direct-input mode does not suppress window sampling, and changing that mode does not invalidate an otherwise current capture. Buttons, menus, toolbars, images, declared hidden content and secure fields are excluded. Accessible offscreen document text can still be included. For static-text nodes, SI reads `AXValue` first, then falls back to `AXTitle` and `AXDescription` when the value is missing or whitespace-only. Editable fields and other roles keep value-only extraction, so their names and placeholder labels are not used as fallback content. Unsupported, failed or truncated reads skip that sample. No screenshot, clipboard or network access is involved. **The same Enable App Learning switch also enables the current IMK client app’s saved vocabulary and word grams for conversion and statistical ranking.** Existing saved models can be used without Accessibility permission; that permission gates new sampling only.

Expand **Sampling details** to check the last check and learning times, paragraph and Chinese word counts from the last complete read, and totals for checks, complete reads, Accessibility failures, excluded apps and new text without eligible Chinese words. The word count includes repetitions in newly observed paragraphs. An empty read, duplicate text or an English-only update does not advance the last learning time. These statistics stay in memory until you turn off App Learning, clear its data or quit SI.

All participating apps share one private model in `~/Library/Application Support/SI/AppLearning/shared/`. The files are `app.silex`, `app.sigram` and `meta-v1.txt`. On first access SI deletes the old per-app directories, even if sampling is off. The shared model starts empty and records no source app identities. It stays separate from the base dictionary, Sentence Learning and Personal Learning. Derived words can contain private names.

App Learning retains only Chinese vocabulary and Chinese-only word grams. English words, ASCII letter runs, email addresses and URLs are excluded and break gram adjacency: `甲乙 hello 丙丁` can count `甲 / 乙` and `丙 / 丁`, never `乙 / 丙`. Base English conversion and Sentence Learning keep their existing behavior. Opening a learning session removes non-Chinese entries and their referencing grams from the shared pair. Conversion filters the pair in memory before use.

Each app keeps only its previous accepted paragraph snapshot in memory. Current paragraphs are compared by exact text and occurrence count, regardless of order; only occurrences absent from that previous snapshot are ingested. A modified paragraph is simply another new observation: edits do not retract old word and gram counts. Capacity pruning can remove older statistics. There is no edit detection, historical paragraph cache or window/document deduplication state. Switching windows uses the same app-level previous snapshot, and text that disappeared for a sample can count again when it returns. A complete empty snapshot clears the previous comparison; an incomplete read leaves it unchanged. Restarting SI or disabling/re-enabling App Learning also clears the comparison snapshot.

The `[app]` section of [config/si.conf](config/si.conf) controls App Learning independently of `[base]` and `[user]`:

```ini
[app]
max_order = 4
max_snapshot_bytes = 524288
max_model_bytes = 67108864
```

New observations count word grams from order two through `max_order` (2..5); changing it preserves existing counts at other orders. The two positive byte limits default to **512 KiB of UTF-8 source text per snapshot** and **64 MiB total across all apps**, including metadata. These defaults are embedded in Rust at build time; rebuild and reinstall SI to apply configuration edits. Older configuration files without `[app]` inherit embedded defaults; a supplied section requires all three keys.

A snapshot over the configured source limit is skipped entirely, leaving the previous snapshot and saved model unchanged. There are no separate paragraph, word, gram, app-count, AX-node, tree-depth or child-count quotas. AX traversal is iterative, checks cancellation/state, detects cycles and pages child arrays; a slow AX call can still fail at its 0.2-second messaging timeout. Only one previous snapshot per app is retained. When an update would exceed the configured model limit, SI automatically removes the lowest-count grams first (ties prefer removing higher orders, then earlier word-ID rows). If the dictionary alone still exceeds the limit, it removes the lowest-count words and their lookup aliases (ties remove lower old IDs first). Surviving counts and readings are preserved; removed words get no dangling gram references. The exact saved pair plus metadata must fit the limit before publication. Lowering the limit below an existing valid model also prunes it on the next enabled model open. Capacity maintenance on open records zero source paragraphs. Normal capacity pruning does not pause learning. A limit too small for empty file headers/metadata, corrupt data or an I/O failure still shows a storage error; fixed files are preserved before publication is armed, and interrupted armed publication recovers on the next open. **Retry App Learning** resumes sampling; failed raw snapshots are not durably queued. Turning the feature off stops reads and use of saved app models, releases previous snapshots after in-flight work finishes and retains saved files. Normal termination waits for accepted work.

Conversion queries the base, global user and shared App Learning lexicons together. Matching primary language/reading/output identities share one lexical edge and a persistent Main ID where available. Each gram model uses compact row codes from its own paired dictionary. App-only words participate in continuous/mixed decoding, completion and prefixes. Counts are not summed across models. For each unigram, the existing base/user probability receives an app boost `w * max(p_app - p_existing, 0)`, with `w = 0.3 * app_total / (app_total + 64)`. Matching app word grams use the same positive-only interpolation with weight `min(mass / (mass + 16), 0.3)`, both inside candidate paths and from available IMK preceding text. Matching app gram orders compete without stacking boosts. Older supplied statistical configuration sections inherit these four app defaults when the keys are absent. These conservative initial defaults are configurable under `[statistical_scoring]`; representative ranking quality still needs evaluation. Explicit Personal Learning correction priority is preserved.

SI retains one base lookup/correction index, base statistics and written-text segmentation table. User updates build a sparse user overlay; the storage actor adds a shared App Learning overlay. Switching between eligible apps reuses that overlay and any pending preparation, while user updates replace that layer without retaining earlier user/app versions. Each overlay builds only its entries, changed written forms and affected spelling groups; main entries are not rescanned or resorted. Replacement groups include inherited homophones and aliases so correction and abbreviation limits apply jointly. Gram caches remain local to their immutable resource version, and the selected neural model slot stays shared. Background Sentence Learning and App Learning ingestion also share the base segmentation table. Empty input sessions release their model references on focus loss and direct-input transitions. Typing uses the existing base/user engine while preparation is pending or no saved app pair exists. A completed load is used on the next candidate generation; it does not independently reorder a displayed list. Exclusion changes, global-user snapshot changes, sampling updates, deletion, clear, disable and secure input invalidate the applicable cache/request. No file access or dictionary construction runs per key. Direct-input apps bypass conversion; secure input does not use app models. Saved app statistics remain separate from global Personal Learning.

Open **App Learning → Manage Applications…** to control participation. All apps are enabled by default under the independent App Learning switch. Turning off one app stops both sampling and use of the shared model in that app. Its previous contributions remain available in other enabled apps. Exclusions survive restart and clearing the model. They can be configured before any data exists.

App Learning and English Mode share the same application manager: search by app name or bundle identifier, filter by enabled/disabled state, and manage apps from one icon-and-name list. Installed apps keep bundle identifiers in tooltips; unavailable saved apps retain an identifier for disambiguation. Refresh keeps apps added manually in the current window. Each page retains its own switch meaning and saved rules.

The **Saved App Data** section shows one shared word and gram count. **View Data…** opens a separate resizable detail window for that app, also while App Learning is disabled and without Accessibility permission. Switch between **Vocabulary (.silex)** and **Word Grams (.sigram)** to inspect exact word text, primary readings, gram token order and raw observation counts. Search matches text or primary readings, count sorting supports both directions, and pages contain at most 100 rows. Counts are learning observations, not candidate selections. Search, sorting and paging use one in-memory paired snapshot; **Refresh** opens the latest saved revision.

Select a row and use **Delete Selected…**, then confirm. Deleting a vocabulary entry removes that exact word/primary-reading identity, its lookup aliases and every gram that references it, and remaps surviving IDs while preserving other words and counts. Deleting a gram removes only that exact sequence; words and other orders remain. A model changed since inspection requires a refresh before deletion. Per-entry deletion uses the existing locked paired-file transaction, invalidates older queued captures and keeps the live session’s previous-snapshot comparison so an unchanged next sample does not immediately restore the entry. This is not a blacklist: later changed samples, or sampling after restart/off-on, may learn the content again. Closing the detail window releases its retained snapshot and leaves the input-method server running.

Models have no age-based expiry; capacity pruning may evict statistics. Use **Clear All App Learning Data…** to remove the shared model, metadata and any interrupted temporary publication; deletion invalidates older captures. Raw AX snapshots and source paragraphs are not written to disk. Models are unencrypted, owner-only local files and may be accessible to other software running as you or backups. No existing learning/history consent enables App Learning. See [privacy](docs/PRIVACY.md#app-learning) and [host checks](docs/TESTING.md#app-learning).

## Personal Learning

Open **SI Settings → Personal Learning** and enable **Enable Personal Learning**. It is off by default. All eligible apps share one vocabulary and aggregate usage/correction counts. A deliberate selection of a nonfirst candidate makes it the first ordinary choice the next time the entire normalized source spelling matches. A later deliberate choice replaces that preference, including across languages. Explicit personal-phrase pins retain priority; other candidates and exact original input remain available. Case and ü/v/u: aliases use existing normalization, while explicit apostrophe boundaries remain distinct. Shorter spellings and longer compositions do not inherit this forced placement. Prefix confirmation records only consumed spelling, never the pending remainder.

When you manually select successive prefixes from one unchanged composition, SI also learns the completed combination after every part has been successfully submitted. For example, selecting `锁` then `成` from `suocheng` retains the individual `suo`/`cheng` entries and adds `suocheng` → `锁成`. Any nonfirst correction in the sequence makes the whole spelling a remembered choice; a sequence of only first choices remains usage-only. Editing the remaining spelling, cancellation, focus/configuration/consent changes, failed insertion, or an excluded fragment interrupts aggregation. Only confirmed fragments are retained transiently in the current client session, within the existing learning size limits.

For candidate-choice learning, accepting the displayed first candidate by Space, number or mouse only updates usage; it does not increase ranking strength or change the remembered choice. Every three deliberate nonfirst selections also add one frequency-ranking point, up to 32, for whole/prefix and eligible internal-token ranking. This gradual bonus is separate from immediate exact-match placement. Neither strength nor records decay or expire with age. At most 5,000 entries are kept; capacity eviction removes the least recently used entries with deterministic identity ties. Candidate-choice learning retains the selected output as one entry. Literal, personal/verbatim, punctuation, delimiter commits do not train vocabulary. Existing spelling/output size limits remain 128/512 bytes.

**Manage Learning Data…** supports global search and Forget for candidate-choice preferences. **Clear Personal Learning Data…** removes candidate-choice preferences. Forgetting the remembered choice removes its forced placement. Personal Learning has one global switch, with no per-app pause, filter, deletion or clear controls. Turning learning off, secure input and the separate direct-input rules suppress learned ranking and saved suggestions. Candidate-choice learning uses SI submissions.

The existing `SI/Personalization/application-memory-v1.json` path now uses vocabulary-only schema 4. On successful load, schemas 1–3 migrate atomically into one global vocabulary, dropping app identity and retired history. Identical spelling/language/output records combine bounded usage/correction counts, retain the latest usage/base metadata and use the maximum stored strength rather than adding strengths. Schema-1/2 ambiguous strengths/corrections are reset; schema-3 evidence is retained. Old archives have no deliberate-selection timestamp, so migration does not guess an immediate first choice. Retained old records are not discarded because of age; previously deleted/expired records cannot be recovered. Corrupt or unsupported archives remain untouched with a visible error, and failed migration writes pause loading. Existing learning consent is preserved. The retired per-app exclusion key is removed and no longer scopes learning.

The former App History completion/draft feature and previous-word pair learning remain removed. The separate retired `SI/Personalization/preferences-v1.json` archive is never loaded, imported or used as a fallback; its old consent flags are ignored. **Delete Old Shared Learning Data…** still explicitly deletes that inactive archive and its consent flags without changing current vocabulary or personal phrases. External backups remain outside SI's deletion controls. Native host, Settings keyboard and VoiceOver verification remain separate [manual checks](docs/TESTING.md#app-vocabulary).

### Sentence learning

Sentence Learning reads up to the first 2,048 UTF-16 units of the active field before a passed-through Return or Command–Return. If the client rejects that range, SI can use the available text from the start of the field to a caret within the same limit. SI immediately queues the snapshot for learning without waiting for the host to clear or change the field. Return that inserts a newline also learns the snapshot; repeated eligible Returns can count the same text again. This can learn a sentence assembled from individual selections and subsequently edited. Secure and direct input are excluded. Return consumed by an active SI composition submits the remaining spelling to the field. Personal Learning independently uses confirmed candidate selections.

SI batches learning text in memory and reuses the Rust ingestion and word discovery behind `si-cli user ingest` and `si-cli user learn`. Only derived words, counts and batch IDs are saved. On upgrade, SI removes the old recent-samples files and keeps the existing derived model. Use **Personal Phrases → Delete All…** to clear the local vocabulary and word grams. See [sentence learning privacy and retention](docs/PRIVACY.md#sentence-learning) and [native checks](docs/TESTING.md#sentence-learning).

## Personal phrases

Open **SI Settings → Personal Phrases** to view and search the active `user.silex` entries. Add, edit or delete words, their Pinyin/English readings and frequency counts directly. This is the same private vocabulary that Sentence Learning updates and SI uses for conversion.

The former separate shortcut dictionary, pins and JSON import/export have been removed from the app. Existing `phrases-v1.json` files are left untouched and are no longer loaded or migrated. Edits atomically update the paired user model; deleting or changing a word identity removes its associated word grams while keeping unrelated entries and counts. **Delete All…** clears the shared vocabulary and word grams, including queued learning. See [storage and controls](docs/USER_PHRASES.md).

## iOS keyboard preview

Use Xcode 27.1 with the iOS 27 SDK or newer. Install the Rust targets for
devices and universal simulator builds, then obtain the same Git LFS
resources used by the Mac build.

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim x86_64-apple-ios
git lfs pull
```

Open `iOS/SIInput/SIInput.xcodeproj` and run **SIInput** on iOS 27 or
later. Both the practice keyboard and **SIKeyboard** map their own immutable
`SIEngine/base.siindex` for the full dictionary and word grams. The optional
Large ranking model loads separately. If the index cannot open, the extension
keeps literal input available and skips the memory-intensive dictionary
rebuild. Practice can retry with the original snapshots. See the
[iOS memory checks](docs/TESTING.md#ios-keyboard-memory).
SIInput opens to keyboard settings. **Setup** explains how to add the
keyboard. SI declares Simplified Chinese (`zh-Hans`) as its primary keyboard
language for the system's keyboard list and globe menu; Chinese and English
conversion remain enabled together.

**Typing → Keyboard layout** selects **Standard QWERTY** (the default) or the
experimental **Grouped QWERTY** layout. SIInput saves this choice in the existing
App Group settings file. Reopen SIKeyboard in another app to apply it; Full
Access is not required. Missing or unknown layout identifiers use Standard QWERTY.
An active spelling retains its layout until it is committed, cancelled or reset.

Standard QWERTY uses larger key faces with narrower gaps. Its second letter row
fills the width, and the third fills the space between Shift and Delete. Portrait
height is 280 points before the system safe area; landscape remains 208 points.
Letter titles use 28-point type. Letter order and function-key positions are preserved.

Grouped letters keep the following rows:

```text
QW  ER  TY  UI  OP
AS  DF   G  HJ  KL
⇧   ZX   CVB   NM   ⌫
```

Each letter has a visual cap inside one shared key. G occupies one letter unit;
ZX/CVB/NM divide the space between Shift and Delete in a 2:3:2 ratio. Shift affects
the next letter/group, and Delete removes one group or exact grapheme at the
composition caret. Numbers, symbols, comma/period, Space, emoji, Return and the
system globe keep the normal SI positions and actions. Hold a group to choose
one exact letter. Chinese and English remain enabled together.

Grouped input appears as explicit source groups such as `[nm][ui][hj][as][op]`.
Space confirms the first displayed candidate; tapping a candidate commits it.
Prefix choices consume only their source groups and leave the remainder editable.
Return commits the exact displayed source, including unresolved brackets, rather
than guessing a spelling. Exact letters retain an **As Typed** choice. Hold Space
to move the caret one group/grapheme at a time. Host marked-text offsets use UTF-16.

Grouped conversion uses bounded Rust dictionary/word-gram search with the shared
candidate-window shortlist. It does not yet use typo correction, completion,
initials, host ranking context, AI ranking, personal phrases or Personal Learning
preferences. Exact words and composed prefixes are available within its bounds;
a missing or unfinished match can leave only the explicit source candidate.
Grouped confirmations do not train guessed spellings. Literal grouped/unknown
submissions also exclude the field from later Sentence Learning.

**Customize → Layout lab** and **Try keyboard** now use the same real keyboard
view/session as SIKeyboard, including its function keys and candidate strip.
The lab's selector edits the same saved layout preference. The former separate
Thumb wings mock keyboard is removed. Warm up, then start a timed trial and type
and confirm the supplied sentence. Timing begins on the first letter-key action;
Finish reports elapsed time, letter-key presses per minute, Delete actions and
edit distance between committed text and the target. Uncommitted marked text is
not counted as output. Results remain on the page only; the target is never sent
to decoding and no touch coordinates or typing history are saved. Faster typing,
conversion quality and physical-device compatibility remain unverified.

Select **Try keyboard**, type `nihao` and press Space. Practice
underlines the spelling in the text area. In other apps, SI shows the
letters as you type in fields that support marked text. Choosing a
candidate replaces the spelling. The space bar stays free of typed letters.
Practice keeps existing syllable spaces visible while conversion catches up.
If SI suggests 你好 for `nihoa`, practice still shows the typed letters as
`ni hoa`. Return submits `nihoa` without the display space.
As you type, the previous candidates stay visible but cannot
be tapped until the new results arrive. Space waits for the current spelling
and accepts its first candidate. Swipe horizontally through the candidate
strip or tap the down chevron for a full-height candidate grid. Scroll
vertically to see more choices. Tap the up chevron to return to the keys.
Both layouts reuse buttons as you scroll. Even for spellings with hundreds
of Chinese characters to choose from, the original spelling remains at the end.
Tap any candidate to select it. The strip and grid show only the candidate
text, with no highlight on the first result. A whole candidate hides
prefixes with the same text and language. VoiceOver announces the source
and prefix length when applicable. Selecting a prefix leaves the remainder
editable. Hold Space until the letters disappear, then keep sliding left or right
to move the caret within the spelling. With no spelling in progress, the
same gesture moves through the surrounding text. Slide up or down to move
between newline-delimited lines in the text available from the host.
Automatic visual wrapping is unavailable to the extension. Lift your finger to stop
without selecting a candidate or adding a space.
Return inserts the original spelling, including when the key
shows a search icon. Shift affects the next letter. **123** and **#+=**
open numbers and symbols. Entering punctuation on either page automatically
returns to the Pinyin letter keyboard. The number page's second row ends with
an `...` key in both symbol languages; one tap inserts three ASCII periods.
Digits and non-punctuation symbols such
as currency, plus and equals signs keep the current page open.
On the main keyboard, the punctuation key next to **123** always shows `，`
and `。`: tap for comma or slide up and release for period. The smiley sits
between Space and Return. On the number and symbol pages, that smiley becomes
**中/英**, switching both pages between Chinese and English symbols. The
comma/period key follows that choice on these pages. Returning to letters
restores the Chinese comma/period key and the smiley; the symbol choice is
retained for the next visit to numbers or symbols within the same keyboard.
This changes symbols only; Chinese and English conversion stay enabled together.
Keys submit their displayed symbols without automatic punctuation replacement.
iOS has no punctuation settings; older saved punctuation options are ignored.
Sliding outside the key in any direction also selects period, including a long
upward drag. VoiceOver offers an **Insert period** action.
Press a letter, number or symbol to highlight the key in blue and see
the enlarged character above your finger. With Reduce Motion enabled,
the preview appears without animation.
Delete stays highlighted from touch down until release, including while
deleting repeatedly. Sliding out or cancelling clears the feedback.
It uses ordinary button highlighting, with a separate system long-press gesture
for continuous deletion.

Tap the smiley to browse emoji. Swipe horizontally or tap a category
at the bottom. Hold a marked tile to choose a skin tone or two-person
combination. Slide and release or tap a variant. Tap multiple emoji in
sequence and use **ABC** to return to the selected Standard or Grouped
letter layout. During composition, emoji
stay editable with the spelling. The panel uses the device font and the
[Unicode Emoji 17.0 catalog](iOS/EMOJI.md). The system keyboard remembers
up to 30 frequently used emoji by default. Open **…** on the idle emoji
panel to clear them or turn this off. Practice always uses a fixed selection.

With no spelling in progress, swipe the strip for quick replies such as
好的, 收到, 谢谢 and OK. When the keyboard can suggest a continuation
from text before the caret, it shows those choices instead. For example,
select 我 for `wo`, then tap 想, 去 and 吃饭 to enter 我想去吃饭.
Only a tap inserts a suggestion. Space still inserts a space when idle.
**Typing → Next-word suggestions** is on by default.
Turning it off keeps quick replies available.

Open SIInput once to initialize the shared settings. **Typing** contains
correction, ranking, suggestions, smart spacing and **Key vibration**.
Key vibration defaults to Off, with Light, Medium and Strong levels for
supported devices. Practice applies changes immediately; reopen the system
keyboard to apply them there. Vibration in other apps requires **Allow Full
Access** under **Settings → General → Keyboard → Keyboards → SI Keyboard**.
This is an optional system permission; typing and learning work without it.
SI keeps input processing on the device even when it is granted.
Turning vibration on shows an access guide with **Open App Settings**;
the same button remains available while vibration is enabled. The main app
cannot verify the active keyboard's permission. SIKeyboard checks it before
feedback and silently skips vibration if access is missing. The supported settings link
opens SI's app page; open **Keyboards** there to allow access.
**Customize** groups the layout lab, appearance, personal phrases, quick commands
and learning information.
Personal phrases support the SI JSON import and export format.
The gear in practice opens the same controls without leaving practice.
Reopen the system keyboard after edits.
The person icon on the idle system keyboard opens
[Learning](docs/PRIVACY.md#ios-keyboard). **Sentence Learning is on by
default.** Before an idle Return, including Send or Search, SI learns from
the available current line before the cursor. This can include pasted or
edited text. A Return that submits a spelling skips learning. Turn off
Sentence Learning in the keyboard panel or open **Manage data** to see
saved word and phrase totals, clear its local data or delete Personal
Learning words. Phrases count distinct sequences of two to five words;
repeated observations increase frequency rather than these totals.
Personal Learning for confirmed choices remains independently off by
default. Practice never learns. Neither feature requires Full Access.

Under **Appearance → Display language**, choose **Follow System**
(default), **中文（简体）** or **English**. SIInput updates immediately.
Reopen the keyboard to apply the saved language to the extension.
Both input languages stay enabled and the candidate order stays the same.

For device signing, enable App Groups on both identifiers and provision
`group.si.caterm.com.ios` for both targets. If using your own group, update
`Keyboard.entitlements` and `KeyboardProfileStore` together.
Put `DEVELOPMENT_TEAM = YOUR_TEAM_ID` in
`iOS/SIInput/Signing.xcconfig.local`. Git ignores this optional file. Both
targets inherit it through `Signing.xcconfig` in Debug and Release.

To use the extension, go to **Settings → General → Keyboard → Keyboards →
Add New Keyboard** and select SI Keyboard. Hold the globe key in a text
field to switch keyboards. Full Access is optional and is needed only for
key vibration in other apps.

## Requirements

- macOS 14 or later.
- Xcode 26 or later with Swift 6.2 or later and the macOS SDK.
- Rust 1.89 or later with the `aarch64-apple-darwin` and `x86_64-apple-darwin` targets for a universal app.
- Xcode resolves the pinned Sparkle 2.10.0 update framework on the first app build. Unsigned development builds require no Apple Developer account.

## Get started

```sh
git clone https://github.com/caterm-dev/si.git
cd si
./scripts/test.sh
```

Retrieve both snapshots with `git lfs pull`, then validate the pair following
[engine resources](Data/Engine/README.md). Run `./scripts/build.sh` to
package the local lexicon and matching `words.sigram`. The application is built
at `.build/xcode/Build/Products/Debug/SI.app`. See the
[resource preparation commands](#rust-engine-workspace).

The build compiles the Rust bridge. The test script builds a separate fixture
dictionary from the tracked CSVs. Private user snapshots, history databases,
experimental resources and build outputs stay under ignored local paths.

To work in Xcode, open `mac/SI.xcodeproj` and choose the shared **SI** scheme. The Run action passes `--settings` to show the settings window. Core tests are run through Swift Package Manager using `./scripts/test.sh`; they are not an Xcode test target.

The Xcode project defaults to ad hoc signing for local development. No personal signing team is committed to the project. For distribution, configure your own signing identity and team. The command-line build disables code signing. Local installation requires a valid Developer ID Application certificate and its private key in Keychain; the installer signs the staged copy with that identity.

## Install for local development

```sh
./scripts/install.sh
```

This builds the optimized **Release** app, stages and verifies a Developer ID Application signed copy, and replaces `~/Library/Input Methods/SI.app` without retaining an app backup. The previous bundle is held only in temporary staging for rollback if replacement fails, then removed on success. Use `./scripts/install.sh Debug` only when debugging an installed input method; Debug disables compiler optimization and is not representative of typing performance. The installer then asks macOS to register the bundle and verifies exactly one selectable SI keyboard input source. It does not enable or select SI and never requires `sudo`. Stop any Xcode run first; if the installed SI process is running, select another input source and log out before replacing it.

The installer automatically selects a unique valid Developer ID Application identity from Keychain. If multiple identities are available, set `SI_SIGN_IDENTITY` to the same certificate name used for release (or its exact SHA-1 fingerprint):

```sh
SI_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID1234)' ./scripts/install.sh
```

Missing, invalid or ambiguous identities stop installation before building or replacing the app; there is no ad hoc fallback. The same setting applies to `reinstall.sh`. Local installation does not require an Installer certificate, notarization or a timestamp-server request. Keep the signing identity and bundle identifier consistent between local and release installs. Switching from an ad hoc or Apple Development build can require granting Accessibility again; actual grant retention across updates requires a manual check.

To automatically stop SI and reinstall during development, run:

```sh
./scripts/reinstall.sh          # Release (default)
./scripts/reinstall.sh Debug
```

This stops processes named exactly `SI` owned by the current user, waits up to five seconds, and uses SIGKILL if necessary before calling the existing installer. Pending composition or unsaved learning may be lost. The installer's running-process checks, signing, temporary rollback, and registration remain in effect. Select another input source and stop any Xcode run first to avoid SI restarting during the build; if it restarts, installation aborts rather than replacing a running app. The script does not change enabled or selected input sources or force logout.

1. After the installer reports `Verified: one selectable SI keyboard input source`, open Keyboard settings. If already open, close and reopen System Settings. Log out and back in only if SI remains missing.
2. Open **System Settings → Keyboard → Text Input → Edit → +**.
3. Look for **SI** under **Chinese, Simplified** and add it. macOS uses `zh-Hans` as SI's primary discovery language; Chinese and English conversion remain enabled together.
4. Select **SI** in the input menu.
5. Open **SI Settings…** from the input menu to adjust composition settings.

Existing installations retain the same bundle/source identifier and InputMethodKit connection name. After installing this update, reopen System Settings to refresh the previous English classification; if macOS still shows stale registration, log out and back in. The installer does not change enabled or selected input sources.

SI uses a rounded template badge with transparent SI lettering, allowing macOS to tint the background shape for the menu bar and selected menu rows. Regenerate the original asset with `xcrun swift scripts/generate-icons.swift`.

You can also open the installed settings window with:

```sh
open "$HOME/Library/Input Methods/SI.app" --args --settings
```

Do not run the built and installed copies at the same time: they use the same InputMethodKit connection name. Input-source registration and typing behavior must be verified in a real login session; a successful build alone does not establish compatibility with every app.

If installation or discovery fails, retain the installer output and query only SI's registration without changing input sources:

```sh
xcrun swift scripts/register-input-source.swift --check "$HOME/Library/Input Methods/SI.app"
```

The corrected bundle/input-source identifier is `com.caterm.inputmethod.si`. The installer can replace the earlier `com.caterm.si` preview without retaining an app backup. Language, punctuation, and learning-consent settings continue using the original `com.caterm.si` preferences domain; personal phrases and learning archives keep their existing locations. If an earlier SI source was manually added, remove its stale entry in Keyboard settings and add the corrected SI source.

To uninstall, select another input source, remove SI in Keyboard settings, then move `~/Library/Input Methods/SI.app` to Trash and log out. Older installer backups, if present in `~/Library/Application Support/SI/Backups/`, can be deleted manually; new installations do not create them.

## Check for updates

In the installed Release app, choose **Check for Updates…** from the SI input menu or **SI Settings → About SI → Software Updates**. SI uses Sparkle, as Caterm does, with a separate SI update feed. Checking is manual; background checks, automatic installation and system-profile submission are disabled. Sparkle verifies the update signature and asks before downloading/installing. Save your work and finish composing before installing; SI restarts and flushes pending personal-data writes through its normal termination path. If typing does not resume, log out and back in. Debug builds and copies outside `~/Library/Input Methods/SI.app` show an explanation in Settings and disable checking.

Versions without the updater need one manual installation of an updater-enabled release. A check requires a published SI Sparkle feed; adding this implementation does not publish a release or establish native update/host compatibility. See [release and update configuration](docs/RELEASING.md#in-app-updates).

## Package and publish a DMG

```sh
./scripts/package-dmg.sh --dry-run   # Inspect Universal Release packaging
./scripts/package-dmg.sh             # Local ad hoc signed preview
./scripts/release.sh --dry-run       # Detect signing identities and inspect publication
./scripts/release.sh                 # Increment patch/build, commit versions, notarize and publish
./scripts/release.sh --no-bump       # Publish/retry the current version without incrementing
```

After successful publication and public verification, R2 retains the latest five versions per architecture, ordered by numeric version. Older release artifacts are deleted automatically; other architectures and products are untouched. Cleanup first runs on the next successful release.

Publication uses Caterm's public R2 bucket and download domain under the separate `si/` prefix. It selects a unique Developer ID Application identity valid under macOS's code-signing policy, then requires a valid Installer identity from that team. It never switches to another team to obtain a complete pair. The defaults are Caterm's `caterm-notary` notarization profile and `caterm-r2` AWS profile. The notarization profile must belong to the selected signing team; flags/environment override the defaults, and ambiguous or missing identities stop publication. A clean committed checkout is required. Open `Install SI.pkg` inside the DMG to install in `~/Library/Input Methods`; the native macOS Installer ends with **Log Out** to finish registration. Save your work, click the button and log back in; a full Mac restart is not required by this installer. Existing apps are replaced without retaining an app backup, and a running SI blocks replacement. See [release configuration, artifacts and retry behavior](docs/RELEASING.md). Adding these scripts does not mean a public release has been published or host compatibility has been verified.

Each new release increments the last version component (`0.1.0` → `0.1.1`) and internal build number, then commits only the Xcode version file before building. Preflight failures leave versions unchanged; retries of a pending release at the same commit/architecture reuse its version. `--dry-run` prints the planned increment without changing files or Git history. See the release guide for `--no-bump`, retry state and multiple architectures.

Packaging explicitly uses HFS+ inside the compressed DMG. This avoids an APFS image-size estimation failure that can report `No space left on device` even when the Mac has ample free space; see [DMG troubleshooting](docs/RELEASING.md#dmg-creation-reports-no-space).

## Keyboard behavior

While composing, the letters at the host input caret show spaces between the
Chinese syllables or English words of the highest-ranked whole candidate:
`chileme` displays as `chi le me`, and `iwanttobuild` as `i want to build`.
Mixed candidates use both kinds of boundary. These are display spaces; editing,
prefix consumption, Return and shortcuts still use the exact original spelling.
Explicit apostrophes and casing remain intact. Input without a whole match
keeps its original spelling.

| Key | During composition |
| --- | --- |
| Letters | Insert into the English/Pinyin composition at its caret |
| Apostrophe | Separate Pinyin syllables, e.g. `ni'hao` |
| Space | Commit the selected candidate without adding a trailing space |
| Return / Enter | Commit the original text without adding a newline |
| Left / Right | Select the previous/next candidate when collapsed; move columns when expanded |
| Home / End | Move to the start/end of the composition |
| Up / Down | Down expands first. In the expanded list, move one row and scroll as needed |
| Page Up / Page Down | Move one row when collapsed or up to five rows when expanded |
| 1–6 | Select candidates on the highlighted row |
| Delete / Forward Delete | Remove the previous/next composition character at the caret |
| Escape | Cancel the composition |
| Punctuation / symbols | Common marks can confirm a whole candidate. Periods and other non-confirming symbols stay editable |
| Tab / Shift-Tab | Tab previews a highlighted [quick command](#quick-commands). For an editable Chinese candidate, Tab starts at the first word and Shift-Tab at the last. Visible SI candidates always consume Tab. |

**Input → Word Editing → Edit words with Tab** is on by default. For example, type
`anzhaozhegeshixianba`. With the segmentation `按照 | 这个 | 视线 | 吧`,
press Shift-Tab twice to edit `shi xian`. The small candidate bubble follows
the selected word above the original candidate window, moving below when space is limited.
The original candidate rows and numbers stay visible. Local replacements update
the selected sentence in place, and the bubble uses the configured candidate font and colors.
Tab and Shift-Tab cycle through words. Click a word or use Shift-Left/Right
to shrink/extend the selection by one syllable. Left/Right move through choices
and Up/Down change pages. A number or click replaces the selection and advances,
stopping at the last word. Every selection, including the unchanged first choice,
marks that word as confirmed. A checkmark beside the bubble reading acknowledges
confirmation of the current word, and confirmed words stay underlined in the
sentence. Choosing the last word leaves the sentence editable. Space inserts the edited sentence once. Escape
discards edits and restores ordinary candidates. Typing or deleting resumes
spelling edits. Return and shortcuts preserve the original input.
Only full, exact Chinese paths with one Han character per syllable support
editing. While SI candidates are visible, Tab and Shift-Tab always stay in SI,
including when word editing is disabled or the candidate cannot be edited. A pending
conversion opens the editor when its current result arrives. An unsupported candidate
leaves the composition unchanged. With no candidate window, the configured boundary
behavior applies. Empty composition and direct input use the host's Tab.
| A shortcut | Commit original spelling and pass the event through |

Space, number and mouse confirmation insert one leading space when submitted text
starts with an ASCII English letter and the adjacent preceding host character is
not whitespace. This includes English after English, Chinese, digits, punctuation
or symbols. Chinese after an English letter also receives one leading space.
SI checks the actual output boundaries, including mixed, prefix and explicitly
confirmed literal choices. Existing whitespace and the beginning of a field are
left alone; punctuation candidates receive no decoration. Confirmation never adds
a trailing space. Return and shortcuts still submit the exact original spelling.
Boundary reads are transient and skipped for secure/direct
input. Hosts that expose native text and a document caret can use a validated
readback even when the marked range is unavailable. With a known marked range,
SI reads only the preceding boundary and does not require the host to expose the
underlined spelling. Native responses covering a larger range are sliced to the
requested boundary. Unsupported hosts submit without guessing a separator.

Outside composition, Smart punctuation follows the character immediately before the insertion point by default. Control keys and unmapped symbols pass through. Caps Lock does not toggle English mode. The default standalone Shift shortcut follows the [English mode rules](#english-mode); Shift used with other keys retains normal typing and selection behavior. SI's nonactivating AppKit candidate panel starts as a horizontal single line with up to six numbered choices. If the full row cannot fit between its sampled anchor and the display's visible right edge, SI tries five, four, three, two, then one choice per row. This changes paging only; all shortlisted choices remain available in order. If one candidate is still too wide, only its displayed label is shortened; tooltips, accessibility labels and submitted text retain its complete contents. Short candidates such as `a` remain visible beside their numbers. Press Down Arrow or click the chevron to expand to up to five rows at the current column count, showing at most 30 choices when six columns fit. The expanded grid is a continuous list. The displayed numbers act on the highlighted row, and every visible candidate can be clicked. Each expanded column is sized for its widest visible candidate, including its number and source symbol. All rows align their numbers and text with those shared columns. Click the top-right chevron to collapse again. The first Down Arrow expands and preserves the selected candidate. The list stays expanded until you collapse it or end the composition. Both layouts use the same shortlist, including matching language identities and the exact original input. All generated Chinese dictionary character choices remain pageable. Complete-syllable character lookup and character prefixes are exempt from the bounded word and composed-prefix search; other word, initial/completion and sentence search remains bounded.

Number shortcuts select the displayed 1–6 choices on the currently highlighted row in both layouts; unavailable columns cannot confirm a candidate. Other rows use dimmer numbers until they become active. Left/Right selects candidates in the collapsed strip; Down expands it without changing selection. In the expanded grid, Left/Right moves within a row. Up/Down moves between rows, preserving the column where possible and scrolling one row when the selection reaches the edge of the visible list. Page Up/Page Down moves one row when collapsed or up to five rows when expanded. Space confirms the highlighted candidate. Home/End continue editing the composition caret.

Each typing or deletion event synchronously runs full conversion, then updates the marked spelling and candidate window with that completed result. The first displayed candidate is highlighted, numbers remain visible, and keyboard, mouse, paging and expansion controls use the same current list. Space confirms the selected candidate. Return and shortcuts preserve the spelling, and Escape cancels it. Search completes before the next event is handled, so long compositions can delay input. Vocabulary resources load once during application startup.

The candidate window uses a slim neutral strip. The selected candidate has a solid system accent background, blue by default, with white text and numbering. Candidate buttons keep numbers close to their text and fit their content rather than stretching across unused space. Small pin and text symbols distinguish personal and typed-text sources in both layouts. Full language/source details remain in tooltips and accessibility labels. The system Increased Contrast preference adds a stronger outline.

On macOS, **General Settings → Punctuation** offers **Smart** (default), **Chinese** and **English**. Smart uses Chinese punctuation immediately after a Han character or Chinese punctuation, and English elsewhere. For example, pressing `,` after `你好`, `你好！`, `你好Mac` and `你好 ` produces `你好，`, `你好！，`, `你好Mac,` and `你好 ,`. Spaces and newlines count. Empty fields and unavailable context use English. In continuous typing, closing quotes, parentheses and square brackets follow their opening style, as in `他说“Hello”` and `Mac(中文)`.

Each supported key can follow the default or force English or Chinese. For example, set slash to English to keep `中文/English`. Chinese mappings are `, . / ; : ! ? ( ) [ ]` → `， 。 、 ； ： ！ ？ （ ） 【 】`, with `‘’` and `“”` for quotes. Saved settings survive upgrades. **Restore Default Punctuation** sets Smart and clears all key overrides. English mode, secure input and Command/Control/Option shortcuts bypass replacement. Standalone marks add no candidates, spaces or learning events.

**Typing → Punctuation during composition** defaults to **Smart Confirmation**. When a mark confirms a whole candidate, Smart punctuation checks the final character of the actual result. For example, `nihao,` gives `你好，` when 你好 is selected. English, mixed-ending, prefix, correction and personal-code safeguards remain. ASCII period `.` and non-confirming symbols remain editable in composition, so `example.com`, `user@example.com` and `foo/bar` can continue without confirming a candidate. Apostrophes retain their Pinyin boundary meaning. **Keep Composing** and **Confirm Candidate** remain available, and saved explicit choices are preserved. Keep Composing retains punctuation in the marked spelling, including `nihao,world`; when the candidate window is hidden and no quick command applies, Tab commits literal spelling and passes through. Return and shortcuts preserve the exact spelling under every policy. Space/numbers/mouse still confirm candidates, Escape cancels, and digits remain candidate shortcuts. No English/Chinese punctuation variants are generated by the app. Delimiter confirmations do not train learning. Native host routing and VoiceOver verification remain pending.

While composing, SI can keep symbols such as `-`, `_`, `.`, `@`, `/` and `+`
between Chinese or English words without inserting spaces next to the symbols.
For example, `three-years-old`, `user@example.com`, `C++` and `你好-world`
can appear as whole candidates. ASCII identifiers with these symbols also
compete as typed, even when some parts are missing from the dictionary.
Ranking still depends on the spelling and resources. Apostrophes continue to
separate Pinyin syllables in `xi'an` and can match the exact English dictionary
form in `don't`. These rules do not change which keys confirm a candidate.
Return still submits the exact input.

## Project layout

```text
mac/SI/App/             App lifecycle and InputMethodKit server
mac/SI/InputMethod/     Client events, marked text, selection state, and AppKit candidate window
mac/SI/Settings/        SwiftUI language, typing, and app-data settings
iOS/SIInput/            iOS app, keyboard extension and shared touch UI
shared/Bridge/          C interface to the Rust engine
shared/Core/            UI-independent candidate engine and input session
mac/SI/Storage/         Actor-isolated local learning and personal-phrase persistence
mac/Support/           Input-method bundle metadata
crates/si-cli/          Local Rust lexicon and corpus build commands
crates/si-engine/       Shared Rust engine and resource imports
crates/si-gram/         Compact word n-gram counts through order five
crates/si-lexicon/      Compact, language-independent Rust lexicon
crates/si-benchmark/    Synthetic Rust performance benchmarks
Tests/                 Swift Testing coverage for core, storage, and settings
scripts/               Build, test, and local installation commands
docs/                  Architecture, manual checks, and roadmap
eval/                  Decoder recall, fixed-pool ranking, and window regressions
corpus/                Pinned offline Chinese text, English dialogue and lexical reading resources
llm/                   Offline spelling-to-text training experiments (not loaded by the app)
```

The Swift package and Xcode app compile the same core source files.

### Rust engine workspace

The Rust 2024 workspace includes a language-independent lexicon with stable
word IDs, editable dictionaries, and exact and prefix lookup. The gram model
uses those word IDs to count and query ordered sequences of two to five words.
Both store raw occurrence counts. The macOS app uses the Rust engine. See
the [Rust lexicon](docs/ARCHITECTURE.md#rust-lexicon) and
[Rust gram model](docs/ARCHITECTURE.md#rust-gram-model) for storage details.

Run the checks and synthetic benchmarks from the repository root.

```sh
cargo fmt --all -- --check
cargo test --workspace --locked
cargo run --release --locked -p si-benchmark -- lexicon 1000000 100000
cargo run --release --locked -p si-benchmark -- gram 1000000 100000
```

Build and extend local Rust resources with `si-cli` on Rust 1.89 or later.
The main and user dictionaries each use a separate `.silex` file. The
example uses lookup index `0` for Pinyin and index `1` for English.

New standalone snapshots use [SILEX v4](docs/SILEX_FORMAT.md), with shared component
trie paths, primary-reading references, contiguous candidate blocks and
lossless width-selected integer arrays. The measured local base snapshot
shrinks from 105.01 MB to 53.53 MB with identical vocabulary and counts.
Versions 1–3 remain readable. To re-encode an existing snapshot without
changing IDs or requiring a gram rebuild, use `si-cli lexicon repack
<source.silex> <output.silex>`. A distinct output must be new; passing the same
path twice upgrades it atomically under the writer lock. This changes physical
storage. Runtime memory optimization also shares loaded primary
readings with lookup keys, trims decoded arrays, and uses compact ID-based
lookup/segmentation records with pooled normalized spelling bytes. Existing
matching, scoring, source spans and deterministic ordering are preserved.
The macOS and iOS builds generate a disposable `SIEngine/base.siindex` from the
validated pair. A contiguous hot section holds common readings, frequent
successor lists and search metadata. On macOS the engine requests asynchronous
read-ahead for the search arrays traversed by short prefixes. It leaves full
segmentation scores and auxiliary indexes to demand paging. This trades more
bundle space and potentially more file-cache I/O for fewer private allocations
and less initialization work. Packaging checks the complete
index. The bundled reader checks the source pair and hot section at launch.
The macOS app and iOS practice app can fall back to the original snapshots.
Only use the prevalidated, immutable bundle here. User and App Learning files keep their editable
formats. See the
[macOS runtime comparison](docs/TESTING.md#macos-runtime-index).

New standalone gram saves use [SIGRAM v5](docs/SIGRAM_FORMAT.md): grouped histories,
width-selected successor IDs and lossless block-packed counts on disk, with
native successor arrays and bounded direct/hash history directories built at
load time. Temporary construction data is released after loading. Existing
versions 1–4 remain readable. Rebuilding the lexicon and corpus through the
normal commands produces the new formats; source resources are not silently
rebuilt or deleted. Fresh-history lookup and prepared-context lookup have
different performance tradeoffs; smaller snapshots do not imply faster typing.

For an existing paired base model, prepare and ingest new corpus observations,
then run word discovery:

```sh
corpus/.venv/bin/python corpus/prepare_si_raw_text.py
./scripts/si-corpus-ingest.sh
./scripts/si-lexicon-learn.sh
```

Use `./scripts/si-lexicon-merge.sh` to merge all CSVs from `Data/Chinese` and
`Data/English` into the existing base lexicon while retaining existing counts
and word IDs. A bulk `lexicon merge`, targeted `lexicon add` or
`lexicon update` does not require re-ingesting the corpus. For a fresh rebuild from `Data/Chinese` and
`Data/English`, pass a temporary output path to `si-lexicon-build.sh`,
regenerate matching word grams, then replace both
resource files in `Data/Engine/`. The preparation command extracts
the three local collections documented in the [corpus guide](corpus/README.md).
The ingest reads `corpus/chinese/prepared/si-corpus/*/text.txt`, charges one bit
per additional segment when splitting the text, and adds counts to the main
lexicon and `Data/Engine/words.sigram` on each completed import. Rebuild from a
fresh lexicon and gram snapshot to apply the rule to previously counted text.
The learn script uses adjacent Han tokens from that snapshot to discover
compound words for the main lexicon. Each token may contain multiple
characters. Ingest and learn both read `config/si.conf`.

```sh
cargo run --release --locked -p si-cli -- lexicon build .build/si-data/fresh.silex 0 Data/Chinese 1 Data/English
cargo run --release --locked -p si-cli -- lexicon build .build/si-data/user.silex 0 /path/to/user-words.csv
cargo run --release --locked -p si-cli -- lexicon merge Data/Engine/main.silex 0 Data/Chinese 1 Data/English
cargo run --release --locked -p si-cli -- lexicon update Data/Engine/main.silex 0 ba 把 120000000
cargo run --release --locked -p si-cli -- lexicon add Data/Engine/main.silex 0 "shi'li'ci" 示例词 1000
cargo run --release --locked -p si-cli -- lexicon delete Data/Engine/main.silex 0 "shi'li'ci" 示例词 --grams Data/Engine/words.sigram
cargo run --release --locked -p si-cli -- corpus build Data/Engine/main.silex Data/Engine/words.sigram /path/to/tokenized.txt
cargo run --release --locked -p si-cli -- corpus add Data/Engine/main.silex Data/Engine/words.sigram /path/to/new-tokenized.txt
```

Ordinary lexicon imports use `text,reading,weight` CSV files. Each reading
has its own word ID and raw count. A blank reading rejects that import.
Corpus imports take one pre-tokenized UTF-8 sentence per line, with
whitespace between tokens. An ambiguous token requires an explicit
reading in `text|index|reading` form, such as `重|0|chong`.
`lexicon build` creates a new snapshot from the supplied CSV totals.
Repeated rows for the same index, exact text and primary reading are summed
within one invocation. Use the whole language directory when you want the
total across its category CSVs. `lexicon update` sets one existing identity's
count and `lexicon add` appends one new identity without rebuilding. Both
accept nonnegative u64 counts, including zero. `lexicon merge` imports CSVs
into an existing snapshot, preserving existing weights unless
`--overwrite-weight` is specified. See the
[resource workflow](docs/ARCHITECTURE.md#rust-resource-workflow) for ID and
count semantics.

[SI configuration](config/si.conf) contains conversion tuning under
`[field_context]`, `[local_model_ranking]`, `[statistical_scoring]`, `[spelling_scoring]`,
`[pinyin_correction]` and `[candidate_search]`, plus learning thresholds and `max_order`
values under `[base]` and `[user]`. Base imports default to `3`, user imports
to `5`; both accept `2` through `5`. To apply import changes without
rebuilding the CLI, pass `--config` before the command:

```sh
cargo run --release --locked -p si-cli -- --config config/si.conf corpus add Data/Engine/main.silex Data/Engine/words.sigram /path/to/new-tokenized.txt
```

`max_order` controls which orders the next import counts. Changing it retains
the counts already in the snapshot. Higher orders start accumulating when
enabled. Base word rewards use only trigrams and bigrams; user-model scoring
can use its higher saved orders. The CLI uses bundled
settings when `--config` is omitted.

Full conversion keeps 24 paths per intermediate beam and up to 48 at the
end of the spelling. The `full_search_terminal_width` setting controls this
last step. Older explicit search sections inherit their own
`full_search_beam_width` at the end. Preview keeps six paths per beam.
The input window still limits constructed results to the first four ranks.

Each conversion key has a description and allowed numeric range beside it in
`si.conf`. Explicit settings are validated before loading conversion resources;
invalid values report the file, section, key and range instead of being clamped.
Integer limits reject fractional values. Floating-point settings reject NaN and
infinity. Duplicate/unknown keys and sections, and missing keys within a supplied
engine section, are errors. Omitted engine sections use the embedded defaults,
preserving older base/user-only configuration files.

For example, full, preview and correction beams accept `1..64` paths; preview
cannot exceed full search. Model pools accept `1..64` candidates, context
`0..128` tokens and candidate length `1..64` tokens. A one-candidate model pool
does not rerank because it cannot compare alternatives. Base gram rewards accept
`0..32` bits and backoff discounts `0..1`; user gram and unigram weights cannot
exceed `0.8`. Correction edit costs remain positive.
Higher-recall correction's required lead cannot exceed the conservative lead.
These limits bound work and preserve scoring assumptions; they are not measured
host-latency guarantees. Output size, search-unit/probe budgets, cache capacities
and candidate-window product limits remain fixed in code.

The CLI applies an explicit engine configuration to full and preview conversion
without rebuilding. Its `candidates` command does not run the local character model:

```sh
printf '%s\n' 'nihao' | cargo run --release --locked -p si-cli -- --config config/si.conf candidates Data/Engine/main.silex --grams Data/Engine/words.sigram
```

The app embeds the same defaults when Rust builds. Rebuild/reinstall SI to apply
source-file changes; there is no live reload or configuration I/O while typing.

Corpus commands report the current file, byte progress, and cumulative record
and token counts on stderr while they run. The final summary goes to stdout.
The destination's `.lock` file remains available for future runs. If you
suspend an import with Ctrl+Z, use `jobs -l` and `fg %<job-number>` in the
same shell to resume it. To restart it, bring it to the foreground and
interrupt it with Ctrl+C before starting the new command.

Run `./scripts/si-corpus-prune.sh` to prune the local `words.sigram` in
place. It retains bigrams observed at least twice and trigrams observed at
least three times. The two orders are saved separately. Run discovery with
`si-lexicon-learn.sh` before pruning when learning thresholds should use the
full bigram marginals.

Use the paired lexicon to prune low-count rows from one order of an existing
gram snapshot. This example removes four-grams observed exactly once.

```sh
cargo run --release --locked -p si-cli -- corpus prune --order 4 --min-count 2 Data/Engine/main.silex Data/Engine/words.sigram
```

The command reports the number of rows removed and atomically replaces the
gram file in place when rows are removed. It accepts orders `2` through `5`
for word or Han-character snapshots. Counts equal to the threshold are kept.
Keep a copy of the full snapshot if you plan to accumulate counts later.
Subsequent imports start from the counts still present in the snapshot.

#### Convert typed spelling with the Rust engine

`si-cli candidates` reads UTF-8 spelling from standard input, one
composition per line. For example, after building the base dictionary:

```sh
printf '%s\n' nihao iwanttobuild woxiangyaodeploy |
  cargo run --release --locked -p si-cli -- candidates Data/Engine/main.silex
```

Pass `--grams Data/Engine/words.sigram` to use a paired base gram
snapshot and `--user .build/si-data/profile.si-user` to include a local user
model. Both languages are enabled by default. Use `--languages zh-Hans`,
`--languages en` or `--languages none` to select a different set.

Use `--list window` to apply the same Rust final statistical ordering and
candidate shortlist policy used by the app. The default `--list full` retains
the complete conversion results. This selects candidates only; window layout,
paging and session state remain with each platform. The CLI does not load the
app's Personal Learning preferences, personal phrases, punctuation options or
local character reranker.

To inspect full-Pinyin suggestions for missing letters, neighboring-key
substitutions, and adjacent transpositions, pass `--pinyin-correction on`.
Use `--pinyin-correction higher-recall` to lower the confidence margin.
With a paired gram snapshot, pass `--preceding '找。想'` to supply the same
synthetic preceding text for every input line.
The match kind for these suggestions is `correction`. For example,
`nihoa` can suggest `你好` while leaving the literal `nihoa` available.
See the [Pinyin correction evaluation](docs/TESTING.md#pinyin-correction-evaluation)
for a repeatable quality and latency comparison.

Results are TSV rows with language, consumed UTF-8 bytes, match kind,
score in bits, and output text. Backslashes and control characters are
escaped in output text. A blank line ends each result set. Nonempty inputs
have an original-text row with an empty score. The library's
[`CandidateEngine`](crates/si-engine/src/conversion.rs) returns these
candidates as typed values and can be reused across requests.

The decoder handles continuous full Pinyin and English spelling, mixed
paths, explicit Pinyin apostrophes, umlaut aliases, final-word spelling
completion and prefix candidates. The macOS app uses the same Rust
decoder through its native bridge. See [Rust conversion](docs/ARCHITECTURE.md#rust-conversion).

#### Build a local user model

Use a dedicated `.si-user` profile and supply UTF-8 text one sentence per
line. With a registered Main, User and shared App Learning store references
to existing words, independent counts and their own new words. Their
[linked formats](docs/ARCHITECTURE.md#persistent-main-word-ids) require a
compatible Main when reopened. Existing standalone pairs remain readable
and switch on the next successful write. Older releases cannot read the
linked files. Clearing a profile does not require Main.

Keep the [Main registry](Data/Engine/README.md#maintaining-stable-ids) with
the shipped dictionary across updates. Only base vocabulary belongs in
that registry. Keep personal files local and outside Git.

User ingestion automatically adds English words with lowercase lookup keys
and preserves their output casing. For new ASCII letter runs, an exact English
word in the base lexicon takes priority, ignoring ASCII case. Otherwise, a run
that can be fully segmented into Pinyin syllables is skipped, without adding
word counts or joining word grams across it. Unknown runs that are not complete
Pinyin remain eligible. This spelling check uses the pinned `pinyin_pro` reading
data, without abbreviations, completion or typo correction. Existing user entries
are retained and keep their observation behavior.

User ingestion saves a common unquoted ASCII email address such as
`Reader89+work@example.com` as one word and gram token.
A web address supplies its domain and any explicit HTTP(S) scheme as one user
word and one token in word grams.
For example, `https://example.com/Docs?q=KeepCase#Section` supplies
`https://example.com`, and `example.com/Docs` supplies `example.com`.
User info, ports, paths, query strings and fragments are discarded. Isolated
ASCII letters are excluded from new vocabulary and gram observations and
break word adjacency, even if already listed in a lexicon. Existing entries
and counts are retained. Base `corpus ingest` retains its review and placeholder rules.

```sh
cargo run --release --locked -p si-cli -- user ingest .build/si-data/profile.si-user Data/Engine/main.silex batch-001 /path/to/sentences.txt
cargo run --release --locked -p si-cli -- user learn .build/si-data/profile.si-user Data/Engine/main.silex
cargo run --release --locked -p si-cli -- user status .build/si-data/profile.si-user Data/Engine/main.silex
cargo run --release --locked -p si-cli -- user clear .build/si-data/profile.si-user
```

Use `-` instead of a filename to read standard input. Generate an opaque
batch ID for each set of new observations and reuse that ID when retrying the
same batch. A distinct batch ID counts repeated sentences as new observations.

`user learn` uses the `[user]` section of [SI configuration](config/si.conf)
and bigrams from the profile's `user.sigram`. It joins adjacent Han tokens
with full Pinyin readings from `user.silex`. The defaults require five
occurrences, a 30% share in each direction, and lift of at least 2. To set
different thresholds for a profile, select a configuration with `--config`.
Learned compounds enter Pinyin index
`0` immediately and contribute word grams on subsequent imports.

The profile stores derived words, word grams and batch IDs locally.
App submissions and CLI imports discard the source text after processing.
Opening a valid word pair removes obsolete character and recent-sample files.
On Unix the profile directory is owner-only. `user clear` removes its derived
data and batch IDs. The Rust library entry point is
[`UserModelStore`](crates/si-engine/src/resources/user.rs).
See [user model storage](docs/ARCHITECTURE.md#rust-user-model).

#### Generate synthetic chat locally with Pi

Configure Pi's `ollama` provider to use a local Ollama server with
`qwen3.8:27b` installed. The 1,000 suggested scenes are grouped into
50 categories in `TOPICS` in
[`scripts/si-generate-chat-corpus.py`](scripts/si-generate-chat-corpus.py)
and can be filtered with repeatable `--topic` options such as `--topic family`.
The script reads `Data/Chinese/base.csv` in row order and visits each distinct
written form once. To generate three new dialogues, run:

```sh
python3 scripts/si-generate-chat-corpus.py --limit 3
```

Each batch starts a fresh Pi process with thinking enabled at low effort.
The default batch size is five target words. Use `--batch-size 10` to try
ten at a time, or `--batch-size 1` for one word per request. Each word gets
its own scene and style suggestions. Pi can choose a scene that better fits
the word. The script retries missing or invalid batch results individually.
A dialogue must contain the exact target
text in a message before the script appends it to
`corpus/chinese/raw/si/pi/messages.txt`. The file contains only message text,
with one message per line and a blank line between dialogues. On restart, the
script counts complete dialogues to resume at the next word. Omit `--limit`
to process the entire remaining list. Use a different `--output` directory
if the word list changes. Review the synthetic text before preparing it with
[the local SI corpus workflow](corpus/README.md).

#### Import unsegmented paragraphs

`corpus ingest` takes UTF-8 text with one paragraph per nonempty line. It
selects a complete segmentation by smoothed dictionary word frequencies,
so `没有输入法` can resolve to `没有 / 输入法` instead of greedily taking
`没有输`. Consecutive ASCII letters stay together. The same segmenter serves
user ingestion and preceding-field context. User counts provide a bounded
adjustment; previously saved counts and grams are not automatically rebuilt.
Only known words contribute lexical
counts. An unlisted run of at least two ASCII letters breaks the word-gram
sequence and goes to a separate CSV. An isolated ASCII letter contributes `<char>`
to n-grams, and an independent ASCII digit run such as `404` contributes
one `<num>`. The paired lexicon records their IDs as unindexed, zero-count
symbols. For ambiguous Han spellings, `pinyin_pro` reads the matched word
in isolation. The importer counts the existing dictionary entry whose
reading uniquely matches the result. Spaces preserve word adjacency.
Unknown symbols/text and still-unresolved spellings break the n-gram sequence
without creating a sentence boundary. Book-title marks, quotes and brackets
separate lexical matching while preserving word adjacency.

Base `corpus ingest` adds internal `<s>` and `</s>` tokens at the start and
end of each nonempty fragment delimited by `，,。！？!?；;：:…`, a sentence-final
ASCII period or a line ending. A period between ASCII letters/digits stays
inside the text, as in `3.14`, `example.com` and `Node.js`. Book-title marks,
quotes and brackets do not end a fragment: `看过《青蛇》吧？` supplies
`<s> 看过 / 青蛇 / 吧 </s>`, never `<s> 吧 </s>`. These wrappers separate
lexical matching without concatenating text or breaking word adjacency.
Other symbols break gram adjacency without creating a new start/end marker.
Splitting happens before word segmentation, even when a dictionary entry
contains wrappers or delimiters. For example, `我先自己试了一下，没搞定。` supplies two
separate sequences:
`<s> 我先自己试了一下 </s>` and `<s> 没搞定 </s>`, with the text between
markers segmented into words as usual. Spaces preserve adjacency; consecutive
punctuation and line endings do not create empty or duplicate boundaries.
Unknown English, unknown characters and unresolved readings still break
adjacency, but do not create artificial start/end markers beside the skipped
text. Boundary IDs are unindexed, zero-count symbols in the paired lexicon.
They contribute grams through the configured maximum order without adding
ordinary word counts. `user ingest` and pre-tokenized `corpus build`/`add`
do not add these markers. Conversion uses `<s>` for confirmed fragment starts;
`</s>` is not scored at candidate completion. Existing gram rows stay unchanged;
boundary counts require new
imports or a rebuild from the original corpus.

```sh
cargo run --release --locked -p si-cli -- corpus ingest Data/Engine/main.silex Data/Engine/words.sigram /path/to/paragraphs.txt
cargo run --release --locked -p si-cli -- corpus ingest Data/Engine/main.silex Data/Engine/words.sigram /path/to/more-paragraphs.txt
```

Each import updates both specified files in place and creates missing files.
Reuse the same pair for each batch. To continue a previous directory-based
import, pass its existing `words.sigram` path and the matching lexicon.
Grams containing word IDs require their original compatible lexicon.
Seed the lexicon with Chinese readings before ingesting Chinese text you
want counted. Unlisted Chinese text goes to review.

The importer refreshes `words.sigram.english.csv` with the latest batch's
unknown English spellings. The CSV uses `text,reading,weight`, preserving
original capitalization in `text`, using lowercase lookup keys in
`reading`, and storing occurrence counts in `weight`. Keep the rows you
want to add, merge them into your English source CSVs, and build a fresh
lexicon with matching grams. The English entries use lookup index `1`.

The importer refreshes `words.sigram.review.csv` beside `words.sigram`
with unmatched characters and unresolved readings from the latest batch.
It includes occurrence counts, available readings, and the first source
file and line. Fill the final `reading` column with lowercase, toneless
Pinyin, using apostrophes between syllables. For an older review CSV, add
that column after `first_line`. Leave unconfirmed readings blank. Incorporate
reviewed readings into your Pinyin source CSVs, then build a fresh lexicon and
regenerate its word grams. `lexicon build` also accepts the seven-column
review format at index `0`: only completed rows contribute, repeated identities
sum, and no existing snapshot is modified. Old gram files must remain paired
with their original lexicon. A batch with no review items produces only the
header.

Every completed import adds its counts, even if the source was imported
previously. If an import is interrupted while publishing, rerun the same
command to finish publication without recounting the corpus.

Run `./scripts/si-corpus-clear-grams.sh` to delete
`Data/Engine/words.sigram`. The command preserves `main.silex`, the review
CSVs and the lock files. It waits for active writers and requires any pending
ingest publication to finish first. The next ingest starts with empty gram
counts and still adds word counts to `main.silex`.

#### Export and restore a lexicon

Run `./scripts/si-lexicon-export.sh` to export `Data/Engine/main.silex`
to `.build/si-data/main.silex.csv`. The export requires a new destination.

```sh
cargo run --release --locked -p si-cli -- lexicon export Data/Engine/main.silex .build/si-data/main.silex.csv
cargo run --release --locked -p si-cli -- lexicon export --language zh-Hans Data/Engine/main.silex .build/si-data/chinese.silex.csv
cargo run --release --locked -p si-cli -- lexicon restore .build/si-data/main.silex.csv .build/si-data/restored.silex
```

The CSV records each word's `id`, exact text, raw count, primary reading,
index, and any alias keys. Restore uses the explicit IDs even if the rows
have been reordered. Keep one word row per ID and retain the full sequence
of IDs starting at zero. Use new paths for export and restore. A restored
copy can reuse the original word gram file when each ID still refers to
the same text and primary reading.

`--language zh-Hans` selects Pinyin entries and `--language en` selects
English entries by primary reading index. Both use the same snapshot
columns and preserve original IDs and aliases of the selected words.
Use a full export for restoration because filtering can leave gaps in the
word IDs. Continue editing the three-column source CSVs under `Data/` for
fresh `lexicon build` snapshots.

#### Learn Chinese words from a corpus

`lexicon learn` reads the bigram table and joins adjacent Han tokens when
their count, forward share, backward share, and lift meet the thresholds.
With a word model, it can join tokens such as `数据` and `库` to learn
`数据库`. Earlier gram counts keep the segmentation used when they were
recorded. Newly learned words can participate in grams from subsequent
imports. Edit [the `[base]` section of SI configuration](config/si.conf) to
select the Pinyin index and set the four bigram thresholds.

For two-character discovery from a character model, seed the lexicon with
single Han characters and their full Pinyin readings. The `--han` option
accepts ordinary UTF-8 text and counts contiguous characters.

```sh
cargo run --release --locked -p si-cli -- lexicon build .build/si-data/learned.silex 0 /path/to/han-seed.csv
cargo run --release --locked -p si-cli -- corpus build --han .build/si-data/learned.silex .build/si-data/characters.sigram /path/to/corpus.txt
cargo run --release --locked -p si-cli -- --config config/si.conf lexicon learn .build/si-data/learned.silex .build/si-data/characters.sigram
```

The starting configuration requires at least 40,000 occurrences, at
least 4 percent in each direction, and 10 times the expected independent
co-occurrence.
For `重庆`, the forward share uses all bigrams starting with `重` and the
backward share uses all bigrams ending with `庆`. Lift divides the
observed co-occurrence by the expected count from those two marginals.
Set a share or lift threshold to zero to disable that check. Older
configurations can still include the order-3 and order-4 settings.
Corpus commands count through the configured `[base]` maximum order.
For each qualifying candidate, `pinyin_pro` reads the whole word together.
A complete reading is added to the lexicon with the original gram count.

Use `corpus add --han` with each new corpus once, then rerun learning to
add newly qualifying words. Existing words keep their IDs, counts, and readings.

If the reader cannot produce a complete reading, the command puts the
candidate in a numbered review CSV beside the lexicon. The first
export for `learned.silex` is `learned.silex.review-1.csv`. Each row
keeps the original gram count and has an empty `reading` field. Fill the
correct full Pinyin reading using apostrophes between syllables, and remove
any rows you do not want to add. Incorporate the reviewed entries into your
source CSVs and build a fresh dictionary with matching grams. There is no
CSV merge command for an existing snapshot. Already stored readings and word
IDs remain available through full snapshot export/restore.

Later exports use a fresh number so you can keep earlier edits. These
count and share thresholds can still admit common fragments, so corpus
coverage and word quality require separate evaluation.

## SI Input Quality Benchmark

Run `./scripts/input-quality.sh` on macOS with the paired app snapshots to
compare full bilingual conversion, candidate window ranks, simulated selections
and warm latency against the [baseline](eval/quality/baseline.md). Use
`./scripts/input-quality.sh --watch` during engine work for automatic local
comparisons. See the [protocol and report paths](eval/quality/README.md).

## Model training experiments

The [conversion evals](eval/README.md) include 1,020 authored decoder recall
queries and 985 fixed-pool ranking queries, with both paired preceding-text
contrasts and context-free examples. Run `python3 scripts/evaluate_conversion.py check`
to verify the datasets. Recall reports preserve the full returned Rust pool.
Ranking reports score the frozen candidate text with the character LM. The
historical 220-query benchmark remains available for comparison.

The [model workspace](llm/README.md) contains offline Pinyin-to-text
training, small-model training, supplied-candidate scoring and inference
export. The [small reranker's chat preset](llm/reranker_small/README.md#chat-continued-pretraining)
prepares a dialogue-heavy dataset and initializes a new training run from the
existing character LM. The [unused-chat continuation](llm/reranker_small/README.md#continue-from-chat-v2-on-unused-public-chat) excludes v1/v2 documents and conversation groups, then supports staged training from chat-v2 within one pass. The [local SI continuation](llm/reranker_small/README.md#continue-from-chat-v2-on-the-local-si-collection) prepares the selected SI TXT collection and initializes from the chat-v2 checkpoint. A larger reranker is planned.

The independent [corpus workspace](corpus/README.md) prepares pinned public Chinese conversation, web, Wikipedia and technical-documentation text, with per-source licenses, line origins and integrity reports. The complete-text extractor also accepts explicit local SI TXT and dialogue collections, including the eight-format Chinese Chatbot Corpus importer, converts extracted text with OpenCC t2s, and preserves repeated occurrences; its new outputs use `prepared/raw-text-v2`. Chinese Wikipedia acquisition resolves the latest complete official article dump and verifies its official checksum before recording the pin. It also exports explicit character/word readings from the maintained vocabulary. The separate [English conversation collection](corpus/english/README.md) acquires PersonaChat/ConvAI2, BST, Topical-Chat, Taskmaster 1/2/3, ABCD, SGD and English OASST1 messages, preserving dialogue/turn identity, data terms and upstream splits. Raw and prepared data stay local and outside Git. These preparation stages do not label sentence Pinyin, change existing training defaults or integrate a model into SI.

Git retains the application dictionary CSV sources, manifests, preparation/training code, configs, source pins, attribution, authored training CSVs and frozen regression fixtures. Generated databases, downloads, generated corpus tables, prepared datasets, Python environments and training outputs are ignored. See [the data policy](CONTRIBUTING.md#local-corpus-and-model-artifacts) and the corpus/model guides to recreate local artifacts; removing them from tracking preserves local copies and does not rewrite earlier Git history.

[The independent `llm/` framework](llm/README.md) defaults to a randomly initialized 19.7M Pinyin-to-Han encoder-decoder with explicit syllable sequences and optional preceding text. The [100,000-example dataset](llm/pinyin_to_text/data/syllable-csv/README.md) contains 96,000 training, 2,000 validation and 2,000 test rows derived from the maintained Chinese vocabulary. Data preparation checks syllable reconstruction and split separation, then freezes the CSVs and their provenance. Representative conversion quality and production segmentation need separate evaluation.

Each preset script performs one task: run `./llm/pinyin_to_text/scripts/setup.sh` for the environment, `./llm/pinyin_to_text/scripts/data.sh` for CSV preparation, `./llm/pinyin_to_text/scripts/run.sh` for small-model training on MPS, then separately run `validation.sh`, `test.sh`, `infer.sh` or `export.sh` as needed. Shared paths and parameters are in `llm/scripts/defaults.sh`; no stage launches the next one. The scripts use `llm/.venv` without activation and accept explicit argument overrides. Old environment overrides still take precedence; use a fresh terminal before using the new presets. Use `check.sh` and the tiny CPU `smoke.sh` for framework checks. See [the framework guide](llm/README.md) for preset locations and new-run/resume instructions.

A small [contextual smoke fixture](llm/pinyin_to_text/README.md#contextual-pinyin-experiment) exercises the same format and batched decoding.

## Website

The static website supports English and Simplified Chinese, with dedicated Privacy and Terms pages and a scripted input demonstration at the top of the homepage. Play or pause the examples, or select a scene to inspect the candidates at your own pace. The demo starts paused for reduced motion.

The site explains offline typing, optional local learning and manual update checks. The download section offers separate Apple Silicon (arm64) and Intel (x86_64) images from the published R2 channels, each with its matching checksum and source archive. Each page opening fetches the latest versions directly from those channels; a saved release remains available without JavaScript or when the check fails. Build it with `node scripts/build-website.mjs`; see [website development and GitHub Pages deployment](docs/WEBSITE.md) for preview, localization, download updates, and custom-domain setup.

## Quick commands

Type exactly `uuid`, `date`, `time` or `pwd`. When the command is enabled, its spelling
appears first and starts highlighted. Press Tab to preview a generated value on
a second row. Press Tab again or click that value to insert it without an automatic
space. `time` shows local time in 24-hour format (`HH:mm:ss`, for example
`14:05:09`). Insertion keeps the time shown in the preview. `date` uses the
configured local date format. `pwd` generates a local random password (20 characters
by default). Confirming it with Tab or a click inserts the password. If a
master-password vault is selected, SI also adds one encrypted note to
[Secure Notes](#secure-notes-preview). Its title uses the receiving
app name, for example `Safari application saved password`. The body contains
only the inserted password. Previewing or cancelling saves nothing.
Escape closes the preview and keeps
the spelling editable. Return still commits the original spelling. Other edits
close the preview. Settings → Quick Commands provides overall/per-command
switches, three date formats and a password length of 8–64. Password options select
mixed/lowercase/uppercase letters and independently include digits and special
symbols (`!@#$%^&*_-+=`). The first character is always a letter, and every enabled
character type appears at least once. Existing saved lengths and command settings
are preserved when these options are added. If you highlight a different candidate,
Tab edits that candidate when possible and otherwise keeps the candidate window open.
During word editing, Tab moves to the next word. Shift-Tab
only navigates words backwards and never confirms a command. Holding Tab cannot
confirm or regenerate the preview. Disabled or nonmatching commands fall back to
word editing. A visible candidate window keeps Tab inside SI even when neither
feature can act. Generated values do not create candidate-confirmation learning
records. Host behavior remains unverified.

## Contributing

Read [CONTRIBUTING.md](CONTRIBUTING.md) and the [architecture](docs/ARCHITECTURE.md). Keep code, source localization keys, documentation, issue reports, and pull requests in English. App translations, language data and user input retain their original scripts.

See the [roadmap](docs/ROADMAP.md) for planned work and [manual verification](docs/TESTING.md) for host-app checks. Run core tests and macOS builds locally; GitHub Actions retains only the website workflow.

Use `./scripts/benchmark.sh` for synthetic candidate-generation timings.
It covers Chinese, English, mixed spelling, saved preferences, personal
phrases and synchronous/deferred editing. [Candidate ranking](docs/UNIFIED_RANKING.md) · [Verification status](docs/VERIFICATION.md)

`./scripts/benchmark.sh --edits` runs only the synchronous/deferred edit cases.
For production-resource typing/edit traces, including cached/fresh full-evidence
parity before timing, run:

```sh
cargo run --release --locked -p si-benchmark -- conversion Data/Engine/main.silex Data/Engine/words.sigram 30 Data/RerankerLarge
```

The report separates whole-trace and per-edit P50/P95/P99, includes cache reuse
and retained-memory counters, and uses only synthetic spelling and context.
These in-process timings exclude host IPC and AppKit rendering.
The default synthetic context ends at a sentence boundary. Append `fragment`
after the model directory to exercise mid-sentence scoring, or use `off fragment`
in place of `Data/RerankerLarge fragment` to isolate statistical conversion.
See [Intel benchmark instructions](docs/TESTING.md#incremental-conversion-and-background-candidate-delivery).

## License

SI is licensed under [GPLv3](LICENSE). Dictionary data retains its own terms.
See the [wordfreq English frequency notice](mac/SI/Resources/RankingNotices.txt).

## Secure Notes preview

With SI selected, choose **Open Secure Notes** from the input menu. The
standalone window opens on **New Note**. There is no separate menu bar icon
or Settings page. The editor and drop area share the available height equally.
Use the gear button to open **Note Settings** after device authentication.
Choose **Set Up Vault**, select a destination folder and confirm a master
password of at least 12 characters. Setup moves existing local notes and
attachments into `Secure Notes.sivault`. With no existing archive, the first
manual Save opens setup. Return to the draft and save it after setup.
Before setup, `pwd` inserts passwords without saving them. Setup does not
recover or save earlier passwords.

Enter an optional title and type or paste multiline text in the upper half.
Drag text, images or files to the lower half, or use **Choose Files…** (Command-O). Review the attachment
list in the drop area before saving. Use **Save**
(Command-S) to encrypt a copy and clear the draft. Originals stay in place.
Once configured, adding notes requires no separate authentication.

Use **Choose Folder…** in Note Settings to move the active vault. SI checks
the new copy, switches to it and removes the original. An existing destination
is never overwritten. To use another Mac, copy the entire `.sivault` package
while idle, choose **Open Vault…** on the other Mac and enter the master
password. Opening another vault switches between independent collections.
SI stores a local key in Keychain. It provides no server, sync or merge.
Use a single writer and keep an independent backup. Cloud or network folders
may be copied or synchronized by the chosen storage provider.

The draft stays visible when switching apps so you can collect text or drag
files into the window. **Clear** or closing the window discards unsaved input.
**View Notes** uses device owner authentication. Its menu also offers
**Use Master Password…** for a configured vault. After authentication,
you can browse saved notes, copy text, export attachments and permanently
delete entries. A title appears in the list and above the note body. Untitled
notes keep their first-line preview. **Copy** puts only the plaintext body
on the system clipboard. Export creates an unencrypted SI-UUID folder inside the directory you choose. **Back to New
Note**, Escape, minimizing or switching away hides saved notes. Viewing them
again requires authentication.

SI accepts multiple regular files together. Folders, links, special files and
duplicate names reject the whole drop. Files stream in 1 MiB chunks. Save and
Export show progress and support cancellation. Available disk space determines
attachment capacity. The list reports encrypted attachment usage. Titles, text and the
file index still share an 8 MiB encoded limit. Existing folder attachments
remain exportable. Use synthetic data during evaluation. A legacy archive
still needs its original login Keychain until migrated. Losing both the vault
password and the local key makes a vault unreadable. Changing a password
does not revoke older copies or keys already stored on other Macs.

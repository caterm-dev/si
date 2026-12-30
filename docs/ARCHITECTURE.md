# Architecture

## Product contract

SI exposes one macOS input source with Simplified Chinese and English always enabled together. Settings and the input menu contain no input-language switches or active-language mode. Matching Chinese, English and mixed candidates coexist; ambiguity is a choice for the user rather than a reason to switch modes. Literal input is always offered. Engine/library language filters remain available for fixtures and offline tools.

## iOS keyboard

SIKeyboard declares `NSExtensionAttributes.PrimaryLanguage` as `zh-Hans` in
its extension Info.plist. This metadata identifies Simplified Chinese in
the system keyboard list and globe menu, independently of the interface
locale and the shared Chinese/English conversion configuration.

The macOS target compiles `shared/Core` directly, preserving the existing
module and visibility. Both iOS targets link the local Swift package's
`SICore` product built from those same sources. All three targets use
`shared/Bridge/include` and the same Rust static library source. The build
script selects the target by SDK and architecture. Each iOS bundle carries
its own validated SIEngine resources. Only macOS SwiftPM fixtures use the
test resource environment variable.

Both iOS targets open their immutable v4 runtime index off the main actor.
A missing, stale or incompatible index leaves the extension on its existing
dictionary-unavailable path, preserving literal submission without expanding
the two editable snapshots. Only SIInput may retry that expansion on iOS.
A keyboard memory warning detaches the session's transient preparation,
search and preceding-text caches. Outstanding requests retain their own
references. The loaded decoder drops idle prefix and gram caches with
nonblocking locks. The mapped resources, spelling, caret, pending requests,
candidate revision, personal data and learning settings stay intact.

The iOS targets share `KeyboardView`, `CandidateBar` and a view-local
`KeyboardSession`. The session owns the spelling and caret until confirmation.
The adapter schedules cancellable requests off the main actor, queues
confirmation keys behind unresolved work and rejects stale taps, results
and document identifiers. Prefix confirmation keeps the remaining source
editable. The app writes practice output to transient SwiftUI state.
The extension sends the raw spelling and UTF-16 caret to
`UITextDocumentProxy.setMarkedText` on edits in nonsecure fields. Candidate
updates alone do not write to the field. UIKit insertion replaces the
marked range. After a prefix, SI marks only the remainder. Deleting the
last letter or cancelling explicitly clears the mark. Host resets discard
local state without editing a potentially different selection. SI captures
context for ranking and smart spacing before marking each new spelling
or remainder, so the typed letters cannot affect their own spacing.
The globe action belongs to UIKit.
The extension pins the candidate strip to the input view's top edge while
keeping the keyboard's sides and bottom within the safe area.

The proxy can temporarily return a nil document identifier during keyboard
attachment or dismissal. SIKeyboard reads it through a nullable Objective-C
accessor before Swift converts it to UUID. A missing identifier never
matches a session. Appearance, settings load, text and selection callbacks
recheck the binding. Losing or changing it resets composition and suggestions.
Learning updates can finish before presentation and are applied once a
document is available.

When composition is empty, the strip offers fixed quick replies or up to
12 next-word suggestions. These actions stay separate from conversion
candidates. Swift requests suggestions off the main actor and checks the
document, revision and preceding text before display and again on tap.
Rust segments the last fragment of up to 256 preceding Unicode scalars.
It combines bundled word grams for up to four prior words with dictionary
completions of a trailing Han sequence. Only the missing suffix is offered.
A small set of conversational openings such as 我 and I gives priority to
common continuations present in the dictionary. Taps apply the ordinary
smart spacing preference and refresh suggestions from the updated field.

The strip and grid style all conversion candidates alike. Space still
confirms the first result. The collapsed strip reserves a fixed trailing
expansion button. A single `UICollectionView` reuses candidate buttons in
both layouts. `CandidateLayout` keeps the full list's geometry, using the
minimum cell size for individual ideographs and measuring longer titles.
Only requested cells bind a button to the original session index, revision
and accessibility label. A drag cancels button tracking, and reuse clears
the old action.
Caret and status changes preserve the current buttons. During ordinary edits
the strip and grid keep the last completed buttons without touch or VoiceOver
actions. The pending literal stays out of the list. The latest completed
request refreshes the list and restores interaction. Prefix confirmation
clears the old list before converting the remainder. A new spelling resets
the scroll position when its results arrive, as does switching layouts.
Practice underlines the spelling at the insertion point in the committed
text. It uses whole-candidate boundaries for display
spacing without modifying the buffer. A whole spelling correction can supply
these display boundaries even though it requires explicit selection.
During conversion, `KeyboardSpelling`
keeps the previous display boundaries and shifts those after an edit by
the change in source character count. Fresh results replace the boundaries.
The expanded grid fills the keyboard
and lays out candidates in order across one or more cells. The collapse
chevron and any required globe key stay outside the scrolling area.
Holding Space cancels the button tap, hides character keys and starts
continuous caret movement across the keyboard until release or cancellation.
The recognizer belongs to the keyboard view and starts only on Space.
The key shows arrows during the drag and never displays the spelling.
Same-document selection notifications during a drag do not reset the keyboard.
Document changes and dismissal still cancel it. Vertical steps use the available
before/after text to move between newline-delimited lines. The proxy has no
visual line geometry, so automatic wrapping cannot be followed.
Each step moves within the marked spelling when one exists. Otherwise
the extension moves the document caret through the validated proxy and
practice shifts characters across its insertion point. VoiceOver actions
allow single steps and cancellation of a spelling.
The host return key type determines the action icon.

The shared `EmojiPanel` uses a horizontal collection view with reusable
cells. Emoji layout hides and skips the ordinary character-key rows, since
the emoji page has no letter, number or symbol rows. On first open,
`EmojiCatalog` reads the [bundled data](../iOS/EMOJI.md)
and checks complete sequences with Core Text off the main actor. The
keyboard initially displays a built-in selection. The extension keeps
bounded [frequent choices](PRIVACY.md#ios-keyboard) in its own preferences
and serializes saves. The visible grid stays stable during repeated taps.
Panel selections retain their emoji identity through deferred confirmation
so even letter-like symbols insert literally. The Pinyin lexicon and
candidate ranking are independent of the panel.

Letter, number and symbol keys share one noninteractive `KeyPreview` per
keyboard. On touch down, the key highlights and the preview shows its title.
The preview moves inward at the edges while its tip stays over the key.
Reduce Motion skips the lift animation. Both the highlight and preview stay
visible for 80 ms after a successful tap. The next press replaces them
immediately. Automatic return from punctuation to letters clears the preview.
Cancellation, leaving the key, expansion and keyboard reset
clear the preview. Input still occurs on touch up inside the key.

Delete is an ordinary `UIButton` using the same highlighted-state styling as
the other function keys. An attached `UILongPressGestureRecognizer` recognizes
a hold after 420 ms without cancelling or delaying button touches. It does not
control highlighting. Recognition deletes once and starts an 85 ms asynchronous
repeat loop; there is no application-owned long-press detection timer. Moving
outside the key stops repeat; reentering resumes an already recognized hold.
Release, cancellation, reset, expansion and window detachment stop repeat.
A repeated hold does not add another deletion on release, regardless of button
and gesture callback order. Cancellation clears that suppression so later
accessibility activation can delete normally.

One `PunctuationKey` sits after the mode key and before the optional globe
and Space on the letter, number and symbol pages. The emoji button sits
between Space and Return. Punctuation uses button tracking to select comma on tap or period
after an upward movement of at least 18 points or a slide outside the key
in any direction, committing only on release. There is no upper drag bound.
The preview follows the selected mark. System cancellation, hiding the key,
reset or detachment clears the pending choice.
The main keyboard always shows and submits Chinese `，` and `。`. On the
number and symbol pages, the emoji button becomes a symbol-language button.
One view-local `KeyboardSymbols` value selects both pages' rows and their
comma/period glyphs. Rows contain key strings rather than individual characters,
so the number page's second-row `...` is one key that submits all three ASCII
periods in one action. Both symbol languages include it. The view allocates enough
buttons for the largest page row and hides spare buttons on shorter rows.
Returning to letters restores Chinese punctuation and
the emoji button without changing that symbol choice. It does not change
conversion languages, candidate requests or saved settings. Changing glyphs
cancels any in-flight punctuation gesture and hides an obsolete key preview.
Both punctuation actions send their displayed glyphs through
`KeyboardSession.type`. After submitting punctuation from either the number or
symbol page, `KeyboardView` returns to unshifted letters, including for the
comma/period key and its accessibility actions. The view uses Swift's Unicode
`Character.isPunctuation` classification; digits and other symbols keep their
page. The view retains its symbol-language choice and leaves deferred
confirmation in the session. The session uses fixed candidate-confirming boundaries
without punctuation replacement, preserving deferred confirmation and
English/code, prefix and correction safeguards. Standalone marks insert directly;
punctuation candidates remain disabled. VoiceOver activation enters the displayed
comma and its custom action enters the displayed period. The language button
announces its action and current Chinese/English symbol value.
`KeyboardProfile` no longer stores punctuation behavior, styles or candidates;
unknown legacy punctuation fields are ignored on read and omitted on save.

SIInput opens directly to settings. Both the home screen and the sheet
in **Try keyboard** bind to the same `KeyboardSettings` instance. The practice
and Layout Lab screens create the app's `KeyboardView`. Appearance previews use
sample text and key shapes. The keyboard's Learning panel owns its navigation
to data management and keeps both learning stores private to the extension.

`KeyboardLayout` defines the Standard and experimental Grouped letter rows for
Settings, practice, Layout Lab and SIKeyboard. `KeyboardProfile.keyboardLayoutID`
is optional in the existing App Group snapshot; missing/unknown values select
Standard. The extension reads the saved layout on appearance. `KeyboardSession`
pins the layout used at composition start, deferring a later preference change
until that composition ends or resets. Shift changes case, never input language.

`KeyboardView` reuses its existing UIKit key buttons for both layouts. Grouped
rows are `QW ER TY UI OP`, `AS DF G HJ KL` and `ZX CVB NM`. Decorative
`GroupedKeyCaps` are noninteractive and hidden from accessibility; each group
remains one button. Widths follow letter count, with G half a two-letter key and
ZX/CVB/NM in a 2:3:2 ratio between the existing Shift/Delete buttons. The normal
bottom row, symbol pages, globe, emoji and candidate expansion are shared.
Standard QWERTY uses a 280-point portrait surface (208 in landscape), 2-point
side margins and key-face insets of 1.5 points horizontally and 3 vertically.
Its nine-letter second row spans the available width, and its seven-letter
third row spans the interval between Shift and Delete. Both button frames and
visible faces grow; its letter titles use 28-point type and the ordinary letter
order stays the same. Grouped retains
its 264-point portrait height and previous spacing. App previews and the keyboard
controller choose height using the selected layout.
A group's context menu submits an exact letter. Menu revisions reject actions
from a previous reset, layout/page or case configuration.

`GroupedKeyboardSession` owns the per-client ambiguous composition. Each unit is
an explicit letter group or an exact grapheme, with a unit-based editing caret.
Exact runs re-form graphemes when scalars join after insertion or deletion.
Marked text displays unresolved units as `[qw]` instead of inventing source
letters; Return and the explicit literal candidate preserve these bytes. The
adapter maps the displayed caret to UTF-16 for host marked text. A fresh request
cancels its predecessor, and request identity plus the current document check
reject late results. Candidate revisions reject obsolete taps. A pending Space
or confirming punctuation queues subsequent input until the matching result is
ready. Host resets cancel the request without editing the new field.

Swift passes one 26-bit letter mask per source key plus a 64-bit capitalization
mask to the isolated Rust grouped-query API. The optional prefix mode returns
consumed key counts; Swift maps them back to exact displayed group boundaries.
Rust traverses existing dictionary ranges and a bounded lexical lattice with
shared unigram/word-gram scoring and deterministic ties. Whole results precede
prefixes, whose consumed lengths decrease before scores are compared. Prefix
scores use only their consumed input. English output honors source case bits.
Both languages participate in the same ranking; no language positions are
reserved. Swift applies the existing Rust candidate-window shortlist and appends
no labels to committed text. Prefix commits mark only the exact remaining groups.

Grouped search retains 64 states per position, up to 32 whole interpretations
and 24 prefixes (eight retained alternatives per source span before the prefix
limit), at most 64 source keys, 4,096 dictionary nodes and 256 lexical edges per
language/start, 32 homophones per spelling and 4,096 output bytes. It can miss
paths under these bounds. It has no completion, initials, correction, user model,
host ranking context or neural reranking. Personal phrases and Personal Learning
preferences are currently used only by Standard conversion. Grouped confirmations
do not call the Personal Learning recorder; raw grouped/unknown submissions use
the existing per-document Sentence Learning exclusion before insertion.
Idle suggestions, ordinary Return learning and privacy checks retain their
existing independent controls. No consent changes with the layout.

The C result owns borrowed UTF-8 text/spelling buffers; Swift copies them before
freeing it. The work handle permits concurrent cancellation and remains live
through the query. Consumed offsets are source key counts, not bytes or UTF-16.
Conversion stays off the main actor. The ordinary conversion ABI is unchanged.

Layout Lab and Try keyboard both embed the same `KeyboardView` via `DemoKeyboard`.
The lab's layout selector writes the same settings snapshot as the main app.
The former separate SwiftUI geometry keyboard and Thumb wings layout are removed.
`KeyboardLayoutTrial` starts a monotonic clock on the first letter-key action and
counts actions rather than saving a key-event history. Finish compares committed
practice text against the supplied target sentence using character edit distance;
marked but uncommitted text is excluded. The timing includes correction and
selection before Finish. Results are transient, reset for a new sample and lost
on leaving the page. Leaving the active app cancels unfinished timing. The target
never enters decoding. These measurements do not establish a speed improvement
or real-host compatibility.

SIInput owns the App Group settings snapshot. SIKeyboard reads it on
appearance with Full Access off. Settings and the extension's private
Personal Learning archive use separate actors and revision-ordered writes.
The keyboard has no macOS AX, App Learning or vault integration.

The optional key-haptics identifier in the shared profile defaults to Off
for absent or unknown values. `KeyboardView` retains one view-attached UIKit
impact feedback generator for Light, Medium or Strong feedback and removes
the old interaction when the setting changes. Successful key actions,
repeated Delete steps, candidate taps and emoji insertion trigger feedback;
cancelled touches, scrolling and asynchronous conversion do not.
Changing feedback alone leaves the session's spelling, caret and pending
requests intact. Physical feedback depends on device and system support.
The settings row renders its title separately from the menu Picker so it
remains visible outside a Form. `RequestsOpenAccess` enables the optional
system authorization for extension haptics. The controller supplies a live
`hasFullAccess` check to the shared view; practice permits feedback without
that keyboard permission. Full Access does not change learning consent,
conversion or storage paths and adds no network operation.
Turning vibration from Off to an enabled level presents an access guide in
SIInput, with a user-initiated `UIApplication.openSettingsURLString` action
and manual fallback instructions if opening fails. The settings row keeps
that action available while enabled. The containing app does not instantiate
a dummy input controller or infer permission from shared-container access.
Only the real extension checks `hasFullAccess` before feedback. Missing
permission silently skips vibration; authorization guidance stays in SIInput
settings without occupying the candidate strip or changing learning consent.

Only SIKeyboard connects the idle Return callback to Sentence Learning.
The controller checks the active proxy, field type and selection before
and after reading available text before the caret. The current line ends
at the caret and is limited to the last 2,048 UTF-16 units at character
boundaries. Deferred Returns run after earlier confirmations. A Return
that submits spelling never invokes the callback.

`KeyboardSentenceLearning` defaults on and keeps at most 32 queued
observations alongside one in-flight batch of up to 128 KiB. The shared
`SentenceLearningStore` actor ingests against the mapped base and loads an
immutable Rust decoder without enumerating its entire vocabulary in Swift.
The data-management panel reads distinct user word and two-to-five-word
sequence totals directly from that immutable snapshot through the bridge,
without copying vocabulary into Swift. Totals refresh after saved updates,
remain visible while learning is disabled, and become zero after clear.
Loading or failed reads never display a fabricated zero.
The keyboard takes the current model at composition start and releases it
when the spelling ends. An update cannot reorder an active composition.
Disabling or clearing drops queued text and invalidates outstanding results.
Clear waits for the current write before erasing both snapshots. Errors
pause collection. A failed batch is discarded and retry reloads the saved
profile. See [iOS privacy](PRIVACY.md#ios-keyboard).

The optional display language identifier in `keyboard-v1.json` selects
English or Simplified Chinese. Missing and unknown identifiers use the
bundle’s preferred localization. Both targets package the same localized
strings from `iOS/SIInput/Shared`. SwiftUI uses the selected locale and
UIKit resolves labels from the corresponding bundle. A language-only
change updates presentation without reconfiguring the input session.

## Data flow

The app links the Rust conversion engine through a C ABI. Swift owns the
client-local input session, consent and application preferences, marked
text, candidate window and commit handling. The bridge validates original
UTF-8 spans and converts them to Swift character positions. The host adapter
uses UTF-16 offsets for AppKit ranges.

```text
Host key event → SIInputController → client-local InputSession
  → immutable CandidateRequest → client-local cancellable background conversion
  → Rust decoder → ranked lexical candidates and source evidence
  → consented preference lookup → Rust final merge and presentation policy
  → revision-checked CandidateResult → AppKit candidate window or commit
```

Xcode copies `Data/Engine/main.silex` and `Data/Engine/words.sigram`
into the app's `Contents/Resources/SIEngine/` directory. The build validates
the pair before packaging. Candidate source spans are relative to the current composition.

## Rust conversion

`CandidateEngine` borrows a base resource pair and optional independent user/app
pairs. The macOS bridge retains one base engine, including its lookup/correction
index, incoming gram counts, word totals and written-text segmentation table.
`user_snapshot` builds a sparse user overlay over that base; `app_snapshot` adds
an independent app overlay over the current base/user view. Updating user evidence
replaces the user layer and removes any previous app attachment. Replacing an app
keeps the current user layer and replaces only the app layer. Switching eligible hosts reuses the same app layer. Neither operation
retains earlier versions of its replaced layer or rescans/rebuilds the base index.
The bridge retains the exact immutable resource allocations borrowed by every
shared table, so derived handles remain valid after source handles close.
`base_text_index` also shares that base-only segmentation table with background
Sentence Learning and App Learning ingestion. Those workers prepare only the
current user/app written-form overlay. Existing offline lexicon-only ingestion
APIs remain available; they construct their own temporary index. App learning
handles retain both the shared index and its backing base resource owner.
Lookup index 0 is full Pinyin and index 1 is English. Primary lookup index,
reading and exact output bytes pair identities across resources; every gram
lookup uses IDs from its own lexicon. Independent library calls to `new` still
construct independent base engines; callers reuse `user_snapshot`/`app_snapshot`
when replacing evidence over an existing base.

Each lookup overlay contains its own entries plus complete inherited homophone
and alias groups for affected spellings. Three sorted ranges are merged during
lookup; the highest overlay replaces an affected group as a whole. Correction,
completion and abbreviation limits therefore apply jointly in the same order as
the eager combined index. Lookups stream consecutive rows from a layer until
the next competing spelling. Only the highest layer contributes rows for a
shared spelling. Correction suffix reachability stops at the first qualifying
row, including the existing spelling and separator checks.
Global-user and app written-text overlays share one
base segmentation table, with separate changed forms, totals and normalization.
Long-lived lookup/segmentation vectors are trimmed after construction.

The base lookup retains 16-byte records containing normalized-spelling spans,
word IDs and optional reading references. Normalized spelling bytes live in one
pool per language; adjacent equal spellings reuse their span. Text, primary
readings, language and counts are resolved from the borrowed lexicon when a
match is emitted. Root abbreviations use the same compact references rather
than duplicating whole lexical records. Sparse overlays/personal rows retain
their own metadata tables to preserve separate base/user/app IDs and exact
personal-phrase behavior. Query range/cache identities still refer to immutable
row positions. The internal unchecked UTF-8 borrow for a primary reading is
restricted to bytes compared with a valid string during row construction;
borrowing the immutable lexicon keeps that proof valid for the table lifetime.

The written-text index retains 24-byte records: one dictionary identity with a
small ambiguity/source tag, and the existing f64 score/mass. It borrows output
text through `Lexicon::text`, without retaining the larger public `SegmentKind`
URL payload or duplicate string references. Construction streams the existing
text-order index and sorts only readings of one written form, preserving the
previous floating-point sum and tie order. It does not build full-dictionary
intermediate rows. Base lookup also builds directly into compact records,
normalizing a shared lookup key once for its postings rather than allocating a
normalized string per word. These construction changes reduce retained empty
startup heap pages as well as live allocations.

An `InputSession` retains its model snapshot while composing. After focus loss
or a direct-input transition, the controller releases an empty session's model
and preceding-text cache through `releaseInactiveResources`. Active compositions
are guarded against release. Ordinary `reset` keeps its existing reusable-session
semantics; the controller supplies the current model before resumed input. This
also releases old app snapshots' indirect references to prior user layers.

Each immutable resource layer owns bounded, in-memory lookup and gram-context caches.
Exact lookup, suffix reachability and correction traversal share dictionary
transition ranges keyed by the parent row range, depth and next byte. Tiny
ranges are searched directly; larger ranges use up to 8,192 direct-mapped
entries per language. Full key equality guards cache collisions. Separators,
source spans, completion eligibility and correction budgets are still checked
for the current input. No completed candidates or client composition buffers
are retained in these caches.

Scoring leases the existing prepared gram-context maps across requests,
including their continuation totals, with at most 8,192 entries per corpus.
The keys are lexicon word IDs; the cached values refer only to the immutable
gram snapshot. Numeric identity hashing avoids repeated general-purpose
hashing in the scoring loop; every map hit still checks the complete ID key.
Candidate/output equality and ordering are unchanged. Concurrent conversions use local computation if a cache is
busy and never wait for another conversion. Base caches are shared across user
versions, and an app view shares its current user caches. A replacement user/app
layer starts with empty caches for that corpus, so resource reloads and deletion
cannot reuse old user/app evidence. Preferences, preceding-text adjustments and candidate selection
are evaluated for the current request. Nothing is persisted or logged.
Each native client also owns a bounded transient conversion cache and one
cancellation handle per immutable request. Request-local matching shares exact
dictionary edges and suffix reachability between sentence-opening preparation,
verbatim-span classification and search. Correction probes are reused only for
identical effective probe/terminal budgets; each traversal is charged its original
work, preserving enumeration and cutoff behavior. Completion continuation bounds
are shared while a source frontier remains unchanged.

Across edits, the client cache reserves 3 MiB for conservatively accounted
ordinary source frontiers and 1 MiB for stable exact lexical spans and complete
sentence-opening column effects. Engine/config identity, field histories, enabled
languages, preview/correction mode, personal phrases, exact preference score bits,
source units and sentence-opening maxima guard reuse. Changes to English word
endpoints or mixed/verbatim eligibility invalidate affected frontiers. New
destinations are rebuilt in the original insertion order; current corrections
are reconstructed against current budgets and thresholds. Before opening
preparation, exact nonterminal lexical matches can be restored through checked
opaque immutable-row identities. Original source-unit and normalized-spelling
comparison guards the stable span; aliases, separators and changed graphemes
invalidate affected units. Current terminal completions and corrections are
still enumerated. Completed opening columns replay only when ordered incoming
states and lexical edges match exactly, and neither work nor state cutoff can
be reached during replay; original transition counts are charged. Otherwise the
column runs normally. Early snapshots are bypassed below eight normalized
source units and for uppercase input, where measured maintenance cost exceeded
reuse; ordinary-frontier reuse is independent of this gate. Cached paths own text,
source evidence and numeric histories and never borrow resource allocations.
Resource replacement cannot reuse old numeric IDs. Cancellation, reset, idle
release and loss of candidate presentation release the client's cache; no input
or candidate cache is persisted.

Completion expansion groups equal language-model histories within each source
frontier and evaluates an exact word/history score once per group and edge.
Scores are reused through bounded dense arrays, while path admission keeps its
original edge/path order. Each completion batch uses a fixed admission cutoff,
so the engine skips edges below it in traversal order and retains ties. Numeric
word IDs and history keys use the same integer hash as prepared gram contexts.
Ordinary completion masks remain usable independently
of corrected lanes. Token bonuses use conservative bounds; personalized paths
with whole-span preferences stay unpruned because even a losing path can update
a correction floor. Corrected completions have a separate mask using the current
correction beam and confidence floor, with outward rounding and preserved ties.
A corrected extension first keeps the cheap probability-one/edit-cost gate,
then lazily applies a tighter lexical/gram bound. The latter is prepared per
source frontier and separately for ordinary Chinese histories taking an edited
edge versus already-corrected histories taking a normal edge. The existing
scoring bound includes base, user and app counts; actual score arithmetic and
insertion order are unchanged. Probe order/budgets, edit costs, confidence policy,
beam widths, ranking and output/confirmation evidence remain unchanged. Correction
probe reuse stays request-local; no prior correction admission decision is kept
across edits.

The native candidate worker has one active job and one replaceable pending job.
New edits cancel obsolete work cooperatively. Conditional and sentence-start
inference check cancellation between Transformer blocks and before each output
projection batch. An in-flight block or projection can finish. Interrupted pools
return no partial scores and do not populate the sentence-start cache.
Normal typing updates marked text
without waiting for complete conversion. While waiting, an already visible
candidate card retains its published rows and frame, with candidate
and expansion buttons disabled. Current results replace the rows in place;
pending input does not hide and re-show the window. A new or hidden card waits
for publishable results before showing. Pending cards reject deferred positioning
and mouse/accessibility actions; focus changes and empty composition still hide
them. Literal Return, cancellation and
shortcuts do not wait. Explicit candidate actions may resolve a still-pending
request synchronously so fast Space/number/navigation actions retain their normal
semantics. Delivery revalidates request, client, presentation and Settings before
applying results. Existing preview APIs remain available to library callers.

Input normalization maps spelling to UTF-8 grapheme boundaries in the
original input. The
[`unicode-segmentation` 1.13.3 crate](https://github.com/unicode-rs/unicode-segmentation)
implements UAX #29 and is distributed under MIT or Apache-2.0. Pinyin
apostrophes constrain syllable cuts and belong to the preceding syllable
for prefix consumption. Umlaut aliases share a spelling but consume their
own bytes. Dictionary lookup accepts `lue/lve` and `nue/nve` through
alternate existing row ranges, validating aliases against dictionary syllable
boundaries. It does not rewrite input or expand dictionary keys; separate
`lu/lv` and `nu/nv` prefixes keep their own matches and scores. Alias matches
have no spelling-correction cost and preserve exact source spans, including
separators and multi-byte umlauts. English uses case-insensitive lookup with
typed capitalization applied to output. Constructed paths join Chinese words directly and
insert a space at English word boundaries. Bilingual paths can preserve a
bounded unrecognized span next to a known Chinese word. Those paths and
paths containing a personal phrase preserve their token bytes without
adding spaces and are excluded from learning. An exact literal is available
for every nonempty input.

The engine can join lexical paths across these ASCII symbols during composition.

```text
. - _ / \ @ # $ % ^ & * + = ~ ` | < > { }
```

A connector consumes one original grapheme, retains its bytes and the current
language mask, and resets gram history. It contributes no lexical score or
token. Normal word spacing resumes inside the next component. These paths
use the bounded private beam and carry verbatim metadata, excluding field
adjustments, confirmation evidence, learning and neural reranking. English
surfaces that would add untyped symbols are skipped at joins, so the dictionary
entry `C++` keyed by `c` cannot duplicate the typed plus signs. Direct dictionary
lookup still runs across dots and hyphens. English contractions can cross an
apostrophe only when their dictionary surface matches the exact source span
ignoring ASCII case. Pinyin boundaries retain their original byte offsets.

Within the search limit, English-enabled requests also offer one verbatim
identifier for ASCII alphanumeric runs joined or decorated by these symbols.
Apostrophes within a run are allowed but do not trigger this alternative.
A direct English surface match keeps its dictionary score. Otherwise the
identifier uses the verbatim cost of 24 bits plus four per alphanumeric
component. It competes by score with lexical derivations, independently of
the mandatory last literal. Symbol-only input does not create an identifier.

Conversion uses a word lattice with 24 paths per intermediate position,
language combination and ordinary scoring lane by default. The full search
retains up to 48 paths per ordinary beam at the true end of input. These
paths never expand further. A truncated search uses the intermediate width.
Terminal completion pruning and final insertion use the same capacity.
Preview keeps six paths at every position and correction has its own budget.
An older supplied search section without `full_search_terminal_width` uses
its explicit full width for both stages. All widths accept 1 through 64 paths.
Completion-pruning
masks use 64-bit integers and explicitly handle a full 64-path beam.
The base lane preserves dictionary
paths when user evidence is enabled. A bounded lane keeps personal and
verbatim paths available with their learning exclusions. Exact direct dictionary matches
bypass the beam. Constructed paths are bounded to the first 128 normalized
units and 4,096 output bytes. Final completions default to eight missing
spelling units and 32 direct completions per language; these limits are configurable
within 0..32 and 1..128 respectively. Composed
prefixes retain up to two distinct outputs per language combination and span.

The separate offline `CandidatePoolInspector` leaves these beams unchanged.
It enumerates a longer k-best over the exact full-spelling base lexical graph,
then forms a union with every original native whole candidate. Only subsequent
scoring-pool selection applies structural grouping or word-count quotas. Its
A* suffix bounds use the same unigram/gram scoring and retain distinct lexical
histories. Resource and work limits explicitly mark incomplete enumerations;
only completed searches certify the requested k-best. The original literal,
prefixes and native candidates remain available independently. This inspector
is not used by the macOS app. See [pool inspection and bounds](ranking-architecture.md#offline-k-best-and-scoring-pool-inspection).

Each dictionary edge adds a unigram log probability plus any base gram reward in bits
and pays any spelling cost. A unigram uses its raw count divided by the sum
of all counts in its lexicon. Base and user lexicons use their own totals,
each shared across languages. Zero probabilities receive a finite floor
when converted to log scores so known zero-count words remain selectable.
Each gram uses its count divided by the total for the same history, including
continuations in every language. Base scoring checks the last two word IDs for a
matching trigram and the last word ID for a bigram, evaluates each reward against
the same unigram prior, and uses the larger reward without stacking them. A sparse
or zero-reward trigram cannot block a stronger bigram. Stored orders above three
are ignored for this reward. With unigram probability `p`, observed fraction
`q = c/history_total`,
and joint count `c`, the reward is
`max(0, min(cap, log2(q/p))) * c/(c+k)`, multiplied by `d` for a bigram.
When neither trigram nor bigram matches, let `s` be the smaller of the last
word's total outgoing bigram count and the next exact word ID's total incoming
bigram count. Subtract `B * max(0, s-m)/(s+k_backoff)` bits, equivalently multiply
the unigram by `alpha = 2^(-penalty)`. Defaults are `B=1`, `m=32` and
`k_backoff=100`. No history, no paired grams, or either count at most 32 stays
neutral. A match at either order suppresses this penalty even if its reward is
zero. Incoming counts
are prepared once when the immutable engine is constructed, with one floating-point count per
lexicon word, outside conversion. This exact-ID evidence gate avoids treating a
word never observed under its candidate tokenization as a missing collocation;
it cannot prove that historical corpus and candidate segmentation agree.
The defaults `k=10`, `cap=8` bits and `d=0.7`
come from `base_word_gram_confidence_count`, `base_word_gram_reward_cap_bits`
and `base_word_gram_backoff_discount` under `[statistical_scoring]` in `config/si.conf`.
Backoff settings are `base_word_gram_backoff_penalty_cap_bits`,
`base_word_gram_backoff_minimum_count` and `base_word_gram_backoff_confidence_count`;
a zero penalty cap restores neutral missing records. This is a bounded scoring
adjustment, not a normalized conditional-probability model. The observed reward
settings replace the former `base_word_gram_prior_count` setting. As with other
explicit engine sections, supplied configurations must contain all current keys.
The base lane uses its unigram prior; the personalized lane uses its user-boosted
prior in the same ratio, so no edge's probability exceeds one. Independently,
user unigrams and user grams retain their bounded probability boosts and their
own stored orders. Both histories retain word IDs
across language changes and stop at unknown tokens or other context boundaries.
Terminal completion pruning uses the largest possible unigram or continuation
probability across the active histories of both lexicons. It skips a path
only when the optimistic score falls below the destination beam's floor.
Scores use only the source consumed by each path. Whole results sort ahead
of prefixes, longer prefixes precede shorter ones, and score and stable
identity determine ties within a span. The engine retains distinct
languages for identical output and keeps the exact literal last.
The macOS app and the Rust CLI share this lexical scoring.

The Rust API exposes an opt-in Pinyin typo search through
`CandidateEngine::with_pinyin_correction`. It explores one missing key,
neighboring-key substitution or adjacent swap within a dictionary syllable.
Every typed letter is retained in the spelling alignment. For display, a
missing key shifts subsequent syllable ends back one normalized unit before
mapping them to source bytes. Substitutions and swaps preserve the lengths.
Corrected paths still provide no automatic confirmation boundaries.
Existing completion
handles unfinished spellings. The search visits only branches present in
the sorted dictionary prefix ranges under per-position and per-composition
probe budgets and a 48-letter dictionary match window, reserving work for
edits late in the input. It keeps a
separate four-path correction beam per position in both search modes.
A backward reachability pass skips edits
whose remaining input cannot be decoded with exact dictionary words and at most
one bounded final-word completion. The edited word itself must still finish
matching its dictionary reading. A correction earlier in a sentence therefore
stays available when a newly typed suffix is not yet a complete syllable.
The first opt-in prepares a bounded shortlist for unusually dense
spellings using the same unigram prior as the decoder, including a paired user
lexicon when available. Toggling correction on the same engine reuses this
index. If none of its entries can accommodate the edit
and separators, a bounded set of alternate syllable-boundary patterns is
checked. Equivalent spellings such as `lü` and `lv` share a pattern.
Ordinary lookup order is preserved. Equivalent edits
leading to the same dictionary entry and source endpoint are scored once
with their lowest valid edit cost. A missing key or adjacent swap costs
eight bits. A neighboring-key substitution costs eleven bits.

In statistical correction, a complete exact path supplies a pruning threshold as soon as the search
reaches the end of the input. Subsequent lexical steps add nonpositive scores,
so corrected paths that cannot clear the threshold can be discarded. The same
upper bound skips scoring a transition that cannot enter its destination
correction beam. Paths traversing the same lexical edge reuse its unigram
prior. Their word-gram evidence is scored against each
path's own history. Corrected paths receive no spelling preference bonuses. They preserve original UTF-8
consumption spans and explicit apostrophes. Explicit multi-byte umlaut aliases
stay intact during key edits. Each result set contains at most four whole
Chinese suggestions, each bounded to 4,096 output bytes.

An exact enabled English dictionary match, an exact personal phrase code,
uppercase letters or non-Pinyin units skip correction search. Inputs under
four normalized letters also skip correction.
For duplicate output at the same span and language, the regular derivation
supplies the candidate. Distinct whole results share the same score order.
A suggestion must lead the strongest complete exact-spelling
Chinese or English path after paying its edit cost. Conservative mode
requires a lead of more than two bits. Higher-recall mode requires any
positive lead. Both modes use preceding-text evidence to score corrections
and use the stronger exact path score with or without that evidence as their
threshold.
Higher-recall mode also lets a corrected path fall back to its score without
preceding-text evidence minus a two-bit cost when that is stronger. The same score
governs correction pruning and ranking.
Abbreviations and completions are excluded from the exact-path threshold.
A corrected terminal completion additionally clears a separate threshold from
ordinary whole-input completions, including ordinary abbreviated-prefix paths.
It pays the existing completion spelling cost and the single-edit cost and uses
the same confidence margin and stronger with/without-field baseline. Exact
corrected outputs keep their existing admission rule. Completion upper bounds
include corrected histories; ordinary-prefix masks do not prune the separate
four-path correction beam. The
`Candidate::correction` metadata identifies suggestions that require explicit
acceptance by the caller. Callers can use `Candidate::default_for_whole_input`
to choose an ordinary whole candidate or fall back to the original text.
The metadata gives the edit kind and the edited dictionary
word's span in the original UTF-8 input. Such candidates carry no
source/output alignment evidence. The native bridge exposes this metadata
through a separate accessor and accepts an explicit correction mode on a live
engine under exclusive access. Configure it away from the event handler.

The Swift adapter carries the correction marker and excludes suggestions
from learning. The candidate window initially
highlights the first displayed result for every list. Space confirms a
highlighted correction through the same explicit selection path as a digit
or click. Suggestions compete for the first four ranked choices alongside
ordinary candidates and completions. The shortlist preserves their rank.
The compact window uses a pencil icon and the expanded window displays the
spelling-correction label. The accessibility label
includes this information. Punctuation variants use ordinary candidates only.
The Typing Settings switch defaults on and honors saved choices, including both
legacy enabled modes. Each request captures whether correction is enabled. The
bridge prepares the lookup index when the base or user engine opens, and queries
can enable correction without mutating the shared engine. Secure input disables
suggestions.

The independent AI ranking switch defaults on and always uses the bundled Large model. After statistical
search it scores up to 16 eligible whole-input candidates. Rust computes the
summed sequence log probability conditioned on the preceding fragment and
converts it to bits. Internal candidate dependencies are independent of lexical
segmentation, and output length is not used to average the score. Relative to
the highest conditional score in the pool, adjustments are clipped to `[-8, 0]`
and weighted by 0.8. No unconditional probability is subtracted and no lift
reward is added. Empty/unavailable or zero-token context uses the native BOS
token and the cached unconditional sequence log probability.
Let `s(c)` be the summed log2 probability, including all byte-fallback token
contributions. Do not divide by output length. Relative to the highest score
in the pool, the adjustment is `w * clamp(s(c) - max_pool_score, -B_sentence, 0)`.
The default `w=0.8` and `B_sentence=8` bound it to `[-6.4, 0]` bits.
`B_sentence` retains the historical configuration key `model_sentence_reward_cap_bits`.
Zero sentence cap disables only this branch; zero model weight disables both.
No end-of-sentence probability is added. After successful scoring, other ordinary
whole results receive the lowest pool adjustment, including completions,
corrections and over-budget outputs. Identical output text reuses an already
computed adjustment. Prefixes, literals, personal phrases and verbatim paths
stay exempt; missing/failed model scoring leaves all statistical results intact.
Before storing each ordinary whole candidate's adjustment, Rust applies the
additional `model_english_score_gap_limit_bits` bound only to pure-English
candidate identities. Its default of 4 caps their weighted penalty at 3.2 bits
with the default 0.8 weight, in contextual and BOS modes, including worst-pool
fallbacks. Chinese and mixed candidates retain the general branch limit.
Identical output text shares inference before this language-specific bound;
output bytes and lexical/context evidence stay unchanged. A smaller general
cap still applies, and zero English cap removes only English penalties.
Final ordering re-sorts every result under the existing span and preference policy.
A model-owned 4,096-entry exact-string LRU holds only unconditional log scores,
never host context or typed source. Locks are short and nonblocking; inference
runs outside the cache lock. Model reload/drop starts/releases its cache.
The base engine opens without ranking weights. After starting the IMK server,
`AppDelegate` requests the enabled Large scorer through `LanguageSettings`.
Enabling ranking requests background preparation; candidate
generation never loads weights. A dedicated Swift actor serializes loading and
weight preparation. The bridge shares one model slot across the base engine and
all user snapshots, including snapshots created before loading completes.
Selection increments a revision without I/O. The worker checks it before loading
and before publication, skipping obsolete jobs and discarding superseded results.
It releases previous weights off the main actor; ongoing conversions retain their
own scorer reference until completion. Locks cover only slot changes/reference
copies, never file I/O or inference. Disabled ranking releases the slot without
loading a replacement. Unavailable/loading/failed models use statistical ranking;
repeated selections and ordinary typing do not retry failures. Toggle ranking
off/on or restart to retry. Only the Large model bundle is packaged.
Loading completion does not refresh an existing candidate list; the next
generation can use the ready model. The per-request selection (off or Large)
uses the session configuration captured for that candidate request. Toggling
ranking invalidates outstanding results. The existing ranking preference key is
retained, preserving saved off/on choices; `typing.useLargeModel` is removed.
Explicit library fixtures can still load scorers synchronously before publishing
their engine.

The selected Large resource is the score-retention top-two-layer checkpoint at
step 60. It updates only the final two Transformer blocks from the prior weight
edit; architecture, tokenizer and inference policy retain their existing values.
Its parent manifest, attribution and limited offline diagnostics are preserved
in [the resource bundle](../Data/RerankerLarge/README.md). Large is the only app ranking model.

The packaged scorer stores little-endian binary16 weights and declares
`compute_precision: "fp16"`. Immutable `WeightMatrix` storage is separate from
FP32 activation `Matrix` storage. FP16 file loading keeps matrix weights as
`u16` bits, including Q/K/V splits and the tied embedding/output projection.
Each matrix owns either FP16 or FP32 values, never both. Embedding lookup widens
only the requested rows; positional additions widen individual stored values.
Small bias and normalization vectors remain FP32. On Apple Silicon, the same
FP16 weight buffer drives Accelerate BNNS multiplication with FP16 operands
and FP32 outputs. Layer normalization, attention reductions and nonlinearities
remain FP32; candidate log probabilities accumulate in FP64.
Each thread owns reusable input/workspace scratch released at thread exit.
Failed or unrepresentable half operations, other platforms and `portable-matmul`
builds use FP32 multiplication after widening at most 64 weight rows per tile.
On x86_64 macOS, Accelerate vImage widens contiguous tiles without internal
threading before the same FP32 BLAS calls. A conversion error falls back to
scalar widening. Portable builds keep scalar widening. This fallback does not
retain a second full model. Legacy FP32 files and missing
manifest precision remain supported; explicit legacy half preparation replaces
representable FP32 matrices instead of retaining a duplicate. Small's FP16
resource is a deterministic rounded derivation of the same selected FP32 export,
with source checksums, attribution and historical FP32 validation retained.
Precision comparison results are separate from the source model's old reports.
Each scorer owns its BOS cache.
The bridge uses the selected scorer and returns the signed adjustment separately from lexical and
contextual scores. Secure input disables inference, and the engine falls back
to statistical ordering if the model cannot score the pool. The app bundles
`Data/RerankerLarge/` only. `Data/RerankerSmall/` retains the
historical step-11,000 checkpoint and provenance for offline experiments; it is
not copied into the app or selected by the Swift bridge.
`resources::EngineConfig` contains immutable, validated settings for local model
ranking, statistical scoring, spelling costs, Pinyin correction and candidate
search. Defaults are parsed from the compile-time embedded `config/si.conf`.
The public group types have private numeric fields, so external callers cannot
bypass range validation. `SiConfig::open` returns the typed `engine` configuration;
`CandidateEngine::new_with_config` captures it before building lookup/scoring
state. Supply `engine.local_model_ranking` separately to
`SmallReranker::open_with_config`. `CandidateEngine::new` and the app continue
to use embedded defaults. No settings are read from disk during conversion.

Each supplied engine section requires its documented keys. Missing whole
sections inherit embedded defaults. The English gap cap accepts 0..32 bits
and defaults to 4.
Older supplied ranking sections without that key inherit its bundled default.
Existing required keys remain required. Integer and finite floating-point ranges,
duplicate/unknown fields and sections, and the preview/full and higher-recall/
conservative relationships are validated before an engine is constructed.
Scoring priors stay positive, base gram rewards are capped at 0..32 bits with
backoff discounts in 0..1, user interpolation weights stay at most 0.8, spelling
costs stay nonnegative and correction edit costs stay strictly positive.
Completion costs are shared by ordinary scoring and optimistic pruning; the
configured sentence-start reward is also the pruning upper bound. Correction
pruning uses the minimum of all configured edit costs. This keeps pruning
consistent with the scores it bounds. This does not add live reload.
[Ranking policy](ranking-architecture.md#local-model-ranking)

The app passes opted-in token and consumed-spelling preferences to the search.
Their larger value counts toward the shared 32-point frequency cap.

At composition start and after a prefix commit, `SIInputController` asks the
active InputMethodKit client for at most the last 96 UTF-16 units before the
insertion point, excluding selected text. The limit comes from
`[field_context].preceding_text_utf16_limit` in `config/si.conf`, embedded in Rust
and exposed through a cached Swift bridge accessor; no configuration file is
read on the key-event path. Swift passes the returned text unchanged, without
trimming whitespace, expanding the read range or attaching a field-start flag.
Rust owns fragment and sentence-start classification.
The reader revalidates the client and ranges across the read. The Swift request
carries that text separately from composition spelling and distinguishes unavailable
text from an available empty prefix. Selection offset zero can confirm an empty
prefix without a host text read, after revalidating the selection and absence of
marked text. Secure input or an unsupported/stale range supplies unavailable
context. Direct input bypasses conversion. The C ABI represents unavailable
context with a null pointer and an available empty prefix with a nonnull pointer
and zero UTF-8 bytes. Rust's `convert_with_options` uses `Option<&str>`;
`convert_with_context` treats its string as available, including an empty string.
The snapshot is transient and local.

Context freshness and key ownership are checked separately. A presentation-only
revision during the host read discards the context but lets the current key start
composition. Key/client/context generations, exact source spelling, caret,
configuration, presentation ownership and secure/direct-input state still guard
continuation. A nested key, commit or focus change cannot append the obsolete
letter or restore an old prefix remainder. The last client check is followed by
a local presentation-revision check before applying captured context.

Rust selects the fragment after the last explicit sentence/fragment delimiter,
using the same source-aware classification as base ingestion before lexical
matching. Delimiters are `，,。！？!?；;：:…`, line endings and ASCII periods
outside ASCII alphanumeric interiors. Decimals and domains such as `3.14` and
`example.com` do not introduce sentence boundaries. Book-title marks, quotes
and brackets separate lexical matching but preserve word history across them;
the source slices are not concatenated into a new spelling. It preserves
horizontal whitespace, and never trims a terminal delimiter to recover words
from the previous fragment. Unrecognized symbols break adjacency without
seeding a sentence start. The base
gram history uses base-lexicon segmentation. When user grams are available,
the user gram history uses the user vocabulary as an overlay on the base lexicon.
For each corpus, preceding-field preparation retains up to K distinct effective
terminal word-ID histories, ordered by the best complete segmentation-path score.
Effective length follows the highest usable gram order minus one: at most two
words for base trigrams, up to four for a user five-gram model. Different cuts
with the same terminal IDs keep their single highest score and do not add weight.
Search continues through duplicate paths to obtain different histories.

The field-only segmentation DAG uses the same lexical edges, add-one written-word
priors, one-bit segment cost, ASCII-run rules and Han reading resolution as the
ordinary segmenter. It keeps the best path per terminal history at each source
boundary, preserving longer-final-edge ties without depending on word-ID allocation.
The traversal is bounded to 8,192 states and 65,536 transitions per corpus;
exhaustion uses the original complete single-best segmentation, rather than
partial histories. Unknown terminal spans provide no history; weaker all-unknown
alternatives do not consume ordinary history slots. Corpus/user ingestion continues
to use the existing single-best segmenter.

`[field_context].segmentation_history_limit` defaults to 3 (range 1..16), and
`segmentation_temperature` defaults to 4 (finite range 0.125..32). A retained path
with score `s_i` in bits receives normalized weight proportional to
`2^((s_i - s_max) / T)`; the implementation uses equivalent natural-log scores.
K=1 retains single-best field scoring. Each base history applies the larger
matching trigram or discounted bigram reward to its unigram prior. The weighted mean of these probabilities
supplies the base field probability. The personalized lane applies the same base
mixture to its user-boosted prior, then mixes independently prepared user-gram
boosts; user evidence remains bounded and cannot reduce that probability.
The difference between the first word's mixed conditional log probability and its
unconditioned log probability adjusts ranking before pruning. Later words use the
history from the composition. Spelling costs are applied once, outside the probability
mixture. Candidates containing personal or verbatim segments receive no field
adjustment. The adjustment is separate from the lexical score saved by Personal Learning.

`PrecedingTextCache` is an optional, caller-owned Rust cache for one client/session.
It holds one final-fragment key (at most 4,096 UTF-8 bytes) and immutable prepared
histories/weights, without composition spelling, candidate lists or model results.
The Swift `InputSession` owns its C-ABI handle and passes it through immutable full
and preview requests. Reset/context removal releases the session's reference;
outstanding requests retain only their own transient handle and remain subject to
existing result-ID validation. A resource/configuration-instance identity and exact
fragment bytes guard every hit, so model replacement/deletion cannot reuse old
word IDs. Preparation runs outside the cache lock; contended queries compute
locally instead of waiting. Nothing is persisted or logged. Calls without a cache
use the same preparation/scoring path. The CLI owns a cache for its input stream.

An available final fragment containing only whitespace and wrappers seeds a separate base `<s>`
history when the paired lexicon contains its unindexed zero-count symbol.
Unavailable context and gaps caused by unknown or unresolved words never seed
that history. Boundary scoring retains each supported opening order and compares
it with the same order from competing enabled dictionary paths consuming the
same source span. Since start probabilities share a global denominator, each
order's ratio is `r = c/max(c_competitors)`. Its reward is
`2.5*r*r*(3-2*r)` bits by default, with a smooth transition and no negative
adjustment. The strongest order reward wins without summing rewards. Equal maxima
receive equal full rewards; unrelated spellings and disabled languages cannot
affect the denominator. Exact, completion and corrected spelling paths form
separate groups, preserving exact-prefix independence from pending suffixes.
A bounded request-local lexical traversal establishes maxima before the main
search prunes candidates. It considers direct and composed words together,
including mixed paths, spelling aliases and eligible bounded correction
matches, without personal/verbatim paths or preference bonuses. It stores at
most 8,192 states and evaluates at most 65,536 transitions within the existing
128-unit construction window and 4,096-byte output bound; direct words retain
their independent full-input lookup. If it cannot finish, later unfinished
spans use no sentence-start reward instead of a partial denominator. Earlier
completed prefix spans retain their independently established maxima. These
maxima and paths are transient; immutable gram caches still hold only resource IDs.
A single word uses `<s>, word`; a second word also evaluates
`<s>, word1, word2` when the model supports trigrams. A missing or weaker
higher order does not erase lower-order evidence. Each order retains its own
count and competitor maximum; raw counts from different orders are not compared.
Once the highest stored gram order is reached, later words retain all opening
counts and compare each with its order's competitors at the current consumed
span. Missing counts contribute zero only to that order. At the final boundary
order, observed grams are visited separately; equivalent continuations carry
lower-order evidence using the shortest eligible output for their source span,
language and correction/abbreviation flags. After that order, the same grouping
preserves reachability and maxima within the traversal budget, without expanding
every homophone. Cache reuse includes all order maxima and accounts for their retained
memory. Ordinary word frequencies do not change this reward. The same reward
applies to base and personalized paths. Search, completion bounds, prefix
collection and final ranking carry the reward before presentation limits.
The reward stays separate from lexical scores and uses only consumed spelling
for prefixes. Direct words and composed paths share the scorer;
personal/verbatim paths remain excluded. User ingestion does not add boundary
tokens, and old or missing base boundary data remains neutral.
The engine does not score `</s>` at candidate completion.

## Rust resource workflow

`si-cli` parses command-line arguments and prints import summaries.
`si-engine` owns resource loading, CSV and corpus imports, and snapshot
compatibility. It uses `si-lexicon` and `si-gram` for storage and lookup.
The macOS bridge loads the same artifacts through
`si_engine::resources::EngineResources`.

Lexicon imports accept one or more CSV files or directories, with a caller
selected lookup index for each. Directory CSVs are visited in filename
order. The compiler preserves exact text and reading, and sums `weight` for
repeated rows with the same text, reading, and lookup index. Different
readings of the same text receive separate IDs and counts. A zero-weight row
can add an entry with a count of zero. An empty or whitespace-only reading
fails the entire import and reports the source file and line.
Single-word additions append new word IDs and retain every existing ID.

Corpus imports stream explicitly selected pre-tokenized UTF-8 files.
Each nonempty line is a sentence, and whitespace separates tokens.
Tokens resolve by exact output text when there is one matching reading.
An ambiguous token requires `text|index|reading`, such as `重|0|chong`;
an unresolved reading fails the import. Unknown unannotated tokens are
counted in the summary and break the sequence. No gram crosses an unknown
token or a line boundary. The pre-tokenized import increments gram counts.

Builds require a new destination and sum repeated identities across the
supplied CSV sources. Bulk `lexicon merge` appends new identities while retaining
existing IDs and paired grams. Bulk removal by rebuilding from CSVs or
recomputing historical segmentation requires a fresh build and regenerated paired grams.
Corpus add continues to accumulate gram counts. Keep source
CSVs and tokenized corpora separately for reproducibility. A sidecar lock
serializes writes to each destination, and binary snapshots are atomically
replaced after successful processing. Each dictionary has its own file, such
as `main.silex` or `user.silex`. Pair a gram snapshot with the lexicon that
assigned its word IDs. A fresh build assigns its own IDs; existing grams
must not be reused with that new ID allocation. Full snapshot export/restore
is the separate lossless workflow for retaining IDs and lookup aliases.

`lexicon update <lexicon.silex> <index> <reading> <text> <count>` uses
`resources::update_lexicon_count` to set one existing primary identity's
absolute u64 count, including zero. It resolves the exact text, primary index
and reading under the snapshot's sidecar write lock. Lookup aliases do not
identify a different primary entry. A missing identity, invalid CLI arguments
or pending paragraph publication fails without changing the snapshot. The
update preserves every word ID, reading, alias and other count, and leaves the
paired gram file unchanged. Repeating the current count is a no-op. Saving
uses the existing atomic snapshot replacement; loaded immutable engines need
to be recreated to observe changes. Source CSVs are not edited, and later
builds take counts from their source CSVs. The former CSV form of `lexicon add`
and the `lexicon import` command remain removed.

`lexicon add <lexicon.silex> <index> <reading> <text> <count>` uses
`resources::add_lexicon_word` to append one new primary identity to an existing
snapshot with its exact nonnegative u64 count. The duplicate check runs under
the same sidecar write lock as insertion; an existing index/reading/text
identity fails without incrementing or replacing it. Invalid text or reading,
a missing snapshot or pending paragraph publication also fails without changing
the snapshot. The new identity receives the next word ID, preserving existing
entries, aliases and paired grams. Publication is atomic. Source CSVs remain
unchanged, and loaded engines must be recreated to observe the addition.

`lexicon delete <lexicon.silex> <index> <reading> <text> --grams <grams.sigram>`
uses `resources::delete_lexicon_word` to remove one exact primary identity and
all its aliases. `Lexicon::retain` preserves surviving relative order, exact
text/readings, counts and aliases, returning the old-to-new ID mapping. The
resource layer remaps all two- through five-word rows and drops any row containing
the deleted ID, without joining tokens across that deletion. Other row counts
are unchanged, and the new gram snapshot is bound to the retained lexicon.
Mismatched pairs, surface-character discovery grams and missing identities fail
before publication. The CLI requires either `--grams <path>` or an explicit
`--standalone` for lexicons with no gram pairing; standalone deletion atomically
replaces only the lexicon and also remaps IDs.

Paired deletion locks both paths in sorted order and shares corpus ingestion's
staged pair publication. A versioned deletion record identifies the exact
request and removed-row count; it leaves corpus review sidecars untouched.
Retrying the same command completes an interrupted committed publication.
Different identities, standalone edits and corpus ingestion cannot overwrite
the pending edit. Resource opening rejects pending publication. Publication
uses separate file renames with recovery; resource maintenance is offline,
and loaded engines retain their immutable snapshots.
Source CSVs remain unchanged, so maintainers must remove their row too.

`lexicon merge [--overwrite-weight] <lexicon.silex> <index> <csv-or-dir> ...`
uses `resources::merge_lexicon` to merge one validated batch into an existing
snapshot. Under the same sidecar lock and pending-ingest guard, it loads all
sources into a temporary in-memory lexicon, summing repeated primary identities
across rows/files and rejecting u64 count overflow before merging. Exact
primary index/reading/text identities retain their IDs, aliases and counts by
default, including corpus-derived counts. `--overwrite-weight` replaces
existing counts with the aggregate CSV totals, including zero, rather than
incrementing them. Lookup aliases do not identify primary entries. New words
receive appended IDs in first-occurrence order (directory files use filename
order), and entries missing from the sources remain untouched. The summary
reports rows, added words, updated weights and unchanged existing words.
Only a changed dictionary is atomically saved after the complete merge
succeeds. Invalid sources, edit failures, a missing snapshot or pending ingest
leave the original bytes intact. Repeating either merge policy with the same
sources is idempotent. `scripts/si-lexicon-merge.sh` supplies `Data/Chinese`
at index 0 and `Data/English` at index 1, forwarding the optional overwrite flag.
Source CSVs and gram bytes stay unchanged; new words have no retroactive gram
observations. Loaded engines must be recreated to observe merged vocabulary.

[SI configuration](../config/si.conf) selects independent maximum counting
orders and vocabulary thresholds for base and user resources, and model reward
parameters in `[local_model_ranking]`. Base corpus
commands use `[base]`, and user word-gram imports use `[user]`. Each import
counts new observations from order two through the selected maximum. It
preserves existing rows at every order when the setting changes. Paragraph
recovery publishes the staged result using the original batch's counts.

The engine reports aggregate corpus progress at file boundaries, periodically
while reading, and before building and saving gram tables. Byte progress
uses the current source file's size. The CLI displays progress on stderr
and the final summary on stdout. The stable sidecar file can remain after
exit. The OS releases its lock on process exit, including interruption.
Suspending a process keeps its lock until the process exits.

### Paragraph corpus import

`corpus ingest` reads explicitly supplied UTF-8 text, one paragraph per
nonempty line. The shared Rust segmenter indexes exact output spellings and
uses a DAG with one best predecessor per source byte boundary to maximize
the sum of smoothed unigram log probabilities over a complete path, minus one
bit per segment. An extra segment must improve the unigram score by more than
one bit to win on score. Whitespace and punctuation boundary edges have zero
cost. Word counts are summed across readings of the same exact written form,
with one added pseudo-count per form and a half-count unknown-scalar fallback. When
a user lexicon is present, its counts add at most 32 pseudo-counts per form;
paired base/user entries remain one lexeme. Scores are precomputed when the
immutable index is built. Equal path scores prefer the longer final edge,
independently of word-ID allocation. Matching edges are visited without
materializing every path, and per-call state grows linearly with source bytes.
This written-text segmenter uses unigram scores and supplies tokens to the
separate word-gram scoring stage.

This allows `没有 / 输入法` to beat `没有输 / 入 / 法` while preserving exact
UTF-8 byte ranges. The same algorithm serves user ingestion and preceding-field
context. ASCII-starting runs retain their longest known spelling or whole-run
fallback, including existing letter/number classification. Matches end
at the boundary of a consecutive ASCII letter run. Unlisted runs of at
least two letters end the gram sequence. The importer groups them by
exact capitalization and exports `text,reading,weight` to
`<grams.sigram>.english.csv`. The reading is a lowercase lookup key and the
weight is the count from the latest batch. Reviewed entries can be merged
into the English source CSVs for a fresh lexicon build at index `1` and
regeneration of paired grams. Single ASCII letter tokens and independent runs of
ASCII digits contribute `<char>` and `<num>` to the n-gram stream,
respectively. Each run of digits contributes one token. Exact compound
dictionary matches can include letters or digits. Placeholder IDs are
stored as unindexed zero-count symbols in the paired lexicon and reused by
later batches. The importer increments word counts for lexical matches.
An ambiguous Han match passes only the matched word to `pinyin_pro`. The
Pinyin reader verifies that the returned syllables align with the word's
characters and removes tone marks. The segmenter compares the full reading
with the lexicon, including SI's umlaut aliases.
It counts the match when the reading identifies exactly one existing entry.
An unresolved spelling consumes its full match and ends the gram sequence.
Unknown characters and unresolved symbols end a gram run without inventing
sentence boundaries. Horizontal whitespace between tokens preserves adjacency.

Base paragraph ingestion uses the shared delimiter/wrapper/gap classification
before lexical matching. Delimiters end fragments; wrappers split lexical
matching while preserving gram adjacency, and other symbols break the gram
run without ending the fragment or creating a new start. This prevents a
known word from spanning a wrapper or delimiter without joining text around
it into a new word. `看过《青蛇》吧？` therefore counts `青蛇 → 吧`, without
counting `<s> → 吧`; a closing bracket after `提名` behaves the same way.
Opening wrappers at field start or wrappers after a delimiter do not erase
confirmed sentence start, as in `他说：“` and `你好。”`.
It marks each nonempty fragment
with internal `<s>` and `</s>` word IDs. Line edges also delimit fragments;
repeated punctuation, empty fragments and a final punctuation followed by a
line ending produce no extra markers. Each marked sequence is observed
separately at orders two through the configured maximum, including boundary
grams for a single-token fragment. Like `<char>` and `<num>`, the marker IDs
are unindexed zero-count symbols in the paired lexicon and are reused across
batches. Unknown or unresolved spans flush the current gram run without
inventing a fragment end or a new start: only a run touching an actual
fragment edge receives the corresponding marker. A fragment with no counted
tokens produces no boundary grams. User ingestion and pre-tokenized corpus
imports do not insert these markers. Conversion seeds `<s>` history for confirmed
fragment starts, without scoring `</s>` at candidate completion. Existing gram rows are
not retroactively marked; rebuilding boundary statistics requires the source
corpus.

The importer opens the specified lexicon and compatible word gram model,
or initializes missing snapshots. An existing model referencing word IDs
requires its compatible lexicon. Each batch increments counts in both files
at their original paths. Both locks stay held during preparation and
publication. The importer stages each replacement beside its destination,
then replaces the lexicon, gram model, and both review CSVs individually by rename.
Pending records beside the snapshots let the same command finish an
interrupted publication without recounting the batch. Other writes to
either snapshot are blocked while its record is pending. Failures before
publication leave existing snapshot files intact.

`corpus clear-grams` takes both snapshot locks and checks for pending
publication before deleting the gram file. The paired lexicon and review
CSVs remain available.

The review CSV at `<grams.sigram>.review.csv` groups unmatched and unresolved
segments from the latest batch by exact text and reason. It includes counts,
readable candidate keys from the lexicon, and each entry's first source path
and 1-based line number. The final `reading` column is blank on export.
`lexicon build` accepts completed rows from this format as sources for a fresh
snapshot and uses their aggregate `count` as the reading's initial weight.
Blank readings are skipped. Existing snapshots stay untouched; the new
lexicon requires newly generated paired grams. The review contains only the header when there are
no review items. Unix output permissions are owner-only. Import summaries
contain aggregate counts.

The shared Pinyin reader uses the [argsno Rust port of pinyin-pro](https://github.com/argsno/pinyin-pro-rust),
published on crates.io as `pinyin_pro` 3.29.4 at revision
`460d4802de044c71dd8305705028b5b60da82abd`. The crate embeds tables
generated upstream from zh-lx/pinyin-pro's TypeScript reading data.
SI builds the published crate directly using the Cargo lockfile.
The [included MIT notice](../crates/si-engine/licenses/pinyin_pro-MIT.txt)
covers the crate. MIT permits redistribution with the copyright and
permission notice and is compatible with SI's GPLv3 license. The locked
regex dependencies also offer MIT licensing. The reader runs locally
on the supplied corpus text.

### Lexicon CSV snapshots

`lexicon export` writes a full UTF-8 snapshot with the columns
`kind,id,text,weight,index,reading,key_hex`. A `word` row holds the
explicit ID, exact text, count, and optional primary reading. An `alias`
row holds an ID and an additional key without a separate count. Lookup
keys that cannot be represented as printable UTF-8 use `key_hex`.
`--language zh-Hans` or `--language en` filters by primary lookup index.
The filtered export retains source word IDs and every alias of the
selected words.

`lexicon restore` reads the snapshot into a new `.silex` file. It restores
word rows in ID order, then binds aliases to those IDs. Word IDs are dense
ordinals starting at zero. Missing or repeated IDs, repeated word identities,
and invalid aliases fail before saving. Restoring the same ordered word
identities preserves compatibility with the existing word gram model.

Export uses an explicit destination and owner-only file permissions on Unix.
Existing destination files are preserved. Keep personal exports local and
delete them when no longer needed. The repository ignores files named
`*.silex.csv`.

### Chinese vocabulary discovery

The offline `corpus build --han` and `corpus add --han` commands count
overlapping windows of known Han characters through the base maximum order. These grams
use a separate character table keyed by written form for discovery.
Unknown Han characters, non-Han characters, and line endings break sequences. The Han
classifier uses the [Unicode 17.0 Unified_Ideograph property](https://www.unicode.org/Public/17.0.0/ucd/PropList.txt)
plus U+3007. The default corpus commands continue to take whitespace-separated
tokens.

`lexicon learn` reads the bigram table and validates the lexicon's
word-order checksum. It loads the Pinyin index and bigram thresholds from
[the `[base]` section of SI configuration](../config/si.conf). Each
candidate must meet the raw count floor. For a pair `L | R`, let `C`
be its count, `A` the sum of bigram counts starting with `L`, `B` the
sum of bigram counts ending with `R`, and `T` the total bigram count.
The forward share is `C/A`, the backward share is `C/B`, and lift is
`(C × T)/(A × B)`.
Each pair must meet all enabled thresholds. Denominators include
rows below the count floor and rows that cannot become entries. The
learner accumulates the marginals for candidates in a second pass over
the bigram table. Comparisons are exact and inclusive. A zero share or
lift threshold disables that check.

Both tokens must contain only Han characters and have a complete reading in
the selected full-Pinyin index, with one lowercase ASCII syllable per
character. Word models can supply multi-character tokens, and character
models supply individual characters. The learner concatenates the exact
token text and passes the whole new word to the shared `pinyin_pro` reader. The
reader checks that the syllables align with every original character,
removes tones and applies SI's umlaut aliases. The learner joins a
complete reading with apostrophes and adds it to the selected index.
An incomplete or invalid reading goes to the review CSV with an empty
`reading` and the original count. The caller can supply the reading and
incorporate the reviewed entries into the source CSVs for a fresh build and
newly generated paired grams.

The qualifying raw count from the gram table becomes the new entry's initial
count. An existing output in the selected index retains its IDs, counts,
and keys, including readings supplied through review. Rerunning
learning adds no duplicate words and can export pending words again. The
learner writes a fresh numbered CSV beside the lexicon before saving any
lexicon additions. It holds the lexicon's existing write lock throughout
and leaves the gram file unchanged. The character model can be retained
for discovery. To count
sequences of the learned words for ranking, tokenize the corpus with the
expanded vocabulary and build a separate word gram model.

The workflow reads only explicitly provided files. Keep the seed inputs to
rebuild or discard a learned lexicon. Delete the derived snapshot, review
CSVs, and gram files to remove those local artifacts. Review CSVs use
owner-only file permissions on Unix. The repository ignores review files
generated beside `.silex` snapshots. This workflow is independent of the app's
Personal Learning.

## Persistent Main word IDs

The public identity is exact output bytes plus primary index and reading.
A count or alias change leaves the identity intact. The bundled `main.siids`
registry maps dense SILEX ordinals to permanent 31-bit IDs. Initial ordinal
order needs only a 44-byte header. After a reorder the registry includes
a forward table and the loader constructs its inverse. Deletion reserves
the ID and retains that public identity for resolution by older profiles.
Retired entries never enter the active Main lookup. Reintroducing an exact
identity restores its ID. Other additions take the next unused ID.

Registry v1 contains the eight-byte magic `SIIDS\0\x01\0`, a u64 FNV-1a
checksum over the remaining payload, the original namespace and current
ordered identity fingerprints (u64 each), live count, total allocated
count and mapping flag (u32 each). All integers are little endian. The
optional mapping has one u32 per active ordinal. Each retired record has
a u32 ID and the inline identity described in [SILEX](SILEX_FORMAT.md).
These checks catch stale pairings. Release maintenance must preserve the
[registry lineage](../Data/Engine/README.md#maintaining-stable-ids).
The source lexicon and registry together define the full ID assignment.

Registered User and App snapshots use linked SILEX v5 and SIGRAM v6.
For each matching word, both profiles reference its stable Main ID.
Private rows use snapshot-local IDs starting at 0x80000000 for User and
0xc0000000 for App, with 30 bits for each local ordinal. IDs are dictionary
encoded for gram compression. Each model still scores and updates its own
dense ordinals. No high-bit ID is used as an array size. A Main update
can therefore reorder the base and rebuild its own grams without
reassigning learned observations. A retired word resolves from the registry
and can be stored inline on the next write. A newly recognized private word
can be promoted to a Main reference on the next write.

Reads verify the namespace, restored ordered identities, paired ID table
and gram bounds. Incompatible resources fail before publication. Readers
keep Main alive through shared ownership. Word text and primary readings
borrow from that allocation. Count-only matches reuse resident spelling
groups and abbreviations. Changed groups and dense correction lists retain
personalized ordering. Aliases remain available. Storage workers publish
linked pairs through the existing transactions, including the exact ID
table cost in the shared App limit. Old standalone files are read without
an eager rewrite. The next successful publication uses the linked format
when Main is registered. Standalone library fixtures remain supported.

## Rust user model

`UserModelStore` takes supplied sentences and a read-only base
lexicon. One immutable frequency-scored segmentation index combines the base lexicon and
the user's current entries. Identical text, lookup index and primary reading
resolve to one lexeme. The same token-based Pinyin lookup disambiguates known
Han readings.
The profile allocates compact local row codes and increments only its own counts,
including for matches found in the base. New English runs preserve case and
use lowercase lookup keys in index 1. Before adding a new ASCII letter run,
ingestion checks for an exact base English word by lowercase lookup key and
case-insensitive output spelling; lookup aliases alone do not establish a match.
If none exists, dynamic programming checks whether complete Pinyin syllables
cover the entire run. The syllable set is initialized once from the pinned
`pinyin_pro` single-character readings, with tone removal and the engine's
canonical syllable aliases. This check does not use abbreviation, completion,
correction or candidate ranking. Complete Pinyin runs are skipped and break gram
adjacency; other new runs retain ordinary ingestion. Existing user lexemes keep
their observation behavior and are not removed or recounted by a migration.
Before ordinary ASCII segmentation, user
ingestion recognizes common unquoted ASCII mailboxes and uses the full address
as one token, including digits, dots and plus tags in the local part.
For HTTP(S) addresses and bare ASCII domains or IPv4 addresses, it consumes
the entire address and uses only the host and any explicit HTTP(S) scheme as
the learned word, with a lowercase ASCII lookup key. User info, ports, paths,
queries and fragments contribute no vocabulary or gram tokens. It uses
surrounding text to delimit addresses in prose. Isolated ASCII letters are
skipped even when present in either lexicon. They end the
word-gram sequence without adding or incrementing user vocabulary. Existing
entries and counts remain intact. Base paragraph imports retain their English
review and letter-placeholder handling. A Han character outside both lexicons
uses a derived reading when available. Spaces preserve word adjacency.
Punctuation, numbers and unresolved text end a word-gram sequence, as does
each sentence boundary.

User learning applies its occurrence, directional-share and lift thresholds
to bigrams in `user.sigram` whose two tokens have full Han Pinyin readings
in `user.silex`. It joins their text, skips existing Chinese words and
derives a full Pinyin reading for the new compound. The compound starts
with the observed word-pair count and participates in later segmentation.
Earlier word grams retain the segmentation used when imported. A newly
discovered compound competes by score rather than automatically winning by
length. All sentences in one ingestion batch use its starting snapshot;
counts are applied only after segmentation completes. Existing statistics
are not retokenized automatically. Rebuilding base statistics requires the
original corpus; retained user samples are not a complete training history.
Base and user snapshots can be loaded together as independent
`EngineResources`, each with its own lexicon-to-gram ID mapping.

The profile serializes updates with a stable lock. It writes the paired
lexicon and gram snapshots and batch receipts into an inactive generation.
One atomic pointer change publishes the generation. Readers load the selected
pair under the same lock. A repeat batch ID prevents recounting. Opening a
valid word pair removes obsolete character and recent-sample files without
reading them. Clear publishes an empty profile and deletes both generations.
The profile retains derived words, counts and opaque batch IDs. Git ignores
the `.si-user` directory.

## Rust lexicon

The standalone Rust workspace includes an editable, language-independent
lexicon. Callers open each dictionary by path and choose which numbered
indexes to query within it. An index accepts opaque byte
keys. Spelling normalization, enabled languages and candidate ranking belong
to the caller.

Each lexeme consists of exact UTF-8 output text, a primary reading, and its
lookup index. A word ID is a 32-bit ordinal assigned on first insertion
within that file. The same ordinal can refer to different words in two files.
Reimporting the same lexeme increments its checked 64-bit occurrence count
and retains its ID. An explicit alias can add a lookup key for that ID.
Text-only lookup resolves a single entry and can enumerate all entries when
the text has multiple readings. IDs survive compaction and snapshot reload.
Edit an existing snapshot to preserve its IDs across versions.

Standalone snapshots use [SILEX v4](SILEX_FORMAT.md): each lookup index stores a
shared component trie, a terminal bitmap and continuous candidate-ID blocks.
Opaque keys are split losslessly on apostrophe bytes, so Pinyin keys share
syllable paths while other spellings remain exact byte components. Each word's
primary reading references an existing terminal; there is no second reading
string. Integer arrays select their widths by actual ranges, including 1/2/4/8
bytes for counts without reducing the public u64 range. Text, IDs, all readings,
aliases and raw counts survive re-encoding. Versions 1–3 remain readable.

The v4 reader keeps primary readings as references into the packed byte-key
index instead of reconstructing a second copy of every reading. New words keep
a small independent pending reading suffix; key compaction remaps the loaded
references when insertion changes sorted key positions. Snapshot bytes and
public word IDs are unchanged. Loaded arrays are trimmed, and reconstruction
reservations are bounded by validated section/file sizes. `words_by_text`
borrows the existing sorted word-ID directory and merges only pending IDs.

Opening validates section lengths, UTF-8 boundaries, component and child order,
trie reachability, terminal references and candidate blocks. It reconstructs the
existing editable arrays and pending-edit maps. In-memory exact lookup still
binary searches sorted complete keys; prefix lookup streams from its lower
bound in byte order. The conversion engine uses the compact runtime records
described above. Matching and ranking semantics remain unchanged.

The macOS and iOS builds generate `base.siindex` v4 from the staged SILEX v4 and word
SIGRAM pair, retaining the original files for fingerprint validation. This build-local
cache uses aligned little-endian arrays. Bump its version for changes to the
layout, normalized spelling rules, abbreviation ordering, correction group
selection, segmentation scores or gram probing policy.

- The contiguous hot section contains word text and counts, offsets, gram
  directory metadata, alias and correction locations,
  and a UTF-8 pool for the top 65,536 words by base count (ties by ID), single
  Unicode scalars and readings outside the compact offset range. Short cold
  readings reference the original key pool directly. The engine filters
  impossible base completions by length before retrieving the reading.
- At each gram order the build ranks complete history groups by total count,
  breaking ties by original row order. It packs up to 4,096 groups within
  131,072 successor rows into the hot section. An oversized list stays in
  the canonical table. Every cold list remains available with its exact
  counts. Iteration and editable saves use canonical order.
- A second contiguous region holds the sorted conversion rows, spelling and
  key bytes, gram successors, packed counts and hash keys. A short prefix can
  traverse many of these pages. At open time macOS receives advisory
  asynchronous read-ahead requests for this region in chunks of up to 1 MiB.
  It can populate the file cache without making those pages resident in the
  process. Read-ahead can increase disk traffic, particularly on short runs.
- The cold region holds auxiliary lookup and text-order directories, postings,
  gram iteration slots, precomputed written-text segmentation records and
  a dense array of incoming bigram masses. The scorer indexes one mapped
  f64 per Main word ID. The builder uses the editable reader's summation
  order and validates the length and finite, nonnegative values before
  packaging. No sparse copy or expansion occurs at mapped open.
  Binary search uses hot word IDs, loading a scoring record for a match.
  Two bits per base word identify its language for context scoring without
  overlays. User and app overlays still share the immutable base index.
  The OS can reclaim clean pages from any region. No pages are locked.
- The build reopens an owned copy of the output and validates all three regions,
  word IDs, references and gram pairing before packaging. The strict reader
  checks both hashes too. Only the immutable bundle entry point uses the
  fast reader. It fingerprints the registry, both original files and the hot prefix,
  checks layout and array bounds, and skips checksumming the search and cold
  regions. The keyboard extension skips full reconstruction on error. A same-size
  change inside either deferred region after packaging is outside the fast reader's
  integrity checks. Bundle integrity and replacement by rename are required.
  Never truncate or edit a live mapping in place.

Editable files and macOS Swift package fixtures keep their existing loading
paths. iOS uses demand paging without the macOS read-ahead hints.
The neural model is unchanged. Measure package size, mapped residency,
private allocations and physical footprint separately.

Saving writes one versioned snapshot at a caller-selected path. It replaces
the previous file after writing and syncing a sibling temporary file, with
owner-only file permissions on Unix. Use one writer per dictionary file.
A caller may keep a separate file for user-added words and delete that file
to remove the entire dictionary. The library does not select a storage path,
record typing, or manage the installed app's Personal Phrases or Personal
Learning stores.

The benchmark measures synthetic construction, compaction, file size, warm
open, exact and prefix lookup, ID lookup and additions to an existing
dictionary. Reported query percentiles are computed over batch averages.

## Rust gram model

`si-gram` stores raw 64-bit occurrence counts for ordered sequences of two
through five words. The builder accepts pre-counted grams or counts every
overlapping window in a pre-tokenized sequence. Call the builder separately
for each sentence or other boundary. Importers supply tokenization and
`WordId` values from one lexicon file per model.

The model keeps grouped native successor IDs, lossless block-packed counts
and a rebuilt history directory for each order. Dense bigram histories use a
bounded direct offset table; sparse bigrams and higher orders use deterministic
hash directories with complete-key collision checks. Prepared contexts borrow
only their successor slice and count view. Exact and prepared lookup allocate
no memory and perform no I/O. Ordered iteration reconstructs full tuples from
the directory without retaining a duplicate full-key table.

Standalone saves use [SIGRAM v5](SIGRAM_FORMAT.md). The file stores each history once,
continuous successor IDs, group ends and fixed blocks of 256 width-selected
counts. ID/offset arrays choose widths by their actual ranges; every count
retains the full u64 range. Dense and hash query directories are created at
load time and are not serialized. Temporary construction history arrays are
released before the model is exposed. Versions 1–4 remain readable, including
surface-token and legacy pairing semantics.

CLI-generated gram files retain a checksum of exact text, primary reading and
lookup index in ordinal order through the largest referenced ordinal. Physical
re-encoding does not change that identity check. Appending words, changing
counts and adding aliases preserve the pairing; rebuilding IDs requires new
matching grams. This storage change does not alter statistical scoring.

Offline pruning filters rows below a caller-supplied count in one order.
It validates the paired lexicon before filtering, rebuilds the affected
lookup directory, and refreshes the pairing checksum if the referenced
lexicon prefix shrinks. The engine uses the corpus writer lock and existing
snapshot replacement path to publish the result.

Version 1, 2, and 3 files remain readable. An older dictionary entry with one
lookup key can recover that key as its primary reading. Entries with
several keys retain their historical aggregate for lookup. Rebuild from
the original CSV to recover individual reading counts. Older gram files
must be paired with their original lexicon. Rebuild old character models
with `corpus build --han` before adding more character observations.

## Interface localization

`mac/SI/Localization/Resources/{en,zh-Hans}.lproj/Localizable.strings` provides the same English source keys and Simplified Chinese translations to SwiftUI and AppKit. **Appearance → Display language** offers Follow System (default), Simplified Chinese and English. `InterfaceLanguageSettings` persists the independent `ui.displayLanguage` preference in standard app defaults; it does not modify macOS `AppleLanguages` or conversion/consent preferences. `InterfaceLanguageSettings` lives in `SILocalization` as a main-actor observable model. Changing its language immediately updates the cached interface bundle and SwiftUI locale together. Main-actor `L10n` helpers read that observable bundle, so dynamic labels and search results update alongside SwiftUI literal labels without rebuilding view identity or discarding sheet/editing state. Follow System uses native macOS app-language negotiation with `en` as the development language; invalid saved values also follow the system. SwiftUI roots pass this locale to their sheets and controls; `L10n` resolves dynamic labels, errors and format arguments. The package builds the same helper/resources as `SILocalization`, using `Bundle.module` for tests. A main-actor change notification refreshes AppKit window titles and the client-local candidate presentation without regenerating candidates, reading host text or changing selection. Candidate row caches include the localization bundle, preventing unchanged candidates from retaining stale descriptions. Saved status/error messages retain source keys or typed arguments and translate when displayed, so existing messages also follow language changes. The selected language is persisted immediately and needs no restart. No input mode or keystroke shortcut is introduced.

Localization stays outside `SICore`. Stable language identifiers, core display-name/label metadata, candidate identity, ordering and exact commit bytes are unchanged. Settings localizes the core language/punctuation descriptions at presentation; `CandidateDescription` derives localized candidate labels from structured metadata. User text, phrase codes, application names/identifiers and archive contents are never treated as translation keys. Library punctuation metadata retains its identifiers while tooltips and accessibility descriptions are translated. No input or personal data is added to localization resources.

## Interface appearance

`mac/SI/Appearance` supplies the shared main-actor `AppearanceSettings` model and typed System/Dark/Light preference. The Swift package builds it as `SIAppearance`, independently of conversion, storage and localization. **Appearance → Theme → Color scheme** persists `ui.appearance` in standard app defaults; missing or invalid values follow the system. Startup applies the saved preference, and changes immediately set `NSApplication.appearance` to nil, Dark Aqua or Aqua. A nil override lets AppKit continue tracking system changes, including automatic mode. SwiftUI hosting windows, sheets and native controls inherit the application's effective appearance.

Each nonactivating `CandidatePanel` also applies the preference explicitly and listens for appearance changes. Its existing dynamic AppKit colors and effective-appearance redraws update backgrounds, text, selection, badges, outlines and the AI row without rebuilding rows, regenerating candidates, changing selection/page/anchor or reading host text. System removes the panel's explicit override. Appearance preferences do not alter languages, personal data, consent or the host application's appearance.

The same model stores the independent, versioned `ui.candidateAppearance.v1` value: font name (empty for system), bounded 12–32 point size, custom-color enablement and four opaque sRGB colors. Missing/corrupt data uses defaults; invalid sizes/colors are validated and unavailable fonts fall back to the system font. Settings enumerates installed fonts only when its candidate controls appear. A separate main-actor notification updates each panel’s style, retained row labels, measurement row, AI row and drawing colors. Row height follows font metrics, and a visible panel is resized at its cached anchor. The owning controller refits its existing selection to available width without regenerating candidates or reading host text. Selection identity, ordering, exact bytes and expansion survive; page size/numbering may change to fit wider glyphs. Disabled pending rows remain disabled. The SwiftUI settings preview uses the same style. Reset affects only candidate appearance. Custom colors remain saved when disabled; automatic colors continue following light/dark appearance.

## Composition state and presentation scores

`InputSession` owns the buffer, character-aware caret and candidates for each
client. The app uses deferred generation on a cancellable client-local worker.
Edits update marked spelling immediately while old candidate controls remain
disabled until current results arrive. Pending marked text retains display-only
segmentation cuts in unchanged source prefixes and suffixes, rebasing suffix
positions after edits. New preview/final results replace those provisional cuts.
These cuts never restore old candidates or change the source buffer, confirmation
evidence or committed bytes. Explicit candidate actions can resolve current work
synchronously. Prefixes consume validated source boundaries and keep the exact
remainder editable.

Swift combines Rust's lexical scores with eligible preferences and
preceding-field context. The input window uses that statistical order in
both correction modes. The shared core also supports coverage-adjusted
ordering for library callers. Complete candidates precede prefixes,
and candidates within each prefix span compete by score.

`PunctuationCandidates` supplies a fixed local table of English/Chinese alternatives for common ASCII punctuation. The shared engine includes these alongside direct provider and personal matches only when its explicit punctuationCandidatesEnabled option is enabled; this option defaults to false. Exact literal spelling is retained. A single trailing mark can be attached to complete word/sentence choices from the same engine; partial and incomplete choices are excluded. Repeated trailing punctuation does not recurse or expand combinations. Apostrophes after existing input retain their syllable-boundary meaning. `InputCandidate.punctuationLanguage` distinguishes punctuation variants independently of a preceding word's language and participates in cached identity. Explicit isPunctuation metadata also marks the literal fallback for badges and acceptance-spacing behavior, rather than inferring the enabled feature from its text. These variants inherit personal/verbatim exclusions, carry no source/output alignment evidence, never train vocabulary/context and never append an acceptance space. Constructed output remains bounded to 4,096 UTF-8 bytes. Full and provisional generation share this path; original input and stale-result validation remain unchanged.

The macOS app disables punctuation candidates and removes the retired `typing.punctuationCandidates` preference. **General Settings → Punctuation** binds to the main-actor `LanguageSettings` value and persists `PunctuationConfiguration` as `typing.punctuationConfiguration.v1`. Existing saved styles and overrides remain valid. Missing or invalid settings and Restore Default Punctuation select Smart with no overrides. Each key can follow the default or force English or Chinese. Changes advance the configuration generation independently of composition policy and learning consent. The iOS keyboard keeps its English default with Chinese comma and period.

For a standalone Smart mark, `CandidateBoundaryReader` uses `PrecedingTextReader` to request up to four UTF-16 units before the insertion point, excluding any selection. This covers a supplementary Han character with a supplementary variation selector. The reader checks the selection and absence of marked text, validates any expanded native range and rechecks client, revisions, direct and secure input. The suffix stays transient. The last character alone determines the style. A Han character or recognized Chinese mark selects Chinese. Whitespace, digits, other scripts, field start and unavailable text select English. Unmapped and fixed-style keys require no text request. Secure input, direct input and modified shortcuts bypass punctuation conversion.

`ChinesePunctuation` tracks matching styles per client across standalone and confirming marks. Smart tracks single and double quotes independently and retains up to 32 unmatched opening styles per bracket type, including English passthrough. A closing key override takes priority over its opener. No field text is retained. Client and recognized field changes, secure or direct input, settings changes and ordinary host navigation reset pairing. Pairing covers uninterrupted typing and does not reconstruct existing pairs from host documents.

`PunctuationBehavior` owns confirmation. Smart Confirmation retains the persisted `smart` value. When a delimiter confirms an eligible whole candidate, Smart style examines the actual output tail without skipping trailing symbols or spaces. Fixed styles retain the existing Chinese-ending guard. English, completion, prefix, correction and personal-code protections still apply. ASCII periods and non-confirming symbols stay editable and apostrophes remain Pinyin separators. Keep Composing and Confirm Candidate retain their literal behavior. Chinese replacements are inserted with the commit and consume the key. English output leaves the original event to the host. Neither standalone marks nor delimiter confirmations train learning.

## Candidate presentation

`MarkedTextPresentation` projects the session's exact buffer into host marked
text using source-character cuts from the highest-ranked whole nonverbatim
candidate. Chinese lexical traces carry source-only syllable cuts separately
from output-aligned confirmation evidence; English trace nodes delimit words.
Incomplete Chinese readings and whole Pinyin corrections supply display
boundaries in the typed spelling without creating confirmation evidence.
The projection inserts visual spaces,
preserves original bytes/casing/apostrophes, and maps the character caret to the
displayed UTF-16 offset, including those spaces. The controller uses that offset
for the marked selection. Editing, commits, learning and history continue to use
the original session buffer. Pending searches keep display spaces in unchanged
source runs until current results supply fresh segmentation. The controller
skips identical marked text and selection updates. Prefix-only candidates do not
invent segmentation for an unconsumed remainder.

`CandidateSelection` owns one client-local engine shortlist, selected index and
scroll position. Compact rendering shows one numbered row. Down expands the
same ranking into a vertically scrolling grid. Space, numbers and mouse clicks confirm the same candidate IDs, and
the displayed global first choice stays neutral for Personal Learning. Pending
engine searches disable stale rows until revision-checked results arrive.

### Tab word editing

The controller consumes unmodified Tab and Shift-Tab whenever its client-owned
candidate panel is visible, independently of the word-editing toggle. It records
ownership before host callbacks, so an unsuccessful action cannot pass Tab through.
Command/Control/Option shortcuts and secure/direct input retain their boundaries.
The session queues a revision-bound request when final conversion is pending. Final delivery opens editing and
applies intervening Tab navigation. Edits, other composition actions, settings
changes and cancellation discard that request. Unsupported candidates keep the
composition unchanged. This path never falls through to punctuation confirmation
or inserts a Tab into marked text.

For whole exact Chinese paths, Rust exports cumulative word ends in syllables
alongside the original UTF-8 source cuts. Each edge must have exactly one Han
scalar per syllable. The winning path owns both arrays. These transient ends
are independent of capped prefix evidence, identity and scoring. Swift validates
source-character cuts and output length before opening a client-local editor.
The marked spelling stays unchanged. A new selection cancels its predecessor
and requests bilingual conversion of just its exact source slice. Only whole
Chinese alternatives with identical syllable cuts can replace that span.
Overlapping replacements invalidate older learning evidence. After Space and
successful host insertion, only explicit changes are eligible for opt-in
Personal Learning. Neither the assembled sentence nor pending choices train it.

The original candidate list remains mounted with its rows and numbering intact.
Only the edited sentence receives transient text and word-range decoration.
Word confirmation ranges are transient presentation state independent of correction
learning evidence. Choosing the unchanged first local candidate marks it confirmed,
including at sentence end. The reading shows a checkmark for a confirmed range,
and the original sentence underlines confirmed blocks. Confirmation never submits
the sentence or adds correction evidence unless the local output changed.
The child bubble reuses CandidateRowButton for font, number and selection colors.
The nonactivating child panel follows the selected block in screen points,
preferring the space above the candidate panel. Motion can be interrupted by
another Tab and respects Reduce Motion. Losing ownership dismisses both cards
and cancels outstanding queries.

### Quick commands

`QuickCommandConfiguration` generates UUIDs, dates, times and random passwords
locally, independently of lexical conversion. The `time` command formats the
preview instant in the current time zone using `HH:mm:ss`. Its switch defaults
to on, including for older configurations, and respects the global switch.
The `date` switch and date format are independent of `time`. Password generation uses
`SystemRandomNumberGenerator`, bounds length to 8–64, starts with a letter from
the configured letter case, seeds one character of each remaining enabled type,
fills the remaining suffix from the enabled alphabet and shuffles only that suffix.
Mixed case guarantees both cases; digits and `!@#$%^&*_-+=` symbols have separate
switches. Missing new settings fields retain prior defaults without resetting
saved length, command switches or date format. `LanguageSettings` persists only
the configuration as `typing.quickCommands.v1` and advances configuration generation
on edits. No external command or shell is run.

For an exact enabled command outside secure/direct input, `CandidateSelection`
moves the first matching whole candidate to the front of the Rust shortlist.
The retained literal supplies the match when no lexical choice qualifies.
This applies to provisional and final lists. It preserves all candidate IDs,
the relative order of the other choices and the full engine ranking.
The initial highlight, number 1 and first-choice learning policy use this order.

The shared `TabAction` dispatcher
matches enabled commands against the highlighted whole candidate at any index.
Its text must equal the exact lowercase input. Prefixes and completions are excluded.
If resolving a provisional literal changes the selection, the dispatcher checks
the new selection before acting. Other candidates follow normal word editing or
visible-window consumption. Active word editing keeps Tab navigation. Shift-Tab bypasses
commands and navigates words backwards, or holds the visible candidate window.
Key repeats cannot generate a new value or confirm a command preview. Starting
or confirming a command cancels pending word editing. Starting word editing
removes any command preview. Other keys dismiss the preview before following
their normal composition behavior. The first Tab resolves
current ordinary candidates and adds a second preview row without replacing them;
the second inserts the same generated bytes, bypassing lexical learning and spacing.
Before insertion, the controller checks the highlighted command, input spelling,
client, settings generation, presentation ownership and secure/direct-input state.
Edits, focus changes and configuration changes invalidate the preview. Escape dismisses
only the preview; Return and shortcuts keep the ordinary literal contract.

Both preview clicks and a second Tab use `commitQuickCommand`. After the
insertion helper returns success, only `pwd` queues an encrypted note. The
controller captures the IMK client bundle ID before insertion, resolves the
matching running application's display name after the event and falls back
to the bundle ID or `Unknown`. It never samples the foreground window or reads
the inserted password back. The storage actor appends the exact generated
bytes with the title `<app> application saved password` only for a selected
master-password vault. Without one it silently skips the write, even when a
legacy archive exists. Failure to write
a selected vault shows a nonactivating warning without changing the target
or retrying the insertion. IMK does not confirm that a host retained the text.

## Manual prefix confirmation and alignment

Only explicit Space, number or mouse selection confirms a candidate prefix.
Typing, candidate delivery and pauses leave the whole marked composition
editable. `InputSession` has no automatic-prefix observation state or commit
method, and `SIInputController` has no automatic-prefix timer. Settings removes
the retired `typing.automaticConfirmation` key without changing other consent.

Library candidates can retain bounded source/output alignment metadata for
fixtures and explicit prefix callers. It does not authorize an implicit commit,
change lexical scores or persist speculative suffixes. The ordinary prefix
commit path consumes exact source boundaries and keeps the remainder editable
without an English space. No production input path emits automatic confirmations.

## Personalization and storage

`ApplicationMemorySettings` is the global entry point for learning settings. The retired global `PersonalizationSettings`, its Settings views and `LearningStore` are removed from the app and package. Launch/termination prepare or flush app memory and the shared Sentence Learning/Personal Phrases model; input uses a shared global profile when learning is enabled and input is not secure. Disabled or secure clients use base ranking. No disk I/O or dictionary initialization runs in the keystroke handler.

The UI-independent `LearningProfile` and `LearnedPreference` models remain shared ranking primitives for Personal Learning. Single-language frequency records can influence whole/prefix and eligible internal tokens before bounded limits, preserving base/personalized search beams and the shared 32-point cap. Chinese single-character outputs do not transfer into other compositions. Core contextual-ranking/session APIs remain available to library fixtures, but the application does not enable, store or expose previous-word pair learning. Old global archive schema versions are no longer loaded or migrated.

`PrivateArchiveFile` shares regular-file validation, bounded reads, owner-only permissions, atomic replacement and erase mechanics across the remaining storage actors. App memory provides an actor-isolated existence/deletion operation for the retired `preferences-v1.json` path without decoding its contents. Settings exposes explicit deletion with independent progress/error feedback. Old consent flags are ignored and removed only with that deletion. Existing files are not erased or assigned to guessed app scopes; the inactive old archive receives no automatic retention maintenance.

Personal Phrases now displays `SentenceLearningSettings.entries`, copied from the same immutable Rust user snapshot as the decoder. `SentenceLearningStore` serializes explicit entry edits with ingestion. The C ABI uses borrowed UTF-8 views for reads and owned exact old/new rows for edits. Rust validates the original row under the profile lock, rebuilds the paired lexicon/grams, remaps surviving IDs and aliases, and atomically publishes. Frequency-only edits retain grams; changed/deleted identities lose their grams. The UI removes old pins and JSON import/export; the app no longer opens `phrases-v1.json` or passes its phrases into conversion. Core phrase fixtures remain supported. User-model ranking applies in eligible conversion sessions, including with Personal Learning disabled.

### Personal Learning

`ApplicationMemory` contains global `ApplicationVocabularyEntry` records keyed by normalized consumed spelling, language/mixed identity and output, without application identifiers. Each record retains a noncontextual `LearnedPreference`, aggregate use/correction counts, base score, lexical-unit evidence and optional latest deliberate-selection time. Every eligible confirmation increments usage; only explicit nonfirst choices update the remembered choice and correction count. Every third correction still adds one frequency point, up to 32, stored as `exp2(bonus / 12) - 1`. `LearningProfile(retainsIndefinitely: true)` disables age expiry and strength decay for this product profile; the default library policy remains available for historical fixtures. Zero-strength usage-only rows inject no candidates; one correction can inject its saved candidate immediately. Literal, personal/verbatim, punctuation and automatic/delimiter commits never train. No sentence-token decomposition is saved.

`InputSession` owns a bounded `CompositionLearning` accumulator for successful manual prefix confirmations while Personal Learning is eligible. The controller acknowledges each fragment only after insertion and client, consent-generation and secure/direct-input revalidation. Exact consumed source and submitted candidate bytes are joined only when the unchanged remainder is fully confirmed; base scores and lexical counts are summed without scoring hypothetical suffixes. The completed aggregate is additional vocabulary evidence, never a second host insertion. Individual fragment learning remains unchanged. Any nonfirst selection supplies whole-spelling correction evidence; all-first sequences stay neutral. Edits, reset/focus/context or relevant configuration changes, disabled/secure learning, failed insertion, source mismatch, size overflow and literal/personal/verbatim/punctuation/automatic/delimiter/AI fragments discard the aggregate. The temporary state stays per client, has no disk/network path, and uses existing schema-4 records and deletion/capacity rules after completion.

A bounded spelling-to-record index maintains one latest deliberate choice per normalized spelling. A new correction clears the former choice's selection marker, even when wall-clock timestamps tie, without deleting its aggregate counts or frequency strength. `ApplicationMemorySnapshot.preferredCandidateID` resolves the whole normalized input against enabled languages. The shared engine places this ordinary whole candidate after explicit personal pins and before score-ranked alternatives, leaving all other candidates in their deterministic score order. Prefixes, shorter spellings and longer inputs never gain forced placement. A prefix confirmation can supply the remembered choice only when its consumed spelling is subsequently typed alone. Exact literal input remains explicit and language-aware identity is unchanged. Forgetting a selected entry restores ordinary ranking, without reviving an older selection marker.

`ApplicationMemorySettings` owns default-off global learning consent and one cached immutable snapshot. Learning settings/snapshot/record APIs have no app parameter or exclusion list. The retired `applicationMemory.vocabularyExclusions` key is removed without changing existing learning consent. The controller still reads the actual IMK client's bundle identifier for the independent direct-input rule and focus/reentrancy checks; learned records do not retain it. Disabled, direct-input and secure clients neither record nor use the global profile. Client/settings revisions continue to reject stale candidates and clicks. `CandidateSelection.confirmationReason` compares against the displayed first candidate after shortlisting; Space, number, mouse and navigation back to the first candidate stay neutral. First cells on later pages remain nonfirst. Punctuation's safeguards remain separate.

`ApplicationMemoryStore` performs actor-isolated I/O at the existing `SI/Personalization/application-memory-v1.json` path, with vocabulary-only schema 4, a 64 MiB file limit, owner-only permissions, atomic replacement and revision-ordered saves/deletion. Schemas 1–3 migrate atomically, stripping app identifiers/history and merging equal record identities: counts are summed with existing one-million caps, latest usage/base metadata is retained, and strength uses the maximum rather than stacking app bonuses. Schema-1/2 mixed default/correction evidence resets to neutral; schema-3 strength/corrections survive. No old schema supplies an exact-choice marker because it lacks a deliberate-selection timestamp. Age alone no longer invalidates retained records. Malformed/unsupported archives remain untouched; migration write failures propagate and pause loading. The retired `preferences-v1.json` archive is never decoded or imported and keeps its explicit deletion control.

Vocabulary retains at most 5,000 records; capacity eviction removes least recently used entries with identity tie-breaking. There is no timed expiry, decay or daily expiry task. Saves coalesce for 300 ms and flush on normal termination. Settings provide global search, Forget and global clear/archive erase under **Personal Learning**, with no application picker, pause or app discovery. Existing learning consent persists; old history flags never grant learning consent. The former App History draft/completion feature and previous-word pair learning remain absent. Candidate-choice learning uses confirmed SI text. Sentence Learning uses Return field snapshots and a separate Rust archive.

### Sentence learning

Sentence Learning immediately queues one field snapshot per passed-through Return or Command–Return. After checking for marked text, the controller proposes a fixed range of 2,048 UTF-16 units starting at offset zero. It accepts a valid clamped response from the active `IMKTextInput` client or uses the attributed substring API if the actual-range API is unavailable. If the request fails, SI can use the available text from field start to the caret within the same limit. The controller revalidates the client, key/presentation revisions, settings and secure/direct-input state before enqueueing. It does not wait for the host action or read the field again. Return that inserts a newline also learns the snapshot, and repeated eligible Returns can count unchanged text again. Focus changes do not independently submit learning text.

Return consumed during SI composition submits exact remaining spelling to the field. Individual candidate confirmations feed the independently enabled Personal Learning path. Sentence Learning observes the completed field at its Return boundary.

`SentenceLearningSettings` keeps up to 32 queued submissions and one in-flight or retry batch. The actor sends up to 128 KiB of UTF-8 submissions with byte offsets to the Rust bridge, which calls the same user ingestion and compound discovery used by the CLI. A batch ID prevents duplicate counts after a retry. Swift loads the published lexicon and grams into an immutable decoder. Personal Phrases exposes the entries, storage errors, retry and Delete All. Clearing invalidates pending work and waits for any in-flight writer before deleting both snapshots. Only the derived model and batch IDs persist. The legacy raw SQLite archive remains accessible for explicit deletion only.

## App Learning

Self-exclusion runs at two boundaries: `AppLearningSettings.canSample(in:)` rejects the running bundle ID and SI's current/legacy bundle IDs (`com.caterm.inputmethod.si`, `com.caterm.si`) before sampling and during revalidation, independently of app rules. The sampler also retains its own-PID check. `AppLearningCapture.capture()` independently rejects the current process before calling validation or creating an AX application element, so a caller cannot accidentally send AX requests to SI's own UI.

`Enable App Learning` controls both capture and use of existing app resources; there is no second use switch. The Manage Applications UI uses positive enable switches (`isEnabled(in:)` / `setEnabled(_:for:)`), defaulting on for every app without an explicit off rule. Independent `appLearning.disabledApplications` bundle-ID exclusions gate both `canSample(in:)` and `modelForInput`, without changing global learning/history consent or direct-input rules. Changing an exclusion persists the sorted set, advances the settings generation, invalidates prepared/pending decoders and restarts the serialized sampler. After joining the older worker, the sampler releases excluded apps’ transient comparison sessions while preserving other apps’ snapshot deduplication and the shared model. Already accepted storage work finishes before session release. Exclusions remain configurable without saved profiles, AX permission or global App Learning consent, and survive model deletion/clear. `SIInputController.configureSession` supplies its actual IMK client bundle identifier after the direct-input boundary. `AppLearningSettings.modelForInput` returns immediately, preparing at most one shared App Learning decoder through `AppLearningStore` on its storage actor. An eligible host switch reuses pending or completed work. A request is identified by global-user snapshot identity, settings generation, data revision and request UUID. An obsolete or cancelled completion cannot activate a decoder. Disabled/secure input, deletion/clear, sampling changes and Retry invalidate the cache; unavailable pairs fall back to base/user conversion. AX permission gates sampling, not local use. Completed preparation affects the next candidate generation only. Storage failures visibly pause App Learning. The model cache holds immutable resources, never composition or candidate-selection state.

`si_engine_load_app` reads through `AppDataSnapshot` under the existing publication/recovery lock, then attaches the valid pair to `SIEngine::app_snapshot`. `CandidateEngine::app_snapshot` shares the resident base/user lookup, correction index, incoming gram counts, corpus totals and written-text tables through `Arc`. Base/user gram-context memos are shared separately from the shared app memo, preventing cross-resource word-ID collisions. The selected neural-model slot and immutable resources are shared too; an app decoder stays valid after the source handle closes. `CandidateEngine::with_app`/`with_app_config` build a resident pair and use the same attachment path for library callers. App counts are not copied into either global resource. Lookup pairs exact primary index/reading/output identities across all three resources, retaining distinct dense row codes and unique lookup aliases. App-only edges enter the bounded lattice, and base/personalized beams remain separate. Scoring keeps independent app histories, continuation caches, completion bounds and preceding-field segmentation. App row codes are never interpreted by another gram file.

App attachment visits only the app lexicon and related resident spelling groups. `lookup::Rows` streams three sorted prefix ranges without materializing a combined dictionary or the request’s full match list. Sparse replacement groups include all resident homophones for affected spellings and lookup aliases, then use the same correction selection limits and traversal budgets as an eager combined index. Abbreviation limits merge resident/app evidence using the original lexical counts before truncation. Parent lookup and correction caches remain immutable apart from thread-safe dictionary-only memoization and `OnceLock` initialization; the native bridge prepares corrections before publishing its resident engine.

The app’s written-text segmenter shares the resident base table and indexes only new/changed forms. Its smoothing denominator includes the same bounded app pseudo-counts as eager segmentation. Inherited matching forms use the original division/log operation with the app denominator, avoiding rounding changes from a log-offset shortcut that can reorder tied histories. No base/user table is rescanned or resorted during attachment. Global-user snapshot changes replace only the user overlay over the shared base; per-client composition and preceding-text cache ownership remain independent, and each app context has a fresh cache identity.

App unigram probabilities interpolate upward from the existing base/user unigram with `w = app_unigram_boost_weight_limit * app_total / (app_total + app_unigram_prior_count)`. App grams boost the existing transition probability with `w = min(mass / (mass + app_word_gram_prior_count), app_word_gram_weight_limit)`. Both apply `p + w * max(p_app - p, 0)`. Matching app gram orders compete against the same existing prior and use the largest result, without stacking their boosts. Build-time defaults are respectively `0.3`, `64`, `16`, `0.3` under `[statistical_scoring]`; they are initial conservative settings, not validated quality targets. Raw counts, language identities and exact output bytes remain independent. Explicit Personal Learning correction priority, prefix consumed-span scoring, original literals, language enablement and neural reranking contracts are preserved.

Saved App Data shows the combined word and gram totals. The application manager retains exclusion rules independently of model contents.

`AppLearningDataWindowController` owns one resizable shared window, hosting `AppLearningDataView` and the main-actor observable `AppLearningDataBrowser`. The browser rejects obsolete/cancelled query results and closing-window completions. Query changes cannot reuse a selection from another kind or page. A fixed snapshot supports text/primary-reading search, ascending/descending raw counts with deterministic ordinal ties and bounded 100-row pages. Settings management revisions invalidate retained results after deletion or clear; ordinary background observations leave the inspected snapshot fixed until Refresh.

`RustAppLearningData` translates the owned `SIAppData`/`SIAppDataPage` C ABI. `AppLearningStore` alone owns the opaque readers under UUIDs, with its epoch checked for paging/deletion and all borrowed UTF-8 slices copied before page release. Linked snapshots use the shared Main resource even with learning disabled. Inspection requires neither learning opt-in nor AX permission. Rust `resources::user::app::data::AppDataSnapshot` reads the paired resources under the app lock, recovering any armed publication first. Inspection does not prune or create an absent shared profile. The snapshot retains the model and only numeric row ordinals for its most recent filtered/sorted query; only one bounded page of owned rows crosses the bridge. Exact token text, primary reading bytes and counts remain separate from UI sequence separators.

Entry deletion verifies the saved revision and selected exact identity under that same lock, rejecting stale ordinals. A word deletion uses `Lexicon::retain`, preserves surviving aliases/counts and rebuilds all gram orders through the returned old-to-new ID mapping, dropping references to the removed identity. A gram deletion rebuilds the pair with only that exact sequence removed, without decrementing word counts or overlapping gram orders. Both publish through the existing staged roll-forward transaction and metadata revision; management writes enforce the shared capacity limit. An active Rust learning session participates in deletion so its revision advances without dropping its previous accepted paragraph snapshot. The Swift management action invalidates older capture generations and releases retained readers before allowing later captures. Storage failures remain visible and pause sampling; a stale snapshot only requires Refresh. No tombstones or permanent content exclusions are saved, and future eligible samples may relearn deleted entries.

`AppLearningSettings` owns independent default-off `appLearning.enabled` consent, visible permission/storage status and entry deletion and global clear. `AppLearningSampler` lives with the retained application delegate and polls `CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: kCGAnyInputEventType)` every 30 seconds. It queries only the aggregate idle duration for keyboard, mouse/drag and scroll activity; no event tap, event payload, key identity, pointer coordinates or Input Monitoring permission is used. `AppLearningActivityGate` accepts finite nonnegative idle durations up to and including 30 seconds. Each tick can start one capture if there was activity within that fixed window, regardless of previous captures. There is no separate cooldown or activity queue. The first check occurs 30 seconds after start or configuration restart. Checks follow monotonic 30-second deadlines; captures remain serialized, and slow captures or system sleep skip missed ticks without catch-up work. Delayed checks retain the fixed 30-second lookback. Invalid/unavailable idle durations fail closed. Only scheduling timestamps are transiently retained. AX calls run on the `AppLearningCapture` actor, and file work/Rust sessions on `AppLearningStore`. UI work and eligibility checks stay on the main actor. Settings closure has no effect on an enabled sampler. Enabling without AX trust shows an explicit Settings permission action; background checks never request permission. Shutdown cancels and joins the worker before releasing transient source text.

`AppLearningSampler` obtains the foreground application from `NSWorkspace` on the main actor. A nonempty bundle identifier, live process and visible window are required. `AppLearningWindow.Target` binds the bundle identifier, PID, launch date and Window Server ID. The sampler checks that the original process is still running and the foreground target still matches before, during and after AX traversal. The capture worker also compares the AX focused window before and after the read. Consent generation, permission, secure input, exclusions and application-wide direct-input rules are revalidated before handing the snapshot to the storage actor. Sampling is independent of IMK activation, input source, key events and focused-control English mode. Conversion, Personal Learning and Return field learning still use IMK client identity.

`AppLearningDiagnostics` holds the latest check outcome, timestamps, last complete read counts and aggregate counters in memory. Each enabled, permitted, unpaused tick counts as a check, including idle ticks. The storage actor reads `si_app_learning_last_matched_words` immediately after publication under the same serialized observation. It reports Chinese word occurrences in newly ingested paragraphs before capacity pruning. Publication still invalidates the conversion snapshot when this count is zero. Only a positive count advances the learning timestamp. Disabling, clearing or ending the process discards these statistics.

Focused secure fields abort; other secure/hidden elements and all button/menu/toolbar subtrees, including inline buttons, are excluded. Reads use exposed AX values, paragraph/style/list structure and normal child order; they do not invoke actions, parameterized attributes, OCR or screenshots. `AppLearningTextContent` preserves nonblank `AXValue` bytes and, only for `AXStaticText`, falls back to the first nonblank `AXTitle` or `AXDescription` in that order. This accommodates native providers that expose static body text through an accessible name. It never concatenates value/title/description or uses `AXHelp`/role descriptions. Editable fields and other roles retain value-only reads, and excluded/hidden/secure nodes are rejected before this helper is called. Unsupported/no-value attributes remain absent; genuine AX errors still reject the complete capture rather than silently producing a partial snapshot. `SIAppLearning` compiles this same capture/helper implementation for Swift package regression tests, without the app lifecycle or IMK server. AX failures and limits reject the complete sample. Generic/custom host AX coverage remains unproven. AX traversal uses an explicit work stack and pages children without imposing node, depth, child or paragraph-count quotas; cancellation, state validation, cycle detection and per-call messaging timeouts still apply. The `[app]` section of `config/si.conf` supplies `max_order = 4`, `max_snapshot_bytes = 524288` and `max_model_bytes = 67108864`. `SiConfig.app` exposes validated immutable `AppLearningConfig`; a missing whole section inherits embedded defaults, while a supplied section requires all three keys. Sessions capture the configuration on open; new observations count orders two through the configured maximum, preserving existing counts at other orders. The app uses build-time embedded defaults, requiring rebuild/reinstall after edits. The configured snapshot byte limit is exposed through the C ABI and shared by Swift capture/storage. Separate app-count, word-count and gram-count caps are absent; the three fixed model files share the configured model-byte limit. Oversized updates automatically prune to the configured limit before publication; lowering the limit also prunes an existing valid model on its next enabled open.

Rust `resources::user::app::AppLearningSession` retains one previous paragraph snapshot per app. An exact-text multiset subtracts occurrence counts present in the preceding snapshot, and the shared user-ingestion pipeline appends only the remaining paragraphs to the shared App Learning model. Reordering alone adds nothing; changed paragraphs append new observations without retracting previous contributions. Capacity pruning can evict statistics. A complete empty snapshot clears the comparison. There is no LCS, edit replacement, per-paragraph contribution history, window/document key or source-history cache. An occurrence absent from the immediately preceding snapshot can count again when it reappears. The one previous snapshot is bounded only by the configured UTF-8 source-byte limit (512 KiB by default); oversized snapshots are skipped without replacing it, and restart/off resets it. Neither base files nor the global user model is changed; immutable app snapshots join conversion through the read-only attachment path above.

App ingestion uses a Chinese-only policy over the shared segmentation path; global user/Sentence Learning ingestion remains unchanged. Only all-Han vocabulary with a primary Pinyin index is retained. Known English, unknown ASCII words, isolated letters, email and web addresses break gram runs rather than joining Chinese words across omitted spans. App models therefore contain neither English vocabulary nor English/mixed gram rows. On enabled session open, any non-Chinese entries in the shared pair are filtered and the correction is published through the same transaction with an incremented revision and zero source paragraphs; surviving counts/readings/aliases remain exact, word IDs are remapped, and any row referencing a removed word is discarded intact. `AppDataSnapshot::into_resources` applies the same filtering in memory for conversion before a sampling session opens; ordinary inspection and conversion loading do not rewrite saved files.

`Lexicon::retain` and `prune_to_bytes` rebuild surviving primary identities and aliases, preserving exact bytes/counts and returning an old-to-new word-ID map. IDs remain stable across ordinary additions/compaction; pruning can change them. Serialized-size helpers in `si-lexicon` and `si-gram` use the current file layout without file I/O. The reusable `resources::prune_model_to_bytes` validates the pair, removes lowest-count gram rows (ties: higher order, then row order), then prunes lowest-count words if the dictionary alone still exceeds the budget (ties: lower old ID). Word pruning occurs only after all gram rows are exhausted, so there are no surviving references to remap. Surviving gram counts and surface-token mode are preserved, and the result is rebound to the paired lexicon. Shared lookup-key bytes are charged only when their final posting disappears. App publication reserves metadata bytes, prunes before writing, regenerates metadata counts, and checks the actual combined file length before arming publication. Opening an oversized valid model publishes a trimmed revision with zero source paragraphs; any already-armed transaction is completed/validated first even if configuration limits have since decreased. Corrupt models are not silently pruned or rebuilt.

The storage actor owns one `SIAppLearning` writer and one shared revision. Each observation supplies a transient source identifier and exact UTF-8 bytes with paragraph-end offsets. The Rust session selects the previous snapshot by source, including for empty observations. Disabling an app releases its comparison state. The 0700 `SI/AppLearning/shared/` directory holds one 0600 `app.silex`, `app.sigram` and `meta-v1.txt` set, capped at 64 MiB total by default. The metadata identity is the fixed string `shared`. No source app, AX tree, paragraph text or document identity enters this model.

On first access the actor removes former per-app directories identified by 64 lowercase hexadecimal characters under the private App Learning root. It neither opens nor merges their models. The shared directory and unrelated entries are preserved. A failure pauses App Learning with a visible error.

A locked write stages the three files in `.pending`, synchronizes them, then arms an empty `.publishing` marker and publishes to the fixed paths. Readers must respect the app lock/recovery entry point: the fixed pair is not intended for unlocked reads during a write. Recovery validates the proposed paired resources before moving any remaining files and finishes an interrupted publication on the next open/observation. The marker and staging directory are removed after success; there is no retained model-generation history. The in-memory previous snapshot/revision advances once the transaction is armed, preventing a same-process retry from counting the same accepted batch twice. Corrupt shared data is preserved with a visible failure.

An actor storage epoch rejects captures queued before clear/reset; in-flight writes finish before deletion, so they cannot restore cleared data. Unrecoverable storage errors and limits too small for empty headers/metadata visibly pause new sampling; Retry resumes sampling rather than promising lossless recovery of a failed raw snapshot. Saved derived files remain until explicit global deletion; capacity pruning may remove individual statistics. There is no automatic upload, age expiry or reuse of global Personal Learning consent. Limits and retention are documented in [App Learning](../README.md#app-learning).

## macOS integration

`mac/Support/Info.plist` declares `TICapsLockLanguageSwitchCapable = true`.
This opts SI into macOS-managed Caps Lock (中／英) switching between non-Latin
and Latin input sources, controlled by the user's system preference. It adds
no SI input source or internal language mode and does not intercept Caps Lock
or change the saved English-mode shortcut. Existing installations may need
registration refreshed before macOS exposes the behavior. Installed switching,
pending-composition handling and long-hold Caps Lock behavior require native
verification; the declaration alone does not establish host compatibility.

`LanguageSettings` persists an initially empty set of direct-input application bundle identifiers and advances its existing configuration generation when a rule changes. `ApplicationDiscovery` scans standard Applications folders and explicit/running app URLs on an actor only while the Settings manager loads or refreshes. It reads bundle metadata, skips nested app helpers, and deduplicates by identifier. Discovered bundle URLs stay in memory for row-local `NSWorkspace` icon loading when a row appears; paths and icons are not persisted. Missing apps use a generic application icon. The manager retains missing enabled identifiers for removal and supports manually selecting apps elsewhere. Discovery and icon loading never run in key handling or read input/document text.

`ApplicationManagementView` and `ApplicationManagementRow` provide the shared Settings manager for App Learning and English Mode. Thin feature adapters supply the title, description, retained identifiers, accessibility labels and positive switch getter/setter; the shared UI does not interpret or persist either policy. `ApplicationList` merges discovered/retained identities, sorts deterministically and applies name/identifier search plus enabled/disabled filters. Manually added app metadata remains in separate view-local state across Refresh; no additional app metadata is persisted. Installed rows show icon/name with identifier tooltips, while unavailable saved rules retain a visible identifier. Search/filter changes use current feature state, and counts update after each toggle. Escape clears a nonempty search before dismissing the manager.

`SIInputController.configureSession` checks the actual IMK client's identifier before configuring conversion and returns false for direct input. Key handlers then return false before interpreting letters, candidate numbers, punctuation, Return or navigation. Mouse selection, page/expansion actions, candidate delivery and composition callbacks recheck the same boundary. Entering direct input resets the session, invalidates both pipelines, clears selection/presentation, and inserts any exact pending spelling once through the existing insertion path without learning or a suffix. An already-running search cannot restore the reset session. Rules do not change enabled languages or the registered input source. The explicit app rules cover the entire app and take priority over the optional input-area memory below. They suppress vocabulary recording and use, without deleting existing data or modifying consent.

`LanguageSettings` persists the English mode shortcut at the existing `typing.directInputShortcut` key. Its default encodes a standalone Shift tap using physical code 56, zero companion modifiers and label `Shift`; valid saved shortcuts, including standalone Control and older modified-printable records, retain their values. New or invalid preferences and Reset Shortcut use Shift. Either side of the selected modifier works. The recorder accepts standalone Control/Option/Command/Shift or the existing printable combinations; Caps Lock cannot be recorded. Editing the shortcut increments both the conversion configuration generation and a separate `directInputShortcutGeneration`, invalidating pending gestures and conversion requests. The shortcut generation also changes for input-area memory enable/disable, explicit memory clear and app-rule edits. Background focus refreshes, saved-area updates and ranking settings change only conversion state, so they cannot cancel the selected modifier press before its release.

`ModifierTap` is a small per-client, transient gesture recognizer shared by the IMK controller and sheet-local recorder. It stores modifier state and a pending press timestamp, with no typed text or persisted event stream. It fires on release within 300 ms. Repeated notifications with the same physical key and unchanged held-modifier state preserve the pending press instead of ending it. The original timestamp remains the duration baseline; a different physical modifier still cancels, including overlapping left/right Control keys. Key activity during the gesture, another modifier, overlapping left/right modifiers, mouse actions, held mouse buttons, invalid timestamps and longer holds cancel recognition. The IMK path never retains ordinary key-down identities awaiting matching key-ups: host input contexts may omit ordinary key-up delivery even when requested. This prevents any prior typing or host shortcut from permanently disabling subsequent modifier taps. The sheet-local AppKit recorder explicitly opts into complete key-up tracking, where it can also reject a key held before the modifier. Without a complete host stream, a pre-held ordinary key that produces no event during the gesture cannot be inferred; no global key-state sampling or monitor is added. Controller activation/deactivation, client/confirmed-area changes, shortcut/scope edits, memory clear and secure input invalidate pending gestures. The shared recognizer checks the dedicated shortcut generation; the IMK controller does not use the broader conversion configuration generation to cancel gestures. No timers, global event taps or keyboard monitors are added. Modifiers and key-up events always return false, including a successful modifier release; ordinary printable shortcut matches are consumed, with repeats not toggling again. Before changing the mode, the controller revalidates its active IMK client and secure-input state and reuses the existing reset/literal boundary. Rules still do not filter conversion languages.

`recognizedEvents` now requests key down/up, flags changes, mouse-button down/drag and scroll events through the existing main-thread `handle(_:client:)` bridge. It adds no unsafe callback bridge. The [SDK contract](https://developer.apple.com/documentation/inputmethodkit/imkstatesetting/recognizedevents%28_%3A%29) says that changing the default key-down-only mask disables IMK's automatic outside-composition click commit. `handleCompositionClick` therefore maps a delivered click with `characterIndex(for:tracking:inMarkedRange:)`, commits exact spelling only for a valid text position outside marked text, and leaves the mouse event unconsumed. It reads no field contents and rejects reentrant changes to client, presentation, key/configuration generations, secure state or English mode. Unsupported point mappings do not authorize a guessed commit. Host delivery of modifier/key-up/mouse events, Control–click, candidate clicks and focus routing still require native verification.

`ControlInputFocus.eligibleApplication` excludes the current process and SI's running/current/legacy bundle identities before scheduling focus metadata reads. This prevents SI's own Settings search from entering AX-based English-mode identity tracking, independently of App Learning. `ControlInputReader.read` separately rejects the current PID before permission checks, AX application creation or observer registration, clearing any previous reader state. The search-focus guard does not change text-field focus or window geometry.

`ControlInputFocus` separates the current mode, saving and restoration. With input-area memory enabled, Control synchronously flips a transient choice for the bound IMK client and notifies the controller through its existing reset/literal boundary. `rememberOnce` then makes one independent asynchronous identity read and saves the chosen Boolean only when the control has a valid persistent key. A failed read or missing key ends the task without a write or retry. Save completion does not notify the controller or reapply the current mode. Each subsequent shortcut cancels the previous save and starts one fresh attempt for its new target. `restoreFocusedMode` is a separate one-shot operation triggered by client binding or AX focus/window/title notifications; it never retries a failed save. There is no timer or periodic metadata polling. Failed reads and unconfirmed notifications preserve an explicit manual choice; a confirmed different control or client boundary discards it. Clear/disable invalidates the transient choice through the memory generation. Client, focus, consent and shortcut/app-rule revisions reject obsolete saves. An active app-wide English rule is removed synchronously when Control switches back to conversion. Hosts that omit focus notifications may retain the current mode until the next client/focus event. App rules remain editable choices, not shortcut locks. `ControlInputIdentity` hashes version-4 sorted JSON containing bundle ID, normalized focused-control metadata, the nearest ancestor with an explicit AX/DOM identifier and a window-to-focus array of nonempty exact `AXTitle` strings. Array boundaries and order prevent ambiguous concatenation. The focused control uses role/subrole and explicit identifiers; without those, sorted DOM classes or its immediate sibling index provide a fallback. Ancestor classes/positions and empty unlabelled layout nodes are omitted from the digest. Named scope identity and the full nonempty title sequence still contribute. Thus ordinary empty wrappers can be inserted/restyled without changing identity, while an unlabelled input’s positional fallback can still change when that input moves. The capture path must reach the current focused window. This generic policy does not use URLs, field values, selected text, sibling titles or coordinates; recognized browser bundles dispatch to the separate shared policy below. Identical effective metadata can share a key and changing a title/named scope changes the key. Unsupported identity falls back to a transient per-focus toggle, never silently to a whole-app rule.

`ControlInputReader` confines AX references and synchronous IPC to an actor. It observes focus/window notifications and path title changes through a main RunLoop source; the callback schedules a reread without transferring AX objects. There is no fallback polling; an unsuccessful read waits for a new explicit save or client/focus event. Every path node is visited and monitored even when omitted from the digest, so a previously empty container can acquire a meaningful title. Parent links, roles, secure/protected state and all titles are revalidated before publishing, with exact UTF-8 title comparison. Each request captures fresh structural metadata; cached references are used only for validation and observer management. `AXUIElementCopyMultipleAttributeValues` batches metadata/protection/title reads per node, decoding individual unsupported/no-value results as absent and rejecting other errors; providers without batch support use bounded individual reads. Sibling lookup runs only for an unlabelled input lacking DOM classes, not for layout wrappers. Traversal and identity budgets are separate: at most 128 path nodes, 32 nonempty titles, 1,024 UTF-8 bytes per title, 128 siblings for the input fallback, per-object 50-ms timeouts and a 250-ms read deadline. Cycles, incomplete paths, oversized data and failed validation skip recognition. These are work bounds, not measured latency guarantees. All reads remain off the key-event path. Process/client identity, epochs, permission and secure state are revalidated by the focus service. Changed keys advance transient context even when the host is reused; clear/off and stale focus reject pending writes. Generic `v4:` identities never fall back to earlier retained key versions. Confirmed context changes invalidate controller-local composition/candidates without inserting old spelling into a different context. Effective Direct Input guards cover conversion, candidate-choice learning and Return field learning. Window-wide App Learning sampling checks only the application-wide direct-input rule, independently of the focused area’s mode. Recognition is asynchronous and does not guarantee immediate first-key routing.

`BrowserControlInputIdentity` is the shared policy for explicitly recognized Safari, Chrome/Chromium, Edge, Brave, Firefox, Arc, Vivaldi and Opera bundle IDs (including listed preview channels). It runs before the generic encoder and produces `v5:` keys; non-browser `v4:` payloads remain byte-compatible. Page identities include the browser bundle ID, normalized HTTP(S) origins for every `AXWebArea` on the focused-to-window path, focused control and nearest explicitly identified ancestor below the closest web boundary. Origins lowercase scheme/host and omit default ports, credentials, paths, queries and fragments. Page/window/control titles and browser layout above the closest web area do not participate. A named control ignores empty layout wrappers. An anonymous control retains classes plus sibling positions and ancestor roles through the nearest explicit ID or web boundary; a missing/oversized positional fallback skips recognition. Browser chrome requires an exposed `AXToolbar` ancestor and has a separate payload kind with no website scope, so address-bar choices survive tab/title changes without matching web fields. Browser choices remain browser-local, not synchronized across browser apps. Same-origin frames with identical effective metadata may share a choice.

For browser clients, `ControlInputReader` bypasses structural caching and captures the complete bounded focus path twice within the existing 250-ms deadline, comparing the resulting identity and then rechecking focus/window, trust and secure state. This refreshes origins, IDs, classes and required positions even when the AX control/window references are reused. Browser paths do not read or observe titles; only web-area nodes request `kAXURLAttribute`, whose raw URL stays transient. Unavailable/non-HTTP(S) web origins, incomplete frame scopes, fields with neither a web area nor toolbar ancestor, or mismatched captures return no snapshot and cannot fall back to a generic browser key. No tab scanning, address-bar value read, DOM scripting, descendant traversal or network access is added. Background focus notifications, preference epochs and direct-input guards remain shared; missed notifications do not trigger periodic reads. Old browser `v4:` choices stay bounded/clearable but are not applied or migrated; other apps retain `v4:` matching. AX support and immediate navigation/first-key behavior require native checks.

`LanguageSettings` persists the default-off `typing.rememberControlDirectInput` switch and up to 1,000 SHA-256 keys under `typing.controlDirectInputKeys.v1`. Saving a Direct Input choice moves it to the end; capacity evicts the oldest saved key. Turning conversion back on removes the key. Off retains the keys; Clear deletes them and invalidates pending writes while preserving app rules and other consent. No raw control metadata is saved. `ApplicationPassthroughSection` presents this behavior as **English Mode** inside **Typing**, with an **Automatically Remember English Mode** switch, explicit Accessibility action, count/clear, **English Mode by Application** manager and shortcut recorder. There is no separate Direct Input sidebar page. English mode keeps the existing key-passthrough semantics, stored preference keys and privacy boundaries; ordinary conversion still queries both languages.

`ExperimentPermissions` uses a lazily created PermissionFlow controller for the two explicit Settings actions. Each action opens its own Privacy & Security pane and offers the running `Bundle.main.bundleURL` for the user to drag into the system list. PermissionFlow tracks the System Settings window for panel positioning and falls back to Window Server bounds when Accessibility trust is unavailable. SI disables PermissionFlow's optional Accessibility prompt and uses `AXIsProcessTrusted` and `CGPreflightScreenCaptureAccess` for nonprompting status checks. The app target pins PermissionFlow 2.11.4 and bundles its MIT notice. The shared Swift package has no PermissionFlow dependency.

`SIApplication` starts an AppKit application. `AppDelegate` retains one `IMKServer` for the process lifetime. `mac/Support/Info.plist` names the connection and the stable Objective-C controller class `SIInputController`; it declares a background input method with one input source and no mode dictionary. The bundle and source identifier is `com.caterm.inputmethod.si`, including the `.inputmethod.` segment used for InputMethodKit discovery. `TISIntendedLanguage` is `zh-Hans` so SI is discovered under Chinese, Simplified; its character repertoire still includes Latin and Simplified Chinese scripts. This system classification does not choose an active language inside SI. Showing Settings changes the process activation policy to accessory so the background declaration does not prevent displaying the settings window.

The local installer builds Release by default (`./scripts/install.sh Debug` explicitly opts into an unoptimized debugging build). Before building, it requires a unique valid Developer ID Application identity from the Keychain code-signing policy, optionally selected by `SI_SIGN_IDENTITY` (certificate name or exact SHA-1 fingerprint). It signs nested code and the staged app with that certificate and verifies the bundle before replacement. Missing/ambiguous identities and signing errors abort without an ad hoc fallback. No personal identity is stored in the repository. Local signatures omit secure timestamps and do not submit notarization requests; the designated requirement still uses the Developer ID identity rather than a per-build code hash. Changing signing identity/channel can require renewed privacy authorization, which remains managed by macOS. It calls `TISRegisterInputSource` after installing the signed bundle, then queries only SI's bundle ID (including disabled sources) and requires exactly one selectable keyboard input method. It never enables/selects an input source. `--check` performs only the verification query. Existing `com.caterm.si` installations are replaceable by the installer without retained backups. The local installer holds the old bundle in temporary staging for replacement-failure rollback, then removes it on success. `SettingsDefaults` deliberately retains the original `com.caterm.si` domain for punctuation, composition preferences and learning consent; archives remain at their existing Application Support paths. No consent is reset or inferred by the bundle-ID correction.

`scripts/reinstall.sh` explicitly opts into stopping the current user's exact-name `SI` processes with SIGTERM, waiting up to five seconds before SIGKILL and another bounded wait. It then delegates to the installer, retaining both running-process checks and temporary rollback without retained app backups. A restarted process can still cause installation to abort. It does not select/enable input sources or force logout; pending composition and unsaved learning may be lost when stopping SI.

`SIInputController` adapts key events to the core and maintains marked text in the client. It owns one `CandidateSelection` and one nonactivating AppKit `CandidatePanel` per client. Number labels, highlighted rows, keyboard navigation, Space confirmation, and mouse clicks use the same selection state. A composition starts collapsed with up to six choices per horizontal page. Available width can reduce this to one column. Expanding shows up to five rows of the same list at the fitted column count. Width and layout changes preserve the selected candidate; its displayed number follows its new column. Ending the composition resets expansion and scroll position. Row labels remain presentation data; only validated candidate text is committed. Objective-C callbacks lack Swift actor annotations. The UI callback boundary uses `MainActor.assumeIsolated` explicitly; this relies on InputMethodKit delivering those callbacks on the main thread. Non-Sendable Objective-C callback arguments are captured using narrowly scoped `nonisolated(unsafe)` locals, and the controller explicitly declares `@unchecked Sendable` while its mutable state stays main-actor isolated. This boundary must be exercised during manual integration checks.

`CandidateBoundaryReader` requests at most four UTF-16 units before the current marked range on Space/number/mouse acceptance. The controller uses the last spelling and caret actually sent through `setMarkedText`, rather than recomputing decoration from potentially refreshed candidates. When the host reports a valid marked range, the reader checks its length, any available caret, client, presentation/key revisions, configuration and secure/direct-input state, then reads only the committed prefix. It does not require a readback of the underlined composition. Attributed substring reads fall back to `string(from:actualRange:)`; a well-formed actual range covering the request is sliced in UTF-16 units, and extra returned text is discarded. If the host omits its marked range but exposes a document caret, the reader derives a possible range from the last sent spelling and caret offset, then requires an exact spelling readback and unchanged host ranges. A known marked range works without a reported selection; when both positions are unavailable the read is skipped. Unsupported ranges or stale state never authorize a guessed separator. `CandidateSpacing` adds one leading ASCII space when the actual submitted text starts with an ASCII English letter and the preceding host character exists and is not whitespace, including English, Han, digits, punctuation and symbols. Han text after an English letter also receives one leading space. This applies to mixed, prefix and explicitly confirmed literal choices; punctuation candidates remain undecorated. Existing whitespace, field starts and other output boundaries receive no space. Confirmation never adds a trailing space. Unsupported boundary reads submit without guessing a separator; secure input skips reads and direct input bypasses confirmation. The decoration is inserted once with the candidate, while learning receives only the original candidate bytes. Boundary text stays transient and is never logged, stored or sent.

`MarkedTextState` suppresses repeated host updates when the exact composition bytes and UTF-16 selection have not changed. Full candidate deliveries update the panel without restarting identical host marked text. Edits, caret movement and cancellation still send the required update; commit, deactivation and client changes clear the cache. Identical visible candidate identities retain their row views; unchanged row configurations avoid label/accessibility writes. Changed identities still replace rows so removed controls cannot confirm replacement text. For a visible panel, `CandidatePanel.fit` synchronously updates its size and row layout at the latest sampled composition anchor along with the new candidate text. Deferred placement resamples the inline start on every refresh; the intervening repaint no longer lays out new text in the old window width. An unresolved panel remains hidden until the composition start has usable geometry. Panel resizing finishes layout before display. These remove redundant refresh paths; automated state/view checks do not prove that a reported transient system window is eliminated.

The same client-local state retains the last marked presentation while awaiting
candidates. Only internal source cuts in exact, scalar-equal unchanged runs are
reused; cuts through replaced text are discarded. Explicit apostrophes and source
whitespace still suppress decorative spaces, and caret offsets are calculated
from the resulting UTF-16 display. Fresh results, including literal-only results,
replace provisional segmentation. Reset also clears it after cancellation,
insertion (including prefix confirmation), deactivation or a client change.

Inline spelling is sent as an `NSAttributedString` using `IMKInputController.mark(forStyle:at:)` with `kTSMHiliteConvertedText` over the full displayed UTF-16 range. This requests the system's thin, unselected underline instead of relying on a host's default attributes for a plain string. The style name does not confirm or convert the spelling: the existing `setMarkedText` selection, source buffer, display-only segmentation and `insertText` confirmation boundary remain unchanged. SI does not override the host's font, text color or background. Host autocomplete and exact native appearance still require integration checks.

Candidate panels additionally share one weak main-actor visibility owner. Activation or a current key event claims that owner and hides the previous panel; result delivery, timers, mouse callbacks and panel rendering cannot reclaim it. A late old-client deactivation cannot release a new client's owner. This shares only presentation ownership, never composition buffers or selection. The `activateServer:` override uses the existing main-thread IMK callback assumption, checked against the SDK declaration; actual callback ordering remains a native integration check. Per-controller presentation revisions reject work superseded by synchronous reentry during host marked-text, insertion and geometry calls.

`SIInputController` sends marked text before sampling the candidate anchor with `DispatchQueue.main.async`. Every candidate-panel refresh queries `attributes(forCharacterIndex: 0, lineHeightRectangle:)`. This IMK API is specifically intended for candidate-window placement; document `firstRect` geometry is no longer queried because a range-valid, on-screen response can still be vertically misplaced in a search field. The single inline query is bounded independently of spelling length. Geometry must be finite, intersect a screen and have at least one point of line height. Host calls revalidate client identity, presentation/placement revisions, ownership and direct-input state. An obsolete call cannot replace or restore an anchor. There is no pre-marking query, caret probing, line-overlap classification, character search or mouse fallback.

`MarkedTextState` stores the latest `CandidateAnchor` between refreshes. Each fresh sample replaces it; an invalid sample clears it and hides the panel until a subsequent refresh succeeds. Typing, deletion, segmentation changes, caret movement and candidate updates resample the current composition start. Prefix confirmation resamples the newly marked remainder's own start. Moving or scrolling the host is reflected on the next panel refresh; SI does not poll while idle. Full commit, cancellation and client/focus changes clear the sample. This replaces the former policy of freezing one screen position for an entire composition.

`CandidatePlacement` leaves a five-point gap below the sampled line. If the full panel and gap would cross the display's visible bottom edge, including the Dock, it places the panel above the line with the same gap. Resizing recalculates this against the latest sample before deferred resampling, so expansion can flip above and collapse can return below without changing selection. If neither side fits, vertical placement is clamped to the visible frame; panel height is capped to the display's full visible height. Horizontal sizing uses the remaining width at the sampled start, rounded down in screen points, with a hard 480-point minimum. When that minimum does not fit to the right, the window shifts left without changing the sampled anchor. A display narrower than 480 points retains the minimum width at the visible left edge, allowing right-edge overflow. Geometry remains in global AppKit points, without Retina scaling. Native search fields, initial geometry and callback timing still require host verification.

`CandidateSelection` passes the complete ranked list through the thin Swift `CandidateShortlist` adapter to `si_engine::presentation::shortlist` without inspecting system font coverage. Candidate availability and shortlist allocation do not depend on installed fonts. Numbers, Space, keyboard navigation and mouse selection use that same shortlist. Labels use the configured candidate font (system by default) and normal platform fallback; rendering does not filter candidate identities or change their exact committed bytes.

The public `si_engine::presentation` module owns final merging, canonical identity
comparison, exact/prefix ordering, pins and remembered-choice precedence, model
reward combination, coverage rewards, model-independent leader comparison and shortlist
budgets. Its borrowed `PresentationCandidate` metadata is independent of conversion
resources and platform UI. Calls return input indices and retained lexical evidence;
output text and confirmation/source boundaries remain in the original candidate.
No font queries, disk reads or session state are involved. The CLI's `--list window`
adapts conversion results through the same policy; full results remain available.

`RustCandidatePresentation` translates Swift candidates through the stateless C ABI.
Swift still owns consent, stored preference lookup, supplemental personal-vocabulary
and punctuation generation, exact source text, localization and UI state. The bridge
converts Swift Character spans to UTF-8 offsets before merging. Shortlist/leader
comparisons need only consistently ordered source spans. Borrowed strings include
explicit byte lengths, including embedded NUL; result handles own only indices and
metadata and are freed after copying. Invalid metadata falls back to supplied literal
rows in Swift. The app uses statistical ordering plus model rewards; the shared core's
coverage-adjusted mode remains available. Both modes retain the existing coverage
comparison when choosing among duplicate derivations.

Identity normalization uses `unicode-normalization` 0.1.25 from
[unicode-rs](https://github.com/unicode-rs/unicode-normalization), with its locked
`tinyvec` 1.13.3 dependency from [Lokathor](https://github.com/Lokathor/tinyvec).
These are small in-process Unicode utilities, distributed here under their
GPLv3-compatible MIT options. Their upstream MIT notices are preserved under
`crates/si-engine/licenses/` and packaged in `SIEngine/Notices/Engine/`.
Cargo builds the published sources directly; there is no generated vocabulary
or model data. Only complete identity comparison keys are normalized to NFC;
ASCII/basic CJK keys use the guarded borrowed path. Exact output bytes are
never normalized, including when combining marks join across token boundaries.

`InputCandidate.lexicalTokenCount` carries transient lexical evidence independently of identity, score and commit text. Deduplication preserves single-lexical-unit evidence when a stronger composed derivation shares an identity. `rankingScore`/`inputScore` retain base lexical scores; Swift resolves eligible learning/context records into transient statistical scores; Rust combines them with model and consumed-input coverage rewards. `InputSession.presentationScore` exposes the returned score or delegates its coverage calculation to Rust. Keeping coverage outside the decoders leaves same-span terminal/prefix beam selection and source/output alignment evidence unchanged. Prefix preferences retain their full capped bonus and never use pending spelling. Punctuation variants embed only the prefix's lexical/preferences score, so coverage is added once during their own merge. Exact personal pins retain their explicit override.

The Rust presentation policy supplies a 27-choice ordinary budget including exact literal input, plus independently pageable generated exact Chinese dictionary characters. Constructed sentences, multiword prefixes, spelling corrections and completions qualify only in the original first four ranked positions. Lower-ranked whole results do not fill spare slots, including for long compositions. Retain the literal, punctuation and up to nine exact words including prefixes and personal phrases. Chinese dictionary characters and punctuation do not consume the word budget. The Rust shortlist keeps every retained nonliteral candidate in engine order with no language reservation and places the literal last. The macOS window then applies the [quick command](#quick-commands) rule. Both layouts, number shortcuts and mouse actions use the same client-local shortlist. Base lexical scores, coverage rewards, search bounds, committed bytes and candidate identities are unchanged by this presentation restriction.

Constructed choices within the original four-choice head remain eligible
regardless of output length, script or whitespace. The macOS layout measures
actual candidate-button widths against the remaining screen width and reduces
the page from six columns down to one before truncating an oversized single
choice. Off-page candidates remain in the same client-local shortlist for paging
and expansion; fitting never removes a candidate or changes its ranking or commit
text. Exact words, explicit personal phrases and Chinese dictionary characters
keep their existing rules. The full engine/Settings result set remains independently available.

This policy inspects existing candidate metadata only. It adds no score-gap,
word-frequency eligibility, contextual-support or completion-stem filters, and
needs no additional decoder/bridge evidence. Lexical scoring, field-context
adjustments, enabled-language identity and source/output bytes keep their existing
contracts. AI ranking continues to affect incoming order, while the
window applies its display limit and exact command placement. UI state remains per client.

The controller consumes navigation and number-selection events while composing. `CandidateSelection.action` maps the first Down Arrow while collapsed to expansion without advancing selection, and otherwise maps event key codes/characters to moves or numbered choices; digit lookup reads the active row at its fitted one-to-six column count. Left/Right selects in the collapsed strip and changes columns when expanded. Expanded Up/Down moves by one row across the entire list and scrolls just enough to keep the active row visible. Page Up/Down moves one row when collapsed or up to five rows when expanded, preserving the column where possible. There is no `IMKCandidates` instance or dependency on its selection-key display, identifiers, or callbacks. Out-of-range row numbers do not commit another candidate. Shortcuts retain literal passthrough, and outside composition these keys pass through. Candidate edits/reset invalidate the previous selection. Mouse buttons return candidate identities and use the same current-candidate validation/learning path as digit keys.

The panel never becomes key/main, preserving the host's input focus. The package's `SIPresentation` target compiles the same selection, positioning and AppKit view sources.

`CandidateStyle` pairs a neutral background with the solid AppKit control accent and emphasized selection text colors. By default the selection is blue with white text and numbering. The active row uses a subtler accent tint. The system Increased Contrast preference strengthens the card border and outlines the selection. The panel has a hard 480-point minimum width, shared by content measurement and final window placement through `CandidatePlacement.minimumWidth`. The default 36-point-high strip lays out up to six 28-point candidate buttons horizontally and reserves a trailing expansion chevron with a subtle divider. Each button keeps a compact gap between its number and candidate labels and fits its full text and source symbol, without a fixed per-cell width cap. Extra window width does not stretch compact buttons. `CandidatePanel.fit` tests six down to one column against the greater of 480 points and the width remaining from the sampled anchor to the visible right edge. `CandidateListView.fittingPageSize` uses the same button measurements and expanded viewport as rendering, including numbers, source hints and the chevron. Measurements are reused within a fit pass. It reduces the column count before truncating a single oversized choice. AI prediction text has its own truncation and does not reduce candidate columns. Text-cell insets are included in width measurement; labels with too little room to draw a complete glyph hide rather than clipping through a symbol. Full text remains in accessibility and tooltips. Expanded mode displays up to five rows of one to six candidates from a continuous vertical list. `CandidateSelection.visibleRange` is the active numbered row. `displayedRange` is the visible portion of the list, and only those candidates have button views. Retained Chinese characters can extend the list beyond the ordinary 27-choice budget. Each row repeats numbers 1 through its fitted column count; only the active row has full-strength numbers and a row highlight. Mouse buttons retain identities across every displayed row, and accessibility help identifies the row and column. Expanded natural width uses the widest visible candidate in each column, including number/source spacing, so lower rows can widen the window beyond the compact strip. All rows share the fitted column origins and widths, including on narrow screens. The shared columns reserve a minimum number/glyph budget before sharing extra width. Cell content and selection backgrounds fit the candidate within its column rather than stretching short words across a wide slot. Number/text insets follow the shared column width to retain vertical alignment. Tight cells reduce padding and hide source icons while retaining full tooltips/accessibility; preferred widths remain independent of constrained icon visibility. `CandidateSelection.setPageSize` reflows page/row ranges and navigation strides while preserving the selected identity and complete shortlist. Digit keys, mouse rows, highlighted numbering, accessibility row/column descriptions and layout all use this same count. Fitting runs during synchronous rendering and again at the freshly sampled composition anchor before display. `CandidatePanel` measures against that same width budget before placement. Right-edge adjustment moves the window rather than changing the sampled composition anchor. The collapse chevron stays at the top right. Ordinary word language descriptions are hidden visually; punctuation variants show small E/C badges immediately after the text in both layouts, and their literal fallback shows A (As Typed). Personal and literal hints use the same small symbols in both layouts. Verbatim spans have no visible source symbol; their descriptions remain in tooltips and accessibility labels. Prefix consumption and full source descriptions remain in tooltips and accessibility labels. Language identity, full text, exact consumed-input descriptions and selection state remain available in accessibility labels and tooltips. Both layouts render each completed synchronous result with visible shortcut numbers, the same selection and immediately available controls. Wheel and trackpad gestures leave the candidate selection and scroll position in place. Clipping labels never changes committed text.

`scripts/generate-icons.swift` produces `InputSourceIconTemplate.tiff` on a 16-point canvas with 16×16 and 32×32 pixel representations. The rounded badge is opaque, while the SI glyphs are cut out with destination-out blending. `TISIconIsTemplate` is true, allowing macOS to tint this alpha mask for menu-bar appearance and selection without flattening opaque lettering and background into a solid block. There is no separate alternate color bitmap. The new resource name distinguishes it from the former full-color assets; installed sources retain their identifiers, connection, and language settings. Core Text glyph bounds, rather than the font's full line box, determine centering. Both representations carry the same logical size, avoiding a 32-point icon in system input-source rows. Resource previews and bundle checks do not establish actual menu-bar rendering; verify the installed update in the login session.

App Sandbox is disabled because the legacy InputMethodKit server uses interprocess connections with text clients. Accessibility requests are confined to explicit Settings actions. SI does not request Input Monitoring or install a global event tap. `LSUIElement` keeps the input-method process out of the Dock. Closing Settings does not terminate the server.

`LanguageSettings` is main-actor-isolated and observable. Its `enabledLanguages` always returns English and Simplified Chinese, without reading or writing the retired `languages.english` and `languages.simplifiedChinese` preferences. Existing saved false values cannot disable either language. The core and Rust language identities, mixed decoding, learning/history metadata and resource formats are unchanged. Other typing preferences still use the stable `com.caterm.si` defaults domain. The app keeps punctuation candidates off. Missing or invalid composition policies select Smart Confirmation, independently of the Smart output style. Saved policies remain selected. Settings take effect when the next key event refreshes a composition. Shift and Caps Lock do not select a language mode.

The Release input menu exposes Settings, Open Secure Notes and Check for Updates, without language checkmarks or language selectors. Direct-input application rules still take precedence over conversion. The input source retains its bundle/source identifier and connection name when moving discovery from English to Chinese, Simplified. The installer and registration checker require `zh-Hans` as its primary language. Existing installations may need System Settings reopened or a logout/login to refresh cached registration; neither script changes enabled/selected input sources.

The Settings window uses a sidebar and a scrollable detail pane. General Settings contains the Appearance page with its existing display-language and theme controls. Search matches page names and common setting labels in the current interface language and English. The visible page binds to the existing settings models. English mode, automatic memory and application rules share the Typing page; their localized search terms also resolve there. Typing, personal data, optional permissions and software updates have separate pages, and their existing management sheets and confirmation actions remain attached to their controls.

The Xcode Run scheme passes `--settings`; normal system launches keep the process in the background. The installed app exposes Settings through the input menu and on reopening the app. On first creation, `AppDelegate` attaches the default hosting controller and retains the pointer display, falling back to the main display. As the Settings window delegate, it waits until the normal first resize gives the content a nonempty layout rectangle, then reads `window.frame`. The origin is the retained display’s visible-frame midpoint minus half the actual window width/height, including the title bar. Clearing the retained display makes positioning one-shot; reopening or resizing the retained window preserves its chosen position. No `setContentSize`, forced SwiftUI layout, hosting sizing override or initial-focus assignment is used.

### Debug AX inspection export

`AXDataExport.swift`, `AXExportFocusState.swift` and the input-menu item/selector are guarded by `#if DEBUG`; Release contains no exporter implementation or menu action. The restored IMK selector uses the same documented main-thread callback assumption as Settings and updater actions. The explicit menu action captures the non-SI foreground process identity and starts an actor-confined traversal. Existing AX trust and nonsecure input are required without prompting. Before traversal, the worker waits for three matching focused-window/control samples 100 ms apart, with at most ten samples, to allow the input menu to dismiss. Every sample revalidates the original process and secure-input boundary. Once settled, focus changes abort rather than adopting a new window/control or restarting capture. The process launch identity and focused window/control references are revalidated during traversal and before serialization is saved. App identity failures and focus failures produce distinct errors. No typing, focus notification, startup, learning or AI path triggers an export. Shutdown cancels outstanding export work without opening Finder/error panels.

The worker exports version-2 `SI-AX-Export` JSON with up to 5,000 same-process nodes, 1,024 collection values per attribute, 256 names per node, 262,144 UTF-8 bytes per string, 8 MiB total text, 100,000 attribute/value operations and 20 seconds of traversal. Each AX object has a 200-ms messaging timeout. Limit hits are listed as truncations; a serialized file over 32 MiB is rejected. These bounds do not make the live traversal atomic. Attributes can contain raw app text and metadata; secure/protected nodes and unknown protection states are redacted. Parameterized attributes/actions are listed but never invoked. `elementHash` and reference IDs support in-process comparison only. The worker creates `SI/AXExports` with mode 0700 and each JSON with mode 0600 before writing, removing a partial file on write failure. Completed files remain until manual deletion and are excluded by `SI-AX-*.json` in Git. Finder reveals a successful result; export data is never logged, trained on or automatically transmitted.

## Software updates

`AppDelegate` retains one observable, main-actor `AppUpdater` for the process lifetime and passes it to Settings. IMK dispatches the input-menu selector to `SIInputController`, which forwards it to that same instance. Both menu availability and the forwarding callback use the existing main-thread callback assumption; no client/composition state is shared with the updater and no additional unsafe isolation escape is used. This follows the installed SDK's `doCommandBySelector:commandDictionary:` contract rather than relying on an NSMenuItem target surviving the system menu bridge. Sparkle's KVO availability is delivered through a main-actor task, and the action rechecks the live updater before starting a check. Closing Settings does not tear down either the updater or `IMKServer`.

The app target alone links pinned Sparkle 2.10.0. Core/storage/package tests have no network or updater dependency. Only Release builds at `~/Library/Input Methods/SI.app` start Sparkle; Debug and uninstalled copies explain the disabled action in Settings. `SUEnableAutomaticChecks`, `SUAllowsAutomaticUpdates`, `SUAutomaticallyUpdate`, and `SUSendProfileInfo` are false. A user-initiated check uses the standard Sparkle UI, validates the EdDSA archive signature before extraction, and requires the user's install choice. Normal termination still flushes learning and phrases before replying. The app-bundle update replaces SI in its existing location and restarts it; native input-source recovery and host/focus behavior still require manual verification.

`SI_UPDATE_ARCH` defaults to `universal`; packaging explicitly sets it to the selected architecture and sets `SI_UPDATE_FEED_URL`. The resulting `SUFeedURL` points to SI's separate `si/channels/mac/stable-<arch>.xml`, so a Universal installation stays on the Universal channel on either CPU. No input text, phrase content, learning data or host-document content is supplied to Sparkle. Its update preferences remain separate from the existing language/learning domain. See [privacy](PRIVACY.md#software-update-requests).

## Distribution tooling

`scripts/package-dmg.sh` and `scripts/release.sh` share `scripts/release.py` and the existing SI Xcode target. Packaging builds Release for Universal or a selected architecture, signs a staged copy including Sparkle's nested helpers, and wraps it in a native Installer package inside the DMG. `scripts/installer/Distribution.xml` restricts installation to the current user's home domain and requests `RequireLogout`; macOS Installer owns the final Log Out button and normal save/cancel handling. Its preinstall script rejects a running SI or foreign bundle and lets native Installer replace existing SI without creating an app backup. Bundle relocation is disabled so other built/installed copies cannot redirect the payload. Native strict-ID matching is disabled only to permit the legacy `com.caterm.si` migration; preinstall explicitly permits only that ID and the current SI ID. Publication also notarizes/staples the app and produces an app-only update ZIP signed with Caterm's existing Sparkle Keychain identity; it never routes the home-only pkg through Sparkle's privileged package installer. Publication requires Application/Installer signing, notarization and a clean checkout, includes corresponding committed source, and verifies anonymous R2 downloads before conditionally promoting the independent SI JSON channel and then the Sparkle XML feed. The XML uses `CURRENT_PROJECT_VERSION` for comparison and `MARKETING_VERSION` for display. Cached archives have their EdDSA signature rechecked. Downgrades, same-version conflicts and competing conditional writes are rejected. All build/release files stay under `.build/` by default. Running packaging does not install, launch or log out; installation/logout requires the user to run the package and click through macOS Installer. See [RELEASING.md](RELEASING.md).

New publications increment the Xcode patch/build metadata after preflight and commit only that version file, keeping the built app and corresponding source archive tied to the same revision. An architecture-local pending marker under `.build/` preserves the chosen version for failure retries. Successful publication clears the marker; `--no-bump` explicitly reuses the current version for another architecture or a retry without local state. Dry-run/local packaging do not mutate versions or Git history.

The independent static website reads the two architecture-specific public JSON channels in the browser on each page opening, including persisted browser-history restoration. It validates all three download assets before updating a card and retains a labeled saved fallback on failure. These metadata requests omit credentials and referrers, require public-bucket CORS and never involve input-method data. See [website downloads](WEBSITE.md#live-release-channels-and-fallback).

After artifact, JSON channel and XML feed public verification succeeds, publication prunes R2 to the latest five numeric versions per architecture under the configured release prefix. Newer uploads, other architectures/products and channel files are excluded. Cleanup lists all pages before deleting old artifacts in bounded batches, checks per-object errors and keeps pending retry state on failure. See [R2 retention](RELEASING.md#r2-release-retention).

DMGs use compressed UDZO with an explicit HFS+ filesystem. This avoids inheriting APFS from the staging volume and its reproduced source-folder image-sizing failure; see [DMG troubleshooting](RELEASING.md#dmg-creation-reports-no-space).

## Offline model experiments

The standalone `si-neural` crate loads exported FP32/FP16 weights to run both models
locally. Rust owns Unicode-scalar tokenization, pre-normalized attention,
encoder/decoder generation and conditional candidate scoring. On macOS it uses Accelerate matrix multiplication and the portable implementation provides
a reference without platform libraries. Model exports and parity checks are
described in [the model workspace](../llm/README.md#rust-inference-prototype).
The generator takes explicit syllable paths and optional preceding text. The
character scorer uses a bounded trie to reuse common candidate prefixes.
`corpus/prepare_raw_text.py` extracts sources into versioned
`chinese/prepared/raw-text-v2` bundles. Six archives retain their existing pins;
local SI TXT, the manifest-pinned dialogue download, and optional Chinese
Chatbot Corpus files are independently snapshotted and verified. `readers.py`
owns the shared archive readers. `local_sources.py` owns SI and dialogue
parsing, and `chatbot_sources.py` reads the eight upstream chatbot layouts. OpenCC
t2s runs before output line accounting; original source bytes and origin IDs
remain unchanged. SI conversation boundaries and dialogue dataset/split/turn/
parent metadata survive in line-range sidecars. Existing output identity includes
input, code and normalization. Dialogue preparation skips LCCC-base because
the pinned LCCC source extracts it separately.
The `corpus/prepare_si_raw_text.py` entry point uses the same extractor to
prepare the three local collections under `chinese/prepared/si-corpus`.

The repository tracks the application dictionary CSVs. The Rust
resource tools prepare snapshots separately from the app build.

`eval/recall/test.jsonl` contains authored recall queries for Rust full search.
Its reports retain every returned candidate before model and window filtering.
`eval/ranking/context.jsonl` and `eval/ranking/context-free.jsonl` use fixed
candidate pools for separate character-LM evaluation. Context contrasts keep
the input and candidate order identical while reversing the preferred output.
The [eval guide](../eval/README.md) documents the execution and provenance.

The 2026-11-26 regression revision archives 27 observed Qwen mismatches and
their eight contextual partners, then adds 30 reviewed complete-composition
cases, including `bazhegezuowan → 把这个做完`. The resulting ranking suites have
442 contextual and 543 context-free queries after the follow-up `chijisuan`
four-candidate addition. The pinned review archive can
reconstruct the previous dataset bytes; scores remain tied to their revision.
The additions record actual decoder alternatives and explicit reference
injection, so their isolated-scoring results do not establish decoder recall.
This user-directed post-evaluation revision is not an independent held-out test.

`eval/ranking/test.jsonl` preserves the historical 220-query suite. It stores authored exact
source/target pairs, category/template families and bilingual configuration,
without candidate snapshots or a train/dev split. The reproducible standard-library
generator uses explicit newly authored text/readings and a fixed seed; it imports
no old evaluation or training data. Every semantic/template family is limited
to two representative cases; no global count is filled with slot substitutions.
Documented regressions, six requested English hard cases and 100 short Chinese
cases covering homophones, word segmentation and syllable boundaries are
recorded explicitly. Candidate generation belongs to the
engine under evaluation; missing targets remain in metric denominators. The
existing `SICandidateExport` protocol exports the first 32 eligible complete
nonliteral/noncompletion dictionary-only bilingual results. The helper scorer
reports exported-pool recall, Top-1/Top-5, MRR, categories and a family macro; it
measures the exported pool. Independent annotation and model-corpus overlap
audits remain open. [Dataset and commands](../eval/README.md)

`llm/reranker_small/` implements an independent 7,419,392-parameter causal character-LM baseline: four width-256 pre-norm blocks, four heads, 1,024-wide FFNs, tied embeddings and 256-token context. Its explicit preparation imports verified raw public sources through package-compatible corpus readers, retaining articles/paragraphs, punctuation and English word spaces. Source/group hashes keep Wikipedia pages and conversation turns together; normalized document deduplication and exclusion of cross-split long-paragraph copies reduce exact leakage. Training-only vocabulary, byte fallback and immutable token/window arrays preserve text without joining documents. FP32 training supports strict CPU/MPS resume with RNG/cursor state; CPU is tested bitwise and MPS weights within measured numerical tolerances. Token-loss evaluation, supplied-candidate scoring/benchmarking and inference-only export are separate commands. Bounded validation uses a fixed permutation across source windows. The local 30,000-step checkpoint supports explicit offline Core ML export; the Rust runtime uses the separate FP32 export. Pinyin generation remains an offline experiment. Hard-negative ranking fine-tuning and quantization remain separate work.

The [small reranker chat preset](../llm/reranker_small/README.md#chat-continued-pretraining) sets per-source and per-subcorpus training token quotas, reuses the parent tokenizer and keeps exact parent documents in their original splits. It verifies the local `dialogue` and Chinese Chatbot Corpus extracts, preserves their upstream splits and carries their attribution into the bundle. A new AdamW run starts from compatible model weights and records the parent checkpoint identity. Strict resume still restores optimizer, RNG and cursor within the same run. The local SI continuation also accepts verified SI conversation extracts, applies full-source selection without token quotas, and checks exact split boundaries against the parent and explicit ancestor datasets.

The [unused-chat continuation](../llm/reranker_small/README.md#continue-from-chat-v2-on-unused-public-chat)
scans the public chat sources without source quotas. An opt-in preparation policy
excludes parent/ancestor exact texts, source/conversation groups and exact long
paragraphs from all old splits using a temporary SQLite history index. It starts
from chat-v2 weights in a separate run. An opt-in single-pass training limit
derives the update ceiling and schedule from the actual window count, permits a
partial final update, and prevents wrapping into another epoch. Cumulative token
budgets allow explicit staged resume within that pass. These overlap checks do
not establish semantic uniqueness or human-reviewed corpus quality.

`llm/` groups model families into `reranker_small/`, `reranker_large/` and `pinyin_to_text/`. The converter and small offline LM framework are implemented. The [large reranker](../llm/reranker_large/README.md) now provides a 15,592,320-parameter character student: seven width-384 pre-norm blocks, six attention heads, GELU FFN 1,536, 8,192 vocabulary entries, 64 learned positions and tied embeddings. Its explicit offline stages accept reviewed grouped documents and source-linked candidate pools, fit the tokenizer on train only, pretrain a student, cache local Qwen2.5-0.5B Base candidate scores and distill into a separate run. Teacher scores use summed conditional token log probabilities. The legacy student objective uses a per-scalar mean; the separate App v4 and sequence-KL paths below preserve summed conditional/BOS inference. Temperature and loss weights are configurable. No token-vocabulary alignment is required. Final-test pools are not teacher-scored during cache preparation. Checkpoints bind the model, code, tokenizer, LM data and teacher cache; Python/Rust exports retain both source and teacher provenance. Tiny CPU tests cover synthetic losses, exact resume and shared Rust scoring parity. Local MPS distillation and retention experiments are recorded in offline reports; they do not establish representative ranking quality. The app offers the packaged FP16 weight edit under Typing. CUDA training and pause-time scheduling remain unverified or unimplemented.

The student's explicit `prepare-data.sh` command streams existing `raw-text-v2` text and document metadata, verifies full hashes/ranges and source notices, groups conversations/pages, preserves provided splits and hashes previously unsplit groups into 97%/2%/1%. Defaults target 60% Chinese dialogue, 35% Chinese Wikipedia and 5% Chinese technical prose. A provisional train-only tokenizer estimates whole-group quotas; a final tokenizer fits selected train text only, with actual source/token/fallback counts reported separately. Duplicate held-out text takes priority over training copies, and selected cross-split exact paragraphs exclude conflicting whole groups. SQLite holds the disposable source index. The command stages and publishes a ready LM bundle atomically, retains audit/provenance records and never invokes training. Only synthetic snapshots have exercised this adapter; formal corpus preparation remains user-invoked work.

The independent `scripts/prepare-extra-data.sh` entry point prepares another
public LM batch with the parent tokenizer unchanged. A disposable SQLite index
excludes all prior train/validation/test document identities, source groups and
normalized paragraphs of at least 32 characters, then samples remaining groups
under the same split seed and mixture using exact frozen-tokenizer quotas.
It retains source notices, exclusions, parent identities and actual counts.
Training quotas are strict; explicit `--allow-heldout-shortfall` retains and
reports validation/test category deficits without backfilling, reusing old
text or allowing an empty split. Its implementation is outside the
trainer's hashed module set, so preparation can run alongside an active run.
The new bundle has its own identity; changing an active run's data is still
rejected by strict resume. Semantic near-duplicate detection is not implied.

The separate `scripts/continue-pretrain.sh` entry point initializes a new
pretraining run from a matching student and a frozen-tokenizer additional
batch. Explicit exclusions must cover every known ancestor dataset. It copies
weights only, resets AdamW/RNG/counters, retains the parent checksum and lineage,
and caps training and its schedule at one pass over actual windows, including
a partial final update. Defaults use peak LR 3e-5 with short warmup and cosine
decay. This entry point binds its own code plus the shared implementation for
strict resume and leaves the original trainer's code identity unchanged.
Its checkpoints use the existing pretraining/evaluation/export format. A
read-only CPU compatibility mode performs no updates and creates no run.

Distillation can explicitly initialize from such a continued checkpoint using
`--init-data` alongside the selected weights. It verifies the source manifest,
recorded continuation lineage, ancestor exclusions and exact tokenizer bytes;
the LM ancestor of the existing candidate cache must be in that lineage.
Initialization copies weights into fresh AdamW state and preserves the source
manifest and parent hashes in checkpoint/export metadata. Candidate dataset
identities and teacher scores remain unchanged. Strict resume is unchanged.
`distill.sh --check-only` checks compatibility on CPU without creating a run or
optimizer. The selected `distill-pilot.sh` wrapper uses the archived 19,167-step
additional-corpus model with the previously scored 10K/500 pilot pools in a
separate 1,000-update run; invoking the wrapper is the explicit training step.

The App-aligned replacement uses `prepare-app-teacher.sh` and `distill-app.sh`.
Rust exports ordinary whole-input pools, punctuation fragments, statistical
scores and a model mask using the same eligibility predicate as live conversion.
Teacher and student both compute bounded bit-valued conditional-probability
or BOS summed-score differences at weight 0.8, then add them to the statistical
scores for listwise KL. The `si-app-model-adjustment-v4` protocol rejects older
per-scalar reward, contextual-lift and zero-adjustment-outside-pool caches; matching
caches must be regenerated explicitly. Contextual student scoring needs no
unconditional inference pass. Native exports carry both the inference mask and
the ordinary-whole adjustment mask. Unscored ordinary whole candidates receive
the lowest pool adjustment, while exempt paths retain their base scores. Conditional and BOS teacher
likelihoods, native resource/config snapshots and the exact score mapping are
retained in a new cache; legacy caches cannot be mixed with that protocol.
The App and new offline preset both permit 16-token candidates. Native component
parity uses `si-cli model-adjustments`; full conversion accepts `candidates
--model`. The lower-level `si-neural rank` rejects App-tagged exports rather
than silently applying its legacy mean-score policy. No app installation or
host/personalization validation is implied by offline training.

The independent sequence-KL experiment keeps this App v4 inference contract
but trains on untruncated, unique candidate sequence logits in bits at the
same 0.8 weight. It omits statistical scores from the candidate KL and retains
the observed-span auxiliary LM loss. This avoids the hard inference cap's zero
gradients; it does not alter Rust ranking. `prepare-sequence-kd.sh` verifies and
filters the existing teacher cache to active model pools, preserving raw scores,
notices, split assignments and unscored final tests. Its derivative freezes a
hashed Python runtime/config. `distill-sequence-kd.sh` explicitly initializes
from the archived 19,167-step pretraining weights with fresh optimizer state;
`--check-only` creates no run or optimizer. Sequence-KL validation is not App
ranking accuracy; checkpoint promotion still requires exact native ranking
and broad LM retention checks. See the [experiment commands](../llm/reranker_large/README.md#sequence-kl-with-unchanged-app-v4-inference).

A separate `prepare-coverage.sh` stage mines source-linked, same-spelling
training contrasts from train-only documents for diagnosed error patterns. It
excludes legacy regression queries, close lexical duplicates and previous
teacher-cache source groups. Newly authored score-blind validation reserves
sixteen confusion families and their lexical surfaces outside the new training
cases. It seals cases before any model inference, keeps pending text-only
review separate and never assigns human-review status automatically. The
unscored `si-coverage-cases-v1` format is deliberately separate from a scored
teacher cache. Training, teacher scoring and validation review remain explicit
later steps. Original regressions remain diagnostics rather than independent
generalization evidence; lexical guards do not certify semantic novelty.

The optional matched replay experiment freezes the same sequence-KL training
data and initialization for no-replay and 25% old-LM-replay arms. Replay samples
only old training windows, records target-token quotas separately from mean-loss
weights, and checkpoints its sampler with optimizer and accelerator RNG state.
Selection uses strict native fused top-one improvement on the sealed synthetic
development intentions plus an old-LM validation increase below 0.1 nat; six
unsuccessful checks trigger early stopping. Step-zero weights remain a valid
fallback. The old regression does not select checkpoints. This is an offline
experiment, not a model-promotion policy or evidence of independent human
accuracy; the new intentions still need human review. See the
[replay commands](../llm/reranker_large/README.md#matched-lm-replay-experiment).

The Large workspace's separate `scripts/retention.sh` registers cumulative
authored JSONL batches with explicit answers, provenance, families and splits.
Preparation freezes the entire catalog, native candidate pools, a verified base
bundle, disjoint old-score pools, config and runtime. Training updates only the
top two blocks by default, combines new-target margins with old relative-score
and first-choice preservation, and grows its schedule with the number of new
examples. Each shuffled pass visits every train row; hard cases receive earlier
priority without replacement. Checkpoints retain optimizer, both sample cursors
and RNG state; resume executes the frozen runtime and cannot absorb catalog
changes. Train/validation checks select eligible native FP16 snapshots; test
evaluation and attributed inference export are separate commands. Export does
not promote or install a model. This workflow never infers labels from observed
submissions. Its recovered initial test intentions
were evaluated before catalog adoption and are not blind gold. It preserves old
candidate scores directly rather than reproducing the original pilot's generic
LM replay. See [cumulative retraining](../llm/reranker_large/README.md#retrain-with-cumulative-authored-examples).

The independent `scripts/prepare-distillation.sh` producer adds pinned local SI
dialogues without changing that LM bundle or its tokenizer. It retains selected
external documents in the pool's checksummed metadata registry. Dictionary-derived
unreviewed readings feed a persistent Rust `si-cli candidates --request-format
context-tsv` process, with independent context on each request and no neural
reranker/user profile. The default spelling-only CLI protocol remains unchanged;
TSV requests contain `spelling<TAB>context`, with empty context meaning unavailable.
Sampling covers omitted/short/long context, short/long target spans, partial
input and single-letter substitutions within deployed scoring bounds. Group,
exact-paragraph and query overlap checks protect split boundaries; semantic
near-duplicate independence remains unverified. SQLite retains committed
document work for explicit resume, and atomic pool publication retains source,
sampling, resource hashes, actual case distributions and target coverage.
Teacher caching/export carry this metadata forward; no gold labels or missing
targets are injected. Only authored synthetic fixtures validate this producer.

Existing converter modules, data/configs, prepared datasets, runs and reports are relocated together, with Python module bytes and checkpoint/data identities preserved. Shared dependencies and `.venv` remain at the workspace root. Compatibility imports plus the `scripts/` and `configs/` links resolve the same conversion implementation; explicit converter commands use `llm.pinyin_to_text.*`. The small reranker's FP32 export supports offline character scoring. Representative ranking quality remains unverified.

The corpus acquisition also supports the latest complete official Chinese Wikipedia current-article dump. Explicit `wikipedia --latest` resolution checks completion metadata, pins a dated URL, verifies the official SHA-1 and records a local SHA-256. The full raw archive retains original simplified/traditional wikitext; streaming preparation selects namespace-0 nonredirect pages and retains page/revision URLs, with Wikipedia's CC BY-SA 4.0 terms kept separate. Existing prepared bundles validate against their own frozen source locks so adding/updating a source does not invalidate historical runs.

The Chinese corpus pipeline extracts full text from pinned public archives and
explicit local collections. It keeps the source locks, text/document ranges and
attribution together. The lexical reading exporter uses the maintained Chinese
CSVs. [Corpus preparation and reading export](../corpus/README.md)

`corpus/english.py` independently acquires and prepares the reviewed English dialogue collection: PersonaChat/ConvAI2, BST, Topical-Chat, Taskmaster 1/2/3, ABCD, SGD and selected English OASST1 messages. It reuses checksum/staged-directory utilities without applying the Han cleaner. Publisher source bytes and full terms are pinned; preparation retains exact selected utterances, original turn/source identity, collection method and existing split membership. Missing upstream assignments stay explicitly unsplit. Alternate ConvAI2 speaker views and non-dialogue metadata are excluded; OASST1 keeps parent edges rather than inventing linear adjacency between replies. Source-separated immutable JSONL bundles carry copied attribution, hashes and measured selection counts. The verifier recounts the whole bundle against its frozen lock. These are acquisition artifacts, not a mixed training dataset or a runtime ranking change; future training still needs deliberate source selection and a broader overlap audit. See [the English guide](../corpus/english/README.md).

`llm/` is a separate Python/PyTorch spelling-to-text framework. Its default is a randomly initialized 19,711,488-parameter encoder-decoder with four encoder and four decoder layers, width 384, eight heads, feed-forward width 1,536 and vocabulary capacity 8,192. The initial budget is 2,000 FP32 steps with batch 16, accumulation 1 and activation checkpointing off. The production Rust candidate engine remains the default macOS path.

The default [syllable CSV collection](../llm/pinyin_to_text/data/syllable-csv/README.md) has 96,000 training, 2,000 validation and 2,000 test rows. Each row provides continuous Pinyin, a target, optional preceding text and an explicit syllable path. A separate deterministic materialization selects lexical rows and contextual cuts from the pinned Chinese dictionary, keeping normalized input/target groups together. The second batch adds 50,000 examples with spellings and targets absent from the first batch. Data preparation checks the declared split membership, syllable reconstruction and model limits, deduplicates within each split and freezes source bytes and hashes with model-ready JSONL.

The encoder separates preceding text from the space-separated syllables with a source-only token. The source and target limits are 96 and 32 tokens. Offline inference batches up to three paths, merges hypotheses by normalized beam score and preserves exact literal fallback. Evaluation keeps references separate per context and shares the annotated paths for a spelling. The held-out rows share the training dictionary's source. Production segmentation and natural sentence quality need separate evaluation. [Contextual Pinyin guide](../llm/pinyin_to_text/README.md#contextual-pinyin-experiment)

The tokenizer fits training rows only and preserves unknown Unicode through UTF-8 byte fallback. Training reads train/validation only; explicit held-out candidate evaluation can additionally use a frozen external CSV benchmark's selected split. Checkpoints retain optimizer/RNG/batch position, and inference export omits training state. Prepared artifacts are ignored by Git; maintained CSVs are source files. Setup, prepare, train/resume, validation/test, inference/export and smoke scripts use the same isolated environment. Each ordinary stage script has defaults from `llm/scripts/defaults.sh` and invokes only its own task; `data.sh` aliases preparation and `run.sh` aliases training. They share explicit versioned data/run/report paths. Setup and separate candidate evaluation/export require their own invocations; training retains its periodic validation loss and checkpoints.

Old datasets, generator code, configs and smoke artifacts were removed. Previously trained weights/run records remain usable for inference/export, but their deleted prepared data and compatible runtime are not available for resume. New CSV training uses a new experiment with strict dataset/config/code identity checks.

The model's MPS path materializes full encoder/cross-attention masks to avoid a reproduced PyTorch 2.6 shape assertion, preserving padding and causal constraints. Numerical CPU/MPS comparisons and varied-length validation cover that repair. MPS activation checkpointing also explicitly replays per-layer accelerator RNG state: the pinned PyTorch version otherwise skips MPS RNG capture, producing different dropout masks and incorrect gradients during recomputation. The reusable recomputation context restores the caller's RNG on normal/early-stop exit; nonzero-dropout tests compare all gradients, RNG advancement and repeated backward against ordinary execution. CPU/CUDA retain their existing mask and checkpoint paths, and resume releases the loaded CPU checkpoint payload after state transfer. The fix changes code identity, so pre-fix runs remain inference artifacts and cannot silently resume across it. These checks do not establish representative conversion quality or host compatibility. Native candidate identity, enabled-language coexistence, spelling alignment, prefix commits and cancellation remain SI's core/controller contracts. See [the training guide](../llm/README.md).

## Extending language support

1. Add a stable language identifier and display name to `InputLanguage`.
2. Extend the Rust engine's language and lookup handling with deterministic
   normalization, source spans and licensed data.
3. Update the C ABI and Swift bridge mapping, the app's fixed language set and relevant Settings UI.
4. Test ambiguous sequences, disabled-language filtering, deterministic ranking, literal fallback, and composition resets.
5. Document dictionary provenance, performance characteristics, and limitations.

See the [conversion pipeline](#rust-conversion) and [ranking contract](UNIFIED_RANKING.md)
for the current Chinese and English paths.

## References

- [Apple: IMKServer](https://developer.apple.com/documentation/inputmethodkit/imkserver)
- [Apple: IMKServerInput](https://developer.apple.com/documentation/inputmethodkit/imkserverinput)
- [Apple: IMKCandidates](https://developer.apple.com/documentation/inputmethodkit/imkcandidates)

The installed SDK headers are the source of truth for imported Swift method names and callback signatures.

## Secure Notes preview

The system owns the input source icon. SI adds an Open Secure Notes command
through `SIInputController.menu()` and creates no separate status item.
The command presents one resizable window on the main actor. It passes no
IMK client or command dictionary to the window. Settings has no notes page.

The default page owns a window-local `NoteComposer`. It only holds unsaved
input, progress and status. The editor supports normal text editing and
explicit paste. SI suppresses preceding-text capture, Return field learning
and vocabulary recording for its own Secure Notes editor. App Learning
already excludes SI. The draft remains in memory and visible across focus
changes. Clear, a successful save or closing the window discards it.
`NoteStore.append` updates the existing encrypted index inside the storage
actor and returns no notes to the composer. Saving uses the login Keychain
key without invoking LocalAuthentication. The optional title shares the
encrypted index with the unchanged body. The store trims surrounding
whitespace from titles and omits blank titles. Existing entries decode
without a title and retain their first-line preview. A titled entry shows
only its title and date in the list. Copy always uses the body alone.

View Notes and Note Settings use LocalAuthentication. A separate password
action opens the current vault with its master password. The system dialog can
finish before SI becomes active or the notes window becomes key. The current
verified request waits for both conditions in either order, with a three-second
timeout. Expiration clears the request and shows a retry message. Only a
focused, visible window can consume the request to create a separate
`NotesLibrary` and present the list and detail pane. Back,
Escape, minimization and loss of focus discard the library session, cancel
pending work and return to the composer. The export sheet stays in the same
session. Deactivating SI ends viewing even with a sheet attached. Closing
or minimizing invalidates pending authentication. Late store results cannot
reopen a closed session. Explicit Copy writes the selected note's text to the
general pasteboard. SI does not monitor the clipboard or clear it on exit.

The AppKit drop view accepts copy drags of file URLs or a single inline item
(plain text, URL, RTF, PNG, JPEG, TIFF or PDF). Inline bytes come from the
drag pasteboard at drop time. File reads begin on Save. New attachments use 1 MiB AES-GCM chunks. Each chunk authenticates the note
UUID, file position, file size and offset. The encrypted index holds the ordered
names and lengths. Empty files have one authenticated box. Regular files stream
from disk while inline items arrive in memory. The former sealed property list
format is read only for legacy exports, including folders. Export uses a new private directory under a chosen folder. SI does not send it to
conversion or learning. The UI gates viewing. The local Keychain entry
permits saving without a separate user-presence challenge. NoteStore
serializes changes off the main actor and atomically replaces the AES-GCM
index. Notes persist until deleted. Removing the last note keeps a valid
encrypted empty index in a vault. Legacy archives remove their empty index.
Deletion removes the index entry before the attachment. A pending UUID marker allows the next load to clean up an interrupted
attachment change after checking the index. Failed and cancelled exports
attempt to remove the newly created directory. Process termination during
export may leave a partial plaintext copy. Deletion does not erase backups
or previously exported copies.


### Portable vaults

Note Settings lives in the notes window. The default location is
`~/Library/Application Support/SI/SecureNotes/Secure Notes.sivault`.
An atomic `notes-v1.enc.location` file in that Application Support folder
records the selected path and UUID. An unavailable selected vault fails
closed. Without a selection, SI reads the original `notes-v1.enc` and v1
Keychain entry. Setup migrates the existing encrypted index and UUID
attachments using their original key, or generates a random 256-bit key
for an empty vault. Each selected vault has its own Keychain account.
Opening a different package validates the password, index and attachment
sizes before switching. An unmigrated local collection can be reselected.

Vault format 1 stores a public UUID, version, random 16-byte salt and
AES-GCM-wrapped data key in `vault.json`. The wrapping key comes from
Argon2id v19 over exact password UTF-8, 64 MiB, three passes, four lanes,
32 output bytes ([RFC 9106 §4](https://www.rfc-editor.org/rfc/rfc9106.html#section-4)).
The version and UUID are authenticated as additional data. An HMAC-SHA256
over the salt and wrapped key uses a separate HKDF-SHA256 key scoped to
the version and UUID. This lets the cached-key path check the header too.
Password changes require the current password and atomically replace the
header with a new salt and wrapping. Previously copied headers or cached
keys remain usable with their original data key. There is no recovery server.

The macOS bridge uses [RustCrypto argon2 0.6.0](https://crates.io/crates/argon2/0.6.0)
for this operation only. Cargo.lock pins the sources. The MIT license option
permits GPLv3 redistribution with notices. The app build copies the upstream
MIT notices for this dependency and its linked dependencies from
`crates/si-macos-bridge/licenses/SecureNotes-MIT.txt`. No data generation is required.

Moves stage a private package in the chosen parent folder, compare encrypted
attachments, verify the header and index and publish to a free name. The local
selection changes before removing known source files. SI never recursively
deletes the original folder. A cleanup failure reports that the new vault is
active and some originals may remain. A crash can leave staging or source
files. Use one writer per package. There is no cross-device coordination.

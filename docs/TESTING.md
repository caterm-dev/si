# Testing SI

Use synthetic input and profiles. Record the SI revision, build resources, macOS
and host versions, and the expected and observed behavior. The app always enables
Chinese and English; record explicit language filters for offline/library checks.
Automated checks cover the engine and bridge. InputMethodKit event routing,
registration and live accessibility require host checks in a macOS login session.

## iOS keyboard checks

Follow the [iOS prerequisites](../README.md#ios-keyboard-preview). Run the
adapter tests and build the app with its embedded extension.

```sh
bash scripts/prepare-rust-app.sh --fixtures .build/rust-app/test .build/rust-app/test/SIEngine
env SI_ENGINE_RESOURCE_DIRECTORY="$PWD/.build/rust-app/test/SIEngine" \
  swift test --scratch-path .build/swift -Xlinker "-L$PWD/.build/rust-app/test" \
  --filter SIKeyboardTests
xcodebuild -project iOS/SIInput/SIInput.xcodeproj -scheme SIInput \
  -configuration Debug -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/ios-si CODE_SIGNING_ALLOWED=NO build
```

Check the embedded `SIKeyboard.appex/Info.plist` has
`NSExtension.NSExtensionAttributes.PrimaryLanguage` set to `zh-Hans`.
After installing the updated app, verify SI is listed as Chinese rather
than English in **Settings → General → Keyboard → Keyboards** and the
system globe menu. Confirm both `nihao` and `hello` still convert.

### Layout lab

Tap Delete quickly at its center and lower-right corner, including the padding
outside the rounded face. Both must delete once and show the pressed highlight
from touch down until release. Hold for repeat and verify the highlight stays on
throughout deletion, then clears on release. Slide out and back, cancel,
expand candidates, reset and dismiss while held; check no stuck highlight or
late deletion. Repeat in practice and an extension host, Standard/Grouped,
portrait/landscape, light/dark and with VoiceOver. `DeleteKeyProbe.swift` checks
offscreen hit areas and production action callbacks; it does not inject physical
touches or establish live host compatibility.

Delete uses normal button tracking plus an independent long-press recognizer.
Verify that recognition does not cancel the button's pressed appearance or
delay a short tap. Its callback probe drives gesture phases separately from
button highlight state; native recognition/touch delivery still needs a live
check. Test release callbacks in both orders without an extra deletion, moving
outside and back during a hold, and VoiceOver activation immediately after
cancelling a hold.

On December 30, 2026, the independent-long-press revision passed the unsigned
Debug iOS app/extension build with Xcode 27.1 and the offscreen probe on the
booted iOS 27.1 iPhone Duo simulator. The probe covered ordinary highlighted
state and center/corner hit areas in Standard/Grouped, light/dark and
320/393/740-point widths; no deletion before gesture recognition; repeated
deletion, both release callback orders, reentry, cancellation followed by
activation, reset and detachment. Live touch recognition, extension hosts and
VoiceOver remain unverified. No app was installed.

On the number page, check the second row's trailing `...` in both Chinese and
English symbols, both keyboard layouts and narrow portrait/landscape widths.
One tap must insert exactly three ASCII periods and return to letters. Verify
the symbol page and standard letter rows have no extra visible key. Repeat with
a composition pending: Return must preserve the exact source plus `...`.
The unsigned Debug iOS app/extension build and two focused symbol tests passed.
An offscreen UIKit callback probe checked the second row, exact output and return
to letters for both layouts/symbol languages at 320, 393 and 740 points. The
number-page render was inspected; physical touch and host behavior remain manual.

For Standard QWERTY, check the 280-point portrait and unchanged 208-point
landscape surfaces in practice, Layout Lab and extension hosts. Check 320- and
393-point portrait widths and narrow landscape: the second letter row spans the
width, and Z–M fills Shift/Delete's intervening space without overlap. Letter-key
faces retain a 3-point horizontal and 6-point vertical gap. Test edge taps,
Shift/Delete, punctuation, the globe, rotation, both themes and VoiceOver.
Check the 28-point letter titles fit the narrower first-row keys in both cases.
Switch back to Grouped and verify its previous height and spacing return.
The unsigned Debug iOS app/extension build passed for the larger Standard keys.
A synthetic offscreen UIKit probe checked 320/393-point portrait and 740-point
landscape geometry, 26 keys without overlap, Shift/Delete boundaries, globe/Space
space and restoration of Grouped spacing. Light portrait renders were inspected;
live touches, real-host sizing and dark appearance remain manual checks.
The 280-point/28-point-type adjustment also passed the unsigned Debug build and
the same three-width geometry probe; the updated light portrait render was
visually inspected.

In **Typing → Keyboard layout**, check Standard QWERTY and Grouped QWERTY in
both languages and at accessibility text sizes. Older/missing/unknown preferences
must select Standard. Save Grouped, reopen SIKeyboard in Notes with Full Access
off and verify the layout; repeat with Standard. Try keyboard and Layout Lab must
use the same key/candidate UI and saved preference. In practice, change the layout
while composing and verify the current source/caret/candidates remain usable until
confirmation or cancellation; the next spelling uses the selected layout.

Check rows `QW ER TY UI OP`, `AS DF G HJ KL` and `Shift / ZX CVB NM / Delete`.
G is half a two-letter key; ZX/CVB/NM occupy 2:3:2 widths between the function keys.
Tap each visual cap, its internal gap and padding: all submit the whole group
once. Each group must be one VoiceOver button. Hold and select an exact letter;
check no group is also submitted. Shift shows uppercase groups and resets after
one letter/group; a shifted H plus `ello` can yield Hello. No input language
changes. Check Delete, held Delete, Space, Return, symbols, comma/period, emoji,
the system globe, candidate expansion, both orientations and both appearances.

Type `NM UI HJ AS OP`. The marked source must be `[nm][ui][hj][as][op]`; tap
你好 or Space to replace it once with 你好. Type Space immediately after the
last group and another group immediately after Space; the latter must remain
editable after the committed word. Choose the prefix 你 and verify the remaining
`[hj][as][op]` stays marked. Hold Space to move the caret, delete/insert a group
in the middle and check source boundaries. Test joined combining scalars and emoji
with exact-letter input, plus arbitrary literal identifiers. Return during a
composition submits its exact displayed source (including brackets), not an
inferred spelling or newline. An idle Return retains the host action. Candidate
labels and source decorations must never be appended to a lexical commit.

Reset, switch fields or dismiss during pending conversion, a queued confirmation,
a held key or an open exact-letter menu. Old results and menu actions must not
insert into the new field. Secure fields must retain existing privacy checks.
Chinese and English results remain eligible together. Grouped mode currently has
no personal phrases, Personal Learning preferences, AI ranking, host ranking
context, completion, typo correction or initials; do not claim parity with
Standard ranking. Grouped selections must not record hypothetical spellings.
Literal raw/unknown submissions exclude later field Sentence Learning.

For a lab trial, warm up first, Start, type and confirm the supplied sentence,
then Finish. The first letter-key action starts timing; results count elapsed
time, letter-key actions/minute and Delete actions, with edit distance against
committed output. Uncommitted marked text must not count as a completed sentence.
Next phrase clears comparisons; Reset cancels timing. No target is passed into
candidate generation. Use both layout orders and record device/orientation and
practice time. Physical touch, live VoiceOver and speed gains remain unverified.

The focused model suites are `KeyboardLayoutTests` and `GroupedKeyboardTests`,
using the Swift fixture/linker arguments above. `KeyboardLayoutProbe.swift` adds
offscreen UIKit geometry, Shift/menu dispatch, Delete, Return, Space/marked-text,
page switching and Standard/Grouped controls to the runtime probe. Use the
existing Release probe script with a booted simulator; it does not install SI.

For the initial lab, all five focused model tests (including five edit-distance
cases) and the unsigned Debug iOS app/extension build passed with Xcode 27.1.
An offscreen SwiftUI renderer on the booted iOS 27.1 simulator produced both
keyboards at 320, 393 and 740 points wide; the 320- and 393-point renders were
visually inspected. This did not exercise physical touches, app navigation,
VoiceOver or an actual timed typing comparison.

For Grouped QWERTY, Cargo formatting and the full locked workspace suite passed,
including four new grouped-decoder integration tests. Eight focused Swift layout
tests passed, covering the exact 13-key map, triple-letter matching, deletion,
explicit interpretation selection, invalid input and bridge cancellation. The
unsigned Debug iOS app/extension build passed. An offscreen iOS 27.1 process using
the packaged dictionary returned 你好/nihao for `NM UI HJ AS OP` and rendered
the key geometry at 320, 393 and 740 points; the two portrait widths were visually
inspected. This is not live candidate-strip, context-menu, multitouch, VoiceOver
or typing-speed verification. Those remain manual checks above.

For the separate visual letter caps and full-width third row, the unsigned Debug
iOS app/extension build passed. Offscreen key renders at 320 and 393 points were
visually inspected in light appearance. The same 13 shared buttons remain in the
view; live touch routing, long press, VoiceOver and dark appearance remain manual.
The subsequent letter-weighted widths also passed the unsigned Debug iOS build.
Offscreen light renders at 320 and 393 points were inspected for the half-width
G key, 2:3:2 third-row proportions and matching row bounds. Live checks remain
manual as above.

For the real-keyboard integration, the initial unsigned Debug iOS app/extension
build passed. The preceding 51-test keyboard-model run passed 50 tests and failed
the existing `keyboardTranslationsMatch` English alias (`Bilingual typing` maps
to `Chinese + English`); this alias was left unchanged. A new regression fixture
callback arity error was corrected, but its rerun was not executed because the
automatic approval service could not complete review due to its usage limit.
Subsequent code changes have syntax/format/localization checks only. The full
locked Cargo workspace suite passed, including the new capitalization/prefix
regression. Final Swift/iOS rebuilds and the new UIKit probe still require
execution; do not treat the earlier successful build as validation of later edits.
No installation or physical-device/host verification was performed.

### Extension and practice

In Notes, switch from the system keyboard to SI on a fresh launch. Repeat
after dismissing the keyboard, then switch fields with a candidate request
pending. Check that SI stays open, suggestions resume when the field is
ready and no previous spelling or result is committed to the new field.
Repeat in another host. The package test
`learningRefreshWaitsForDocumentAndDropsDetachedResults` covers the session
side. Exercising a nil Objective-C identifier requires the iOS controller.

Compare the collapsed strip with the system keyboard in portrait and landscape.
Check that no extra safe-area band appears above SI's 44-point candidate strip,
that the top corners leave text and controls visible, and that the bottom system
controls remain accessible. Repeat with expanded candidates and the emoji panel.

In Notes and a single-line field, type `nihao` slowly. Check for `n`,
`ni`, `nih`, `niha` and `nihao` at the insertion point. The space bar should
show no spelling. Press Space and verify just 你好 with no leading
space in an empty field. Repeat with Return to get exactly `nihao`.
Type `biruzhege`, tap 比如 and verify only `zhege` remains marked. Hold
Space and slide to edit the remainder, then cancel with the VoiceOver
action on Space. Check that 比如 remains.
Delete a new spelling down to empty and verify the preceding
text stays intact. Repeat with rapid typing and a field change.

In both practice and a host field, hold Space until arrows appear and
character keys disappear without a menu. Release without moving, then repeat and drag left and right in
one continuous press, crossing the former letter rows. Repeat several
movements and reversals without releasing. Check that the caret stops at both
ends of a spelling. With multiline committed text, slide up and down through
newline boundaries. Check that letters return only on release or cancellation.
Automatic visual wrapping is not supported by the proxy.
Release and verify no space or candidate was inserted. Tap Space to confirm,
then hold and drag through committed text. Type at the new position and
check that the suffix survives. Test a field switch during a hold and
verify that the gesture cannot move the caret in the new field.

On December 24, 2026, five focused caret/session tests and the Debug iOS
simulator app/extension build passed. A temporary offscreen UIKit probe
invoked repeated horizontal and vertical gesture callbacks with UITextField
and UITextView. It checked hidden keys, reversals, cancellation, release
and restoration, plus practice text preservation. This did not exercise
physical touch delivery or delayed callbacks from an actual extension host.
Those checks and VoiceOver remain manual.

Run SIInput with App Group entitlements. Verify that settings appear first
and **Setup** opens the keyboard instructions. In **Appearance**, check the
system, light and dark samples and the candidate preview at 14 and 28 pt.
Check English and Simplified Chinese, larger text sizes and VoiceOver.
Return to the home screen and open **Try keyboard**.
Type `nihao` followed immediately by Space, then `he`.
Check for 你好, both languages and a literal choice. Expand the list,
verify both the English and literal choices display only `he` and check
that VoiceOver distinguishes them. Check field changes with the
list expanded. Select 比如 from `biruzhege`, collapse the list and hold
Space and slide to move the caret. Edit the remainder with Delete and press Return
to submit the spelling. Check Clear, cancellation, quick commands, long
delete, rotation, both appearances, VoiceOver and switching keyboards.

In **Typing → Key vibration**, check Off (the default), Light, Medium and
Strong in English and Simplified Chinese, including larger text and VoiceOver.
On a supported physical iPhone, verify the three enabled levels in practice
and after reopening SIKeyboard in Notes. Verify the title remains visible
beside the strength menu, including at 320-point width and accessibility text
sizes. With an enabled level, verify the Full Access instructions appear.
With Full Access off, expect no extension vibration while typing, suggestions
and learning remain available. In system Settings, confirm **Allow Full
Access** is offered; explicitly enable it and reopen the keyboard to test
vibration. Revoke it and verify feedback stops without changing learning
consent. Practice feedback must remain independent of keyboard Full Access.
Switch from Off to each enabled strength and verify the access guide offers
**Open App Settings** and **Not now**. Selecting Not now preserves the chosen
strength and practice feedback. Switching enabled strengths must not repeat
the alert. The persistent settings button opens SI's app settings; navigate
to **Keyboards → Allow Full Access**. Exercise a rejected settings URL and
verify manual instructions remain available. The app must not claim a live
permission result or request it automatically on launch. In the extension,
an enabled strength without access silently skips vibration. Verify there is
no vibration-permission notice in the candidate strip and idle suggestions
or quick replies stay available. Grant/revoke access and reopen the keyboard:
verify feedback follows the permission while ordinary conversion stays available.
Check letters, Shift, numbers, symbols, comma/period, Space, Return, candidate
taps, emoji and held Delete. Automatic Shift reset and punctuation page
changes must not cause a second pulse. Cancel a touch, scroll candidates and
hold Space to move the caret: no insertion feedback should occur. Switch
levels in practice with spelling and conversion pending; preserve the
spelling, caret and candidates. Verify Off stops feedback and the selected
level survives app relaunch. Simulator builds and profile/session tests do
not establish physical haptic strength or extension-host delivery.

On December 26, 2026, the key-haptics revision passed the unsigned Debug
iOS simulator app/extension build and all three focused compatibility,
composition and profile-persistence tests. The full iOS adapter suite passed
42 of 43 tests; the existing English `Bilingual typing` → `Chinese + English`
translation still fails the test's key-equals-value assertion. A temporary
offscreen UIKit probe on the arm64 iPhone Duo simulator (iOS 27.1, Xcode 27.1)
replaced the impact callback within its own process to count feedback calls.
It checked generator reuse/removal, enabled levels and Off, key actions,
cancelled punctuation tracking, automatic Shift/page reset, stale/fresh
candidate taps and emoji insertion. It did not produce or measure physical
feedback. Physical touch delivery, held Delete, extension hosts, Full Access
states, VoiceOver and native appearance remain unverified for this revision.

The follow-up fixes the hidden menu-Picker title by rendering a separate
label and enables optional Full Access in the extension metadata. The Debug
simulator app/extension build and the same three focused tests passed. The
packaged extension declares `RequestsOpenAccess = true`. The temporary UIKit
probe also passed denied/granted/revoked feedback checks without changing
the profile. ImageRenderer output showed the separate title at 320-point
width and accessibility size; its native Picker output is a placeholder,
so this does not validate menu interaction or native appearance. Real-device
authorization and actual feedback remain unverified.

The access-guidance follow-up passed the Debug simulator app/extension build
and the temporary offscreen UIKit probe. The probe checked the idle notice
with denied access, its removal/restoration on simulated grant/revocation,
Off clearing it, and unchanged spelling/revision during those transitions.
These checks inject the access result; they do not grant a system permission.
Alert/menu interaction, the real Settings handoff and device authorization
still require the manual checks above.

The later notice-removal change passed the Debug simulator app/extension
build and localization validation. Missing vibration access now silently
skips feedback; the earlier idle-notice checks are superseded. Access
guidance and the Settings link remain in SIInput settings. Live host checks
of the restored idle strip remain manual.

Check the idle strip in practice and in the extension. In Notes search,
check that quick replies, suggestions and conversion candidates stay sharp
up to the edges while scrolling. Repeat in the expanded grid and in both
light and dark appearances. Scroll to the last
quick reply without inserting anything, then tap one to insert it once.
Clear the field, type `wo` and select 我. Tap 想, 去 and 吃饭 in sequence.
Verify 我想去吃饭 with no duplicated prefix. Try `I` followed by a tap on
`am` with smart spacing enabled. Press Space while idle and verify a
literal space. Move the caret, delete, switch fields and start typing
while suggestions load. Check that stale choices cannot be inserted.
Disable **Next-word suggestions**, reopen the keyboard and verify that
quick replies remain available. Check VoiceOver labels for both strips.

In practice and in the extension, hold a letter before and after Shift.
Check that the key turns blue and a matching enlarged letter rises above
it in the correct case. With Reduce Motion enabled, check that the preview
appears without moving. Try numbers and symbols, then return to ABC.
Check that the entire preview fits above Q and P in portrait and landscape
and that its tip points to the pressed key. Drag off a key and release.
Both the preview and highlight should clear without inserting a character.
Tap adjacent keys rapidly and check that the newest preview stays visible
and each tap enters one character. Verify that function keys highlight
without a character preview, the search key returns to blue after release,
and VoiceOver only focuses the original key. Repeat in both appearances.

In practice and the extension, tap the punctuation key next to 123/ABC for `，`.
Check that the smiley sits between Space and Return and still opens Emoji.
Press it, slide up and release for `。`, without an extra comma. Slide back
down inside the key before release to enter comma. Slide out to the left,
right, below or far above the key, including diagonally, and release for
exactly one period. A field switch still cancels the pending choice.
Verify that iOS Settings has no Punctuation page, including in practice.
Open numbers: the smiley becomes **中**. Tap it for **英** and verify the
number-page punctuation and comma/period key switch to English. Open **#+=**
and check that special symbols use the same choice; toggle back to Chinese
there and return to numbers to verify both pages agree. Keys must insert the
exact displayed glyphs, including parentheses, brackets and currency symbols.
After each punctuation key on either page, verify an automatic return to
unshifted Pinyin letters with Chinese comma/period and the smiley restored.
Repeat with the comma/period key's tap, slide and VoiceOver actions in both
symbol languages. Digits and non-punctuation symbols such as currency, plus
and equals signs must keep the current page. Reopen numbers or symbols after
each punctuation to continue; the last symbol-language choice must remain.
Type the next Pinyin letter
immediately while punctuation confirmation is pending and verify input order.
Return to letters and check that `，`/`。` and the smiley return. Reopen numbers
and check that its last symbol choice remains. Switch while holding a symbol
or punctuation key: no old preview or pending punctuation choice may commit.
Repeat with expanded candidates, Emoji, portrait and landscape,
with and without the globe. Hold Space and verify that the punctuation key
hides until caret movement ends. Check the live preview, both appearances,
VoiceOver activation and its Insert period action. During composition,
verify the existing confirmation policy and that `host.test` remains editable.
The [offscreen probe](../Tools/SIRuntimeBenchmark/PunctuationKeyProbe.swift)
checks selection, slide-out releases in every direction, cancellation, symbol-language
switching, exact glyphs, session wiring and bottom-row layout;
physical touch routing and live VoiceOver still require these manual checks.

On December 26, 2026, the unsigned Debug iOS simulator app/extension build and
the updated offscreen punctuation probe passed on the arm64 iPhone Duo simulator
(iOS 27.1, Xcode 27.1). The probe checked automatic return to letters for both
symbol languages and both pages, retained symbol choice, accessibility actions,
and punctuation followed immediately by a letter during pending conversion.
Physical touch delivery, extension hosts, live VoiceOver and native appearance
remain unverified for this revision.

On December 25, 2026, the Debug iOS simulator app/extension build and the
punctuation-key offscreen probe passed on the arm64 iPhone Duo simulator
(iOS 27.1, Xcode 27.1). The adapter suite passed 38 of 39 tests; the existing
`keyboardTranslationsMatch` assertion fails because the English value for
`Bilingual typing` is `Chinese + English`, including before this change.
Physical touch delivery, extension hosts and live VoiceOver were not verified.

The later December 25 symbol-language revision passed the unsigned Debug iOS
simulator app/extension build and the updated offscreen punctuation probe on
the same iPhone Duo simulator. The probe exercises every number/symbol key in
both symbol languages, shared choice across pages, fixed Chinese main-keyboard
punctuation, gesture cancellation, accessibility actions and bottom-row layout.
The adapter suite passed 40 of 41 tests, including retired-setting decoding,
exact symbol bytes and deferred delimiter confirmation without vocabulary
learning. Its sole failure remains the existing `Bilingual typing` translation
assertion described above. Real touch delivery, device hosts, live VoiceOver
and native light/dark appearance remain unverified for this revision.

Open Emoji in practice and the extension. Swipe between all nine categories,
tap their icons, scroll the bottom row on narrow screens and verify the
active title follows the grid. Check that emoji and category icons stay
sharp at every edge while scrolling. Drag from a tile without inserting it.
Hold 👍 and slide to a tone. Hold 🤝, lift and tap a mixed-tone pair.
Check VoiceOver's Choose variant action, dismissal, repeat taps, deletion,
ABC and the globe. Check light and dark appearances and rotate with the
picker open. Check that an active spelling remains editable after an emoji.
In the extension, reopen the panel to verify frequent choices and tones.
Clear them via **…**, disable remembering, then reopen after more taps.
Verify that practice still has its defaults. The [UIKit probe](../Tools/SIRuntimeBenchmark/EmojiPanelProbe.swift)
checks the catalog, category jumps, cell reuse and variant insertion offscreen.

On December 30, 2026, an offscreen UIKit probe on the arm64 iPhone Duo
simulator (iOS 27.1, Xcode 27.1) reproduced an `Index out of range` trap
on the first layout after opening Emoji: ordinary character-key layout
indexed the emoji page's empty rows. Skipping those hidden rows passed
the immediate-open regression and the expanded emoji probe, including
Standard and Grouped layouts, pending spelling, portrait/landscape sizes,
category navigation, variants, repeated taps and ABC return. All four
`EmojiTests` and the unsigned Debug simulator app/extension build passed.
The reported iPhone 17 crash in WeChat still requires verification with
the updated keyboard on that device. Live touch, VoiceOver and host-app
behavior were not verified by the offscreen probe.

With Pinyin correction enabled, type `nihoa` and check that the suggestion
你好 leaves `ni hoa` visible in practice and `nihoa` in the host field.
Move the caret between the syllables. Return should insert `nihoa`.
Repeat and tap 你好 to insert the corrected text.

Type `ganjue` and check that the strip and expanded grid each show 感觉
only once, without a badge or number. Check that the first candidate has
the same background as the others. Tap 感觉 and verify that it appears
with no remaining spelling. Repeat and select 感 to leave `jue` editable.

Type `nihao` one letter at a time, then repeat rapidly. Check that spelling
updates immediately and the strip never flashes a temporary Pinyin-only
list. In practice, once `ni hao` appears, type `ma`. Check that the space
after `ni` stays visible until the display updates to `ni hao ma`.
Repeat with backspace and a mid-word
edit. Return must insert only the typed characters.
Try tapping a previous result during conversion. It must not commit.
Delete a letter and immediately expand the grid. Check that only the
updated results can be selected. Return to the keys and verify that Return
still inserts the current spelling and a quick Space accepts the new first
result.

Type `wobuzhidao`. Start a slow horizontal drag directly on a candidate,
then flick back in the opposite direction. Check that the strip moves,
the chevron stays fixed and no text is inserted. Tap a visible result
after scrolling and check for a single commit. Repeat with a vertical
drag in the expanded grid. Type `shi` and check that the grid fills the
keyboard, with aligned single characters, row separators and a fixed
collapse chevron. Verify that long phrases span cells without clipping.
Collapse and delete the spelling. Check that changing the spelling resets the
strip to the first candidate. Test the emoji key and return to letters
with ABC. Check that a search field shows the blue magnifying glass and
that switching to a regular text field restores the Return key.

With a spelling active in practice, open **Settings → Appearance → Display
language**. Switch between English, Simplified Chinese and Follow System.
Check the sheet, subpages, phrase metadata, practice view and VoiceOver
labels. Verify the spelling, caret, candidate order and personal text stay
intact. Relaunch SIInput and reopen the extension to check persistence,
including the Learning panel with Full Access off.

With a fresh extension profile, check the initial Sentence Learning notice,
VoiceOver, the default-on setting and independent default-off Personal
Learning. Open the person icon in portrait and landscape. Check both
switches and **Manage data**, cancel a deletion, return to the switches
and close the panel. Use synthetic lines in Notes and a second host. With no active
spelling, open **Manage data** and check word/phrase totals (zero for a fresh
profile). Learn `SiGram quivora` once and check two words and one phrase;
repeat the same sample and check the totals stay unchanged. Disable learning
and reopen the keyboard: saved totals remain visible. Cancel clear and check
they remain; confirm clear and check both totals become zero. Check the
summary and loading/error states in both display languages, with VoiceOver
and in portrait/landscape. Then continue with no active
spelling, press Return after `SiGram quivora`. Check for an English
`SiGram` candidate on a subsequent `sigram` composition, including after
reopening the keyboard. Check Send and Search, multiline edits, pasted text,
selected text, secure fields, generated commands and pinned phrases.
Verify a spelling Return inserts the exact spelling once without sampling.
Disable, reopen, re-enable and clear while updates are outstanding. Confirm
no deleted entries return and Personal Learning is unaffected. Check that
practice and ordinary keyboard switching never submit samples.

On December 25, 2026, the learning-totals change passed seven focused
`KeyboardSentenceTests`, the locked Rust workspace tests, Cargo formatting
and the unsigned Debug iOS simulator app/extension build. The bridge fixture
checks distinct words and all four sequence orders across repeated learning;
keyboard fixtures check empty, saved, disabled/reopened, cleared and failed-load
totals. The existing `keyboardTranslationsMatch` test still fails because the
English value for `Bilingual typing` is `Chinese + English`. The new summary
strings passed resource syntax and matching-placeholder checks. Device host
typing, VoiceOver, portrait/landscape and native appearance remain unverified.

In Settings change correction, ranking, English spacing and
candidate size. Add a pinned phrase, export it, delete it and import it
again. Check that invalid files leave all local entries intact.
Reopen the keyboard in Notes and a second host with Full Access off. Check the same settings, delete the phrase
and verify removal. Change fields with conversion outstanding. Verify no
stale commits, no training in practice, personal learning off by default,
one explicit nonfirst selection remembered when enabled, and per-entry and
global deletion. Check real-device cold starts and memory termination logs.
Practice alone does not establish extension compatibility.

### iOS keyboard memory

Use a booted iOS 27 simulator and a Release build with both targets.
Run from the repository root with one simulator booted, or replace
`booted` with its UDID. Keep the build products unchanged during the run.

```sh
xcodebuild -project iOS/SIInput/SIInput.xcodeproj -scheme SIInput \
  -configuration Release -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath .build/ios-runtime/derived CODE_SIGNING_ALLOWED=NO build
bash Tools/SIRuntimeBenchmark/ios-simulator.sh booted .build/ios-runtime/derived
```

The [simulator probe](../Tools/SIRuntimeBenchmark/ios-simulator.sh) uses
the built Rust bridge and SICore without installing a keyboard. It compares
the packaged resources, runs the editable and mapped readers in separate
processes with `--no-model`, and checks all exported candidate fields on
the first 46 queries byte for byte. Each process then runs 920 timed
queries. A separate Swift probe exercises app and extension bundle loading
with valid, missing and incompatible indexes. It covers bilingual ambiguity,
literal commits, correction, prefix confirmation after cache trimming and
next-word suggestions. These timings exclude keyboard UI and hosting costs.

The same script runs a separate [offscreen UIKit check](../Tools/SIRuntimeBenchmark/CandidateBarProbe.swift).
It exercises a large candidate list, scrolls the strip and grid to the
original spelling, taps it and checks that a pending edit blocks stale taps.
Repeat with `jintiantianqihenhao` on a device. Verify that scrolling to both
ends keeps the choices in order and VoiceOver reads the newly visible choices.

On December 23, 2026, the arm64 iPhone 17 simulator (iOS 27.0, Xcode 27.1)
used a v4 index of 214,456,064 bytes per target. Three fresh processes per
loader ran in owned/mapped, mapped/owned, owned/mapped order with a warm
file cache. All dumps matched. Values below are medians across processes.

| Measure | Editable | Mapped |
| --- | ---: | ---: |
| Open time (ms) | 1121.99 | 51.61 |
| First query (ms) | 2.60 | 2.44 |
| Warm P50 / P95 / P99 (ms) | 3.92 / 9.65 / 11.39 | 3.64 / 9.47 / 11.33 |
| Warm live heap (MiB) | 199.30 | 11.64 |
| Warm physical footprint (MiB) | 196.71 | 11.86 |
| Peak physical footprint (MiB) | 203.83 | 19.03 |
| Peak range (MiB) | 203.83–203.91 | 18.99–19.03 |

Warm external resident memory rose from 22.89 to 142.75 MiB, including
reclaimable mapped pages. For a cold-index comparison, clone just
`base.siindex` with `cp -c` into a fresh directory per run, symlink the
matching original three resources and point the simulator child resource
directory there. Three such runs recorded 7,682–7,683 total page-ins by
the first pass, 10.16–14.27 ms for the first query and 23.16–27.26 ms
first-pass P95. All three matched the editable output. This isolates index
page faults on the Mac and does not simulate a cold iPhone boot.

For device acceptance, profile SIKeyboard and practice separately using
Release builds and synthetic fields. Disable ranking for the base comparison
and verify in Instruments that model initialization did not overlap startup.
Measure presentation, engine open, edit to visible candidates, peak footprint,
page-ins and disk reads through first use, repeated edits, idle and switching.
Check memory warnings during an in-flight request and with a prefix selected.
Verify the caret, remaining spelling, settings and revision checks, then
measure the next edit. Check device termination logs. Device limits, host
latency and installed size remain unverified. Track follow-ups in
[iOS/TODO.md](../iOS/TODO.md).

## Automated checks

For the Caps Lock input-source capability, validate the source plist with
`plutil -lint mac/Support/Info.plist` and check that the built app's
`Contents/Info.plist` contains Boolean `TICapsLockLanguageSwitchCapable = true`.
These metadata checks do not establish live switching behavior.

Run these commands from the repository root.

```sh
cargo fmt --all -- --check
cargo clippy --locked --workspace --all-targets -- -D warnings
cargo test --locked --workspace
./scripts/test.sh
./scripts/build.sh Release
python3 scripts/verify-rust-app.py .build/xcode/Build/Products/Release/SI.app/Contents/Resources
```

Use `./scripts/test.sh --disable-sandbox` if the environment prevents SwiftPM's
manifest sandbox from running. For a focused bridge check, use
`./scripts/test.sh --filter RustConversionIntegrationTests`. This covers the same
bridge the app uses, including bilingual results, exact UTF-8 spans, personal
phrases, confirmation evidence and token preferences.
SwiftPM uses a separate dictionary generated from the tracked CSVs.
The Release build and its package check use the LFS-tracked lexicon
and tracked word grams under `Data/Engine/`. The verifier checks the packaged Large
scorer and rejects obsolete Small and LambdaRank resources in incremental builds.
The selected Large scorer is the score-retention top-two-layer checkpoint at
step 60. Its manifest includes current and inherited attribution; resource checks
verify every declared file. See the
[selected model identity](../Data/RerankerLarge/README.md).

For the historical Small chat checkpoint, resource checks and seven Rust/PyTorch
scoring parity cases pass. The former
`small_reranker_preserves_model_gaps_across_large_statistical_gaps` failure
described a retired scoring policy; current focused tests cover bounded
conditional-probability and BOS-only adjustments. See the selected-model README for the
historical measured gaps. BOS fixtures check summed sequence gaps without length
normalization, pool-relative clipping before the 0.8 weight, absent/empty/boundary-
equivalent context, zero context budgets, disabled adjustments, over-budget
abstention, unchanged lexical evidence
and source spans, preview suppression and literal retention.
The former per-scalar BOS change passed the Rust workspace tests and the 17-test
`RustConversionIntegrationTests` suite; the Debug app build succeeded. At that
point the full Swift suite was not green: separate vocabulary/recall,
ranking-presentation and Input History export/restore tests reported failures.
These checks do not
establish live host compatibility.

Run the synchronous selection and window regression tests with the app's paired snapshots.

```sh
SI_TEST_ENGINE_RESOURCE_DIRECTORY="$PWD/.build/xcode/Build/Products/Release/SI.app/Contents/Resources/SIEngine" \
  ./scripts/test.sh --filter 'SynchronousCandidateTests|WindowRankingRegressionTests'
```

These tests exercise statistical order, spelling suggestions, the candidate
shortlist, the literal fallback and explicit submission. On an installed build, type synthetic `fangan` in
TextEdit after `先定个` and use number or mouse selection immediately. Check
Space, Return and Escape, then type another spelling and switch focus.
Confirm the displayed result belongs to the current composition. With Pinyin correction off and both languages enabled, type
`xiandingge` in an empty field. Confirm that `先定个` and `限定个` remain
selectable after each synchronous update. Repeat in a second supported host
before claiming host compatibility.

The `lue_and_nue_aliases_match_without_changing_prefixes_or_source_bytes`
regression covers both alias directions, mixed alias sequences, correction
on/off, completion, exact source/confirmation boundaries, unchanged `lu/lv`
and `nu/nv` prefixes, explicit separators, English coexistence and literal
retention. Incremental edit traces also cover these aliases. On December 4,
2026, all 310 Rust workspace tests, formatting and strict Clippy passed.
Release CLI checks against the paired base resources placed `攻略` first for
eight spelling variants across correction on/off, ranking off/Small/Large and
empty/unavailable context (96 cases). No app installation or native host
verification was performed for this change.

Run `cargo test --locked -p si-engine --test conversion` for the bounded search
and `cargo test --locked -p si-cli --test workflow` for snapshot/resource
commands. The CLI fixtures exercise single-word `lexicon update` by exact
primary identity, zero/u64 counts, unchanged other entries/aliases/gram bytes,
idempotence, missing-identity and invalid-argument rejection, pending-ingest
protection and concurrent edits. Single-word `lexicon add` fixtures verify
appended IDs, preserved entries/aliases/gram bytes, duplicate rejection without
count changes, invalid arguments, missing snapshots, pending-ingest protection
and concurrent duplicate/distinct additions. Single-word `lexicon delete`
fixtures verify exact primary identity matching, alias removal, preservation
of other readings/languages/counts, remapping across all four gram orders,
removal of dependent rows without bridging gaps, explicit standalone mode,
empty results, invalid/mismatched pair rejection and concurrent deletions.
The `resources::paragraph_snapshot` unit tests interrupt paired deletion at each
publication step and verify same-request recovery, pending-edit guards and
unchanged review sidecars. These are offline checks; no app installation or
native input-method check is required for the CLI command. The retired CSV `lexicon add`
syntax and `lexicon import` command are rejected. Bulk `lexicon merge`
fixtures verify CSV file/directory aggregation, default count preservation,
explicit absolute-weight overwrite, distinct primary identities, stable
IDs/aliases/gram bytes, idempotence, whole-batch rejection on invalid
input/count overflow/edit failures, missing snapshots, pending-ingest protection
and concurrent merges. Fresh-build fixtures exercise
summed CSV counts, reviewed readings, language-filtered CSV snapshots, stable export/restore IDs, paired grams,
atomic publication and retries, polyphonic readings, corpus review exports,
base-only `<s>`/`</s>` fragment grams across line and punctuation boundaries,
single-token fragments, empty/repeated boundaries and unknown-span gaps,
quoted titles and parenthetical suffixes without false `<s>` counts,
wrapper-preserved adjacency without joining spellings, and decimal/domain
periods without new sentence markers,
user compound discovery from word grams, removal of retired user character
files, and concurrent imports.

Scoring fixtures verify shared Chinese and English unigram totals, equal
unigram scores at equal counts, cross-language word histories and continuation
totals, maximum trigram/bigram reward scoring, and ranking with preceding text. Base gram
fixtures check joint-count confidence, the cap before weighting, discounted
bigram rewards, neutral sparse absent/weaker records, and sparse positive or
zero-reward trigrams retaining stronger bigram evidence without stacking rewards.
Exact, completion, prefix and preceding-field cases
keep the same consumed spans; stored four-grams do not bypass the trigram limit.
Configuration fixtures validate all three reward parameters and disabled rewards.
Strong-collocation fixtures distinguish 5-, 6-, 7- and 8-bit raw lifts, saturate
above the default 8-bit cap, and preserve joint-count confidence and the bigram
discount for sparse and frequent observations.
Offline pool-inspection fixtures recover a gram winner whose initial history
was lost by the ordinary beam, compare exact ordering and scores against complete
small lattices (including ties and field/sentence-start context), and verify
language-aware identity, source aliases, budget failure and preservation of every
native result. Structure and word-count limits apply only after enumeration;
blocked-by indices identify structural replacements. CLI fixtures validate
limits and separate search membership from pool selection. No inspector is
constructed during ordinary app conversion. Use `si-cli candidate-pool` to audit
native, expanded, post-structure, post-length, post-quota and scoring-pool recall
separately, listing every loss rather than only net counts.
Backoff fixtures cover strong unseen bigrams, rare histories, rare or absent
successor tokenizations, zero-cap disabling, unchanged seen transitions,
preceding-field penalties and prefix-score independence. A synthetic
`chiyoushijian` fixture checks the `持有时间`/`吃有时间` ordering in both correction
modes while retaining the exact original input. Configuration checks validate
the three backoff parameters, including their finite bounds.
Sentence-start
fixtures verify the nonnegative relative reward `2.5*r*r*(3-2*r)`, where
`r = c/max(c_competitors)` within the same boundary order and consumed source
span. Each supported order is evaluated separately and the largest reward wins.
Cases cover
zero and full rewards, ties, probability ratios, corpus-scale invariance,
unrelated high-count words, enabled-language competition, separate completion
and correction groups, maxima before dense beam pruning, neutral later-span
fallback preserving completed prefixes on traversal-budget exhaustion, missing
and weaker trigrams preserving stronger bigrams, stronger relative trigrams
winning despite smaller raw counts, dense unseen continuations retaining lower
orders within the traversal budget, retained opening counts beyond the model
order, exact-prefix
independence, direct-word scoring, literal/personal/verbatim exclusions and
neutral behavior without marker data. `PrecedingTextReaderTests` checks a
revalidated empty prefix, one host request capped at the last 96 UTF-16 units
for 100,000-character Chinese/ASCII fields, selected-text exclusion, custom limits,
emoji, unchanged spaces/tabs/newlines, and stale-client/range suppression. Swift
neither trims whitespace nor sends a field-start flag. These checks use synthetic
text and mocked host reads, not native timing measurements. Bridge fixtures
distinguish an available empty prefix from unavailable or
invalid UTF-8 context. Changing between known-empty and unavailable context
invalidates deferred candidate requests. Context regressions also compare
`看过《青蛇》`, `你看过《战争之王》`, `看过《唐伯虎点秋香》` and `(提名)`
with ordinary preceding words, while `他说：“` and `你好。”` retain confirmed
sentence-start behavior. Symbols and unknown text never establish a new start.

After an intentionally requested install, use a synthetic long field without
punctuation, including emoji near the 96-unit window boundary, and check ordinary
conversion, prefix commits, focus changes and secure/direct-input suppression.
Confirm that the host request is capped at 96 UTF-16 units and returned spaces,
tabs and newlines reach Rust unchanged. Check punctuation-delimited context and
field starts with the existing Rust classifier. Live host behavior and latency
remain unverified by the mocked read tests and app build.

`PrecedingTextReaderTests` also separates stale optional context from a superseded
input event: presentation callbacks during each host read discard context while
allowing the first letter to start composition; a newer key/focus callback aborts
continuation, including one serviced by the final validation. After an explicitly
requested install, repeatedly start `nihao` in TextEdit and a browser field, both
in empty fields and after a previous submission. Repeat immediately after clicking
another field, switching apps and confirming a prefix. All letters must remain
in the same marked composition, with no literal first letter before it. Check
Space/number/mouse selection, Return, Escape, shortcuts and secure/direct input.
These mocked callbacks do not reproduce or establish a fix for every native
host's intermittent first-letter routing issue.
For this change, all seven focused reader tests passed with
`./scripts/test.sh --disable-sandbox --filter PrecedingTextReaderTests`, and the
unsigned Debug app build passed. The full Swift run still reported vocabulary,
ranking, App Learning and Input History failures. No installation, live host,
VoiceOver or appearance check was performed.

After an intentionally requested install with rebuilt boundary statistics,
check empty fields and text following `?`, `，`, `。`, repeated punctuation and
newlines in representative hosts. For example, compare `bawomen` at field start,
after `我今天? ` and after ordinary committed text. Verify that punctuation
does not reuse the preceding fragment's grams. Also check quoted titles and
parenthetical suffixes, opening quotes after `：`, closing quotes after `。`,
`3.14`, `example.com` and `Node.js`. Verify that prefix confirmation refreshes
the context, and that secure/direct input and unreadable fields do not infer
sentence start. Fixture results and a build do not establish live host behavior
or production ranking quality. Existing packaged resources are not automatically
re-ingested by the code change.

Preceding-field multi-history regressions cover K=1 compatibility, duplicate
prefix paths without accumulated weights, deterministic terminal-history ordering,
K=3/T=4 defaults, normalized temperature weights, base trigram versus user five-gram
history identity, and a dense search exhausting its fixed budget. Synthetic
homophones verify probability mixing (not averaging log scores), ranking changes
between T=1 and T=4, unchanged lexical scores, and identical full/preview results.
Cache tests prove reuse of an identical final fragment, invalidation across fragment,
configuration and resource-owner changes, unavailable-context suppression, concurrent
queries, and bit-identical cached/uncached conversion across edits and enabled
languages. Swift integration covers per-session cache use, user-model replacement,
reset and rejection of results from obsolete requests. No native latency or broad
ranking-quality claim follows from these synthetic fixtures.

A local Release in-process comparison used the packaged base lexicon/grams,
empty personal state, correction/model scoring off, and the synthetic preceding
fragment `最好沿着围墙多种几棵`. Across 180 conversions cycling `s`, `sh`, `shu`,
`shum`, `shu`, cached/uncached candidates and score bits matched exactly.
The reported `shu` example places `树` first with statistical total -8.233161 bits,
versus -12.621475 for `数`; enabling the packaged reranker also retained `树` first.
This checks the requested example, not representative ranking quality or host latency.

Segmentation regressions cover `没有输入法` → `没有 / 输入法` in base
paragraph ingestion, user ingestion and preceding-field ranking, bounded
user frequency influence, source-byte coverage and ASCII-run preservation.
Run `cargo test --locked -p si-engine --test segmentation` to check that the
one-bit cost applies to each additional segment and still allows stronger splits.
User ingestion tests also check that URLs with different paths or query
strings share a scheme-and-host word ID in grams with the surrounding words.
The full URL and its discarded pieces must be absent from the learned vocabulary.
An email address should retain its entire original text under one word ID,
including when a plus tag is present. An email inside a URL query remains
part of the discarded query.
After rebuilding the app, verify these boundaries with synthetic Sentence
Learning captures and preceding-field context in a representative host.
Existing saved statistics are retained; use a fresh synthetic profile when
checking newly counted grams.

User ingestion fixtures also verify that base English words such as `an`, `he`,
`woman` and `banana` remain learnable in either ASCII case, while unknown complete
Pinyin runs such as `wobuzhidao` are excluded and break word-gram adjacency.
Unknown non-Pinyin words, Chinese words, email and URL handling, existing user
entries and exact literal conversion fallback retain their existing behavior.
The check uses complete syllable coverage rather than a greedy longest match,
abbreviations, completion or typo correction. Run
`cargo test --locked -p si-engine user_ingestion` for the ingestion regressions.

Run `python3 -m unittest discover -s Tests/ScriptTests` for synthetic packaging
and installer checks. For vocabulary-only changes, use the
[standalone lexicon validation](CHINESE_VOCABULARY.md). Run
`python3 -m unittest discover -s Tests/VocabularyTests` for CSV and migration
fixtures.

For synthetic timings use `./scripts/benchmark.sh`. For quality/recall regression
reports use the [ranking dataset and candidate export](../eval/README.md).
Record the exact resource configuration with results.

### Incremental conversion and background candidate delivery

`incremental_frontiers_preserve_full_results_across_edit_traces` compares complete
candidate/evidence vectors against fresh search across append, deletion and middle
edits, correction modes, preview/full beams, languages, preceding text, aliases,
apostrophes, combining scalars, personal phrases and ranking preferences. It
asserts actual reuse, bounded retained state and invalidation after replacing a
resource owner. Correction-probe tests check independent budget accounting;
bridge tests check cache ownership and independent request cancellation.

`CandidateGenerationWorkerTests` uses controlled worker gates to verify that an
active job is cancelled, intermediate queued work is replaced, duplicate submits
do not start another job, cancelled results are not delivered and a new request
can resume after cancellation. `DeferredCandidateTests` additionally covers
cancel/resume revisions and rejection of current-but-cancelled results.

`CandidatePendingPresentationTests` checks compact/expanded cards retain their
visible frame and row objects through repeated pending updates, reject mouse
and accessibility presses on obsolete rows, replace current rows without hiding,
and do not show unpublished rows after release/reclaim. Existing width and
ownership tests continue to cover in-place fitting and focus ownership.

`retained_lexical_rows_preserve_order_aliases_separators_and_changed_graphemes`
checks ordered lexical replay, normalization boundaries, abbreviations and owner
replacement. `lexical_and_opening_reuse_preserves_dense_edits_and_current_correction_preferences`
checks full vectors and score bits over dense append/delete traces, both beams,
languages, correction modes, personal phrases and token/path preferences, and
asserts actual lexical/opening hits. The sentence-opening budget regression also
compares cached requests while state cutoffs are exhausted.

`corrected_bounds_cover_exact_scores_with_base_user_and_app_histories` checks
that lexical bounds cover exact scores with independent base trigram and
user/app five-gram distributions, default/stronger scoring settings, missing
spelling costs, corrected status and rounded optimistic prefix/context sums.
Native exporter comparisons additionally cover whole/prefix corrected paths,
conservative/higher recall, model modes, personal preferences, aliases and
separators against the saved pre-optimization library.

### macOS runtime index

Run the same synthetic bilingual queries with the large model in separate
processes. The mapped probe fails if the index is unusable. It never silently
falls back. Both probes write the complete first pass of candidate fields
without pointers or padding. Compare these bytes before interpreting latency.

```sh
work="$(mktemp -d)"
bash scripts/prepare-rust-app.sh "$work" "$work/SIEngine"
clang -O2 -Ishared/Bridge/include Tools/SIRuntimeBenchmark/main.c \
  "$work/libsi_macos_bridge.a" -framework Accelerate -framework Security \
  -framework CoreFoundation -o "$work/probe"
(cd "$work/SIEngine" && ../probe owned ../owned.bin && ../probe mapped ../mapped.bin)
cmp "$work/owned.bin" "$work/mapped.bin"
```

Alternate the order across trials with fresh output paths. Compare open time,
the first query, the first 46-query pass and warm p50/p95/p99 in milliseconds.
For a comparison across index versions, preserve the matching bridge archive
and SIEngine directory from each build and run `mapped` with both executables.
Compare the output files across all runs. The owned control in a single
build isolates the fallback path.

The probe records Mach physical footprint, live malloc bytes and external
resident memory in MiB. Subtract the initial external value when comparing
file-backed growth. Task faults include anonymous and cached pages. Report
page-ins separately from the process disk-read counter (`proc_pid_rusage`).
Read-ahead can increase file-cache traffic even when process residency falls.
Compare deltas across startup and the first pass to distinguish deferred
faults from work eliminated. Repeated trials start fresh processes with the
system file cache intact. To test a cold index on APFS, create a fresh temporary
directory for each trial, use `cp -c` to clone just `base.siindex` into it
and symlink the matching source pair, registry and reranker. Confirm the disk-read and
page-in counters changed. This isolates the index and does not model a cold
system boot. The probe excludes Swift, the host and private profiles. Repeat
after idle periods and under memory pressure on a test Mac. Separately verify
installed footprint and native typing.

The Rust conversion fixtures compare the strict and bundled readers against
owned resources. Coverage includes rare readings, aliases, hot and cold
history lists, replacement by rename, stale resources, malformed headers
and corruption of the cold tail detected by the strict reader.

### Stable Main IDs and learned snapshots

Use the macOS runtime probe above with temporary synthetic profiles. Each
profile sees the same space-separated Han scalars U+4E00 through U+75FF.
The seed directory must be new. Never point the probe at a personal profile.

```sh
(cd "$work/SIEngine" && ../probe mapped ../seed.bin seed ../synthetic)
(cd "$work/SIEngine" && ../probe mapped ../reload.bin reload ../synthetic)
cmp "$work/seed.bin" "$work/reload.bin"
```

Build this probe with each matching bridge and resource set. Seed separately
for each version, then alternate fresh reload processes. Compare the complete
candidate dumps across versions. Report medians for profile load time,
footprint, heap and input latency. Measure both SILEX and SIGRAM bytes since
the latter includes the ID dictionary. This intentionally high-overlap fixture
does not estimate the distribution of real profiles.

Run `cargo test --locked -p si-engine registered_main` for reorder, retirement,
restoration, repeated batch and paired deletion checks. The
`legacy_profile_switches` and `linked_profiles` filters cover upgrade on
write, dense corrections, private ID ranges, aliases, damage detection
and exact size limits.

### Conversion trace measurements

Use `si-benchmark conversion` as documented in the README for production-resource
trace parity and timing. Its `append`/`delete` rows measure individual edits;
`append-trace`/`delete-trace` rows measure each phase's cumulative time. `step-NN`
rows retain slow-prefix visibility, and `middle` covers middle edits. The
`lexical_rows` and `opening_columns` counters count restored rows and replayed
columns across all measured and warmup iterations. Use `SI_BENCHMARK_TRACE` to
select one authored trace, or omit it for all traces. Optional trailing arguments
select `context|fragment|none` and `conservative|higher|off`. The default
`context` ends in a full stop and exercises the sentence-start cache. The
`fragment` option omits that final delimiter for conditional scoring.
Use `none` for unavailable preceding text and `off` in place of the model
directory to disable neural scoring. Use `./scripts/benchmark.sh --edits` for the Swift
caller edit path. Neither benchmark measures native end-to-end host latency.

To test the Intel path on an Intel Mac or under Rosetta, run the following
from the repository root with the x86_64 Rust target installed.

```sh
cargo test --release --locked -p si-neural --lib --target x86_64-apple-darwin
SI_BENCHMARK_TRACE=woaiSwiftshurufa cargo run --release --locked -p si-benchmark --target x86_64-apple-darwin -- conversion Data/Engine/main.silex Data/Engine/words.sigram 5 Data/RerankerLarge fragment
```

Compare incremental per-edit P50 and P95 with the same resources and trace.
Repeat with `off fragment` and `Data/RerankerLarge context`. Report native Intel
and translated results separately. See the [Rosetta measurements](PERFORMANCE_OPTIMIZATION.md#intel-conversion-path-2026-12-12).
Tests cover every finite binary16 bit
pattern, including signed zero and subnormals, interruptions in shared and
individual scoring, and retry after cancellation.

On an explicitly installed build, exercise synthetic `nihaopengyou`,
`woxiangyaodeploy`, `lu:se` and middle edits in representative host apps:

- Type rapidly, then pause: only the current composition may publish candidates.
  An already visible card keeps its previous rows and frame while pending;
  old mouse/VoiceOver actions are disabled. Current choices replace it without
  hiding/re-showing the window. A new composition waits for its first result.
  Original spelling remains available through Return.
- Press Space or a selection digit before generation finishes. Confirm exactly
  once using the current spelling; verify prefixes leave only their exact remainder.
  Check candidate navigation and both punctuation-confirming policies too.
- Press Return, Escape or a shortcut while a worker is active. Verify exact literal
  submission or cancellation and no delayed marked text/window restoration.
- Switch client, input source, direct-input rule, ranking settings or secure-input state
  during conversion. A result for the old client/configuration must not appear.
- Resize/page/select candidates by keyboard and mouse after delivery. Verify
  selection, numbering, VoiceOver and light/dark appearance remain consistent.

Record actual host checks separately; automated parity and a successful build do
not establish native compatibility or a typing-latency guarantee.

`reused_search_statistics_preserve_edits_context_and_request_preferences`
compares reused and fresh engines across append/delete traces, languages,
context, preferences, personal phrases, aliases, separators, and casing.
`concurrent_queries_share_resources_without_sharing_compositions`
checks simultaneous independent spellings. The memo collision regression
checks exact-key validation after bounded replacement. Repeat the synthetic
host checks above after an explicitly requested build/install; cached engine
parity alone does not establish InputMethodKit compatibility.

### SI Input Quality Benchmark

Run `./scripts/input-quality.sh` with the paired app resources. Inspect
`.build/quality/latest.md` for gains and losses against the
[baseline](../eval/quality/baseline.md). Use `./scripts/input-quality.sh --watch`
for local reruns. Run `python3 -m unittest discover -s Tests/RankingEvalTests`
to check the frozen query identity, denominators and paired changes.
The [protocol](../eval/quality/README.md) covers full search and simulated
prefix commits. Continue to check live host behavior separately.

Compare engine recall and Top-4 independently. A result that reappears
outside the first four still needs ranking work. Check incomplete spellings
separately because the benchmark references are complete outputs. Run
`cargo test --locked -p si-engine --test conversion terminal` for final
capacity, prefix independence and completion coverage.

### Known Rust recall misses

These authored examples are absent from the engine's whole-input results.
The table records the resources and search stages used to reproduce each miss.

| Input | Expected candidate | Confirmed with |
| --- | --- | --- |
| `zhaojichujuzi`, `zhao'ji'chu'ju'zi` | 找几处句子 | Bundled dictionary in Swift preview and full search. Local `.silex` + `.sigram` in CLI full search. Both were checked with Chinese only and with Chinese and English enabled. |

The bundled dictionary has `找` (`zhao`), `几处` (`ji'chu`) and `句子`
(`ju'zi`). The known issue remains tracked by
[`ChineseSentenceAlternativesTests`](../Tests/SICoreTests/ChineseSentenceAlternativesTests.swift).

### Pinyin correction evaluation

`cargo test --locked -p si-engine --test conversion` includes earlier-word
correction followed by an incomplete final word, full/preview continuation,
ordinary-result preservation, dense context-conditioned completion pools,
completion confidence rejection, and atomic umlaut/explicit-separator spans.
Corrected completions must preserve the single-edit marker and raw consumption,
have no spelling-preference reward, and leave
literal/default acceptance available. Malformed separators and non-Pinyin input
must not admit the new continuation.

With the paired production resources, compare
`wobuzhdaonishibushiyige`, `wobuzhdaonishibushiyigex`,
`wobuzhdaonishibushiyigexi` and `wobuzhdaonishibushiyigexin` through
`si-cli candidates --pinyin-correction on --list window`. The earlier
`我不知道你是不是一个` stem should remain available through the incomplete
tail; `xi` can still favor another valid final word. On an intentionally installed
build, verify incremental typing/deletion, correction badges, Space/number/mouse
acceptance, Return preserving the raw misspelling, Escape, focus changes and
disabled correction. A CLI reproduction does not establish live-host behavior.

Run the CLI with the same lexicon and paired grams that will be evaluated.

```sh
cargo build --release --locked -p si-cli
python3 scripts/eval-pinyin-correction.py --grams Data/Engine/words.sigram
python3 scripts/eval-pinyin-correction.py --grams Data/Engine/words.sigram --offset 5000 --seed 361
python3 scripts/eval-pinyin-correction.py --grams Data/Engine/words.sigram --search preview
python3 scripts/eval-pinyin-correction.py --grams Data/Engine/words.sigram --vocabulary diming --show-errors
```

The script samples maintained public vocabulary and synthesizes a missing key,
neighboring-key substitution, or adjacent swap per selected spelling.
Its JSON report includes clean suggestion counts, typo
recall by edit type and Release CLI round-trip timings. It also distinguishes
misses with and without an ordinary complete Chinese result, excluding
targets already in the ordinary top four. It checks literal
fallback, full consumption, the suggestion cap and identical ordinary rows
with correction on and off. Use separate frequency bands and seeds for
calibration and evaluation. Use `--vocabulary` to sample a maintained
dictionary such as place names (`diming`) or notable people (`mingren`).
Use `--explicit-boundaries` to keep syllable apostrophes in both the clean
and mistyped spelling. Use `--cross-row-neighbors` to generate neighboring
substitutions across QWERTY rows. Use `--length-band long` for five- to
seven-character vocabulary, for example with `--vocabulary shici`. The clean ordinary-target count indicates how many expected words are
available in the loaded snapshot. Use `--show-errors` to include the generated
spelling and candidate outputs for missed targets and clean suggestions.
Use `--correction-mode higher-recall` with the same seed and vocabulary to
compare against the default conservative mode. The timings include CLI formatting
and IPC. The `on_minus_off` percentiles summarize paired round-trip differences
for the same spelling. The script alternates which setting runs first.
Use `--languages zh-Hans` with the same sample to isolate the effect of English
matches from Chinese search and ranking.
With paired grams, pass `--preceding` with synthetic text to compare both
correction settings under the same preceding context. The report records
whether context was supplied and omits the text.
With the bundled dictionary and paired grams, compare `sihuan` and `jihang`
in Higher recall with no preceding text and with `--preceding '他买了机票，准备去'`.
In the recorded synthetic check, the latter offered `四川` and `机场`
while retaining `四环` and `几行` as the first ordinary candidates.
The offline preview run measures the narrow search and includes timings
for all prefixes of a fixed set of typing sequences.
Pass `--stress` to measure clean and mistyped repetitions near the composition
length limit, separately from the vocabulary sample.
Host interactions and naturally occurring spelling errors require separate
evaluation.

For a whole-sentence smoke check with the production resources, compare
`womenjintianqugongyuan` with `womenjintainqugongyuan`,
`wozaixuexizhongwen` with `wozaixuexizhongwn`, and
`mingtianjian` with `mingtiamjian` in Higher recall. Check that the clean
spellings produce no suggestions and the edited spellings offer
`我们今天去公园`, `我在学习中文`, and `明天见` respectively.

## Manual input-method verification

Use an intentionally installed build. Follow the [local installation instructions](../README.md#install-for-local-development).
Run the cases in TextEdit, a browser field, a code editor, Terminal and an
office app. Include ordinary and secure fields, using dummy input.

- Check that SI is one selectable source under Chinese, Simplified and that closing Settings
  leaves the server available. Check upgrade from the legacy bundle identifier
  and preservation of preferences with a synthetic profile.
- Use `xcrun swift scripts/register-input-source.swift --check "$HOME/Library/Input Methods/SI.app"`
  to inspect registration. Test installation/upgrade with Developer ID Application
  signing, preserving enabled sources, saved settings and existing data. Check
  that an active process, unavailable identity or failed replacement cannot
  leave a broken installation. Check signed Installer and update behavior
  separately when preparing a release.
- Type `shi`, `he` and `nihao`. Verify applicable Chinese and English candidates
  coexist, and page to the literal. With synthetic legacy language preferences
  set to false, both languages must still work after restart.
- Type `gonglve`, `gonglue`, `gonglüe` and `gonglu:e` in an empty field; check that `攻略` is first with the bundled resources. Repeat with Pinyin correction off. Select `攻略` from `gonglve'xin` and check that only `xin` remains editable. Return must retain exact remaining source. These alias host checks remain unverified.
- Type `xian` and `xi'an` to check the syllable boundary. Test ü/v/u: variants
  and exact prefix consumption, including a trailing syllable separator.
  Choose `你好` from `nihaopengyou` using Space, a digit and a click. The exact
  remainder must stay marked and editable, without an inserted space.
- Type `iwanttobuild`, `IWANTTOBUILD`, `woxiangyaodeploy` and `MySwiftType`.
  Inspect English word spacing, case and mixed output. Return and shortcuts
  must preserve the exact pending spelling. Escape clears the composition.
- After synthetic `中文`, confirm English `hello` using Space, a number and a
  mouse click; expect `中文 hello` without a trailing space in all three cases.
  After `hello`, confirm Chinese `中文`; expect `hello 中文`. Repeat after an
  existing space, full-width space, tab/newline, emoji, punctuation, digit and a
  supplementary Han character. English beginning with an ASCII letter should
  gain a separator after every non-whitespace character, including English,
  digits, punctuation and emoji: `hello` + `world` becomes `hello world`.
  Chinese should gain a separator only after English. Existing whitespace and
  field starts remain unchanged. Repeat with the composition caret in the middle,
  mixed candidates, prefix remainders and explicit literal choices. Return/shortcuts must keep exact
  spelling, and punctuation candidates receive no decoration. Recheck focus
  changes, secure/direct input and hosts without surrounding-text support.
  Automated `CandidateSpacingTests` and `CandidateBoundaryReaderTests` cover policy,
  bounded UTF-16 reads, native-text fallback and covering-range slicing, hosts
  exposing only committed prefix text, exact spelling validation with an
  unavailable marked range, stale state rejection and submitted bytes. The
  committed-prefix-only and covering-native-range regressions fail before the
  spacing fix. A native NSTextView fixture also checks derived-range readback. These checks do not
  establish ChatGPT or other live host compatibility; repeat both script
  directions in ChatGPT using Space, numbers and mouse after installing a build
  intentionally, and check that existing spaces and focus changes remain safe.
- Type `youshihou` and verify dictionary completions such as `有时候是`
  appear only if ranked in the leading four choices. Check that at most nine
  exact word choices remain, while Chinese dictionary characters and exact
  original input stay pageable. Repeat with English completions and verify
  number/mouse selection in compact and expanded layouts.
- Type `shi` and press Down to expand while keeping the selected candidate.
  Use Down past the fifth row, then Up back to the first. The list should
  scroll one row as the highlight reaches an edge, preserving the column when
  possible. Use Page Up/Down to move several rows. Check numbers 1–6, Space and
  clicks on newly visible candidates, including a partial final row. Confirm
  that edits reset the highlighted row and scroll position. Check that prefix
  candidates have no arrow and retain their descriptions in tooltips and
  VoiceOver. Verify Home/End, backward/forward Delete and UTF-16 marked ranges
  with synthetic combining text.
- With Pinyin correction off and then on, type Chinese, English and mixed
  spelling, delete letters one by one, and insert in the middle. Every edit
  must return with current candidates, visible numbers and the first item
  highlighted. Space, digits, clicks, navigation and expansion should work
  immediately on that list. Confirm long-input response time with synthetic
  examples, especially with correction enabled. Deleting the last letter
  must close the panel. Start another composition and change composition settings or
  learning settings. Check that each confirmation inserts once and Return,
  shortcuts, cancellation and focus changes preserve their existing behavior.
- With paired word grams, compare the same ambiguous spelling after different
  synthetic preceding sentences. Change earlier sentences while keeping the
  last sentence fixed. Repeat in the middle of a field and over a selection,
  using emoji before the insertion point to exercise UTF-16 ranges. Confirm
  that the next search after a prefix commit uses the new field text. Switch
  fields or apps while work is pending and check that secure, direct-input and
  unsupported fields do not use the previous field's rankings.
- Type `three-years-old` one key at a time. Check that the window updates past
  both hyphens, offers the complete spelling before prefixes and commits it
  once via Space, number or click. Delete and retype a hyphen. Check
  `hello_world`, `C++`, `nihao-world` → `你好-world`, `xi'an` → `西安` and
  `don't`. Look for extra symbols or spaces around joins. Confirm a prefix,
  check the editable remainder, then repeat with Return, shortcuts and focus
  changes. Check that joined verbatim results do not train Personal Learning.
- Try `nihao,world`, `nihao.test`, `user@example.com`, `foo/bar` and
  `My_Type+=Value` under each composition punctuation policy. Check literal spelling,
  no duplicate delimiter insertion, and no learning from delimiter commits.
- Check compact/expanded text, numbering, symbols, pagination, keyboard use,
  and VoiceOver. In light and dark appearances, check that the selected
  candidate uses a solid system accent (blue by default) with white text and
  numbering. Check the lighter active-row tint in the expanded layout and the
  selection outline with Increase Contrast. Inspect the panel near screen edges,
  with multiple displays and during marked-text wrapping.

### Local model ranking in a host

On December 10, 2026, the Large-only AI ranking change passed 54 focused
loading, session, settings, modifier and localization tests, 33 release-script
tests, nine installer-script tests, localization/project plist validation and
the unsigned universal Release build. The app resource verifier passed and the
incremental build contained only `RerankerLarge`; Small was removed. Both retained
source model manifests passed their declared-file checksum checks. The Small
bundle remains available for offline experiments, with no weight changes.
The production Typing views were rendered in an isolated 760×900 preview with
synthetic settings/permission models, in Simplified Chinese/light and
English/dark, and visually inspected. No IMK server was started by that preview.

The full shared run did not pass: Input History storage, App Learning settings/data
browsing, candidate presentation and vocabulary/ranking checks failed, including
a storage array-bounds trap. A Small-specific integration fixture initially
failed after switching to Large; the focused rerun passed after using the
synthetic `zimu`/`看视频时请打开` Large integration case. The separate four-test
production-resource window run had 18 assertions in correction-tail and window
reference-position checks, including ranking-disabled paths. These failures were
not repaired by changing ranking policy or expected window positions; no full
baseline comparison establishes exact equivalence. No installation, native host
typing/focus, keyboard navigation or VoiceOver verification was performed.


Run `./scripts/test.sh --disable-sandbox --filter 'RankingModelLoadingTests|LanguageSettingsTests|RustConversionIntegrationTests'`
for lazy-loading lifecycle, Settings requests, missing-model fallback, shared
preexisting user snapshots, ranking toggles and superseded jobs. Ranking-quality
fixtures explicitly load Large rather than depending on startup timing.
On a normal launch, use Instruments to check that only Large's weights load
after server startup, off the main thread. Launch with ranking off and verify no
model loads. Enable AI ranking while typing synthetic input; loading must preserve
statistical conversion and the displayed selection. Model readiness alone must
not reorder the list. The next generation may use the model. Rapidly toggle AI
ranking on/off and confirm obsolete loads do not reactivate it. Check that weights
are released after in-flight scoring, including with Sentence Learning enabled
and an existing user snapshot. Missing Large weights must preserve typing without
loading a retired Small directory; toggle ranking off/on to retry. Automated
checks do not establish low-end-device startup, memory or host responsiveness.

With fresh preferences, verify **AI ranking** starts on and its saved Typing
choice survives restart, including existing `typing.localModelRanking` choices.
No Small/Large selector should appear in Settings or search. Toggle AI ranking
during a composition in TextEdit and in a browser field. Check that marked spelling
and caret survive and a stale window selection cannot commit. Check the label and
toggle using the keyboard and VoiceOver. Build over a resource directory containing
Small and verify it is removed; the app resource verifier must reject any leftover
`SIEngine/RerankerSmall` directory. Empty or unavailable preceding context uses
bounded BOS-only summed-score adjustments when ranking is enabled; disabling
ranking restores the statistical order. With an isolated synthetic
field, compare `shu` after `院子太晒最好沿着围墙多种几棵` with ranking off/on.
Check candidate selection by Space, digits and mouse, Return's exact spelling,
Escape, focus changes, secure/direct input and an unsupported context reader.
With empty preceding text, compare `nirenweizhezhongfangshihaoma` with ranking
off/on: the local resource case should promote `你认为这种方式好吗` above
`你认为这种方式号码` when enabled. The nine-character window budget remains one
constructed result. Separately check `haoma` after both `方式` and
`你认为这种方式`: the conditional-probability adjustment should rank `好吗`
above `号吗` with the local base resources and no personal state.
Check lower-ranked choices such as `好麻`: an ordinary whole result outside the
model pool must receive the pool's worst adjustment rather than zero. Prefix
scores and exact original input must remain independent of that full-input pool.
A trailing sentence boundary must clear LM context. No typing or pause may
commit a prefix automatically. Native host behavior remains a manual check.

Rust tests compare whole-sequence conditional probabilities and BOS probabilities,
relative eight-bit clipping before the 0.8 weight, negative adjustments,
unscored ordinary whole candidates receiving the worst pool adjustment, zero-context/budget
fallback, deterministic repeated scoring and bounded exact-byte LRU eviction.
Cache contention must not wait or change scores; no inference holds its lock.
The shared Swift integration verifies both correction modes, unchanged lexical
scores/identities, signed bridge values and zero adjustment for prefixes, literals,
personal phrases and verbatim paths. Completion/correction results can receive
the pool fallback without model inference. Identical output text reuses its
computed adjustment across language identities.
`small_reranker_limits_conditional_probability_gaps_and_uses_bos_for_empty_fragments`
verifies that
context can overcome moderate statistical gaps but not the configured bound.
A rare-homophone regression verifies that a higher unconditional-to-conditional
lift cannot override the higher conditional probability of `好吗` over `号吗`.
The pool-limit test retains all seventeen homophones while scoring only sixteen
and assigning the seventeenth the lowest pool adjustment. The same policy covers
BOS-only scoring, completions and configured pool limits.
Configuration tests load custom parameters, remove the file before conversion,
and cover zero weight, invalid/nonfinite values and missing/unknown fields.
These checks do not establish native keystroke latency or representative accuracy.

### Engine tuning configuration

Run `cargo test --workspace --locked`. The configuration range matrix tests
every documented engine parameter at both endpoints, outside its range, with
nonfinite/nonnumeric values, duplicate keys and fractional integer limits.
Additional checks reject inconsistent preview/full widths and correction leads,
missing fields and unknown/duplicate sections. Older base/user-only files use
embedded engine defaults.

`configured_search_widths_include_sixty_four_path_completion_masks` uses a dense
synthetic lattice at widths 1, 31, 32, 33, 63 and 64, verifies full/preview order,
determinism and exact literal preservation. A mask unit test covers every bit
at the 64-path boundary. Custom conversion fixtures check model pool/context/
candidate token limits, spelling costs, completion limits, abbreviation costs,
correction edit costs and confidence margins. Statistical unit fixtures check
independent prior/weight controls and matching sentence-start pruning bounds.
The CLI workflow test verifies that `--config` changes real conversion scores
and rejects an out-of-range width before modifying any resource.

The hard parameter ranges do not establish native host latency at their maxima.
App defaults remain embedded and require a rebuild/reinstall to change; these
tests do not enable live configuration reload or verify native host behavior.

The English model-gap regression checks the default 4-bit cap before weighting
and configurable zero/32-bit limits. Synthetic bilingual fixtures exercise
scored English words and unscored completions/fallbacks with both preceding
context and BOS scoring. They verify unchanged Chinese adjustments, exact
candidate bytes/evidence, deterministic results and literal preservation.
Unit coverage keeps mixed candidates on their existing limit and checks that
smaller penalties survive unchanged. Configuration tests cover the numeric
range and older ranking sections inheriting the new key. Native host ranking
and representative bilingual quality still require manual checks; this change
does not install or reload an input method.

### Pinyin correction in a host

With fresh preferences, verify Pinyin correction starts on in Typing Settings.
Turn it off, restart SI and verify that the choice persists, then turn it on again.
In TextEdit and a browser field, type `nihoa`. Check that `你好` is labeled
as a spelling correction and the original spelling remains selectable.
Accept with its displayed number, a click and arrow navigation followed by
Space. Confirm each inserts the candidate once. Navigate to the suggestion,
then type a comma or Tab and verify it does not accept the suggestion or
convert the delimiter. Check that the first displayed candidate is initially
highlighted, including when a statistical correction ranks first. Space
confirms the highlighted candidate. Return preserves the original spelling.
With the paired resources and a blank field, type `yehsi` and verify that
`也是` is highlighted in slot 1. Check that the leading corrections share
the four-choice shortlist rule with constructed results and completions.
Use VoiceOver to identify the suggestion in both candidate layouts. Change the setting
during composition and verify obsolete results cannot restore suggestions.
With the switch on, type `nihaoo` and `nihaox`.
Verify that the list contains the exact spelling and offers no whole spelling
correction to `你好` for either input. Repeat the `nihoa` case with the switch
off and check a secure field stays free of correction suggestions.

Verify that opening the expanded candidate list alone does not accept a
correction. Type `nihao` as a clean control with the switch off and on.
Exercise deletion in both modes and check that the first candidate is
highlighted for each edited composition.

## Candidate positioning

`CandidatePlacementTests` covers fresh inline-start samples across host layout and
screen changes, stable placement when the reported start does not change,
supplementary/right-to-left spelling, unavailable geometry and recovery, prefix
remainders, reset, five-point gaps, exact bottom-edge fits, below/above placement,
vertical clamping and global display coordinates. `CandidateGeometryReaderTests`
covers querying only inline zero on every update, including unchanged marked
text, malformed/subnormal or off-screen rectangles, and cancellation/focus changes
during host calls. Document `firstRect` no longer supplies candidate geometry.
`CandidatePanelOwnershipTests` covers focus ownership and actual AppKit panel
placement while candidate widths and expansion change. A visible expansion near
the bottom flips above the sampled line before deferred resampling; collapse
returns below, retaining order/selection and all rows/controls within the panel.
`CandidateWidthTests` covers six-to-one column fitting, mouse/digit agreement,
fractional remaining width, oversized labels and the hard 480-point minimum,
including leftward adjustment and overflow on displays narrower than the minimum.
`CandidateSelectionTests` covers paging through all choices, including literal
input, at each column count.

On an intentionally installed Debug build, first reproduce the Spotlight search
case with synthetic `x` or `dd`. Repeat opening/closing the search window, clearing
text, cancellation, prefix confirmation, and expanding/collapsing candidates.
The candidate panel must leave a five-point gap below the actual input line,
without covering its spelling or underline. Every panel refresh must obtain a fresh inline-zero line-height sample, rather
than a document firstRect or a cached anchor. Match its final window frame to the screenshot in
screen points. Repeat on Retina and external displays with negative global origins.
These checks establish whether the new geometry path actually fixes Spotlight;
unit tests and a build alone do not establish that result.

Repeat in a new Codex or Claude composer, Chrome web input/address bar, Safari,
Notes, TextEdit, VS Code, Terminal and a WeChat draft or Moments reply. Start in an
empty field, then after literal text, deleting all text, cancellation and prefix
confirmation. Marked text must be sent before measuring the start. Unsupported
geometry must clear the previous sample and hide the panel; the next panel
refresh retries inline zero, without querying another character or the mouse.

Type `xianzaiwomenfenci`, deleting and retyping the final `i`. Segmentation may
change from `fenc` to `fen ci`. With an unchanged start rectangle the panel stays
put; if the host moves that start during layout, the next refresh follows it.
Continue until text wraps, delete back and use Home/End: all measurements must
still use inline zero rather than the caret or a later visual line. Repeat with
digits, underscores, supplementary characters and an expanding bottom-aligned
field. Move or scroll the host during composition, then type another synthetic
character to trigger a refresh and verify the newly reported start is used.
No idle polling or immediate tracking without a panel refresh is implied.

Confirm prefixes with Space, digits and mouse. The next update must use the
remainder's current inline start instead of retaining the original composition's
screen position. Check compact/expanded layouts, keyboard use, VoiceOver,
light/dark appearance and focus. Near the Dock, expansion may flip above the
sampled line and collapse may return below; both sides leave five points of space
when they fit. When neither side fits, the full frame stays within visible
vertical bounds. At the right edge it shifts left to retain 480 points without
changing the sampled start. Longer candidates reduce columns before truncating
one label. A display narrower than 480 points retains the full width at its visible
left edge. Verify all digits and mouse choices, paging, and recovery of more
columns in a new composition with more horizontal space. Width changes must lay
out current text before deferred placement resamples the start.

Delete all spelling, press Escape, commit, switch focus and enable a direct-input
rule in separate compositions. A queued update must not restore a dismissed panel
or use another client's position. Check shortcuts and host event routing. Record
which hosts, keyboard/VoiceOver and appearance cases were actually verified.

Live host behavior requires login-session verification. Save screenshots and record the sampled line and final panel frame when manually debugging positioning.

For the November 30, 2026 empty-composer positioning change, all 36 focused tests
in `CandidatePlacementTests`, `CandidateGeometryReaderTests`, `MarkedTextStateTests`
and `CandidatePanelOwnershipTests` passed, as did the Debug app build. The full
Swift suite still reports vocabulary/ranking and Input History restore failures;
its reported failure locations match the preceding local full-suite log. No
installation or live WeChat, keyboard/VoiceOver, or appearance check was performed.

For the December 2, 2026 candidate positioning change, all 34 focused tests
in `CandidateGeometryReaderTests`, `CandidatePlacementTests`,
`CandidatePanelOwnershipTests`, `MarkedTextStateTests` and `CandidateWidthTests`
passed, as did the unsigned Debug app build. The full shared test run did not
pass: it reported 50 unexpected issues and eight known issues in Input History
restore, App Learning data/settings and vocabulary/ranking checks. An App Learning
data test also terminated with an index-out-of-range error. These failures are
reported separately from the positioning checks; no baseline comparison of the
other in-progress changes was performed. No installation or live Spotlight,
host typing, keyboard/VoiceOver or appearance verification was performed for this
revision. Search-field compatibility remains unverified until that native check.

## Inline composition presentation

On an intentionally installed build, compare SI with macOS Pinyin in ChatGPT,
TextEdit and a browser address bar using synthetic `nikankanzheshi` and `bi`.
SI should show inline spelling with a thin, unselected underline while its
candidate panel stays available. Decoded source boundaries may insert
display-only spaces; Return must submit exact source spelling without those
spaces. Verify typing, deletion, Left/Right, Home/End, Escape, Space, number and
mouse confirmation, including a prefix that leaves the remainder marked.
Repeated candidate updates must not select all spelling or reset the caret.
Check light/dark appearance, VoiceOver and the host's own font/text color.

Separately record whether each host updates suggestions or autocomplete during
composition. Underline styling does not guarantee that behavior. Compare the
same host/version and input against macOS Pinyin; do not infer committed text
from either an underline or an autocomplete result. Package tests and builds do
not establish live ChatGPT, browser or other host compatibility.

## Settings navigation

Input History has been removed. Verify its sidebar page, recording switch, history manager and export actions are absent in both interface languages, including search. Use synthetic input to recheck Space/number/mouse prefix selection, Return, punctuation, cancellation, shortcuts and focus changes; conversion and independent learning should retain their existing behavior. Older verification entries below describe the code at their recorded dates, including retired history tests.

On the first Settings open in an SI process, check that the window is centered in the pointer display's usable area, excluding the menu bar and Dock. Drag it, close and reopen it, and confirm the moved position is retained. Repeat on another display without running installed and built copies together.

The December 4, 2026 natural-layout centering revision passed the unsigned Debug build and an isolated actual-Settings probe: the displayed 760×552-point outer frame was centered in a 1512×949-point visible area. Assertions confirmed Search Settings had no editor on first open or reopen; ten explicit focus/input/clear cycles completed and reopening preserved a moved frame. The earlier `setContentSize` call was removed because that version automatically started search editing. Positioning now waits for the first normal resize with nonempty content, without overriding size, forcing layout or assigning focus. The probe started no IMK server; installed input-menu and multi-display behavior remain unverified. The full Swift suite retained its storage, settings and vocabulary/ranking failures.

Run `./scripts/test.sh --disable-sandbox --filter ControlInputFocusTests` for the Settings self-focus boundary. The focus service must reject the current PID and SI's current/legacy/running bundle identities before scheduling a read, including focus notifications and shortcut requests, while still reading an eligible external app. The low-level reader must return no snapshot for its own PID before AX observation.

On December 4, 2026, these ten focus-service tests and the unsigned Debug build passed. An isolated executable loaded the actual Settings page from the Debug app library, enabled focus memory with synthetic preferences and completed ten cycles of focusing **Search Settings**, entering synthetic text and clearing it; the main actor resumed after every step. It did not start an IMK server or exercise the installed input-menu path. The full Swift suite still failed in storage, settings and vocabulary/ranking tests, including the previously observed storage index-out-of-range crash. Native installed SI focus, SI-keyboard composition, keyboard navigation and VoiceOver remain unverified. Do not infer the reported hang is resolved from this isolated check alone.

For the installed regression, leave SI selected and enable input-area English mode memory, open Settings from SI's input menu, then click **Search Settings** before typing. Verify focus and typing remain responsive; search in English and Simplified Chinese, clear with Escape/the clear button, and repeat after closing/reopening Settings and switching back from another app. Repeat with memory off and with App Learning independently on/off. Verify external-app input-area memory still works. Do not run installed and built copies together.

1. Open **SI Settings…** from the input menu. Confirm **Typing** opens first and shows the **English Mode** group above composition controls. The group includes the shortcut, **Automatically Remember English Mode** (**自动记忆**), remembered-area count/clear and **English Mode by Application** (**按应用配置英文模式**). There is no Direct Input sidebar page. Search for “English Mode”, “自动记忆” and “按应用” and confirm Typing is shown. Ordinary conversion keeps both languages enabled.
2. Use the sidebar with the mouse and keyboard. Confirm selection and the page heading agree, the detail pane scrolls independently, and switching pages starts at the heading. **General Settings** (**通用设置**) contains **Appearance** (**界面**) with display language and theme controls, and **Punctuation** (**标点符号**) with default and individual symbol styles. Search for “punctuation”, “appearance”, “accessibility” and “标点” in the corresponding interface languages. Check a search with no matches, clear it with Escape or the clear button, and verify the full sidebar returns.
3. Visit Personal Phrases, Personal Learning and App Learning. Confirm each management sheet opens and closes, each consent switch is independent, and canceling clear confirmations leaves stored data intact. Use synthetic data. Check the two experimental permission statuses and the update availability in **About SI**.
4. Repeat in English and Simplified Chinese at the minimum window size, in light and dark appearances and with Increase Contrast. With VoiceOver, confirm the sidebar selection, page and group headings, control labels and switch values are announced. Check keyboard focus on returning from management sheets. In Typing, expand **About Automatic Memory** (**自动记忆说明**) with the keyboard and confirm the explanation remains readable and its expanded state is announced.

### Display language

On November 30, 2026, the standalone Appearance/界面 sidebar revision passed the unsigned Debug build and all four localization tests. The full Swift run still reported 46 existing issues (including eight known issues). Isolated 760×520 English dark and Simplified Chinese light snapshots were visually inspected for the independent entry, matching page heading and Language/Theme groups. No installation, native keyboard or VoiceOver check was performed.

Run `./scripts/test.sh --filter 'InterfaceLanguageSettingsTests|LocalizationTests|CandidateDescriptionTests'` for live observable bundle/locale changes, language persistence, invalid-value fallback, matching translations/format arguments, candidate cache relocalization, unchanged input-language/consent settings and exact user-text preservation.

Open **Appearance** and find **Display language** with **Follow System**, **中文（简体）** and **English**. Select each option using the keyboard and mouse. The default is Follow System; every choice is saved and applied immediately, with no restart reminder. Keep Settings open while switching repeatedly, then close/reopen it and confirm the last choice remains selected. Check the sidebar, search, dynamic labels, existing error/status messages, window title, open management sheets and Saved App Data windows. Follow System must immediately restore macOS app-language negotiation (including English fallback for unsupported preferences). Reopen the input menu and verify its labels. During a synthetic composition, verify candidate tooltips/accessibility text relocalize even when candidate identity and content are unchanged; spelling, exact output bytes, selection, page and AI request state must remain intact. Display changes must leave input languages, direct-input rules, learning/history consent and saved personal data unchanged. Repeat at minimum window size in light/dark appearance, with keyboard navigation and VoiceOver. Native installed input-menu/host and VoiceOver checks remain manual.

On November 30, 2026, the live display-language follow-up passed the unsigned Debug app build, localization plist validation and all ten related settings/localization/candidate-description tests. The full Swift run reported the same 46 issues (including eight known issues) in Input History restore, candidate presentation and vocabulary/ranking; it did not pass. An isolated renderer kept one hosting view and window alive while switching English → Simplified Chinese → Follow System. Its 760×520 light/dark snapshots were visually inspected; dynamic labels, native SwiftUI strings, the picker and the AppKit window title changed immediately, including returning to English and Chinese system preferences. It did not start an IMK server, read host text or change SI preferences. No installation, native input-menu/host interaction, keyboard or VoiceOver verification was performed.

### Appearance

Run `./scripts/test.sh --filter 'AppearanceSettingsTests|CandidateAppearanceTests|LocalizationTests'`. Synthetic fixtures cover default/invalid System fallback, saved overrides at startup, immediate application and clearing of overrides, unchanged language/consent preferences, and one retained candidate panel switching Light → Dark → System in compact/expanded layouts. They compare actual rendered background brightness and verify candidate rows, exact text, selected item, numbering, expansion, frame and nonactivating behavior. Set `SI_APPEARANCE_SNAPSHOT_DIRECTORY="$PWD/.build/appearance-snapshots"` on that command to retain candidate PNGs.

Open **Appearance → Theme** and use the keyboard and mouse to choose System, Dark and Light. Settings, open management sheets/data windows and the candidate panel must change immediately and retain the saved choice after reopening/relaunch. In System mode, change macOS appearance and check that both Settings and a candidate panel follow without reselecting the setting. Repeat with automatic system appearance, light/dark host apps, Chinese/English UI, Increase Contrast and VoiceOver. Check selected/unselected text, source indicators, expansion controls and the AI row in compact and expanded candidate layouts. Appearance changes must preserve composition/caret, candidate/page selection, anchor, current AI request and exact commit bytes, and must not activate the candidate panel or change the host's theme. Native automatic system switching, host typing, keyboard and VoiceOver checks remain manual.

On November 30, 2026, the appearance revision passed the unsigned Debug build, localization plist validation and all seven focused appearance/localization tests (including both compact/expanded panel cases). The full Swift run completed with the existing 46 issues (including eight known issues) in Input History restore, presentation ordering and vocabulary/ranking; it did not pass. Visually inspected synthetic candidate PNGs cover selected/unselected text, mixed/literal content, punctuation badges and the AI row in both layouts and appearances. An isolated production-UI renderer switched one retained Settings window through Light/Dark/System in English and Simplified Chinese at 760×520, using actual AppKit appearance inheritance. No installation, IMK server, real host text, automatic system scheduling, native keyboard or VoiceOver verification was performed.

### Candidate font and colors

Run `./scripts/test.sh --disable-sandbox --filter 'AppearanceSettingsTests|CandidateAppearanceTests|CandidateWidthTests|CandidateViewTests|LocalizationTests'`. Candidate customization fixtures cover persistence/reset, invalid data and size/color bounds, unavailable-font fallback, opaque sRGB round trips, immediate retained-row updates, font-sized label/window heights, exact candidate bytes, click identities and disabled pending rows in compact/expanded layouts.

Open **Appearance → Candidate window** in both interface languages. Choose System font and installed Chinese/Latin fonts, set sizes from 12 to 32 points, enable Custom candidate colors and change all four colors. Check the preview, selected/unselected text, number/source badges, expansion control and AI row in light/dark modes and Increase Contrast. Disable custom colors and confirm automatic colors return; reenable and confirm custom values remain. Reopen Settings/relaunch to check persistence, then Restore Candidate Defaults and confirm only candidate styling resets. Use keyboard navigation and VoiceOver for the font picker, size stepper, color wells and reset button, including at the minimum Settings size.

On an intentionally installed build, type synthetic Chinese/English/mixed text in TextEdit and a browser. Change fonts/sizes with a composition visible, including near screen edges, on later pages and in expanded/pending states. Wider glyphs may reduce page size; highlighted identity, ordering and exact commit text must remain intact. Check Space, number/mouse confirmation, prefix remainder, Return, Escape, focus changes and host shortcuts. Confirm no focus transfer or host-font changes. Native Settings/host/VoiceOver checks remain manual unless explicitly recorded.

On December 10, 2026, candidate customization passed the unsigned Debug build, all 38 focused appearance/view/width/localization tests, localization plist validation and diff whitespace checks. Synthetic snapshots of the production candidate controls in English/Simplified Chinese, light/dark appearances and default/custom styles were visually inspected at a 496-point content width, together with 32-point compact/expanded candidate cards. The full Swift run did not pass: App Learning, ranking/vocabulary and presentation failures, plus a storage-test index-out-of-range crash, were reproduced at the unmodified HEAD with the same fixture resources and issue locations. No installation, input-method server, live host typing, native keyboard or VoiceOver verification was performed.

## Fixed bilingual input and Chinese registration

For `TICapsLockLanguageSwitchCapable`, intentionally install the rebuilt app in a
login session with SI and a Latin source such as ABC available. Enable the
system **Use the Caps Lock key to switch to and from…** preference. Check one
tap of Caps Lock (中／英) switches SI → ABC and back in TextEdit, a browser,
an editor and Terminal. Verify uppercase/long-hold behavior and repeat with the
system preference off. Switch with pending synthetic spelling and with candidate
work pending; check for dropped or duplicate text, stale candidates and focus
changes. Record the actual pending-spelling outcome. Reopen System Settings if
registration is cached; report any need for logout/login without forcing it.
The system switch must not modify SI's English-mode app/area rules. Replace the
English-mode shortcut with Control–Option–I and verify standalone Shift no longer
toggles it, while Shift typing and selection still work. These installed checks
remain unverified until performed; do not install or change system preferences
as incidental validation.

On December 12, 2026, the Caps Lock declaration passed source/built plist lint,
the built Boolean-value check and the unsigned Debug build. The full shared run
with `./scripts/test.sh --disable-sandbox` failed in App Learning storage/settings,
candidate presentation and vocabulary/ranking, including a storage array-bounds
trap. No baseline rerun was performed. No installation, system preference change
or live input-source/host verification was performed.

The App Learning and English Mode managers share one UI. Run `./scripts/test.sh --disable-sandbox --filter 'ApplicationListTests|ApplicationDiscoveryTests|perAppDisabling|releasingDisabledAppSessions|LocalizationTests|LanguageSettingsTests'` for the focused shared-list checks. Verify both managers show the same header/search/list/footer layout with their own feature label and default switch state. Search by name and identifier, filter All/Enabled/Disabled, toggle inside a filter, clear search and press Escape with/without a query. Add a synthetic app outside the standard folders, Refresh, and verify it remains in the current window. Check saved unavailable apps stay manageable and duplicate names can be distinguished by their identifier tooltips/accessibility labels. Check Tab/Shift–Tab, Space on switches, Return/Done, VoiceOver, Increased Contrast, both display languages and light/dark appearance. These checks do not change the independent feature consent, global switches or input-mode semantics.

On December 4, 2026, the shared-manager change passed all 25 focused tests above and the unsigned Debug build. Standalone native previews using synthetic app metadata were rendered and visually inspected for English/light, Chinese/dark, the English Mode adapter and an empty list at 700 × 620 points. They do not start an IMK server or modify user preferences. The offscreen harness emitted an NSTableView reentrancy warning; installed behavior, complete keyboard navigation, VoiceOver and Increased Contrast remain unverified. The full suite still failed in the existing App Learning data/settings, Input History and vocabulary/ranking cases, including the storage index-out-of-range crash. No input-method installation or live host conversion check was performed.

Run `./scripts/test.sh` and `./scripts/build.sh`. `LanguageSettingsTests` covers all four legacy language-enable combinations and verifies that both languages remain enabled across restart without changing direct-input rules or recording consent. Core/library language-filter tests remain applicable to their explicit request APIs.

On an intentionally installed build, confirm that **SI** appears under **Chinese, Simplified** in System Settings → Keyboard → Text Input → Edit → +, with exactly one selectable source. Run `xcrun swift scripts/register-input-source.swift --check "$HOME/Library/Input Methods/SI.app"`; it must report primary discovery language `zh-Hans`. Test both a fresh installation and upgrade from the previous English classification, keeping the same bundle/source identifier and connection name. Reopen System Settings; if registration remains stale, log out and back in without forcing a logout or changing enabled sources from scripts.

Open the input menu and **Typing** settings: neither should offer English/Chinese enable switches. Settings, Open Secure Notes and Check for Updates remain in the menu, and display-language selection remains under Appearance. Check keyboard navigation, VoiceOver and both interface languages in light/dark appearance. With synthetic legacy language flags set to false, restart and type `he`, `nihao`, `iwanttobuild` and `woxiangyaodeploy`: bilingual/mixed conversion and exact literal submission must remain available. Repeat in TextEdit, a browser field, an editor and Terminal, including focus changes, prefix commits and host shortcuts. Direct-input app rules still override conversion; learning/history consent and existing data must remain unchanged. Automated tests/builds do not establish native registration, menu routing, accessibility or host compatibility.

On December 2, 2026, removal of the language-enable controls passed 40 focused settings/localization/bridge tests (including the four legacy-language combinations), the unsigned Debug app build, source/packaged plist checks, registration-script type checking and installer shell syntax checks. The packaged primary language is `zh-Hans`; bundle/source IDs, controller name, connection and Latin/Hans repertoire are preserved. Website generation/link checks and generated release installation-copy checks also passed. The full Swift suite did not pass: it reported vocabulary/ranking, presentation and app-data failures, and a storage test terminated with an array-bounds trap. No installation, live registration-category refresh, host typing, keyboard or VoiceOver check was performed.

## Segmented marked spelling

`MarkedTextPresentationTests` covers Chinese syllables (`chileme` → `chi le me`),
English words (`iwanttobuild` → `i want to build`), mixed candidates, incomplete
Chinese readings, casing, ü/u: aliases, explicit apostrophes, UTF-16 caret
offsets, prefix remainders, literal commits, and rejected stale results. Deferred
edit regressions cover repeated typing/deletion without clearing existing display
spaces, rebased cuts around middle edits, caret-only updates, fresh result
replacement, exact Unicode bytes and client/reset isolation.

With Pinyin correction enabled, type `nihoa` in TextEdit and a browser
field. When 你好 leads, check for `ni hoa`. Move the caret across the space
and verify that Return submits `nihoa`. Repeat and confirm 你好 with Space.

On an intentionally installed build, repeat these synthetic inputs in TextEdit
and browser fields. Check Home/End, backward/forward deletion near visual spaces,
candidate navigation, Space/number/mouse confirmation, prefix selection, Return,
shortcuts, Escape and focus changes. Only real source characters should be edited;
Return/shortcuts must preserve spelling without display spaces. Type
`woshizhege` one letter at a time and then append/delete more letters rapidly:
existing spaces must not disappear during pending conversion and reappear with
each result. Actual new segmentation may still move a boundary. Repeat with
middle edits and prefix confirmation; a new composition must not inherit old
spaces. Check rapid typing and deletion, unknown identifiers, disabled languages,
caret positioning near screen edges, light/dark appearance and VoiceOver. These
native host and spoken accessibility checks remain unverified by package tests.

On December 3, 2026, pending marked-spelling segmentation retention passed all
14 focused `MarkedTextPresentationTests`/`MarkedTextStateTests` and the unsigned
Debug app build. The full `./scripts/test.sh` run did not pass: vocabulary/ranking,
candidate ordering, app-learning data/settings and Input History restore tests
reported failures; the storage test process also terminated with an array-bounds
trap (signal 5). The marked-text suites passed within that run. No installation,
live host typing, keyboard, VoiceOver or appearance check was performed.

## Tab word editing

Run `./scripts/test.sh --filter 'WordEditingTests|WordBubbleTests|LanguageSettingsTests'`.
In TextEdit and a browser field, type `anzhaozhegeshixianba` and repeat with
explicit apostrophes. Check Tab from the start and Shift-Tab from the end,
wraparound and rapid reversal. Press Tab immediately after typing, before final
results arrive, and repeat with Shift-Tab and several rapid Tabs. With word editing
enabled, test a single word, an English candidate and unknown spelling too. None
should commit spelling or move host focus on Tab. With conversion pending, type
another letter or press Escape after Tab and verify no delayed editor appears.
Disable word editing with candidates visible and verify Tab stays in SI without
committing. Hide the panel and verify normal boundary/host behavior returns. Empty
composition, secure/direct input and Command/Control/Option shortcuts retain their
normal routing. Select `shi xian`, shrink and expand by one
syllable with Shift-Left/Right, and choose a different word by number or mouse.
Repeat with `wobuzhidao` and a nonfirst main candidate. In the bubble for
`zhi dao`, click its first `知道` choice and repeat using digit 1. Verify the
reading gains a checkmark, the main selection and all candidate rows stay intact,
and no whole-candidate 1 action or host insertion occurs. Select a different local
word too. With Personal Learning enabled, unchanged confirmations add no correction
evidence. The acknowledgement survives the local candidate refresh.
Verify the rest stays intact, the last word never auto-commits and Space inserts
once. Check Escape, exact Return, deletion, shortcuts, focus change, secure and
direct input, disabling the option and switching to a single word or English.
Verify all original candidate rows and numbers remain visible after Tab.
Check the independent Input → Word Editing page and its persisted toggle.
Check matching fonts and selected-text colors in the bubble and original list.
Check the bubble above and below, near the Dock and screen edges, on another
display, under Reduce Motion, with custom fonts/colors, VoiceOver and both
appearances. Confirm it never takes focus or restores stale choices. With
Personal Learning enabled only final explicit replacements should train.
Native host and accessibility checks remain pending.

On December 16, 2026, the retained-list UI revision passed focused word editing,
AppKit bubble ownership/placement/animation, custom font/selected-text colors,
settings and localization tests, plus the unsigned Debug build. Synthetic AppKit
renders were visually inspected with the original rows and numbers retained.
The complete Swift run still reported App Learning data/settings and existing
vocabulary/ranking failures, including an App Learning array bounds crash.
Installed host routing and VoiceOver remain unverified.

The subsequent visible-window Tab fix passed the pending/final conversion, repeated
Tab, cancellation and unsupported-candidate session tests, the standalone AppKit
visible/hidden/pending window routing test, and the unsigned Debug build. The
full suite still reported the App Learning and vocabulary/ranking failures above.
A later rebuild of tests was blocked by concurrent QuickCommandTests changes;
the standalone window test was rerun from its already compiled test binary.
Native host routing remains unverified.

The sentence-final confirmation feedback change passed nine focused core,
localization and AppKit tests, including clicking local choice 1 while main choice
2 remains selected, stale-button rejection and neutral unchanged confirmation.
The unsigned Debug build passed. The full suite retained App Learning and
vocabulary/ranking failures. Installed host and VoiceOver checks remain pending.

## Configurable punctuation

Run `./scripts/test.sh --filter 'Punctuation|CompositionBoundaryTests|LanguageSettingsTests|LocalizationTests|CandidateBoundaryReaderTests|PrecedingTextReaderTests'`. Synthetic coverage includes native NSTextView insertion edges, expanded UTF-16 ranges, stale field reads, Han and punctuation classification, matching styles across standalone and confirming marks, explicit overrides, persistence, reset and existing confirmation safeguards. These checks do not establish live InputMethodKit routing.

On an intentionally installed build, use English and Simplified Chinese, keyboard navigation, VoiceOver and both appearances. Check **General Settings → Punctuation** defaults to Smart with every key following the default. Verify **Typing → Punctuation during composition** defaults to Smart Confirmation and there is no punctuation candidate switch. Check both pages in search. Restart with saved settings, including the previous English style with Chinese comma and period. Restore Default Punctuation must clear overrides without changing confirmation or consent.

In TextEdit, a browser field, an editor and Terminal with conversion enabled, exercise the following cases.

- With no composition, try each `, . / ; ' " : ! ? ( ) [ ]` after a Han character and a Chinese mark. Check English output after Latin letters, digits, emoji, spaces, newlines, at field start and with unavailable context. Replace a selection and check the character immediately before it. Verify one mark, no candidates, no space and no learning.
- Type `他说“Hello”`, `Mac(中文)`, `中文【Mac】` and nested parentheses with the inner text committed before the closing key. Interleave quotes. Move the caret and change fields or clients, then verify an unmatched closing mark follows its local context. Test explicit English slash and Chinese comma, contradictory closing overrides, both fixed styles and restoring Follow default.
- Check `nihao,` → `你好，`, `nihao!` → `你好！` when 你好 is selected. Confirm mixed results ending in Latin letters, Han and Chinese marks. Check paired marks across composition and standalone events. Verify `nihao.test`, `example.com`, `user@example.com`, `foo/bar` and `ni'hao` stay editable. Repeat with English completions, corrections, prefixes, personal codes, Return, Tab, Escape, shortcuts and focus changes while conversion is pending. Check Keep Composing and Confirm Candidate retain their saved behavior.
- Repeat in secure fields and direct-input apps and with Command/Control/Option shortcuts. Confirm pass-through without replacement or context reads. Verify iOS retains its separate punctuation defaults.

On December 3, 2026, direct Chinese punctuation passed 42 focused punctuation,
composition-boundary, settings and localization tests, the unsigned Debug app
build, localization plist validation and matching 395-key catalogs. Package tests
used `--disable-sandbox` because nested SwiftPM sandbox creation was unavailable.
The full Swift run did not pass: vocabulary/ranking, presentation, app-learning
data/settings and Input History restore failures remained, and storage tests
terminated with an array-bounds trap (signal 5), matching the failure categories
recorded above. The punctuation/settings suites passed within that run. No
installation, input-method restart, live host, keyboard, VoiceOver or appearance
check was performed.

On December 5, 2026, configurable punctuation passed all 48 focused punctuation,
composition-boundary, settings and localization tests, the unsigned Debug app
build, matching localization catalogs and plist validation. Tests used
`./scripts/test.sh --disable-sandbox --filter 'PunctuationConfigurationTests|PunctuationSettingsTests|ChinesePunctuationTests|PunctuationCandidateTests|CompositionBoundaryTests|LanguageSettingsTests|LocalizationTests'`
because nested SwiftPM sandbox creation was unavailable. An isolated renderer
using the production punctuation page, sidebar, groups/rows and settings model
was visually inspected in English/Simplified Chinese and light/dark appearance,
including the 760×520 minimum window and the full scroll content. This renderer
did not run the input-method server or inspect host text. The full Swift run did
not pass: vocabulary/ranking, candidate presentation, App Learning and Input
History restore failures remained, and storage tests terminated with an
array-bounds trap (signal 5), matching previously documented failure categories.
The new punctuation suites passed in that run. No installation, live host typing,
keyboard-only interaction or VoiceOver check was performed.

<a id="direct-input-by-application"></a>

## English mode

The December 3, 2026 missing-key-up regression was reproduced before the fix: after ordinary key-down events without matching key-ups, two subsequent standalone Control taps both failed. The IMK recognizer now treats ordinary key-ups as optional; only the AppKit recorder retains a complete held-key set. Focused checks cover typing followed by repeated taps without key-ups and a Control–C chord without a delivered C release followed by a fresh tap. The installed Debug app was confirmed to include the Control gesture implementation with no saved shortcut override; this is not a live event trace or proof of the reported hosts’ exact event sequence. The fix passed all 27 focused gesture/shortcut/input-area/localization checks and the unsigned Debug build. The full shared run still failed in Input History restore, App Learning, presentation ordering and vocabulary/ranking, with the storage target again terminating after an out-of-range assertion; no new baseline comparison establishes exact equivalence. The running input method was not replaced or restarted. Native Chrome/Warp verification after installing the fix remains required.

On December 3, 2026, the standalone-Control shortcut follow-up passed all 25 focused shortcut, modifier-gesture, input-area mode and localization tests. The unsigned Debug build passed. An isolated AppKit recorder smoke check exercised both sides of all four supported modifiers, release-only recording, long-hold rejection and preservation of a Control–Shift–I recording without an extra modifier recording. Updated 760×520 Simplified Chinese/light and English/dark settings snapshots were visually inspected with preview settings/permission models. This did not start an IMK server. The full shared run still failed in Input History restore, App Learning, presentation ordering and vocabulary/ranking; the storage target terminated with an out-of-range assertion. No baseline rerun establishes exact equivalence with prior failures. No installation, native IMK modifier/key-up/mouse routing, games, focus timing or VoiceOver verification was performed.

On December 3, 2026, the English mode UI reorganization passed the unsigned Debug app build, all 10 focused control-memory/shortcut/localization tests and localization plist validation. Isolated 760×520 Simplified Chinese/light and English/dark snapshots of the production settings views were visually inspected with preview-only settings/permission models; no IMK server was started. Longer memory details are collapsed under **About Automatic Memory**. The full shared run did not pass: Input History restore, App Learning, candidate presentation and vocabulary/ranking checks failed, and the storage target terminated after an out-of-range assertion. These categories overlap earlier recorded failures; no baseline rerun establishes exact equivalence. SI was not installed or restarted; native typing, keyboard navigation and VoiceOver remain unverified.

Automated validation on December 2, 2026 passed all 52 focused settings, input-session, deferred-candidate and localization tests, including the 10 new control-identity/memory tests, and the Debug app build. The full shared test run still failed in history export, App Learning and vocabulary/ranking checks; the storage target also terminated after an out-of-range assertion. These results do not establish native host compatibility.

The December 3, 2026 compact-identity follow-up passed all 16 control-input tests and the unsigned Debug app build. Offline replay through the production encoder distinguished each pair of supplied WeChat, Warp and Codex exports, including both 34-node Codex paths. The full shared test run still failed in history export, App Learning, presentation ordering and vocabulary/ranking; the storage target also terminated after an out-of-range assertion. SI was not installed or restarted, and native AX timing, typing, keyboard/VoiceOver and appearance checks were not performed.

For the generic title-path regression, supplied WeChat exports reused the input/window but changed the input title, Warp exports changed the window title, and Codex exports exposed 34-node window-to-focus paths with five nonempty titles. Replay the production encoder over all six exports and verify distinct `v4:` keys in each pair. Keep raw exports private in ignored build paths. Synthetic identity tests cover window/input/ancestor title changes, string boundaries/order, untitled windows, 34-node paths, layout-wrapper insertion/restyling invariance, distinct focused control/named scope metadata and independent traversal/title limits. Control-memory tests cover persistent restoration with reused hosts. These generic fixtures remain independent of the separate browser policy below.

On an intentionally installed build, toggle English mode separately in two synthetic WeChat chats, two distinctly titled Warp sessions and two Codex conversations, then return without editing. Repeat after restart and without focus/title notifications. Check traversal reaches the window through deep empty groups, while adding a nonempty title to a previously blank ancestor updates identity. Compare batched attribute reads with a provider requiring individual reads; unsupported attributes remain absent while real AX errors reject the result. Test same effective metadata (known shared choice), changed title or named scope (new identity), unsupported/empty title, IPC timeout, cycles, parent changes, secure fields, rapid switching during candidate/AI work and app-wide precedence. Non-browser paths, including embedded web areas, must retain the generic policy without URL reads. Recognized browser paths follow the browser checks below. Legacy v1/v2/v3 records must not be applied. Blank layout wrappers and incoming message descendants must not change the key; an unlabelled input’s own sibling-position fallback can still change when it moves. Native routing, pending composition, read-budget sufficiency, permission and appearance require live verification; offline replay does not establish them.

On December 3, 2026, the shared browser-policy change passed all 26 focused identity, input-area settings and focus tests (including parameterized browser dispatch), plus the Debug app build. The focused command used SwiftPM's `--disable-sandbox` because the execution sandbox cannot nest `sandbox-exec`; the Xcode build required access to normal user package caches. The full shared run did not pass: failures occurred in Input History restore, App Learning inspection/conversion, presentation ordering and core vocabulary/ranking; the storage target also terminated with an out-of-range assertion. These categories overlap earlier recorded failures; no baseline rerun was used to establish exact equivalence. No installation, live browser AX capture, native input routing, first-key timing or VoiceOver check was performed.

For the shared browser policy, run `./scripts/test.sh --disable-sandbox --filter 'BrowserControlInputIdentityTests|ControlInputIdentityTests|ControlInputFocusTests|ControlInputSettingsTests'`. Synthetic fixtures cover browser dispatch, origin normalization/default ports and URL-data exclusion, scheme/host/port/browser isolation, stable named fields across title/layout changes, nearest named ancestor scope, anonymous fields with repeated classes, separate toolbar-backed browser chrome, ambiguous missing web/toolbar ancestry, nested frame origins, missing/unsupported origins and reused-host navigation/restoration. Old browser title-path choices must not be reused; non-browser generic identities remain unchanged. These tests do not exercise real AX IPC.

On an intentionally installed build, use synthetic HTTP(S) pages in Safari, Chrome and Firefox, then any other browser being claimed as verified. Give two sites matching input IDs/classes and each site distinct search/comment fields. Toggle one field, move to another field/site, return, refresh, reopen the browser and switch tabs/windows; only the intended browser/site/control must restore its choice. The same site in a different browser must start with its own choices. Change page/control/window titles and URL path/query/fragment while preserving origin/control metadata: the named field must retain its choice. Change hostname/subdomain, scheme or nondefault port: it must not inherit. Address bars with an exposed toolbar ancestor must retain choices across tab/site/title changes without affecting web fields; native controls without that ancestry may skip recognition. Exercise SPA navigation, replaced DOM controls and reused AX objects with and without delivered focus notifications. Delivered events must revalidate the scope and reject obsolete saves/candidates. Without notifications, restoration can wait until the next client/focus event; no periodic polling is implied, and manual shortcut switching must remain available. Test nested same/cross-origin frames, inaccessible frame origins, internal/new-tab/file pages, over-budget paths/siblings, secure/protected nodes, permission revocation, clear/disable and app-rule precedence. Unknown origins must skip recognition without inheriting a previous website choice. No field-value reads, title reads for browser identity, descendant scans or automatic permission prompts are expected. Record first-key recognition delay; browser coverage, native routing and AX read-budget sufficiency remain unverified until these checks are performed.

Run `./scripts/test.sh --disable-sandbox --filter 'ModifierTapTests|ControlInputFocusTests|ControlInputSettingsTests'` for immediate switching and separate persistence. Synthetic fixtures cover switching before the identity read completes, missing AX permission, unreadable identity without retry, failed focus reads preserving the current choice, explicit conversion overriding an older saved English choice, repeated taps and rejection of old focus/client saves. These fixtures do not establish native IMK event delivery.

For the additional gesture invalidation regression, run `./scripts/test.sh --disable-sandbox --filter 'ModifierTapTests|ControlInputFocusTests|ControlInputSettingsTests|LanguageSettingsTests'`. The shared recognizer now receives the dedicated shortcut generation used by the actual controller. Fixtures check recognition, saved-area and ranking changes between press/release, plus cancellation for shortcut/scope edits and explicit clear. These checks do not prove that a host delivers modifier events.

The final save/restore flow uses separate tasks: a shortcut changes the mode synchronously, then attempts one save; only client binding or delivered AX focus/window/title events request restoration. Regression coverage also checks that successful saving does not reapply the mode, failed saves are not retried after the former polling interval, and a failed focus read cannot undo a manual choice. Re-enter recognized areas to check restoration, and test a host that omits notifications to document delayed restoration rather than claiming polling coverage.

On December 5, 2026, read-only debugging of the installed Debug build confirmed that modifier callbacks reached SI but no mode-switch function ran during the failed webpage test. One pending-tap evaluation had a matching physical key and valid duration while the modifier flags remained set; the old recognizer cancelled the pending press on that repeated held-state notification. Only aggregate route counts and Boolean conditions were retained, without event objects, key values, timestamps or input text. A synthetic duplicate-notification regression failed for all eight left/right modifier cases before the fix. The fix ignores only unchanged held-state notifications for the same physical key, retaining the original press time. Verify actual release still switches once, duplicate releases do not switch again, long holds remain ineligible and chords/overlapping modifiers still cancel. All 42 selected modifier/focus/settings tests and the unsigned Debug app build passed after the fix. The full shared run still failed in App Learning/storage, presentation ordering and vocabulary/ranking, including a storage array-bounds trap; the related Control suites passed. This diagnosis does not establish post-fix native compatibility until the corrected build is installed and tested. The corrected build was not installed during this verification.

With input-area memory on, use synthetic text in Chrome’s address bar and a webpage composer. After each default Shift tap, the next key must use the new mode without waiting for recognition; pending spelling must be inserted once. Repeat with an unsupported/unreadable area and with Accessibility permission absent: both directions must still work, failed save/restore reads must not revert the choice, and failed saves must not create a remembered-area or whole-app rule. Wait beyond the former 500-ms polling interval and verify there is no further read or save until another explicit shortcut or client/focus event. Move to another area/client and return; only a successfully saved identity may restore a choice. Test clear/disable and secure input during a pending read, plus two taps before the first read completes. Do not grant permission automatically. These installed Chrome/composer, focus and permission checks remain unverified until performed.

The app-rule and legacy shortcut checks below use **Automatically Remember English Mode** off. `ControlInputIdentityTests`, `ControlInputSettingsTests` and `ControlInputFocusTests` add synthetic checks for composite identity, structural/title-path scope, opt-in persistence/capacity, app precedence, temporary areas, stale clients, clear/off/permission rejection and two pending shortcuts. They do not establish live AX coverage.

With an intentionally installed build, grant Accessibility through Settings and enable input-area memory. In a native app, browser and editor, switch English mode in one of two synthetic input areas with a standalone Shift tap. Check the second area stays in conversion, returning restores the first choice, and changing the first back to conversion removes its override. Close/reopen windows and restart SI to check usable identity stability; test multiple windows, browser sites with matching DOM IDs and editor/chat/terminal regions. Unsupported fields may only remember the currently focused instance. Reordered UI may invalidate structural matches; verify no claim of universal identity stability. Do not use real private text for inspection.

Set the whole app to English mode and check all areas pass through. Tap the shortcut with memory on: the app rule must turn off and the focused area must return to conversion, including when that area had a remembered English choice. Verify other areas retain their saved choices. Repeat with memory off, checking the same app rule toggles in both directions and the manager reflects the change. Disable memory and check no area-based behavior remains, saved count stays, and the shortcut again toggles the entire app. Clear memory during a pending toggle and verify it stays cleared after focus returns; app rules, learning and history consent must remain unchanged. Revoke AX permission or enter a secure field during a read: no saved override, new read or automatic permission request may occur. Change focus/client rapidly during conversion and an AI request; no old candidates or spelling may be inserted into a new field. Check pending spelling is preserved once when toggling the same field to English mode, with no learning/history record. Exercise immediate first-key routing and record any recognition delay. Verify English/Chinese copy, keyboard navigation, clear confirmation, VoiceOver and light/dark appearance. Native checks remain unverified until performed.

Run `./scripts/test.sh` and `./scripts/build.sh`. `LanguageSettingsTests` checks initially disabled app rules, application scoping, restart persistence, unchanged language/consent settings and configuration invalidation. `ApplicationDiscoveryTests` uses temporary synthetic bundles to check grouped applications, duplicate identifiers, exclusion of nested helpers, explicitly selected apps outside the search roots, display names and rejection of missing identifiers. These automated checks do not exercise InputMethodKit event delivery.

Check that discovered and manually added apps show their system icons, missing apps show a generic icon, and icons stay aligned with names and switches while filtering and scrolling. Icons are decorative: VoiceOver should read the app switch's label once without a separate image announcement.

On an intentionally installed build, open **Typing → English Mode → Configure Applications…**. Search for Terminal by name and bundle identifier, enable its switch, close/reopen Settings and restart SI normally to check persistence. Confirm standard-folder and running apps appear, Refresh picks up changes, Add Application accepts an app elsewhere, and an enabled missing app remains removable by its identifier. Check the search, switches, file picker and Done button using the keyboard and VoiceOver, in light/dark appearance and Increased Contrast.

In a selected Terminal app, type synthetic `echo SI_TEST_42`, use Space, digits, Tab completion, Return, arrows, Home/End, Delete, Escape and Control shortcuts. Every key must reach the host once, without candidates, automatic spacing or an extra Return to finish composition. Repeat with direct Chinese punctuation, which must remain bypassed. Switch to TextEdit and verify ordinary Chinese/English candidates, selection and literal Return still work. A browser rule must apply to both its address bar and page inputs; an editor rule must apply to both editor and embedded terminal. No system input-source selection or Accessibility/Input Monitoring prompt should occur.

Toggle direct input across an active composition or pending candidate search, then return to the host, use candidate mouse/page/expansion controls if still visible and change focus rapidly. Only the exact pending source spelling may be inserted, once, with no extra space; obsolete candidate results must not convert or restore it. Turn direct input off and verify fresh conversion, without stale selection or history. With vocabulary/history independently opted in, confirm direct input adds no app records or incomplete history suffix, including after Return; existing records must remain deletable. Inspect data only with synthetic input. Native host, reentry, VoiceOver and appearance checks remain unverified until performed in a login session.

For the default shortcut change, run `./scripts/test.sh --disable-sandbox --filter 'DirectInputShortcutTests|ModifierTapTests|ControlInputFocusTests|ControlInputSettingsTests|LanguageSettingsTests'`. Fresh and malformed preferences must use Shift, valid saved shortcuts must survive, and Reset Shortcut must persist Shift. Both Shift keys must work after ordinary typing without key-ups; Shift used for uppercase text must not switch modes. Existing explicit Control regression fixtures remain independent of the default.

On December 5, 2026, the Shift default passed all 48 selected tests and the unsigned Debug app build. The related suites also passed in the full run; the full run still failed in App Learning/storage, candidate presentation and vocabulary/ranking, including a storage array-bounds trap. No installation, native Shift typing/selection or VoiceOver check was performed.

Verify the default **standalone Shift tap** in TextEdit, a browser, an editor and Terminal with SI selected. Test both Shift keys; one press/release within 300 ms must toggle exactly once on release, including with pending synthetic spelling. A longer hold must not toggle. Test Shift–letters for uppercase typing, Shift–arrows for selection, Shift–click, Shift-drag, scrolling with Shift held, another modifier, both Shift keys overlapping and a printable key already held before Shift. Delivered key combinations and mouse actions must not switch modes or lose the original host operation. For a key already held before Shift, record whether the host delivers an intervening event; the IMK recognizer does not infer an unseen held key from ordinary key-downs whose releases may be omitted. Ordinary key-up delivery is optional and must never gate future standalone taps. Key and modifier events must reach the host as appropriate. Confirm Caps Lock does not prevent the tap and cannot itself become the shortcut. Check games only with synthetic/noncompetitive input; this gesture does not infer game intent and a game's own short standalone Shift action can still conflict.

Click inside and outside marked spelling, on another text position, in a non-text part of the host and on candidate buttons, with and without Shift or Control. Outside-text-position clicks must submit the exact pending spelling once and pass through; inside-marked-text and unsupported mappings must not trigger a guessed commit. Candidate selection must still insert only the selected text once. Test reentrant field/client changes during point mapping. Expanded IMK event subscriptions disable the framework's default outside-marked click handling, so these native checks are required even though the app builds.

Test confirmed focus/client changes, shortcut/scope edits, memory clear, secure-input transitions and pending candidate/AI work while the modifier is held: releasing the old press must not switch the new context or restore stale candidates. Separately refresh input-area metadata, fail a background identity read, complete a saved-area update and change a ranking preference between Shift press and release without changing the focused client/area: the standalone tap must still switch. Revoke AX permission while staying in a nonsecure input area: recognition/writes must stop without making manual switching depend on that permission. Entering English mode preserves exact pending spelling once without a suffix or learning/history record. Secure fields and clients without an identifier must not change rules.

In **Typing → English Mode**, record each standalone modifier (Control, Option, Command, Shift) and a custom modified printable key. Confirm either side of the chosen modifier works, combinations do not accidentally record a modifier on release, and long holds/mouse operations do not record. Check persistence, saved standalone Control and Control–Shift–I/custom configuration preservation, Escape/Cancel, Reset to Shift, keyboard focus/Tab traversal, VoiceOver instructions and light/dark appearance. Existing system/application shortcuts may take precedence. These native event and recorder checks remain unverified until performed in a login session.

## AI completion removal verification — 2026-12-11

`./scripts/build.sh` succeeded. A focused Swift test run passed all 28 tests across candidate appearance/pending presentation, composition/session behavior, localization, App Learning window metadata selection and then-supported historical commit-reason compatibility. AI request adapters, screenshot capture, the prediction row and the Settings page are removed. The historical commit reasons were subsequently removed with Input History.

The full `./scripts/test.sh` run failed in existing vocabulary/ranking, App Learning data/settings and Input History restore cases, including an App Learning data test process crash. Every observed failing test was reproduced against the pre-change `HEAD` Swift sources with the same synthetic Rust fixtures. Website generation, localized links/anchors/assets, candidate animation and release-refresh checks passed. Live host Tab routing, Settings keyboard/VoiceOver and native permission dialogs remain unverified; no installation or live provider request was performed.

## Debug AX export

Build Debug and Release with `./scripts/build.sh` and `./scripts/build.sh Release`. Verify the Debug executable or its `SI.debug.dylib` contains `AXDataExport`/`exportAXData` symbols while Release executable code does not; localized resources alone are not an implementation-presence check. Run `./scripts/test.sh` for shared regressions and check both localization catalogs have matching keys.

On an intentionally installed Debug build, keep a synthetic target app field focused and use SI’s input-source menu → **Export Current App AX Data…**. Check mouse and keyboard menu selection both allow dismissal focus changes to settle before capture, without reporting an app change. Persistent focus instability must stop after the bounded initial wait. After capture starts, changing windows/controls must produce the focus-specific error, and switching apps must produce the foreground-app error. Check the Settings window is not needed, repeated export actions are disabled while a capture is running, and success reveals a `SI-AX-*.json` file in `~/Library/Application Support/SI/AXExports/`. Verify the directory/file permissions are 0700/0600, the JSON format/version and reference graph are readable, and limit truncations are explicit. Capture two synthetic terminal sessions separately and compare control identifiers, hierarchy, focus references and process-local `elementHash`; do not treat hashes/node IDs as persistent session identifiers. Exports can contain ordinary private text; review before sharing and delete manually after use.

Without AX trust, export must show the permission error without prompting. Test secure/protected input, an unreadable tree, focus/window/app changes during capture, and normal SI termination during capture; no stale capture may reveal a result/error panel after cancellation. Parameterized attributes and AX actions must not be invoked. Release must have no export menu entry. Check English/Chinese labels, keyboard menu selection and VoiceOver. Live export, permission, IMK menu routing and appearance remain unverified until these checks are performed; building does not require installation. Debug and Release builds and their implementation-presence checks passed on December 2, 2026; 18 focused localization/direct-input tests passed. The full shared suite still failed in the previously reported history export, App Learning and vocabulary/ranking checks.

The December 5, 2026 menu-dismissal follow-up passed four synthetic focus-boundary tests and four localization tests. Debug and Release builds passed; symbol checks found the exporter, focus-state helper and menu selector in Debug and none in Release. The full shared suite failed in history storage/export, App Learning settings/data browsing and vocabulary/ranking, including a storage-test index-out-of-range crash. No installation or native menu/focus, permission, keyboard/VoiceOver or appearance checks were performed.

## Experimental permissions

Run `./scripts/test.sh` and `./scripts/build.sh`. Permission controls are separate from language, direct-input, learning and history settings. Input-area Direct Input memory remains separately opted in; granting permission does not enable it.

On an intentionally installed build, open **Permissions** and verify that the Accessibility name, status and action fit at the minimum Settings window width in English and Simplified Chinese. Check keyboard navigation, the **Open Settings…** button's VoiceOver name, and light/dark appearance. Verify that AI Completion and Screen Recording controls are absent. With Accessibility disabled and System Settings closed, choose **Open Settings…** and verify that the Accessibility pane and floating panel appear. Drag SI from the panel into the system list and confirm that macOS accepts the bundle from `~/Library/Input Methods/SI.app`. Revoke the grant and repeat with System Settings already open. Check that the panel closes when System Settings quits. Verify keyboard-only authorization using the system list's **+** file chooser and **Shift-Command-G**. Test the floating panel in English and Simplified Chinese.

Return to SI and refresh status after each change. If macOS requires a restart, restart the installed copy normally without running a second SI process. Neither launching SI nor typing should prompt. Granting Accessibility must leave ordinary candidates, enabled languages, direct-input app rules and learning/history consent unchanged. With App Learning and input-area memory off, granting permission alone must not read host controls. During composition, Tab must follow the selected punctuation behavior, with no prediction row or screenshot request. Check literal submission, cancellation, focus changes and shortcuts in TextEdit and a browser field.

System permission dialogs, revocation, Settings keyboard/VoiceOver and live appearance remain unverified until exercised in the login session.

After removing the temporary inspection tools, the Debug app build and localization/App Learning settings/storage suites passed. The full Swift run still reported ranking/vocabulary expectations and the Input History restore-tool failure. No installation or native input-menu verification was performed.

## Shared base and incremental user/app indexes

Run `cargo test --locked --workspace`, `cargo fmt --all -- --check`,
`cargo clippy --locked --workspace --all-targets -- -D warnings`,
`./scripts/test.sh` and `./scripts/build.sh`. The focused Swift check is
`./scripts/test.sh --filter 'RustConversionIntegrationTests|RankingModelLoadingTests|AppLearningSettingsTests|SentenceLearningSettingsTests|InputSessionTests|DeferredCandidateTests'`.

Rust regressions compare sparse user/app versions with the eager combined index
for dense homophones and corrections, aliases, whole/prefix/mixed candidates,
preview/full search, all enabled-language combinations, exact source boundaries,
preceding-text scoring and a cache shared across replacements. Additional checks
verify one shared base table, sparse storage, concurrent old/new conversions,
replacement/clear dropping earlier layers, and C ABI handle ownership after the
source and previous user handles close. Shared-index ingestion is compared with
the original ingestion path across repeated user/app updates, including exact
saved word identities/counts and byte-identical gram files; app learning handles
share the base text index and remain usable after source-handle release. Swift
checks verify that an active
composition keeps its model and candidates, while an idle session releases its
model and can resume with current configuration.

A temporary Release-mode counting-allocator harness compared the pre-change and
shared-index implementations with the same public base resources: a
105,007,315-byte lexicon (1,336,508 entries) and 67,010,360-byte gram file.
All user/app data was synthetic. Each 1,000-word overlay contained 500 paired
base entries, 500 synthetic ASCII entries and generated word grams. No private
profile or live host text was loaded. Values below are live requested Rust heap
bytes in MiB, not Activity Monitor footprint, RSS, latency or whole-app memory;
frameworks, allocator rounding/retention and neural weights are excluded.

| Retained state | Previous | Shared base |
| --- | ---: | ---: |
| Base resources and engine, correction index prepared | 536.09 | 402.63 |
| Base plus one-word user snapshot | 1,020.11 | 402.63 |
| Base plus 1,000-word user and 1,000-word app | 1,020.58 | 403.23 |
| Same state after synthetic conversion requests | 1,022.47 | 406.00 |

Retaining five additional user versions over the shared base added 0.89 MiB in
this fixture; releasing them restored the previous allocation level. Ingesting
one synthetic sentence into an empty user profile added a temporary peak of
183.38 MiB with eager segmentation and 0.02 MiB with the shared base text index.
After ingestion and release of all engines/resources, about 0.01 MiB remained
in process-global language helpers. These numbers do not establish memory use for arbitrary large or homophone-dense
private models, or the memory of an installed app.

On December 1, 2026, the Rust workspace tests, Cargo formatting, strict
workspace/all-target Clippy and unsigned Debug app build passed. The focused
Swift run passed 51 tests. The full Swift run reported 46 issues (including eight
known issues) in the previously documented Input History restore, presentation
ordering and vocabulary/ranking cases; it did not pass. No installation,
input-method restart or live host/VoiceOver verification was performed.

On an intentionally installed build, use synthetic text in TextEdit and a second
host. Alternate apps and fields, update/delete/clear user and app entries, and
exercise aliases, prefixes, correction, Space/number/mouse, Return, Escape and
shortcuts. Verify current candidates after each update, no stale selection or
restored cancelled composition, and exact marked-text/caret behavior. Observe
memory through repeated learning updates and focus changes: old idle sessions
must not retain previous models or multiply the base indexes. Do not infer
runtime compatibility or an installed-memory improvement from the harness alone.


## App Learning

Run `./scripts/test.sh --filter 'AppLearning|LocalizationTests'` and `cargo test --locked -p si-engine matched_words_count_only_new_chinese_occurrences`. Check foreground target identity, per-app rules, Chinese occurrence counts after paragraph deduplication, diagnostics resets and both interface languages.

On December 23, 2026, the foreground sampling change passed all 42 focused App Learning and localization tests, the unsigned Debug build, both localization plist checks, Cargo formatting and locked workspace tests. An offscreen preview with synthetic statistics showed the expanded details in English/light and Simplified Chinese/dark at 510 points wide. The full Swift suite still failed. An isolated build of `d6af40e` reproduced the same SICoreTests and XianshiRankingTests assertion locations and counts. The new build was not installed. Live AX capture, input-source changes, keyboard navigation and VoiceOver remain unverified.

With the installed build running and App Learning enabled, use a synthetic Chinese webpage with no editable field focused. Scroll during a 30-second interval, then repeat with new text after selecting a different input source while SI remains running. Check **Sampling details** for a complete read and a new learning time. Repeat in an eligible second app. Switch windows or foreground processes during a read and verify the stale result is discarded. Repeat with an excluded app, application-wide direct input and secure input. Confirm no words are added in those cases. Verify that a repeated snapshot, a blank window and new English-only paragraphs do not advance the learning time. Check that turning off learning, clearing data and quitting reset diagnostics. Test keyboard navigation, VoiceOver and both appearances with the details expanded.

In both display languages, open **App Learning → Manage Applications…**. With global App Learning enabled and no saved exclusions, verify every app switch is on. Turn off an app before its first sample and another with saved data; verify no AX capture or app-model candidates occur there while ordinary conversion and global user vocabulary still work. Check another app continues sampling and unchanged snapshots are not counted again. Toggle during capture and decoder preparation; obsolete work must not activate a model. Re-enable to reuse retained data. Verify rules survive global off/on, restart and entry deletion and Clear All. With the global switch off or AX trust absent, configure rules and inspect/delete saved data. Check application search, Add Application, Refresh, keyboard navigation and VoiceOver switch labels in light/dark appearance. No installed host checks are implied by automated tests.

For per-app exclusions on December 4, 2026, `./scripts/test.sh --disable-sandbox --filter 'perAppDisabling|releasingDisabledAppSessions|LocalizationTests|windowSampling'` passed all nine selected tests, and `./scripts/build.sh` passed. The full `./scripts/test.sh` run failed in App Learning storage/settings, Input History and vocabulary/ranking cases, including a storage index-out-of-range crash. New app-model fixtures use Chinese text because the Rust app-ingestion path filters non-Chinese vocabulary; older English app-model fixtures still fail. No installation, live host/AX sampling, appearance or VoiceOver check was performed.

Run `./scripts/test.sh --disable-sandbox --filter 'AppLearningCaptureTests|windowSamplingAlwaysExcludesSIApplicationIdentities|windowSamplingIgnoresControlEnglishModeButHonorsApplicationRules'` for self-exclusion. Synthetic fixtures verify SI's current/legacy/running bundle identities are rejected with learning and AX trust enabled, other apps remain eligible, and a direct capture of the current PID is rejected before validation or any AX access. On an intentionally installed build, enable App Learning and open SI Settings and its data windows during activity; verify no SI profile is created and normal eligible host sampling still works. These checks do not establish the cause of a previously reported Settings hang.

On December 4, 2026, all three focused self-exclusion/input-mode tests passed (including both parameterized capture cases), and the unsigned Debug build passed. The full Swift suite still failed in storage, settings and vocabulary/ranking tests, including the storage index-out-of-range crash also seen before this change. No installation or live AX/host verification was performed; self-capture fixtures return before any AX access.

The December 4, 2026 input-area English-mode sampling fix passed the new application-scoped eligibility regression and the unsigned Debug app build. Swift tests required `--disable-sandbox` because the managed environment could not launch SwiftPM’s nested manifest sandbox. The full Swift run did not pass: it reported 47 issues across settings/data browsing (8), presentation/storage/history (16) and core vocabulary/ranking (23, including eight known issues). No installation or native host/AX verification was performed. This fix does not establish the cause of the separately reported missing ChatGPT model.

Run `./scripts/test.sh --filter AppLearningSettingsTests.windowSamplingIgnoresControlEnglishModeButHonorsApplicationRules` for the application-scoped sampling boundary. The synthetic settings fixture covers a remembered English input area, focus/configuration changes, switching back to conversion, application-wide direct-input rules, permission revocation and App Learning disable.

For native verification, use a synthetic Chinese page in Chrome with SI active. Set one nonsecure input area to English mode, keep the window foreground and generate activity within the 30 seconds before a sampling check. Confirm the window's Chinese text is learned; repeat in conversion mode and while switching modes during capture. An application-wide direct-input rule must still suppress sampling, as must secure input, missing AX permission and disabled App Learning. Return field learning and candidate-selection learning retain their existing input-mode boundaries. These installed Chrome/AX checks remain unverified for this change.

The December 1, 2026 Chinese-only App Learning change passed `cargo test --workspace --locked`, `cargo fmt --all -- --check` and strict workspace/all-target Clippy. No Swift source changed for this task; no app build, installation or native host/AX verification was performed.

Run `cargo test --locked -p si-engine resources::user::app` for Chinese-only app ingestion and shared-pair filtering. Fixtures cover known/cased English, unknown English/Pinyin runs, isolated letters, email and URLs as gram boundaries, pure-English samples producing no words/grams, shared/eager segmentation parity, surviving Chinese counts/aliases and remapped gram orders two through five. In-memory conversion filtering leaves saved bytes unchanged; enabled session open publishes cleanup once. Global user/Sentence Learning English ingestion remains covered by its existing tests.

After a requested rebuild/install, capture synthetic `甲乙 hello 丙丁` and pure-English text through App Learning. Inspect the pair: only Chinese vocabulary/grams should remain, with no `乙 / 丙` adjacency across English. Check stale detail-window deletion and refresh after a new sample. Native AX capture, host conversion and Settings accessibility still require manual verification.

The November 30, 2026 shared-index follow-up passed the Rust workspace tests, Cargo formatting, strict workspace/all-target Clippy, 33 focused Swift App Learning/Sentence Learning/localization tests and the unsigned Debug app build. Four Rust engine regressions compare the sparse and eager paths across corrections with over 128 homophones, aliases, abbreviation limits, mixed/whole/prefix requests, disabled languages, context, exact source spans, written-text segmentation and tied history scores. They also alternate app snapshots with conflicting grams and equal numeric IDs, share a preceding-text cache, query concurrently and release the resident engine. A bridge regression closes the source handle before converting through the derived app handle. The full Swift run still reported the previously recorded 46 issues (including eight known issues) in history restore, presentation ordering and vocabulary/ranking; it did not pass. Installed host typing, keyboard/VoiceOver and native appearance were not verified, and SI was not installed or restarted.

A one-off C ABI harness linked the app's Release Rust library and measured `si_engine_load_app` with the current 104,723,800-byte main lexicon, 67,010,360-byte base gram file and synthetic user/app profiles. Each case used 1,000 global-user words and five repetitions on the local arm64 machine with resident main/user structures and warm filesystem caches. The measured interval includes locked app-pair reading/validation and decoder preparation; it excludes initial main/user loading, actor queue wait, old-handle disposal and host UI work. No private profile or live app text was read. The app fixtures contain synthetic ASCII words with 294/2,994/29,994 gram rows respectively; they do not establish timings for arbitrary Chinese-heavy, maximum-size or cold models.

| App words | Previous median | Shared-index median |
| --- | --- | --- |
| 100 | 1,574.183 ms | 0.270 ms |
| 1,000 | 1,620.331 ms | 1.825 ms |
| 10,000 | 1,709.933 ms | 16.455 ms |

The harness, synthetic profiles and raw before/after/comparison JSON remain local under ignored `.build/app-index-timing/`. At the time of that measurement, repeating an app switch still loaded that app's saved pair; the optimization shares main/user structures rather than retaining an unbounded collection of app decoders. App profiles with many resident homophones or aliases require larger sparse replacement groups. Representative host latency and ranking quality remain unverified.

On November 30, 2026, the conversion integration passed the Rust workspace tests (including three new three-resource conversion fixtures), Cargo formatting, strict workspace/all-target Clippy, the unsigned Debug app build and 33 focused Swift App Learning/Sentence Learning/localization tests. Fixtures cover app-only and global-user words, mixed decoding, exact umlaut-alias prefix spans, independent probability interpolation, bounded overlapping gram orders, internal/preceding-field grams, deterministic results and original literals. Four new Swift settings tests cover current-app isolation, the existing consent switch, use without AX permission, obsolete-load rejection, update/global-user replacement, deletion/clear, secure suppression and visible corrupt-model fallback preserving saved bytes. The full Swift run reported 46 issues, including eight known issues, in the same history-restore/presentation/vocabulary-ranking suites as the previous recorded totals; it did not pass. No installation, live host typing, native Settings keyboard/VoiceOver or appearance checks were performed for this revision.

Run `./scripts/test.sh --filter AppLearningTextContentTests` for the static-text name fallback. Synthetic fixtures cover title-only/description-only messages, original value priority, attributed and exact Unicode/whitespace preservation, missing data, real read-error propagation and no name fallback for editable fields, list markers, buttons or containers. An isolated executable using the production capture/helper sources and synthetic AX substitutes also checks title/description-only message traversal, excluded button subtrees, hidden/secure text, input placeholders, paragraph joining, 6,000 nodes, 1,000 nested groups, exact 512-KiB acceptance and rejection of oversized value/fallback text. No real chat content belongs in these fixtures.

For native verification, use a synthetic chat/document in WeChat or another provider exposing static text via its accessible name. Verify title-only and description-only body text enters the app model after an eligible sample, while button labels and empty-input placeholders do not. Compare exact attributes when possible; a formatted Computer Use AX tree can show body text without identifying whether it came from AXValue, AXTitle or AXDescription. The November 30, 2026 compatibility change addresses the value-only omission, but the reported WeChat message's underlying attribute and installed sampling behavior remain unverified because the standalone diagnostic process lacks AX permission. Do not infer SI's permission status from that independent process. The five new Swift tests (including six role cases), the isolated production-traversal synthetic checks and the Debug app build passed. The full Swift suite completed with the same 46 reported issues, including eight known issues, in Input History restore, presentation ordering and vocabulary/ranking suites as the preceding browser revision. No installation or real AX capture was performed for this change.

For Saved App Data, check one combined count and one View Data action in both languages. In a synthetic store, seed obsolete hashed directories (including corrupt files). Verify removal on first access without imported entries and preservation of any existing shared model. Check a small test budget against observations from two sources.

On November 28, 2026, the Saved App Data name/icon revision passed the Debug app build, App Learning storage/settings/activity suites, application discovery tests, localization tests and localization plist validation. The full Swift run completed with failures in Input History restore, candidate presentation ordering and core vocabulary/ranking expectations (46 reported issues, including eight known issues); the full suite did not pass. No installation or native presentation/VoiceOver checks were performed.

For **View Data…**, use a synthetic shared model and verify a single reused resizable window and no visible bundle ID. Browse Vocabulary/Word Grams, exact primary readings, ordered token sequences, count sort in both directions, text/reading search and Previous/Next over more than 100 entries. Inspect with learning off and AX trust absent; no sampling, consent changes, permission request or absent-profile creation should occur. Check keyboard table selection, tab order, VoiceOver column/button labels and deletion confirmation, English/Simplified Chinese, light/dark appearance and a long word/sequence at the minimum window size. Delete one gram and confirm all words and other gram orders remain. Delete a word and confirm referencing grams disappear while surviving words/readings/counts remain. Confirm repeated surfaces with different primary readings remain distinct. Update the saved model after opening, then attempt deletion: require Refresh and preserve the new data. Clear/recreate the app profile while the window is open and verify stale rows cannot delete newly created entries. Close a window during a read and verify no late results reopen it. Closing Settings/details must leave the IMK server alive.

On November 29, 2026, the data-browser revision passed all 24 Rust app-model tests (including six new inspection/deletion fixtures), the full Rust workspace tests, strict workspace/all-target Clippy, Cargo format checks, the Debug app build and focused Swift App Learning/application discovery/localization suites (including five new browser/storage tests). The full Swift run still reported 46 issues including eight known issues in Input History restore, presentation ordering and core vocabulary/ranking expectations; the new browser and deletion suites passed. An isolated synthetic renderer (no IMK server or real app reads) generated vocabulary/gram views in English/Simplified Chinese and light/dark appearance. Final 760×480 minimum-size vocabulary/gram snapshots were visually inspected, including selected rows and full count-sort labels. No input-method installation, native keyboard interaction, live host or VoiceOver verification was performed for this revision.

Run `cargo test --locked -p si-engine resources::user::app --lib`, `./scripts/test.sh --filter 'AppLearning|LocalizationTests'`, the full documented Cargo/Swift checks and `./scripts/build.sh`. Also run `cargo test --locked -p si-engine resources::learning_config --lib` for `[app]` parsing/default/validation checks. Rust synthetic fixtures cover configured maximum gram orders, custom snapshot byte limits with preservation on overflow, paired model pruning, lower-capacity reopen, impossible-capacity preservation and interrupted pruned publication, unchanged/reordered snapshots, previous-only paragraph occurrence differences, append-only edits, complete empty snapshots, restart behavior, fixed private files, stale writers/capacities, interrupted publication boundaries, retry idempotence and corrupt staging rejection. Swift fixtures cover the 30-second check interval, recent-activity eligibility including the exact boundary, idle periods, fixed lookback after delayed checks, invalid idle durations, independent default-off consent, permission gating, pause/retry, removal of obsolete directories without importing them, independent per-app comparisons, empty snapshots, entry deletion, global clear and rejection of pre-clear captures. App models participate in candidate search only while Enable App Learning is on.

On December 13, 2026, App Learning changed to scheduled 30-second checks with a fixed 30-second activity lookback and no separate cooldown. The unsigned Debug app build passed. All five `AppLearningActivityGateTests` and all four localization tests passed in the full Swift run; both localization files also passed `plutil -lint`. The full Swift suite did not pass: storage/data-browser/settings and vocabulary/ranking/presentation fixtures failed, including an App Learning storage index-out-of-range crash. Similar failures are documented above. The initial sandboxed test/build attempts could not launch SwiftPM's nested sandbox or resolve GitHub dependencies; validation was rerun outside that sandbox. No installation, live AX sampling, hardware activity timing, appearance or VoiceOver verification was performed.

The earlier activity-triggered revision used a 10-second HID-idle poll and a separate global 30-second capture cooldown. The Debug app build and all 15 focused App Learning/activity/settings/storage/localization tests passed. Six timing fixtures cover idle periods, activity anywhere within a 10-second check window, continuous activity limited to starts at seconds 10/40/70/100, cooldown event discard, delayed checks, restart preservation and invalid idle durations. The full Swift run reported the same failing suites and issue counts as the preceding temporary-tool cleanup baseline (ranking/vocabulary expectations and Input History restore). No installation, actual hardware-input category checks or native host/VoiceOver verification was performed.

The capacity-pruning revision passed the locked Rust workspace tests, formatting check and strict workspace/all-target Clippy. Coverage includes all 18 app storage tests, three paired-pruning tests, every byte budget of small synthetic lexicon/model fixtures, shared-key and primary-reading preservation, exact saved-file sizes for empty/2/3/4/5-order models, lower-limit reopen and recovery after interrupted pruned publication. Overflow behavior is exercised with small configured budgets; the default 64-MiB file boundary is checked separately. No private model was modified and no live AX sample was read. Only Rust/configuration/documentation changed, so Swift tests, app build and installed host checks were not rerun for this revision.

The subsequent `[app]` configuration change passed `cargo fmt --all -- --check`, `cargo test --workspace --locked` (including all 15 app storage tests and the configuration tests) and strict workspace/all-target Clippy. Tests verify embedded defaults, older files without `[app]`, invalid/missing/duplicate keys, custom 2/4/5-order ingestion and configured byte caps preserving prior data on rejection. This change touched Rust/configuration/documentation only; Swift tests and the app build were not rerun for it. Configuration is embedded at build time, so an installed input method must be rebuilt/reinstalled to use edits.

On November 27, 2026, the 512-KiB/64-MiB revision passed all 12 focused Rust app tests, the Rust workspace tests, strict workspace/all-target Clippy, the Debug app build and all nine App Learning/storage/settings/localization focused Swift tests. Byte-boundary tests accept exactly 512 KiB, skip UTF-8 overflow without changing the previous snapshot/model, accept over 256 paragraphs and over 16 apps, and check the combined 64-MiB file boundary. An isolated executable using production AX traversal and synthetic AX/Core-limit substitutes passed 6,000 text nodes, 1,000 nested groups, paragraph/style joining, button exclusion, exact 512-KiB acceptance and UTF-8 overflow rejection; it read no real AX text. Full Swift testing still reports existing vocabulary/history-restore failures, with unrelated expectations left unchanged. Installed AX/host behavior and VoiceOver remain unverified.

On an intentionally installed signed build, open **Personal Data → App Learning** in English/Simplified Chinese, with keyboard/VoiceOver and light/dark appearance. With AX trust missing, enabling must show explicit Settings actions and create no model. Grant/refresh permission, return to a synthetic TextEdit document with SI selected and move the mouse, scroll or type. Verify the first check occurs after 30 seconds and samples only if activity occurred within the preceding 30 seconds. Exercise each input category, mouse dragging and modifier keys separately. During continuous activity, verify one check every 30 seconds and at most one capture per check. Perform one action during an interval, then stop: the next check must still sample if the action is within its 30-second lookback; later idle checks must skip. Delayed checks must ignore activity older than 30 seconds and skip missed ticks without overlapping or catch-up captures. Retry and disable/re-enable restart the 30-second check interval; disabling must stop polling. Leave the computer idle past multiple intervals: no AX reads should start. No Input Monitoring prompt or global input event capture should appear. Verify exactly one fixed pair/meta set across all apps (plus the lock file), 0700/0600 permissions, and no `.pending`/`.publishing` after success. At a later scheduled check, trigger another sample without changing document text: counts/revision must remain unchanged. Reorder paragraphs without adding occurrences: counts must remain unchanged. Verify snapshots over 512 KiB skip the entire sample and keep the last comparison/model; under-limit snapshots with more than 256 paragraphs must remain eligible. Model updates over the combined 64-MiB limit must automatically prune low-count grams, then low-count words/aliases if needed, and publish a valid pair plus metadata within the limit without pausing sampling. Verify counts/metadata after reopening and retrying the same sample; counts must not duplicate. A lower configured limit must prune an existing valid model when enabled/opened, while corrupt models or limits too small for empty headers/metadata still fail visibly without silently replacing saved data. There should be no separate word/gram/app-count caps. Add or edit a paragraph: only new text is ingested and old counts remain. Sample a complete empty document and then reintroduce a paragraph: it should count again. Switch windows within the same app: all compare against the same previous snapshot; there are no per-window caches. Close Settings and verify enabled sampling continues.

Switch between eligible apps and verify shared conversion and independent snapshot comparisons. Change focus/direct-input rules, revoke permission, enter secure input or disable/clear during a read: obsolete samples must not publish, deletion must not be undone, and typing must not prompt. Truncated/unsupported reads skip without clearing the previous snapshot. Storage failures visibly pause and offer Retry/Clear. Off/on and normal restart clear previous snapshots but retain the fixed derived models. Old per-app directories must be discarded without importing entries. Entry deletion must affect every eligible app and preserve separate global user data; Clear All removes models and temporary publication files. Verify no raw AX/source text is saved. With Enable App Learning on, verify a synthetic app-only word can enter candidates in another eligible app but never through this model in an excluded app; switch apps, disable, delete the word/gram and clear during pending decoder preparation. Old loads must not restore the affected evidence. Without AX permission, existing app models must still work while sampling stays blocked. Secure/direct input must suppress use; missing/corrupt app models must preserve ordinary base/user conversion, with corrupt reads showing an error. Check whole/mixed conversion, prefix remainder editing, Return literal submission, Space/number/mouse selection, focus changes and shortcuts. Decoder completion alone must not reorder an already displayed list; the next edit uses the current snapshot. App statistics must not replace explicit Personal Learning corrections. Native host AX coverage, permission changes, VoiceOver and installed runtime behavior remain unverified until exercised in the login session. Do not run installed and build copies together.

## App vocabulary

Use a dedicated synthetic profile on an intentionally installed copy. Settings calls this feature **Personal Learning**.

1. Confirm learning starts off. Enable **Enable Personal Learning**, select a nonfirst `shike` candidate in TextEdit, then type the identical spelling in TextEdit and a browser/editor: the remembered candidate must be the first ordinary choice. A deliberate different selection must replace it everywhere, including after restart. Explicit personal-phrase pins keep priority. Other enabled-language choices and exact original input remain available.
2. Accept the first choice using Space, number 1, mouse and navigation away/back: usage rises, but frequency strength, correction count and remembered choice do not. A later page's first cell still counts as nonfirst. Every third deliberate nonfirst selection earns one additional frequency point up to 32. Exact first-choice placement works after the first correction, separately from that bonus. Test immediate keyboard selection and selection after background delivery in both layouts.
3. Check exact normalized spelling (case and ü/v/u: aliases), explicit apostrophe boundaries, shorter input and a longer pending suffix. Only the exact remembered whole spelling gets forced placement. Select a prefix, then confirm its consumed spelling alone is remembered; its pending remainder must never be saved or pinned. Automatic, delimiter, punctuation, literal and personal/verbatim commits never train. Return and shortcuts retain their existing exact-spelling behavior without duplicate commits.
4. **Manage Learning Data…** searches global words/input, forgets entries and clears all learned vocabulary. Forgetting a selected entry restores ordinary ranking. Explicit phrases remain. There must be no application picker, app discovery or per-app pause/delete/clear controls. Seed the retired `applicationMemory.vocabularyExclusions` key and confirm startup removes it without changing the global learning switch or limiting suggestions. Check off/on consent, the separate direct-input feature, secure input and disabled languages. Changes during pending work must invalidate stale results/clicks. Restart preserves global consent.
5. Use synthetic archives only. Schemas 1–3 atomically become global schema 4 without app identifiers or history. Equal spelling/language/output rows merge bounded counts and maximum strength; schema-1/2 ambiguous strengths/corrections reset, while schema-3 evidence remains. Old last-use times must not create exact-choice markers. Old records still in the file survive age changes, and newer schema-4 selection markers persist across restart. Corrupt JSON/vocabulary/unsupported schemas must preserve original bytes; check migration-write and clear/retry errors and that older queued writes cannot undo deletion. The separate retired shared archive remains untouched.
6. Advance a synthetic clock by at least a year: global records, selection markers and frequency bonuses remain unchanged. Exceed 5,000 records and verify deterministic least-recently-used capacity eviction, including removal of selected/token effects for evicted rows. Forget and clear must still remove records across all apps. This is no age expiry, rather than unbounded storage.
7. Check English/Chinese interfaces, keyboard navigation, VoiceOver, empty/search results and light/dark appearances. Check that candidate-choice preferences update only on eligible SI confirmations. The old Sentence History archive has a separate deletion control under Personal Phrases.

`ApplicationVocabularyLearningTests` covers one-correction exact placement in final/provisional results, normalization/separators, consumed-prefix boundaries, replacement even with equal timestamps, neutral default acceptance, language/mixed identity, explicit pins, no decay/expiry, bounded rewards and exclusion/deletion. `ApplicationMemoryStoreTests` covers schema-1/2/3 merging, retired-field/app-identity removal, old-record retention, restart/permissions, malformed-file preservation and revision-ordered deletion. `ApplicationMemorySettingsTests` covers global snapshots/counts, independent consent, retired-exclusion cleanup, secure-input suppression, deletion, persistence and obsolete-result rejection. `CandidateLearningTests` retains number/mouse/navigation/page confirmation coverage. Core `LearningProfile` fixtures keep the optional historical decay/context API; those fixtures do not enable age expiry or previous-word learning in the app.

### Continuous manual prefix learning

With Personal Learning enabled, type synthetic `suocheng` and select `锁` then `成`, using Space, number and mouse selection in TextEdit and a browser. Confirm the remainder stays editable after `锁`, the host receives `锁成` once, individual learning entries remain, and a nonfirst correction makes `锁成` the first ordinary candidate on the next exact spelling. An all-first sequence must not gain correction priority.

Repeat with an edited remainder, Escape, shortcut/literal commit, personal/verbatim/punctuation choices, focus/client changes, consent off/on, learning deletion/clear and secure/direct input. No interrupted sequence may create the combined entry. Check exact apostrophes and ü/u: aliases, delayed candidates, and ordinary Return/Tab routing. These native host, reentry and keyboard/mouse checks remain manual; `CompositionLearningTests` covers the shared state and ranking behavior with synthetic fixtures.

## Sentence learning

`ReturnFieldLearningTests` covers the fixed 2,048-unit request, a native text
view clamping the range on both sides of the caret, and the former Sentence
History path when the client only answers a request ending at the caret.
`SentenceLearningSettingsTests` verifies repeated unchanged multiline snapshots
count as separate observations and that clear invalidates queued work.
It also verifies explicit deletion of the retired raw archive and its
journal/WAL/SHM sidecars through `RetiredSentenceHistoryStore`, without opening
or decoding the archive.

- Use an isolated synthetic profile with Personal Learning off. Enter a sentence via separate Space, number or mouse selections, edit a word in the host, and use a Return or Command–Return that clears or leaves the field. Verify the edited sentence feeds cross-word grams once, the edited-out word is absent and the derived model survives restart.
- With an active composition, press Return and verify it inserts only the exact remaining spelling, once. Check the spelling is eligible for Sentence Learning on a subsequent Return that is passed to the host. Verify that individual candidate confirmations, shortcuts other than Command–Return, Escape and switching fields leave the model untouched.
- Check newline insertion at the end and middle of the field both queue the pre-key snapshot. Keep the field unchanged or delay host clearing beyond 500 ms and verify learning still occurs. Repeated eligible Returns may count the same text again; key-repeat events and Shift–Return must not submit snapshots. Try TextEdit, a browser address bar and a chat composer. Include rapid typing after Return, paste, secure/direct input, reentrant client/configuration changes during the read and clearing queued learning. Check Settings focus, VoiceOver and both localizations.
- Verify the Sentence Learning page and sample display are gone in both languages. Upgrade an isolated profile with a synthetic recent-samples sidecar. Verify the file is removed and its paired vocabulary and grams survive. Check Delete All cancels pending learning even during a write, and legacy SQLite deletion is still available under Personal Phrases.

## Manual-only prefix confirmation

`InputSessionTests.typingAndDelayedResultsKeepTheEntireCompositionUntilManualConfirmation`
checks continuous typing, delayed/stale results, explicit prefix consumption
and the editable remainder. Settings tests seed the retired automatic-prefix
preference and verify removal without changing language or learning consent.
The old switch, timer, observation state and automatic-confirmation benchmark
are removed.

After an intentionally requested install, type a long synthetic composition and
pause in TextEdit, a browser field, an editor and Terminal. Text must remain
marked until explicit confirmation. Repeat Space/number/mouse prefix selection,
Return, Escape, edits, candidate navigation and focus changes, checking exact
UTF-16 marked ranges and no dropped/duplicated text. Confirm the retired switch
is absent in both interface languages and from Settings search. These host,
keyboard, VoiceOver and appearance checks are not established by unit tests.

## Personal phrase checks

Use an isolated synthetic `.si-user` profile. Verify Personal Phrases lists the same text, readings and counts as its active `user.silex`, including entries generated by Sentence Learning and entries without readings. Search, add, edit frequency, edit text/reading, and delete. Restart and verify persistence. Check duplicate/invalid/stale edits show errors without changing unrelated rows. Frequency edits preserve word grams; identity edits/deletions remove only associated grams and preserve unrelated counts/aliases.

Check edited vocabulary in conversion, language filtering and secure/direct-input suppression. Verify **Delete All…** clears entries and word grams after confirmation, while cancel preserves them. Check keyboard focus, VoiceOver and both appearances. Verify unrelated Personal Learning data separately. Automated storage and bridge tests do not establish native behavior.

## Shared Rust presentation policy

Run `cargo test --locked -p si-engine --test presentation`,
`cargo test --locked -p si-macos-bridge` and
`cargo test --locked -p si-cli --test workflow` for the platform-independent
merge/shortlist API, malformed ABI input and CLI `--list window` behavior.
Run `./scripts/test.sh --filter 'RustCandidatePresentationTests|CandidateEngineTests|CandidateShortlistLimitTests|CandidateSelectionTests|CandidateViewTests|CandidateWidthTests|UnifiedRankingPresentationTests|WindowRankingRegressionTests'`
for Swift translation, exact Unicode/NUL bytes, original source spans, model-independent
statistical score translation, pins, prefixes, shortlisting and existing event/view regressions.
The full engine result remains available before window shortlisting.

Presentation tests cover output-length-independent retention of the original
four-choice constructed head across languages, prefixes, corrections and
completions. Lower-ranked sentences must not use spare ordinary slots. Verify
that words, characters and the literal remain selectable.
No word-frequency or
contextual-support eligibility metadata is used. `CandidateWidthTests` covers
long English/mixed alternatives remaining selectable as screen width reduces the
page size, including mouse/digit agreement and accessible full text.

On an intentionally installed build, compare compact/expanded candidates in TextEdit
and a browser using `iwanttocallyou`, `wobuzhidaonishibushi`, `heihe` and `lü'se'`.
With the paired resources, type `wobuzhidaoshibushi` and expand the window.
Verify that no more than four constructed choices appear, with exact words
and prefix choices after them. A long whole result below the first four
must remain absent even when ordinary slots are unused. Check number/mouse
confirmation, accessible labels and exact prefix consumption on a narrow
display.
Continue with longer spelling, move near the right screen edge and repeat on
different display widths: fewer choices should fit each page, while paging and
expansion retain the other choices. Type and delete `i` and `e` after
`wobuzhidaonishibushiyigexiaodex` and verify that no character-count rule removes
alternatives. Repeat with local model ranking on/off. Full conversion retains
the additional results for inspection.

Exercise Space, digits, mouse selection, paging, exact prefix remainders, Return,
Escape, focus changes and ranking/learning settings. Check VoiceOver and both
appearances. Rust and bridge tests do not establish native host compatibility or
support for an iOS, iPadOS or Linux input-method frontend.

## Candidate content preservation

Run `./scripts/test.sh --filter 'CandidateSelectionContentTests|CandidateSelectionTests|CandidateViewTests'`. Synthetic cases verify that candidate availability does not depend on system font coverage, including a noncharacter alone or inside a candidate, exact literal bytes and distinct language identities. The synthetic `heihe` regression checks provisional/full results, compact/expanded numbering, mouse identities and exact prefix commits against the shared shortlist. The presentation layer does not probe fonts or remove candidates based on glyph support.

On an intentionally installed build, type `heihe` in TextEdit and a browser field, expand and scroll through candidates with Down and Up, and confirm that generated exact Chinese dictionary characters remain selectable. Check Space, numbers, mouse selection, prefix remainders, Return, cancellation and focus changes in light/dark appearances and with VoiceOver. Labels use normal system font fallback. Automated selection and offscreen view checks do not establish live host or VoiceOver behavior.

## Software update verification

R2 retention fixtures in `Tests/ScriptTests/test_release.py` cover numeric version ordering, five-version retention, architecture/prefix isolation, newer uploads, verification failures before cleanup, repeatable cleanup/recovery, paginated listing and deletion batches with per-object errors. Run `python3 -B -m unittest discover -s Tests/ScriptTests -p 'test_release*.py' -v` for release-script changes. These synthetic tests and a release dry run do not contact Apple/R2; no app build is required for retention-only changes.

Script fixtures cover appcast build/display versions, the app-only archive URL/signature/size, invalid signatures, key mismatch, nested helper signing order, public-artifact failure isolation, newer/conflicting/malformed feeds, concurrent feed advances, ETag promotion and identical retries. They never use a real signing key or contact Apple/R2. Run `python3 -m unittest discover -s Tests/ScriptTests -v`, both app build configurations, and a release dry run with explicit synthetic certificate names. Inspect the built `Contents/Info.plist` for the correct SI feed/key and disabled automatic checks/downloads/profile submission; confirm Sparkle.framework and its helpers are embedded, its notice is bundled, and staged nested signing passes `codesign --verify --deep --strict`. An unsigned build cannot establish signed update installation behavior.

In a disposable login session with an intentionally installed, signed Release build and two published synthetic test releases, check Settings and the SI input-menu action with keyboard/VoiceOver, light/dark appearance and long version text. Debug/uninstalled copies must explain why checking is disabled. Closing Settings must leave typing working. Launch/typing must generate no update request until Check for Updates is chosen. Confirm no-update, malformed/unreachable feed and bad-signature errors, cancellation, repeat checks, and the available-update flow. Inspect requests using only synthetic input; they must contain no composition, phrase, learning or host-document data. Exercise Universal and CPU-specific feeds, comparing the integer build counter with the displayed marketing version.

Finish composition/save work before choosing Install. Check pending learning/phrase writes survive normal termination, a single SI process restarts, enabled input sources/settings/phrases remain, and the installed path stays `~/Library/Input Methods/SI.app`. Confirm input in TextEdit, a browser, Terminal and an editor, then focus changes/shortcuts. Record whether log out/back in was needed for registration or resumed typing; do not force it. Cancelled updates must preserve the existing installed bundle. This app-bundle path does not use the pkg's Log Out screen. Keep the previous DMG for recovery and verify reinstall through the ordinary guarded installer in the disposable session. Do not install, publish, stop the user's running SI or log out as incidental automated validation.

## Website verification

For the independent static landing page, use the build, browser, localization, accessibility, and deployment checks in [WEBSITE.md](WEBSITE.md). These checks do not install or exercise the input method.

## Offline corpus and ranking checks

Both bundled models now use FP16 matrix storage and select mixed-precision
projections through `compute_precision: "fp16"`. Run
`cargo test --locked -p si-neural --lib` for single-representation loading,
model/thread ownership, Q/K/V splits, signed zero/subnormal decoding, nonfinite
rejection, native half operands, FP32 outputs and embedding-row independence.
The tiled fallback regression crosses two 64-row tile boundaries and checks
multiple activation rows, including values outside the FP16 range. Also run
`cargo test --locked -p si-neural --lib --features portable-matmul` for the
portable fallback. Legacy manifests without an explicit precision still select
FP32 computation. Bias/normalization vectors and runtime states remain FP32;
FP16 matrices never retain a complete widened FP32 copy.

`scripts/convert-reranker-fp16.py` derives a new bundle from a verified FP32
resource bundle without changing model architecture, checkpoint or source
attribution. Its tests reject invalid hashes/nonfinite/overflowing values,
preserve the source and existing destinations, validate signed zero and rounding,
and distinguish original FP32 validation from new FP16 validation. Run
`python3 -m unittest discover -s Tests/ScriptTests -p 'test_convert_reranker_fp16.py' -v`
and `python3 -m unittest discover -s Tests/RankingEvalTests -v`.
Resource checks require `weights.f16` for the packaged Large scorer and reject stale
`weights.f32`; incremental preparation removes old weight files before copying.
The original standalone FP32 exporter remains available for comparison and
Pinyin experiments. Follow [Small regeneration](../Data/RerankerSmall/README.md#validation-and-regeneration)
to recover the verified source at its pinned Git revision and reproduce conversion.

On December 1, 2026, a saved pre-change Release binary and complete FP32 Small
bundle were compared with the new runtime and FP16 derivation on the unchanged
current evaluation files. The 543 context-free and 442 contextual fixed pools,
plus 442 context-ablated controls, had zero first-choice or complete-order changes.
Maximum absolute returned-score deltas were 0.008741, 0.005375 and 0.003642,
respectively; context-free Top-1 stayed 384/543, contextual Top-1 306/442, and
paired contextual Top-1 87/221. These are authored fixed-pool measurements,
not representative input-method accuracy or model improvement.

The production CLI was also compared using both languages, the same paired
public main resources, correction enabled and no user profile. Across 1,002
full conversions (the 985 ranking queries plus 17 native window regressions),
all first choices and candidate sets matched. Six lower-order swaps occurred:

| Query | Full-list positions swapped |
| --- | --- |
| `free-114` | 13 / 14 |
| `free-424` | 11 / 12 |
| `free-472` | 8 / 9 |
| `ctx-011-b` | 10 / 11 |
| `ctx-053-b` | 19 / 20 |
| `ctx-198-b` | 12 / 13 |

All 1,002 window lists were compared separately. Only `ctx-011-b` changed:
positions 9/10 swapped `隸` and `逮`; `带` remained first. The supplied-pool
native App adjustments changed by at most 0.009543 bits. Large's adjustment
values were byte-identical across all 985 supplied pools; its 17 full/native
window regression lists were unchanged. No weights, tokenizer, search/ranking
parameters, reference labels or query pools were tuned in response to results.
Small's FP32-to-FP16 rounding is the explicitly requested artifact change;
Large's existing FP16 model bytes are unchanged. Local detailed reports are under
`.build/model-fp16-reports/`, including source/binary/resource identities and
per-case changes.

An isolated arm64 Release counting allocator measured model-only live heap
allocations before and after loading/inference. Native Accelerate allocations,
engine/UI memory and installed-process footprint are excluded:

| Model | Requested MiB before → after | Malloc MiB before → after |
| --- | ---: | ---: |
| Small | 28.63 → 14.51 | 28.65 → 14.52 |
| Large | 93.35 → 32.08 | 99.55 → 34.10 |

The Rust workspace tests, strict workspace/all-target Clippy, native and portable
neural tests, conversion-script tests and resource/packaging script checks pass.
This revision changes Rust, resources, scripts and documentation; no Swift/app
build or installation was required. No installed-host verification was performed.
After an intentionally requested install, check Small/Large/off switching during
synthetic composition, stale-result rejection, exact prefix/literal commits,
context changes and normal fallback. Native host behavior and portable/Intel
throughput remain unverified; these memory and precision checks make no latency claim.

### Selected Large score-retention checkpoint (December 10, 2026)

`Data/RerankerLarge/` now packages the top-two-layer score-retention arm at step
60. The tokenizer, seven-block architecture, FP16 compute policy, statistical
fusion and candidate limits retain their previous values. Only blocks 5 and 6
(zero-based) were updated; packaging verifies every other stored parameter
against the prior FP16 weight edit. The user explicitly promoted this alternate
arm after final diagnostic review; it was not the experiment's validation winner.
The recorded test metrics are retrospective, not blind promotion evidence.

With current resources and the production Rust context/BOS policy, the 985
historical supplied pools retain their per-case correctness: 426/543 context-free
and 338/442 contextual first-choice hits. Eleven context-free pools exceed the
model token bound and count as misses in that raw-score report. The seen
`zhenjitiaoshi` repair changes the model margin for `真机调试` from -1.489231 to
+0.525402 bits; native conversion already placed it first before this replacement.
Across 428 old preservation pools, two raw and two fused first choices change;
mean relative-score drift is 0.043910 bits. Preservation is not a correctness label.

The newly authored 48-case test retains 34 raw-model and 44 native-window
first-choice hits; the reused 40-case test retains 31 raw and 30 native-window
hits. All 17 window-regression first choices retain their prior results. New
labels are agent-authored intentions without independent human review. These
small offline checks establish neither broad quality improvement nor host/UI
compatibility. See the [selected bundle](../Data/RerankerLarge/README.md) and its
hashed `metadata/score-retention-v1/` records for exact identities and scope.

Reproduce the selected package into a fresh directory using
`llm/reranker_large/scripts/package_retention_fp16.py`. Verify both model
manifests with the app resource verifier and load the new bundle through the
Rust CLI. The old `package_large_fp16.py` command remains a historical parent
reproduction command. This resource promotion does not install or publish SI.

The [15.6M student workspace](../llm/reranker_large/README.md) has explicit
`./llm/reranker_large/scripts/size.sh`, `check.sh` and `smoke.sh` commands.
The [cumulative retention workflow](../llm/reranker_large/README.md#retrain-with-cumulative-authored-examples)
has a focused check:

```sh
llm/.venv/bin/python -m unittest llm.reranker_large.tests.test_retention -v
```

It checks inclusion of 100 authored batches, atomic registration/conflict
rejection, source checksums, family split isolation, frozen runtime imports,
schedule growth, complete shuffled passes and language-aware capped fusion.
On December 10, 2026, this suite and the existing App scoring suite passed
17 tests. A real current-bundle MPS smoke run prepared 140 train, 32 validation
and 88 previously evaluated test intentions with 1,024/256/428 old pools.
Continuous three-step training and two steps plus resume to three produced
identical final model tensors and sampler state. Explicit test evaluation,
FP16 export and resource-manifest verification passed; check-only created no
run, and formal Large weights remained unchanged. At three steps the authored
test remained 65/88 raw and 74/88 fused, with zero old raw/fused first-choice
flips. These are workflow checks, not evidence of a useful training budget or
broad quality gains. The recovered authored test is not blind or independently
human-reviewed. Local artifacts are under
`llm/reranker_large/{data/prepared/retention-cumulative-v3,runs/retention-framework-v3*,reports/retention-framework-v3.json,exports/retention-framework-v3}`.
The sandbox blocked PyTorch subprocess shared-memory initialization; the local
tests and MPS smoke used the normal host environment. No app build, install or
host compatibility check was part of this offline workflow change.

Its `tests/test_distillation_data.py` uses authored synthetic conversations to
check pinned source selection/tamper rejection, ambiguous readings, reproducible
context/target/input variants, template grouping, idempotent generation resume,
independent SI document provenance, teacher-cache compatibility and one tiny
CPU distillation update. No real corpus/Qwen scoring is part of these checks.
The Rust CLI suite compares streamed per-request TSV contexts against ordinary
requests and rejects malformed/conflicting options. Formal output case shares,
pronunciation quality, source rights and semantic near-duplicates require review
of the generated report and selected samples.
Regressions use only SI-authored synthetic documents, a tiny CPU student and
a synthetic teacher. They check the production parameter count, train-only
vocabulary, group/query split isolation, scalar-safe token budgets,
language-aware candidate identities, listwise KL gradients, teacher-cache
binding, source-span validation, exact pretraining/distillation CPU resume,
held-out evaluation and provenance-preserving Python/Rust exports. When the
Release `si-neural` binary is present, the suite also checks score/order and
abstention parity, including a full-size randomly initialized student export
without training. No formal corpus/Qwen data or training is started by these
checks. MPS/CUDA training, actual teacher inference, representative ranking
quality and native host latency require separate explicit checks.

`llm.reranker_large.tests.test_corpus` exercises the `prepare-data.sh` adapter
with small authored raw-text-v2 snapshots only. Checks cover complete-file
hashes, line ranges, retained notices, deterministic sampling/final bundle
identity, grouped turns and original splits, exclusion of duplicate LCCC and
OASST1 data, held-out duplicate priority, train-only final vocabulary,
reported actual source-token counts and explicit quota-shortfall handling.
An explicit complete dialogue-directory override is checked through the CLI;
manually pruned text with stale metadata/checksums is rejected, and selecting
a matching alternate snapshot retains full verification and provenance.
The CLI test supplies temporary source/notices roots and creates no model
checkpoints. No real corpus preparation is run by this test suite.

`llm/.venv/bin/python -m unittest llm.reranker_large.tests.test_extra_corpus`
checks the separate `prepare-extra-data.sh` path on authored miniature
snapshots. It verifies identical parent tokenizer bytes, disjoint prior
document/group/long-paragraph identities across all splits, complete token
and window accounting, deterministic output, additional excluded batches,
tamper rejection, atomic shortfall failure and unchanged trainer code identity.
An explicit held-out-shortfall option is checked through published bundle
reports and manifests; training shortages and empty held-out splits still fail.
It does not prepare real data or start training.

`llm/.venv/bin/python -m unittest llm.reranker_large.tests.test_continuation`
checks the separate new-data trainer with tiny authored corpus bundles and
CPU models. It verifies read-only compatibility checks, identical initial
weights with fresh optimizer/counters, exact single-pass target accounting,
bitwise resumed weights, ancestor/tokenizer rejection, export lineage, no
test-array access and unchanged legacy trainer identity. MPS continuation
training/resume quality and native latency require separate measurements;
these checks do not start formal training.

The same synthetic suite verifies that distillation can initialize from a
continued checkpoint while retaining the old candidate-cache identity. It
checks exact initial weights, fresh AdamW state, CPU resume equivalence and
lineage-preserving export. Missing initialization corpus, unrelated lineage,
wrong source manifest and changed tokenizer bytes are rejected before a run
is created. `scripts/distill-pilot.sh --check-only` provides a separate read-only
CPU check of the selected real archive/cache; it does not validate MPS training
quality or start formal training.

`llm.reranker_large.tests.test_app_scoring` checks contextual/BOS reward math,
gradient flow through both likelihood branches, fused statistical scores,
native Rust App component parity, punctuation/eligibility export, protocol
cache rejection and exact CPU distillation resume on authored tiny fixtures.
The native/Python comparison also exercises 16-target-token acceptance and
17-target-token abstention with byte-fallback scalars at a 16-token context.
The real App-aligned cache and retraining remain separately invoked stages;
their results must be evaluated with the same native fusion protocol.

`llm.reranker_large.tests.test_sequence_distillation` checks the separate
`candidate-sequence-kl-v1` training objective with App v4 inference unchanged.
A wrong candidate beyond the hard inference cap has zero capped-KL gradient
but a finite corrective sequence-KL gradient. Other fixtures verify unique-text
loss weighting, independence from statistical/unscored competitors, rejection
of inconsistent duplicate teacher values, inactive-pool filtering, unchanged
source provenance, unscored tests, read-only compatibility, exact tiny CPU
resume and exports retaining App v4. Preparation freezes and hashes the Python
runtime/config inside the immutable derivative. Formal training is a separate
operator command; these fixtures do not start the real 15.6M experiment or
establish ranking quality or native host responsiveness.

`llm.reranker_large.tests.test_coverage` exercises targeted contrast mining on
in-memory synthetic documents. It checks exact/near regression exclusion,
dictionary-compatible sound pairs, strict per-pattern budgets, train-only
source groups, no manufactured ranking gold and held-out validation families.
Known longer lexical readings cannot be replaced by a guessed character
reading. The local coverage snapshot is separately audited for all file hashes,
exact source spans, sound compatibility, no prior query/document/group reuse,
no train/validation query or reserved-family surface overlap and an unchanged
score-blind validation seal. Neither these tests nor preparation run teacher
or student inference. Lexical overlap checks do not certify semantic novelty;
the new AI-authored validation still needs independent human review.

`llm.reranker_large.tests.test_replay` checks supervised-target replay quotas,
train-window exclusions, exact surplus masking, sampler/checkpoint restoration
and the strict top-one/LM-retention selection gate. The separately invoked
`replay_experiment.py` freezes two matched real-data arms, checks every 50
updates, and stops after six nonimproving checks. Step-zero fallback prevents
an ineligible update from becoming best. Its sealed 233-case development
validation has AI-authored intentions pending human review; it is not a final
test. Keep legacy regression results out of checkpoint selection, and compare
selected weights with actual Rust fusion and fixed-budget old/extra LM loss
after both arms finish. These checks establish neither host-app behavior nor
representative human typing accuracy.

Use the [corpus guide](../corpus/README.md) for the pinned Python environment.
Run `corpus/.venv/bin/python -m unittest discover -s corpus/tests` for
synthetic archive parsing, normalization, document/source ranges and atomic
publication. Chinese Chatbot Corpus fixtures exercise all eight layouts,
source splits, attribution and rejection of mismatched Weibo pairs. With the
local files present, run `corpus/.venv/bin/python corpus/prepare_raw_text.py
--source chinese-chatbot-corpus` to prepare or verify the bundle. Use the
separate model guides for training or scoring tests. The local SI continuation uses `llm/reranker_small/scripts/si.sh` with verified TXT conversation extracts and explicit parent/ancestor split checks. The public unused-chat continuation uses `llm/reranker_small/scripts/chat-unused.sh`; its synthetic regressions cover parent/ancestor text, conversation and long-paragraph exclusion, stage dispatch, exact single-pass target coverage and CPU resume equivalence through a partial final update. Run `./llm/reranker_small/scripts/check.sh` for these preparation and resume regressions, then compare checkpoints on the same frozen conversion ranking pools. Keep corpus loss, candidate ranking accuracy and host latency measurements separate.

Run `python3 scripts/evaluate_conversion.py check` to verify the separate
[decoder recall and fixed-pool ranking datasets](../eval/README.md).
Run the recall and ranking commands there to export complete decoder pools
and measure the character scorer with paired context, ablated context and
context-free examples.

Run `python3 scripts/generate_ranking_eval.py --check` and
`python3 -m unittest discover -s Tests/RankingEvalTests` for the authored
historical 220-query suite. Follow the [compact suite protocol](../eval/README.md#validate-and-evaluate) to generate
blind requests and score the first 32 eligible complete candidates.

## SILEX v4 physical storage verification

New lexicon writes use the [v4 component-trie format](SILEX_FORMAT.md).
Run the Rust workspace tests and strict Clippy checks for codec changes; app
builds are not required for changes confined to Rust, scripts and resources.
The focused lexicon suite covers exact word/readings/count/alias roundtrips,
binary keys, empty components, Unicode identity, width transitions, deep paths,
corruption and truncation, legacy reads, deterministic saves and byte-capacity
pruning. CLI tests cover repacking to a new file, existing-output protection,
in-place writer locking/pending-publication rejection and unchanged gram pairs.

For a real-data conversion, repack to a new path, export complete snapshots
from both versions, compare the CSV bytes, and validate the new lexicon against
its grams. A word count alone cannot establish a lossless conversion. Keep
original snapshots and generated reports outside Git. Do not install or restart
the user's input method for this offline check.

On 2026-12-01, the 1,336,508-word local base changed from 105,007,315 to
53,533,211 bytes. Full snapshot exports were byte-identical, and the original
gram file validated unchanged. With the same current Release CLI and model
resources, 1,002 Small queries produced byte-identical full and window candidate
exports for v3 versus v4, including exported scores and consumed source lengths.
The 17 window-regression queries also matched for Large in both list modes.
These are storage-parity checks, not new claims about ranking quality or host
compatibility.

The complete Rust workspace passed 288 tests including doctests; formatting,
strict all-target Clippy, 27 release-script tests and nine local-install-script
tests passed. Native arm64 bridge/resource preparation and the staged-resource
verifier passed with the v4 base. No Swift/app build, installation, process
restart or manual host check was performed for this storage task. Editable
in-memory reconstruction remains in use; this verification does not establish
reduced application memory or faster keystroke queries.

## SIGRAM v5 grouped storage and runtime directories

See [the format and runtime layout](SIGRAM_FORMAT.md). Run the Rust workspace
suite, strict Clippy, resource script tests and native resource preparation for
changes to this codec. Source base resources need not be rebuilt automatically;
new normal writes select v5 and existing snapshots remain readable.

The 2026-12-01 production validation used the current 3,993,482-row snapshot.
A v5 validation copy was 24,242,185 bytes versus 67,010,360 bytes originally.
Reconstructed raw key/count columns matched the original file payload byte for
byte; every exact row query was also checked. Requested live allocations after
v5 loading were 44,244,840 bytes, with a 47,758,240-byte loading peak. Dropping
the model released all retained model allocations. These values exclude
allocator rounding, RSS, other engine data, model weights and the app UI.

The codec suite covers old word/surface headers, legacy pairing flags, all
orders, sparse/high IDs, wide u64 counts, count-block boundaries, deterministic
iteration/save, prepared contexts and builder reuse. Mutation/truncation tests
require errors or fully re-encodable valid models rather than panics. Capacity
checks use exact compact sizes and include a block-shift regression. One tiny
app-capacity fixture now derives its budget from current headers/metadata so it
continues to test retaining its frequent word across format revisions.

The Rust workspace, the additional focused legacy-pairing regression, formatting,
strict all-target Clippy, 27 release-script tests and nine local-install-script
tests passed. Native arm64 bridge/resource preparation passed; the staged
resource pair and resource verifier also passed with the v5 validation copy.

Compared with the preserved pre-change Release CLI, the new CLI and v5 data
produced byte-identical full/window exports for 1,002 Small queries and 17 Large
window-regression queries, including exported scores, language, consumed source
length and kind. This establishes resource/ranking parity for these fixtures,
not faster candidate generation. Prepared-hit regressions from the earlier
packed-count microbenchmarks remain an explicit tradeoff. No Swift/app build,
installation, restart or manual host check was performed in this Rust task.
The maintained base files were left for the user's planned fresh generation.

## Compact runtime indexes and shared loaded readings

The 2026-12-02 memory work changes runtime representation without changing
SILEX/SIGRAM bytes, public word IDs, counts or ranking policy. Run the Cargo
workspace suite, strict all-target Clippy, full resource snapshot comparisons,
base/user/app overlay tests and native bridge resource preparation for these
changes. There is no macOS event-routing or Swift code change in this task.

Regression coverage checks loaded primary references across aliases that sort
before/between/after old keys, appended words, unindexed tokens, repeated
compaction, large counts and save/reopen. Text-order iteration merges packed
and pending identities including canonically distinct Unicode. The streamed
base lookup is compared against the general/eager construction for English
case, ambiguous Pinyin, umlaut aliases, multiple readings, cross-index aliases,
normalization and abbreviations. Existing shared-user/app tests cover aliases,
independent IDs, correction and completion limits, preceding context and owner
lifetimes. Segmentation preserves f64 sum order by sorting only the readings of
one written form and continues to pass its shared/eager parity tests.

Measurements use the same base resources as the installed copy, with hashes:

- SILEX: `4192a6339cfba984c32d6c443443b3b5fc526b1ebe001eaaf47f6c6f716feb`
- SIGRAM: `52350fef7af343918395ef90dcfab61205f9df02cbde6fd111ad2835be44cef2`

A standalone Release counting-allocator harness uses 1,336,374 words, prepares
Pinyin correction, performs four synthetic conversions and loads/executes the
selected Large model. Live requested allocations fell from 477.1 MB to
240.8 MB; malloc-sized allocation totals were approximately 507 MB versus
254 MB, including allocator rounding. Root lookup records changed from 96 to
16 bytes, segmentation records from 56 to 24 bytes, and approximately 1.2
million retained normalized-spelling allocations were replaced by byte pools.
Loaded primary readings borrow packed keys rather than duplicating them;
excess vector capacity and full-dictionary build/sort intermediates are removed.

Separate isolated processes running the same harness/resources with only Large
selected measured 561.1 MiB footprint before versus 305.7 MiB after, including
then-retained freed startup heap pages. These are standalone-engine processes,
not an installed input-method measurement. Settings/AppKit, real private models,
other app activity, OS pressure and cache growth can change the application's
footprint. No assertion that an installed SI process is under 300 MB follows
from this check. No input method was installed, stopped or restarted.

The complete Cargo workspace passed 296 tests including doctests; formatting,
strict Clippy, native arm64 bridge/resource preparation and resource validation
passed. Full snapshot exports of all words/readings/counts/aliases were
byte-identical under old/new readers. For each of Small and Large, 1,002 authored
queries returned byte-identical full and window candidate exports versus the
preserved pre-change Release CLI, including exported scores, language, source
consumption and candidate kind. This is fixture parity, not new quality evidence.

A 59-query synthetic subset, warmed then measured twice per process across
three alternating old/new process trials, gave median trial warm request
medians of 20.17 ms before versus 20.66 ms after; median trial mean latencies
were 24.59 versus 26.24 ms. Startup plus first request medians were 1.323 versus
1.145 seconds. These stream measurements include IPC and Small model inference,
and some runs overlapped other validation. They show a memory/per-query lookup
tradeoff, not a typing-speed improvement or a representative host latency claim.
Raw inputs, outputs, harness source, counts and measurements remain local under
`.build/current-memory-analysis/`. No private typing or personal profiles were
used in the harness or added to diagnostics.

## Quick command host checks

In TextEdit and a second compatible host, type `uuid`, verify it is highlighted first
and press Tab twice. Verify one ordinary
candidate row plus a generated second row, identical preview/committed bytes, no
automatic space and no literal Tab insertion. Repeat with `date`, `time` and `pwd`.
For `time`, check local 24-hour `HH:mm:ss` with leading zeros. Wait a few seconds
before confirming and verify the inserted time matches the preview. Disable
`time` and confirm `date` still uses its configured format. Reverse the switches
and verify `time` still works. For `pwd`, check lengths
8/20/64, all letter-case choices, digits and symbols independently on/off; the
first character must be a letter and each enabled type must occur at least once.
Verify these settings survive reopening Settings and restarting SI. Click the generated row.
Before setup on a disposable profile, confirm `pwd` by Tab and click.
Verify insertion without a note, setup prompt or warning. Repeat with an
existing legacy archive and verify its contents remain unchanged. Set up a
master password and check no earlier passwords appear. Confirm one new synthetic `pwd` preview
by Tab and another by click. Verify two distinct encrypted notes with the
receiving application name followed by ` application saved password` and
only the matching preview in each body. Switch apps immediately after insertion
and check the original name is retained.
With the selected volume disconnected, verify the warning leaves the host
focused, reveals no password and does not repeat insertion or create a local
copy. Check that preview alone, Escape, literal `pwd`, focus loss before
confirmation and other quick commands create no notes.
Check Escape keeps the spelling, Return commits `uuid`, edits dismiss the result,
held Tab does not confirm from key repeat, and disabled/unknown commands fall back
to word editing or visible-window Tab consumption. Check Shift-Tab word editing, focus changes, direct/secure input, Settings
changes while previewing, narrow screens, dark/light appearance, keyboard-only
Settings and VoiceOver. No live host check is implied by automated coverage.

December 16, 2026 quick-command implementation checks: the Debug universal app
build passed, as did the new generator, settings persistence and second-row
presentation tests and localization validation. The full Swift run was not green:
Xianshi presentation order, Chinese/English/mixed vocabulary recall, App Learning
settings and App Learning browser assertions failed. These were outside the
quick-command changes and were not modified here. No install, live IMK host check
or VoiceOver check was performed.

Password-option follow-up: the focused quick-command/localization run passed,
including all twelve letter-case/digit/symbol combinations at lengths 8, 20 and
64, first-letter and required-type checks, settings persistence and old-field
compatibility. The Debug universal build passed. The full Swift run still failed
in vocabulary recall and App Learning settings/storage; the storage test process
also terminated after an out-of-range assertion. Live Settings/VoiceOver and host
checks were not performed for this follow-up.

### Shared Tab dispatch

Run `./scripts/test.sh --filter 'TabActionTests|CandidateTabRoutingTests|WordTabRoutingTests|QuickCommandTests|QuickCommandSettingsTests|QuickCommandPresentationTests'`.
In compatible hosts, type each exact enabled command with word editing on and off.
Check that its spelling starts highlighted at number 1 and stays first after
conversion finishes, including when another choice normally outranks it. Check
the compact and expanded lists. Confirm that Space or 1 inserts the command
spelling and that Tab previews its result.
Highlight a different candidate for `pwd` and press Tab. Check that an eligible
candidate opens word editing when enabled and otherwise stays highlighted without
generating a password. Check that Tab cycles words during editing. Repeat for
`uuid`, `date` and `time`. Return to the exact command spelling, including a later matching row if present.
Verify the first Tab shows one preview, held Tab does not insert or regenerate,
and the second separate Tab inserts the same value once. Press Shift-Tab from a
preview and verify it dismisses without insertion and uses word editing if eligible.
Move off a previewed command or let a pending result change the highlighted text.
Verify the old preview disappears and cannot be inserted by Tab or click.
Disable the command and test nonexact spellings such as `PWD`, `dat` and `uuidx`.
Verify normal ranking and fallback to word editing.
With both options disabled, visible candidates still consume Tab. Exercise pending
conversion, Escape, Return, edits, settings changes, focus changes and secure/direct
input. A late conversion must not restore a word bubble over a command preview.
Native host verification remains pending.

On December 16, 2026, the unified Tab dispatcher passed all 16 focused command,
settings, preview, dispatch and pending-word tests and the unsigned Debug build.
The full Swift suite still reported the existing vocabulary/ranking and App
Learning failures. No installation or native host check was performed.

## Secure Notes preview

With SI selected, confirm a single SI icon appears with no separate lock.
Check that the Settings sidebar and search have no Secure Notes page. Choose
**Open Secure Notes** from the input menu by keyboard and mouse in both
interface languages. Repeat and verify the same standalone window returns.
Verify the window opens directly on **New Note** without an authentication
prompt, saved content, note counts or storage totals. Check that the editor
and drop area share the available height equally at minimum, default and
enlarged sizes, including after clearing an attachment. Check the attachment
count, scrolling and long filenames for a multi-file drop. Confirm the Save
shortcut hint, success and error messages fit at minimum width in both
languages. Check that the progress bar and Cancel remain visible during a
large save. In the library, verify text and attachment icons, copy, the
labeled trash button with VoiceOver, and file sizes beside each attachment.
Enter an optional title and confirm that a title alone allows Clear but
leaves Save disabled. Type synthetic multilingual text, select, copy and
paste it, check line breaks and verify
Return inserts a newline. On a fresh profile, complete vault setup first.
Test Command-S and the Save button. Confirm a
successful save clears title, text, attachment and undo history without opening the
library or prompting. Confirm a failed save leaves the draft intact. Try
Clear, closing and reopening. Confirm an unsaved draft survives switching
to TextEdit. With learning on, verify note text does not create vocabulary
or Return field records. Check normal conversion and shortcuts back in TextEdit.

Choose **View Notes** and cancel authentication. Check that the draft
remains and no notes appear. Close or minimize during authentication and
check that a late completion reveals nothing. Retry with the system password
and separately with Touch ID where available. Confirm the progress indicator
clears and the library opens once without another click, including when
focus returns after the password prompt closes. If focus does not return
within three seconds, verify a retry message appears and a later focus change
does not open the library. Check saved text and attachments. Verify a titled
note shows its title in place of the body preview and above the body in
the detail pane. Copy and paste into a disposable document to check that
only the original body is copied. Verify old notes and new notes with blank
titles still show their first-line preview. Check that Back,
Escape, minimizing, switching to Settings and switching apps hide the library,
including during loading and export. Check reauthentication on each visit.

Drag synthetic multilingual text from TextEdit onto **Drop text or files**.
Verify the border highlights and resets on exit, cancellation and drop.
Test **Choose Files…** (Command-O), removing an attachment, adding a caption,
and saving without authentication. Check the editor, sidebar, selection,
export and deletion at the minimum window size. Verify changing selection
cancels a pending deletion confirmation. Test an unsupported link. Drag a rich selection,
a screenshot, a PDF and multiple documents including an empty file and a file
over 50 MiB. Check progress and storage totals. Reject a mixed file and folder
drop and confirm a legacy folder attachment still exports. Export to a
disposable directory and compare contents. Check original files remain
unchanged. Cancel a large save and export, check for partial results and
repeat on a low-space test volume. Try WeChat separately and record
whether it supports dragging text out. Verify Save, reopen from the input menu after a
restart, compare line breaks, cancel deletion and permanently delete the last
entry. Check Escape, switching apps, keyboard access,
VoiceOver and both appearances. Use a disposable profile and no real secrets.

### Secure Notes vaults

Use disposable accounts and synthetic notes only. On a fresh profile, check
the first Save opens setup and preserves the unsaved draft. Test device
authentication, cancellation and keyboard access for the Note Settings gear.
Reject short and mismatched master passwords. Set up a vault in a chosen
directory, then save the draft without a prompt. Repeat with a local v1
archive and verify the original index and attachment files disappear after
migration. Move to another volume, compare attachments after export and
check the old package is gone. A name collision, permission error, missing
volume or cancellation before publication must preserve the source.

Copy a complete idle package to a second Mac without the original Keychain.
Open it in Note Settings. Try a wrong password first and verify the original
selection remains. Check the correct password restores the contents and
future saves require no password. Try both View Notes authentication methods,
focus loss, returning to the local archive, changing the master password,
restarting and deleting the last note. Check that only the new password
opens the updated package. Verify a disconnected storage volume never
creates a replacement archive. Repeat at minimum width in both languages,
with VoiceOver and light and dark appearances.

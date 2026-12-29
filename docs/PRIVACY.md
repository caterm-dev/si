# Personal data and privacy

SI processes ordinary input locally, with no analytics or raw-keystroke logging. SI does not record a chronological history of composition submissions. Network requests are limited to user-initiated software updates.

## iOS keyboard

Full Access is optional. SIKeyboard declares `RequestsOpenAccess` so users
can enable it for key vibration in other apps. iOS also grants network and
shared-container write capabilities with this permission; SI does not use
it to send input off the device or change learning consent. Ordinary typing,
suggestions and learning work without it. Practice vibration does not need
keyboard Full Access. The user controls this permission in system Settings.
See [Apple's open-access documentation](https://developer.apple.com/documentation/uikit/configuring-open-access-for-a-custom-keyboard).

SIInput saves settings and up to 1,000 explicit personal
phrases to the shared app group. The keyboard reads them when it appears.
Delete individual phrases or all phrases in SIInput. JSON exports contain
personal text and remain at your chosen destination until you delete them.
The keyboard keeps raw composition and nearby proxy context in memory only.
It does not archive submitted lines or generated quick command values.
During vertical caret dragging, it uses available text before and after
the caret to find newline boundaries. That text remains transient and
does not independently trigger learning.

The Standard/Grouped keyboard layout preference is saved in the same App Group
snapshot and read when the keyboard opens, without Full Access. Ambiguous groups,
such as `[qw]`, remain transient composition state. Grouped candidate selections
do not train guessed spellings or read Personal Learning/phrase records. Submitting
the literal source or unknown text excludes that document from later Sentence
Learning using the existing field exclusion. Choosing a layout changes no consent.
Layout Lab uses the real keyboard with transient practice text and aggregate
timing/Delete counts only; it saves no key-event sequence or touch coordinates.

**Remember frequently used emoji** is on by default in the extension.
For panel choices in nonsecure fields, private keyboard preferences keep
up to 30 emoji families, their selected variants and counts capped at 32.
Frequency determines the order, with recency breaking ties. A new family
evicts the least recently used one at capacity. This data contains no
timestamps, host text or app identifiers. In the idle emoji panel, tap
**…** to clear these choices or turn off the feature, which also clears
them. Practice never reads or updates the list. This preference is
independent of Personal Learning and Sentence Learning.

Next-word suggestions are on by default. When idle, SI uses up to 256
characters of available text before the caret for local suggestions.
The extension skips prediction for secure fields and active selections.
The keyboard uses bundled resources and keeps this context in memory
only. Neither suggestion taps nor quick replies train Personal Learning.
Turn off **Settings → Typing → Next-word suggestions** to keep just the
fixed quick replies in the idle strip.

**Sentence Learning is on by default.** Tap the person icon on the idle
system keyboard to turn it off or choose **Clear Sentence Data**. On an
idle Return (including Send, Search and newline), the extension learns from
the available current line before the caret, up to the last 2,048 UTF-16
units. The host can supply a shorter fragment. Edited, pasted or preexisting
text may be included. Repeated Returns can count unchanged text again.
Return that submits spelling, focus changes, active selections and missing
context skip collection. Secure fields and sensitive field types such as
passwords, one-time codes, email and URL fields are excluded. After inserting
a quick command, personal phrase or mixed path with verbatim spans, the
keyboard excludes that document identifier from sentence sampling for
the controller's lifetime. Host fields may omit their semantic type.

Only derived words, readings, counts, word grams and batch IDs persist in
the keyboard's private `SentenceLearning/model.si-user` profile. The
directory is excluded from backup. Words can include private names.
Disabling stops collection and use while retaining saved data. A write
already in progress may finish. Clearing also discards pending learning.
If iOS terminates the keyboard, pending text can be lost. SIInput cannot
read this model. Practice never learns.

Personal Learning is off by default. Open the person icon in the idle
system keyboard to opt in. Only confirmed eligible choices update the
keyboard's private vocabulary. It retains up to 5,000 aggregate entries
across eligible fields with least-recently-used eviction. Disabling learning
stops collection and ranking without deleting entries. Delete one or all
entries in that panel. SIInput cannot browse this archive. Practice input
never trains it. The following sections describe macOS features.

## Password quick command

Without a selected master-password vault, confirming a `pwd` preview only
inserts the password. SI does not save it for later setup. With a vault
selected, SI saves the inserted password and receiving application name
in Secure Notes. The app identifier is used if its display
name is unavailable. Only the generated value is used as the note body.
This action does not read a password from the host or clipboard. Previews,
cancelled results and literal spellings are discarded by the command.

Each saved password creates a separate encrypted note retained until deleted
in **View Notes**. These notes follow the selected vault location, including any backup
or synchronization performed by the storage provider. Deleting a note does
not remove external copies. Disabling `pwd` stops future generation.

## Smart punctuation

For a supported standalone key that follows Smart style, macOS SI requests up to
four UTF-16 units immediately before the insertion point from the active input
client. Only the adjacent character affects the style. This text is transient
and is never logged, saved, transmitted or used for learning. A confirming mark
uses the candidate itself. Only unmatched opening styles remain in memory for
pairing. Secure and direct input bypass conversion. Fixed styles require no
punctuation context read.

## Local candidate ranking

The Rust decoder scores the current composition with bundled dictionary
counts, word grams and eligible local preferences. For ordinary ranking, SI
asks the active InputMethodKit client for the complete text before the insertion
point at composition start and after a prefix commit. Rust uses the last
sentence for its local word-gram score. Secure input and direct input skip this
read. Unsupported clients fall back to ranking without field text. This read
requires no additional system permission. The text and score adjustment stay in
memory for conversion and are never logged, saved, sent to a service or used as
training data by this path.

On Space, number or mouse confirmation, SI may also request at most four UTF-16
units before the marked spelling to separate Chinese and English at the insertion
boundary. A valid reported marked range needs only this prefix read; if the range
must be derived from the document caret, SI also validates the displayed spelling.
A native response may cover more text than requested; SI keeps only the requested
slice and discards the rest. Host ranges and client state are revalidated, and
secure/direct input skips reads. Boundary snippets stay transient and are not
logged, recorded, used for learning or sent to a service.

The default-on AI ranking switch also uses a short suffix of the
already available preceding text and a bounded pool of current candidates.
Its on-device scores and inputs stay transient. Secure and direct input skip
inference. The switch grants no recording consent or network access.

## Software update requests

**Check for Updates…** uses Sparkle 2.10.0 to request SI's public HTTPS appcast on `downloads.caterm.com`, followed by an update archive only when the user chooses to download/install. Automatic checks, automatic installation, and system-profile submission are disabled. Requests expose ordinary connection metadata, including the IP address and HTTP user agent (which may identify app/framework/OS versions), to the download service. They do not include composition text, committed text, host-document text, personal phrases, learned preferences, or chronological typing history. The updater has no reference to input sessions or personal-data models.

Sparkle retains its ordinary updater preferences and last-check information in the app's bundle defaults domain (`com.caterm.inputmethod.si`) and may cache update downloads. This is separate from language/learning consent and private phrase/learning archives. No vocabulary is downloaded while typing. Closing Settings keeps the input server alive; choosing to install an update restarts SI after its normal pending-write flush. A log out/back in may still be needed if macOS does not resume the input method.

## Input-area Direct Input memory

SI's own process and current/legacy bundle identities are excluded from focus recognition. Its Settings search and other controls do not acquire remembered-area identities through this feature; the AX reader also rejects the current process before registering observers or reading attributes.

The separate default-off **Remember Direct Input by Input Area** switch authorizes local focused-control metadata reads after Accessibility is granted. Only the active IMK client’s matching foreground app is eligible. SI reads existing control/ancestor roles and identifiers, focused-control DOM classes, bounded input sibling structure and each `AXTitle` on the complete path from window to focus. Traversal is bounded to 128 path nodes; the identity retains at most 32 nonempty titles, focused-control metadata and the nearest explicitly identified ancestor. Empty unlabelled layout wrappers do not enter the digest. Titles may contain conversation names or document names. Non-browser apps retain this generic rule, which does not read URLs. The feature does not read field values/selected text, inspect sibling titles or traverse message/document descendants. Unsupported/missing titles contribute an empty string; IPC failures skip recognition. Raw titles, metadata and AX references stay transient. Only versioned SHA-256 identity keys for user-selected Direct Input overrides are saved in local preferences; these hashes are identifiers, not encrypted personal data. No identity or metadata is sent to a service or used for training. Matching title/structure paths can share a choice and any path-title change can invalidate it.

Recognized browser bundles use one shared browser-specific policy. SI reads `AXURL` only on the focused control's ancestor web areas to derive HTTP(S) origins, including exposed enclosing frame/page origins. Raw URLs can contain private paths, query parameters or credentials; these are discarded before forming the identity. Only the origin (scheme, hostname and nondefault port), browser bundle and bounded control/ancestor metadata contribute to a `v5:` digest. Browser titles are not read for this policy. Address/search bars with an exposed toolbar ancestor use browser-local identities without a website scope; their contents are not read. Browser identities are captured and revalidated on each background check. Missing or unsupported page origins skip recognition rather than reuse another site's rule. Fields without either web-area or toolbar ancestry also skip recognition. No raw URL, origin list or browser metadata is saved, logged, uploaded or used for learning. Hashes remain local identifiers, not encrypted browsing data. Browser `v4:` keys are retained only for capacity/clear and are not reused or migrated into website rules. The feature does not synchronize choices between browsers.

Up to 1,000 overrides are retained without age expiry, evicting the least recently saved key at capacity. Turning conversion on removes that area’s key. **Clear Remembered Input Areas…** deletes all keys and rejects older pending shortcut writes without changing app rules or learning/history consent. Disabling the switch stops using saved area choices and keeps them for later reuse. Protected/secure input and permission loss suppress reads and writes. With input-area memory enabled, the manual shortcut changes transient client state immediately, then attempts one asynchronous identity read/save. Missing Accessibility permission, an unavailable identity or a failed read ends that save without a write or retry, without blocking the switch or silently creating a whole-app rule. Restoration is separate and runs once per client activation or delivered focus/window/title notification. There is no periodic metadata polling; missed notifications can delay restoration until the next client/focus event. Secure input still blocks shortcut changes. Whole-app Direct Input rules retain priority and require no Accessibility permission. Identical title/structure paths can share a preference; UI changes can invalidate the identity. Legacy v1/v2/v3 hashes remain retained and clearable but are not applied by the compact v4 title-path rule. This feature does not change the system input source.

## Experimental permissions

**Experimental Permissions** provides a button for the Accessibility pane in macOS Privacy & Security. The floating panel offers the running SI bundle for the user to drag into the system permission list. The operating system handles grants and revocation. This grant is independent of input languages and Personal Learning consent. Startup and typing never prompt for permission.

PermissionFlow uses the System Settings window position to place its floating panel. The permission entry points do not inspect focused controls, read field values or URLs, capture images or perform OCR. System permission alone does not enable network transfer, Input Monitoring, global event taps or retained input data.

## Debug AX export

Debug builds expose **Export Current App AX Data…** only in SI’s input menu. This explicit action exports the foreground app’s exposed AX attributes to an owner-only local JSON under `SI/AXExports` in Application Support and reveals the file in Finder. The file may contain raw app/terminal text, titles, paths, URLs and control metadata. Secure/protected nodes and unknown protection states are redacted, but ordinary private text is not removed. Review the file before sharing. Files have no automatic expiry; delete them in Finder when no longer needed. Export is independent of learning and history switches, does not train models or upload anything, and requires existing Accessibility trust without prompting. Release builds exclude the exporter and its menu action.

## App Learning

Open **App Learning → Manage Applications…** to control participation. All apps are enabled by default under the independent App Learning switch. Turning off one app stops both sampling and use of the shared model in that app. Its previous contributions remain available in other enabled apps. Exclusions survive restart and clearing the model. They can be configured before any data exists.

SI's own windows are excluded automatically by process and app identity, including the current and legacy SI bundle IDs. This does not depend on configuring SI as an English/direct-input app.

**Enable App Learning** is an independent default-off consent under **Personal Data**. When enabled, SI checks the system's aggregate HID idle duration once every 30 seconds. With Accessibility trust and an eligible foreground app, mouse, scrolling or keyboard activity within the preceding 30 seconds triggers one background AX read at that check. There is no separate capture cooldown. An idle computer is not sampled. Captures remain serialized, and missed ticks are skipped; delayed checks still consider only the latest 30 seconds. SI retains only transient scheduling timestamps, not event payloads, key identities, pointer positions or activity history. No Input Monitoring permission or global event tap is used. **Sampling continues while SI runs even with another input source selected or no input field focused.** SI uses the foreground app’s bundle identifier for exclusions and application-wide direct-input rules. It revalidates the process and window during the read. Missing app identities prevent sampling. SI itself, application-wide direct-input apps and secure input are skipped; focused secure fields abort capture. A focused control’s English/direct-input mode does not disable window sampling or invalidate an otherwise current capture. Button/menu/toolbar/image subtrees, declared hidden elements and other secure fields are excluded. Accessible offscreen text can be included, and AX cannot identify every sensitive field. Static-text nodes may supply their text through `AXValue`, or a nonblank `AXTitle`/`AXDescription` fallback when the value is unavailable or whitespace-only. Other roles, including editable fields, do not use accessible names or placeholder labels as fallback content; button/menu/toolbar/image exclusions still apply before reading text. Complete-snapshot and state checks reject unavailable, truncated or obsolete captures. No clipboard, screenshot, AI request, network call or raw-keystroke recording is involved. Granting Accessibility alone never enables this feature.

Sampling details retain only the latest check result and time, last learning time, numeric totals and last complete read counts in memory. They contain no text, URLs, app identifiers or activity log. Disabling App Learning, clearing its data or quitting SI resets these statistics.

Derived App Learning vocabulary and word grams are Chinese-only. English words, letter runs, email and URLs are excluded and break adjacency. Opening a learning session removes non-Chinese vocabulary and referencing grams from the shared pair. Conversion also filters the shared pair in memory. Read-only data inspection leaves that pair unchanged. Base English conversion and Sentence Learning remain independent.

Each application keeps only its previous accepted paragraph snapshot in memory. The default maximum is 512 KiB per snapshot. The one shared model has a **64 MiB total disk budget**, including metadata. Both limits and maximum gram order (default four) come from the embedded `[app]` configuration. Capacity pruning removes low-count grams first, then low-count words and aliases. Under `SI/AppLearning/shared/` in Application Support, owner-only, unencrypted files contain derived Chinese words (possibly private names), counts, word grams, version, revision, update time and totals. Other software running as you and backups may have access.

On first storage access, even with sampling off, SI deletes the former per-app directories without reading their contents. There is no import. The shared model starts empty, and saved words have no source-app labels. **Delete Selected…** affects all apps. **Clear All App Learning Data…** removes this model, legacy profiles and temporary files without changing exclusions or other learning data. External backups are outside SI’s control. Turning off App Learning stops sampling and ranking with this model, invalidates pending loads and releases transient comparisons after accepted work completes. Secure and direct input skip app-model conversion. Storage errors pause sampling and offer Retry. Raw samples are never persisted or uploaded.

**View Data…** opens a local paired-model snapshot for vocabulary/word-gram inspection, even with learning disabled or AX permission absent. Search, sorting and bounded paging do not sample applications or transmit data. Closing the window releases the retained snapshot. **Delete Selected…** removes one exact word/primary-reading identity and all referencing grams, or only one selected gram while retaining words and other sequences. Deletion checks the saved revision before writing and invalidates older queued captures; refresh is required when the model changed after inspection. Entry deletion is not a permanent exclusion: future samples, especially after restart/off-on, may learn the content again.

Deduplication compares exact paragraph occurrence counts with only the immediately preceding app snapshot. Edits append new observations; edits do not retract old contributions, while capacity pruning may evict statistics. There are no per-window/document states or older snapshot histories. Text absent from the preceding sample can count again when it returns; restart/off clears the previous snapshot. A complete empty snapshot clears it, while incomplete reads are skipped. No cross-document or cross-restart deduplication is promised. No existing learning/history flag enables App Learning and no retired app archive is migrated. See [implementation and limits](ARCHITECTURE.md#app-learning).

## Personal Learning

**Enable Personal Learning** in **Personal Learning** defaults to off. Eligible apps share one local vocabulary. There are no per-app learning controls. The separate direct-input feature uses the IMK client's bundle identifier and stops all conversion and learning in selected apps; browser tabs share that direct-input rule. Personal Learning uses confirmed candidate choices. The default local user model also learns from spelling submitted with Return during composition. Optional experimental permissions are described below; SI uses no Input Monitoring permission or global event tap.

Each record retains normalized consumed spelling, exact output/language/mixed identity, bounded strength, aggregate usage/nonfirst-choice counts, base score, lexical-unit evidence and last-use time. The currently remembered deliberate choice for a spelling also retains its selection time. A new deliberate nonfirst choice replaces the prior selection marker for that spelling; no chronological sequence is saved by Personal Learning. App identifiers are no longer stored in vocabulary rows. First-choice Space/number/mouse acceptance only updates usage, never preference strength or the selection marker. Every three nonfirst choices add one frequency point up to 32. Separately, one deliberate selection is enough to lead the next exact normalized-spelling search, after any explicit personal-phrase pin. Prefixes save only consumed spelling. Literal, personal/verbatim, punctuation, delimiter and legacy automatic confirmations are excluded, and a confirmed output is kept as one candidate-choice entry.

**There is no age expiry or strength decay.** Records remain until Forget, clear or capacity eviction; a maximum of 5,000 global records is retained, removing the least recently used entries first with deterministic identity ties when full. This longer retention applies to existing records still present at migration, but cannot restore previously removed data. Personal Learning retains aggregate preferences rather than chronological submission records. There is no synchronization, learning export/import or remote aggregation.

**Manage Learning Data…** provides global vocabulary search, Forget and clear. Forgetting or clearing immediately invalidates learned ranking and exact-choice placement, including pending candidates; older queued saves cannot undo a newer deletion. Clearing learning leaves explicit phrases and the retired shared archive alone. Disabling Personal Learning, secure input and disabled-language filtering suppress both saved candidates and token/whole learning effects. Enabled languages never grant recording consent. Preview never records.

The archive remains at:

```text
~/Library/Application Support/SI/Personalization/application-memory-v1.json
```

New writes use vocabulary-only schema 4. The archive has a 64 MiB limit, owner-only directory/file permissions and atomic replacement. SI does not encrypt it; software under the same user, administrators or backups may access it. Saves run off the main actor, coalesce for 300 ms and flush at normal termination; forced termination can lose recent updates. Open/migration errors pause recording and learned suggestions; save/erase errors appear in Settings. Learning consent remains in UserDefaults. The retired per-app learning exclusion key is removed. No personal data is supplied to Sparkle or another network service.

### Sentence learning

Sentence Learning uses up to the first 2,048 UTF-16 units exposed by the active InputMethodKit text client before a passed-through Return or Command–Return. It can fall back to available text before the caret within that limit. That range may include existing, edited or pasted text. Each eligible key immediately queues the snapshot as one learning observation, including when Return inserts a newline or leaves the text unchanged. Repeated eligible Returns can count the same text again. There is no delayed readback or check that the host submitted the field. Secure and direct-input contexts are excluded. Snapshots are local and transient.

The engine segments the queued text and updates the owner-only, unencrypted `SI/Personalization/model.si-user` profile under Application Support. It saves derived words, word frequencies, word grams and opaque batch IDs. For recognized web addresses, the learned word is the host and any explicit HTTP(S) scheme. A recognized email address is saved in full as a word and can be removed in Personal Phrases. Captured text is held in memory until processed and discarded after the batch succeeds. Failed batches can be retried while SI is running. Normal termination flushes pending work when storage is available. Opening a valid profile removes the retired recent-samples files without decoding them. Existing derived statistics are retained.

**Personal Phrases → Delete All…** clears the derived model, manually added entries and pending learning. Later eligible Return field snapshots can populate the model again. Candidate-choice preferences have separate controls. **Delete Old Sentence History…** under **Personal Phrases** can delete the older retired SQLite archive, whose contents remain unopened.

## Older archives and retired features

Input History recording, browsing and export have been removed. SI no longer opens or writes `SI/InputHistory/history-v1.sqlite3`. Existing database files, sidecars and exported copies are not automatically deleted; users can remove them from disk after quitting SI. Old history preferences are inactive.

On successful load, schema-1/2/3 app archives migrate atomically to global schema 4, dropping application identifiers and retired history fields. Equal spelling/language/output rows merge bounded usage/correction counts, use the latest usage/base metadata and retain the maximum stored strength without adding app bonuses. Schema-1/2 strengths/corrections are reset because they mixed default acceptance and deliberate corrections; schema-3 evidence is preserved. Old archives lack deliberate-selection times, so migration does not invent a first-choice override. Existing learning consent remains intact; old history consent/exclusion keys are discarded and cannot enable learning. Corrupt/unsupported files remain untouched; migration write errors pause loading. External backups and forensic remnants of previous files are outside SI's deletion controls.

The former App History completion/draft feature, Return-delimited passthrough units and previous-word pair learning remain removed. The former shared **Personal learning** feature's archive is separate:

```text
~/Library/Application Support/SI/Personalization/preferences-v1.json
```

That file is never opened for ranking, imported, updated, expired or automatically deleted. Old `personalization.enabled` and `personalization.contextEnabled` flags cannot enable current learning. **Delete Old Shared Learning Data…** checks existence without decoding, then explicitly deletes only that inactive archive and its flags, with independent progress/error feedback. Current global vocabulary uses the app archive's migration and consent, rather than restoring this retired feature or its data.

## Explicit personal phrases

The [Personal Phrases page](USER_PHRASES.md) manages the private user model’s `user.silex` entries, including their text, optional reading and frequency. Entries have no automatic expiry. Deleting or changing an identity removes associated word grams. Future confirmations can recreate deleted words. **Delete All…** clears the shared model. The separate shortcut archive `phrases-v1.json` stays on disk as retired data.

There is no app-vocabulary export/import, synchronization, remote aggregation or automatic document harvesting.


## Ranking and safeguards

Global frequency rewards affect whole/prefix and eligible token ranking with a shared 32-point cap and no decay. Chinese single-character preferences remain limited to their own spelling; English words and Chinese words of at least two characters can influence matching internal tokens. Token/whole bonuses use their maximum rather than adding twice. Immediate last-choice placement requires the whole normalized spelling and does not add unbounded score or leak into pending suffixes. Personal-phrase pins keep their explicit contract. Personal/verbatim paths receive no automatic-learning bonus. Secure event input suppresses all automatic learning and learned suggestions; it is a conservative process-wide check, not a detector for every sensitive field. Disabling learning, deletion and clear also stop token effects. Existing core contextual APIs remain library fixtures and do not enable previous-word product learning.

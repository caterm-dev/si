# Personal data and privacy

SI processes ordinary input locally, with no analytics or raw-keystroke logging. Independently opted-in Input History can retain each SI submission locally. Network features are user-initiated software updates and separately opted-in AI completion.

## Local candidate ranking

The Rust decoder scores the current composition with bundled dictionary
counts, word grams and eligible local preferences. For ordinary ranking, SI
asks the active InputMethodKit client for the complete text before the insertion
point at composition start and after a prefix commit. Rust uses the last
sentence for its local word-gram score. Secure input and direct input skip this
read. Unsupported clients fall back to ranking without field text. This read
requires no additional system permission. The text and score adjustment stay in
memory for conversion and are never logged, saved, sent to a service or used as
training data by this path. AI Completion has separate
triggers and data flows described below.

On Space, number or mouse confirmation, SI may also request at most four UTF-16
units before the marked spelling to separate Chinese and English at the insertion
boundary. A valid reported marked range needs only this prefix read; if the range
must be derived from the document caret, SI also validates the displayed spelling.
A native response may cover more text than requested; SI keeps only the requested
slice and discards the rest. Host ranges and client state are revalidated, and
secure/direct input skips reads. Boundary snippets stay transient and are not
logged, recorded, used for learning or sent to a service. Independently enabled
Input History records only the actual submission, including a leading space SI adds.

The optional Local model ranking switch also uses a short suffix of the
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

**Experimental Permissions** provides separate buttons for the Accessibility and Screen Recording panes in macOS Privacy & Security. The floating panel offers the running SI bundle for the user to drag into the system permission list. The operating system handles grants and revocation. These grants are independent of input languages, Personal Learning, Input History and AI completion consent. Startup and typing never prompt for permission.

PermissionFlow uses the System Settings window position to place its floating panel. The permission entry points do not inspect focused controls, read field values or URLs, capture images or perform OCR. System permission alone does not enable network transfer, Input Monitoring, global event taps or retained input data.

## Debug AX export

Debug builds expose **Export Current App AX Data…** only in SI’s input menu. This explicit action exports the foreground app’s exposed AX attributes to an owner-only local JSON under `SI/AXExports` in Application Support and reveals the file in Finder. The file may contain raw app/terminal text, titles, paths, URLs and control metadata. Secure/protected nodes and unknown protection states are redacted, but ordinary private text is not removed. Review the file before sharing. Files have no automatic expiry; delete them in Finder when no longer needed. Export is independent of learning/history/AI switches, does not train models or upload anything, and requires existing Accessibility trust without prompting. Release builds exclude the exporter and its menu action.

## AI completion

**Enable AI Completion** defaults to off. Enabling it authorizes manual requests in all apps where SI conversion is active; there is no AI app allowlist. Existing AX completion consent is reset for this screenshot-based feature. Screen Recording authorization is required. On a plain Tab during composition, SI can send current spelling, a whole candidate, available verified IMK text within 1,024 UTF-16 units of each side, and a screenshot of only the current input app's foreground window. A second Tab or click accepts the displayed result. Ordinary typing never starts AI work.

Screenshots may include private messages and other content elsewhere in that window. SI checks secure event input, direct input, client, foreground app and window boundaries around capture and delayed work. Secure event input cannot identify every sensitive field. The AI path collects no AX tree or clipboard content. macOS permission alone never enables AI requests; the AI switch and explicit Tab are both required.

SI keeps screenshot bytes and context transient. Claude Code receives an in-memory base64 image via stdin. OpenAI receives an HTTPS image data URL with `store: false`. Codex requires an owner-only temporary PNG, removed after normal completion or cancellation; forced termination or cleanup failure can leave it in the OS temporary directory. The selected provider applies its own network and retention policies. CLI session persistence is disabled. API keys are stored in Keychain and can be removed in Settings.

Edits and app/window changes invalidate suggestions. Provider, path and key changes disable completion until re-enabled. If Input History is independently enabled, accepted submissions can be retained locally; screenshots and context are not stored in Input History. Accepting a suggestion does not trigger learning.

## App Learning

Open **App Learning → Manage Applications…** to manage each app with an enable switch. With App Learning enabled, every app is on by default; turn an app off to stop both its AX sampling and use of its saved app model. You can turn apps off before they have saved data. Rules persist across restarts and data deletion; disabling keeps saved files available for inspection or deletion. Re-enabling allows later samples and model use again. Other apps, global Personal Learning, Sentence Learning, Input History and input modes are unchanged.

SI's own windows are excluded automatically by process and app identity, including the current and legacy SI bundle IDs. This does not depend on configuring SI as an English/direct-input app.

**Enable App Learning** is an independent default-off consent under **Personal Data**. When enabled, SI checks the system's aggregate HID idle duration once every 10 seconds to detect new mouse, scrolling or keyboard activity. With Accessibility trust and an eligible input app, activity can trigger one background AX read, followed by a global 30-second cooldown. Cooldown activity is not queued; new activity after it expires is required. An idle computer is not sampled. SI retains only transient scheduling timestamps, not event payloads, key identities, pointer positions or activity history. No Input Monitoring permission or global event tap is used. The IMK client's app identity must match the foreground process. SI itself, application-wide direct-input apps and secure input are skipped; focused secure fields abort capture. A focused control’s English/direct-input mode does not disable window sampling or invalidate an otherwise current capture. Button/menu/toolbar/image subtrees, declared hidden elements and other secure fields are excluded. Accessible offscreen text can be included, and AX cannot identify every sensitive field. Static-text nodes may supply their text through `AXValue`, or a nonblank `AXTitle`/`AXDescription` fallback when the value is unavailable or whitespace-only. Other roles, including editable fields, do not use accessible names or placeholder labels as fallback content; button/menu/toolbar/image exclusions still apply before reading text. Complete-snapshot and state checks reject unavailable, truncated or obsolete captures. No clipboard, screenshot, AI request, network call or raw-keystroke recording is involved. Granting Accessibility alone never enables this feature.

Derived App Learning vocabulary and word grams are Chinese-only. English words, letter runs, email and URLs are excluded and break adjacency. An enabled learning-session open removes existing non-Chinese vocabulary and every referencing gram through a paired-file update; conversion filters old app pairs in memory even before that cleanup. Read-only data inspection does not rewrite them. Base English conversion and Sentence Learning remain independent.

Each app retains only its previous accepted paragraph snapshot in memory; window/document identities are not retained for deduplication. Snapshot source text defaults to a 512-KiB limit in UTF-8; larger snapshots are skipped without replacing the previous snapshot. Each app’s fixed model files default to a combined 64-MiB limit, with no separate paragraph/word/gram/app-count quotas. Both byte limits and the maximum word-gram order (default four) come from `[app]` in the build-time embedded `config/si.conf`; configuration changes require rebuilding/reinstalling SI. Per-app derived words, word-gram counts and metadata (bundle ID, version/revision, update time and counts) persist in owner-only, unencrypted `SI/AppLearning/<SHA-256-of-bundle-ID>/` directories in Application Support. While Enable App Learning is on, only the current IMK client app’s saved pair joins base/global-user candidate search and bounded statistical scoring, including available local preceding-field context. Counts stay separate; app statistics do not populate global Personal Learning or Input History. Using existing saved models does not require AX trust or trigger additional AX reads. Secure input suppresses app-model use and direct-input apps bypass conversion. Derived Chinese vocabulary can contain private names or other words from the source. Other same-user software, administrators and backups may access the files. The file set remains until the page's per-app Delete or Clear All action; capacity pruning automatically evicts low-count grams first, then low-count words/aliases if needed, to keep the combined model within its configured limit. Lowering the limit also prunes valid models on their next enabled open; the fixed model files, metadata and any interrupted temporary publication are deleted, and older captures cannot recreate them. External backups are outside SI's deletion controls. Turning the switch off stops reads and app-model use, invalidates pending decoder loads and releases transient session text after in-flight work finishes, retaining saved derived files. Normal termination waits for accepted work. Failed snapshots are not durably queued; errors pause sampling and Retry resumes it.

**View Data…** opens a local paired-model snapshot for vocabulary/word-gram inspection, even with learning disabled or AX permission absent. Search, sorting and bounded paging do not sample applications or transmit data. Closing the window releases the retained snapshot. **Delete Selected…** removes one exact word/primary-reading identity and all referencing grams, or only one selected gram while retaining words and other sequences. Deletion checks the saved revision before writing and invalidates older queued captures; refresh is required when the model changed after inspection. Entry deletion is not a permanent exclusion: future samples, especially after restart/off-on, may learn the content again. App names/icons are resolved for display without adding them to the saved learning archive.

Deduplication compares exact paragraph occurrence counts with only the immediately preceding app snapshot. Edits append new observations; edits do not retract old contributions, while capacity pruning may evict statistics. There are no per-window/document states or older snapshot histories. Text absent from the preceding sample can count again when it returns; restart/off clears the previous snapshot. A complete empty snapshot clears it, while incomplete reads are skipped. No cross-document or cross-restart deduplication is promised. No existing learning/history flag enables App Learning and no retired app archive is migrated. See [implementation and limits](ARCHITECTURE.md#app-learning).

## Personal Learning

**Enable Personal Learning** in **Personal Learning** defaults to off. Eligible apps share one local vocabulary. There are no per-app learning controls. The separate direct-input feature uses the IMK client's bundle identifier and stops all conversion and learning in selected apps; browser tabs share that direct-input rule. Personal Learning uses confirmed candidate choices. The default local user model also learns from spelling submitted with Return during composition. Optional experimental permissions are described below; SI uses no Input Monitoring permission or global event tap.

Each record retains normalized consumed spelling, exact output/language/mixed identity, bounded strength, aggregate usage/nonfirst-choice counts, base score, lexical-unit evidence and last-use time. The currently remembered deliberate choice for a spelling also retains its selection time. A new deliberate nonfirst choice replaces the prior selection marker for that spelling; no chronological sequence is saved by Personal Learning. App identifiers are no longer stored in vocabulary rows. First-choice Space/number/mouse acceptance only updates usage, never preference strength or the selection marker. Every three nonfirst choices add one frequency point up to 32. Separately, one deliberate selection is enough to lead the next exact normalized-spelling search, after any explicit personal-phrase pin. Prefixes save only consumed spelling. Literal, personal/verbatim, punctuation, delimiter and legacy automatic confirmations are excluded, and a confirmed output is kept as one candidate-choice entry.

**There is no age expiry or strength decay.** Records remain until Forget, clear or capacity eviction; a maximum of 5,000 global records is retained, removing the least recently used entries first with deterministic identity ties when full. This longer retention applies to existing records still present at migration, but cannot restore previously removed data. Personal Learning does not create input history; the separately opted-in Input History feature below has its own retention and deletion. There is no synchronization, learning export/import or remote aggregation.

**Manage Learning Data…** provides global vocabulary search, Forget and clear. Forgetting or clearing immediately invalidates learned ranking and exact-choice placement, including pending candidates; older queued saves cannot undo a newer deletion. Clearing learning leaves Input History, explicit phrases and the retired shared archive alone. Disabling Personal Learning, secure input and disabled-language filtering suppress both saved candidates and token/whole learning effects. Enabled languages never grant recording consent. Preview never records.

The archive remains at:

```text
~/Library/Application Support/SI/Personalization/application-memory-v1.json
```

New writes use vocabulary-only schema 4. The archive has a 64 MiB limit, owner-only directory/file permissions and atomic replacement. SI does not encrypt it; software under the same user, administrators or backups may access it. Saves run off the main actor, coalesce for 300 ms and flush at normal termination; forced termination can lose recent updates. Open/migration errors pause recording and learned suggestions; save/erase errors appear in Settings. Learning consent remains in UserDefaults. The retired per-app learning exclusion key is removed. No personal data is supplied to Sparkle or another network service.

### Sentence learning

Sentence Learning uses up to the first 2,048 UTF-16 units exposed by the active InputMethodKit text client before a passed-through Return or Command–Return. It can fall back to available text before the caret within that limit. That range may include existing, edited or pasted text. Each eligible key immediately queues the snapshot as one learning observation, including when Return inserts a newline or leaves the text unchanged. Repeated eligible Returns can count the same text again. There is no delayed readback or check that the host submitted the field. Secure and direct-input contexts are excluded. Snapshots are local and transient.

The engine segments the queued text and updates the owner-only, unencrypted `SI/Personalization/model.si-user` profile under Application Support. It saves derived words, word frequencies, word grams and opaque batch IDs. For recognized web addresses, the learned word is the host and any explicit HTTP(S) scheme. A recognized email address is saved in full as a word and can be removed in Personal Phrases. Captured text is held in memory until processed and discarded after the batch succeeds. Failed batches can be retried while SI is running. Normal termination flushes pending work when storage is available. Opening a valid profile removes the retired recent-samples files without decoding them. Existing derived statistics are retained.

**Personal Phrases → Delete All…** clears the derived model, manually added entries and pending learning. Later eligible Return field snapshots can populate the model again. Candidate-choice preferences and Input History have separate controls. **Delete Old Sentence History…** under **Personal Phrases** can delete the older retired SQLite archive, whose contents remain unopened.

## Input History

**Save Input History** in **Input History** has independent `inputHistory.enabled` consent and defaults to off. Language, Personal Learning and retired history settings do not enable it. When on, each successful SI submission saves a new UUID, exact consumed spelling, exact submitted output (including SI-inserted suffixes), timestamp, optional language/mixed identity and commit reason. Repeat submissions stay separate. Literal English/code, personal phrases and punctuation are included. Historical automatic-confirmation records remain readable. Prefixes save only their committed spelling/output; the pending suffix stays unrecorded until committed. This is a record of SI submissions, without document readback or monitoring raw key events.

**Records are retained indefinitely with no age or count eviction**, separate from Personal Learning's 5,000-entry cap. History grows with use and available disk space. **View Input History…** supports literal spelling/text search and newest-first pages of up to 100 entries, individual Delete and **Clear Input History…**. Turning history off stops new recording but keeps saved records and lets already accepted writes finish. History deletion/clear leaves learning/phrases alone; learning/phrase deletion does not remove separately recorded history copies. Clear also discards pending failed-write records. No prior input or retired history archive is imported.

History is stored at:

```text
~/Library/Application Support/SI/InputHistory/history-v1.sqlite3
```

The system SQLite database uses schema 1, a 0700 directory, 0600 file and DELETE journaling. It is not encrypted; software running as you, administrators and backups may access private text. Parameterized SQL preserves exact UTF-8 input/output and never includes that text in diagnostic messages. Actor-isolated transactional writes and bounded pages avoid main-actor I/O and loading the entire history. Stable event IDs avoid retry duplicates. Clear is ordered after in-flight writes, rejects obsolete queued records and removes the database/sidecars; ordinary deletion does not provide a forensic/backup erasure guarantee.

Recording is checked around host insertion, with generation checks for off/on changes during callbacks. Secure event input and the independent direct-input app rules suppress recording. Secure event input cannot detect every sensitive field. Cancelled/unconfirmed compositions, host documents/clipboard, standalone passthrough keys, other input sources and text typed in direct-input apps are not captured. There is no global event tap or added permission. Records are not used for candidates, automatic learning/training or remote services. Explicit export and separately permitted offline training preparation are described below.

Open/save failures visibly pause new recording. Failed accepted writes remain in memory for explicit **Retry Saving History**; **Reopen History** retries opening, and explicit clear can recover corrupt/unsupported data. Existing corrupt/unsupported bytes remain untouched until clear. Normal termination waits for queued writes; forced termination, disk failure or quitting with unretried errors may lose unsaved records. External backups and previously deleted filesystem remnants remain outside SI's deletion controls.

## User-controlled history export and training contributions

**Export Input History…** opens a save panel directly and exports all saved records, including private text, personal-phrase copies and timestamps, as one unencrypted JSONL file at a user-selected destination. There is one export, without backup/training choices, training-permission fields or a receiver-tool purpose gate. Exporting does not change recording consent or send/upload anything. The owner decides whether/how to share it.

The export streams a consistent snapshot, preserves repeats and exact source/output data, and includes version, record-count and SHA-256 checks. Accepted queued writes finish first; unresolved failed saves prevent incomplete export. The receiver's offline tool can restore the exact native SQLite records or prepare unreviewed candidate CSV/provenance from the same file. It does not auto-train, edit maintained sources or declare redistribution rights. A checksum detects corruption, not forgery.

Exports use 0600 file permissions and atomic replacement. SI's clear/delete controls cannot delete exported files, backups or files already sent to someone else. Training contributions must be reviewed for private/unsuitable material, provenance and evaluation leakage before any explicit model training. Received exports and derived candidates are kept outside Git/public datasets; nothing is uploaded by the app or helper. See [format and receiver commands](INPUT_HISTORY_EXPORT.md).

## Older archives and retired features

On successful load, schema-1/2/3 app archives migrate atomically to global schema 4, dropping application identifiers and retired history fields. Equal spelling/language/output rows merge bounded usage/correction counts, use the latest usage/base metadata and retain the maximum stored strength without adding app bonuses. Schema-1/2 strengths/corrections are reset because they mixed default acceptance and deliberate corrections; schema-3 evidence is preserved. Old archives lack deliberate-selection times, so migration does not invent a first-choice override. Existing learning consent remains intact; old history consent/exclusion keys are discarded and cannot enable learning. Corrupt/unsupported files remain untouched; migration write errors pause loading. External backups and forensic remnants of previous files are outside SI's deletion controls.

The former App History completion/draft feature, Return-delimited passthrough units and previous-word pair learning remain removed. New Input History does not load those archives or reuse their consent. The former shared **Personal learning** feature's archive is separate:

```text
~/Library/Application Support/SI/Personalization/preferences-v1.json
```

That file is never opened for ranking, imported, updated, expired or automatically deleted. Old `personalization.enabled` and `personalization.contextEnabled` flags cannot enable current learning. **Delete Old Shared Learning Data…** checks existence without decoding, then explicitly deletes only that inactive archive and its flags, with independent progress/error feedback. Current global vocabulary uses the app archive's migration and consent, rather than restoring this retired feature or its data.

## Explicit personal phrases

The [Personal Phrases page](USER_PHRASES.md) manages the private user model’s `user.silex` entries, including their text, optional reading and frequency. Entries have no automatic expiry. Deleting or changing an identity removes associated word grams. Future confirmations can recreate deleted words. **Delete All…** clears the shared model. The separate shortcut archive `phrases-v1.json` stays on disk as retired data.

There is no app-vocabulary export/import, synchronization, remote aggregation or automatic document harvesting.


## Ranking and safeguards

Global frequency rewards affect whole/prefix and eligible token ranking with a shared 32-point cap and no decay. Chinese single-character preferences remain limited to their own spelling; English words and Chinese words of at least two characters can influence matching internal tokens. Token/whole bonuses use their maximum rather than adding twice. Immediate last-choice placement requires the whole normalized spelling and does not add unbounded score or leak into pending suffixes. Personal-phrase pins keep their explicit contract. Personal/verbatim paths receive no automatic-learning bonus. Secure event input suppresses all automatic learning and learned suggestions; it is a conservative process-wide check, not a detector for every sensitive field. Disabling learning, deletion and clear also stop token effects. Existing core contextual APIs remain library fixtures and do not enable previous-word product learning.

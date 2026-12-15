# SI website

The website introduces SI as a Chinese input method for macOS, with Chinese, English and mixed input, optional input-area memory, local model ranking, personal phrases and exact original-input preservation. Everyday typing runs locally without uploading input data. Input-area memory is independently enabled and requires Accessibility permission; it remembers conversion versus Direct Input, not a Chinese/English language mode. Native compatibility and input-area identity coverage remain under validation.

The site links directly to its published R2 installer image, checksum, corresponding source, and installation instructions. It is a static site with no third-party runtime dependencies, remote fonts, analytics, or form submissions. Each landing-page visit fetches the two public R2 release channels to refresh the downloads; no input data is sent. The input animation uses fixed synthetic examples; it does not run or duplicate the input engine.

## Build and preview

Node.js 24+ and Python 3 are sufficient; no package installation is needed.

```sh
node scripts/build-website.mjs
python3 scripts/check-website.py
node scripts/check-website-animation.mjs
node scripts/check-website-releases.mjs
python3 -m http.server 4173 --bind 127.0.0.1 --directory .build/website
```

Open <http://127.0.0.1:4173/> for English or <http://127.0.0.1:4173/zh/> for Simplified Chinese. Each locale also has `privacy/` and `terms/` routes. The checker validates every local link, anchor, runtime asset, and alternate-language URL at both root and `/si/` hosting paths. The animation harness executes the actual script with synthetic DOM/timing fixtures to check complete manual scenes, exact commits, pause/replay, reduced-motion startup/changes, and hidden/offscreen suspension. The harness also checks compact-to-expanded candidate grids, row-local numbering at wide/narrow widths and the Return indicator for exact text. The release harness checks live download updates in both locales, independent architecture channels, browser-history restoration, uncached requests, metadata rejection, stale responses, and failure fallback. Stop the server with Control-C. Output is confined to `.build/website/` and is ignored by Git.

## Content and localization

- `website/header.html` supplies the navigation for all six pages. `website/template.html` provides the landing-page structure. `website/legal.html` provides the shared policy layout with a section index, date, and contextual language navigation.
- `website/release.json` provides the saved public version, architecture, and asset metadata separately under `arm64` and `x86_64` for initial rendering and the no-JavaScript fallback. The build validates it and renders identical download URLs in both locales. `website/assets/releases.js` refreshes each platform from its public R2 channel on every page load and persisted `pageshow` (browser back/forward restoration).
- `website/locales/en.json` and `website/locales/zh-CN.json` contain the translated copy and metadata. Both must contain the same nonempty string keys; the build fails on missing translations or template keys.
- `website/locales/legal.en.json` and `website/locales/legal.zh-CN.json` contain structured Privacy and Terms copy. The build validates nonempty fields, matching section IDs, and HTTPS reference links, and escapes all content before rendering. Privacy follows [PRIVACY.md](PRIVACY.md), including input-area memory, optional saved data, retention/deletion, unencrypted local storage, inactive legacy data, and manual Sparkle requests. Terms preserve GPLv3 rights and preview limitations; do not introduce additional software-license restrictions. Review both policies and their displayed date when these facts change.
- `website/assets/style.css` contains responsive styles and reduced-motion rules.
- `website/assets/demo.js` illustrates ambiguous `shi` candidates, the bounded mixed candidate `woxiangyaodeploy` → `我想要deploy`, and exact `SI_build42` preservation with Return. Each is a separate composition. Candidate lists are selected illustrations, not engine results or promises of ordering. The window mirrors the current AppKit presentation: a horizontal capsule with a blue selected pill, numeric shortcuts, a right-hand expansion chevron and an aligned expanded grid. Ordinary language labels are omitted visually, while tooltips and the accessible description retain language identities. Original input uses an Aa source mark and remains last. Animated keycaps show only the fixed example spelling and confirmation key. In the first scene, Space selects 是 to finish the greeting with SI. The animation shows Down to expand before confirmation. Manual steps and reduced-motion startup show the expanded grid for reading. The miniature uses six columns on wide screens and three on narrow screens for the shi example, and two/one for mixed input; the native app measures available space independently. It has pause, resume, replay, and manual step controls. It starts paused for reduced-motion preferences and suspends animation while the document or demo is not visible.

English lives at `/` and Simplified Chinese at `/zh/`, relative to the hosting base path. All six pages are fully rendered at build time, include language metadata and alternate-language links, and remain readable without JavaScript. Language selection uses ordinary links and preserves the current page type, including Privacy and Terms. It does not modify SI's enabled input languages or store a browser preference. To add a locale, add its dictionary, route in `scripts/build-website.mjs`, and language navigation/alternate links in the template.

Use relative paths for local assets and language routes so the site works at the GitHub project path `/si/`, on a custom domain, or in a local preview. The header, footer and SVG favicon use `website/assets/si-icon.svg`, with outlined warm-white SI letters on a deep-teal background. PNG favicon sizes, an Apple touch icon and `site.webmanifest` provide additional icon formats; manifest icon paths are relative to its assets directory. The homepage uses a local ink landscape (`website/assets/landscape.webp`, generated with OpenAI ImageGen and encoded as WebP). The desktop layout places the composition window over the lake. Narrow screens show the landscape above the window. The illustration is decorative and the window uses system fonts and CSS. Finite entrance/scroll transitions and demo motion respect reduced-motion preferences. Content stays visible if JavaScript is unavailable; playback controls are enabled only after initialization.

## Downloads

The page offers separate **Apple Silicon (arm64)** and **Intel (x86_64)** downloads. The hero button links to this platform choice; no Universal download is offered. Each option shows its own published version, architecture, decimal MB size, SHA-256 file link, and corresponding source archive. Versions can differ between architecture channels. Each download is a **DMG containing `Install SI.pkg`**. The saved fallback pins Apple Silicon 0.1.35 and Intel 0.1.34, verified anonymously on December 10, 2026. With JavaScript enabled, each page opening fetches the latest version for each architecture and replaces its version, size, DMG, checksum and source links together. A failed request leaves the saved links available with a localized notice that the latest version could not be confirmed.

The bilingual installation summary tells visitors to open the DMG, run `Install SI.pkg`, save their work before the Installer's final **Log Out** step, log back in, and add SI under **Chinese, Simplified** in Keyboard settings. Downloading/installing the published build does not require Xcode. Source-build instructions remain available separately. See [RELEASING.md](RELEASING.md#local-packaging) for the complete package behavior.

### Live release channels and fallback

The browser reads `https://downloads.caterm.com/si/channels/mac/stable-arm64.json` and `https://downloads.caterm.com/si/channels/mac/stable-x86_64.json`, which `scripts/release.sh` promotes after verifying the published artifacts. Publishing one architecture does not publish the other. Requests use `cache: no-store`, a ten-second timeout, omitted credentials and no referrer. Each architecture updates independently, after validating macOS/architecture/version, all three asset names, exact public HTTPS URLs, positive byte sizes and SHA-256 metadata. No polling, browser storage or input-engine requests are involved. Obsolete responses cannot replace a newer history-restoration result.

Cross-origin browser reads require R2 CORS. `website/downloads-cors.json` is the public bucket's read-only GET/HEAD rule for the custom domain, GitHub Pages origin and the local preview origin. It is not copied into the Pages artifact. Before applying it, inspect the bucket's existing CORS rules and preserve any rules needed by other products sharing the bucket:

```sh
aws --profile caterm-r2 --endpoint-url "https://$SI_R2_ACCOUNT_ID.r2.cloudflarestorage.com" s3api get-bucket-cors --bucket pub
aws --profile caterm-r2 --endpoint-url "https://$SI_R2_ACCOUNT_ID.r2.cloudflarestorage.com" s3api put-bucket-cors --bucket pub --cors-configuration file://website/downloads-cors.json
```

Set `SI_R2_ACCOUNT_ID` to the existing account ID; credentials stay in the local AWS profile. Verify a channel GET with `Origin: https://si.caterm.com` returns the matching `Access-Control-Allow-Origin`. Ordinary HTML downloads do not need CORS; the live metadata refresh does.

Updating `website/release.json` is only necessary to refresh the initial/no-JavaScript fallback:

1. Read both public channels after successful publication; never substitute one architecture's version for another.
2. Anonymously download the listed DMG, checksum and source and verify every size and SHA-256 against the channel. Copy only `version`, `architecture` and those three `assets` into the matching snapshot entry. Exclude signing identities, credentials and Sparkle ZIP metadata.
3. Run the website checks above and inspect both locales. Commit/deploy through the existing Pages workflow. Never run a new app release just to update the website.

The website build itself remains offline. Generated Pages output contains six localized HTML files and presentation assets, without app source, release manifests or installers. Downloads remain ordinary R2 links and work without JavaScript using the saved snapshot. The app's Sparkle feed remains independent of the website's browser requests.

## GitHub Pages

`.github/workflows/pages.yml` builds and validates the site on relevant pull requests. Pushes to `main` (or a manual run from `main`) additionally publish `.build/website/` with the official Pages actions. Pull requests cannot deploy. App source and repository documents are not included in the hosted artifact.

For the first deployment, enable **Settings → Pages → Build and deployment → Source → GitHub Actions** in the repository. After merging the website changes, the workflow publishes to `https://caterm-dev.github.io/si/`. Inspect the actual workflow result before treating the site as live.

For a custom domain, verify ownership in the GitHub organization, set the domain under the repository's **Settings → Pages → Custom domain**, then configure DNS and enable **Enforce HTTPS** when the certificate is ready. No domain is hard-coded in the site. With this Actions deployment, a `CNAME` file is not required; configure the domain in repository settings. Subdomain CNAME records point to `caterm-dev.github.io`, without a repository path.

References: [Pages workflows](https://docs.github.com/en/pages/getting-started-with-github-pages/using-custom-workflows-with-github-pages), [custom domains](https://docs.github.com/en/pages/configuring-a-custom-domain-for-your-github-pages-site/managing-a-custom-domain-for-your-github-pages-site), [release links](https://docs.github.com/en/repositories/releasing-projects-on-github/linking-to-releases).

## Verification

### Homepage redesign verification — December 12, 2026

- Built all six routes and ran the link, animation and release checks. Tested both languages in headless Chromium and WebKit at widths from 320 to 1,920 pixels. Checked all three scenes by keyboard, candidate and chevron fit, reduced-motion startup, policy navigation, blocked release requests and the JavaScript-disabled pages.
- In Chromium, verified automatic playback, pause, replay, offscreen suspension and resumption. Checked both live release cards on the localized homepages and after back navigation. The browser checks did not download the installers or exercise VoiceOver.

### Candidate animation verification — December 10, 2026

- Compared the miniature with `CandidateListView`, `CandidateRowButton` and `CandidateStyle`: horizontal capsule, 28-point choice rows, blue accent selection, right chevron, aligned expanded rows, per-row numbers and the original-input source mark. The website keeps its own responsive illustration scale and fixed synthetic examples; it does not run conversion.
- Inspected the expanded English grid at the browser's default desktop width and at 320 pixels. Checked mixed input and the Return indicator at 320 pixels, then checked the Chinese grid at 320 pixels. Both narrow pages had no horizontal document overflow, and the exact original remained last. No browser console errors were observed.
- The animation harness passed compact-to-expanded timing, six/three-column numbering, two/one-column mixed layouts, manual scene selection, exact commits, pause/replay, reduced-motion startup/changes and visibility suspension. Website generation and route/link checks passed. VoiceOver and browser-level reduced-motion/no-JavaScript operation were not manually exercised. This website change does not modify app code or require an app build. The website changes remain undeployed.

### Live release verification — December 10, 2026

- Both localized pages fetched the live R2 channels in the browser and displayed Apple Silicon 0.1.35 and Intel 0.1.34 with matching resource links. Back navigation refreshed the English page successfully; no browser console errors were observed.
- The public bucket previously had no CORS rules. Applied `website/downloads-cors.json` and verified the channel response allows the website origin. Anonymously streamed all six current DMG/checksum/source files: byte sizes and SHA-256 matched the channels, and checksum contents matched their DMGs. No installer was launched.
- Website generation, route/link checks, animation checks and the synthetic release-update harness passed. The harness covers independent channels, both locales, history restoration, invalid metadata, request/JSON failures and obsolete responses. A manual VoiceOver review, mobile-layout review and browser-blocked failure scenario were not performed for this change. Website code has not been deployed by this verification.

After building, check both routes at desktop and narrow mobile widths, including the `/si/` project-path deployment shape. Confirm that the language links, page anchors, GitHub links, download status, and layout work. Verify both download cards against the current R2 channels on a fresh load and after back/forward navigation, and check the localized fallback notice with the channel requests blocked. Test pause/resume, replay, all three manual steps, keyboard access, reduced motion, and the no-JavaScript fallback. Check that animation retains the exact literal candidate at the end of the expanded grid, preserves language identities in tooltips and its accessible description, and depicts independent compositions. Check the horizontal capsule, blue selected pill, chevron, expanded grid alignment and row-local numbers at desktop and narrow widths. Check the mixed spelling fits before its candidate appears, and the identifier scene shows Return rather than Space. Check Privacy/Terms links from both footers, policy section anchors, contextual language links, and the policy-to-home download links. Verify that scrolling away or changing tabs suspends the animation.

The website does not change input-method behavior or establish host-app compatibility. See [TESTING.md](TESTING.md) for the input method's separate verification requirements.

### Local verification record — October 18, 2026

- Generated both localized pages successfully with Node.js 24.21.0; checked JavaScript syntax, translation-key parity, output file scope, and all local asset/link/anchor targets.
- Inspected rendered English and Chinese pages in the Codex in-app browser at 1280px desktop and 390px/320px mobile widths. Confirmed language navigation, static content, and no horizontal document overflow. Also verified assets and both language routes under a nested hosting path.
- Exercised manual animation steps with pointer and keyboard input. An isolated execution harness using the actual animation script verified timed Chinese/English commits, pause/resume, replay, reduced-motion startup and preference changes, and hidden/offscreen suspension. This does not substitute for a manual screen-reader review; VoiceOver and a browser session with JavaScript disabled were not exercised. The generated HTML contains the complete content and static first scene, with playback controls hidden until script initialization.
- `./scripts/test.sh` passed 38 tests; `./scripts/build.sh` completed the Debug macOS build. Both required running outside the restricted sandbox for Swift compiler/macro processes. No input source was installed or changed.
- GitHub API checks found no published releases and no configured Pages site. The deployment workflow and domain settings remain unexercised until the website changes are published. No push or remote configuration change was made during verification.

### Download verification — October 20, 2026

- Read the live arm64 channel and independently downloaded its DMG, checksum, and corresponding source anonymously. All three byte sizes and SHA-256 hashes matched the channel metadata. Nothing was mounted, installed, or launched.
- Verified both generated locales contain two identical DMG links plus checksum/source links, correct version/architecture/size, and no unavailable-release message. Isolated build checks rejected missing source assets, mismatched architecture paths, insecure URLs, and malformed checksum metadata.
- Inspected the rendered download section on desktop and in English/Chinese at 320px width; neither mobile page overflowed horizontally. A browser click/download-event test timed out and could not confirm the browser's save completion; HTTP downloads and link destinations were verified separately. No claim is made about a completed browser download or installer execution.
- `./scripts/test.sh` passed 157 tests in 21 suites; `./scripts/build.sh` completed the Debug app build. Pages deployment was not triggered during this change.

### Platform download verification — October 26, 2026

- Read both public channels anonymously and verified all six linked DMG, checksum and source files against their channel byte sizes and SHA-256 hashes. Apple Silicon currently publishes 0.1.6; Intel publishes 0.1.8. No image was mounted or installed.
- Generated both locales and checked their architecture-specific download/resource URLs, local links, anchors, version/size text and absence of a Universal option. Isolated build checks rejected missing Intel metadata, mismatched architecture identity/path, missing source, insecure URLs, invalid sizes and malformed hashes.
- Inspected both desktop download sections and both locales in 320px sandboxed iframes with scripts disabled. Resource links have architecture-specific accessible names. A manual VoiceOver review and completed browser download remain unverified; file transfers were checked separately over HTTP.
- `./scripts/test.sh` passed 258 tests in 36 suites and `./scripts/build.sh` completed the Debug app build. Both ran outside the restricted sandbox for Swift/Xcode caches and compiler processes. No commit, deployment or installation was performed.

### Website refresh verification — October 26, 2026

- Added localized Privacy and Terms routes and refreshed the landing page around on-device, offline typing. Privacy copy distinguishes typing from manual updates and ordinary website/download connection metadata; it documents separately opted-in app memory and its limits. GPLv3 remains the software license.
- Built all six pages, checked JavaScript syntax, and ran `scripts/check-website.py` and `scripts/check-website-animation.mjs`. Link/anchor/alternate checks passed for root and `/si/` hosting paths; animation fixtures passed all three manual scenes, mixed/literal commits, pause/replay, reduced motion, and visibility suspension.
- Inspected the Chinese landing page at 1280px and both landing pages plus the policy layout at 848px. All six routes were rendered in script-disabled 320px, 390px and 768px iframes with no horizontal document overflow. Checked mixed-scene selection by pointer, exact-identifier selection with Enter, policy language navigation with Enter, and policy/landing section anchors. A manual VoiceOver review and browser-level reduced-motion preference change remain unverified; motion state is covered by the isolated execution harness.
- `./scripts/test.sh` passed 258 tests in 36 suites; `./scripts/build.sh` completed the Debug build. Both required execution outside the restricted sandbox for compiler processes/caches. These are shared-worktree checks and do not establish host-app compatibility. No input method was installed, and no commit or deployment was performed.

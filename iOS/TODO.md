# iOS keyboard performance TODO

Reduce peak and steady memory in the SIKeyboard extension while keeping
typing responsive. Measure SIInput's practice keyboard separately. Both
targets map their own `base.siindex` and retain `main.silex`, `main.siids`
and `words.sigram` for validation. See the [simulator comparison](../docs/TESTING.md#ios-keyboard-memory).
Measure the base engine with neural ranking off. Model loading, retention
and any change to the ranking default are separate follow-ups.

## 1. Record the device baseline

- [ ] Run Release builds on a physical iPhone. Record device, OS, revision,
      resource versions and ranking settings. Use synthetic input and
      profiles only. Confirm the model was never loaded during startup.
- [ ] Measure keyboard presentation, engine open, first candidate display,
      and P50/P95/P99 time from each edit to visible candidates. Include
      rapid edits, a long idle period and keyboard switching.
- [ ] Record peak physical footprint during startup and first use,
      steady footprint after sustained typing, page-ins and disk reads.
      Record installed resource sizes for the app and extension separately.

## 2. Reuse the mapped Rust index

- [x] Generate and validate the index in [resource preparation](../scripts/prepare-rust-app.sh)
      for both [Xcode targets](SIInput/SIInput.xcodeproj/project.pbxproj)
      on device and simulator builds. Both scripts run on every build.
- [x] Enable `si_engine_open_indexed` for immutable iOS resources in
      [RustConversion](../shared/Core/RustConversion.swift). Keep macOS
      package fixtures unchanged. Exercise missing and incompatible indexes
      in simulator probes. Only practice may retry the editable loader.
- [x] Map incoming bigram masses by Main ID alongside the precomputed
      spelling and segmentation tables. Preserve rare entries and cold lists.
- [ ] Verify actual extension and practice processes on device. Recheck
      first-query latency and page-ins with a cold file cache.
- [ ] Compare installed size with the baseline. Evaluate a single bundled
      copy of the index if both targets can access it
      reliably without Full Access. Verify the extension after a fresh
      install and an update with the containing app closed.

## 3. Tune for the keyboard extension

- [ ] Start with demand paging. Compare it with bounded background prefetch
      of hot pages on device. Keep prefetch only if first-use latency improves
      without excessive reads or memory growth. Keep I/O off the key path.
- [x] Detach transient per-session caches and trim idle decoder caches on
      memory warnings. Test pending and selectable candidates across trimming.
- [ ] Under device pressure and repeated keyboard presentation and dismissal,
      verify that active composition, selections and settings survive.
      Measure the next keystroke and check for extension termination or restart.

## 4. Verify before release

- [ ] Run the [iOS keyboard checks](../docs/TESTING.md#ios-keyboard-checks)
      in practice and in the system keyboard. Include ambiguous bilingual
      input, literal fallback, correction, prefix commits and next-word suggestions.
- [x] Compare full candidate bytes, language, order, scores and source and
      confirmation boundaries against the original loader on 46 identical
      synthetic inputs in the simulator bridge probe.
- [ ] Alternate baseline and optimized runs on the same device. Report the
      metrics from section 1, including run-to-run variation. Investigate any
      repeatable latency regression, output mismatch or increase in peak memory
      before rollout. Keep macOS benchmark results separate.

## Learning checks

- [ ] Measure device footprint with growing synthetic Sentence Learning
      profiles, including a background update during active conversion.
      Check termination, reload, clear and independent Personal Learning
      with Full Access off. Keep practice free of learning.

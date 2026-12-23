# iOS keyboard performance TODO

Reduce peak and steady memory in the SIKeyboard extension while keeping
typing responsive. Measure SIInput's practice keyboard separately. Both
targets currently bundle `main.silex`, `main.siids` and `words.sigram` and
open the full base in memory. The mapped runtime index is still macOS-only.

## 1. Record the device baseline

- [ ] Run Release builds on a physical iPhone. Record device, OS, revision,
      resource versions and ranking settings. Repeat with Large ranking on
      and off. Use synthetic input and profiles only.
- [ ] Measure keyboard presentation, engine open, first candidate display,
      and P50/P95/P99 time from each edit to visible candidates. Include
      rapid edits, a long idle period and keyboard switching.
- [ ] Record peak physical footprint during startup and model loading,
      steady footprint after sustained typing, page-ins and disk reads.
      Record installed resource sizes for the app and extension separately.

## 2. Reuse the mapped Rust index

- [ ] Update [resource preparation](../scripts/prepare-rust-app.sh) and both
      [Xcode targets](SIInput/SIInput.xcodeproj/project.pbxproj) to generate,
      validate and package `base.siindex` for devices and simulators.
      Check that a changed dictionary, registry or gram file rebuilds it.
- [ ] Enable `si_engine_open_indexed` for immutable iOS bundle resources in
      [RustConversion](../shared/Core/RustConversion.swift). Keep package
      fixtures working. Test missing and incompatible indexes and measure
      the memory peak of the existing fallback in the extension.
- [ ] Verify both targets actually use the mapped path. Reuse the existing
      hot and cold word and N-gram sections, precomputed spelling lookups,
      segmentation tables and context counts. Keep rare entries available.
- [ ] Compare installed size with the baseline. Evaluate a single bundled
      copy of the index and Large weights if both targets can access it
      reliably without Full Access. Verify the extension after a fresh
      install and an update with the containing app closed.

## 3. Tune for the keyboard extension

- [ ] Start with demand paging. Compare it with bounded background prefetch
      of hot pages on device. Keep prefetch only if first-use latency improves
      without excessive reads or memory growth. Keep I/O off the key path.
- [ ] Profile Large model loading, repeated keyboard presentation and dismissal.
      Avoid duplicate loads and measure the cost of releasing and reloading
      weights before changing retention.
- [ ] Under memory pressure, release rebuildable caches and stop optional
      prefetch. Verify that active composition, selections and settings survive.
      Measure the next keystroke and check for extension termination or restart.

## 4. Verify before enabling by default

- [ ] Run the [iOS keyboard checks](../docs/TESTING.md#ios-keyboard-checks)
      in practice and in the system keyboard. Include ambiguous bilingual
      input, literal fallback, correction, prefix commits and next-word suggestions.
- [ ] Compare full candidate bytes, language, order, scores and source and
      confirmation boundaries against the original loader on identical traces.
- [ ] Alternate baseline and optimized runs on the same device. Report the
      metrics from section 1, including run-to-run variation. Investigate any
      repeatable latency regression, output mismatch or increase in peak memory
      before rollout. Keep macOS benchmark results separate.

## Separate learning work

Keep the extension's opt-in Personal Learning archive and learning-free
practice keyboard unchanged. If Sentence Learning or App Learning is added
later, review consent, available text, retention and deletion first. Reuse
stable Main IDs and the linked SILEX/SIGRAM formats for any future Rust
learning profiles.

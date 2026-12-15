# Small character scorer

This directory contains the FP16 Rust inference derivation of the
7,419,392-parameter small character model. The selected checkpoint is
**small-chat-unused-v3, step 11,000**, from its first 20-million-target stage.
It retains four width-256 Transformer blocks, four attention heads and a
256-token context. These files remain available for offline experiments. macOS SI packages only
Large for the default-on AI ranking option; Small is not an app resource.
[Runtime policy](../../docs/ranking-architecture.md#local-model-ranking)

| File | Contents |
| --- | --- |
| model.json | Architecture, frozen tokenizer characters, tensor shapes and checkpoint identity |
| weights.f16 | 14,838,784 bytes of little-endian FP16 weights |
| manifest.json | Selected checkpoint, full training lineage, evaluation identity and file checksums |
| NOTICE.md, source-lock.json, licenses/, metadata/ | Current and inherited training-source notices, pins and attribution |

## Selected checkpoint

The selected file is
llm/reranker_small/runs/small-chat-unused-v3/snapshots/stage-1-20001617-tokens/best.pt,
identified by SHA-256
67e15a25db10a8c7ad8f972bb60813a35651fe0dd3616dc6ab594ba07422f937.
It has seen 19,882,752 target tokens in this continuation; the stage stopped
at 20,001,617. The live run subsequently continued, so its mutable best.pt
must not be used to recreate this selected bundle.

The checkpoint inherits chat-v2 at step 7,810, which inherits the original
v1 checkpoint at step 30,000. The tokenizer is shared throughout. Source
notices for both ancestors are retained under metadata/lineage/; root
notices describe the current continuation. The copied documents retain
their own terms, including unresolved source declarations and ShareAlike
conditions. No blanket model-weight license is assigned.

## Validation and regeneration

On the reviewed frozen candidate suites, the selected export placed
370/531 context-free references and 314/458 contextual references first.
Both contextual references were first in 87/229 contrast pairs. These are
synthetic supplied-candidate measurements, not end-to-end input-method
accuracy, representative typing coverage or host latency.

The source checkpoint can reproduce the original FP32 inference files in a fresh temporary directory:

```sh
llm/.venv/bin/python -m llm.export_rust reranker \
  --checkpoint llm/reranker_small/runs/small-chat-unused-v3/snapshots/stage-1-20001617-tokens/best.pt \
  --output .build/reranker-stage-1-fp32
```

To reproduce the complete FP16 resource derivation, start from the verified
FP32 resource bundle at Git revision
`2038c09702256d4d35e1d2558da52b2fb8185df1`, including its manifest and notices:

```sh
mkdir -p .build/reranker-fp32-source
git archive 2038c09702256d4d35e1d2558da52b2fb8185df1 Data/RerankerSmall | \
  tar -x -C .build/reranker-fp32-source
python3 scripts/convert-reranker-fp16.py \
  .build/reranker-fp32-source/Data/RerankerSmall \
  .build/reranker-stage-1-fp16
```

The conversion uses IEEE-754 round-to-nearest ties-to-even, rejects nonfinite or
out-of-range weights and writes a new directory atomically. It preserves the
checkpoint, tokenizer, tensor layout, dataset identity and attribution. It
records source weight/model/manifest hashes and keeps original validation under
`source_precision_validation`; historical FP32 scores are not relabeled as FP16
results. `--compute-precision fp32` creates an optional storage-rounding-only
control using the same half weights. No training or model selection is performed.

Keep the selected checkpoint identity, three-stage lineage and verified
per-stage attribution together when preparing a replacement resource manifest.
The resource manifest hashes every packaged file except itself.

The app packaging script does not copy this directory and removes stale
SI.app/Contents/Resources/SIEngine/RerankerSmall/ resources on incremental builds.
Use the standalone tools below for Small experiments.

## Integration checks

The source FP32 export reproduced the selected checkpoint's complete fixed-pool
ranking report exactly. Resource-manifest verification and seven Rust/PyTorch
absolute-scoring parity cases passed for that source replacement. Those are
historical FP32 measurements, not FP16 or current conditional-policy validation.

The December 1, 2026 FP16 comparison used the unchanged current 543
context-free cases, 442 contextual cases and 442 context-ablated controls.
All 1,427 supplied-pool first choices and complete orders matched the FP32
baseline. Maximum absolute returned-score changes were 0.008741 for context-free
cases, 0.005375 with context and 0.003642 for ablated controls. Current-suite
Top-1 remained 384/543 context-free and 306/442 contextual; these are separate
from the historical source-export counts above.

With production correction enabled, 1,002 full native conversions (those 985
queries plus 17 window regressions) retained every first choice and candidate
set. Six full lists swapped lower choices, beginning at positions 8/9 or later.
Across all 1,002 native window lists, only `ctx-011-b` changed: positions 9/10
swapped `隸` and `逮`; the first candidate remained `带`. App adjustments changed
by at most 0.009543 bits on the 985 supplied pools. No ranking/search parameters,
queries, references or candidate pools were changed. This does not establish
ranking equivalence for arbitrary future input or host compatibility.

A model-only Release counting-allocator probe measured Small's live allocations
at 14.51 MiB requested / 14.52 MiB including malloc rounding, versus
28.63 / 28.65 MiB for the original FP32 bundle. Engine/UI memory and native
Accelerate workspace are excluded. See [precision checks](../../docs/TESTING.md#offline-corpus-and-ranking-checks).

Production Local model ranking now uses whole-candidate conditional sequence
log probabilities, pool-relative clipping at eight bits
and a default weight of 0.8. Empty context compares summed BOS log probabilities
without output-length normalization, relative to the highest pool score,
with the same eight-bit clipping before weighting.
After successful scoring, ordinary whole candidates outside the pool receive
its lowest adjustment; identical scored text reuses the actual value. Completions
and corrections use that fallback without additional inference. Prefixes,
literals, personal phrases and verbatim paths remain exempt.
The unconditional baseline has a bounded in-memory exact-string LRU.
See the [runtime policy](../../docs/ranking-architecture.md#local-model-ranking)
and [integration checks](../../docs/TESTING.md#local-model-ranking-in-a-host).

The former absolute-score regression for `原始拼写` versus `元是拼写`
recorded a 2.350-bit mean-model gap for this checkpoint versus v1's 2.582 bits.
That difference belonged to the old 0.8-weight absolute-score policy. It is
not a model-weight fix or evidence for the conditional-probability policy; current
tests verify conditional probabilities, BOS sequence-score differences and bounded
penalties, including rare candidates whose lift would invert their probability order.
Native host behavior remains unverified for the new runtime policy.

Build the standalone scorer and submit a synthetic candidate pool:

```sh
cargo build --release --locked -p si-neural
printf '%s\n' '{"context":"今天下午，","candidates":["开会","开慧"]}' |
  target/release/si-neural rank Data/RerankerSmall
```

See the [model guide](../../llm/reranker_small/README.md) for training and
the [conversion evaluation guide](../../eval/README.md) for fixed-pool scoring.

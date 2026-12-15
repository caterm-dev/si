# Selected Large ranking model

The packaged 15.6M model is the score-retention top-two-layer checkpoint at step 60. It retains the seven-block, width-384 architecture, tokenizer, FP16 precision and current statistical fusion. This is the only model packaged by the application; AI ranking defaults on.

The final native FP16 diagnostic repairs the seen `zhenjitiaoshi` example: `真机调试` leads its strongest model competitor by 0.525402 bits. The 985 historical supplied pools retain their original per-case correctness (764 first-choice hits). New authored test accuracy remains 44/48 after native conversion. Across 428 old preservation pools, two raw and two fused first choices change; mean relative-score drift is 0.043910 bits. These are limited offline measurements, not representative quality or live host verification.

The experiment originally selected the full-parameter arm from validation. This alternate arm was explicitly promoted by the user after reviewing its final diagnostic; those test metrics are retrospective and were not blind promotion evidence.

Recreate the inference bundle from the preserved local experiment in a fresh directory:

```sh
llm/.venv/bin/python llm/reranker_large/scripts/package_retention_fp16.py \
  .build/reranker-retention-20261210-v2 /tmp/SI-RerankerLarge
```

The packager verifies checkpoint/data identities, inherited attribution, frozen parameter values and the exact FP16 bytes used for the diagnostic. Generated training pools and checkpoints remain local and ignored. The parent manifest and notices are retained under `metadata/lineage/weight-edit-v1/`.

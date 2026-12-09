# SI large character reranker

15,592,320 parameters. The selected score-retention checkpoint updates only Transformer blocks 5 and 6 (zero-based), at step 60 of the December 10, 2026 experiment. Other parameter values, the tokenizer and inference policy are unchanged. Its initialization is the previous FP16 weight edit: 25% continued step 19,167 plus 75% replay step 100, with final LayerNorm scaled by 1.2.

The app stores IEEE binary16 weights and uses FP16 matrix operands with FP32 outputs on Apple Silicon. See source-lock.json, metadata/ and notices/ for inherited corpus provenance, local inventory identities and Qwen2.5-0.5B Base teacher terms. The new examples are agent-authored synthetic intentions; source-specific terms continue to apply. No blanket model-weight license is assigned.

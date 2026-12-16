# SI Input Quality Benchmark

2,050 authored queries · si-input-quality-v1 · CPU unspecified · macOS 27.0.1 arm64

Current engine `311bd4cc40d2f0ca46d3635c74e753a8053ab6d9`

Empty profile, statistical ranking, full search. Only typo probes enable correction.
Latency covers a warm in-process composition through shortlisting. Host rendering is excluded.

| Metric | Baseline | Current | Change |
|---|---:|---:|---:|
| Engine recall | — | 87.22% | — |
| Window Top-1 | — | 44.34% | — |
| Window Top-5 | — | 71.61% | — |
| First page | — | 72.39% | — |
| One selection | — | 74.29% | — |
| Window MRR | — | 0.558 | — |
| Completed | — | 97.46% | — |
| Selections per success | — | 1.680 | — |
| P50 ms | — | 17.876 | — |
| P95 ms | — | 31.113 | — |
| P99 ms | — | 36.418 | — |

## Overlapping scenarios and source suites

| Slice | N | Baseline Top-1 | Top-1 | Top-5 | Recall | One selection | Completed |
|---|---:|---:|---:|---:|---:|---:|---:|
| Chat | 110 | — | 64.55% | 81.82% | 91.82% | 81.82% | 89.09% |
| Work | 106 | — | 50.00% | 81.13% | 95.28% | 83.02% | 87.74% |
| Programming | 34 | — | 47.06% | 76.47% | 97.06% | 76.47% | 79.41% |
| Mixed | 120 | — | 45.83% | 73.33% | 88.33% | 73.33% | 77.50% |
| Long (30+ letters) | 738 | — | 44.31% | 65.45% | 81.71% | 65.45% | 98.24% |
| Initials | 5 | — | 40.00% | 60.00% | 60.00% | 60.00% | 60.00% |
| Typos (correction on) | 5 | — | 40.00% | 40.00% | 40.00% | 40.00% | 40.00% |
| Rare words and names | 5 | — | 40.00% | 60.00% | 100.00% | 80.00% | 100.00% |
| English / Pinyin | 18 | — | 22.22% | 72.22% | 100.00% | 100.00% | 100.00% |
| recall/test | 1020 | — | 43.73% | 65.78% | 82.75% | 65.78% | 95.39% |
| ranking/context-free | 543 | — | 50.46% | 69.98% | 85.82% | 69.98% | 100.00% |
| ranking/context | 442 | — | 38.24% | 87.10% | 99.55% | 98.42% | 100.00% |
| regression/window-ranking | 17 | — | 35.29% | 76.47% | 100.00% | 100.00% | 100.00% |
| hard-case/case | 3 | — | 66.67% | 100.00% | 100.00% | 100.00% | 100.00% |
| quality/supplement | 25 | — | 48.00% | 64.00% | 72.00% | 68.00% | 80.00% |

## Reported sentence

- `zhaojichujuzi` → 找几处句子, engine rank miss, window rank miss, selections 3
- `zhao'ji'chu'ju'zi` → 找几处句子, engine rank miss, window rank miss, selections 3

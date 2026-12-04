#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
ac_work="$(mktemp -d "${TMPDIR:-/tmp}/si-acceptability.XXXXXX")"
trap 'rm -rf "$ac_work"' EXIT
"$ac_python" -m llm.acceptability.cli prepare --input "$ac_root/fixtures/synthetic.jsonl" \
    --provenance "$ac_root/fixtures/provenance.json" --config "$ac_root/configs/smoke.json" --output "$ac_work/data"
"$ac_python" -m llm.acceptability.cli train --data "$ac_work/data" --run "$ac_work/run" \
    --config "$ac_root/configs/smoke.json" --device cpu
"$ac_python" -m llm.acceptability.cli evaluate --data "$ac_work/data" --checkpoint "$ac_work/run/best.pt" --split validation
"$ac_python" -m llm.acceptability.cli export --checkpoint "$ac_work/run/best.pt" --output "$ac_work/export"
"$ac_python" -m llm.acceptability.cli infer --checkpoint "$ac_work/export" --text '修复 API 超时'
printf '%s\n' 'Synthetic CPU workflow completed; this is not a trained production model or a quality benchmark.'

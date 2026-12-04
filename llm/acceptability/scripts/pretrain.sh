#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
exec "$ac_python" -m llm.acceptability.pretrain \
    --data "$ac_root/data/prepared/bulk-v1" \
    --run "$ac_root/runs/pretrain-v1" --config "$ac_root/configs/pretrain-v1.json" \
    --device auto "$@"

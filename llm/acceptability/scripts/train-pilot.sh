#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
ac_device=auto
ac_run="$ac_root/runs/pilot-v1"
ac_resume=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            printf '%s\n' 'Usage: train-pilot.sh [--device auto|cpu|mps] [--run PATH] [--resume]' \
                'Train the 6.9M classifier on the prepared pilot-v1 data for 300 steps.' \
                'Validate/save every 10 steps; best.pt uses validation loss only.' \
                'auto selects MPS when available, otherwise CPU. No data preparation, installation or deployment.'
            exit 0 ;;
        --resume) ac_resume=true; shift ;;
        --device|--run)
            if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then printf 'Missing value for %s\n' "$1" >&2; exit 2; fi
            case "$1" in
                --device) ac_device="$2" ;;
                --run) ac_run="$2" ;;
            esac
            shift 2 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
case "$ac_device" in auto|cpu|mps) ;; *) printf '%s\n' 'Device must be auto, cpu or mps' >&2; exit 2 ;; esac
ac_arguments=(train --data "$ac_root/data/prepared/pilot-v1/model-data"
    --config "$ac_root/configs/pilot-v1.json" --run "$ac_run" --device "$ac_device")
if [[ "$ac_resume" == true ]]; then ac_arguments+=(--resume); fi
exec "$ac_python" -m llm.acceptability.cli "${ac_arguments[@]}"

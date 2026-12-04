#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
ac_device=auto
ac_run="$ac_root/runs/finetune-v1"
ac_config="$ac_root/configs/finetune-v1.json"
ac_encoder="$ac_root/runs/pretrain-v1/best.pt"
ac_resume=false
ac_encoder_given=false
ac_stop_after=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            printf '%s\n' 'Usage: finetune.sh [--device auto|cpu|mps] [--run PATH] [--config PATH] [--encoder PATH] [--resume] [--stop-after N]' \
                'Fine-tune a fresh sentence head and the edit-pretrained encoder on bulk-v1/weak-model-data.' \
                'Default encoder: runs/pretrain-v1/best.pt. Default output: runs/finetune-v1.' \
                'Resume restores the saved sentence-training state and does not reload the pretraining weights.'
            exit 0 ;;
        --resume) ac_resume=true; shift ;;
        --device|--run|--config|--encoder|--stop-after)
            if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then printf 'Missing value for %s\n' "$1" >&2; exit 2; fi
            case "$1" in
                --device) ac_device="$2" ;;
                --run) ac_run="$2" ;;
                --config) ac_config="$2" ;;
                --encoder) ac_encoder="$2"; ac_encoder_given=true ;;
                --stop-after) ac_stop_after="$2" ;;
            esac
            shift 2 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
case "$ac_device" in auto|cpu|mps) ;; *) printf '%s\n' 'Device must be auto, cpu or mps' >&2; exit 2 ;; esac
if [[ "$ac_resume" == true && "$ac_encoder_given" == true ]]; then
    printf '%s\n' 'Choose --resume or --encoder for a new run, not both' >&2; exit 2
fi
ac_arguments=(train --data "$ac_root/data/prepared/bulk-v1/weak-model-data"
    --run "$ac_run" --config "$ac_config" --device "$ac_device")
if [[ "$ac_resume" == true ]]; then ac_arguments+=(--resume)
else ac_arguments+=(--pretrained-encoder "$ac_encoder"); fi
if [[ -n "$ac_stop_after" ]]; then ac_arguments+=(--stop-after "$ac_stop_after"); fi
exec "$ac_python" -m llm.acceptability.cli "${ac_arguments[@]}"

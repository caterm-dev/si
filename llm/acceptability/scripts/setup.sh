#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
ac_bootstrap="${SI_ACCEPTABILITY_BOOTSTRAP_PYTHON:-python3.12}"
ac_venv="$ac_repo/llm/.venv"
ac_options=(--no-input)
while [[ $# -gt 0 ]]; do
    case "$1" in
        -h|--help)
            printf '%s\n' 'Usage: setup.sh [--python PATH] [--venv PATH] [--offline] [--find-links PATH]' \
                'Verify or install existing shared PyTorch/NumPy pins. No corpus/model downloads or training.'
            exit 0 ;;
        --offline) ac_options+=(--no-index); shift ;;
        --python|--venv|--find-links)
            if [[ $# -lt 2 || -z "$2" || "$2" == --* ]]; then printf 'Missing value for %s\n' "$1" >&2; exit 2; fi
            case "$1" in
                --python) ac_bootstrap="$2" ;;
                --venv) ac_venv="$2" ;;
                --find-links) ac_options+=(--find-links "$2") ;;
            esac
            shift 2 ;;
        *) printf 'Unknown option: %s\n' "$1" >&2; exit 2 ;;
    esac
done
case "$ac_venv" in /*) ;; *) ac_venv="$ac_repo/$ac_venv" ;; esac
if [[ -e "$ac_venv" && ! -f "$ac_venv/pyvenv.cfg" ]]; then printf '%s\n' 'Refusing a non-venv directory' >&2; exit 2; fi
if [[ ! -e "$ac_venv" ]]; then
    "$ac_bootstrap" -c 'import sys; assert sys.version_info[:2] == (3, 12), "Python 3.12 required"'
    "$ac_bootstrap" -m venv "$ac_venv"
fi
ac_python="$ac_venv/bin/python"
"$ac_python" -c 'import sys; assert sys.version_info[:2] == (3, 12), "Python 3.12 required"'
if ! "$ac_python" -c 'from importlib.metadata import version; assert version("torch") == "2.6.0" and version("numpy") == "2.2.6"' 2>/dev/null; then
    "$ac_python" -m pip --disable-pip-version-check --no-cache-dir install "${ac_options[@]}" -r "$ac_root/requirements.txt"
fi
"$ac_python" -m pip --disable-pip-version-check --no-cache-dir check
"$ac_python" -c 'import torch; print({"torch": torch.__version__, "mps_available": torch.backends.mps.is_available()})'

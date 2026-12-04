#!/bin/bash
set -euo pipefail
ac_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ac_repo="$(cd "$ac_root/../.." && pwd)"
ac_python="${SI_ACCEPTABILITY_PYTHON:-$ac_repo/llm/.venv/bin/python}"
cd "$ac_repo"

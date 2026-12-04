#!/bin/bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/common.sh"
exec "$ac_python" -m unittest discover -s llm/acceptability/tests -v "$@"

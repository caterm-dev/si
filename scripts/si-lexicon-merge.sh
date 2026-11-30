#!/bin/bash
set -euo pipefail

if (($# > 1)) || { (($# == 1)) && [[ "$1" != "--overwrite-weight" ]]; }; then
    printf 'Usage: %s [--overwrite-weight]\n' "$0" >&2
    exit 2
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

exec cargo run --release --locked --offline -p si-cli -- lexicon merge "$@" \
    "$repo_root/Data/Engine/main.silex" \
    0 "$repo_root/Data/Chinese" \
    1 "$repo_root/Data/English"

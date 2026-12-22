#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$PWD/.build/quality"
if [[ "${1:-}" == --watch ]]; then
    shift
    if (( $# != 0 )); then
        echo "Use --watch alone to compare against the repository baseline." >&2
        exit 2
    fi
    # Only watch engine inputs. Changes during a replay trigger another pass.
    mkdir -p "$work"
    marker="$work/watch-started"
    sources=(crates Cargo.toml Cargo.lock shared/Bridge shared/Core mac/SI/InputMethod/CandidateSelection.swift
             Data/Engine/main.silex Data/Engine/words.sigram Tools/SIInputQuality scripts/input_quality.py)
    while true; do
        touch "$marker"
        bash scripts/input-quality.sh || echo "Replay failed. Waiting for another edit." >&2
        echo "Watching SI sources and snapshots. Press Control-C to stop."
        until [[ -n "$(find "${sources[@]}" -newer "$marker" -print -quit)" ]]; do sleep 3; done
        sleep 2
    done
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SI_ENGINE_RESOURCE_DIRECTORY="$work/lib/SIEngine"
bash scripts/prepare-rust-app.sh "$work/lib" "$SI_ENGINE_RESOURCE_DIRECTORY"
# Compile the shared core with test access to the session's preceding-text hook.
flags=(-swift-version 6 -O -whole-module-optimization -D SWIFT_PACKAGE -I shared/Bridge/include)
swiftc "${flags[@]}" -module-name SICore -enable-testing -emit-module \
    -emit-module-path "$work/SICore.swiftmodule" -emit-object shared/Core/*.swift -o "$work/SICore.o"
swiftc "${flags[@]}" -I "$work" -L "$work/lib" "$work/SICore.o" \
    mac/SI/InputMethod/CandidateSelection.swift Tools/SIInputQuality/*.swift -o "$work/replay"
python3 scripts/input_quality.py "$@"

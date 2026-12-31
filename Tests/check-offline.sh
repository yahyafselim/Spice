#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/module-cache
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != Sources/Spice.swift ]]; then sources+=("$source"); fi
done
for name in OfflineChecks InferenceChecks; do
    xcrun swiftc -parse-as-library -module-cache-path build/module-cache \
        "${sources[@]}" "Tests/$name.swift" -o "build/$name"
    "build/$name" "$@"
done

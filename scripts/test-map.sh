#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-build/tests/map}"
mkdir -p "$out"
resources="${2:-$out}"
# Pass an app's Contents/Resources as the second argument to check its actual
# catalog and shaders. In either case the journal fits inside a scratch folder.
if [[ -z ${2:-} ]]; then
    xcrun -sdk macosx metal -mmacosx-version-min=14.0 -c Sources/Mirror.metal -o "$out/Mirror.air"
    xcrun -sdk macosx metallib "$out/Mirror.air" -o "$out/Mirror.metallib"
    cp Resources/{mesh.bin,parts.json,Focus.tsv,Inhabit.tsv} "$out/"
fi
sources=()
for file in Sources/*.swift; do
    [[ "$file" == Sources/main.swift || "$file" == Sources/Interface.swift ]] || sources+=("$file")
done
xcrun swiftc -j 4 -swift-version 5 -target arm64-apple-macosx14.0 -D MIRROR_MAP_TEST \
    "${sources[@]}" Tests/MapInteraction.swift -o "$out/map-interaction"
"$out/map-interaction" "$resources"

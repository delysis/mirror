#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
fixtures="${1:-build/tests/fixtures}"
out="${2:-build/tests}"
mkdir -p "$out"
xcrun -sdk macosx metal -mmacosx-version-min=14.0 -c Sources/Mirror.metal -o "$out/Mirror.air"
xcrun -sdk macosx metallib "$out/Mirror.air" -o "$out/Mirror.metallib"
cp Resources/{mesh.bin,parts.json} "$out/"
swiftc -O -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Landmark,Body,Registration,Camera,SurfaceDetection,PersonalFit,Scan,Extremities,Spine,Spatial,Motion,Girdle,Cranium,Chain,Spectral,TurnTracker,Excursion,Score,Reader,Practice,Radiance,Renderer,Session}.swift Tests/{Articulation,PracticeChecks,RenderChecks}.swift -o "$out/check"
"$out/check" "$out" "$fixtures" "$out"

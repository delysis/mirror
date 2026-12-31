#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
fixtures="${1:-build/tests/fixtures}"
out="${2:-build/tests}"
if [[ ! -f "$out/Mirror.metallib" || Sources/Mirror.metal -nt "$out/Mirror.metallib" ||
      ! -f "$out/mesh.bin" || Resources/mesh.bin -nt "$out/mesh.bin" ||
      ! -f "$out/parts.json" || Resources/parts.json -nt "$out/parts.json" ]]; then
    ./scripts/test-render.sh "$fixtures" "$out"
fi
cp Resources/{Focus,Inhabit}.tsv "$out/"
swiftc -j 4 -swift-version 5 -target arm64-apple-macosx14.0 -D MIRROR_LAYOUT_TEST Sources/{Landmark,Body,PairedHead,Registration,Camera,SurfaceDetection,PersonalFit,Scan,Extremities,Spine,Spatial,Motion,Girdle,Cranium,Chain,Spectral,TurnTracker,Excursion,Score,Reader,Practice,Radiance,Renderer,Stability,HipContour,PelvicRock,Standing,SensorFrame,SensorLink,SensorImage,SensorRig,SensorRoom,PairedPose,SharedBody,SharedLimbs,TurnScan,SweepGuide,VideoPulse,HeartSensor,Pulse,Session,Inhabitation,Study,StudyMap,StructurePractice,MapRenderer,BodyMap,Interface}.swift Tests/{StudyChecks,StructurePracticeChecks,MapRendererChecks,LayoutChecks}.swift -o "$out/layout"
"$out/layout" "$out" "$fixtures"

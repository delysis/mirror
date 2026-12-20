#!/bin/bash
set -euo pipefail
export NSUnbufferedIO=YES
cd "$(dirname "$0")/.."
out=build/tests
mkdir -p "$out"
./scripts/test-voice.sh
swiftc -O -swift-version 5 Sources/{Landmark,Registration}.swift Tests/RegistrationChecks.swift -o "$out/registration"
"$out/registration" full=Tests/Poses/standing.json full=Tests/Poses/mid.json full=Tests/Poses/lunge.json \
  partial=Tests/Poses/laptop.json partial=Tests/Poses/laptop720b.json partial=Tests/Poses/portrait.json \
  hidden=Tests/Poses/blank.json hidden=Tests/Poses/two.json
python3 Tests/CameraChecks.py
swiftc -O -swift-version 5 Sources/{Landmark,Registration,SurfaceDetection,Spatial}.swift "$out/main.swift" -o "$out/camera"
"$out/camera"
swiftc -swift-version 5 Sources/SurfaceDetection.swift Tests/JawSynthetic.swift -o "$out/jaw"
"$out/jaw"
suites=(FitChecks ScanChecks ExtremityChecks TurnDirection SpatialChecks HoldChecks CraniumChecks ChainChecks DistanceChecks DistalChecks GirdleChecks RockChecks ContourChecks StabilityChecks RestShapeChecks)
core=(Sources/{Camera,SurfaceDetection,Landmark,Registration,Body,PairedHead,PersonalFit,Scan,Extremities,Spine,Spatial,Motion,Girdle,Cranium,Chain,Spectral,TurnTracker,Stability,HipContour,PelvicRock}.swift)
for suite in "${suites[@]}"; do
  swiftc -swift-version 5 "${core[@]}" "Tests/$suite.swift" -o "$out/$suite"
done
if [ "${1:-}" != --render ]; then
  for suite in "${suites[@]}"; do "$out/$suite"; done
  exit 0
fi
fixtures="$out/fixtures"
mkdir -p "$fixtures"
for f in male_full_height_hands.jpg pose.jpg portrait.jpg; do
  if [ ! -f "$fixtures/$f" ]; then
    curl -fLsS --retry 2 "https://storage.googleapis.com/mediapipe-assets/$f" -o "$fixtures/$f"
  fi
done
(
  cd "$fixtures"
  echo '8a7fe5be8b90d6078b09913ca28f7e5d342f8d3cde856ab4e3327d2970b887f8  male_full_height_hands.jpg' | shasum -a 256 -c -
  echo 'a6f11efaa834706db23f275b6115058fa87fc7f14362681e6abe14e82749de3e  portrait.jpg' | shasum -a 256 -c -
  echo 'c8a830ed683c0276d713dd5aeda28f415f10cd6291972084a40d0d8b934ed62b  pose.jpg' | shasum -a 256 -c -
)
swift Tests/PrepareFixtures.swift "$fixtures"
for suite in "${suites[@]}"; do "$out/$suite" "$fixtures"; done
./scripts/test-render.sh "$fixtures" "$out"
./scripts/test-layout.sh "$fixtures" "$out"

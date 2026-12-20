#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
fixtures="${1:-build/tests/fixtures}"
out="${2:-build/tests}"
mkdir -p "$out"
xcrun -sdk macosx metal -mmacosx-version-min=14.0 -c Sources/Mirror.metal -o "$out/Mirror.air"
xcrun -sdk macosx metallib "$out/Mirror.air" -o "$out/Mirror.metallib"
cp Resources/{mesh.bin,parts.json,Focus.tsv} "$out/"
swiftc -O -j 5 -D MIRROR_COMBINED -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Landmark,Body,PairedHead,Registration,Camera,SurfaceDetection,PersonalFit,Scan,Extremities,Spine,Spatial,Motion,Girdle,Cranium,Chain,Spectral,TurnTracker,Excursion,Score,Reader,Practice,Radiance,Renderer,Stability,HipContour,PelvicRock,Standing,SensorFrame,SensorLink,SensorImage,SensorRig,SensorRoom,PairedPose,SharedBody,SharedLimbs,TurnScan,SweepGuide,VideoPulse,HeartSensor,Pulse,Session}.swift Tests/{HeartSensorChecks,VideoPulseChecks,Articulation,PracticeChecks,ScanChecks,ExpressionChecks,CropContinuityChecks,TurnScanChecks,SweepSessionChecks,SideGuideChecks,MacRockChecks,MacLevelChecks,PairedCloseChecks,ArmSweepChecks,HingeChecks,ObliqueBendChecks,PairedBendChecks,AxisPerspectiveChecks,SweepReferenceChecks,LegContinuityChecks,LegOcclusionChecks,CrossedArmChecks,OpticsChecks,PerspectiveChecks,ProfileStabilityChecks,HathaChecks,HathaDevices,HathaVisibility,HathaGeometry,HathaSupport,HathaMetrics,HathaReplay,WristChallenge,AnkleChallenge,HathaMatrix,SensorRigChecks,SensorImageChecks,SensorSessionChecks,PairedChecks,BrainChecks,PairedHeadChecks,RearTurnChecks,AxisContinuityChecks,HeadingRecoveryChecks,LimbMotionChecks,ReachChecks,PairedReachChecks,ForwardReachChecks,CrowdPairChecks,CrowdPlacementChecks,CrowdLensChecks,CrowdJointChecks,RenderChecks}.swift -o "$out/check"
if [[ "${MIRROR_BUILD_ONLY:-0}" != 1 ]]; then
    "$out/check" "$out" "$fixtures" "$out"
fi

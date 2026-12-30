#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build="${1:-build}"
app="$build/Transparency Mirror 21.app"
bin="$app/Contents/MacOS"
res="$app/Contents/Resources"
mkdir -p "$bin" "$res"
cp Info.plist "$app/Contents/"
cp Resources/{Mirror.icns,mesh.bin,parts.json,Focus.tsv,Inhabit.tsv,Anatomy.txt,Voice.txt} "$res/"
voice=$(mktemp -d "$build/voice.XXXXXXXX")
trap 'rm -rf "$voice"' EXIT
./scripts/voice.sh "${MIRROR_VOICE_DIR:-Resources/Alba}" "$voice"
build/VoicePack --sweep "${MIRROR_SWEEP_DIR:-Resources/Sweep}" "$voice"
mkdir -p "$res/Narration"
rsync -a --delete "$voice/" "$res/Narration/"
chmod 755 "$res/Narration"
xcrun -sdk macosx metal -mmacosx-version-min=14.0 -c Sources/Mirror.metal -o "$build/Mirror.air"
xcrun -sdk macosx metallib "$build/Mirror.air" -o "$res/Mirror.metallib"
xcrun swiftc -O -j 6 -swift-version 5 -target arm64-apple-macosx14.0 Sources/*.swift -o "$bin/TransparencyMirror"
codesign --force --sign - --options runtime --entitlements Camera.entitlements "$app"
codesign --verify --strict --deep "$app"
printf '%s\n' "$app"

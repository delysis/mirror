#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
pack="${MIRROR_VOICE_DIR:-Resources/Alba}"
./scripts/voice.sh "$pack"
build/VoicePack --sweep "${MIRROR_SWEEP_DIR:-Resources/Sweep}"
if [[ ${1:-} == --playback ]]; then
    xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Score,Reader}.swift Tests/ReaderChecks.swift -o build/ReaderChecks
    build/ReaderChecks "$pack"
fi

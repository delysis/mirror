#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -swift-version 5 -target arm64-apple-macosx14.0 Sources/{Score,Reader,SweepGuide}.swift scripts/VoicePack.swift -o build/VoicePack
exec build/VoicePack "$@"

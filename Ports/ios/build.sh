#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root=$(cd "${MIRROR_ROOT:-../..}" && pwd)
out="$PWD/build"
mkdir -p "$out"
stage=$(mktemp -d "$out/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Sources"
for f in "$root"/Sources/*.swift; do
    case $f in */main.swift|*/Interface.swift) continue ;; esac
    cp "$f" "$stage/Sources/"
done
# Keep the Mac source tree intact. Fail explicitly if a platform hook moves.
patch -d "$stage" -s -p1 -F 0 -f <Apple.patch
if [[ ${1:-all} == test ]]; then
    TMPDIR="$stage" xcrun swiftc -swift-version 5 -Onone -j "${JOBS:-2}" -target arm64-apple-macosx14.0 \
        "$stage"/Sources/*.swift AtlasTest.swift -o "$stage/AtlasTest"
    "$stage/AtlasTest"
    exit 0
fi
xcrun swiftc -swift-version 5 "$root"/Sources/{Score,Reader,SweepGuide}.swift \
    "$root"/scripts/VoicePack.swift -o "$stage/VoicePack"
"$stage/VoicePack" "$root/Resources/Alba" "$stage/Narration"
(cd "$root" && "$stage/VoicePack" --sweep Resources/Sweep "$stage/Narration")

build() {
    local sdk="$1" target platform minimum product top
    case "$sdk" in
        iphoneos)
            target=arm64-apple-ios17.0
            platform=iPhoneOS
            minimum=-mios-version-min=17.0
            product=Mirror-iOS-unsigned.ipa
            top=Payload ;;
        iphonesimulator)
            target=arm64-apple-ios17.0-simulator
            platform=iPhoneSimulator
            minimum=-mios-simulator-version-min=17.0
            product=Mirror-iOS-Simulator.zip
            top=Mirror.app ;;
        *) echo "Invalid SDK $sdk" >&2; exit 2 ;;
    esac
    local dest="$stage/$sdk"
    [[ $sdk == iphoneos ]] && dest="$dest/Payload"
    local app="$dest/Mirror.app"
    mkdir -p "$app"
    echo "Building $target"
    xcrun -sdk "$sdk" metal "$minimum" -c "$root/Sources/Mirror.metal" -o "$stage/$sdk.air"
    xcrun -sdk "$sdk" metallib "$stage/$sdk.air" -o "$app/Mirror.metallib"
    xcrun actool --compile "$app" --platform "$sdk" --minimum-deployment-target 17.0 \
        --target-device iphone --target-device ipad --app-icon AppIcon \
        --output-partial-info-plist "$stage/icons.plist" \
        "$root/Companion/Assets.xcassets" "$PWD/Colors.xcassets"
    cp Info.plist "$app/Info.plist"
    /usr/libexec/PlistBuddy -c "Merge '$stage/icons.plist'" "$app/Info.plist"
    for key in CFBundleShortVersionString CFBundleVersion; do
        plutil -insert "$key" -string "$(plutil -extract "$key" raw "$root/Info.plist")" "$app/Info.plist"
    done
    plutil -insert CFBundleSupportedPlatforms -json "[\"$platform\"]" "$app/Info.plist"
    plutil -insert DTPlatformName -string "$sdk" "$app/Info.plist"
    plutil -insert DTSDKName -string "$sdk$(xcrun --sdk "$sdk" --show-sdk-version)" "$app/Info.plist"
    plutil -convert binary1 "$app/Info.plist"
    cp -c "$root"/Resources/{Anatomy.txt,Voice.txt,mesh.bin,parts.json,Focus.tsv,Inhabit.tsv} "$app/"
    cp -cR "$stage/Narration" "$app/"
    TMPDIR="$stage" xcrun -sdk "$sdk" swiftc -emit-executable -swift-version 5 -O -j "${JOBS:-3}" -module-name MirrorMobile \
        -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" -target "$target" \
        "$stage"/Sources/*.swift MirrorIOS.swift -o "$app/TransparencyMirror"
    codesign --force --sign - "$app"
    codesign --verify --deep --strict "$app"
    (cd "$stage/$sdk" && /usr/bin/zip -q -X -r "$stage/$product" "$top")
    python3 verify.py "$stage/$product" "$root"
    mv -f "$stage/$product" "$out/$product"
    echo "$out/$product"
}

case "${1:-all}" in
    project) python3 project.py "$root" "$stage" ;;
    all) build iphoneos; build iphonesimulator ;;
    device) build iphoneos ;;
    simulator) build iphonesimulator ;;
    *) echo "Usage: build.sh [device|simulator|project|test|all]" >&2; exit 2 ;;
esac

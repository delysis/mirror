#!/usr/bin/env python3
"""Generate an Xcode project for local signing with the same Swift, atlas and narration."""
from pathlib import Path
import os
import plistlib
import shutil
import sys

port = Path(__file__).resolve().parent
root = Path(sys.argv[1])
stage = Path(sys.argv[2])
out = port / "build"
product = out / "Mirror.xcodeproj"
product.mkdir(exist_ok=True)
mobile = out / "Mobile"
mobile.mkdir(exist_ok=True)
for subdirectory in ("Sources", "Narration"):
    # Replace generated inputs, preserving the user's Xcode schemes.
    here = mobile / subdirectory
    if here.exists():
        shutil.rmtree(here)
    (stage / subdirectory).rename(here)

info = plistlib.loads((port / "Info.plist").read_bytes())
base = plistlib.loads((root / "Info.plist").read_bytes())
bundle = info["CFBundleIdentifier"]
info.update(CFBundleIdentifier="$(PRODUCT_BUNDLE_IDENTIFIER)",
            CFBundleExecutable="$(EXECUTABLE_NAME)",
            CFBundleShortVersionString="$(MARKETING_VERSION)",
            CFBundleVersion="$(CURRENT_PROJECT_VERSION)")
(mobile / "Info.plist").write_bytes(plistlib.dumps(info))
objects = {}


def obj(isa, **fields):
    key = f"{len(objects) + 1:024X}"
    objects[key] = dict(isa=isa, **fields)
    return key


def configs(**fields):
    items = [obj("XCBuildConfiguration", name=name, buildSettings=fields)
             for name in ("Debug", "Release")]
    return obj("XCConfigurationList", buildConfigurations=items,
               defaultConfigurationIsVisible="0", defaultConfigurationName="Release")


files = []
swift = []
assets = []


def add(path, kind, group):
    ref = obj("PBXFileReference", lastKnownFileType=kind,
              path=os.path.relpath(path, out), sourceTree="<group>")
    files.append(ref)
    group.append(obj("PBXBuildFile", fileRef=ref))


for path in sorted((mobile / "Sources").glob("*.swift")):
    add(path, "sourcecode.swift", swift)
add(port / "MirrorIOS.swift", "sourcecode.swift", swift)
add(port / "Colors.xcassets", "folder.assetcatalog", assets)
add(root / "Companion/Assets.xcassets", "folder.assetcatalog", assets)
for item in ("mesh.bin", "parts.json", "Focus.tsv", "Inhabit.tsv", "Voice.txt", "Anatomy.txt"):
    add(root / "Resources" / item, "file", assets)
add(mobile / "Narration", "folder", assets)
built = obj("PBXFileReference", explicitFileType="wrapper.application",
            path="Mirror.app", sourceTree="BUILT_PRODUCTS_DIR", includeInIndex="0")
products = obj("PBXGroup", name="Products", children=[built], sourceTree="<group>")
group = obj("PBXGroup", children=files + [products], sourceTree="<group>")
phase = dict(buildActionMask="2147483647", runOnlyForDeploymentPostprocessing="0")
compile_phase = obj("PBXSourcesBuildPhase", files=swift, **phase)
resources = obj("PBXResourcesBuildPhase", files=assets, **phase)
metal = obj("PBXShellScriptBuildPhase", name="Mirror Metal", shellPath="/bin/bash",
            inputPaths=["$(SRCROOT)/" + os.path.relpath(root / "Sources/Mirror.metal", out)],
            outputPaths=["$(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/Mirror.metallib"],
            shellScript='''set -eu
case "$PLATFORM_NAME" in
    iphoneos) target=-mios-version-min=17.0 ;;
    iphonesimulator) target=-mios-simulator-version-min=17.0 ;;
    *) exit 2 ;;
esac
xcrun -sdk "$PLATFORM_NAME" metal "$target" -c "$SCRIPT_INPUT_FILE_0" -o "$DERIVED_FILE_DIR/Mirror.air"
xcrun -sdk "$PLATFORM_NAME" metallib "$DERIVED_FILE_DIR/Mirror.air" -o "$SCRIPT_OUTPUT_FILE_0"
''', files=[], **phase)
settings = configs(ASSETCATALOG_COMPILER_APPICON_NAME="AppIcon",
                   INFOPLIST_FILE="Mobile/Info.plist", CODE_SIGN_STYLE="Automatic",
                   PRODUCT_BUNDLE_IDENTIFIER=bundle, PRODUCT_NAME="Mirror",
                   SWIFT_VERSION="5.0", IPHONEOS_DEPLOYMENT_TARGET="17.0",
                   CURRENT_PROJECT_VERSION=base["CFBundleVersion"],
                   MARKETING_VERSION=base["CFBundleShortVersionString"],
                   TARGETED_DEVICE_FAMILY="1,2", SUPPORTS_MACCATALYST="NO",
                   SUPPORTED_PLATFORMS="iphoneos iphonesimulator",
                   ENABLE_USER_SCRIPT_SANDBOXING="NO")
target = obj("PBXNativeTarget", buildConfigurationList=settings,
             buildPhases=[compile_phase, resources, metal], buildRules=[],
             dependencies=[], name="Mirror", productName="Mirror",
             productReference=built, productType="com.apple.product-type.application")
project = obj("PBXProject", attributes={"LastUpgradeCheck": "2700"},
              buildConfigurationList=configs(SDKROOT="iphoneos", CLANG_ENABLE_MODULES="YES",
                                             SWIFT_OPTIMIZATION_LEVEL="-O"),
              compatibilityVersion="Xcode 14.0", developmentRegion="en", knownRegions=["en", "Base"],
              mainGroup=group, productRefGroup=products, projectDirPath="", projectRoot="",
              targets=[target])
config = dict(archiveVersion="1", classes={}, objectVersion="56", objects=objects, rootObject=project)
(product / "project.pbxproj").write_bytes(plistlib.dumps(config, sort_keys=False))
print(product)

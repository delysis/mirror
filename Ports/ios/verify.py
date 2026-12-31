#!/usr/bin/env python3
"""Audit the actual iOS archive without starting a process on a mobile device."""
from pathlib import Path, PurePosixPath
import hashlib
import json
import os
import plistlib
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile


def require(ok, message):
    if not ok:
        raise ValueError(message)


def digest(path):
    with path.open("rb") as src:
        result = hashlib.sha256()
        for block in iter(lambda: src.read(1 << 20), b""):
            result.update(block)
        return result.hexdigest()


def verify(archive, root):
    device = archive.suffix == ".ipa"
    platform = "IOS" if device else "IOSSIMULATOR"
    bundle = "Payload/Mirror.app" if device else "Mirror.app"
    with tempfile.TemporaryDirectory(dir=archive.parent) as tmp, zipfile.ZipFile(archive) as package:
        entries = package.namelist()
        require(len(entries) == len(set(entries)), "Duplicate archive entries")
        for item in package.infolist():
            rel = PurePosixPath(item.filename)
            require(not rel.is_absolute() and ".." not in rel.parts, "Unsafe path")
            if item.is_dir():
                continue
            require(item.filename.startswith(bundle + "/"), "Unexpected file outside app")
            require(item.external_attr >> 16 & 0o170000 == 0o100000, "Not a regular file")
            path = Path(tmp, rel)
            path.parent.mkdir(parents=True, exist_ok=True)
            with package.open(item) as src, path.open("wb") as out:
                shutil.copyfileobj(src, out)
            path.chmod(item.external_attr >> 16 & 0o777)
        app = Path(tmp, bundle)
        plist = plistlib.loads((app / "Info.plist").read_bytes())
        allowed = {"Assets.car", "Info.plist", "parts.json", "Focus.tsv", "Inhabit.tsv", "mesh.bin", "Anatomy.txt",
                   "Voice.txt", "Mirror.metallib", "Narration", "TransparencyMirror", "_CodeSignature"}
        require(all(entry.name in allowed or (entry.name.startswith("AppIcon") and
                    entry.suffix == ".png") for entry in app.iterdir()), "Unexpected payload")
        require([p.name for p in (app / "_CodeSignature").iterdir()] == ["CodeResources"],
                "Unexpected signing metadata")
        require(all(p.suffix == ".wav" and p.is_file() for p in (app / "Narration").iterdir()),
                "Unexpected narration payload")
        require(plist["CFBundleSupportedPlatforms"] == ["iPhoneOS" if device else "iPhoneSimulator"],
                "Incorrect bundle platform")
        require(plist["UIDeviceFamily"] == [1, 2], "Missing iPhone or iPad")
        for key in ("NSCameraUsageDescription", "NSBluetoothAlwaysUsageDescription",
                    "CFBundleIcons", "CFBundleIcons~ipad"):
            require(plist.get(key), key)
        require((app / "Assets.car").stat().st_size > 0, "Asset catalog")
        executable = app / plist["CFBundleExecutable"]
        for path in (executable, app / "Info.plist", app / "Mirror.metallib", app / "Assets.car"):
            data = path.read_bytes()
            require(not any(token in data for token in (b"/Users/", b"/var/folders/", b"HathaReplay")),
                    "Host paths or test fixtures in " + path.name)
        require(os.access(executable, os.X_OK), "Executable bit missing")
        subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
        meta = subprocess.check_output(["xcrun", "vtool", "-show-build", executable], text=True)
        require(["platform", platform] in [line.split() for line in meta.splitlines()]
                and "minos 17.0" in meta, meta)
        arch = subprocess.check_output(["xcrun", "lipo", "-archs", executable], text=True)
        require(arch.strip() == "arm64", arch)
        framework = subprocess.check_output(["xcrun", "otool", "-L", executable], text=True)
        for name in ("SwiftUI", "MetalKit", "Vision", "AVFoundation", "CoreBluetooth"):
            require(name + ".framework" in framework, f"No {name} link")
        shader = (app / "Mirror.metallib").read_bytes()
        require(shader.startswith(b"MTLB"), "Invalid shader library")
        for entry in (b"project", b"storeSurface", b"canvas", b"composite",
                      b"studyProject", b"studyLight", b"mapProject", b"mapLight", b"heartLight", b"checkVertex", b"checkInk"):
            require(entry in shader, str(entry))
        for name in ("mesh.bin", "parts.json", "Focus.tsv", "Inhabit.tsv", "Anatomy.txt", "Voice.txt"):
            require(digest(root / "Resources" / name) == digest(app / name), name)
        mesh = app / "mesh.bin"
        with mesh.open("rb") as data:
            vertices, indices = struct.unpack("<II", data.read(8))
        require(8 + 16 * vertices + 4 * indices == mesh.stat().st_size and indices % 3 == 0,
                "Truncated mesh")
        require(len(json.loads((app / "parts.json").read_text())) == 175, "Anatomical groups")
        clips = list((app / "Narration").glob("*.wav"))
        require(len(clips) == 119, "Incomplete cues")
        for path in clips:
            require(any((root / "Resources" / folder / path.name).is_file() and
                        digest(root / "Resources" / folder / path.name) == digest(path)
                        for folder in ("Alba", "Sweep")), path.name)
        print(f"PASS {platform} arm64 {plist['CFBundleVersion']} • {indices//3:,} triangles • "
              f"{len(clips)} cues • {archive.name} SHA-256 {digest(archive)}")


if __name__ == "__main__":
    verify(Path(sys.argv[1]), Path(sys.argv[2]) if len(sys.argv) > 2 else Path(__file__).resolve().parents[2])

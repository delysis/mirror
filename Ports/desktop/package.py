"""Native Windows x64 / Linux x64 package. Requires Rust 1.92+, Python 3.12+ and curl."""
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import sys
import subprocess as sp
import tarfile
import zipfile

HERE = Path(__file__).resolve().parent
ROOT = Path(os.getenv("MIRROR_ROOT", HERE.parent.parent)).resolve()
BUILD = HERE / "build"
SYSTEM = platform.system()
WINDOWS = SYSTEM == "Windows"
MODEL = "https://huggingface.co/Xenova/movenet-singlepose-lightning/resolve/ed0f314bb7356fd1dbf1e4f52c2d40791bf6534f/onnx/model.onnx"
SDL = "https://github.com/libsdl-org/SDL/releases/download/release-3.4.12/SDL3-"
ORT = "https://github.com/microsoft/onnxruntime/releases/download/v1.24.2/onnxruntime-"


def sha(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def fetch(url, expected):
    file = BUILD / url.rsplit("/", 1)[-1]
    if not file.exists() or sha(file) != expected:
        sp.run(["curl", "-fsSL", "--retry", "3", "--proto", "=https", url, "-o", file], check=True)
    if sha(file) != expected:
        raise RuntimeError(f"Unexpected download digest for {url}")
    return file


def extract(file):
    if file.suffix == ".zip":
        with zipfile.ZipFile(file) as z:
            z.extractall(BUILD)
    else:
        with tarfile.open(file) as z:
            z.extractall(BUILD, filter="data")


def notices(folder):
    host = next(x.split()[1] for x in sp.check_output(["rustc", "-vV"], text=True).splitlines() if x.startswith("host:"))
    info = json.loads(sp.check_output(["cargo", "metadata", "--format-version=1", "--locked", "--filter-platform", host]))
    with (folder / "Rust.txt").open("w", encoding="utf-8") as log:
        for package in info["packages"]:
            if not package["source"]:
                continue
            print(package["name"], package["version"], package["license"], file=log)
            source = Path(package["manifest_path"]).parent
            for f in sorted(source.iterdir()):
                if f.is_file() and f.name.upper().startswith(("LICENSE", "COPYING", "NOTICE")):
                    print(f.read_text(encoding="utf-8",errors="replace"), file=log)
                    if package["name"]=="glam" and f.name=="LICENSE-APACHE":
                        shutil.copyfile(f, folder / "Apache-2.0.txt")


def package():
    if SYSTEM not in ("Windows","Linux") or platform.machine().lower() not in ("amd64","x86_64"):
        raise SystemExit("Build this desktop package on x86-64 Windows or Linux.")
    os.chdir(HERE)
    BUILD.mkdir(exist_ok=True)
    label = f"Transparency-Mirror-{SYSTEM}-x64"
    out = BUILD / label
    out.mkdir(exist_ok=True)
    licenses = out / "Licenses"
    licenses.mkdir(exist_ok=True)
    env = dict(os.environ, CARGO_TARGET_DIR=str(BUILD / "target"))
    model = fetch(MODEL,"1ad4f8d6c2f776a9967db3993c9ca740bc350104f9d37c151dc183fc29a464ad")
    shutil.copyfile(model, out / "pose.onnx")
    if WINDOWS:
        extract(fetch(SDL+"devel-3.4.12-VC.zip","8793a153c7eba93b1eb8022fd2356383ec446b2584e43724a72ef68d682813ab"))
        extract(fetch(ORT+"win-x64-1.24.2.zip","8e3e9c826375352e29cb2614fe44f3d7a4b0ff7b8028ad7a456af9d949a7e8b0"))
        sdl = BUILD/"SDL3-3.4.12"/"lib"/"x64"
        env["LIB"] = str(sdl)+os.pathsep+env.get("LIB","")
        env["PATH"] = str(sdl)+os.pathsep+env["PATH"]
        env["CARGO_ENCODED_RUSTFLAGS"] = '-Lnative='+str(sdl)
        shutil.copy(sdl/"SDL3.dll",out)
        ort = BUILD/"onnxruntime-win-x64-1.24.2"
        for f in (ort/"lib").glob("*.dll"):
            shutil.copy(f,out)
    else:
        extract(fetch(SDL+"3.4.12.tar.gz","f07b958a9ac5020fb7a44cadb957f658b2149c3c8abb4f63145fac9303249db7"))
        extract(fetch(ORT+"linux-x64-1.24.2.tgz","43725474ba5663642e17684717946693850e2005efbd724ac72da278fead25e6"))
        sdl = BUILD/"sdl-native"
        sp.run(["cmake","-S",BUILD/"SDL3-3.4.12","-B",sdl,"-DCMAKE_BUILD_TYPE=Release",
                "-DSDL_SHARED=ON","-DSDL_STATIC=OFF","-DSDL_TESTS=OFF","-DSDL_EXAMPLES=OFF",
                "-DSDL_X11=ON","-DSDL_OPENGL=ON","-DSDL_CAMERA=ON"],check=True)
        sp.run(["cmake","--build",sdl,"--parallel","4","--target","SDL3-shared"],check=True)
        shutil.copy(sdl/"libSDL3.so.0",out)
        env["CARGO_ENCODED_RUSTFLAGS"] = f"-Lnative={sdl}\x1f-Clink-arg=-Wl,-rpath,$ORIGIN"
        env["LD_LIBRARY_PATH"] = str(sdl)
        ort = BUILD/"onnxruntime-linux-x64-1.24.2"
        for name in ["libonnxruntime.so","libonnxruntime_providers_shared.so"]:
            shutil.copy(ort/"lib"/name,out)
    shutil.copy(BUILD/"SDL3-3.4.12"/"LICENSE.txt",licenses/"SDL3.txt")
    for name in ["LICENSE","ThirdPartyNotices.txt"]:
        shutil.copy(ort/name,licenses/("ONNXRuntime-"+name))
    sys.path.insert(0,str(HERE.parent/"shared"))
    from practice import stage
    stage(ROOT,out)
    notices(licenses)
    for path in ("Resources/Anatomy.txt","Resources/mesh.bin","Resources/Focus.tsv","Atlas/layers.tsv","Atlas/groups.txt"):
        shutil.copy(ROOT/path,out)
    shutil.copy(HERE/"README.md",out)
    for command in ("test","build"):
        sp.run(["cargo",command,"--locked","--release"],check=True,env=env)
    binary="mirror.exe" if WINDOWS else "mirror"
    shutil.copy(BUILD/"target"/"release"/binary,out)
    for mode in (["--self-test"] if WINDOWS else ["--self-test","--smoke"]):
        sp.run([out/binary,mode],cwd=out,check=True,timeout=240)
        print(label,mode,"passed")
    if WINDOWS:
        output=BUILD/(label+".zip")
        with zipfile.ZipFile(output,"w",compression=zipfile.ZIP_DEFLATED) as z:
            for f in sorted(out.rglob("*")):
                if f.is_file():
                    z.write(f, f.relative_to(BUILD))
    else:
        output=BUILD/(label+".tar.gz")
        with tarfile.open(output,"w:gz") as z:
            z.add(out,arcname=label)
    # Validate the actual portable archive as well as the local build tree.
    files = {str(f.relative_to(BUILD).as_posix()) for f in out.rglob("*") if f.is_file()}
    if WINDOWS:
        with zipfile.ZipFile(output) as z:
            if z.testzip() is not None or set(z.namelist()) != files:
                raise RuntimeError("Damaged Windows package")
    else:
        with tarfile.open(output) as z:
            if {member.name for member in z if member.isfile()} != files:
                raise RuntimeError("Incomplete Linux package")
    print(output,sha(output))
    (BUILD/(output.name+".sha256")).write_text(f"{sha(output)}  {output.name}\n", newline="\n")


if __name__ == "__main__":
    package()

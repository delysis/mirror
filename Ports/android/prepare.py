"""Build the Android atlas and practice directly from the shared repository data."""
import hashlib
import pathlib
import shutil
import struct
import sys
import tarfile
import urllib.request
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent.parent / 'shared'))
import practice

root, out = map(pathlib.Path, sys.argv[1:])
assets = out / 'assets'
assets.mkdir(exist_ok=True)
deps = out / 'deps'
deps.mkdir(exist_ok=True)
resources = root / 'Resources'
for f in ['mesh.bin', 'parts.json', 'Anatomy.txt']:
    shutil.copyfile(resources / f, assets / f)
shutil.copytree('shaders', assets / 'shaders', dirs_exist_ok=True)
with (assets / 'mesh.bin').open('rb') as f:
    n, m = struct.unpack('<II', f.read(8))
    assert (assets / 'mesh.bin').stat().st_size == 8+16*n+4*m
    groups = [list(map(int, s.split())) for s in (root / 'Atlas/groups.txt').read_text().splitlines()[1:] if s.strip()]
    assert [g[0] for g in groups] == list(range(175))
    assert groups[-1][3]+groups[-1][4] == m
    assert all(g[4] % 3 == 0 and g[3]+g[4] == h[3] for g, h in zip(groups, groups[1:]))
    (assets / 'groups.bin').write_bytes(b''.join(struct.pack('>II', start, count) for *_, start, count in groups))

cue_count = practice.stage(root, assets)

def check(file, sha):
    if hashlib.sha256(file.read_bytes()).hexdigest() != sha:
        raise ValueError(f'Incorrect SHA-256 for {file}')
for name, sha in [
    ('litert','54b567572cb2d1295571c785198f87597809cbf22d6cb8acfeac23869041887d'),
    ('litert-api','6308d3789d7905d36f7aa98111295dde3e57f094f16b76794d5c41f1e1919865'),
]:
    aar = deps / (name+'.aar')
    if not aar.exists():
        urllib.request.urlretrieve(f'https://dl.google.com/dl/android/maven2/com/google/ai/edge/litert/{name}/1.4.0/{name}-1.4.0.aar', aar)
    check(aar, sha)
    with zipfile.ZipFile(aar) as z:
        (deps / (name+'.jar')).write_bytes(z.read('classes.jar'))
        if name == 'litert':
            (assets / 'LiteRT.txt').write_bytes(z.read('LICENSE'))
            for abi in ('arm64-v8a', 'x86_64', 'x86', 'armeabi-v7a'):
                path = out / 'lib' / abi / 'libtensorflowlite_jni.so'
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(z.read('jni/'+abi+'/'+path.name))
model = deps / '4.tflite'
if not model.exists():
    uri = 'https://www.kaggle.com/api/v1/models/google/movenet/tfLite/singlepose-lightning-tflite-float16/1/download'
    urllib.request.urlretrieve(uri, deps / 'model.tar.gz')
    with tarfile.open(deps / 'model.tar.gz') as archive:
        model.write_bytes(archive.extractfile('4.tflite').read())
check(model,'0fac2226112d0371903ca86e3853cec24ef603a0b2f96f589b180f0ebdd135ab')
shutil.copyfile(model, assets / 'movenet.tflite')
print(n, 'vertices', m//3, 'triangles', cue_count, 'cues')

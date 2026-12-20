"""Verify the actual package, its native alignment, and its shared source data."""
import hashlib
import pathlib
import struct
import sys
import zipfile

root=pathlib.Path(sys.argv[2])
with zipfile.ZipFile(sys.argv[1]) as z:
    assert z.testzip() is None
    assert len(set(z.namelist())) == len(z.namelist())
    for file in ('mesh.bin','parts.json','Anatomy.txt','Voice.txt','Focus.tsv'):
        source=hashlib.sha256((root/'Resources'/file).read_bytes()).digest()
        assert source == hashlib.sha256(z.read('assets/'+file)).digest()
    lines=z.read('assets/practice.tsv').decode().splitlines()
    assert len(lines)==99
    for line in lines:
        chapter,title,text,duration,wav,stage=line.split('\t')
        assert hashlib.sha256(text.encode()).hexdigest().startswith(wav[:-4])
        info=z.getinfo('assets/Alba/'+wav)
        assert info.compress_type==zipfile.ZIP_STORED
        assert z.read(info)==(root/'Resources/Alba'/wav).read_bytes()
    assert z.read('assets/movenet.tflite')[4:8]==b'TFL3'
    dex=z.read('classes.dex')
    for classname in (b'Lorg/tensorflow/lite/Interpreter;',b'Lorg/unlatching/mirror/MirrorActivity;',
                      b'Lorg/unlatching/mirror/FocusPanel;', b'Lorg/unlatching/mirror/Guide;',
                      b'Lkotlin/jvm/internal/Intrinsics;'):
        assert classname in dex
    for abi in ('arm64-v8a','x86_64','armeabi-v7a','x86'):
        lib=f'lib/{abi}/libtensorflowlite_jni.so'
        data=z.read(lib)
        assert data[:4]==b'\x7fELF' and z.getinfo(lib).compress_type==zipfile.ZIP_STORED
        if abi in ('arm64-v8a','x86_64'):
            tables=struct.unpack_from('<Q',data,32)[0]
            size,count=struct.unpack_from('<HH',data,54)
            align=[struct.unpack_from('<Q',data,i+48)[0] for i in range(tables,tables+size*count,size) if struct.unpack_from('<I',data,i)[0]==1]
            assert min(align)>=16384, (abi,align)
    for shader in pathlib.Path('shaders').iterdir():
        if shader.suffix in ('.frag','.vert'):
            assert shader.read_bytes()==z.read('assets/shaders/'+shader.name)
    bounds=z.read('assets/bounds.bin')
    assert len(bounds)==175*24
    for low, high in struct.iter_unpack('>ff',bounds):
        assert low < high
    assert b'Apache License' in z.read('assets/Kotlin.txt')
    permissions=[s for s in pathlib.Path('build/badging.txt').read_text().splitlines() if s.startswith('uses-permission:')]
    assert len(permissions)==1 and 'android.permission.CAMERA' in permissions[0]
    print('PASS   packaged atlas, 99 recordings, model, DEX, native ABIs, 16K readiness, camera-only permission')

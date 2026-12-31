"""Compile and draw the APK's actual shader pairs on an offline GLES 3 pbuffer.

Pass the paths to libGLESv2 and libEGL. Only synthetic values and atlas data
are supplied. No display surface or camera is accessed.
"""
import ctypes as c
import csv
import math
import struct
import sys
import zipfile

gl = c.CDLL(sys.argv[1], mode=c.RTLD_GLOBAL)
egl = c.CDLL(sys.argv[2])
apk = zipfile.ZipFile("build/TransparencyMirror-debug.apk")
def attr(*items):
    return (c.c_int*(len(items)+1))(*items, 0x3038)
def pointer(f,*args):
    f.restype=c.c_void_p
    p=f(*args)
    assert p, hex(egl.eglGetError())
    return c.c_void_p(p)
display=pointer(egl.eglGetDisplay,0)
assert egl.eglInitialize(display,None,None)
config=c.c_void_p()
count=c.c_int()
assert egl.eglChooseConfig(display,attr(0x3033,1,0x3040,64,0x3025,24,0x3021,8),c.byref(config),1,c.byref(count))
assert count.value==1
context=pointer(egl.eglCreateContext,display,config,None,attr(0x3098,3))
w,h=320,640
surface=pointer(egl.eglCreatePbufferSurface,display,config,attr(0x3057,w,0x3056,h))
assert egl.eglMakeCurrent(display,surface,surface,context)
gl.glViewport(0,0,w,h)
def shader(name):
    src=c.c_char_p(apk.read("assets/shaders/"+name))
    sh=gl.glCreateShader(0x8B31 if name.endswith('.vert') else 0x8B30)
    gl.glShaderSource(sh,1,c.byref(src),None)
    gl.glCompileShader(sh)
    ok=c.c_int()
    gl.glGetShaderiv(sh,0x8B81,c.byref(ok))
    if not ok.value:
        log=c.create_string_buffer(4096)
        gl.glGetShaderInfoLog(sh,4096,None,log)
        raise RuntimeError(log.value)
    return sh
def program(v,f):
    pid=gl.glCreateProgram()
    for name in [v,f]:gl.glAttachShader(pid,shader(name))
    gl.glLinkProgram(pid)
    ok=c.c_int()
    gl.glGetProgramiv(pid,0x8B82,c.byref(ok))
    if not ok.value:
        log=c.create_string_buffer(4096)
        gl.glGetProgramInfoLog(pid,4096,None,log)
        raise RuntimeError(log.value)
    print("PASS GLSL link",v,f)
    return pid
def uniform(p,name,*floats):
    idx=gl.glGetUniformLocation(p,name)
    assert idx>=0,name
    getattr(gl,'glUniform%df'%len(floats))(idx,*(c.c_float(x) for x in floats))
body=program('body.vert','body.frag')
bg=program('frame.vert','background.frag')
lens=program('frame.vert','lens.frag')
data=apk.read('assets/mesh.bin')
v,i=struct.unpack_from('<II',data)
gl.glClear(0x4100)
gl.glEnable(0x0B71)
gl.glUseProgram(body)
uniform(body,b'viewport',w,h)
bounds=list(struct.iter_unpack('>6f',apk.read('assets/bounds.bin')))
feet=min(b[4] for b in bounds)
crown=max(b[5] for b in bounds)
center=(crown+feet)/2
radius=max(math.hypot(x,y+90) for b in bounds for x in b[:2] for y in b[2:4])
uniform(body,b'scale',.9*min(h/(crown-feet),w/(2*radius)))
def spin(yaw,center):
    cosine=math.cos(yaw)
    uniform(body,b'spin',cosine,math.sin(yaw),center,-1 if cosine>1e-5 else 1)
spin(0,center)
uniform(body,b'offset',w/2,h/2)
uniform(body,b'paint',1,.84,.73,1)
uniform(body,b'halfWidth',0)
vao=c.c_uint()
gl.glGenVertexArrays(1,c.byref(vao));gl.glBindVertexArray(vao)
names=(c.c_uint*2)()
gl.glGenBuffers(2,names)
for target,name,bytes_ in ((0x8892,names[0],data[8:8+v*16]),(0x8893,names[1],data[8+v*16:])):
    gl.glBindBuffer(target,name)
    gl.glBufferData(target,c.c_ssize_t(len(bytes_)),bytes_,0x88E4)
for ix in (0,1):
    gl.glEnableVertexAttribArray(ix)
    gl.glVertexAttribPointer(ix,3,0x1402,ix,16,c.c_void_p(8*ix))
gl.glDrawElements(4,i,0x1405,None)
pixels=c.create_string_buffer(w*h*4)
gl.glReadPixels(0,0,w,h,0x1908,0x1401,pixels)
assert gl.glGetError()==0
visible=sum(x>0 for x in pixels.raw[::4])
assert visible>0.12*w*h and visible<0.8*w*h,visible
rows_hit=[k//w for k,r in enumerate(pixels.raw[::4]) if r]
assert min(rows_hit)>=.049*h and max(rows_hit)<.951*h
assert min(rows_hit)<.07*h and max(rows_hit)>.93*h
print('PASS atlas coverage',visible,'of',w*h)
# The camera path should reproduce atlas projection under an equivalent
# calibration. A thin section should then reveal a much smaller slice.
def flag(p,k,v):
    idx=gl.glGetUniformLocation(p,k)
    assert idx>=0,k
    gl.glUniform1i(idx,v)
def read():
    gl.glReadPixels(0,0,w,h,0x1908,0x1401,pixels)
    assert gl.glGetError()==0
    return pixels.raw
def draw_body():
    gl.glClear(0x4100)
    gl.glDrawElements(4,i,0x1405,None)
    return sum(x>0 for x in read()[::4])
flag(body,b'tracked',1)
uniform(body,b'rowX',-1,0,0)
uniform(body,b'rowY',0,-1,center)
assert draw_body()==visible
spin(math.pi,center)
flag(body,b'tracked',0)
draw_body()
rear=read()
flag(body,b'tracked',1)
draw_body()
assert rear==read()
spin(0,center)
uniform(body,b'plane',0,0,1,1230)
uniform(body,b'halfWidth',46)
slice_pixels=draw_body()
assert 0<slice_pixels<visible/4
print('PASS camera projection and cut plane coverage',slice_pixels)
# Exercise the rotation and front-facing reflection in the actual preview
# fragment shader using a synthetic four-quadrant luma chart.
gl.glBindVertexArray(0)
gl.glDisable(0x0B71)
gl.glUseProgram(bg)
uniform(bg,b'viewport',w,h);uniform(bg,b'offset',0,0);uniform(bg,b'extent',w,h)
flag(bg,b'live',1)
gl.glPixelStorei(0x0CF5,1)
names=(c.c_uint*3)()
gl.glGenTextures(3,names)
for unit,plane in enumerate((b'planeY',b'planeU',b'planeV')):
    gl.glActiveTexture(0x84C0+unit)
    gl.glBindTexture(0x0DE1,names[unit])
    for f in (0x2801,0x2800):
        gl.glTexParameteri(0x0DE1,f,0x2600)
    values=bytes([32,99,141,215]) if unit==0 else bytes([128]*4)
    gl.glTexImage2D(0x0DE1,0,0x8229,2,2,0,0x1903,0x1401,values)
    flag(bg,plane,unit)
for mirrored in (0,1):
    flag(bg,b'mirrored',mirrored)
    for turn,expected in enumerate(((0,1,2,3),(2,0,3,1),(3,2,1,0),(1,3,0,2))):
        flag(bg,b'rotation',turn*90)
        gl.glDrawArrays(4,0,3)
        data=read()
        sample=[data[((h-1-y)*w+x)*4] for y in (h//4,3*h//4) for x in (w//4,3*w//4)]
        assert len(set(sample))==4
        assert [sorted(sample).index(n) for n in sample]==[expected[k^mirrored] for k in range(4)]
print('PASS 8 synthetic YUV preview orientations')
gl.glUseProgram(lens)
uniform(lens,b'viewport',w,h)
uniform(lens,b'heart',w/2,h*.72)
uniform(lens,b'crown',w/2,h*.4)
uniform(lens,b'glow',.8)
uniform(lens,b'opening',1)
gl.glDrawArrays(4,0,3)
image=read()
# At 150 px lateral distance the 80° half-angle crosses at ~26 px.
a=lambda height:image[((h-1-int(h*.4-height))*w+w//2+150)*4+3]
assert a(8)<a(52)
print('PASS light opens beyond the crown')

# Camera-free Study renders the actual selected index ranges. Verify the six
# axes on every entry, including the joints, vessels and tiny auditory ossicles.
rows=list(csv.DictReader(apk.read('assets/Focus.tsv').decode('utf8').splitlines(),delimiter='\t'))
gl.glBindVertexArray(vao)
gl.glEnable(0x0B71)
gl.glUseProgram(body)
flag(body,b'tracked',0)
uniform(body,b'halfWidth',0)
uniform(body,b'elevation',1,0)
# A mirrored front and a true rear both put the subject's left arm on screen left.
for close in (False,True):
    uniform(body,b'focus',0,-90,1183,500 if close else 0)
    for angle in (0,45,135,180,-135,-45):
        spin(math.radians(angle),1183)
        for side,sense in [('Left',-1),('Right',1)]:
            arm=next(r for r in rows if r['name']==side+' humerus')
            start,num=map(int,arm['ranges'].split(':'))
            gl.glClear(0x4100)
            gl.glDrawElements(4,num,0x1405,c.c_void_p(start*4))
            xs=[k%w for k,r in enumerate(read()[::4]) if r]
            assert xs and sense*(sum(xs)/len(xs)-w/2)>20,(close,angle,side)
print('PASS atlas and Study laterality from both hemispheres')
groups=list(struct.iter_unpack('>2I',apk.read('assets/groups.bin')))
marker=program('frame.vert','marker.frag')
gl.glBlendFunc(0x302,0x303)
gl.glEnable(0xBE2)
def detail(item,yaw,pitch,context=False):
    xyz=[float(item[k]) for k in ['x','y','z']]
    radius=float(item['radius'])
    gl.glBindVertexArray(vao)
    gl.glClear(0x4100)
    gl.glEnable(0x0B71)
    gl.glUseProgram(body)
    flag(body,b'tracked',0)
    uniform(body,b'halfWidth',0)
    uniform(body,b'paint',1,.71,.30,1)
    uniform(body,b'scale',min(w,h)/(2.38*radius))
    uniform(body,b'focus',*xyz,3.1*radius)
    uniform(body,b'jointRadius',radius if item['kind']=='Joint' else 0)
    spin(yaw,0)
    uniform(body,b'elevation',math.cos(pitch),math.sin(pitch))
    if context:
        flag(body,b'contextPass',1)
        for (start,num),box in zip(groups,bounds):
            if all(box[2*i] <= x+3.1*radius and box[2*i+1] >= x-3.1*radius
                   for i,x in enumerate(xyz)):
                gl.glDrawElements(4,num,0x1405,c.c_void_p(start*4))
        gl.glClear(0x0100)
    flag(body,b'contextPass',0)
    for run in item['ranges'].split(','):
        start,num=map(int,run.split(':'))
        gl.glDrawElements(4,num,0x1405,c.c_void_p(start*4))
    gl.glBindVertexArray(0)
    if context and item['kind']=='Joint':
        gl.glDisable(0x0B71)
        gl.glUseProgram(marker)
        uniform(marker,b'viewport',w,h)
        uniform(marker,b'center',w/2,h/2)
        gl.glDrawArrays(4,0,3)
    return read()
axes=((0,0),(math.pi/2,0),(math.pi,0),(-math.pi/2,0),(0,math.pi/2),(0,-math.pi/2))
minimum=w*h
for item in rows:
    sides=set()
    for yaw,pitch in axes:
        result=detail(item,yaw,pitch)
        count=w*h-result[3::4].count(0)
        minimum=min(minimum,count)
        assert count>40,(item['name'],yaw,pitch,count)
        sides.add(hash(result))
    assert len(sides)==6,item['name']
for kind in ('Joint','Bone','Muscle'):
    item=next(r for r in rows if r['kind']==kind)
    isolated=detail(item,0,0)
    whole=detail(item,0,0,True)
    assert whole!=isolated
    if kind=='Joint':
        offset=4*(w*(h//2)+w//2)
        r,g,b=whole[offset:offset+3]
        assert g>220 and r<130 and b>170
print('PASS',len(rows)*len(axes),'close-ups, six distinct angles per stop, neighborhood, isolation and joint marker,',
      minimum,'or more occupied pixels for each view')

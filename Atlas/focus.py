"""Join the exact packer boundaries to the teaching score. No model or camera required."""
from pathlib import Path
import csv, math, struct, sys
from collections import Counter, defaultdict

root = Path(__file__).resolve().parent
def table(name):
    with (root / name).open(encoding="utf-8") as f:
        return list(csv.DictReader(f, delimiter="\t", quoting=csv.QUOTE_NONE))

mesh = (root.parent / "Resources/mesh.bin").read_bytes()
nv, ni = struct.unpack_from('<II', mesh)
assert sys.byteorder == "little" and len(mesh) == 8 + 16*nv + 4*ni
points = memoryview(mesh)[8:8+16*nv].cast("h")
indexes = memoryview(mesh)[8+16*nv:].cast("I")
layers = table("layers.tsv")
surfaces = table("surfaces.tsv")
labels = {r["file"]:r for r in table("manifest.tsv")}
assert len(labels) == len(surfaces) == 1035
by_group = defaultdict(list)
objects = {}
# Region names are also search filters on small screens.
regions = {
    "Chest":[0,2,3,4,5,22,23,139,140], "Head":[1,166,*range(167,175)],
    "Mouth":[25,131,132,165], "Neck":[24,133,134,*range(106,113)],
    "Back":[9,*range(113,130),157,158], "Shoulders":[*range(26,30),*range(135,139)],
    "Arms":[10,11,12,13,*range(143,147)], "Hands":[14,15,*range(30,68),147,148],
    "Abdomen":[6,7,8,141,142,160,161,163,164], "Pelvis":[130,149,150,159,162],
    "Legs":[16,17,18,19,*range(151,155)], "Feet":[20,21,*range(68,106),155,156]
}
region = {i:k for k,ids in regions.items() for i in ids}
assert len(region)==len(layers)
def kind(i,label):
    if 'tooth' in label or 'cartilage' in label or 'disk' in label or i==174:return 'Tissue'
    if i in (0,1,24,25,26,27,28,29) or 10<=i<=21 or 30<=i<=130:return 'Bone'
    if i in (4,9,165) or 131<=i<=159 or 167<=i<=173:return 'Muscle'
    if i in (6,7,8,22,160,161,162,163,164,166):return 'Organ'
    return 'Tissue'

def record(key,area,category,label,runs,center,radius):
    assert key not in objects
    objects[key]=(area,category,label,runs,center,radius)

cursor=0
for surface in surfaces:
    key=surface['id']
    row=labels[key]
    group=int(row['group'])
    start,count=int(surface['start']),int(surface['count'])
    assert start==cursor and count>0 and count%3==0
    cursor+=count
    ids=indexes[start:cursor]
    low,high=min(ids),max(ids)
    assert points[8*low+3]==points[8*high+3]==group
    bounds=[(min(points[8*low+k:8*(high+1):8])/16,max(points[8*low+k:8*(high+1):8])/16) for k in range(3)]
    center=tuple((a+b)/2 for a,b in bounds)
    radius=math.sqrt(sum(((b-a)/2)**2 for a,b in bounds))
    label=row['structure']
    area='Mouth' if 'tooth' in label else region[group]
    if group==141 or group==142:
        if 'psoas' in label:area='Pelvis'
    if group==106:label='Atlas (C1)'
    if group==107 and label=='Axis':label='Axis (C2)'
    if 108<=group<=129 and 'disk' not in label:label+=f" ({layers[group]['name']})"
    if group in (131,132) and 'digastric' in label:label+=(' · anterior' if center[1]<-100 else ' · posterior')
    by_group[group].append(key)
    record(key,area,kind(group,label),label[0].upper()+label[1:],f'{start}:{count}',center,radius)
assert cursor==ni

def joint(index,area,label,groups,radius,point=None):
    pivot=point or tuple(float(layers[index][k]) for k in ['px','py','pz'])
    ids=[j for g in groups for j in by_group[g] if objects[j][1]=='Bone']
    # These pose groups contain adjacent bones that do not form the named joint.
    endings={14:('radius','scaphoid','lunate','triquetral'),18:('femur','tibia','patella'),
             20:('tibia','fibula','talus'),26:('clavicle','manubrium')}
    for g,allowed in endings.items():
        if index in (g,g+1):
            ids=[j for j in ids if objects[j][2].lower().endswith(allowed)]
    if index in (16,17):
        ids=[j for j in ids if objects[j][2].startswith(label.split()[0]+' ')]
    if index==129:
        ids=[j for j in ids if j not in ('FJ3152','FJ3288')]
    assert len(ids)>=2
    record('J'+str(index),area,'Joint',label,','.join(objects[j][3] for j in ids),pivot,radius)
for side,name in enumerate(['Right','Left']):
    for i,area,title,parents,span in [
        (10,'Shoulders','shoulder',[28,10],91),(12,'Arms','elbow',[10,12],81),
        (14,'Hands','wrist',[12,14],64),(16,'Pelvis','hip',[130,16],103),
        (18,'Legs','knee',[16,18],112),(20,'Feet','ankle',[18,20],86),
        (26,'Shoulders','sternoclavicular joint',[26],50),(28,'Shoulders','acromioclavicular joint',[28,26],47)]:
        parents=[p+side if p!=130 else p for p in parents]
        if i==26:parents.append(0)
        joint(i+side,area,name+' '+title,parents,span)
    for offset,first,area,digits in [(30,14,'Hands',['thumb','index finger','middle finger','ring finger','little finger']),
                                    (68,20,'Feet',['big toe','second toe','third toe','fourth toe','little toe'])]:
        for finger,digit in enumerate(digits):
            base=offset+19*side+max(0,4*finger-1)
            for n in range(1,3 if finger==0 else 4):
                word=['','base','middle','tip'][n]
                if finger==0 and n==2:word='tip'
                joint(base+n,area,f'{name} {digit} · {word} joint',[base+n-1,base+n],26 if n==1 else 18)
for i in range(106,130):
    neighbor=i+1
    joint(i,region[i],layers[i]['name']+' / '+('sacrum' if i==129 else layers[neighbor]['name']),[i,neighbor],52 if i<113 else 72)

# Additional contact neighborhoods measured on the packed specimen. The
# centers approximate the paired surfaces, not a measured axis of rotation.
for key,area,name,a,b,point,radius in [
    ('JtmR','Mouth','Right temporomandibular joint','FJ3386','FJ3289',(-40,-95,1500.5),44),
    ('JtmL','Mouth','Left temporomandibular joint','FJ3281','FJ3289',(38.8,-94.7,1501.8),44),
    ('JsiR','Pelvis','Right sacroiliac joint','FJ3152','FJ3393',(-49.6,-48.7,876.8),70),
    ('JsiL','Pelvis','Left sacroiliac joint','FJ3288','FJ3393',(50.2,-41.4,873.1),70),
    ('Joc','Neck','Atlanto-occipital joints','FJ3309','FJ3176',(1.2,-70.6,1479.4),60)
]:
    record(key,area,'Joint',name,objects[a][3]+','+objects[b][3],point,radius)

# The ordered spine of the practice. The names and cut points come from the same atlas as free study.
tour={}
views={}
for r in table('tour.tsv'):
    key=r['id']
    assert key in objects and key not in tour,key
    assert r['view'] in ('Front','Left','Back','Right','Above','Below')
    views[key]=r['view']
    tour[key]=[r[k] for k in ('locate','inhabit','integrate')]
assert len(tour)==24
anchors={
    'Head':('the space between your ears','the width of your forehead','your palms'),
    'Mouth':('the space inside your mouth','the outline of your lips','both ears'),
    'Neck':('the space under your skull','the back and sides of your neck','your shoulders'),
    'Back':('the length of your spine','the width of your back','your ribs and seat'),
    'Chest':('the space behind your breastbone','your ribs opening and settling','your hands'),
    'Shoulders':('the line from the base of your neck to the shoulder','the weight of your arms','the center of your chest'),
    'Arms':('the line from shoulder to wrist','the weight of your forearms','the space across your back'),
    'Hands':('the space from wrist to fingertips','the whole palm','your feet'),
    'Abdomen':('the space below your ribs','the movement of your belly','the back of your waist'),
    'Pelvis':('the bowl of your pelvis','the contact under your seat or feet','the space at the center of your chest'),
    'Legs':('the line from hip to ankle','the support under your legs','the width of your pelvis'),
    'Feet':('the contact under your feet','the width of your sole','both hands')
}
def cues(key):
    area,category,label,runs,p,radius=objects[key]
    start,field,other=anchors[area]
    # Use named reference points within the relevant anatomy. In the resting
    # pose a finger can be closer to a thigh than any other bone.
    side=1 if p[0]>0 else 0
    hand=14+side
    foot=20+side
    aids={
        'Head':[1], 'Mouth':[25,24,1], 'Back':[28+side,*range(113,131)],
        'Neck':[24,*range(106,113)], 'Shoulders':[28+side,26+side,10+side,0],
        'Arms':[10+side,12+side,hand],'Hands':[hand,*range(30+19*side,49+19*side)],
        'Chest':[0,*range(113,125)], 'Abdomen':[0,*range(120,130),130],
        'Pelvis':[130,129], 'Legs':[16+side,18+side,130,foot],
        'Feet':[foot,*range(68+side*19,87+side*19)]
    }
    def suitable(j):
        a=objects[j]
        if a[1]!='Bone' or j==key:return False
        if abs(p[0])>9 and abs(a[4][0])>9 and p[0]*a[4][0]<0:return False
        return True
    keys=[j for i in aids[area] for j in by_group[i] if suitable(j)]
    ref=min((objects[j] for j in keys),key=lambda q:math.dist(p,q[4]))
    delta=[a-b for a,b in zip(p,ref[4])]
    axis=max(range(3),key=lambda n:abs(delta[n]))
    direction=[('toward your right','toward your left'),('toward your front','toward your back'),('down toward your feet','up toward your head')][axis][delta[axis]>0]
    landmark=ref[2].lower()
    locate=f"Start at the middle of the {landmark}. Trace {direction} to the center of the highlighted shape."
    if category=='Joint':
        names=[objects[j][2].lower() for j in objects if objects[j][3] in runs.split(',')]
        locate=f"Find the {names[0]} and the {names[-1]}. Follow their outlines to the joint."
        if key[1:].isdigit() and 106<=int(key[1:])<=129:
            locate=f"Follow the spine between {label.replace(' / ',' and ')}. Compare the front of this level with the view from behind."
        elif label.endswith('wrist'):
            locate="Follow the radius down the thumb side of the forearm to the small bones at the base of the hand."
        elif label.endswith('knee'):
            locate="Follow the thigh bone to the top of the shin. Find the kneecap on the front of this meeting place."
        elif label.endswith('ankle'):
            locate="Find the talus at the top of the foot between the lower ends of the shin bones."
        elif 'joint' in label and area in ('Hands','Feet'):
            locate=f"Follow the {label.split(' · ')[0].lower()} from its base to the highlighted pair of bones. Notice the gap between them."
        elif key.startswith('Jtm'):
            locate="Look just in front of the ear. Trace the top of the lower jaw toward the temporal bone."
        elif key.startswith('Jsi'):
            locate="Find the seam where the wing of the hip bone meets the side of the sacrum at the back of the pelvis."
        elif key=='Joc':
            locate="Look under the skull. Find the two places where the occipital bone rests on the ring of the atlas."
    if category in ('Tissue','Organ') or area=='Head':
        feel=f"Use the image for depth. Sense {field}. The detail itself may be imperceptible."
    elif category=='Muscle':
        feel=f"Imagine the shape inside {start}. Notice the region at rest without trying to tighten it."
    elif category=='Joint':
        feel="Imagine the joint from inside. Include the support on both sides and let the area be still."
    else:
        feel=f"Let your attention come inside {start}. Can you include the depth of this bone as well as the skin?"
    # Anchor the returning movement in the person, independently of viewing angle.
    back=f"Include {other} while staying aware of {field}. Let the room come back into view."
    if area=='Hands':
        feel="Sense the difference between the palm side and the back of your hand. Include the depth in between."
        back="Let both hands stay vivid as your gaze moves from the small shape to the whole body."
    if area=='Feet':
        feel="Picture the part that faces the floor. Can you sense the same area from just inside your foot?"
        back="Include both feet and the space between them. Notice whether you can still feel your hands."
    if area=='Back':
        feel="Approach this level from the back. Then sense the same height from inside the torso. What changes?"
        back="Keep this level present as you include the length of the spine and the room behind you."
    if area=='Pelvis':
        feel="Let the area rest. Sense the full distance across the pelvis without trying to contract anything."
        back="Can you sense the space of the pelvis and the space of the chest at once?"
    if area=='Head' and category=='Muscle':
        feel="What do you notice under the skin here when your face is at rest? Let the other side be easy too."
        back="Let the eyes take in the room while you still feel the breadth of the head and both hands."
    return [locate,feel,back]
counts=Counter(o[2] for o in objects.values())
numbers=Counter()
out=['id\tregion\tkind\tname\tranges\tx\ty\tz\tradius\tlocate\tinhabit\tintegrate\tview']
for key in [*tour,*sorted(objects.keys()-tour.keys(),key=lambda k:(objects[k][:3],k))]:
    area,cat,name,runs,p,r=objects[key]
    if counts[name]>1:
        numbers[name]+=1
        name=f"{name} · {numbers[name]}/{counts[name]}"
    # A first view for the library, independent of later manual orbit.
    view = 'Front'
    if area=='Back' or 'scapula' in name.lower() or key.startswith('Jsi'):
        view = 'Back'
    elif area=='Feet':
        view = 'Above' if 'plantar' not in name.lower() else 'Below'
    elif key.startswith('Jtm') or 'masseter' in name.lower() or 'gluteus medius' in name.lower():
        view = 'Left' if p[0]>0 else 'Right'
    elif key=='Joc':
        view = 'Below'
    elif area=='Neck' and cat in ('Bone','Joint'):
        view = 'Left'
    line=[key,area,cat,name,runs,*[f'{v:.3f}' for v in (*p,r)],*(tour[key] if key in tour else cues(key)),views.get(key,view)]
    assert all(s and s.strip()==s and '\t' not in s and '\n' not in s for s in line),line
    out.append('\t'.join(line))
result=('\n'.join(out)+'\n').encode()
dest=root.parent/'Resources'/'Focus.tsv'
if '--check' in sys.argv: assert dest.read_bytes()==result
else: dest.write_bytes(result)
print(len(objects), 'targets,',len(objects)-len(surfaces),'joint centers,',len(tour),'tour stops')

#include <metal_stdlib>
using namespace metal;

// X, posterior Y and superior Z, in mm. The atlas and all tracker coordinates
// remain anatomical until the final, view-dependent reflection.
struct Vertex { short4 p, normal; };
struct Bone { float4 baseX, zDepth, ink, side, depth; };
struct View {
    float4 dims, fit, controls, shoulders, midline;
    float4 modes, leftArm, rightArm, lamp;
    float4 beam, field, practice, axis;
    float4 leftReach, rightReach, perspective, coverReach;
    float2 verticalLens, aperture;
    float4 dome, pillar, sheet, palms;
    uint4 actor; // draw index, participant count, bones per rig, reflected viewport
};
struct Surface {
    float4 pos [[position]];
    float3 normal;
    float front;
    float group [[flat]];
    float cut;
};

// Height of each atlas segment's center. Blend the two neighboring
// frames around the costovertebral joints, neck and abdominal wall.
constant float spineLevels[24]={1472.750f,1454.847f,1438.088f,1422.000f,1405.985f,1389.957f,1373.900f,1357.080f,1338.253f,1317.622f,1295.872f,1272.215f,1246.432f,1220.090f,1194.555f,1168.435f,1141.217f,1113.767f,1085.060f,1055.380f,1023.705f,989.423f,957.055f,925.704f};
Bone segment(Bone a, Bone b, float t) {
    a.baseX=mix(a.baseX,b.baseX,t);
    a.zDepth=mix(a.zDepth,b.zDepth,t);
    a.side=mix(a.side,b.side,t);
    a.depth=mix(a.depth,b.depth,t);
    return a;
}
Bone spinalFrame(constant Bone *bones, float z) {
    int lo=0, hi=23;
    for (int n=0;n<5;n++) {
        int m=(lo+hi)/2;
        if(z<spineLevels[m]) lo=m;
        else hi=m;
    }
    int a=min(lo,22);
    float t=saturate((spineLevels[a]-z)/(spineLevels[a]-spineLevels[a+1]));
    Bone local=segment(bones[106+a],bones[107+a],t);
    return segment(local,bones[130],1.-smoothstep(870.,937.,z));
}

// EndAtlas.hand joint centers in atlas mm, averaged across the two sides.
// The forearm mesh includes tendons all the way to the distal phalanges.
constant float3 handJoints[24]={
    {277.9,-128.1,792.7},{303.8,-148.8,764.1},{314.9,-161.3,739.7},{322.6,-170.9,720.2},
    {269.8,-121.4,785.0},{285.4,-139.0,721.0},{298.9,-155.0,688.1},{305.9,-171.6,673.5},{308.1,-186.0,663.3},
    {259.8,-118.1,783.9},{265.7,-138.7,722.5},{272.3,-161.5,685.6},{275.6,-180.0,663.9},{277.5,-194.4,654.7},
    {248.7,-119.6,783.2},{247.5,-139.3,727.0},{248.4,-160.3,691.8},{249.2,-179.9,671.5},{250.5,-193.6,665.7},
    {241.3,-125.0,785.2},{230.0,-142.0,734.2},{225.8,-157.9,704.8},{223.1,-170.3,688.0},{221.5,-181.0,677.4}
};

Bone handTissue(constant Bone *bones, int side, float3 p, Bone palm) {
    // A continuous weight field across each knuckle avoids splitting
    // neighboring vertices between two rigid fingers as they spread.
    p.x=abs(p.x);
    Bone tissue=palm;
    float total=0;
    for(int digit=0;digit<5;digit++) {
        int base=max(0,5*digit-1);
        int first=30+19*side+max(0,4*digit-1);
        for(int j=0;j<(digit==0 ? 3:4);j++) {
            float3 a=handJoints[base+j], d=handJoints[base+j+1]-a;
            float3 delta=p-a-d*saturate(dot(p-a,d)/dot(d,d));
            float r2=dot(delta,delta);
            if(r2>=484. || bones[first+j].zDepth.w<=0) continue;
            float w=(1.-r2/484.)/(1.+r2/64.);
            w*=w;
            total+=w;
            tissue=segment(tissue,bones[first+j],w/total);
        }
    }
    // The thumb starts moving independently higher up the palm.
    float thumb=smoothstep(278.,304.,p.x);
    float free=1.-smoothstep(mix(721.,764.,thumb),790.,p.z);
    return segment(palm,tissue,free*smoothstep(0.,.012,total));
}

float2 imagePoint(Bone b,float3 p) {
    return b.baseX.xy+b.baseX.zw*p.x+b.side.xy*p.y+b.zDepth.xy*p.z;
}

// Match Rig.lensGain. Metal packs depth in atlas units, positive forward.
// CameraPoint uses pixels and positive away from the camera.
float lensDistance(constant View &v,float front) {
    return max(.45f,1.f+(-front*v.modes.y-v.perspective.z)*v.perspective.w);
}

// The measured centerline endpoints already include perspective. Interpolate
// their depths linearly in atlas space, project the section, then place its
// center between the two pinned pixels using the same depth denominator.
Bone projectLink(Bone b,float3 p,float3 a,float3 end,float2 gain) {
    if(all(gain==1.)) return b;
    float3 d=end-a;
    float t=saturate(dot(p-a,d)/dot(d,d));
    float distance=mix(1./gain.x,1./gain.y,t);
    float3 center=a+d*t;
    float3 projected=a+d*(t/gain.y/distance)+(p-center)/distance;
    b.baseX.xy+=imagePoint(b,projected)-imagePoint(b,p);
    return b;
}

Bone projectHand(Bone b,float3 p,Bone palm,int side,float gain) {
    if(gain==1.) return b;
    float3 wrist=float3(side==0 ? -252.:252.,-116.,810.);
    b.baseX.xy+=(gain-1.)*(imagePoint(b,p)-imagePoint(palm,wrist));
    return b;
}

vertex Surface project(uint id [[vertex_id]],device const Vertex *mesh [[buffer(0)]],
                       constant Bone *bones [[buffer(1)]],constant View &v [[buffer(2)]],constant float4 *bands [[buffer(3)]]) {
    Vertex a=mesh[id];
    Bone b=bones[a.p.w];
    float3 p=float3(a.p.xyz)*(1.0f/16);
    int g=a.p.w;
    bool cranial=g==1||g>=166;
    if(cranial && b.side.z>0 && p.z>1518.) p.z=1518.+(p.z-1518.)*b.side.z;
    if(g==0||(g>=2&&g<=9)||g==22||g==23||(g>=139&&g<=142)||(g>=157&&g<=158)||g==160||g==161||g==163||g==164) {
        float h=clamp((1420.-p.z)*.04,0.,32.);
        float2 factors=mix(bands[int(h)].xy,bands[min(32,int(h)+1)].xy,fract(h));
        float w=(1.-.79*smoothstep(1190.,1320.,p.z))*(.18+.82*smoothstep(810.,950.,p.z));
        p.xy=float2(0,-79)+(p.xy-float2(0,-79))*mix(float2(1),factors,w);
    }
    // Registered lower-rib excursion. The dorsal hinge stays on the spine.
    // The diaphragm descends most at its dome and minimally at its rim.
    float excursion=v.practice.z;
    if(abs(excursion)>.001 && (g==0||g==3||g==4||g==22||g==7||g==8||g==141||g==142)) {
        float rib=smoothstep(936.,1090.,p.z)*(1.-smoothstep(1160.,1320.,p.z));
        float ventral=1.-smoothstep(-163.,-58.,p.y);
        float flank=smoothstep(12.,87.,abs(p.x));
        float dome=(1.-smoothstep(48.,132.,abs(p.x)))*smoothstep(1010.,1125.,p.z);
        if(g==0||g==4||g==22||g==141||g==142) {
            p.x*=1.+.033*excursion*rib*flank;
            p.y-=5.*rib*ventral*excursion;
        }
        if(g==0) p.z+=excursion*rib*(ventral*3.4+flank*1.35);
        if(g==22||g==3) p.z-=excursion*8.*(1.-smoothstep(1080.,1210.,p.z))*(1.-.48*flank);
        if(g==4) p.z-=excursion*(2.+8.*dome);
        if(g==7||g==8) p.z-=excursion*4.4;
    }
    // Regional muscle attachments follow two rigid transforms at insertions.
    int side=(g-131)&1, other=-1;
    float weight=0;
    // Correct each attachment before blending it into the adjacent joint.
    // Side numbering differs between skeletal and soft-tissue groups.
    if((g>=10&&g<=13)||g==135||g==136||(g>=143&&g<=146)) {
        int i=g<14 ? g&1:side;
        float4 gain=i==0 ? v.leftReach:v.rightReach;
        float s=i==0 ? -1.:1.;
        float3 shoulder=i==0 ? float3(-162.37,-75.68,1315.47):float3(161.68,-75.45,1315.6);
        float3 elbow=float3(s*212.,-69.,1040.);
        float3 wrist=float3(s*252.,-116.,810.);
        if(g>=143 && bones[10+i].zDepth.w>0 && bones[12+i].zDepth.w>0 &&
           ((g>=145 && p.z>1005.)||(g<=144 && p.z<1075.))) {
            // The brachioradialis starts well above the elbow. Its origin
            // must stay on the humerus even at full flexion. Similarly
            // the biceps inserts below the elbow, on the radius.
            Bone upper=projectLink(bones[10+i],p,shoulder,elbow,float2(1.,gain.x));
            Bone lower=projectLink(bones[12+i],p,elbow,wrist,gain.xy);
            b=segment(lower,upper,smoothstep(1005.,1075.,p.z));
        } else if(g==12||g==13||g==145||g==146) {
            b=projectLink(b,p,elbow,wrist,gain.xy);
        } else {
            b=projectLink(b,p,shoulder,elbow,float2(1.,gain.x));
        }
    } else if(g==14||g==15||(g>=30&&g<=67)) {
        int i=g<16 ? g-14:(g-30)/19;
        b=projectHand(b,p,bones[14+i],i,i==0 ? v.leftReach.z:v.rightReach.z);
    }
    if(g==0) {
        // Rib heads move with their vertebrae. The sternum and the
        // sternoclavicular joint remain on the thorax frame.
        float attach=smoothstep(-121.,-47.,p.y);
        b=segment(b,spinalFrame(bones,p.z),attach);
    } else if(g==133||g==134||g==9||g==164) {
        other=p.z<1400. ? 0:1;
        b=spinalFrame(bones,p.z);
        weight=p.z<1400. ? 1.-smoothstep(1315.,1400.,p.z):smoothstep(1400.,1490.,p.z);
    } else if(g==135||g==136) {
        other=28+side;
        weight=max(1.-smoothstep(97.,180.,abs(p.x)),.84*smoothstep(1260.,1340.,p.z));
    } else if(g==137||g==138) {
        other=10+side;
        weight=smoothstep(131.,171.,abs(p.x))*smoothstep(1240.,1300.,p.z);
    } else if(g==139||g==140) {
        other=28+side; weight=smoothstep(87.,170.,abs(p.x));
    } else if((g==157||g==158)&&p.z>1315.&&v.practice.w>0) {
        // Superior trapezius shares the nuchal attachment of the neck
        // muscles. Fade from the thorax through C7 to the base of the skull.
        b=segment(bones[0],spinalFrame(bones,p.z),smoothstep(1315.,1400.,p.z));
        other=1;weight=smoothstep(1400.,1490.,p.z);
    } else if(g==141||g==142||g==157||g==158) {
        b=spinalFrame(bones,p.z);
        other=0;weight=smoothstep(1105.,1285.,p.z);
    } else if(g>=145&&g<=148) {
        Bone palm=bones[14+side];
        if(palm.zDepth.w>0) {
            // Blend across the shared wrist plane, then route each long
            // tendon and intrinsic hand muscle along the moving digits.
            float3 wrist=float3(abs(p.x)-252.,p.y+116.,p.z-810.);
            float along=dot(wrist,normalize(float3(40.,-47.,-230.)));
            if(p.z<790.) palm=handTissue(bones,side,p,palm);
            palm=projectHand(palm,p,bones[14+side],side,side==0 ? v.leftReach.z:v.rightReach.z);
            b=g<=146 ? segment(b,palm,smoothstep(-24.,22.,along)):palm;
        }
    } else if(g==149||g==150) {
        other=16+side;weight=1.-smoothstep(730.,867.,p.z);
    } else if(g==153||g==154) {
        other=20+side;weight=1.-smoothstep(-20.,68.,p.z);
    } else if((g==170||g==171) && v.practice.w>0) {
        // The broad temporal fan stays on the cranium. Its narrow tendon
        // follows the coronoid process when the lower jaw moves.
        other=25;weight=1.-smoothstep(1478.,1512.,p.z);
    } else if(g>=167&&g<=169) {
        other=25;weight=1.-smoothstep(1438.,1470.,p.z);
    }
    if(other>=0 && bones[other].zDepth.w>0) {
        b=segment(b,bones[other],weight);
    }
    if(g==9) {
        Bone blade=bones[p.x>0 ? 29:28];
        if(blade.zDepth.w>0) b=segment(b,blade,smoothstep(26.,72.,abs(p.x))*(1.-smoothstep(1315.,1390.,p.z)));
    } else if(g==133||g==134) {
        Bone collar=bones[26+side];
        if(collar.zDepth.w>0) b=segment(b,collar,smoothstep(12.,25.,abs(p.x))*(1.-smoothstep(1320.,1375.,p.z)));
    }
    float front=dot(b.depth,float4(p,1));
    float2 xy=imagePoint(b,p);
    float cut=dot(v.sheet,float4(xy,-front*v.modes.y,1));
    float distance=lensDistance(v,front);
    if(v.perspective.w>0) {
        xy.y+=(v.verticalLens.y-1)*(xy.y-v.verticalLens.x);
        xy=v.perspective.xy+(xy-v.perspective.xy)/distance;
    }
    float2 uv=(xy*v.fit.z+v.fit.xy)/v.dims.xy;
    float3 x=float3(b.baseX.zw,b.depth.x*v.modes.y);
    float3 y=float3(b.side.xy,b.depth.y*v.modes.y);
    float3 z=float3(b.zDepth.xy,b.depth.z*v.modes.y);
    float3 n=float3(a.normal.xyz)*(1.0f/32767);
    // Atlas axes change handedness when mapped to a top-left image.
    float3 world=-(n.x*cross(y,z)+n.y*cross(z,x)+n.z*cross(x,y));
    // Extended arms and near palms can exceed 600 atlas mm in front of
    // the torso. Keep their surfaces distinct in the float depth buffer.
    float4 clip=float4(uv*float2(2,-2)+float2(-1,1),saturate(0.5-front/4096),1);
    // The dedicated back plate exposes the blades and spinal column through
    // the rib cage without turning the person away from their reflection.
    if(v.practice.w>0 && (g==28||g==29||(g>=106&&g<=129))) clip.z*=.19;
    // Keep one person's depth range together. At overlapping pixels the
    // primary wins consistently across all five layers. Up to five rigs fit
    // exactly into the integer range of the half precision material channel.
    clip.z=(clip.z+float(v.actor.x))/float(v.actor.y);
    return {clip*distance,world,v.fit.w<0. ? cut:front,float(v.actor.x*v.actor.z+a.p.w+1),cut};
}
fragment half4 storeSurface(Surface in [[stage_in]]) {
    // Clip *before* depth testing in every layer, so the front of the
    // rib cage cannot hide a section of the heart farther back.
    if(abs(in.cut)>1.) discard_fragment();
    float3 n=normalize(in.normal+float3(0,0,0.0000001));
    if(n.z<0) n=-n;
    return half4(half2(n.xy),half(in.front),half(in.group));
}
vertex float4 canvas(uint id [[vertex_id]]) {
    return float4(float2((id<<1)&2,id&2)*2-1,0,1);
}
constexpr sampler linearTap(coord::normalized,address::clamp_to_edge,filter::linear);
constexpr sampler pixelTap(coord::pixel,address::clamp_to_edge,filter::nearest);
constant float2 rays[8]={float2(1,0),float2(0,1),float2(-1,0),float2(0,-1),
    float2(.707,.707),float2(-.707,.707),float2(-.707,-.707),float2(.707,-.707)};

// The actual projected heart silhouette seeds the diffusion pyramid.
kernel void heartLight(texture2d<half,access::read> heart [[texture(0)]],
                       texture2d<half,access::write> output [[texture(1)]],uint2 p [[thread_position_in_grid]]) {
    float sum=0;
    for(uint y=0;y<4;y++) for(uint x=0;x<4;x++) {
        uint2 q=p*4+uint2(x,y);
        if(q.x<heart.get_width() && q.y<heart.get_height()) {
            half4 piece=heart.read(q);
            if(piece.w>0) sum+=1.;
        }
    }
    output.write(half4(half(sum/16.)),p);
}
constexpr sampler glowTap(coord::normalized,address::clamp_to_zero,filter::linear,mip_filter::linear);
float diffusion(texture2d<half> light,float2 uv,float radius) {
    float lod=log2(max(1.,radius*.25));
    float2 r=radius*.32/(4.*float2(light.get_width(),light.get_height()));
    float val=float(light.sample(glowTap,uv,level(lod)).r)*.36;
    for(int i=0;i<4;i++) val+=.16*float(light.sample(glowTap,uv+r*rays[i+4],level(lod)).r);
    return val;
}

float3 spectral(int g,float3 albedo,float2 img,device const Bone *bones) {
    float3 sky=float3(.19,.69,1.), lemon=float3(1.,.81,.20);
    // Reserve the crown gradient for the cortex. Coloring the overlying
    // bone too makes even the outer table read as exposed brain.
    if(g==166) {
        Bone h=bones[1];
        float2 eyes=h.baseX.xy-161.*h.side.xy+1518.*h.zDepth.xy;
        float height=dot(img-eyes,h.zDepth.xy)/max(.001,dot(h.zDepth.xy,h.zDepth.xy));
        float3 crown=mix(float3(.40,.39,1.),float3(.85,.48,1.),smoothstep(10.,88.,height));
        crown=mix(crown,float3(.99,.94,1),smoothstep(85.,124.,height));
        return mix(albedo,crown,smoothstep(-43.,6.,height));
    }
    if(g==24||g==3||(g>=106&&g<=112)) return mix(albedo,sky,g==3 ? .89:.74);
    if(g==22) return float3(.20,.96,.60);
    if(g==4||g==7||g==8||g==160||g==163) return mix(albedo,lemon,g==8 ? .68:.94);
    if(g==162) return float3(1.,.43,.08);
    if(g==130) return float3(.99,.43,.25);
    if(g==159) return float3(1.,.085,.055);
    return albedo;
}
struct Plate {
    float3 rgb;
    float depth;
    float opacity;
    int id;
};
// Select the actual moving mesh groups, including left and right limbs.
// Region indices are shared with Radiance.swift.
bool targeted(int g,int zone) {
    switch(zone) {
        case 1:return g==20||g==21||(g>=68&&g<=105)||g==155||g==156;
        case 2:return g==18||g==19||g==153||g==154;
        case 3:return g==16||g==17||g==151||g==152;
        case 4:return g==130||g==149||g==150;
        case 5:return g==159||g==130||g==162;
        case 6:return g==141||g==142||g==4||g==7||g==8;
        case 7:return g==14||g==15||(g>=30&&g<=67)||(g>=145&&g<=148);
        case 8:return g==10||g==11||g==143||g==144;
        case 9:return (g>=26&&g<=29)||(g>=133&&g<=140)||g==9;
        case 10:return g==25||g==131||g==132||g==165||g==169;
        case 11:return g==1||g==167||g==168||g==170||g==171;
        case 12:return g==0||g==3||g==4||g==22||g==139||g==140;
        case 13:return g==1||g==166;
        case 14:return true;
        case 15:return g==9||g==28||g==29||g==157||g==158||(g>=106&&g<=129);
        default:return false;
    }
}

int materialID(float encoded,constant View &v) {
    int id=int(encoded)-1-int(v.actor.x*v.actor.z);
    return id>=0 && id<int(v.actor.z) ? id:-1;
}

Plate develop(texture2d<half> layer,float2 p,float scale,device const Bone *bones,constant View &v) {
    float4 c=float4(layer.sample(pixelTap,p));
    int id=materialID(c.w,v);
    if(id<0) return {float3(0),-1000,0,-1};
    float4 material=bones[id].ink;
    if(v.modes.z>0) {
        if(v.practice.w<=0) {
            float2 img=(p-v.fit.xy)/v.fit.z;
            if(id==166 && v.perspective.w>0) {
                img=v.perspective.xy+(img-v.perspective.xy)*lensDistance(v,c.z);
                img.y=v.verticalLens.x+(img.y-v.verticalLens.x)/v.verticalLens.y;
            }
            material.rgb=spectral(id,material.rgb,img,bones);
        }
        else if(id>=106&&id<=112) {
            // Keep only a little sky light on the cervical bone. Muscle
            // remains warm even where it attaches to the base of the skull.
            material.rgb=mix(material.rgb,float3(.57,.81,1.),.24);
        }
    }
    float3 n=float3(c.xy,sqrt(saturate(1-dot(c.xy,c.xy))));
    // Two rings of depth samples darken the interstices and cast local
    // shadows from the nearer portions of each anatomical surface.
    float occ=0;
    for(int i=0;i<8;i++) {
        float radius=i<4 ? 3.2 : 10.;
        float4 q=float4(layer.sample(pixelTap,p+rays[i]*max(1.2,scale*radius)));
        float dz=q.z-c.z;
        float over=dz*n.z+dot(n.xy,rays[i])*radius;
        occ+=materialID(q.w,v)>=0 ? smoothstep(0.6,1.45*radius,over)*(1-smoothstep(20.,66.,dz)) : 0;
    }
    float ao=clamp(1.-occ*0.125,0.45,1.);
    float light=saturate(dot(n,float3(.46,-.59,.66)));
    float fill=saturate(dot(n,float3(-.56,.24,.58)));
    float rim=powr(saturate(1.-n.z),2.6);
    float3 tint=mix(float3(.23,.30,.335),float3(1.09,1.08,1.055),.93*light);
    float depth=clamp(.87+.00135*c.z,.54,1.07);
    float3 rgb=material.rgb*(tint+.14*fill)*ao*depth;
    rgb+=rim*float3(.28,.39,.41)*(.4+.60*ao);
    rgb+=float3(.14,.135,.115)*powr(saturate(dot(n,float3(.27,-.32,.908))),18.)*ao;
    if(v.lamp.w>0) {
        float3 source=float3((v.lamp.xy-p)/scale,v.lamp.z-c.z);
        float3 incidence=normalize(source+float3(.001));
        float cosTheta=dot(-incidence,v.beam.xyz);
        float align=max(cosTheta,-cosTheta*v.field.x);
        float cone=smoothstep(.52-.46*v.field.y*(1.-v.aperture.y),.975,align);
        float strength=1./(1.+dot(source,source)/44000.);
        float lambert=.29+.71*saturate(dot(n,incidence));
        float gain=mix(1.,.30+cone*1.93,v.beam.w);
        float3 gold=float3(1.,.68,.26);
        float transmit=.35+.65*abs(dot(n,incidence));
        rgb+=v.lamp.w*strength*gain*(lambert+.21*rim)*gold*(.16+.67*ao);
        if(targeted(id,15) && v.beam.z<0) {
            float rear=-v.beam.z*v.beam.w;
            rgb+=rear*strength*v.lamp.w*float3(.82,.56,.24)*(.46+rim);
            material.w=mix(material.w,.89,rear);
        }
        rgb+=v.lamp.w*cone*v.beam.w*transmit*float3(.56,.40,.18)/(1.+dot(source,source)/164000.);
    }
    if(v.practice.y>0 && targeted(id,int(v.practice.x))) {
        float gain=v.practice.y;
        rgb+=float3(1.,.66,.22)*gain*(.32+.42*rim+.21*ao);
        material.w=mix(material.w,.95,.72*gain);
    }
    return {rgb,c.z,material.w,id};
}

float marker(float2 p,float2 center,float r) {
    float d=distance(p,center)/r;
    return max(1-smoothstep(.15,.32,d),1-smoothstep(.075,.19,abs(d-1.)));
}
float armCover(float2 p,float4 endpoints,float scale,float2 reach) {
    float2 a=endpoints.xy,d=endpoints.zw-a;
    if(dot(d,d)<4) return 0;
    float t=clamp(dot(p-a,d)/dot(d,d),0.,1.+min(.75,scale*118./length(d)));
    float radius=scale*mix(41.*reach.x,30.*reach.y,saturate(t));
    return 1.-smoothstep(.48*radius,1.09*radius,length(p-(a+t*d)));
}

float axialLight(float2 p,float2 tip) {
    float t=saturate(dot(p,tip)/max(1.,dot(tip,tip)));
    float2 separation=p-t*tip;
    return exp(-dot(separation,separation)/1100.);
}

// Meridional section of the imaginal lens. Keep angular distances in
// display space. Normalising by the skull oval first would change the
// opening angle as the head turned into profile.
float3 throughDome(float3 rgb, float2 p, constant View &v) {
    float power=v.aperture.y*v.lamp.w*v.controls.x;
    if(power<=0.) return rgb;
    float2 fromLens=p-v.dome.xy;
    float height=length(v.dome.zw);
    float2 up=v.dome.zw/height;
    float2 q=float2(dot(fromLens,float2(-up.y,up.x)),dot(fromLens,up));
    float radius=v.aperture.x;
    float3 amber=float3(1.,.715,.32),sun=float3(1.,.94,.76),ice=float3(.66,.93,1.);
    float3 light=0.;

    // The pencil runs straight through the clear dome to its outer surface.
    float2 incident=p-v.pillar.xy;
    float along=(v.lamp.y-p.y)/max(1.,v.lamp.y-v.pillar.y);
    float off=abs(incident.x)/radius;
    float strand=exp(-off*off*1100.)+.32*exp(-powr(abs(off-.055)*77.,2.));
    float response=v.pillar.z, contact=v.pillar.w;
    float column=smoothstep(0.,.28,along)*(1.-smoothstep(mix(.51,.994,contact),1.013,along));
    light+=column*(sun*strand*1.52+amber*.69*exp(-off*off*54.));
    float r=length(incident);
    float energy=contact*mix(.15,1.,response);
    light+=sun*energy*1.78*exp(-r*r/(.023*radius*radius));

    if(q.y>-.18*height || incident.y<0.) {
        // The emergent fan opens from the incident shaft to ±80°.
        float angle=atan2(incident.x,max(.001,-incident.y));
        float opening=v.field.y*mix(.19,1.,response);
        float limit=mix(.04,v.field.w,opening);
        float gap=limit-abs(angle);
        float softness=mix(.05,.017,smoothstep(.8,1.,opening));
        float clip=smoothstep(-softness,softness,gap);
        float feather=exp(-abs(gap)*14.);
        float boundary=exp(-abs(gap)*min(5.5/softness,r*.95));
        float2 local=q/float2(radius,height);
        float rho=length(local);
        // The broad shafts open out. Keep fine filaments at fixed
        // angles so they cannot strobe at the practice clock's 12 Hz.
        float a=angle/mix(.38,1.,v.field.y);
        float rays=powr(.5+.5*cos(20.*a+1.26*sin(7.*a)),3.);
        float silk=powr(.5+.5*cos(53.*angle+1.32*sin(16.*angle)),8.)*smoothstep(38.,128.,r);
        float fine=powr(.5+.5*cos(139.*angle+1.8*sin(27.*angle)),9.)*smoothstep(160.,410.,r);
        float fall=exp(-r/max(5.8*radius,.6*v.dims.y));
        float cone=energy*smoothstep(0.,.06,-incident.y/height)*fall;
        float shine=exp(-abs(rho-1.055)*2.6);
        light+=cone*clip*(sun*(.43+.95*silk)*shine+.10*ice*powr(rays,3.));
        light+=cone*(amber*(clip*(.39+.38*rays+.24*silk)+.21*feather)
                   +sun*(clip*(.52*silk+.51*fine)+1.05*boundary));

        // Transparent spherical cap with a grazing reflection, internal
        // return and two curved window highlights. Leave the anatomy visible.
        float aa=max(.006,1./min(height,radius));
        float seat=smoothstep(-.15,.11,local.y);
        float edge=(1.-rho)/aa;
        float cap=seat*smoothstep(-1.,1.,edge);
        float3 glass=rgb*float3(.73,.83,.91)+float3(.0,.03,.055);
        rgb=mix(rgb,glass,cap*saturate(power)*(.6+.4*smoothstep(.12,.78,rho)));
        float rim=exp(-edge*edge*.64);
        float fresnel=exp(-abs(rho-.98)*16.);
        float refl=exp(-abs(rho-.912)*78.);
        float inner=length((local-float2(.03,-.09))*float2(1.05,1.1));
        float crescent=exp(-abs(inner-1.)*48.)*smoothstep(.15,.82,local.y);
        float caustic=exp(-abs(rho-.96)*100.)*smoothstep(.12,.94,.5+.5*cos(26.*local.x));
        light+=ice*seat*(.32*crescent+1.15*caustic*energy);
        float glint=exp(-powr(abs(local.x-.52)*3.4,2.))+
                    .7*exp(-powr(abs(local.x+.78)*6.,2.));
        light+=seat*(ice*(1.89*rim+.81*fresnel+.11*refl)+
                     (ice*3.2*refl+sun*3.*rim+ice*.95*fresnel)*glint);
    }
    return rgb+(1.-rgb)*(1.-exp(-power*light));
}

fragment float4 composite(float4 position [[position]],
                   texture2d<float> camera [[texture(0)]],
                   texture2d<half> boneLayer [[texture(1)]],
                   texture2d<half> softLayer [[texture(2)]],
                   texture2d<half> lungLayer [[texture(3)]],
                   texture2d<half> muscleLayer [[texture(4)]],
                   texture2d<half> heartLayer [[texture(5)]],
                   texture2d<float> matte [[texture(6)]],
                   texture2d<half> bloom [[texture(7)]],
                   constant View *views [[buffer(0)]],device const Bone *scene [[buffer(1)]]) {
    float2 p=position.xy;
    if(views[0].actor.w) p.x=views[0].dims.x-p.x;
    uint owner=0;
    if(views[0].actor.y>1) {
        // Ignore the empty layers when finding the frontmost participant.
        uint2 at=uint2(p);
        half ids[5]={boneLayer.read(at).w,softLayer.read(at).w,lungLayer.read(at).w,
                     muscleLayer.read(at).w,heartLayer.read(at).w};
        uint first=views[0].actor.y;
        for(int i=0;i<5;i++) if(ids[i]>0) first=min(first,(uint(ids[i])-1)/views[0].actor.z);
        if(first<views[0].actor.y) owner=first;
        else if(views[0].modes.w>0) {
            // Extend halos beyond the mesh, in each participant's own scale.
            float nearest=INFINITY;
            for(uint i=0;i<views[0].actor.y;i++) {
                float d=distance(p,views[i].lamp.xy)/max(.01f,views[i].modes.y);
                if(d<nearest) {nearest=d;owner=i;}
            }
        }
    }
    constant View &v=views[owner];
    device const Bone *bones=scene+owner*v.actor.z;
    float2 img=(p-v.fit.xy)/v.fit.z;
    float2 uv=img/v.dims.zw;
    float2 d=(p-v.dims.xy*.5)/v.dims.y;
    float3 border=float3(.015,.029,.039);
    float3 night=border+float3(.035,.064,.076)*exp(-3.9*dot(d,d));
    // fit.w < 0 reserves the section pass even during a dropped pose.
    if(v.fit.w<0.) {
        if(all(v.sheet.xyz==0.)) return float4(border*.36,1.);
        // There is no camera film, halo or second lamp in a section.
        uint2 at=uint2(p);
        half4 layers[5]={boneLayer.read(at),softLayer.read(at),lungLayer.read(at),
                         muscleLayer.read(at),heartLayer.read(at)};
        float3 light=0.;
        for(int i=0;i<5;i++) {
            if(materialID(layers[i].w,v)<0) continue;
            float2 n=float2(layers[i].xy);
            float rim=smoothstep(.15,1.,dot(n,n));
            float3 jade=mix(float3(.21,.77,.72),float3(.84,1.,.90),rim);
            float3 tint=i==4 ? float3(1.,.64,.22):i==0 ? jade:jade*float3(.63,.81,.92);
            float offset=abs(float(layers[i].z));
            float center=exp(-offset*offset*28.);
            float falloff=1.-smoothstep(.35,1.,offset);
            float diffuse=.73+.27*dot(n,float2(-.6,-.8));
            light+=tint*(i==0||i==4 ? 1.:.61)*diffuse*(.12+falloff+.54*center);
        }
        return float4(border*.36+(1.-exp(-light*1.7))*v.controls.x,1.);
    }
    // Only the light crosses a portrait feed's side margins.
    bool margin=any(uv<0)||any(uv>1);
    if(margin && v.aperture.y*v.lamp.w*v.controls.x<=0.) return float4(border,1);
    bool live=camera.get_width()>1;
    bool hasMask=matte.get_width()>1;
    int mode=int(v.modes.x);
    float3 raw=live && !margin ? camera.sample(linearTap,uv).rgb:night;
    float3 photo=raw*v.controls.y;
    float mm=max(.12,v.modes.y*v.fit.z);
    float mask=hasMask ? 0.:1.;
    if(hasMask && !margin) {
        mask=matte.sample(linearTap,uv).r;
        float2 pitch=1./float2(matte.get_width(),matte.get_height());
        float extra=0;
        for(int i=0;i<8;i++) extra+=matte.sample(linearTap,uv+pitch*rays[i]*(i<4 ? 1.1:1.66)).r;
        mask=.31*mask+.08625*extra;
    }
    float inside=smoothstep(.045,.95,mask);
    float shell=0,inner=1,shade=0;
    if(live && hasMask && !margin) {
        float tight=1,wide=0;
        float2 grad=0;
        for(int i=0;i<8;i++) {
            float2 offset=rays[i]*v.modes.y/v.dims.zw;
            float q=matte.sample(linearTap,uv+offset*6.5).r;
            float w=(matte.sample(linearTap,uv+offset*17.).r+matte.sample(linearTap,uv+offset*33.).r+
                     matte.sample(linearTap,uv+offset*53.).r)/3.;
            tight=min(tight,q); wide+=w;
            grad+=rays[i]*(.42*q+.58*w);
        }
        inner=smoothstep(.3,.94,mask)*mix(.29,1.,smoothstep(.03,.98,tight));
        shell=inside*(.40*(1.-tight)+.60*(1.-wide*.125));
        shade=dot(grad,float2(-.17,.22));
    }
    // The fitted shell sits in front of the interior. Its edge remains
    // opaque. A grazing highlight and broad scattering wrap the silhouette.
    float lum=dot(raw,float3(.26,.63,.11));
    float3 cool=float3(.43,.70,.73);
    float3 glass=float3(.038,.083,.109)+cool*(.030+.103*shade+.12*shell);
    float3 skin=mode==2 ? glass : glass+(.60*photo+.18*lum)*float3(.65,.77,.79);
    if(mode==1) skin=photo;
    float3 room=mode==1 ? photo:night;
    if(!hasMask && mode!=2) {room=photo;skin=photo;}
    if(!live) {skin=night;room=night;}
    float3 rgb=margin && mode!=2 ? night:mix(room,skin,inside);
    if(live && v.controls.x<=0 && mode!=2) rgb=raw;
    if(v.controls.x>0 && inside>0 && !margin) {
        Plate b=develop(boneLayer,p,mm,bones,v);
        Plate o=develop(softLayer,p,mm,bones,v);
        Plate l=develop(lungLayer,p,mm,bones,v);
        Plate m=develop(muscleLayer,p,mm,bones,v);
        Plate h=develop(heartLayer,p,mm,bones,v);
        bool arm=(b.id>=10 && b.id<=15)||(b.id>=30 && b.id<=67)||
                 m.id==135||m.id==136||(m.id>=143&&m.id<=148);
        float cover=live ? max(armCover(img,v.leftArm,v.modes.y,v.coverReach.xy),
                               armCover(img,v.rightArm,v.modes.y,v.coverReach.zw)):0.;
        float transmission=saturate(v.controls.x*inner*(1.-.76*cover));
        float3 ground=live ? mix(skin,glass,mode==1 ? .43:.58) : night;
        float tissue=max(o.opacity,l.opacity);
        float3 structure=ground;
        if(b.opacity>0) structure=mix(structure,b.rgb,b.opacity);
        if(v.practice.w>0) {
            // These passes belong to the scalp in Back. The rear belly is
            // visible through the vault, with a separate translucent galea.
            if(o.opacity>0) {
                float nearSide=smoothstep(-.35,.65,bones[1].depth.y);
                structure=mix(structure,o.rgb,o.opacity*mix(.78,1.,nearSide));
            }
            if(l.opacity>0) {
                float3 pearl=mix(l.rgb,float3(.99,.96,.87)*length(l.rgb)*.62,.5);
                structure=mix(structure,pearl,l.opacity*(o.opacity>0 ? .42:1.));
            }
        } else {
            // Transparent lungs and diaphragm enclose the airways.
            if(o.opacity>0) {
                float occlusion=b.depth>o.depth ? .68:1.;
                // Near the vault silhouette the ray travels farther through
                // the skull. Keep the folds visible under thin, face-on bone.
                if(o.id==166 && b.id==1)
                    occlusion*=1.-.55*smoothstep(16.,42.,b.depth-o.depth);
                structure=mix(structure,o.rgb,o.opacity*occlusion);
            }
            if(l.opacity>0) {
                float occlusion=max(o.depth,b.depth)>l.depth ? .38:1.;
                structure=mix(structure,l.rgb,l.opacity*occlusion);
            }
            if(b.depth>o.depth && b.opacity>0 && tissue>0) {
                structure=mix(structure,b.rgb,b.opacity*.39);
            }
        }
        if(m.opacity>0) {
            float w=m.opacity*(m.depth<b.depth ? .57:1.);
            if(v.practice.w>0) {
                if(b.id==28||b.id==29||(b.id>=106&&b.id<=129)) w*=.33;
                if(m.id==173 && o.opacity>0) w*=mix(.74,.29,smoothstep(-.35,.65,bones[1].depth.y));
                if((m.id==133||m.id==134)&&b.id==1) w*=.82;
            }
            if(v.lamp.w>0) m.rgb=mix(m.rgb,float3(.45,.64,.66)*length(m.rgb),.47);
            structure=mix(structure,m.rgb,w);
        }
        if(o.id==5 && v.lamp.w>0) {
            float value=length(o.rgb)*.69;
            structure=mix(structure,float3(1,.44,.105)*value,.72);
        }
        if(h.opacity>0) {
            float front=b.depth>h.depth ? b.opacity:0.;
            if(v.lamp.w>0) {
                float value=clamp(dot(h.rgb,float3(.50,.35,.15))/(1.+v.beam.w*max(0.,v.beam.z)*.88),0.,1.);
                float3 ember=mix(float3(.80,.105,.016),float3(1.11,.65,.14),smoothstep(.21,.96,value));
                float3 travel=float3((p-v.lamp.xy)/mm,h.depth-v.lamp.z);
                float density=exp(-dot(travel,travel)/3500.);
                float3 lit=mix(ember,float3(1.13,1.08,.82),saturate(.62*density+.77*smoothstep(.70,1.35,value*1.32)));
                lit=mix(h.rgb,lit,smoothstep(0.,.75,v.lamp.w));
                structure=mix(structure,lit,.99-.19*front);
            } else {
                structure=mix(structure,h.rgb,h.opacity*(1.-.61*front));
            }
        }
        float visible=max(max(tissue,b.opacity),max(h.opacity,m.opacity));
        float3 innerLight=structure;
        if(visible>0) {
            // Scatter over a small radius in physical space, not fixed display pixels.
            float3 scatter=0; float weight=0;
            for(int i=0;i<8;i++) {
                float2 q=p+rays[i]*clamp(mm*(i<4 ? 1.2:2.8),1.,9.);
                float4 j=float4(boneLayer.sample(pixelTap,q));
                int id=materialID(j.w,v);
                if(id>=0 && abs(j.z-b.depth)<32.) {
                    scatter+=bones[id].ink.rgb*(.43+.24*sqrt(saturate(1.-dot(j.xy,j.xy))));
                    weight+=1;
                }
            }
            if(weight>0) innerLight=mix(structure,scatter/weight,.095*b.opacity);
            float skinFilm=live ? (mode==2 ? .055:mode==1 ? .27:.18) : 0;
            float3 film=mode==2 ? glass : photo;
            float3 interior=mix(innerLight,film,skinFilm);
            if(live && mode!=2) interior*=.94+.17*lum;
            if(live && mode==2) interior+=float3(.016,.038,.044)*clamp(shade+shell,0.,1.);
            if(arm) transmission=v.controls.x*inner*(1.-.25*cover);
            rgb=mix(rgb,interior,transmission);
        }
        if(live && hasMask) rgb+=shell*float3(.105,.18,.20)*(mode==1 ? .30:1.)*v.controls.x;
    }
    if(v.lamp.w>0 && v.controls.x>0) {
        float2 dir=(p-v.lamp.xy)/mm;
        float radius=length(dir);
        float2 uvB=p/(4.*float2(bloom.get_width(),bloom.get_height()));
        float edge=diffusion(bloom,uvB,12.*mm);
        float glow=diffusion(bloom,uvB,48.*mm);
        float fog=diffusion(bloom,uvB,125.*mm);
        float strength=v.controls.x*v.lamp.w;
        float core=exp(-radius*radius/3800.);
        float aura=exp(-radius*radius/42900.);
        float angle=atan2(dir.y,dir.x);
        float rays1=powr(.5+.5*cos(angle*34.+1.31*sin(angle*7.)),8.);
        float rays2=powr(.5+.5*cos(angle*78.+2.*sin(angle*13.)),9.);
        float beams=(.163*rays1+.078*rays2)*exp(-radius/182.)*smoothstep(32.,69.,radius);
        float3 gold=float3(1.,.65,.18);
        float3 jade=v.modes.z>0 ? float3(.035,.89,.43):float3(.83,.39,.14);
        // Integrate the light along its projected axis. Its 3D incidence
        // above distinguishes light leaving the chest from a rearward ray.
        float span=length(v.beam.xy);
        float2 ray=v.beam.xy/max(.001,span);
        float t=dot(dir,ray);
        float along=max(t,-t*v.field.x);
        float side=length(dir-t*ray);
        float fanning=v.field.y*(1.-v.aperture.y);
        float width=14.+max(0.,along)*(.104+.52*fanning);
        float veil=exp(-side*side/(width*width))*smoothstep(0.,40.,along);
        veil*=exp(-max(along,0.)/(465.*max(.15,span)))*smoothstep(.07,.42,span);
        float spread=exp(-radius*radius/11950.)*(.60+.36*v.beam.z);
        float amount=mix(spread,veil,smoothstep(.02,.45,span))*v.beam.w;
        amount*=1.-v.aperture.y*smoothstep(0.,30.,t);
        float3 radiance=gold*(edge*.135+glow*.29+core*.27+beams*.72+amount*.50)+jade*(fog*.39+aura*.19);
        if(v.field.x>0) {
            // During Dome the new incident shaft replaces the entire upper
            // column, even when the body bends across the screen.
            float column=axialLight(dir,(v.axis.zw-v.lamp.xy)/mm);
            if(p.y<v.lamp.y && v.aperture.y<1.)
                column=mix(axialLight(dir,(v.axis.xy-v.lamp.xy)/mm),column,v.aperture.y);
            radiance+=float3(.87,.88,.60)*v.field.x*column*mix(.085,.29,v.pillar.z);
        }
        if(v.field.z>0) {
            float open=v.field.z;
            float2 vertical=(v.axis.xy-v.axis.zw)/mm;
            float scale=clamp(length(vertical),480.,1150.);
            float2 up=vertical/max(.5,length(vertical));
            float2 at=dir+up*(scale*.47);
            float u=dot(at,float2(up.y,-up.x)),y=dot(at,up)/scale;
            float distance=abs(u)/scale;
            float loop=length(float2((distance-.222*open)/(.027+.219*open),y/(.60+.386*open)));
            float envelope=exp(-7.*(loop-1.)*(loop-1.));
            float silk=exp(-49.*(loop-1.)*(loop-1.));
            float inner=length(float2((distance-.162*open)/(.029+.168*open),y/(.56+.373*open)));
            float returnLight=exp(-70.*(inner-1.)*(inner-1.));
            float threads=powr(.5+.5*cos(79.*loop+3.*y),4.);
            // Keep a dim outline to follow. The fine return current appears
            // as the same axis that opened the lens comes to rest.
            radiance+=open*(jade*mix(.09,.24,v.pillar.z)*envelope
                         +v.pillar.z*(float3(.67,.89,.73)*silk*(.082+.039*threads)
                         +float3(.75,.80,.49)*.075*returnLight));
        }
        // Attenuate toward the edge of the real silhouette, but allow the
        // optical bloom to scatter into the space immediately around it.
        float insideWeight=live ? .51+.49*inside:1.;
        // Keep the pulse near the source. Never flicker the entire scene.
        radiance+=gold*(.26*core+.10*glow)*v.fit.w;
        rgb+=radiance*strength*insideWeight*(1.-.77*saturate(rgb));
        float3 shoulder=max(rgb-.71,0.);
        rgb=min(rgb,.71)+.29*(1.-exp(-shoulder/.29));
        if(margin) rgb=mix(border,rgb,v.aperture.y);
        rgb=throughDome(rgb,p,v);
    }
    if(any(v.palms!=0.)) {
        float2 span=v.palms.zw-v.palms.xy;
        float t=saturate(dot(p-v.palms.xy,span)/max(.01,dot(span,span)));
        float r=length(p-v.palms.xy-t*span)/mm;
        rgb+=float3(.94,.70,.31)*(.18*exp(-r*r/500.)+.28*exp(-r*r/38.))*v.controls.x;
    }
    if(v.controls.z>0) {
        float r=v.controls.w*7./v.fit.z;
        float a=max(marker(img,v.shoulders.xy,r),marker(img,v.midline.zw,r*.72));
        float b=max(marker(img,v.shoulders.zw,r),marker(img,v.midline.xy,r*.72));
        rgb=mix(rgb,float3(1,.76,.25),a);
        rgb=mix(rgb,float3(.14,1,.85),b);
    }
    return float4(saturate(rgb),1);
}

// Registration view. Render a small bounding quad per residual/segment,
// keeping the full-resolution composite free of per-landmark loops.
struct CheckLine {
    float4 position [[position]];
    float2 local;
    float2 info [[flat]];
};
vertex CheckLine checkVertex(uint i [[vertex_id]],uint item [[instance_id]],
                             constant View &v [[buffer(0)]],constant float4 *pairs [[buffer(1)]]) {
    float4 a=pairs[2*item];
    float type=pairs[2*item+1].x;
    float2 start=a.xy*v.fit.z+v.fit.xy;
    float2 delta=(a.zw-a.xy)*v.fit.z;
    float span=length(delta);
    float2 axis=span>.001 ? delta/span:float2(1,0);
    // Keep nearby eye, nose and mouth marks distinct in a full-body view.
    float density=clamp(v.modes.y*v.fit.z*1.70,1.,max(1.,v.controls.w));
    float radius=(type==0 ? 3.5:9.)*density;
    float2 local=float2((i&1)!=0 ? span+radius:-radius,(i&2)!=0 ? radius:-radius);
    float2 point=start+local.x*axis+local.y*float2(-axis.y,axis.x);
    float2 ndc=1.-2.*point/v.dims.xy;
    if(!v.actor.w) ndc.x=-ndc.x;
    return {float4(ndc,0,1),local/density,float2(span/density,type)};
}
fragment float4 checkInk(CheckLine in [[stage_in]]) {
    float2 p=in.local;
    float len=in.info.x;
    float r=distance(p,float2(clamp(p.x,0.,len),0.));
    float d=length(p-float2(len,0));
    float3 aqua=float3(.29,1.,.85), honey=float3(1.,.72,.23);
    if(in.info.y==3) {
        float dash=1.-smoothstep(3.,4.,fmod(max(0.,p.x),6.));
        return float4(honey,.94*dash*(1.-smoothstep(.6,1.6,r)));
    }
    if(in.info.y==4) {
        float edge=min(r-1.1,min(d,length(p))-2.7);
        return float4(mix(aqua,float3(.015,.06,.07),smoothstep(-.5,.35,edge)),
                      1.-smoothstep(.3,1.5,edge));
    }
    if(in.info.y==0) {
        return float4(d<1.6 ? aqua:mix(aqua,float3(.02,.07,.08),smoothstep(.4,1.4,r)),
                      max(.8*(1.-smoothstep(.65,1.65,r)),1.-smoothstep(1.2,2.15,d)));
    }
    if(in.info.y==2) {
        float cross=min(abs(p.x),abs(p.y));
        float l=length(p);
        float edge=min(max(cross-.74,l-5.),abs(l-5.)-.55);
        return float4(mix(float3(.015,.055,.07),aqua,1.-smoothstep(0.,.8,edge)),1.-smoothstep(.45,1.6,edge));
    }
    float ring=abs(length(p)-5.);
    float edge=min(ring-0.87,d-2.12);
    float a=max(1.-smoothstep(.05,1.5,edge),.70*(1.-smoothstep(.45,1.45,r)));
    float3 base=mix(float3(.04,.075,.09),honey,.72*(1.-smoothstep(.15,.67,r)));
    base=mix(base,honey,1.-smoothstep(.46,1.4,ring));
    return float4(mix(base,aqua,1.-smoothstep(1.6,2.55,d)),a);
}

// Study uses the original, unposed atlas. Keep depth within each layer, but
// allow the highlighted object to be seen through overlying bones.
struct StudyCamera {
    float4 centerRadius;
    float4 angles;    // yaw, pitch, x and y clip scales
    float4 flags;     // highlight, joint neighborhood, overview, crop radius
    float2 pan;
};
struct StudyOut {
    float4 pos [[position]];
    float3 normal;
    float3 local;
};
vertex StudyOut studyProject(uint i [[vertex_id]], device const Vertex *v [[buffer(0)]],
                             constant StudyCamera &cam [[buffer(1)]]) {
    float3 local=(float3(v[i].p.xyz)/16.0-cam.centerRadius.xyz)/cam.centerRadius.w;
    float a=cam.angles.x, b=cam.angles.y;
    // The signed horizontal scale handles reflection after computing depth.
    float3 right=float3(cos(a),sin(a),0);
    float3 depth=float3(-sin(a),cos(a),0);
    float3 up=float3(0,0,1)*cos(b)+depth*sin(b);
    depth=cross(up,right);
    float3 p=float3(dot(local,right),dot(local,up),dot(local,depth));
    float3 n=float3(v[i].normal.xyz)/32767.0;
    StudyOut out;
    out.pos=float4(p.xy*cam.angles.zw+cam.pan,0.74-0.48*cam.flags.x+0.22*p.z*rsqrt(4.0+p.z*p.z),1);
    out.normal=float3(sign(cam.angles.z)*dot(n,right),dot(n,up),-dot(n,depth));
    out.local=p;
    return out;
}
fragment float4 studyLight(StudyOut in [[stage_in]], constant StudyCamera &cam [[buffer(1)]]) {
    float distance=length(in.local);
    float3 n=normalize(in.normal+float3(0,0,1e-6));
    float edge=pow(1.0-saturate(abs(n.z)),2.4);
    float diffuse=saturate(dot(n,normalize(float3(-.42,.62,.7))))*.72+.24;
    float3 rgb;
    if(cam.flags.x>0.5) {
        float focus=cam.flags.y>0 ? 1.0-smoothstep(0.46,1.14,distance) : 1.0;
        float3 ivory=mix(float3(.52,.235,.047),float3(1.0,.864,.565),diffuse);
        float sheen=pow(saturate(dot(n,normalize(float3(-.21,.36,1)))),18.0);
        rgb=mix(float3(.21,.32,.35)*diffuse,ivory+.18*sheen+float3(.3,.25,.15)*edge,focus);
        if(cam.flags.y>0 && distance>1.18) discard_fragment();
    } else {
        rgb=(float3(.24,.36,.40)*diffuse+float3(.11,.23,.22)*edge);
        if(cam.flags.z<.5) {
            // In a superior view of the foot the skull must not cover the ankle.
            if(distance>cam.flags.w) discard_fragment();
            rgb*=1.0-smoothstep(cam.flags.w*.68,cam.flags.w,distance);
        }
    }
    return float4(rgb,1);
}

// Practice map. The same fragment controls both the visible material and the
// pick ID, including cropped articulations and overlaps between small bones.
struct MapCamera {
    float4 right, up, depth, frame;
};
struct MapOut {
    float4 pos [[position]];
    float3 normal;
    float3 point;
    uint slot [[flat]];
    uint articulation [[flat]];
};
struct MapJoint { float4 focus; uint id; };
struct MapPaint {
    float4 color [[color(0)]];
    ushort id [[color(1)]];
};

vertex MapOut mapProject(uint i [[vertex_id]], uint slot [[instance_id]],
                         device const Vertex *v [[buffer(0)]],
                         constant MapCamera &cam [[buffer(1)]]) {
    float3 point=float3(v[i].p.xyz)/16.0;
    float3 local=point-float3(0,-90,775);
    float3 n=float3(v[i].normal.xyz)/32767.0;
    float2 projected=float2(dot(local,cam.right.xyz),dot(local,cam.up.xyz));
    // Keep the non-selectable skeleton behind all articulation fragments.
    float depth=(slot==0 ? .75:.25)+dot(local,cam.depth.xyz)*.00022;
    MapOut out;
    out.pos=float4(projected*cam.frame.xy+cam.frame.zw,depth,1);
    out.normal=float3(dot(n,cam.right.xyz),dot(n,cam.up.xyz),-dot(n,cam.depth.xyz));
    out.point=point;
    out.slot=slot;
    out.articulation=uint(cam.depth.w);
    return out;
}

fragment MapPaint mapLight(MapOut in [[stage_in]], device const float4 *palette [[buffer(0)]],
                           device const MapJoint *links [[buffer(1)]]) {
    uint id=in.slot;
    if(in.articulation && id) {
        id=0;
        float best=INFINITY;
        // Only consider joints that actually use this triangle. Where their
        // neighborhoods overlap split the shared bone at the 3D midpoint.
        for(uint j=in.slot;links[j].id!=0;j++) {
            float4 joint=links[j].focus;
            float3 d=in.point-joint.xyz;
            float r2=dot(d,d);
            if(r2<best && r2<joint.w*joint.w*.36) {
                best=r2;
                id=links[j].id;
            }
        }
        if(!id || palette[id].w<0) discard_fragment();
    }
    float4 ink=palette[id];
    float3 n=normalize(in.normal+float3(0,0,1e-6));
    float key=saturate(dot(n,normalize(float3(-.42,.57,.72))));
    float edge=pow(1.-saturate(abs(n.z)),2.7);
    float sheen=pow(saturate(dot(n,normalize(float3(-.21,.31,1)))),24.);
    float3 rgb=ink.rgb*(.51+.55*key+.15*edge)+.055*sheen;
    if(ink.w>0) rgb=mix(rgb,float3(1.,.95,.76),.24+.55*edge);
    return {float4(saturate(rgb),1),ushort(id)};
}

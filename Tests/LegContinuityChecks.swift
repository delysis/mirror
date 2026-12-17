import CoreVideo
import simd

extension PairedProjection {
    // Synthetic fixtures have a known anchor at each shoulder midpoint.
    init?(_ front:PoseFrame,_ side:PoseFrame,offset:Float,scales:V2) {
        func lens(_ frame:PoseFrame,_ k:Float)->Lens? {
            guard let optics=frame.optics,let a=BodyAxes(frame).chest.middle else {return nil}
            return Lens(anchor:a,principal:optics.center,focal:optics.focal,scale:k)
        }
        self.init(front,side,offset:offset,mac:lens(front,scales.x),phone:lens(side,scales.y))
    }
}

/// Two independent projections of an articulated leg. Feed each through its
/// ordinary monocular builder before merging, including the ankle-only case.
func checkLegContinuity() {
    typealias P=CameraPoint
    enum Input {case good, kneeLost, ankleLost, split, occluded, expired, phoneLost, macLost, badKnee, badAnkle}
    let width=1280,height=720
    var image:CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,nil,&image)==0)
    let chest=P(0,-77,1315),lateral=P(1,0,0)
    var missing=0,detached=0
    var error=V4.zero
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1,name=i==0 ? "right_":"left_"
        let hip=P(87*sign,-80,811),knee=P(73*sign,-82,374),ankle=EndAtlas.ankle[i]
        let offset=sign*Float.pi/2
        var last:SharedBody?,tick=0
        func step(_ input:Input,angle:Float=0.65,yaw:Float=0,rise:Float=0) {
            tick+=1
            let q=Bone.rotation(0,yaw,0)
            let upper=(q*simd_quatf(angle:-angle,axis:lateral)).act(knee-hip)
            let lower=(q*simd_quatf(angle:angle*0.75,axis:lateral)).act(ankle-knee)
            func lens(_ phone:Bool)->(Rig,PoseFrame) {
                let lost=phone ? input == .phoneLost:input == .macLost
                let k:Float=phone ? 0.31:0.38
                let origin=P(640,165-rise*k,0)
                let rotation=simd_quatf(angle:phone ? -offset:0,axis:P(0,1,0))
                let basis=Bone.basis(rotation*q,P(repeating:k),pivot:chest,target:origin,scale:k)
                var rig=Rig(scale:k)
                for id in [0,113,122,130] {rig.transforms[id]=basis}
                var joints=[String:Landmark](),ends=ExtremityPose()
                func mark(_ part:String,_ p:P) {
                    joints[name+part]=Landmark(x:Double(p.x)/Double(width),y:Double(p.y)/Double(height),confidence:0.97)
                }
                if !lost {
                    let root=basis.camera(hip,k)
                    let joint=root+rotation.act(upper)*k
                    let end=joint+rotation.act(lower)*k
                    mark("hip",root)
                    let hidden=input == .occluded || input == .expired
                    if !hidden && input != .kneeLost && !(input == .split && phone) {
                        mark("knee",joint+(input == .badKnee && !phone ? P(345,-95,0)*k:.zero))
                    }
                    if !hidden && input != .ankleLost && !(input == .split && !phone) {
                        mark("ankle",end+(input == .badAnkle && phone ? P(-405,-200,0)*k:.zero))
                        ends.feet[i] = .init(direction:V2(38*sign,55))
                    }
                    let map=PoseMap(frameSize:V2(Float(width),Float(height)),joints:joints,extremities:ends)
                    let heading=yaw+(phone ? offset:0)
                    rig.leg(map,i,sign,heading)
                    rig.attachExtremities(map,yaw:heading)
                }
                return (rig,PoseFrame(pixelBuffer:image!,time:Double(tick)/30,personCount:lost ? 0:1,
                                      joints:joints,extremities:ends))
            }
            let (a,f)=lens(false),(b,g)=lens(true)
            let single:Bool?=input == .macLost ? true:input == .phoneLost ? false:nil
            guard let body=SharedBody(a,b,front:f,other:g,frontBody:input != .macLost,
                                      sideBody:input != .phoneLost,offset:offset,head:nil,plate:.whole,
                                      shape:nil,headFactor:1,trim:Trim(),previous:last,onlyPhone:single)
            else {fatalError("Leg replay lost model")}
            last=body
            for phone in [false,true] {
                let rig=body.view(phone:phone),k=rig.scale,t=rig.transforms
                let thigh=t[16+i],shin=t[18+i],foot=t[20+i]
                if input == .expired {
                    precondition(!thigh.active && !shin.active && !foot.active &&
                        (0..<19).allSatisfy{!t[68+19*i+$0].active},"Stale leg survived an extended loss")
                    continue
                }
                for (a,b,p) in [(t[130],thigh,hip),(thigh,shin,knee),(shin,foot,ankle)] where b.active {
                    if !a.active || simd_distance(a.camera(p,k),b.camera(p,k))>0.01 {detached+=1}
                }
                guard thigh.active && shin.active && foot.active else {missing+=1;continue}
                let u=(thigh.camera(knee,k)-thigh.camera(hip,k))/k
                let v=(shin.camera(ankle,k)-shin.camera(knee,k))/k
                precondition(abs(simd_length(u)-simd_length(upper))<0.01 &&
                             abs(simd_length(v)-simd_length(lower))<0.01,"Leg length changed")
                let r=simd_quatf(angle:phone ? -offset:0,axis:P(0,1,0))
                let expectedY=165+(r.act(q.act(hip-chest)).y-rise)*k
                precondition(abs(thigh.camera(hip,k).y-expectedY)<1,"Leg did not follow the airborne pelvis")
                let drift=max(simd_distance(u,r.act(upper)),simd_distance(u+v,r.act(upper+lower)))
                let index:Int
                switch input {
                case .good:index=0
                case .macLost,.phoneLost:index=1
                case .badKnee,.badAnkle:index=2
                default:index=3
                }
                error[index]=max(error[index],drift)
            }
        }
        for _ in 0..<10 {step(.good)}
        for input:Input in [.phoneLost,.macLost,.kneeLost,.split,.ankleLost,.occluded] {
            for n in 1...14 {
                let t=sin(Float(n)*Float.pi/14)
                let bend:Float=input == .occluded ? 0:0.35*t
                step(input,angle:0.65+bend,yaw:0.12*t)
            }
            if input == .occluded {
                step(.occluded);step(.occluded)
                for _ in 0..<8 {step(.expired)}
            }
            for _ in 0..<10 {step(.good)}
        }
        for input:Input in [.badKnee,.badAnkle] {
            step(input)
            for _ in 0..<10 {step(.good)}
        }
        // Real spring upward and return, then a larger independent bend.
        for n in 1...32 {
            let phase=Float(n)*Float.pi/16
            step(.good,angle:0.65-0.57*sin(phase),yaw:0.15*sin(phase),rise:max(0,sin(phase))*190)
        }
    }
    print("Leg replay • missing",missing,"detached",detached,"peak position errors",error)
    precondition(missing==0 && detached==0 && error.max()<55,"Leg continuity")
    checkLegCrop(image!,crossing:false)
    checkLegCrop(image!,crossing:true)
    for support in LegSupport.allCases {checkBentLegReturn(image!,support:support)}
}

private enum LegSupport:CaseIterable {
    case local, parallel, split, delayed, longShin, shortShin
    var outlier:Bool {self == .longShin || self == .shortShin}
}

// A crouch puts the hip and ankle at the same depth. The profile can
// lose its ankle to occlusion even though both full-reach solutions of
// the frontal ray are inside the image. Neither proves a straight leg.
private func checkBentLegReturn(_ image:CVPixelBuffer,support:LegSupport) {
    let paired=support != .local
    typealias P=CameraPoint
    let size=V2(1280,720),center=size*0.5,focal:Float=910,range:Float=2600
    let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
    let k=focal/range
    var worst=V2.zero
    for i in 0...1 {
        let s:Float=i==0 ? -1:1,name=i==0 ? "right_":"left_",offset=s*Float.pi/2
        let root=P(s*87,-80,811),mid=P(s*73,-82,374),end=EndAtlas.ankle[i]
        let hip=P(s*87,0,504),span:Float=470,ankle=hip+P(0,span,0)
        let a=simd_distance(root,mid),b=simd_distance(mid,end)
        let y=(a*a-b*b+span*span)/(2*span)
        let knee=hip+P(0,y,-sqrt(a*a-y*y))
        var previous:SharedBody?
        for tick in 0...(support.outlier ? 25:1) {
            func lens(_ phone:Bool)->(Rig,PoseFrame) {
                let yaw=phone ? offset:0
                let rotate=simd_quatf(angle:-yaw,axis:P(0,1,0))
                let origin=P(center.x,center.y,0)
                var rig=Rig(scale:k),joints=[String:Landmark]()
                func mark(_ key:String,_ point:P) {
                    let p=rotate.act(point)
                    let uv=(center+V2(p.x,p.y)*(focal/(range+p.z)))/size
                    precondition(uv.min()>0 && uv.max()<1)
                    joints[key]=Landmark(x:Double(uv.x),y:Double(uv.y),confidence:0.95)
                }
                for sign:Float in [-1,1] {
                    let key=sign<0 ? "right_":"left_"
                    mark(key+"shoulder",P(160*sign,0,0))
                    if !paired || key != name {mark(key+"hip",P(87*sign,0,504))}
                    if paired && key != name {
                        let reflect=P(-1,1,1)
                        mark(key+"knee",knee*reflect)
                        let bad=phone && tick==1 && support.outlier
                        let error:Float = support == .longShin ? 300:-300
                        mark(key+"ankle",ankle*reflect+P(0,0,bad ? error:0))
                    }
                }
                // The torso is known. Start without any leg history, then
                // return just the ankle. Without a local hip, an old or
                // displaced opposite ankle cannot supply its depth.
                rig.transforms[0]=Bone.basis(rotate*Bone.rotation(0,0,.pi/2),P(repeating:k),
                    pivot:P(0,-77,1315),target:origin,scale:k)
                rig.transforms[130]=Bone.basis(rotate*Bone.rotation(0,0,0.65),P(repeating:k),
                    pivot:root,target:origin+rotate.act(hip)*k,scale:k)
                if tick>0 && !phone {
                    mark(name+"ankle",support == .split ? ankle-P(0,180,0):ankle)
                    rig.leg(PoseMap(frameSize:size,joints:joints),i,s,yaw)
                }
                let skew:Double=phone && support == .delayed ? 0.080:0
                return (rig,PoseFrame(pixelBuffer:image,time:Double(tick)/30+skew,personCount:1,
                                      joints:joints,optics:optics))
            }
            let (mac,front)=lens(false),(phone,side)=lens(true)
            guard let body=SharedBody(mac,phone,front:front,other:side,frontBody:true,sideBody:true,
                    offset:offset,head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:previous)
            else {fatalError("Lost bent leg model")}
            previous=body
            let t=body.view(phone:false).transforms,upper=t[16+i],lower=t[18+i]
            if tick==0 || support == .split || support == .delayed || (tick==1 && support.outlier) {
                precondition(!upper.active && !lower.active,"Copied an incompatible opposite leg")
                continue
            }
            let start=upper.camera(root,k)
            precondition(upper.active && lower.active && simd_distance(start,t[130].camera(root,k))<0.01 &&
                         simd_distance(upper.camera(mid,k),lower.camera(mid,k))<0.01,"Disconnected leg")
            let e=V2(simd_distance((upper.camera(mid,k)-start)/k,knee-hip),
                     simd_distance((lower.camera(end,k)-start)/k,ankle-hip))
            worst=simd_max(worst,e)
        }
    }
    if support == .split || support == .delayed {return}
    if paired {precondition(worst.max()<2,"Bilateral return lost depth")}
    print("Bent leg return •",support,"peak knee and ankle errors",worst)
    precondition(worst.max()<100,"An occluded knee became a straight leg")
}

/// The side camera crops the ankle, then both knee and ankle as the
/// trailing leg extends. Preserve the bend direction despite both possible
/// shins ending on exactly the same front pixel.
private func checkLegCrop(_ image:CVPixelBuffer,crossing:Bool) {
    typealias P=CameraPoint
    let size=V2(1280,720),center=size*0.5,focal:Float=910
    let calibrated=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
    var worst:Float=0,step:Float=0
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1,offset = -sign*Float.pi/2
        let root=P(sign*87,-80,811),mid=P(sign*73,-82,374),end=EndAtlas.ankle[i]
        let name=i==0 ? "right_":"left_"
        let hip=P(sign*87,40,465)
        // A modest pelvic turn and a thigh swinging from forward to back
        // take the knee through tangency while the side camera is cropped.
        let basis=Bone.rotation(0,crossing ? -sign*0.20:0,0)
        var last:Rig?,priorError=P.zero
        var clippedKnee=0,clippedFoot=0
        for tick in 0...64 {
            let t=max(0,sin(Float.pi*Float(tick)/64))
            let a=crossing ? -0.66+1.45*t:0.25+0.64*t
            let b=crossing ? 1.38:a+0.59
            let knee=hip+P(0,cos(a),sin(a))*simd_distance(root,mid)
            let ankle=knee+P(0,cos(b),sin(b))*simd_distance(mid,end)
            let ranges=crossing ? V2(3400,1700+800*max(0,1-2*t)):V2(2400,2900-1350*t)
            func lens(_ phone:Bool)->(Rig,PoseFrame) {
                let distance=phone ? ranges.y:ranges.x
                let r=simd_quatf(angle:phone ? -offset:0,axis:P(0,1,0))
                let y:Float=crossing ? 300:350
                var joints=[String:Landmark]()
                var evidence=Rig(scale:1)
                func observe(_ key:String,_ point:P)->Bool {
                    let p=r.act(point)+P(0,y,distance)
                    let xy=(center+V2(p.x,p.y)*(focal/p.z))/size
                    guard xy.min()>=0 && xy.max()<=1 else {return false}
                    joints[key]=Landmark(x:Double(xy.x),y:Double(xy.y),confidence:0.96)
                    return true
                }
                for side:Float in [-1,1] {
                    _=observe(side<0 ? "right_shoulder":"left_shoulder",P(side*160,0,0))
                }
                _=observe(name+"hip",hip)
                // For three frames neither lens sees a knee. The front
                // ankle must remain on the same side of the carried bend.
                let gap = !crossing && !phone && (31...33).contains(tick)
                let seen = !gap && observe(name+"knee",knee)
                let foot=observe(name+"ankle",ankle)
                if phone {
                    if !seen {clippedKnee+=1}
                    if !foot {clippedFoot+=1}
                } else {precondition((gap || seen) && foot)}
                // The local rig has image coordinates only. Never hand the
                // solver the hidden 3D component of a measured endpoint.
                func measured(_ key:String)->P {
                    let j=joints[name+key]!
                    let xy=(V2(Float(j.x),Float(j.y))*size-center)*(distance/focal)
                    return r.inverse.act(P(xy.x,xy.y-y,0))
                }
                if seen {
                    evidence.transforms[16+i]=Bone.link(root,mid,hip,measured("knee"),basis:basis,width:1,scale:1)
                    if foot {
                        evidence.transforms[18+i]=Bone.link(mid,end,measured("knee"),measured("ankle"),
                                                          basis:basis,width:1,scale:1)
                    }
                }
                var frame=PoseFrame(pixelBuffer:image,time:Double(tick)/30,personCount:1,joints:joints)
                frame.optics=calibrated
                return (evidence,frame)
            }
            let (front,f)=lens(false),(side,g)=lens(true)
            let pair=PairedProjection(f,g,offset:offset,scales:V2(repeating:focal)/ranges)!
            var rig=Rig(scale:1)
            rig.transforms[130]=Bone.basis(basis,P(repeating:1),pivot:root,target:hip,scale:1)
            rig.mergeLimbs(front,side,offset:offset,front:f,side:g,previous:last,dt:1/30,projection:pair)
            let thigh=rig.transforms[16+i],shin=rig.transforms[18+i]
            precondition(thigh.active && shin.active && simd_distance(thigh.camera(mid,1),shin.camera(mid,1))<0.005)
            let error=shin.camera(end,1)-ankle
            worst=max(worst,simd_length(error))
            step=max(step,simd_distance(error,priorError))
            priorError=error
            last=rig
        }
        precondition(clippedKnee>4 && clippedFoot>clippedKnee)
    }
    print("Cropped leg • through tangent",crossing,"worst ankle mm",worst,"peak step error",step)
    precondition(worst<(crossing ? 170:60) && step<(crossing ? 95:45),"Hidden depth inverted a trailing leg")
}

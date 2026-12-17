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
            guard let body=SharedBody(a,b,front:f,other:g,macSource:input != .macLost ? .measured:.held,
                                      phoneSource:input != .phoneLost ? .measured:.held,offset:offset,head:nil,plate:.whole,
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
    checkLegCrop(image!,crossing:false,profile:true)
    for support in LegSupport.allCases {checkBentLegReturn(image!,support:support)}
    for shinOnly in [false,true] {checkLegPhase(image!,shinOnly:shinOnly)}
}

// Mac 30 Hz, phone 15 Hz. The phone can advance the paired model
// just before the Mac sees a planted ankle after a visual hold expires.
// Keep the same pixels and trajectory while moving that update across
// the cutoff. A longer loss must forget depth as well as hide the leg.
private func checkLegPhase(_ image:CVPixelBuffer,shinOnly:Bool) {
    typealias P=CameraPoint
    enum Evidence {case full,knee,ankle,absent,partner,split,unsupported}
    let size=V2(1280,720),center=size*0.5,origin=P(640,165,0),focal:Float=910,range:Float=3000
    let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
    let k=focal/range
    var peak=V2.zero,step=V2.zero,speed=V2.zero
    for i in 0...1 {
        let s:Float=i==0 ? -1:1,name=i==0 ? "right_":"left_",offset=s*Float.pi/2
        let root=P(s*87,-80,811),mid=P(s*73,-82,374),end=EndAtlas.ankle[i]
        let hip=P(s*87,504,0)
        let a=simd_distance(root,mid),b=simd_distance(mid,end)
        let height=a*cos(0.35)+b*cos(1.12)
        for skew:Double in [0.002,0.008,0.015,0.021,0.029] {
            var previous:SharedBody?
            var last=[(P,P,Double)?](repeating:nil,count:2)
            for tick in -3...(shinOnly ? 18:49) {
                // The final recovery is a forward step at the same floor height.
                let changed=tick==49
                let thigh:Float=changed ? -1:0.35
                let shin:Float=changed ? -acos((height-a*cos(thigh))/b):1.12
                let knee=hip+P(0,cos(thigh),sin(thigh))*a
                let ankle=knee+P(0,cos(shin),sin(shin))*b
                func lens(_ phone:Bool,_ time:Double,_ mode:Evidence,
                          delta:P = .zero,shoe:Bool=true)->(Rig,PoseFrame) {
                    let yaw=phone ? offset:0,rotation=simd_quatf(angle:-yaw,axis:P(0,1,0))
                    let basis=rotation*Bone.rotation(0,0,0)
                    var rig=Rig(scale:k),joints=[String:Landmark](),ends=ExtremityPose()
                    func mark(_ key:String,_ point:P) {
                        let p=rotation.act(point)+P(0,(origin.y-center.y)/k,range)
                        let uv=(center+V2(p.x,p.y)*(focal/p.z))/size
                        precondition(uv.min()>0 && uv.max()<1)
                        joints[key]=Landmark(x:Double(uv.x),y:Double(uv.y),confidence:0.95)
                    }
                    for sign:Float in [-1,1] {
                        let key=sign<0 ? "right_":"left_"
                        mark(key+"shoulder",P(160*sign,0,0))
                        if key != name || ![.partner,.split,.unsupported].contains(mode) {
                            mark(key+"hip",P(87*sign,504,0))
                        }
                        if mode == .partner && key != name {
                            let mirror=P(-1,1,1)
                            mark(key+"knee",knee*mirror)
                            mark(key+"ankle",ankle*mirror)
                        }
                    }
                    rig.transforms[0]=Bone.basis(basis,P(repeating:k),pivot:P(0,-77,1315),target:origin,scale:k)
                    rig.transforms[130]=Bone.basis(basis,P(repeating:k),pivot:root,target:origin+rotation.act(hip)*k,scale:k)
                    if mode == .full || mode == .knee {mark(name+"knee",knee)}
                    if mode == .full || mode == .ankle || mode == .split || (mode == .partner && !phone) {
                        mark(name+"ankle",ankle+delta)
                        if shoe {ends.feet[i] = .init(direction:V2(38*s,55))}
                    }
                    let map=PoseMap(frameSize:size,joints:joints,extremities:ends)
                    rig.leg(map,i,s,yaw)
                    rig.attachExtremities(map,yaw:yaw)
                    return (rig,PoseFrame(pixelBuffer:image,time:time,personCount:1,joints:joints,extremities:ends,optics:optics))
                }
                func solve(_ a:(Rig,PoseFrame),_ b:(Rig,PoseFrame),_ prior:SharedBody?)->SharedBody {
                    SharedBody(a.0,b.0,front:a.1,other:b.1,macSource:.measured,phoneSource:.measured,
                        offset:offset,head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:prior)!
                }
                let now=Double(tick)/30
                func observed(_ phone:Bool,_ index:Int)->Evidence {
                    if index<=0 || changed {return .full}
                    if index==17 && !phone {return shinOnly ? .full:.ankle}
                    return shinOnly ? .knee:.absent
                }
                let mac=lens(false,now,observed(false,tick))
                if tick==17 && skew==0.021 && !shinOnly {
                    // The Mac loses this hip. The opposite leg is fully
                    // observed, but only a fresh stereo pair can lend depth.
                    let old=16.0/30,late=lens(true,old,.partner)
                    let gap=solve(lens(false,now,.absent),late,previous)
                    precondition(!gap.view(phone:false).transforms[18+i].active,"Partner control never expired")
                    let local=lens(false,old+0.060,.partner)
                    for stale in [false,true] {
                        let side=stale ? late:lens(true,old+0.060,.partner)
                        let t=solve(local,side,gap).view(phone:false).transforms
                        precondition(t[16+i].active != stale && t[18+i].active != stale,
                                     "A stale partner restored a leg or fresh support failed")
                    }
                }
                if tick==17 && skew>=0.018 && !shinOnly {
                    // Only one torso fit has a calibrated ankle ray.
                    // The corresponding hip is in the other crop.
                    for phone in [false,true] {
                        func split(_ last:SharedBody?,_ stamp:Double,_ delta:P = .zero,
                                   late:Bool=false,hip:Bool=true,shoe:Bool=true)->SharedBody {
                            let eye=lens(phone,stamp,.split,delta:delta,shoe:shoe)
                            let crop=lens(!phone,stamp-(late ? 0.060:skew),hip ? .absent:.unsupported)
                            let (f,g)=phone ? (crop,eye):(eye,crop)
                            return SharedBody(f.0,g.0,front:f.1,other:g.1,macSource:!phone ? .measured:.held,phoneSource:phone ? .measured:.held,
                                offset:offset,head:nil,plate:.bones,shape:nil,headFactor:1,trim:Trim(),previous:last)!
                        }
                        // Both outliers still project within a plausible
                        // shin length of the old knee, on the wrong side.
                        let jump=phone ? P(0,0,-520):P(-174*s,0,0)
                        for bad in [split(previous,now,jump),split(previous,now,late:true),
                                    split(previous,now,hip:false),split(nil,now)] {
                            let t=bad.view(phone:false).transforms
                            precondition(!t[16+i].active && !t[18+i].active && !t[20+i].active,
                                         "Unsupported ankle ray renewed the leg")
                        }
                        let bare=split(previous,now,shoe:false).view(phone:false).transforms
                        precondition(bare[18+i].active && !bare[20+i].active,"An ankle renewed the shoe")
                        var prior=previous
                        for n in 0...5 {
                            let lift=P(0,-24*Float(n),0)
                            let live=split(prior,now+Double(n)/15,lift)
                            prior=live
                            let t=live.view(phone:false).transforms
                            precondition(t[16+i].active && t[18+i].active && t[20+i].active &&
                                simd_distance(t[18+i].camera(end,k),origin+(ankle+lift)*k)<k*3 &&
                                simd_distance(t[18+i].camera(end,k),t[20+i].camera(end,k))<0.01,
                                "Split ankle detached or lost a real lift")
                        }
                    }
                }
                // First score the normal display, then the extra phone
                // update paired with the same Mac exposure at tick 16.
                let phoneTick=tick.isMultiple(of:2) ? tick-1:tick
                for update in (tick==16 ? [phoneTick,17]:[phoneTick]) {
                    let side=lens(true,Double(update)/30-skew,observed(true,update))
                    let body=solve(mac,side,previous)
                    if changed {
                        // Branch from an identical empty frame with no
                        // history. After a second, the same ambiguous
                        // ankle must have the same depth in either case.
                        let empty=solve(lens(false,48.0/30,.absent),lens(true,47.0/30-skew,.absent),nil)
                        let lone=lens(false,now,.ankle),hidden=lens(true,now-skew,.absent)
                        let x=solve(lone,hidden,previous).view(phone:false)
                        let y=solve(lone,hidden,empty).view(phone:false)
                        for (id,p) in [(16+i,mid),(18+i,end)] {
                            let u=x.transforms[id],v=y.transforms[id]
                            precondition(u.active && v.active && simd_distance(u.camera(p,k),v.camera(p,k))<0.01,
                                         "A stale leg still decided a monocular return")
                        }
                    }
                    previous=body
                    for view in 0...1 {
                        let rig=body.view(phone:view==1),t=rig.transforms
                        let upper=t[16+i],lower=t[18+i],foot=t[20+i]
                        let extra=update>tick
                        let expired=(extra && side.1.time>=0.55) || (34...48).contains(tick)
                        if expired {
                            if shinOnly {
                                let expected=simd_quatf(angle:view==1 ? -offset:0,axis:P(0,1,0)).act(knee)
                                precondition(simd_distance(upper.camera(mid,k),origin+expected*k)<k*3,
                                             "The measured knee moved as the shin expired")
                            }
                            precondition(upper.active == shinOnly && !lower.active && !foot.active &&
                                (0..<19).allSatisfy{!t[68+19*i+$0].active},"Displayed an expired leg")
                            if !extra {last[view]=nil}
                            continue
                        }
                        precondition(upper.active && lower.active && foot.active,"Missing planted leg")
                        for (x,y,p) in [(t[130],upper,root),(upper,lower,mid),(lower,foot,end)] {
                            precondition(simd_distance(x.camera(p,k),y.camera(p,k))<0.01,"Detached leg")
                        }
                        let r=simd_quatf(angle:view==1 ? offset:0,axis:P(0,1,0))
                        let u=r.act((upper.camera(mid,k)-origin)/k)
                        let v=r.act((lower.camera(end,k)-origin)/k)
                        peak=simd_max(peak,V2(simd_distance(u,knee),simd_distance(v,ankle)))
                        // Score consecutive Mac displays. The intermediate
                        // pair is neither a new display nor a zero endpoint.
                        if extra {continue}
                        if let (p,q,time)=last[view] {
                            let travel=V2(simd_distance(u,p),simd_distance(v,q))
                            step=simd_max(step,travel)
                            speed=simd_max(speed,travel/Float(1000*(now-time)))
                        }
                        last[view]=(u,v,now)
                    }
                }
            }
        }
    }
    print("Leg phase • shin only",shinOnly,"knee/ankle mm",peak,"step mm",step,"speed m/s",speed)
    precondition(peak.max()<3 && step.max()<2 && speed.max()<0.06,"Planted leg jumped at hold expiry")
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
            guard let body=SharedBody(mac,phone,front:front,other:side,macSource:.measured,phoneSource:.measured,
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
private func checkLegCrop(_ image:CVPixelBuffer,crossing:Bool,profile:Bool=false) {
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
            let ranges=crossing ? V2(3400,1700+800*max(0,1-2*t)):V2(2400,profile ? 2900:2900-1350*t)
            // A receding floor pose drops both local rigs after a clean
            // stereo frame. The side sees the whole leg but underestimates
            // body scale. Its two directions are still exact.
            let failed=profile && tick>0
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
                let visible=phone || !failed
                let seen = visible && !gap && observe(name+"knee",knee)
                let foot=visible && observe(name+"ankle",ankle)
                if phone {
                    if !seen {clippedKnee+=1}
                    if !foot {clippedFoot+=1}
                } else if visible {precondition((gap || seen) && foot)}
                // The local rig has image coordinates only. Never hand the
                // solver the hidden 3D component of a measured endpoint.
                func measured(_ key:String)->P {
                    let j=joints[name+key]!
                    let xy=(V2(Float(j.x),Float(j.y))*size-center)*(distance/focal)
                    return r.inverse.act(P(xy.x,xy.y-y,0))
                }
                if seen && !failed {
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
            let scales=V2(focal,failed ? focal*0.6:focal)/ranges
            let pair=PairedProjection(f,g,offset:offset,scales:scales)!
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
        precondition(profile ? clippedFoot==0 : clippedKnee>4 && clippedFoot>clippedKnee)
    }
    if profile {precondition(worst<1 && step<1,"Reversed visible profile leg")}
    print("Cropped leg • through tangent",crossing,"worst ankle mm",worst,"peak step error",step)
    precondition(worst<(crossing ? 170:60) && step<(crossing ? 95:45),"Hidden depth inverted a trailing leg")
}

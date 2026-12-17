import Foundation
import simd

// Measure the real incisor motion in the rendered skull's local frame. The
// projected screen gap alone changes with camera scale, pitch and head yaw.
private func incisorTravel(_ rig:Rig)->Float {
    let skull=rig.transforms[1],jaw=rig.transforms[25],k=rig.scale
    precondition(skull.active && jaw.active)
    let basis=simd_float3x3(columns:(CameraPoint(skull.dx,-k*skull.depth.x),
                                   CameraPoint(skull.dy,-k*skull.depth.y),
                                   CameraPoint(skull.dz,-k*skull.depth.z)))
    let tip=CameraPoint(-0.6,-179.2,1453)
    let delta=jaw.camera(tip,k)-skull.camera(tip,k)
    return -(basis.inverse*delta).z
}

private func checkCloseJaw(_ sign:Float) {
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live)
    phone.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .head
    let side=ScanChecks.fixture(yaw:sign*75*Float.pi/180,shoulders:142)
    let eyes=V2(640,208)
    var jaw=JawTracker(),tick=0,peak:Float=0,worst:Float=0
    func profile(_ time:Double,_ observed:Float?)->PoseFrame {
        var face=side.face
        if let observed {face?.gape=observed} else {face=nil}
        return PoseFrame(pixelBuffer:side.pixelBuffer,time:time,personCount:1,joints:side.joints,
                         mask:side.mask,face:face,head:side.head)
    }
    func step(_ opening:Float,_ lips:Float,_ observed:Float?,settled:Bool) {
        tick+=1
        let time=10+Double(tick)/30
        let skew=Double(sign)*(0.02+0.003*Double(abs(tick%40-20)))
        let anchors=FaceAnchors(root:eyes+V2(0,-4),nose:eyes+V2(0,30),
            upperLip:eyes+V2(0,61-lips*0.46),lowerLip:eyes+V2(0,61+lips*0.54),
            leftTemple:eyes+V2(69,1),rightTemple:eyes+V2(-69,1))
        var face=FaceFit(leftEye:eyes+V2(30.42,0),rightEye:eyes-V2(30.42,0),
                         chin:eyes+V2(0,102+opening),yaw:0,pitch:0,anchors:anchors,lipGap:lips)
        face.gape=jaw.update(face:face,people:1,time:time)
        let box=HeadBox(center:eyes+V2(0,16),size:V2(repeating:152),yaw:0,pitch:0)
        // Camera.detect reports body count separately from the face detector.
        let front=PoseFrame(pixelBuffer:side.pixelBuffer,time:time,personCount:0,joints:[:],face:face,head:box)
        let other=profile(time+skew,observed)
        if skew<0 {phone.accept(other);mac.accept(front)} else {mac.accept(front);phone.accept(other)}
        let left=mac.exposure,right=phone.exposure(using:mac)
        guard let a=left.rig,let b=right.rig,let f=left.frame,let g=right.frame,let measured=f.face?.gape else {
            fatalError("Lost head-only rig at frame \(tick)")
        }
        if tick>3 {
            precondition(abs(f.time-g.time)<0.025 && f.time>=time-0.10,
                         "Did not use a recent, synchronized camera pair")
        }
        let x=incisorTravel(a),y=incisorTravel(b)
        precondition(x.isFinite && y.isFinite && abs(x-y)<0.6,
                     "Different jaw travel at frame \(tick): \(x) vs \(y) at skew \(skew)")
        precondition(abs(x-measured)<0.8,"Jaw does not correspond to the paired frame")
        worst=max(worst,abs(x-y))
        if settled {
            precondition(abs(x-face.gape)<0.8,"Front clench or opening ignored at \(tick): \(x) vs \(face.gape)")
            peak=max(peak,x)
        }
    }
    for _ in 0..<16 {step(0,0,0,settled:true)}
    // Bared teeth with a false opening on the less reliable profile.
    for i in 0..<16 {step(0,Float(i)*1.5,18,settled:true)}
    var last:Float=0
    for (drop,profileGap) in [(Float(22),Float?(0)),(0,nil),(22,nil)] {
        for i in 0..<20 {
            step(last+(drop-last)*min(1,Float(i)/6),drop>0 ? 28:16,profileGap,settled:i>=10)
        }
        last=drop
    }
    precondition(peak>20)
    // With no current front observation, a closed profile must recover
    // independently, even if the last shared frame had a wide-open jaw.
    for i in 0..<12 {phone.accept(profile(10+Double(tick+i)/30+0.35,0))}
    let stale=incisorTravel(phone.exposure(using:mac).rig!)
    precondition(abs(stale)<0.8,"Stale Mac face kept phone jaw open at \(stale)")
    print("Paired head",sign,"peak",peak,"worst inter-view gap error",worst,"stale",stale)
}

private func checkSharedProjection(_ sign:Float) {
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live)
    phone.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .bones
    let offset=sign*Float.pi/2
    let front=ScanChecks.fixture(yaw:0,shoulders:142)
    let side=ScanChecks.fixture(yaw:offset,shoulders:92)
    let oblique=ScanChecks.fixture(yaw:sign*1.1,shoulders:92)
    var tick=0
    func step(_ moving:Bool=false) {
        tick+=1
        let t=20+Double(tick)/30
        var joints=side.joints
        if moving {
            // Phone sees a raised left forearm. Mac reports it hanging down.
            joints["left_elbow"]=Landmark(x:0.53,y:0.27,confidence:0.95)
            joints["left_wrist"]=Landmark(x:0.57,y:0.22,confidence:0.95)
        }
        var face=front.face
        if moving {face?.gape=24}
        phone.accept(PoseFrame(pixelBuffer:side.pixelBuffer,time:t-0.02,personCount:1,joints:joints,
            mask:side.mask,face:moving ? oblique.face:side.face,head:moving ? oblique.head:side.head))
        mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,joints:front.joints,
            mask:front.mask,face:face,head:front.head))
    }
    for _ in 0..<18 {step()}
    mac.calibrate()
    for _ in 0..<55 {step()}
    precondition(mac.calibrated && mac.stanceReading.relative)
    let rest=mac.exposure.rig!
    for _ in 0..<20 {step(true)}
    guard let a=mac.exposure.rig,let b=phone.exposure(using:mac).rig else {fatalError("Missing paired rig")}
    let rotation=simd_quatf(angle:-offset,axis:CameraPoint(0,1,0))
    let pivot=CameraPoint(0,-77,1315)
    func local(_ rig:Rig,_ index:Int,_ point:CameraPoint)->CameraPoint {
        let root=rig.transforms[0].camera(pivot,rig.scale)
        return (rig.transforms[index].camera(point,rig.scale)-root)/rig.scale
    }
    let sites:[Int:CameraPoint]=[1:CameraPoint(0,-192,1499),25:CameraPoint(-0.6,-179.2,1453),
        27:Rig.acromioclavicular[1],11:CameraPoint(212,-69,1040),13:CameraPoint(252,-116,810),
        130:CameraPoint(87,-80,811),17:CameraPoint(73,-82,374),19:CameraPoint(74,-74,-3)]
    var worst:Float=0
    for i in a.transforms.indices {
        let active=a.transforms[i].active
        precondition(active==b.transforms[i].active && (active || sites[i]==nil),"Missing shared bone \(i)")
        guard active else {continue}
        let point=sites[i] ?? pivot
        let expected=rotation.act(local(a,i,point))
        let error=simd_distance(expected,local(b,i,point))
        precondition(error<0.1,"Paired bone \(i) diverged by \(error) atlas mm")
        worst=max(worst,error)
    }
    let wrist=sites[13]!
    let reach=local(a,13,wrist)-local(rest,13,wrist)
    precondition(reach.y < -40 && sign*reach.z < -80,
                 "A phone-only arm raise must move the Mac wrist up and in depth: \(reach)")
    precondition(abs(incisorTravel(a)-24)<1 && abs(incisorTravel(b)-24)<1)
    print("Paired projection",sign,"worst chest-relative error",worst)
}

func checkPairedHead() {
    for sign:Float in [1,-1] {checkCloseJaw(sign)}
    for sign:Float in [1,-1] {checkSharedProjection(sign)}
}

#if PAIRED_HEAD_MAIN
@main enum PairedHeadChecks {
    static func main() {checkPairedHead()}
}
#endif

// Recreate a calibrated Head plate after the wearer steps close enough
// that the front view has a face but no body. The profile still has hips.
func pairedPortrait() -> (Exposure,Exposure) {
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live)
    phone.transition(.live)
    defer {mac.transition(.off)}
    let frontal=ScanChecks.fixture(yaw:0,shoulders:142)
    let lateral=ScanChecks.fixture(yaw:.pi/2,shoulders:110)
    var tick=0
    func feed(_ cropped:Bool=false) {
        tick+=1
        let t=10+Double(tick)/30
        let eyes=V2(640,306)
        let face=FaceFit(leftEye:eyes+V2(60.84,0),rightEye:eyes-V2(60.84,0),
                         chin:eyes+V2(0,265),yaw:0,pitch:0,gape:32)
        let box=HeadBox(center:eyes+V2(0,36),size:V2(repeating:304),yaw:0,pitch:0)
        let a=PoseFrame(pixelBuffer:frontal.pixelBuffer,time:t,personCount:cropped ? 0:1,
                        joints:cropped ? [:]:frontal.joints,mask:cropped ? nil:frontal.mask,
                        face:cropped ? face:frontal.face,head:cropped ? box:frontal.head)
        let b=PoseFrame(pixelBuffer:lateral.pixelBuffer,time:t-0.055,personCount:1,
                        joints:lateral.joints,mask:lateral.mask,face:lateral.face,head:lateral.head)
        phone.accept(b)
        mac.accept(a)
    }
    for _ in 0..<18 {feed()}
    mac.calibrate()
    for _ in 0..<55 {feed()}
    precondition(mac.calibrated)
    mac.plate = .head
    mac.look = .cast
    mac.guides=true
    for _ in 0..<30 {feed(true)}
    precondition(mac.status=="Face" && mac.guideReading?.linked==true && phone.guideReading?.linked==true)
    var a=mac.exposure,b=phone.exposure(using:mac)
    for e in [a,b] {
        let rig=e.rig!
        precondition(abs(incisorTravel(rig)-32)<0.2)
        let skull=rig.transforms[1],neck=rig.transforms[106]
        precondition(simd_distance(skull.camera(Rig.discs[0],rig.scale),neck.camera(Rig.discs[0],rig.scale))<0.01)
    }
    let opening=a.rig!.transforms[25].camera(CameraPoint(0,-179,1453),a.rig!.scale)
    mac.freeze()
    feed()
    precondition(mac.exposure.rig!.transforms[25].camera(CameraPoint(0,-179,1453),a.rig!.scale)==opening)
    a.guides=false
    b.guides=false
    print("PASS shared portrait, calibrated body + face-only, frozen pair")
    return (a,b)
}

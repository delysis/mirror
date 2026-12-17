import Foundation
import simd

/// At 45° to either lens a forward fold has both lateral and depth
/// components in Mac coordinates. The shoulders remain level. Exercise
/// the same exposures with and without a six-bin Sweep timing out.
func checkObliqueBend() {
    checkFoldHandoff()
    typealias H=HathaChecks
    typealias P=SIMD3<Float>
    func trial(_ sign:Float,_ sweep:Bool)->V4 {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live);phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.guides=true
        var tick=0
        func feed(_ front:PoseFrame,_ side:PoseFrame,_ count:Int,noHips:Bool=false) {
            for _ in 0..<count {
                tick+=1
                func sample(_ f:PoseFrame,_ lateral:Bool)->PoseFrame {
                    var joints=f.joints
                    if lateral && noHips {joints["left_hip"]=nil;joints["right_hip"]=nil}
                    return PoseFrame(pixelBuffer:f.pixelBuffer,time:Double(tick)/20-(lateral ? 0.008:0),
                        personCount:1,joints:joints,mask:f.mask,face:f.face,head:f.head,optics:f.optics)
                }
                phone.accept(sample(side,true))
                mac.accept(sample(front,false))
            }
        }
        func turn(_ angle:Float,_ n:Int,noHips:Bool=false) {
            let a=ScanChecks.fixture(yaw:angle*sign*H.rad,shoulders:142)
            let b=ScanChecks.fixture(yaw:(angle+90)*sign*H.rad,shoulders:105)
            feed(a,b,n,noHips:noHips)
        }
        turn(0,18)
        mac.calibrate()
        turn(0,55)
        guard let original=mac.shape,mac.canSweep else {fatalError("Missing paired baseline")}
        if sweep {mac.startSweep()}
        for d:Float in [0,-18,-29,-45,-29,-18,0,18,29] {turn(d,10)}
        turn(45,525,noHips:true)
        if sweep {
            precondition(mac.sweepFailure=="Hips" && mac.sweepStage=="Retry")
            precondition(mac.sweepGuide.coverage.filter{$0==1}.count==6)
        }
        precondition(mac.shape?.bands==original.bands && mac.guideReading?.linked==true)
        var peak=V4.zero
        let undo=simd_quatf(angle:sign*Float.pi/2,axis:P(0,1,0))
        // Alternate between turning toward and away from the phone.
        // The 95° and 120° folds put the shoulders below the pelvis.
        for (i,limit) in [Float(73),95,95,120,120].enumerated() {
            let arc=i.isMultiple(of:2) ? sign : -sign
            var prior:V2?
            for n in 0...94 {
                let heading=arc*(45-90*min(1,Float(n)/15))
                let pitch=limit*clipped(Float(min(n-20,89-n))/20,0,1)
                let model=H.mannequin(H.Pose("Oblique fold",840,0,pitch,5))
                let a=H.Lens(yaw:heading*H.rad,range:2600)
                let b=H.Lens(yaw:(heading+90*sign)*H.rad,range:2600)
                func frame(_ lens:H.Lens)->PoseFrame {
                    var f=lens.frame(model,0,pitch,false)
                    f.optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
                    return f
                }
                feed(frame(a),frame(b),1)
                guard mac.guideReading?.linked==true,
                      let first=mac.exposure.rig,let second=phone.exposure(using:mac).rig else {
                    fatalError("Lost paired tracking at heading \(heading), pitch \(pitch), tick \(n)")
                }
                // Divide out the real approach to each lens. Check every
                // exposure during descent, hold and return, including the
                // handoff between the upright and the folded scale cues.
                if n>=19 {
                    let anchor=(model[0]+model[1])*0.5
                    let gain=V2(first.scale*a.local(anchor).z/a.focal,second.scale*b.local(anchor).z/b.focal)
                    precondition(simd_abs(gain-V2.one).max()<0.15,"Oblique fold changed size")
                    if let prior {
                        precondition(simd_abs(gain/prior-V2.one).max()<0.09,"Abrupt change of scale in fold")
                    }
                    prior=gain
                }
                let left=first.transforms[0].orientation(first.scale)
                let right=undo*second.transforms[0].orientation(second.scale)
                let up=P(0,0,1),across=P(1,0,0)
                func error(_ x:P,_ y:P)->Float {acos(clipped(simd_dot(x,y),-1,1))/H.rad}
                // Score agreement continuously. Test absolute orientation
                // during the settled hold and again after straightening.
                let gap=max(error(left.act(up),right.act(up)),error(left.act(across),right.act(across)))
                peak.z=max(peak.z,gap)
                let chord=simd_normalize(model[0]+model[1]-model[6]-model[7])
                let line=simd_normalize(model[1]-model[0])
                for q in [left,right] {
                    let tilt=error(q.act(up),a.direction(chord))
                    let roll=error(q.act(across),a.direction(line))
                    if (45...62).contains(n) {
                        peak.x=max(peak.x,tilt)
                        peak.y=max(peak.y,roll)
                    }
                    if n==94 {peak.w=max(peak.w,tilt,roll)}
                }
            }
            precondition(mac.stanceReading.relative)
        }
        return peak
    }
    for sign:Float in [-1,1] {
        let control=trial(sign,false),retry=trial(sign,true)
        print("Oblique bend • phone side",sign,"up, across, agreement, recovery degrees",control,retry)
        precondition(simd_abs(control-retry).max()<0.1)
        precondition((simd_max(control,retry)-V4(15,15,0.15,5)).max()<0,"Oblique fold tilted the shoulder line")
    }
}

// Almost frontal, with the phone behind the shoulder. The asynchronous
// exposures have distinct world poses. Even with all joints in both views
// a local upright fit used to go missing for 33 consecutive frames.
private func checkFoldHandoff() {
    typealias H=HathaChecks
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live);phone.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .bones
    mac.guides=true
    let a=ScanChecks.fixture(yaw:0,shoulders:142)
    let b=ScanChecks.fixture(yaw: -112*H.rad,shoulders:105)
    var previous:V2?,peak:Float=0
    for tick in -79...94 {
        let t=Double(tick+80)/20
        func exposure(_ side:Bool)->(PoseFrame,Float) {
            let delay:Double=side ? 0.031:0
            let n=Float(tick)-Float(20*delay)
            let yaw = -6*clipped(n/15,0,1)-(side ? 112:0)
            let pitch:Float=98*clipped(min(n-20,89-n)/20,0,1)
            let lens=H.Lens(yaw:yaw*H.rad,range:side ? 2100:3200,
                            offset:side ? H.P(-130,66,0):H.P(85,-70,0))
            let points=H.mannequin(H.Pose("Fold",840,0,pitch,5))
            var f=side ? b:a
            if tick>=0 {
                f=lens.frame(points,t-delay,pitch,false)
                f.optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
            }
            let frame=PoseFrame(pixelBuffer:f.pixelBuffer,time:t-delay,personCount:1,
                                joints:f.joints,mask:f.mask,face:f.face,head:f.head,optics:f.optics)
            return (frame,lens.local((points[0]+points[1])*0.5).z/lens.focal)
        }
        let first=exposure(false),second=exposure(true)
        phone.accept(second.0)
        mac.accept(first.0)
        if tick == -62 {mac.calibrate()}
        guard tick>=0 else {continue}
        guard mac.guideReading?.linked==true,mac.activeFit != nil,phone.activeFit != nil,
              let left=mac.exposure.rig,let right=phone.exposure(using:mac).rig else {
            fatalError("Lost a fully visible fold at tick \(tick)")
        }
        if tick>=20 {
            let scale=V2(left.scale*first.1,right.scale*second.1)
            if let previous {peak=max(peak,simd_abs(scale/previous-V2.one).max())}
            previous=scale
        }
    }
    print("Asynchronous fold • peak relative scale step",peak)
    precondition(peak<0.10,"Abrupt zoom on profile reacquisition")
}

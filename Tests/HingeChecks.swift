import Foundation
import simd

// Hold a deep forward hinge while the front view can see just the face.
// The profile shoulder-to-hip vector measures forward bend, not lateral roll.
func checkHinge() {
    checkObliqueHinge()
    for halfWidth:Float in [78.3,87,95.7] {
        checkHingeBranch(halfWidth)
    }
    print("PASS hinge recovery at three hip widths, holds, biased hips and both camera sides")
    for sign:Float in [-1,1] {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.guides=true
        let front=ScanChecks.fixture(yaw:0,shoulders:142),span:Float=105
        let side=ScanChecks.fixture(yaw:sign * .pi/2,shoulders:span)
        let pivot=V2(640,153+1.5*span)
        var tick=0
        func step(_ pitch:Float=0,missing:Bool=false) {
            tick+=1
            let t=Double(tick)/30
            let theta=sign*pitch
            var joints=side.joints
            if missing || pitch != 0 {
                joints.removeAll()
                for name in ["right_shoulder","left_shoulder","left_hip","right_hip"] {
                    let j=side.joints[name]!
                    let d=V2(Float(j.x)*1280,Float(j.y)*720)-pivot
                    let point=pivot+d*cos(theta)+perpendicular(d)*sin(theta)
                    joints[name]=Landmark(x:Double(point.x)/1280,y:Double(point.y)/720,confidence:0.96)
                }
            }
            phone.accept(PoseFrame(pixelBuffer:side.pixelBuffer,time:t-0.01,personCount:1,joints:joints,
                                   mask:missing ? nil:side.mask,face:missing ? nil:side.face,head:missing ? nil:side.head))
            mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,
                        joints:missing ? front.joints.filter{$0.key.hasSuffix("eye")}:front.joints,
                        mask:front.mask,face:front.face,head:front.head))
        }
        for _ in 0..<18 {step()}
        mac.calibrate()
        for _ in 0..<55 {step()}
        precondition(mac.calibrated && mac.stanceReading.relative)
        let target:Float=62 * .pi/180
        var sideways:Float=0,deep:Float=0,held=0
        for n in 1...95 {
            let angle=target*max(0,min(1,Float(min(n,81-n))/25))
            step(angle,missing:n<=80)
            if mac.guideReading?.holding==true {held+=1}
            guard let profile=phone.exposure(using:mac).rig else {fatalError("Lost profile")}
            let q=profile.transforms[0].orientation(profile.scale)
            let axis=simd_quatf(angle:sign * .pi/2,axis:CameraPoint(0,1,0)).act(q.act(CameraPoint(0,0,1)))
            sideways=max(sideways,abs(axis.x))
            if n==53 {deep=atan2(-axis.z,-axis.y)}
            if n==95 {precondition(-axis.y>0.99,"Stuck after profile hinge")}
        }
        print("Profile hinge",sign,"holding frames",held,"max lateral",sideways,"pitch",deep)
        precondition(held>=30 && sideways<0.05 && abs(deep-target)<0.06,
                     "Profile bend became front roll when the front body went missing")
    }
}

// An off-centre hip ray intersects the torso sphere twice. With these
// optics a deep bend and upright stance give identical hip midpoints.
// Only the apparent hip span changes as the pelvis moves in depth.
func checkHingeBranch(_ halfWidth:Float) {
    let focal:Float=500,range:Float=2600,length:Float=504
    let slope:Float=0.45,angle=2*atan(slope),scale=focal/range
    let center=V2(640,360),size=V2(1280,720)
    let top=center-V2(0,focal*slope+length*scale)
    let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
    for sign:Float in [-1,1] {
        let offset=sign*Float.pi/2
        func camera(_ phone:Bool)->Rig {
            let p=Projection(origin:phone ? center:top,right:V2(scale,0),down:V2(0,scale))
            return Rig(p,map:nil,trim:Trim(),plate:.bones,yaw:phone ? offset:0,monocular:false)
        }
        let main=camera(false),side=camera(true)
        // Keep the clean controls and a 10% narrow reading after straightening.
        // Each biased Mac exposure spans three phone ticks. A single weak or
        // missing hip just before that burst must not erase the clean history.
        enum Gap {case none,weak,missing}
        let cases:[(held:Bool,bias:Float,burst:Float,gap:Gap)]=[
            (true,1,1,.none),(false,1,1,.none),(false,0.9,1,.none),
            (true,1,0.86,.none),(false,0.9,1.06,.none),
            (true,1,0.86,.missing),(false,0.9,1.06,.weak)
        ]
        for (held,bias,burst,gap) in cases {
            var previous:SharedBody?
            var worst:Float=0
            for tick in 0...89 {
                // Lose both feeds briefly during the return, then retain
                // frontal hips while the profile is cropped for two seconds.
                if (21...28).contains(tick) {continue}
                let paired=tick<=20
                let pitch:Float=paired || held ? angle:0
                func frame(_ phone:Bool)->PoseFrame {
                    let repeated=paired && !phone && burst != 1 && tick>=15
                    let time=Double(repeated ? tick-tick%3:tick)/30
                    let gain=repeated ? burst:(paired ? 1:bias)
                    var joints=[String:Landmark]()
                    for s:Float in [-1,1] {
                        let key=s<0 ? "right_":"left_"
                        func mark(_ name:String,_ x:Float,_ y:Float,_ z:Float) {
                            let p=phone ? V2(-sign*z,y):V2(x,y)
                            let d=phone ? sign*x:z
                            let origin=phone ? center:top
                            let pixel=center+(origin-center+p*scale)/(1+d/range)
                            let uv=pixel/size
                            let affected = !phone && tick==14 && s<0 && name=="hip"
                            if affected && gap == .missing {return}
                            let confidence:Double=affected && gap == .weak ? 0.42:0.96
                            joints[key+name]=Landmark(x:Double(uv.x),y:Double(uv.y),confidence:confidence)
                        }
                        mark("shoulder",s*160,0,0)
                        if paired || !phone {
                            mark("hip",s*halfWidth*gain,length*cos(pitch),length*sin(pitch))
                        }
                    }
                    return PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,joints:joints,optics:optics)
                }
                guard let body=SharedBody(main,side,front:frame(false),other:frame(true),
                    frontBody:true,sideBody:paired,offset:offset,head:nil,plate:.bones,
                    shape:nil,headFactor:1,trim:Trim(),previous:previous) else {fatalError("Lost hinge")}
                previous=body
                let rig=body.view(phone:false)
                let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(0,0,1))
                let error=abs(atan2(-axis.z,-axis.y)-pitch)
                if tick==20 {precondition(error<0.04,"Profile did not seed the forward bend")}
                if tick>=59 {worst=max(worst,error)}
            }
            precondition(worst<10*Float.pi/180,"Lost held bend or remained bent after straightening")
        }
    }
}

// Project two shoulders and just the near hip through a pinhole lens.
// The profile is far off axis, and a lagging fit at 58% scale makes its
// apparent shoulder span and torso length both exceed the old limits.
private func checkObliqueHinge() {
    let center=V2(640,360),size=center*2,focal:Float=900,range:Float=2600
    let pitch:Float = .pi/3, k=focal/range
    enum Input:CaseIterable {case measured,bridged,late,stale,unscaled,weak,rolled,reversed,across,upright}
    for sign:Float in [-1,1] {
        let offset=sign*Float.pi/2
        let top=center-V2(sign*0.4*focal,0)
        func camera(_ phone:Bool)->Rig {
            let scale=phone ? 0.58*k:k
            let p=Projection(origin:phone ? top:center,right:V2(scale,0),down:V2(0,scale))
            return Rig(p,map:nil,trim:Trim(),plate:.bones,yaw:phone ? offset:0,monocular:false)
        }
        for input in Input.allCases {
            func frame(_ phone:Bool)->PoseFrame {
                var joints=[String:Landmark]()
                for s:Float in [-1,1] {
                    let key=s<0 ? "right_":"left_"
                    let x=s*160
                    var p=phone ? center+(top-center)/(1+sign*x/range):center+V2(x*k,0)
                    if !phone && input == .rolled {p.y+=0.4*x*k}
                    if !phone && input == .reversed {p.x=center.x-x*k}
                    if phone && input == .across {p.x+=x*k}
                    let c:Double=phone && input == .weak ? 0.42:0.96
                    joints[key+"shoulder"]=Landmark(x:Double(p.x/size.x),y:Double(p.y/size.y),confidence:c)
                    if !phone && input == .upright {
                        let hip=(center+V2(s*87,504)*k)/size
                        joints[key+"hip"]=Landmark(x:Double(hip.x),y:Double(hip.y),confidence:0.96)
                    }
                    if phone && s == -sign {
                        let d=V2(-sign*sin(pitch),cos(pitch))*504*k
                        let hip=(center+((top-center)+d)/(1+sign*s*87/range))/size
                        joints[key+"hip"]=Landmark(x:Double(hip.x),y:Double(hip.y),confidence:0.96)
                    }
                }
                var optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
                if phone && input == .stale {optics.inferredAt=0}
                return PoseFrame(pixelBuffer:ScanChecks.base,time:phone && input == .late ? 0.8:1,
                                 personCount:1,joints:joints,optics:input == .unscaled ? nil:optics)
            }
            guard let body=SharedBody(camera(false),camera(true),front:frame(false),other:frame(true),
                frontBody:true,sideBody:input == .measured,offset:offset,head:nil,plate:.bones,
                shape:nil,headFactor:1,trim:Trim(),previous:nil) else {fatalError("Lost frontal rig")}
            let rig=body.view(phone:false)
            let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(0,0,1))
            let expected:Float=input == .measured || input == .bridged ? pitch:0
            precondition(abs(atan2(-axis.z,-axis.y)-expected)<0.09,
                         "Unexpected oblique pitch \(input) \(sign) \(axis)")
        }
    }
}

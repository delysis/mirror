import Foundation
import simd

// At a close desk crop the facial landmarks magnify faster than the
// shoulders. The side camera still sees the hips and lateral travel.
func checkPairedClose() {
    for sign:Float in [-1,1] {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .whole
        mac.guides=true
        let start=ScanChecks.fixture(yaw:0,shoulders:176)
        let other=ScanChecks.fixture(yaw:sign*80*Float.pi/180,shoulders:128)
        var tick=0
        func emit(_ a:PoseFrame,_ shift:Float) {
            tick+=1
            let t=Double(tick)/30
            let side=other.joints.mapValues { j in
                Landmark(x:j.x+Double(shift)/1280,y:j.y,confidence:j.confidence)
            }
            phone.accept(PoseFrame(pixelBuffer:other.pixelBuffer,time:t-0.015,personCount:1,joints:side,
                                   mask:shift==0 ? other.mask:nil,face:other.face?.moved(by:V2(shift,0))))
            mac.accept(PoseFrame(pixelBuffer:a.pixelBuffer,time:t,personCount:1,joints:a.joints,mask:a.mask,face:a.face,head:a.head))
        }
        for _ in 0..<18 {emit(start,0)}
        mac.calibrate()
        for _ in 0..<55 {emit(start,0)}
        precondition(mac.calibrated && mac.stanceReading.relative)
        let base=mac.exposure.rig!,profile=phone.exposure(using:mac).rig!
        var peak=V4.zero,missing:Float=0
        @discardableResult func sample(_ step:Int,occluded:Bool=false,eyesOnly:Bool=false)->V4 {
            let t=Float(step)/60
            let z:Float=1/(1-0.52*t)
            let span:Float=176*z, center=V2(640,153+280*t)
            let faceScale:Float=span/320*(1+0.11*t)
            let eyes=center-V2(0,span*(0.64+0.05*t))
            let dx=V2(30.42*faceScale,0)
            var joints=[String:Landmark]()
            func add(_ key:String,_ p:V2) {
                guard (0...720).contains(p.y) else {return}
                joints[key]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.95)
            }
            for s:Float in [-1,1] {
                let key=s>0 ? "left_":"right_"
                add(key+"shoulder",center+V2(s*(occluded ? 0.4:0.5),0)*span)
                add(key+"hip",center+V2(s*0.27,1.50)*span)
                add(key+"eye",eyes+s*dx)
                if occluded {add(key+"elbow",center+V2(s*0.8,-0.1)*span)}
            }
            add("nose",eyes+V2(0,30*faceScale))
            let anchors=FaceAnchors(root:eyes+V2(0,-4)*faceScale,nose:eyes+V2(0,30)*faceScale,
                upperLip:eyes+V2(0,61)*faceScale,lowerLip:eyes+V2(0,61)*faceScale,
                leftTemple:eyes+V2(69,1)*faceScale,rightTemple:eyes-V2(69,1)*faceScale)
            let chin=eyes+V2(0,(102+12*t)*faceScale)
            let face=FaceFit(leftEye:eyes+dx,rightEye:eyes-dx,chin:chin,yaw:0,pitch:0,anchors:anchors)
            let head=HeadBox(center:eyes+V2(0,16)*faceScale,size:V2(repeating:152*faceScale),yaw:0,pitch:0)
            let a=PoseFrame(pixelBuffer:start.pixelBuffer,time:0,personCount:1,joints:joints,
                            face:eyesOnly ? nil:face,head:eyesOnly ? nil:head)
            emit(a,-sign*200*t)
            guard let m=mac.exposure.rig,let p=phone.exposure(using:mac).rig,
                  mac.guideReading?.linked==true else {fatalError("Lost pair")}
            let skull=m.transforms[1],jaw=m.transforms[25]
            let orbit=skull.point(-0.66,1517.74,y:-161.16)
            let width=simd_length(skull.dx)*60.84
            let tip=jaw.point(-0.66,1415.74,y:-177.16)
            let c1=Rig.discs[0]
            precondition(simd_distance(skull.camera(c1,m.scale),m.transforms[106].camera(c1,m.scale))<0.01)
            precondition(abs(p.scale/profile.scale-1)<0.02 &&
                         abs(simd_length(p.transforms[1].dz)/simd_length(profile.transforms[1].dz)-1)<0.02,
                         "Frontal magnification transferred to profile")
            let error=simd_abs(V4(m.scale/base.scale/z-1,width/(2*dx.x)-1,(orbit.y-eyes.y)/span,(tip.y-chin.y)/span))
            if eyesOnly {missing=max(missing,error.y)} else {peak=simd_max(peak,error)}
            return error
        }
        for i in 0...60 {sample(i)}
        for _ in 0..<6 {sample(60)}
        let close=sample(60)
        for _ in 0..<42 {sample(60,eyesOnly:true)}
        for _ in 0..<12 {sample(60,occluded:true)}
        for i in (0..<60).reversed() {sample(i)}
        for _ in 0..<6 {sample(0)}
        let returned=sample(0)
        print("Paired close",sign,"peak scale, eye span, eye and chin errors",peak,
              "near",close,"face gap",missing,"returned",returned)
        precondition(close.y<0.025 && missing<0.025 && peak.max()<0.075 && returned.max()<0.03,
                     "Lost paired head or torso scale during approach, occlusion or return")
    }
}

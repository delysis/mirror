import Foundation
import simd

// Hold a deep forward hinge while the front view can see just the face.
// The profile shoulder-to-hip vector measures forward bend, not lateral roll.
func checkHinge() {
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

import Foundation
import simd

// Both lenses see one full rotation past the rear, with hostile observations
// near the profile crossings. Only a front-facing lens can report a FaceFit.
func checkRearTurns() {
    let rad=Float.pi/180
    func wrap(_ degrees:Int)->Int {((degrees+540)%360)-180}
    var images=[Int:PoseFrame]()
    func image(_ angle:Int,_ phone:Bool)->PoseFrame {
        let key=angle+(phone ? 500:0)
        if let f=images[key] {return f}
        let f=ScanChecks.fixture(yaw:Float(angle)*rad,shoulders:phone ? 92:142)
        images[key]=f
        return f
    }

    var passed=true
    for placement in [-90,90] {
        for direction in [-1,1] {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .bones
            mac.guides=true
            var tick=0,previous=[Int:simd_quatf]()
            var jump=SIMD4<Float>.zero,error=SIMD4<Float>.zero,glanceError:Float=0
            var jumps=SIMD4<Int32>.zero,errors=SIMD4<Int32>.zero
            func step(_ degrees:Int,glance:Int=0,returning:Bool=false,calibration:Bool=false,
                      stallPhone:Bool?=nil,falseFace:Bool=false) {
                tick+=1
                let body=degrees*direction,head=body+glance*(placement>0 ? 1:-1)
                func frame(_ lateral:Bool)->PoseFrame {
                    let delta=lateral ? placement:0
                    let view=wrap(body+delta),look=wrap(head+delta)
                    let f=image(view,lateral),h=image(look,lateral)
                    var joints=f.joints
                    for key in ["nose","left_eye","right_eye"] {
                        joints[key]=abs(look)<=94 ? h.joints[key]:nil
                    }
                    if !calibration {
                        // Briefly lose the far shoulder and hip in profile.
                        if (!lateral && (88...92).contains(degrees)) ||
                            (lateral && returning && (178...182).contains(degrees)) {
                            joints["right_shoulder"]=nil
                            joints["left_hip"]=nil
                        }
                        // In addition to three bad frames in one detector,
                        // reverse both cameras' labels for 0.4 s on the back.
                        if (!returning && (144...166).contains(degrees)) ||
                            (!lateral && !returning && (132...136).contains(degrees)) ||
                            (lateral && returning && (122...126).contains(degrees)) {
                            for site in ["shoulder","hip"] {
                                joints["left_"+site]=f.joints["right_"+site]
                                joints["right_"+site]=f.joints["left_"+site]
                            }
                        }
                    }
                    return PoseFrame(pixelBuffer:f.pixelBuffer,time:10+Double(tick)/30-(lateral ? 0.012:0),
                        personCount:1,joints:joints,mask:f.mask,
                        face:falseFace && !lateral ? image(0,false).face:(calibration || abs(look)<=70 ? h.face:nil),
                        head:calibration || abs(look)<=85 ? h.head:nil)
                }
                if stallPhone != true {phone.accept(frame(true))}
                if stallPhone != false {mac.accept(frame(false))}
                guard !calibration else {return}
                for lens in [mac,phone] {
                    if stallPhone==lens.isPhone {continue}
                    let delta=lens.isPhone ? placement:0
                    let view=lens.exposure(using:mac)
                    let bearing=abs(wrap(body+delta))
                    if bearing>=100 {precondition(!view.facing.mirrored,"Reflected rear at \(bearing)°")}
                    if bearing<=65 {precondition(view.facing.mirrored,"Direct front at \(bearing)°")}
                    guard let rig=view.rig else {fatalError("Rear turn lost rig at \(body)°")}
                    // Quaternion distance is invariant under q ↔ -q and the
                    // ±180° seam. Test all seven cervical links, not just C1.
                    for index in [0,130,1]+Array(106...112) {
                        let bone=rig.transforms[index]
                        precondition(bone.active,"Inactive rear bone \(index) at \(body)°")
                        let q=bone.orientation(rig.scale)
                        let key=index+(lens.isPhone ? Rig.count:0)
                        let site=index==0 ? 0:index==130 ? 1:index==1 ? 2:3
                        if let last=previous[key] {
                            let d=2*acos(min(1,abs(simd_dot(q.vector,last.vector))))/rad
                            if d>jump[site] {jump[site]=d;jumps[site]=Int32(tick)}
                        }
                        previous[key]=q
                        let axis=q.act(CameraPoint(1,0,0))
                        // A neck link can share the turn between head and chest.
                        let target=site==2 ? head:site==3 ? (head+body)/2:body
                        let diff=atan2(axis.z,axis.x)-Float(target+delta)*rad
                        let e=abs(atan2(sin(diff),cos(diff)))/rad
                        precondition(e.isFinite)
                        if e>error[site] {error[site]=e;errors[site]=Int32(tick)}
                        if site==2 && glance==60 {glanceError=max(glanceError,e)}
                    }
                }
            }
            for _ in 0..<18 {step(0,calibration:true)}
            mac.calibrate()
            for _ in 0..<55 {step(0,calibration:true)}
            precondition(mac.calibrated && mac.stanceReading.relative)
            for angle in stride(from:0,through:180,by:2) {step(angle)}
            for _ in 0..<8 {step(180)}
            // The face reappears on the phone only. The Mac sees the nape.
            for angle in stride(from:2,through:60,by:2) {step(180,glance:angle)}
            for _ in 0..<10 {step(180,glance:60)}
            for angle in stride(from:58,through:0,by:-2) {step(180,glance:angle)}
            // Each feed stalls in turn. A frontal false positive on the
            // nape must not pull the chest through a half-turn.
            for stall in [true,false] {
                for i in 0..<12 {step(180,stallPhone:stall,falseFace:i>=7)}
                let active=stall ? mac:phone
                precondition(active.guideReading?.linked==false,"Advertised a stale pair")
                for _ in 0..<5 {step(180)}
                precondition(mac.guideReading?.linked==true,"Failed to relink after a stall")
            }
            for angle in stride(from:182,through:210,by:2) {step(angle)}
            for angle in stride(from:208,through:0,by:-2) {step(angle,returning:true)}
            for _ in 0..<10 {step(0)}
            print("Rear",placement,direction,"chest/pelvis/skull/neck jumps",jump,"at",jumps,
                  "heading error",error,"at",errors,"glance",glanceError)
            if jump.x>7 || jump.y>8 || jump.z>10 || jump.w>14 ||
                error.x>6 || error.y>6 || error.z>10 || error.w>44 || glanceError>12 {passed=false}
        }
    }
    precondition(passed,"Rear turn exceeded rotation or heading bounds")
}

#if REAR_TURN_MAIN
@main enum RearTurnChecks {static func main(){checkRearTurns()}}
#endif

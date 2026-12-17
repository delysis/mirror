import Foundation
import simd

// A single reversed shoulder pair on the last neutral scan frame used to
// leave the chest at 146° and the hips at 78° indefinitely. A resumed Mac
// feed could also choose a false rear heading before the first phone frame.
func checkHeadingRecovery() {
    enum Fault:CaseIterable {case scanShoulders, resumeHips, resumeBoth, staleBoth, turnBack, turnHips}
    let rad=Float.pi/180
    var passed=true
    for placement in [-71,75] {
        let sign=placement<0 ? 1:-1
        var images=[Int:PoseFrame]()
        func image(_ angle:Int,_ lateral:Bool)->PoseFrame {
            let key=angle+(lateral ? 500:0)
            if images[key]==nil {
                images[key]=ScanChecks.fixture(yaw:Float(angle)*rad,shoulders:lateral ? 92:142)
            }
            return images[key]!
        }
        for fault in Fault.allCases {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .whole
            mac.guides=true
            var tick=0
            func step(_ turn:Int=0,bad:Bool=false,stallPhone:Bool=false) {
                tick+=1
                func frame(_ lateral:Bool)->PoseFrame {
                    let delta=lateral ? placement:0
                    let chest=fault == .turnHips ? min(turn,84):turn
                    let angle=chest*sign+delta
                    let f=image(angle,lateral)
                    var joints=f.joints
                    if chest != turn {
                        let legs=image(turn*sign+delta,lateral)
                        for site in ["left_hip","right_hip","left_knee","right_knee","left_ankle","right_ankle"] {
                            joints[site]=legs.joints[site]
                        }
                    }
                    if bad && (!lateral || fault == .resumeBoth || fault == .staleBoth) {
                        for site in ["shoulder","hip"] {
                            if site=="hip" && fault == .scanShoulders {continue}
                            if site=="shoulder" && fault == .resumeHips {continue}
                            joints["left_"+site]=f.joints["right_"+site]
                            joints["right_"+site]=f.joints["left_"+site]
                        }
                    }
                    return PoseFrame(pixelBuffer:f.pixelBuffer,time:10+Double(tick)/30-(lateral ? 0.01:0),
                                     personCount:1,joints:joints,mask:f.mask,
                                     face:abs(angle)<=75 ? f.face:nil,head:abs(angle)<=85 ? f.head:nil)
                }
                if bad && fault != .scanShoulders {
                    mac.accept(frame(false));phone.accept(frame(true))
                } else {
                    if !stallPhone {phone.accept(frame(true))}
                    mac.accept(frame(false))
                }
            }
            for _ in 0..<18 {step()}
            mac.calibrate()
            var injected=false
            for _ in 0..<60 where mac.progress != nil {
                let bad=fault == .scanShoulders && !injected && (mac.progress ?? 0)>0.97
                step(bad:bad)
                injected = injected || bad
            }
            precondition(mac.calibrated && mac.progress==nil)
            // Read the bones sent to Metal. Matching panes alone cannot
            // detect a common false heading or a torso pinned to the twist limit.
            var previous=[Int:Float]()
            var jump:Float=0
            func error(_ turn:Int,monitor:Bool=false)->V2 {
                precondition(mac.guideReading?.linked==true)
                var worst=V2.zero
                for lens in [mac,phone] {
                    guard let rig=lens.exposure(using:mac).rig else {fatalError("No paired rig")}
                    let expected=Float(turn*sign+(lens.isPhone ? placement:0))*rad
                    for (i,bone) in [0,130].enumerated() {
                        let t=rig.transforms[bone]
                        precondition(t.active)
                        let yaw=atan2(-t.depth.x*rig.scale,t.dx.x)
                        precondition(yaw.isFinite)
                        if monitor {
                            let key=bone+(lens.isPhone ? Rig.count:0)
                            if let last=previous[key] {
                                jump=max(jump,abs(atan2(sin(yaw-last),cos(yaw-last)))/rad)
                            }
                            previous[key]=yaw
                        }
                        let d=yaw-expected
                        worst[i]=max(worst[i],abs(atan2(sin(d),cos(d)))/rad)
                    }
                }
                return worst
            }
            let recovering=fault == .turnBack || fault == .turnHips
            switch fault {
            case .scanShoulders:precondition(injected)
            case .resumeHips,.resumeBoth,.staleBoth:
                for _ in 0..<6 {step()}
                mac.freeze()
                // A long pause deliberately expires the short heading prior.
                tick += fault == .staleBoth ? 60:8
                mac.freeze()
                step(bad:true)
            case .turnBack,.turnHips:
                // No label swaps or reset. Turn toward the phone, then
                // lose its broad view for 100 ms just as motion reverses.
                // Turning together used to leave both bones facing back.
                // An extra 6° of pelvis travel left only the hips pinned.
                for _ in 0..<24 {step()}
                for t in stride(from:3,through:90,by:3) {step(t)}
                precondition(error(90).max()<12,"Failed to follow the outbound turn")
                for t in stride(from:87,through:0,by:-3) {
                    step(t,stallPhone:t>=81)
                    if t<78 {precondition(error(t,monitor:true).max()<25,"Lost heading on return")}
                }
            }
            var rest=V2.zero,moving=V2.zero
            let settle=fault == .staleBoth ? 55:recovering ? 5:30
            for i in 0..<90 {
                step()
                let current=error(0,monitor:true)
                if i>=settle {rest=simd_max(rest,current)}
            }
            for t in stride(from:2,through:36,by:2) {step(t);moving=simd_max(moving,error(t))}
            for t in stride(from:34,through:0,by:-2) {step(t);moving=simd_max(moving,error(t))}
            print("Heading recovery",placement,fault,"chest/hip errors at rest",rest,"turn",moving,"jump",jump)
            if rest.max()>5 || moving.max()>12 || jump>12 {passed=false}
        }
    }
    precondition(passed,"Paired heading stayed on an incorrect branch")
}

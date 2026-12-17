import CoreVideo
import Foundation
import simd

// Move the knees with both hips hidden, keeping head and chest fixed.
func checkProfileKneeScale() {
    for sign:Float in [-1,1] {
        let span:Float=100
        let side=ScanChecks.fixture(yaw:sign * .pi/2,shoulders:span)
        var tracker=ProfileTracker()
        var peak:Float=0
        for tick in 1...36 {
            var joints=side.joints
            if tick>8 {
                for name in ["left_","right_"] {
                    joints[name+"hip"]=nil
                    let p=joints[name+"knee"]!
                    joints[name+"knee"]=Landmark(x:p.x,y:p.y-0.44*Double(span)/720,confidence:p.confidence)
                }
            }
            let frame=PoseFrame(pixelBuffer:side.pixelBuffer,time:Double(tick)/30,personCount:1,
                                joints:joints,mask:side.mask,face:side.face,head:side.head)
            guard let fit=tracker.update(frame,tracked:nil,torsoRatio:1.5) else {fatalError("Lost profile during knee lift")}
            peak=max(peak,abs(simd_length(fit.projection.right)*320/span-1))
        }
        print("Profile knee lift",sign,"scale drift",peak)
        precondition(peak<0.02,"A bent knee resized the torso")
    }
}

/// A posterior jacket bulge, a moving forearm and alternating missing hip
/// landmarks all leave the real spine still. A change on both sides of
/// the waist and a forward bend, by contrast, should move the spine.
func checkProfileStability() {
    checkProfileKneeScale()
    for degrees in [-90,-70,70,90] {
        let sign:Float=degrees<0 ? -1:1
        let span:Float=128
        let front=ScanChecks.fixture(yaw:0,shoulders:138)
        let side=ScanChecks.fixture(yaw:Float(degrees) * .pi/180,depth:0.72,shoulders:span)
        let mac=Session()
        mac.plate = .back
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}

        func sample(jacket:Float=0,curve:Float=0,sleeve:Bool=false,missing:String?=nil,
                    forward:Float=0)->PoseFrame {
            let mask=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
            precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
            defer {CVPixelBufferUnlockBaseAddress(mask,[])}
            let data=CVPixelBufferGetBaseAddress(mask)!
            let stride=CVPixelBufferGetBytesPerRow(mask)
            for y in 0..<360 {
                let level=(Float(2*y+1)-153)/span
                let axis=640+forward*clipped(1-level/1.5,0,1)*span*sign
                let waist=(0.30...1.18).contains(level)
                let rear=waist ? 0.32-0.17*(level-0.72)+jacket+curve:0.33
                let belly=waist ? 0.40-0.12*(level-0.72)-curve:0.33
                let a=Int((axis-sign*rear*span)/2), b=Int((axis+sign*belly*span)/2)
                memset(data+y*stride,0,stride)
                memset(data+y*stride+min(a,b),255,abs(a-b)+1)
            }
            var joints=side.joints
            if let missing {joints[missing]=nil}
            if sleeve {
                func point(_ x:Float,_ y:Float)->Landmark {
                    Landmark(x:Double(640+x*sign*span)/1280,y:Double(153+y*span)/720,confidence:0.94)
                }
                joints["left_elbow"]=point(-0.45,0.64)
                joints["left_wrist"]=point(-0.36,1.15)
            }
            if forward>0 {
                for (key,j) in joints where j.y<side.joints["left_hip"]!.y {
                    joints[key]=Landmark(x:j.x+Double(forward*sign*span)/1280,y:j.y,confidence:j.confidence)
                }
            }
            return PoseFrame(pixelBuffer:side.pixelBuffer,time:0,personCount:1,joints:joints,mask:mask,
                             face:forward==0 ? side.face:nil,head:forward==0 ? side.head:nil)
        }

        var tick=0
        func step(_ f:PoseFrame,_ count:Int=1) {
            for _ in 0..<count {
                tick+=1
                let t=Double(tick)/30
                phone.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:t-0.016,personCount:1,joints:f.joints,
                                       mask:f.mask,face:f.face,head:f.head))
                mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,joints:front.joints,
                                     mask:front.mask,face:front.face,head:front.head))
            }
        }
        // Actual rendered joints in atlas millimetres, relative to the
        // upper spine. Positive x points forward from either camera side.
        func measure()->V2 {
            guard let rig=phone.exposure(using:mac).rig else {fatalError("Lost side rig")}
            func x(_ i:Int)->Float {
                rig.transforms[105+i].camera(Rig.discs[i],rig.scale).x*sign/rig.scale
            }
            return V2(x(16)-x(7),x(24)-x(7))
        }
        step(side,18)
        mac.calibrate()
        step(side,55)
        precondition(mac.calibrated && mac.stanceReading.relative)
        step(sample(),16)
        let neutral=measure()
        step(sample(jacket:0.13),12)
        let bulge=abs(measure().x-neutral.x)
        step(sample(curve:0.12),20)
        let bent=measure()
        let blocked=sample(curve:0.12,sleeve:true)
        var arm:Float=0, hip:Float=0, lean:Float=0
        for _ in 0..<5 {
            step(blocked)
            arm=max(arm,abs(measure().x-bent.x))
        }
        for key in ["left_hip","right_hip"] {
            let single=sample(curve:0.12,missing:key)
            for _ in 0..<5 {
                step(single)
                hip=max(hip,simd_length(measure()-bent))
                lean=max(lean,abs(mac.stanceReading.lean ?? .infinity))
            }
        }
        step(sample(),18)
        let returned=measure()
        for i in 1...15 {step(sample(forward:Float(i)/20))}
        step(sample(forward:0.75),12)
        let flexion=mac.stanceReading.lean ?? 0
        print("Profile",degrees,"jacket",bulge,"sleeve",arm,"missing hip",hip,
              "mm • curve",neutral.x-bent.x,"mm • lean",lean*180 / .pi,"→",flexion*180 / .pi)
        precondition(bulge<4 && arm<2.5,"A changing jacket or sleeve moved a stationary spine")
        precondition(hip<9 && lean<0.016,"Dropping a hip moved the midpoint")
        precondition(abs(degrees)<90 || neutral.x-bent.x>10,"A supported lumbar curve was lost")
        precondition(simd_distance(neutral,returned)<4,"Back stayed bent after the contour recovered")
        precondition(abs(flexion-atan2(0.75,1.5))<0.045 && measure().y < -165,
                     "A real forward bend stopped reaching the spine")
    }
}

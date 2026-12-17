import CoreVideo
import Foundation
import simd

// One camera, no seam, no joint motion at the hips. The only change
// between the two profile holds is the posterior outline near the pelvis.
func checkMacRock() {
    let span:Float=140
    let front=ScanChecks.fixture(yaw:0,shoulders:span)
    let blank=ScanChecks.buffer(front.width,front.height,kCVPixelFormatType_32BGRA)
    precondition(CVPixelBufferLockBaseAddress(blank,[])==0)
    memset(CVPixelBufferGetBaseAddress(blank)!,0,CVPixelBufferGetBytesPerRow(blank)*front.height)
    CVPixelBufferUnlockBaseAddress(blank,[])
    for sign:Float in [-1,1] {
        let mac=Session()
        mac.plate = .bones
        mac.guides=true
        mac.stance=true
        mac.transition(.live)
        defer {mac.transition(.off)}

        let yaw=sign*1.46
        func profile(_ angle:Float)->PoseFrame {
            let f=ScanChecks.fixture(yaw:yaw,shoulders:span)
            let mask=f.mask!,hipY=Float(f.joints["left_hip"]!.y)*Float(f.height)
            precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
            let row=CVPixelBufferGetBytesPerRow(mask)
            let ptr=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
            // Rotate the posterior curve about the hip as in ContourChecks.
            for j in 0..<CVPixelBufferGetHeight(mask) {
                let y=(Float(j*2+1)-hipY)/span
                guard abs(y)<0.56 else {continue}
                for i in 0..<CVPixelBufferGetWidth(mask) {
                    let x=(Float(f.width/2)-Float(i*2+1))*sign/span
                    guard x>0 else {continue}
                    let v=x*sin(angle)+y*cos(angle),u=x*cos(angle)-y*sin(angle)
                    let edge:Float=0.31+0.095*exp(-pow((v-0.04)/0.34,2))
                    ptr[j*row+i]=u<=edge ? 255:0
                }
            }
            CVPixelBufferUnlockBaseAddress(mask,[])
            return f
        }
        let neutral=profile(0)
        var tick=0
        func hold(_ f:PoseFrame,_ n:Int) {
            for _ in 0..<n {
                tick+=1
                mac.accept(PoseFrame(pixelBuffer:blank,time:Double(tick)/30,personCount:1,
                                     joints:f.joints,mask:f.mask,face:f.face,head:f.head))
            }
        }
        let steps=(1..<14).map {ScanChecks.fixture(yaw:Float($0)*yaw/14,shoulders:span)}
        func turn(toSide:Bool) {
            for i in steps.indices {hold(steps[toSide ? i:steps.count-1-i],2)}
        }
        hold(front,18)
        mac.calibrate()
        hold(front,50)
        precondition(mac.scanStatus?.stage == .side,"Mac scan never reached Side")
        turn(toSide:true)
        hold(neutral,65)
        precondition(mac.scanStatus?.stage == .returning,"Mac scan never reached Return")
        turn(toSide:false)
        hold(front,65)
        precondition(mac.calibrated && mac.scanStatus==nil && !mac.dual,"Mac-only Rescan failed")
        precondition(mac.stanceReading.rock==nil,"Front view reported sagittal tilt")
        turn(toSide:true)
        hold(neutral,45)
        for target:Float in [0,0.15,-0.15,0] {
            hold(profile(target),24)
            guard let rig=mac.exposure.rig else {fatalError("Missing Mac profile rig")}
            let chest=rig.transforms[0],hip=rig.transforms[130]
            precondition(abs(atan2(chest.dz.x,-chest.dz.y))<0.02,"Pelvic motion tipped the chest")
            let axis=hip.point(0,848,y:-154)-hip.point(0,848,y:1)
            let actual=atan2(axis.y,axis.x*sign)
            let guides=mac.exposure.checks(rig)
            let kinds=stride(from:1,to:guides.count,by:2).map{guides[$0].x}
            precondition(kinds.contains(3) && kinds.contains(4),"Mac profile is missing the neutral or live axis")
            guard let reading=mac.stanceReading.rock else {fatalError("No Mac profile rock at yaw \(yaw)")}
            precondition(abs(reading-target)<0.065,"Wrong Mac rock at yaw \(yaw), expected \(target), got \(reading)")
            precondition(hip.active && simd_length(axis)>span*0.28,"Collapsed profile axis")
            precondition(abs(actual-reading)<0.025,"Rendered pelvis disagrees with Mac rock at yaw \(yaw)")
        }
        turn(toSide:false)
        hold(front,40)
        precondition(mac.activeFit != nil && mac.stanceReading.rock==nil,"Stale Mac rock after facing front")
        mac.calibrate()
        hold(front,50)
        turn(toSide:true)
        hold(neutral,65)
        precondition(mac.scanStatus?.stage == .returning)
        mac.calibrate()
        hold(profile(0.15),24)
        precondition(mac.calibrated && mac.progress==nil && mac.stanceReading.rock==nil,
                     "Canceled scan must not publish the unfinished side reference")

        // The phone can still contribute the same contour even with the
        // Mac hips cropped out and only one visible near hip in profile.
        let pair=Session()
        pair.togglePhone()
        let phone=pair.phone!
        pair.transition(.live);phone.transition(.live)
        defer {pair.transition(.off)}
        func linked(_ side:PoseFrame,_ frames:Int,partial:Bool=false,roll:Float=0) {
            for _ in 0..<frames {
                tick+=1
                let t=Double(tick)/30
                var a=front.joints,b=side.joints
                if partial {
                    a=a.filter{!$0.key.hasSuffix("hip") && !$0.key.hasSuffix("knee") && !$0.key.hasSuffix("ankle")}
                    b.removeValue(forKey:sign>0 ? "left_hip":"right_hip")
                }
                phone.accept(PoseFrame(pixelBuffer:blank,time:t-0.012,personCount:1,joints:b,
                                       mask:side.mask,face:side.face,head:side.head))
                let depth=SpatialPose(shoulders:V2(640,153),hips:V2(640,363),spine:V2(640,258),
                    torsoYaw:0,pelvisYaw:0,pitch:0,roll:0,pelvisRoll:roll,span:span,length:210,
                    quality:0.94,time:t)
                pair.accept(PoseFrame(pixelBuffer:blank,time:t,personCount:1,joints:a,
                                      mask:partial ? nil:front.mask,face:front.face,head:front.head,
                                      spatial:partial ? nil:depth))
            }
        }
        linked(neutral,18)
        pair.calibrate()
        linked(neutral,55)
        precondition(pair.calibrated && pair.stanceReading.paired)
        for angle:Float in [0.19,-0.19,0] {
            linked(neutral,30,roll:angle)
            let hip=pair.exposure.rig!.transforms[130]
            let axis=hip.point(87,811,y:-80)-hip.point(-87,811,y:-80)
            precondition(abs(atan2(axis.y,axis.x)-angle)<0.04 && abs((pair.stanceReading.level ?? .nan)-angle)<0.04,
                         "A level pair of 2D dots overrode a confirmed lift")
        }
        for angle:Float in [0.15,-0.15,0] {
            linked(profile(angle),30,partial:true)
            let hip=phone.exposure(using:pair).rig!.transforms[130]
            let axis=hip.point(0,848,y:-154)-hip.point(0,848,y:1)
            precondition(pair.stanceReading.level==nil,"Missing front hips left stale Level")
            precondition(abs((pair.stanceReading.rock ?? .nan)-angle)<0.05 &&
                         abs(atan2(axis.y,axis.x*sign)-angle)<0.05,"Profile lost rock with cropped front hips")
        }
        pair.reset()
        linked(profile(0.15),20)
        precondition(pair.stanceReading.rock==nil,"A reset reused the previous side reference")
    }
    print("PASS pelvic rock • single and paired profiles, no seam, rendered angle, cropped hips and return")
}

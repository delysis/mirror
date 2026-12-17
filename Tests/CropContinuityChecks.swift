import CoreVideo
import Foundation
import simd

// The wearer rises until the head clears the Mac frame. The phone keeps
// seeing the trunk at the same distance. Feed raw frames into both sessions.
func checkCropContinuity() {
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live)
    phone.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .bones
    mac.guides=true
    let front=ScanChecks.fixture(yaw:0,shoulders:142)
    let profile=ScanChecks.fixture(yaw:.pi/2,shoulders:92)
    var tick=0
    func feed(_ a:PoseFrame,_ b:PoseFrame) {
        tick+=1
        func timed(_ f:PoseFrame,_ delay:Double)->PoseFrame {
            PoseFrame(pixelBuffer:f.pixelBuffer,time:Double(tick)/30-delay,
                      personCount:f.personCount,joints:f.joints,mask:f.mask,face:f.face,head:f.head)
        }
        phone.accept(timed(b,0.02))
        mac.accept(timed(a,0))
    }

    // Translate the synthetic matte and observations together. Keep the
    // visible part of the face rectangle until its bottom crosses the edge.
    func move(_ f:PoseFrame,up:Int,right:Int=0)->PoseFrame {
        let src=f.mask!,dst=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(src,.readOnly)==0 && CVPixelBufferLockBaseAddress(dst,[])==0)
        let n=right/2
        for row in 0..<360 {
            let output=CVPixelBufferGetBaseAddress(dst)!+row*CVPixelBufferGetBytesPerRow(dst)
            memset(output,0,640)
            if row+up/2<360 {
                let input=CVPixelBufferGetBaseAddress(src)!+(row+up/2)*CVPixelBufferGetBytesPerRow(src)
                memcpy(output+n,input,640-n)
            }
        }
        CVPixelBufferUnlockBaseAddress(dst,[])
        CVPixelBufferUnlockBaseAddress(src,.readOnly)
        let delta=V2(Float(right),-Float(up))
        let joints=f.joints.compactMapValues { j -> Landmark? in
            let y=j.y-Double(up)/Double(f.height)
            guard (0...1).contains(y) else {return nil}
            return Landmark(x:j.x+Double(right)/Double(f.width),y:y,confidence:j.confidence)
        }
        let head=f.head.flatMap { h -> HeadBox? in
            let center=h.center+delta
            let bottom=center.y+h.size.y/2,top=max(0,center.y-h.size.y/2)
            guard bottom>top else {return nil}
            return HeadBox(center:V2(center.x,(top+bottom)/2),size:V2(h.size.x,bottom-top),yaw:h.yaw,pitch:h.pitch)
        }
        return PoseFrame(pixelBuffer:f.pixelBuffer,time:0,personCount:1,joints:joints,mask:dst,
                         face:joints["left_eye"]==nil ? nil:f.face?.moved(by:delta),head:head)
    }

    for _ in 0..<18 {feed(front,profile)}
    mac.calibrate()
    for _ in 0..<55 {feed(front,profile)}
    precondition(mac.calibrated && mac.stanceReading.relative)
    func measure(_ rig:Rig)->V2 {
        let a=rig.transforms[0].point(0,1315,y:-77),b=rig.transforms[130].point(0,811,y:-80)
        return V2(rig.scale,simd_distance(a,b))
    }
    let rest=measure(mac.exposure.rig!),side=measure(phone.exposure(using:mac).rig!)
    var failures=[String](),held=0,worst=V2.zero
    func step(_ a:PoseFrame,_ b:PoseFrame,_ phase:String,zoom:Float=1) {
        feed(a,b)
        guard let m=mac.exposure.rig,let p=phone.exposure(using:mac).rig else {
            failures.append("\(phase) lost rig at \(tick)");return
        }
        if mac.guideReading?.holding==true {held+=1}
        let ratio=measure(m)/rest
        let error=simd_abs(ratio/zoom-1)
        worst=simd_max(worst,error)
        if error.x>0.15 || error.y>0.17 {
            failures.append("\(phase) at \(tick) \(mac.status) scale/trunk \(ratio), expected \(zoom)")
        }
        let drift=simd_abs(measure(p)/side-1)
        if drift.x>0.06 || drift.y>0.09 {failures.append("\(phase) phone drift \(drift)")}
    }
    for i in 1...20 {step(move(front,up:i*6),move(profile,up:i*4),"rise")}
    let high=move(front,up:120),steady=move(profile,up:80)
    precondition(high.head==nil && high.face==nil && steady.head != nil)
    func missing(_ suffix:String)->PoseFrame {
        PoseFrame(pixelBuffer:high.pixelBuffer,time:0,personCount:1,
                  joints:high.joints.filter{!$0.key.hasSuffix(suffix)},mask:high.mask)
    }
    let shoulders=missing("_hip"),hips=missing("_shoulder")
    let blank=PoseFrame(pixelBuffer:high.pixelBuffer,time:0,personCount:0,joints:[:])
    var bad=high.joints
    let pivot=bad["left_shoulder"]!.y
    for key in ["left_shoulder","right_shoulder","left_hip","right_hip"] {
        let j=bad[key]!
        bad[key]=Landmark(x:0.5+0.48*(j.x-0.5),y:pivot+0.48*(j.y-pivot),confidence:0.92)
    }
    let tiny=PoseFrame(pixelBuffer:high.pixelBuffer,time:0,personCount:1,joints:bad,mask:high.mask)
    for (phase,frame,count) in [("cropped",high,6),("shoulders",shoulders,8),("hips",hips,8),
                                ("false",tiny,18),("hold",blank,6),("recover",high,20),
                                ("long hip-only",hips,24),("reacquire",tiny,8),("return",high,20)] {
        for _ in 0..<count {step(frame,steady,phase)}
        #if CROP_CONTINUITY_MAIN
        print(phase,mac.status,mac.exposure.rig.map{measure($0)/rest} as Any)
        #endif
    }
    // True forward travel changes the phone's horizontal position.
    for i in 1...30 {
        let zoom:Float=1/(1-0.2*Float(i)/30)
        let next=ScanChecks.fixture(yaw:0,shoulders:142*zoom)
        step(move(next,up:120),move(profile,up:80,right:i*4),"approach",zoom:zoom)
    }
    let final=mac.exposure.rig.map{measure($0)/rest} ?? .zero
    if abs(final.x-1.25)>0.075 || abs(final.y-1.25)>0.075 {
        failures.append("Cropped approach missed target 1.25, got \(final)")
    }
    print("Cropped paired shoulders • max scale and trunk error",worst,"held frames",held,"approach",final)
    precondition(held>0 && failures.isEmpty,failures.prefix(8).joined(separator:"\n"))
}

#if CROP_CONTINUITY_MAIN
@main enum CropContinuityChecks {
    static func main() {checkCropContinuity()}
}
#endif

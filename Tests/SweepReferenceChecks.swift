import CoreVideo
import Foundation
import simd

/// A stationary profile silhouette with a separately moving waistband. The
/// fitted shape and the guide link can both survive loss of the sensor zeros.
func checkSweepReference() {
    let mac=Session()
    mac.togglePhone()
    let phone=mac.phone!
    mac.transition(.live)
    phone.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .bones
    mac.guides=true
    mac.stance=true
    let span:Float=116
    let front=ScanChecks.fixture(yaw:0,shoulders:138)
    let profile=ScanChecks.fixture(yaw:.pi/2,shoulders:span)
    let hipY=Float(profile.joints["left_hip"]!.y)*Float(profile.height)
    func seam(_ shift:Float,_ rock:Float,_ confidence:Double=0.94)->PoseFrame {
        let image=ScanChecks.buffer(profile.width,profile.height,kCVPixelFormatType_32BGRA)
        precondition(CVPixelBufferLockBaseAddress(image,[])==0)
        defer {CVPixelBufferUnlockBaseAddress(image,[])}
        let stride=CVPixelBufferGetBytesPerRow(image)
        let pixels=CVPixelBufferGetBaseAddress(image)!
        memset(pixels,0,stride*profile.height)
        let center=Float(profile.width)/2+shift*span
        let slope=tan(0.062+rock)
        for x in Int(center)-40...Int(center)+40 {
            let edge=hipY-span*0.233+(Float(x)-center)*slope
            for y in Int(hipY-78)...Int(hipY+32) {
                memset(pixels+y*stride+x*4,Float(y)>edge ? 156:53,4)
            }
        }
        var joints=profile.joints
        for name in ["left_hip","right_hip"] {
            let old=joints[name]!
            joints[name]=Landmark(x:old.x+Double(shift*span)/Double(profile.width),y:old.y,confidence:confidence)
        }
        return PoseFrame(pixelBuffer:image,time:0,personCount:1,joints:joints,mask:profile.mask,
                         face:profile.face,head:profile.head)
    }
    let neutral=seam(0,0),moved=seam(0.12,0.18)
    // Keep a plausible waist and head but cut out the shoulder anchor. A
    // nonnil mask can fail the fit even when its lower rows pass Sweep.
    func rejected(_ yaw:Float,_ width:Float)->PoseFrame {
        let frame=ScanChecks.fixture(yaw:yaw,shoulders:width)
        let mask=frame.mask!
        precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
        defer {CVPixelBufferUnlockBaseAddress(mask,[])}
        let stride=CVPixelBufferGetBytesPerRow(mask)
        memset(CVPixelBufferGetBaseAddress(mask)!+65*stride,0,30*stride)
        return frame
    }
    let badFront=rejected(0,138),badSide=rejected(.pi/2,span)
    // The synthetic crown constrains the skull only on measured frames.
    // A short fade must preserve its image without repeating that constraint.
    do {
        let solo=Session()
        solo.transition(.live)
        defer {solo.transition(.off)}
        solo.plate = .bones
        func crown(_ time:Double,_ mask:CVPixelBuffer?)->Float {
            solo.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:time,personCount:1,
                                  joints:front.joints,mask:mask,face:front.face,head:front.head))
            return solo.exposure.rig!.transforms[1].side.z
        }
        precondition(crown(0,front.mask)>0)
        precondition(crown(0.05,badFront.mask)==0 && solo.exposure.frame?.mask === front.mask)
        precondition(crown(0.20,nil)==0 && solo.exposure.frame?.mask === front.mask)
        precondition(crown(0.45,badFront.mask)==0 && solo.exposure.frame?.mask==nil)
        precondition(crown(0.50,front.mask)>0)
    }
    var tick=0,failures=[String]()
    func feed(_ side:PoseFrame,_ count:Int,macView:PoseFrame=front,people:Int=1) {
        for _ in 0..<count {
            tick+=1
            let t=Double(tick)/30
            phone.accept(PoseFrame(pixelBuffer:side.pixelBuffer,time:t-0.016,personCount:people,
                                   joints:side.joints,mask:side.mask,face:side.face,head:side.head,
                                   subjectID:people==1 ? 8:nil))
            mac.accept(PoseFrame(pixelBuffer:macView.pixelBuffer,time:t,personCount:1,joints:macView.joints,
                                 mask:macView.mask,face:macView.face,head:macView.head,subjectID:4))
        }
    }
    func test(_ label:String,_ sample:PoseFrame=moved) {
        feed(sample,20)
        let r=mac.stanceReading
        let values=V4(r.lean ?? .nan,r.shift ?? .nan,r.rock ?? .nan,r.level ?? .nan)
        if !mac.calibrated || mac.guideReading?.linked != true || !r.relative ||
            !(0..<4).allSatisfy({values[$0].isFinite}) ||
            simd_abs(values-V4(-0.08,0.12,0.18,0)).max()>0.04 {
            failures.append("\(label) relative \(r.relative), lean/shift/rock/level \(values)")
        }
    }
    feed(neutral,18)
    mac.calibrate()
    feed(neutral,6)
    let count=mac.scanStatus?.count
    feed(badSide,3)
    precondition(phone.exposure(using:mac).frame?.mask === neutral.mask,"Lost the short display fade")
    precondition(count==6 && mac.scanStatus?.count==count,"Rejected profile mask entered neutral scan")
    feed(neutral,55)
    test("Neutral scan")
    test("Weaker hips",seam(0.12,0.18,0.30))
    test("Recovered hips")
    mac.freeze()
    tick+=360
    mac.freeze()
    test("Twelve-second freeze")

    // One ambiguous phone observation interrupts the reference. Only
    // require relative output after a fresh neutral and a successful Sweep.
    feed(neutral,1,people:2)
    feed(neutral,60)
    precondition(mac.canSweep)
    mac.startSweep()
    feed(badSide,6)
    precondition(mac.scanProgress==0,"Rejected profile mask entered Sweep")
    feed(neutral,6,macView:badFront)
    precondition(mac.exposure.frame?.mask === front.mask,"Lost the front display fade")
    precondition(mac.scanProgress==0,"Rejected frontal mask entered Sweep")
    for degrees in [0,18,29,45,29,18,0,-18,-29,-45,-29,-18,0] {
        let yaw=Float(degrees)*Float.pi/180
        let a=ScanChecks.fixture(yaw:yaw,shoulders:138)
        let b=ScanChecks.fixture(yaw:yaw + .pi/2,shoulders:span)
        feed(degrees==0 ? neutral:b,16,macView:a)
    }
    feed(neutral,20)
    precondition(mac.sweepStage=="Fitted","Sweep did not finish")
    test("Fitted sweep")
    precondition(failures.isEmpty,failures.joined(separator:"\n"))
    print("PASS display-only mask isolation and standing references after weaker hip confidence, freeze and Sweep")
}

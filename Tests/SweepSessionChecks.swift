import Foundation
import simd

// Test the live handoff as well as the numerical solver. Only turn the
// camera sessions on via the test seam. No real permission or capture.
func checkSweepSession() {
    let mirror=Session()
    mirror.togglePhone()
    let phone=mirror.phone!
    mirror.transition(.live)
    phone.transition(.live)
    defer {mirror.transition(.off)}
    mirror.plate = .bones
    var tick=0
    func sample(_ degrees:Int,_ frames:Int,initial:Bool=false) {
        let yaw=Float(degrees)*Float.pi/180
        let radius:Float=initial ? 0.91:0.82, depth:Float=initial ? 0.69:0.62
        let a=ScanChecks.fixture(yaw:yaw,waist:radius,depth:depth,shoulders:142)
        let b=ScanChecks.fixture(yaw:yaw + .pi/2,waist:radius,depth:depth,shoulders:92)
        for _ in 0..<frames {
            tick+=1
            func frame(_ f:PoseFrame,_ delay:Double)->PoseFrame {
                PoseFrame(pixelBuffer:f.pixelBuffer,time:Double(tick)/16-delay,personCount:1,
                          joints:f.joints,mask:f.mask,face:f.face,head:f.head)
            }
            phone.accept(frame(b,0.021))
            mirror.accept(frame(a,0))
        }
    }
    sample(0,14,initial:true)
    precondition(!mirror.canSweep)
    mirror.calibrate()
    sample(0,36,initial:true)
    guard let initial=mirror.shape,mirror.canSweep else {fatalError("Missing neutral pair")}
    mirror.startSweep()
    sample(20,6)
    precondition(mirror.sweeping && (mirror.scanProgress ?? 0)>0)
    mirror.calibrate()
    precondition(!mirror.sweeping && mirror.shape?.bands==initial.bands)
    mirror.startSweep()
    var cues=Set<String>()
    for degrees in [0,18,29,45,29,18,0,-18,-29,-45,-29,-18,0] {
        sample(degrees,8)
        if let stage=mirror.sweepStage {cues.insert(stage)}
    }
    precondition(!mirror.sweeping && cues.isSuperset(of:["Turn","Reverse","Return","Fitted"]),
                 "Sweep cues or completion missing \(cues)")
    sample(0,54)
    precondition(mirror.sweepStage=="Fitted" && mirror.sweepFailure==nil)
    guard let fit=mirror.shape else {fatalError("Lost calibration")}
    let section=fit.bands[17]
    precondition(abs(section.z-0.82)<abs(initial.bands[17].z-0.82))
    precondition(abs(section.w-0.62)<abs(initial.bands[17].w-0.62))
    precondition(mirror.exposure.rig?.bands==fit.bands && phone.exposure(using:mirror).rig?.bands==fit.bands)
    precondition(fit.limbs==initial.limbs && fit.torsoLength==initial.torsoLength)
    mirror.startSweep()
    sample(18,8)
    precondition(mirror.sweeping)
    phone.transition(.interrupted)
    precondition(!mirror.sweeping && mirror.shape?.bands==fit.bands)
    precondition(mirror.sweepStage=="Retry" && mirror.sweepFailure=="Timing")
    mirror.dismissSweep()
    precondition(mirror.sweepStage==nil && mirror.sweepFailure==nil)
    print("PASS live sweep handoff, cancellation, two rendered profiles, phone interruption",section)
}

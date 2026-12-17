import Foundation

/// Exercise the two real session filters without permission checks, camera
/// startup, saved preferences, or synthetic "already tracked" projections.
enum PairedChecks {
    static func run() {
        for sign:Float in [-1,1] {
            let mac=Session()
            mac.togglePhone()  // only before entering the simulated live state
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            let front=ScanChecks.fixture(yaw:0,waist:0.88,shoulders:142)
            let profile=ScanChecks.fixture(yaw:sign * .pi/2,depth:0.59,shoulders:92)
            var tick=0
            func step(_ count:Int,side:PoseFrame?) {
                for _ in 0..<count {
                    let time=Double(tick)/30
                    func frame(_ f:PoseFrame,_ t:Double)->PoseFrame {
                        PoseFrame(pixelBuffer:f.pixelBuffer,time:t,personCount:f.personCount,
                                  joints:f.joints,mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
                    }
                    // New phone image on every other Mac frame, with wireless delay.
                    if tick%2==0,let side {phone.accept(frame(side,time-0.04))}
                    mac.accept(frame(front,time))
                    tick+=1
                }
            }
            mac.guides=true
            mac.plate = .bones
            step(18,side:profile)
            precondition(phone.activeFit != nil && mac.activeFit != nil)
            mac.calibrate()
            step(12,side:profile)
            precondition(mac.pairedScan && mac.scanStatus?.count==6 && mac.guideReading?.scale != nil)
            var missing=profile
            missing.mask=nil
            step(4,side:missing)
            precondition(mac.scanStatus?.count==6,"A carried matte cannot enter a scan")
            step(16,side:nil)
            precondition(mac.scanStatus?.count==0 && !mac.calibrated)
            step(54,side:profile)
            guard let shape=mac.shape else {fatalError("Session scan did not complete: \(String(describing:mac.scanStatus))")}
            precondition(mac.progress==nil && !mac.calibrationFailed)
            precondition(shape.sideViews>=11 && shape.sideViews==shape.frontViews)
            precondition(abs(shape.bands[17].z-0.88)<0.07 && abs(shape.bands[17].w-0.59)<0.07)
            precondition(phone.shape?.bands==shape.bands)
            precondition(mac.stanceReading.paired && mac.stanceReading.relative)
            precondition(mac.exposure.rig != nil && phone.exposure(using:mac).rig != nil)
            step(10,side:nil)
            precondition(!mac.stanceReading.paired && mac.stanceReading.lean==nil)
            step(4,side:profile)
            precondition(mac.stanceReading.relative,"Fresh observations recover paired stance")
            mac.calibrate()
            step(10,side:profile)
            phone.transition(.interrupted)
            step(46,side:nil)
            precondition(mac.state == .live && mac.activeFit != nil && !mac.stanceReading.paired)
            precondition(mac.shape?.bands==shape.bands && mac.pairedScan && mac.scanStatus?.count==0)
            mac.calibrate()
            precondition(mac.progress==nil && mac.shape?.bands==shape.bands)
        }
        print("PASS paired sessions • bilateral profiles, clock skew, stale matte, dropout, recovery and preserved scan")
    }
}

import Foundation
import simd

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
            let span:Float=92
            let profile=ScanChecks.fixture(yaw:sign * .pi/2,depth:0.59,shoulders:span)
            var tick=0
            func step(_ count:Int,side:PoseFrame?,macFrame:PoseFrame?=nil) {
                for _ in 0..<count {
                    let time=Double(tick)/30
                    func frame(_ f:PoseFrame,_ t:Double)->PoseFrame {
                        PoseFrame(pixelBuffer:f.pixelBuffer,time:t,personCount:f.personCount,
                                  joints:f.joints,mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
                    }
                    // New phone image on every other Mac frame, with wireless delay.
                    if tick%2==0,let side {phone.accept(frame(side,time-0.04))}
                    mac.accept(frame(macFrame ?? front,time))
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
            precondition(abs((phone.shape?.hipSpan ?? 0)-0.54)<0.06,"Paired scan lost hip spacing")
            precondition(mac.stanceReading.paired && mac.stanceReading.relative)
            precondition(mac.exposure.rig != nil && phone.exposure(using:mac).rig != nil)
            // No visible belt and no front hip detections. The phone still
            // observes both hips moving forward while its shoulders stay put.
            let rest=phone.exposure(using:mac).rig!.transforms
            var hips=profile.joints
            var upper=front.joints
            for key in ["left_hip","right_hip"] {
                upper.removeValue(forKey:key)
                let j=hips[key]!
                hips[key]=Landmark(x:j.x+Double(sign*span*0.15)/Double(profile.width),
                                   y:j.y,confidence:j.confidence)
            }
            func observed(_ f:PoseFrame,_ joints:[String:Landmark])->PoseFrame {
                PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:joints,
                          mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
            }
            step(20,side:observed(profile,hips),macFrame:observed(front,upper)) // 10 phone frames
            guard let moved=phone.exposure(using:mac).rig?.transforms else {
                fatalError("Front hip dropout erased the phone model")
            }
            let chest=rest[0].point(0,1315),now=moved[0].point(0,1315)
            let from=rest[130].point(0,811,y:-80)-chest
            let to=moved[130].point(0,811,y:-80)-now
            precondition(simd_distance(chest,now)<span*0.10,"Phone chest followed pelvis")
            precondition(abs((to.x-from.x)*sign/span-0.15)<0.075,"Phone lost forward pelvic travel")
            precondition(mac.stanceReading.level==nil,"Front hips were absent")
            precondition((mac.stanceReading.shift ?? 0)>0.065,"Missing Mac hips suppressed phone shift")
            step(10,side:nil)
            precondition(!mac.stanceReading.paired && mac.stanceReading.lean==nil && mac.stanceReading.shift==nil)
            step(4,side:profile)
            precondition(mac.stanceReading.relative,"Fresh observations recover paired stance")
            // The Mac sees only shoulders while the phone sees a deep hinge.
            // Rotate each phone observation about the hip, keeping its length.
            let pivot=V2(640,153+1.50*span)
            for frame in 1...44 {
                let angle=sign*min(1,Float(frame)/26)*(70*Float.pi/180)
                var bent=[String:Landmark]()
                for name in ["right_shoulder","left_shoulder","left_hip","right_hip"] {
                    let j=profile.joints[name]!
                    let delta=V2(Float(j.x)*1280,Float(j.y)*720)-pivot
                    let pos=pivot+delta*cos(angle)+perpendicular(delta)*sin(angle)
                    bent[name]=Landmark(x:Double(pos.x)/1280,y:Double(pos.y)/720,confidence:0.96)
                }
                let bentSide=PoseFrame(pixelBuffer:profile.pixelBuffer,time:0,personCount:1,joints:bent)
                step(1,side:bentSide,macFrame:observed(front,upper))
            }
            let rig=mac.exposure.rig!
            let origin=rig.transforms[0].point(0,1315,y:-77)
            let hip=rig.transforms[130].point(0,811,y:-80)
            let length=(shape.torsoLength ?? 1.5)*320*rig.scale
            precondition((mac.stanceReading.lean ?? 0)>1.14,"Deep profile lean was lost")
            precondition(abs((hip.y-origin.y)/length-cos(70*Float.pi/180))<0.10,
                         "Lost front hip left an upright spine during the paired bend")
            let thorax=rig.transforms[0].point(0,1100,y:-77)
            precondition((thorax.y-origin.y)/(215*rig.scale)<0.46,"Frontal chest stayed upright")
            step(38,side:profile)
            precondition(abs(mac.stanceReading.lean ?? 1)<0.07,"Stuck after bend")
            mac.calibrate()
            step(10,side:profile)
            phone.transition(.interrupted)
            step(46,side:nil)
            precondition(mac.state == .live && mac.activeFit != nil && !mac.stanceReading.paired)
            precondition(mac.shape?.bands==shape.bands && mac.pairedScan && mac.scanStatus?.count==0)
            mac.calibrate()
            precondition(mac.progress==nil && mac.shape?.bands==shape.bands)
        }
        print("PASS paired sessions • bilateral profiles, forward hip travel, clock skew, stale matte, dropout, recovery and preserved scan")
    }
}

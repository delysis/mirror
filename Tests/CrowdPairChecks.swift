import Foundation
import simd

extension RenderChecks {
    // A blank frame between a departing primary and the remaining
    // guest used to let the previous pose steer the new subject.
    static func checkCrowdHandoff() {
        let sample=ScanChecks.fixture(yaw:0)
        func body(_ x:Double,_ span:Double)->[String:Landmark] {
            sample.joints.mapValues {
                Landmark(x:(x+($0.x*1280-640)*span/128)/1280,
                         y:(153+($0.y*720-153)*span/128)/720,confidence:$0.confidence)
            }
        }
        let near=body(300,240),far=body(800,85)
        for gaps in [0,1,2,5,9] {
            var detector=CrowdTracker(),tick=0
            let mac=Session()
            mac.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .bones
            func step(_ people:[[String:Landmark]]) {
                tick+=1
                let time=Double(tick)/30
                let poses=detector.update(people,width:1280,height:720,time:time)
                mac.accept(PoseFrame(pixelBuffer:sample.pixelBuffer,time:time,personCount:poses.isEmpty ? 0:1,
                           joints:poses.first?.joints ?? [:],crowd:poses.count>1 ? poses:[],subjectID:poses.first?.id))
            }
            for _ in 0..<30 {step([near,far])}
            precondition(mac.status=="Group" && mac.exposure.others.count==1)
            for _ in 0..<gaps {step([])}
            // The remaining body is still identified, but its far shoulder
            // went below confidence just as the main subject disappeared.
            var partial=far
            partial["right_shoulder"]=nil
            for detection in [partial,far] {
                step([detection])
                guard let rig=mac.exposure.rig else {fatalError("Lost the remaining subject")}
                precondition(abs(rig.pixel(rig.transforms[0],0,1315).x-800)<5 && abs(rig.scale*320-85)<5)
            }
        }
    }

    // IDs belong to a single detector. The same person has different IDs in
    // these two streams, and two strangers can have the same numeric ID.
    static func checkCrowdPair() {
        checkCrowdHandoff()
        for sign:Float in [-1,1] {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .bones
            mac.guides=true
            let front=ScanChecks.fixture(yaw:0,shoulders:142)
            let yaw=sign*80*Float.pi/180
            let side=ScanChecks.fixture(yaw:yaw,shoulders:112)
            var profile=side.joints
            for s:Double in [-1,1] {
                let x=640+s*0.2*112*Double(cos(yaw))
                profile[s>0 ? "left_ear":"right_ear"]=Landmark(x:x/1280,y:(153-0.56*112)/720,confidence:0.9)
            }
            let a=CrowdPose(id:1,joints:front.joints), b=CrowdPose(id:2,joints:profile)
            func guest(_ pose:CrowdPose,_ x:Double)->CrowdPose {
                var joints=pose.joints.mapValues {Landmark(x:$0.x+x/1280,y:$0.y,confidence:$0.confidence)}
                // The guest reaches forward. The original subject's hands stay down.
                for s:Double in [-1,1] {
                    let prefix=s>0 ? "left_":"right_"
                    let reach=x<0 ? s:Double(sign)
                    joints[prefix+"elbow"]=Landmark(x:(640+x+reach*80)/1280,y:150.0/720,confidence:0.94)
                    joints[prefix+"wrist"]=Landmark(x:(640+x+reach*146)/1280,y:118.0/720,confidence:0.94)
                }
                return CrowdPose(id:3-pose.id,joints:joints)
            }
            let c=guest(a,-325), d=guest(b,325)
            var tick=0
            func emit(_ m:[CrowdPose],_ p:[CrowdPose],_ count:Int=1) {
                func frame(_ poses:[CrowdPose],_ sample:PoseFrame,_ primary:Int,_ delay:Double)->PoseFrame {
                    let solo=poses.count==1 && (poses.first?.id==primary || poses.first?.id==primary+10)
                    return PoseFrame(pixelBuffer:sample.pixelBuffer,time:Double(tick)/30-delay,
                        personCount:poses.isEmpty ? 0:1,joints:poses.first?.joints ?? [:],
                        mask:solo ? sample.mask:nil,face:solo ? sample.face:nil,head:solo ? sample.head:nil,
                        crowd:poses.count>1 ? poses:[],subjectID:poses.first?.id)
                }
                for _ in 0..<count {
                    tick+=1
                    phone.accept(frame(p,side,b.id,0.015))
                    mac.accept(frame(m,front,a.id,0))
                }
            }
            func linked()->Bool {mac.guideReading?.linked==true}
            emit([a],[b],18)
            mac.calibrate()
            emit([a],[b],55)
            precondition(mac.calibrated && linked() && mac.canSweep)
            emit([a,c],[b],8)
            precondition(!linked() && !mac.canSweep && mac.exposure.others.count==1)
            emit([a,c],[b,d],8)
            guard let extra=phone.exposure(using:mac).others.first else {fatalError("Missing guest in profile")}
            precondition(abs(extra.pixel(extra.transforms[0],0,1315).x-965)<8)
            let chest=extra.transforms[0]
            precondition(abs(atan2(-chest.depth.x*extra.scale,chest.dx.x)-yaw)<0.20)
            emit([a],[b,d],8)
            precondition(!linked() && !mac.canSweep)
            emit([a],[b],24)
            precondition(linked() && mac.canSweep)
            // A one-frame gap must not erase which local IDs belonged to the pair.
            for switchedPhone in [true,false] {
                emit([a,c],[b,d],8)
                emit(switchedPhone ? [a]:[],switchedPhone ? []:[b])
                for _ in 0..<10 {
                    emit(switchedPhone ? [a]:[c],switchedPhone ? [d]:[b])
                    precondition(!linked() && !mac.canSweep,"Two different subjects were linked")
                }
                guard let rig=mac.exposure.rig,phone.exposure(using:mac).rig != nil else {
                    fatalError("An independent view went blank")
                }
                let wrist=rig.transforms[12].camera(EndAtlas.wrist[0],rig.scale)
                precondition(abs(wrist.y-(switchedPhone ? 357:118))<30,"Wrist followed another person")
                emit([a],[b],24)
                precondition(linked() && mac.canSweep)
            }
            emit([a,c],[b,d],8)
            for i in 0..<80 {
                emit(i==0 || i==10 || i==20 ? [a]:[c],[b])
                precondition(!linked() && !mac.canSweep,"A transient solo pair enabled a swap")
            }
            // The original local ID expired while the other subject remained.
            // A deliberate scan is needed before combining the feeds again.
            let returned=CrowdPose(id:a.id+10,joints:a.joints)
            emit([returned],[b],24)
            precondition(!linked() && !mac.canSweep)
            mac.calibrate()
            emit([returned],[b],55)
            precondition(linked() && mac.canSweep)
            mac.calibrate()
            emit([returned],[b],5)
            precondition(mac.progress != nil)
            emit([returned],[b,d])
            precondition(mac.progress==nil && mac.calibrated)
        }
        print("PASS independent crowd profiles, paired identity, rejoin and scan interruption")
    }
}

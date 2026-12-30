import Foundation
import simd

extension RenderChecks {
    // Project the same translating torsos through one pinhole camera. An
    // independent fixture checks identity. Here even the right ID can have
    // a missing, stale or incorrectly scaled rig by the time it is drawn.
    static func checkCrowdPlacement() {
        checkCrowdEntry()
        checkTurnAfterGap()
        checkPartialReturn()
        checkCrowdArms()
        checkDistantMember()
        checkGroupHeading()
        checkTurnThroughExit()
        checkProfileCrossing()
        checkRearWalk()
        checkHiddenTurn()
        checkSwappedStance()
        checkFacingEvidence()
        checkFacingAfterStall()
        checkOneSidedBend()
        let cases:[(Int,Int,Bool,Int?)]=[
            (2,1,false,nil),(2,2,false,nil),(2,1,true,nil),(3,0,false,nil),
            (2,0,false,0),(2,0,false,1),(2,1,false,0),(2,1,false,1)
        ]
        for (count,missing,crop,reversed) in cases {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var tracker=CrowdTracker(),peak:Float=0,scale:Float=0
            for i in 0..<61 {
                let time=Double(i)/30,u=time-1
                var observations=[[String:Landmark]](),truth=[Double:SIMD3<Float>]()
                var flippedNose:Double?
                for k in 0..<count {
                    let z=2.25+0.75*Double(k)
                    let x=k==2 ? 0.58:(k==0 ? 1.0:-1.0)*0.95*tanh(1.35*u)
                    let y = -0.21+0.045*Double(k)
                    let yaw=k==1 && count==3 ? 1.42*exp(-3.5*u*u):0
                    var joints=[String:Landmark]()
                    func joint(_ name:String,_ a:Double,_ b:Double,_ c:Double=0) {
                        let f=860/(z+a*sin(yaw)+c*cos(yaw))
                        let px=640+(x+a*cos(yaw)-c*sin(yaw))*f
                        joints[name]=Landmark(x:px/1280,y:(360+(y+b)*f)/720,confidence:0.94)
                    }
                    joint("neck",0,0)
                    joint("root",0,0.503)
                    joint("nose",0,-0.18,-0.095)
                    for s:Double in [-1,1] {
                        let p=s<0 ? "right_":"left_"
                        joint(p+"ear",s*0.074,-0.186)
                        joint(p+"eye",s*0.033,-0.205,-0.067)
                        joint(p+"shoulder",s*0.16,0)
                        joint(p+"hip",s*0.087,0.503)
                        joint(p+"knee",s*0.08,0.93)
                    }
                    if reversed==nil && k==1 && (27..<33).contains(i) {
                        if missing>=1 {joints["left_shoulder"]=nil}
                        if missing==2 {joints["right_shoulder"]=nil}
                        if crop {
                            for key in ["root","left_hip","right_hip","left_knee","right_knee"] {joints[key]=nil}
                        }
                    }
                    if k==reversed && (28...31).contains(i) {
                        flippedNose=joints["nose"]!.y
                        // The last bad frame is also the first frame
                        // with both shoulders visible again.
                        if missing==1 && i<31 {
                            joints[k==0 ? "right_shoulder":"left_shoulder"]=nil
                        }
                        for part in ["hip","shoulder"] {
                            let left="left_"+part,right="right_"+part
                            guard joints[left] != nil && joints[right] != nil else {continue}
                            let a=joints[left]
                            joints[left]=joints[right]
                            joints[right]=a
                        }
                    }
                    // Join the returned observation back to its oracle only
                    // after tracking. Never provide the reference identity.
                    truth[joints["nose"]!.y]=SIMD3<Float>(Float(640+x*860/z),Float(360+y*860/z),Float(860/z))
                    observations.append(joints)
                }
                if i%2==0 {observations.reverse()}
                let people=tracker.update(observations,width:1280,height:720,time:time)
                precondition(truth.count==count && people.count==count)
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,
                    joints:people[0].joints,crowd:people,subjectID:people[0].id))
                let view=session.exposure
                let rigs=[view.rig].compactMap{$0}+view.others
                precondition(rigs.count==count,"Lost visible body at \(i)")
                for (person,rig) in zip(people,rigs) {
                    let nose=person.joints["nose"]!.y
                    let target=truth[nose]!
                    precondition((person.aligned != nil)==(nose==flippedNose))
                    if let fit=person.aligned {
                        precondition(fit.count==person.joints.count)
                        for (key,point) in person.joints {
                            let other=["left_shoulder":"right_shoulder","right_shoulder":"left_shoulder",
                                       "left_hip":"right_hip","right_hip":"left_hip"][key] ?? key
                            let used=fit[person.joints[other]==nil ? key:other]!
                            precondition(used.x==point.x && used.y==point.y && used.confidence==point.confidence)
                        }
                    }
                    let center=rig.pixel(rig.transforms[0],0,1315)
                    peak=max(peak,simd_distance(center,V2(target.x,target.y)))
                    scale=max(scale,abs(1000*rig.scale/target.z-1))
                }
            }
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:2.04,personCount:0,joints:[:]))
            precondition(session.exposure.others.isEmpty)
            print("Crowd placement",count,"hidden shoulders",missing,"crop",crop,"peak px",peak,"scale",scale)
            precondition(peak<20 && scale<0.20)
        }
    }

    // Recover both shoulder and hip labels across a unilateral gap. A
    // legitimate twist can also project the two axes in opposite directions.
    // Neither the other row alone nor an old full pair establishes a swap.
    private static func checkPartialReturn() {
        for row in ["shoulder","hip"] {
            for side in ["left_","right_"] {
                for twist in [false,true] {
                    var tracker=CrowdTracker(),id:Int?
                    for i in 0..<18 {
                        func body(_ x:Double,_ turned:Bool)->[String:Landmark] {
                            var j=[String:Landmark]()
                            for part in ["shoulder","hip"] {
                                let top=part=="shoulder"
                                let angle=turned ? Double.pi/2+(top ? 0.56:-0.56):0
                                for s:Double in [-1,1] {
                                    let a=s*(top ? 0.205:0.13)
                                    let f=960/(3-a*sin(angle))
                                    j[(s>0 ? "left_":"right_")+part]=Landmark(
                                        x:(640+f*(x+a*cos(angle)))/1280,
                                        y:(320+f*(top ? 0:0.52))/720,confidence:0.98)
                                }
                            }
                            return j
                        }
                        var j=body(0.035*Double(i-6),twist)
                        if (4...5).contains(i) {j[side+row]=nil}
                        if twist && i==5 {
                            // The lone detection can itself have the wrong
                            // label. The next complete frame is correct.
                            let other=side=="left_" ? "right_":"left_"
                            j[side+row]=j.removeValue(forKey:other+row)
                        }
                        let truth=j
                        if !twist && i==6 {
                            for part in ["shoulder","hip"] {
                                j["left_"+part]=truth["right_"+part]
                                j["right_"+part]=truth["left_"+part]
                            }
                        }
                        let guest=body(1.25,false)
                        let people=tracker.update(i%2==0 ? [j,guest]:[guest,j],width:1280,height:720,time:Double(i)/12)
                        precondition(people.count==2)
                        let actor=people.first{($0.joints["left_shoulder"] ?? $0.joints["right_shoulder"]!).x<0.7}!
                        if id==nil {id=actor.id}
                        precondition(actor.id==id && people.first{$0.id != id}?.aligned==nil)
                        let fit=actor.aligned ?? actor.joints
                        precondition(fit.count==truth.count && truth.allSatisfy{fit[$0.key]?.x==$0.value.x && fit[$0.key]?.y==$0.value.y},
                                     "Lost torso labels after a partial \(row) at \(i)")
                    }
                }
            }
        }
    }

    // A new person can arrive with reversed shoulders and an almost
    // edge-on hip estimate. Do not turn good input into opposing axes.
    private static func checkCrowdEntry() {
        var tracker=CrowdTracker()
        func body(_ x:Double,_ width:Double,_ hips:Double)->[String:Landmark] {
            var result=[String:Landmark]()
            for s:Double in [-1,1] {
                let key=s<0 ? "right_":"left_"
                result[key+"shoulder"]=Landmark(x:(x+s*width/2)/1280,y:0.4,confidence:0.93)
                result[key+"hip"]=Landmark(x:(x+s*hips/2)/1280,y:0.52,confidence:0.93)
            }
            return result
        }
        let neighbor=body(820,60,30)
        for i in 0..<6 {
            let target=i<2 ? body(440,-40,-5):body(440,50,26)
            let people=tracker.update([target,neighbor],width:1280,height:720,time:Double(i)/30)
            precondition(people.count==2 && people.allSatisfy{$0.aligned==nil})
        }
    }

    // A genuine turn can look like a side swap if the camera misses
    // profile. Preserve the ID without reversing the returning pose.
    private static func checkTurnAfterGap() {
        for sign:Double in [-1,1] {
            var tracker=CrowdTracker(),id:Int?
            for i in -30...30 {
                let t=Double(i)/30
                func torso(_ x:Double,_ yaw:Double)->[String:Landmark] {
                    var j=[String:Landmark]()
                    func joint(_ name:String,_ a:Double,_ y:Double) {
                        let f=960/(3-a*sin(yaw))
                        j[name]=Landmark(x:(640+f*(x+a*cos(yaw)))/1280,
                                         y:(320+f*y)/720,confidence:0.98)
                    }
                    joint("neck",0,0)
                    joint("root",0,0.52)
                    for side:Double in [-1,1] {
                        let key=side<0 ? "right_":"left_"
                        joint(key+"shoulder",side*0.205,0)
                        joint(key+"hip",side*0.13,0.52)
                    }
                    return j
                }
                let yaw=sign*Double.pi*min(1,max(0,0.5+t))
                var bodies=[torso(1.25,0)]
                if abs(t)>=0.15 {bodies.append(torso(0,yaw))}
                let people=tracker.update(bodies,width:1280,height:720,time:t+2)
                if bodies.count==2 {
                    let person=people.first{$0.joints["neck"]!.x==0.5}!
                    if id==nil {id=person.id}
                    precondition(person.id==id && person.aligned==nil)
                }
            }
        }
    }

    // A tracker can retain both IDs yet draw one person's arms on the
    // other. Keep measured and fitted labels independently observable.
    private static func checkCrowdArms() {
        enum Fault:CaseIterable {case clean,arms,whole,trade,arrival,closeArrival,missing,gap,interrupted}
        for fault in Fault.allCases {
            var tracker=CrowdTracker(),ids=[Int:Int]()
            for i in 0..<44 {
                let x=Double(i)*1.5
                // A real cross-body reach, then a hold with wrists crossed.
                let reach=fault == .interrupted ? 0:min(1,Double(i)/16)
                var truth=[[String:Landmark]]()
                for k in 0...1 {
                    let center=fault == .closeArrival ? (k==0 ? 616.0:664.0):(k==0 ? 325+x:935-x)
                    var joints=[String:Landmark]()
                    func add(_ name:String,_ dx:Double,_ y:Double) {
                        joints[name]=Landmark(x:(center+dx)/1280,y:y/720,confidence:0.80+Double(k)*0.07+dx/2000)
                    }
                    add("neck",0,200)
                    add("root",0,385)
                    for s:Double in [-1,1] {
                        let side=s>0 ? "left_":"right_"
                        add(side+"shoulder",s*60,200)
                        add(side+"hip",s*34,385)
                        add(side+"elbow",s*(71-23*reach),277)
                        add(side+"wrist",s*(80-104*reach),339-47*reach)
                    }
                    truth.append(joints)
                }
                if fault == .missing && i==27 {truth[0]["left_wrist"]=nil}
                var input=truth
                // At 12 Hz a quarter-second gap and eight bad samples
                // outlast the old shoulders' half-second reference.
                let interrupted=fault == .interrupted && (7...14).contains(i)
                let initial=i<20 && (fault == .arrival || fault == .closeArrival)
                let unsupported=i==28 && (fault == .missing || fault == .gap)
                let brief=(28...30).contains(i)
                if interrupted || unsupported || (initial && fault == .arrival) || (brief && (fault == .arms || fault == .whole)) {
                    for part in (fault == .whole || interrupted) ? ["shoulder","hip","elbow","wrist"]:["elbow","wrist"] {
                        let l="left_"+part,r="right_"+part
                        input[0][l]=truth[0][r]
                        input[0][r]=truth[0][l]
                    }
                }
                if (brief && fault == .trade) || (initial && fault == .closeArrival) {
                    for key in ["left_elbow","right_elbow","left_wrist","right_wrist"] {
                        input[0][key]=truth[1][key]
                        input[1][key]=truth[0][key]
                    }
                }
                let time=fault == .interrupted ? Double(i+(i>=7 ? 2:0))/12:
                         Double(i)/30+(fault == .gap && i>=28 ? 0.2:0)
                let poses=tracker.update(i%2==0 ? input:Array(input.reversed()),width:1280,height:720,time:time)
                precondition(poses.count==2)
                for pose in poses {
                    let k=pose.joints["neck"]!.x<0.5 ? 0:1
                    if i==0 {ids[k]=pose.id}
                    precondition(pose.id==ids[k])
                    // With no reliable history, keep the raw measurements.
                    // Clean frames after a bad start must stay clean.
                    if fault == .interrupted {
                        // Torso labels are ambiguous here. Its correction
                        // must not override the recovered arms.
                        if i>=15 {
                            for key in ["left_elbow","right_elbow","left_wrist","right_wrist"] {
                                precondition((pose.aligned ?? pose.joints)[key]?.x==truth[k][key]?.x,
                                             "Held wrong arms after a tracking gap")
                            }
                        }
                        continue
                    }
                    let expected=initial || unsupported ? input[k]:truth[k]
                    for (actual,want) in [(pose.joints,input[k]),(pose.aligned ?? pose.joints,expected)] {
                        precondition(actual.count==want.count && want.allSatisfy { key,value in
                            actual[key]?.x==value.x && actual[key]?.y==value.y && actual[key]?.confidence==value.confidence
                        },"Wrong group arm assignment at \(fault) frame \(i)")
                    }
                }
            }
        }
    }

    // Both people may face away together. Check the actual chest and
    // pelvis transforms, including a cold start without a face. Rotate in
    // opposite directions with perspective and shuffled detector order.
    private static func checkGroupHeading() {
        for cold in [true,false] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var tracker=CrowdTracker(),ids=[Int:Int]()
            for i in 0..<(cold ? 55:112) {
                let time=Double(i)/30
                let phase=min(1,max(0,(44-abs(Double(i)-56))/34))
                let angle=cold ? Double.pi:Double.pi*phase
                var observations=[[String:Landmark]]()
                for k in 0...1 {
                    let span:Double=k==0 ? 32:78
                    let z=320*860/span
                    let x=(k==0 ? -246.0:246.0)*z/860
                    let yaw=k==0 ? angle:-angle
                    var body=[String:Landmark]()
                    func put(_ key:String,_ u:Double,_ y:Double,_ depth:Double=0) {
                        let f=860/(z+u*sin(yaw)+depth*cos(yaw))
                        body[key]=Landmark(x:(640+f*(x+u*cos(yaw)-depth*sin(yaw)))/1280,
                                           y:(360+f*(y-100*z/860))/720,confidence:0.90)
                    }
                    put("neck",0,0)
                    put("root",0,503)
                    // Even a spurious face plus a bilateral reversal
                    // must not leave a stationary back stuck facing us.
                    let falseFace=cold && (16...22).contains(i)
                    if cos(yaw)>0.12 || falseFace {put("nose",0,-155,-111)}
                    for side:Double in [-1,1] {
                        // Bad labels at acquisition and a second burst
                        // after returning. Both eyes remain trustworthy.
                        let swap = falseFace || (!cold && (i<3 || (102...105).contains(i)))
                        let name=side>0 ? "left_":"right_"
                        let u=swap ? -side:side
                        put(name+"shoulder",160*u,0)
                        put(name+"hip",90*u,503)
                        put(name+"knee",93*u,932)
                        if cos(yaw)>0.35 || falseFace {
                            put(name+"eye",32*(falseFace ? -side:side),-187,-96)
                            put(name+"ear",72*side,-161)
                        }
                    }
                    // One side stays hidden during a sustained label
                    // reversal. Neither body should spin or drop out.
                    if cold && (25...48).contains(i) {
                        let visible=(30...38).contains(i) ? "right_":"left_"
                        for part in ["shoulder","hip"] {
                            body[visible+part]=body["left_"+part]
                            body[(visible=="left_" ? "right_":"left_")+part]=nil
                        }
                    }
                    observations.append(body)
                }
                if i%2==1 {observations.reverse()}
                let people=tracker.update(observations,width:1280,height:720,time:time)
                precondition(people.count==2)
                for person in people {
                    let k=person.joints["neck"]!.x<0.5 ? 0:1
                    precondition(ids[k]==nil || ids[k]==person.id)
                    ids[k]=person.id
                }
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,
                    joints:people[0].joints,crowd:people,subjectID:people[0].id))
                let view=session.exposure
                let rigs=[view.rig].compactMap{$0}+view.others
                if !cold && i<4 {continue}
                precondition(rigs.count==2,"Group turn lost a rig at frame \(i)")
                var placed=Set<Int>()
                for rig in rigs {
                    let point=rig.pixel(rig.transforms[0],0,1315)
                    let k=point.x<640 ? 0:1
                    precondition(placed.insert(k).inserted)
                    precondition(simd_distance(point,V2(k==0 ? 394:886,260))<9)
                    if cold || i<12 || (52...60).contains(i) || i>=101 {
                        for bone in [0,130] {
                            let axis=rig.transforms[bone].orientation(rig.scale).act(CameraPoint(1,0,0))
                            precondition(axis.x*Float(cos(angle))>0.68,
                                         "Wrong group heading at frame \(i) bone \(bone)")
                        }
                    }
                }
            }
        }
        print("PASS group turns, rear entry and label reversals")
    }

    // One person keeps turning as the other walks out. Test both roles,
    // both directions and a second turn well past the ID retention window.
    // A short full-width relabel between turns must leave the rig facing us.
    private static func checkTurnThroughExit() {
        for sign in [-1.0,1.0] {
            for (guest,silent) in [(true,false),(false,false),(false,true)] {
                let session=Session()
                if silent {
                    // Configure the second view while both sources are off.
                    // Deliver synthetic Mac poses only, starting alone.
                    precondition(session.state == .off)
                    session.togglePhone()
                    precondition(session.phone?.state == .off)
                }
                session.transition(.live)
                session.plate = .bones
                defer {session.transition(.off)}
                var tracker=CrowdTracker(),owner:Int?
                for frame in 0..<152 {
                    let t=Double(frame)/25
                    let tick=frame%76
                    let turn=min(1,max(0,(34-abs(Double(tick)-38))/23))
                    let yaw=sign*(frame<76 ? 1:-1)*Double.pi*turn
                    let x=0.24*sin(t*1.3)
                    func body(_ center:Double,_ z:Double,_ angle:Double,_ swapped:Bool)->[String:Landmark] {
                        var points=[String:Landmark]()
                        func put(_ key:String,_ dx:Double,_ dy:Double,_ depth:Double=0) {
                            let k=820/(z+dx*sin(angle)+depth*cos(angle))
                            points[key]=Landmark(x:(640+k*(center+dx*cos(angle)-depth*sin(angle)))/1280,
                                                y:(360+k*(dy-0.35))/720,confidence:0.9)
                        }
                        put("neck",0,0)
                        put("root",0,0.503)
                        if cos(angle)>0.12 {put("nose",0,-0.17,-0.12)}
                        for side in [-1.0,1.0] {
                            let name=side<0 ? "right_":"left_"
                            let u=swapped ? -side:side
                            put(name+"shoulder",0.16*u,0)
                            put(name+"hip",0.088*u,0.503)
                            put(name+"knee",0.091*u,0.93)
                            if cos(angle)>0.12 {put(name+"ear",0.073*side,-0.16)}
                        }
                        return points
                    }
                    let z=guest ? 4.8:3.3
                    var charts=[body(x,z,yaw,(74...77).contains(frame))]
                    if !silent && frame<16 {charts.append(body(-0.94,guest ? 2.55:5.4,0,false))}
                    if frame%2==0 {charts.reverse()}
                    let poses=tracker.update(charts,width:1280,height:720,time:t)
                    precondition(poses.count==charts.count)
                    let i=poses.firstIndex { $0.joints["neck"]!.x>0.43 }!
                    if frame==0 {
                        owner=poses[i].id
                        precondition((i==1)==guest)
                    }
                    precondition(poses[i].id==owner)
                    session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,
                        joints:poses[0].joints,crowd:charts.count>1 ? poses:[],subjectID:poses[0].id))
                    let view=session.exposure
                    let rigs=[view.rig].compactMap{$0}+view.others
                    precondition(rigs.count==charts.count && view.opacity>0.5,"Dropped turning person at \(frame)")
                    let rig=rigs[i],center=rig.pixel(rig.transforms[0],0,1315)
                    precondition(abs(center.x-Float(640+820*x/z))<12,"Held a stale rig at \(frame)")
                    if (34...43).contains(tick) || tick>=73 || tick<=3 {
                        for bone in [0,130] {
                            let axis=rig.transforms[bone].orientation(rig.scale).act(CameraPoint(1,0,0))
                            precondition(axis.x*Float(cos(yaw))>0.70,"Incorrect facing at \(frame) bone \(bone)")
                        }
                    }
                }
            }
        }
        print("PASS turns after an exit and with the selected phone unavailable")
    }

    // A narrow chest never reaches the reference shoulder width, even
    // straight on. Continue through square without a face or leg cues.
    private static func checkProfileCrossing() {
        let optics=CameraOptics(focal:V2(745,745),center:V2(640,360),size:V2(1280,720))!
        for sign in [-1.0,1.0] {
            var tracker=ProfileTracker()
            for i in 0..<90 {
                let t=Double(i)/18,u=min(1,max(0,(t-1.1)/2.8))
                let yaw=sign*0.75*Double.pi*(2*u*u*(3-2*u)-1)
                var joints=[String:Landmark]()
                for side in [-1.0,1.0] {
                    let prefix=side>0 ? "left_":"right_"
                    let confidence=side*sin(yaw)>0.67 ? 0.61:0.96
                    for (part,width,height) in [("shoulder",160.0,0.0),("hip",93.0,503.0)] {
                        let x=side*width*0.84
                        let k=745/(2850+x*sin(yaw))
                        joints[prefix+part]=Landmark(x:(640+k*x*cos(yaw))/1280,
                            y:(360+k*(height-180))/720,confidence:confidence)
                    }
                }
                let frame=PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:joints,optics:optics)
                guard let fit=tracker.update(frame,tracked:nil,torsoRatio:nil,group:true) else {
                    preconditionFailure("Lost narrow turn at \(i)")
                }
                if i>=78 {
                    precondition(cos(Double(fit.yaw)-yaw)>0.8,"Stayed on the wrong side after passing square")
                }
            }

            // Independent cold start. The door frame hides the outside
            // shoulder and neck. Ears and hips still straddle the center.
            tracker.reset()
            let center=640+sign*585
            var joints=[String:Landmark]()
            for side in [-1.0,1.0] {
                let prefix=side>0 ? "left_":"right_"
                func put(_ part:String,_ x:Double,_ y:Double) {
                    joints[prefix+part]=Landmark(x:(center+side*x*0.4)/1280,
                        y:(280+y*0.4)/720,confidence:0.96)
                }
                put("ear",75,-187)
                put("hip",88,503)
                if side != sign {
                    put("shoulder",160,0)
                    put("elbow",184,264)
                }
            }
            let frame=PoseFrame(pixelBuffer:ScanChecks.base,time:0,personCount:1,joints:joints,optics:optics)
            guard let fit=tracker.update(frame,tracked:nil,torsoRatio:nil,group:true) else {
                preconditionFailure("Lost cropped arrival")
            }
            precondition(abs(fit.projection.origin.x-Float(center))<5 && abs(fit.yaw)<0.15,
                         "One shoulder became the center of a profile")
        }
        print("PASS narrow turns through square and cropped arrivals")
    }

    // A rear-facing walker goes behind another person. The visible
    // shoulder changes sides and the neck disappears before the gap.
    // Keep the waist moving without mistaking a lost shoulder for a turn.
    private static func checkRearWalk() {
        for lead in [true,false] {
            for direction:Double in [-1,1] {
                let session=Session()
                session.transition(.live)
                session.plate = .bones
                defer {session.transition(.off)}
                func body(_ x:Double,_ sign:Double,_ span:Double,_ i:Int)->CrowdPose {
                    var marks=[String:Landmark]()
                    func put(_ name:String,_ a:Double,_ b:Double) {
                        marks[name]=Landmark(x:(x+a*span)/1280,y:(320+b*span)/720,confidence:0.85)
                    }
                    if !(7...19).contains(i) {put("neck",0,0)}
                    put("root",0,1.57)
                    if sign>0 {put("nose",0,-0.5)}
                    for side:Double in [-1,1] {
                        let name=side>0 ? "left_":"right_"
                        let hidden=side==direction ? (3...10).contains(i):(16...23).contains(i)
                        if !hidden {put(name+"shoulder",sign*side*0.5,0)}
                        if !hidden || i<10 || i>=19 {put(name+"hip",sign*side*0.275,1.57)}
                        put(name+"knee",sign*side*0.29,2.91)
                    }
                    return CrowdPose(id:sign>0 ? 1:2,joints:marks)
                }
                let other=body(640+direction*300,1,100,0)
                for i in 0...28 where !(11...15).contains(i) {
                    let x=640+direction*(8*Double(i)-480)
                    let walker=body(x,-1,47,i)
                    let group=lead ? [walker,other]:[other,walker]
                    session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:Double(i)/25,personCount:1,
                        joints:group[0].joints,crowd:group,subjectID:group[0].id))
                    let view=session.exposure
                    guard let primary=view.rig,view.others.count==1 else {
                        preconditionFailure("Lost walker or companion at frame \(i)")
                    }
                    let rig=lead ? primary:view.others[0]
                    let center=rig.pixel(rig.transforms[0],0,1315)
                    let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(1,0,0))
                    precondition(simd_distance(center,V2(Float(x),320))<10,"Rear walk drift at frame \(i)")
                    precondition(axis.x < -0.86,"Occlusion turned the chest at frame \(i)")
                }
            }
        }
        print("PASS rear walk through shoulder occlusion")
    }

    // Turn from rear to profile behind a vertical obstruction. Hide
    // either torso side independent of yaw. The two visible pairs of
    // shins and forearms retain their perspective magnification.
    private static func checkHiddenTurn() {
        for direction:Double in [-1,1] {
            for hidden:Double in [-1,1] {
                let session=Session()
                session.transition(.live)
                session.plate = .bones
                defer {session.transition(.off)}
                var tracker=CrowdTracker()
                var last:Float?
                for i in 0..<62 {
                    let turn=max(0,min(1,(25-abs(Double(i)-31))/16))
                    let angle=direction*Double.pi*(1-0.5*turn)
                    func chart(_ x:Double,_ yaw:Double,_ hide:Double)->[String:Landmark] {
                        var points=[String:Landmark]()
                        func put(_ key:String,_ u:Double,_ y:Double) {
                            let f=900/(3700+u*sin(yaw))
                            points[key]=Landmark(x:(640+f*(x+u*cos(yaw)))/1280,
                                                 y:(360+f*(y-530))/720,confidence:0.87)
                        }
                        put("neck",0,0)
                        put("root",0,503)
                        for side:Double in [-1,1] {
                            let p=side>0 ? "left_":"right_"
                            if side != hide || !(5...57).contains(i) {
                                put(p+"shoulder",160*side,0)
                                put(p+"hip",88*side,503)
                            }
                            put(p+"elbow",184*side,275)
                            put(p+"wrist",184*side,524)
                            put(p+"knee",101*side,907)
                            put(p+"ankle",101*side,1320)
                        }
                        // Swapping both pairs during the hold must not
                        // rotate the chest through the opposite profile.
                        if hide != 0,(27...35).contains(i) {
                            for part in ["elbow","wrist","knee","ankle"] {
                                let left=points["left_"+part]
                                points["left_"+part]=points["right_"+part]
                                points["right_"+part]=left
                            }
                        }
                        return points
                    }
                    let person=chart(0,angle,hidden),neighbor=chart(1280,0,0)
                    let time=Double(i)/25
                    let poses=tracker.update(i%2==0 ? [person,neighbor]:[neighbor,person],
                                             width:1280,height:720,time:time)
                    precondition(poses.count==2)
                    session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,
                        joints:poses[0].joints,crowd:poses,subjectID:poses[0].id))
                    let view=session.exposure
                    let rigs=[view.rig].compactMap { $0 }+view.others
                    guard rigs.count==2,let rig=rigs.first(where: { abs($0.pixel($0.transforms[0],0,1315).x-640)<18 }) else {
                        preconditionFailure("Lost person during obscured turn")
                    }
                    let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(1,0,0))
                    if (26...39).contains(i) {
                        precondition(axis.z*Float(direction)>0.85,"Reversed profile behind obstruction")
                    }
                    if i>=57 {precondition(axis.x < -0.8,"Failed return from profile")}
                    let yaw=atan2(axis.z,axis.x)
                    if let last {precondition(abs(atan2(sin(yaw-last),cos(yaw-last)))<0.5)}
                    last=yaw
                }
            }
        }
        print("PASS obscured turn on both sides")
    }

    // A stationary guest partway through a stride. Only the near torso
    // edge is visible. Swapping shin labels makes an apparent half-pixel
    // length difference agree with the more foreshortened forearm.
    private static func checkSwappedStance() {
        for mirror:Double in [-1,1] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var tracker=CrowdTracker()
            var guestID:Int?
            for i in 0..<55 {
                func chart(_ guest:Bool)->[String:Landmark] {
                    var points=[String:Landmark]()
                    let scale=guest ? 1.25:2
                    func put(_ key:String,_ x:Double,_ y:Double) {
                        points[key]=Landmark(x:((guest ? 734:320)+x*scale)/1280,
                                             y:((guest ? 408:165)+y*scale)/720,confidence:0.82)
                    }
                    put("neck",0,0)
                    put("root",0,49)
                    for side:Double in [-1,1] {
                        let p=side>0 ? "left_":"right_"
                        if !guest || side==mirror {
                            put(p+"shoulder",guest ? 0:16*side,0)
                            put(p+"hip",guest ? 0:9*side,49)
                        }
                        put(p+"elbow",7*side,28)
                        put(p+"wrist",7*side,guest ? 54-side*mirror:54)
                        let leg=guest && (25...33).contains(i) ? -side:side
                        put(p+"knee",14*leg,89)
                        let back=guest && leg==mirror
                        put(p+"ankle",back ? 46*leg:11*leg,back ? 117:131)
                    }
                    return points
                }
                let time=Double(i)/16
                let poses=tracker.update([chart(true),chart(false)],width:1280,height:720,time:time)
                precondition(poses.count==2)
                if guestID==nil {guestID=poses[1].id}
                precondition(poses[1].id==guestID)
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,
                    joints:poses[0].joints,crowd:poses,subjectID:poses[0].id))
                let view=session.exposure
                guard view.rig != nil,view.others.count==1,let rig=view.others.first else {
                    preconditionFailure("Lost stationary guest")
                }
                let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(1,0,0))
                precondition(axis.z*Float(mirror) < -0.85,"Shin label swap reversed stationary guest")
            }
        }
        print("PASS stationary guest with reversed shin labels")
    }

    // A short camera stall followed by four reversed charts must not turn
    // a stationary, full-width torso around. The last agreeing sample is
    // at 350 ms. Test both sides of the old 160 ms discontinuity.
    private static func checkFacingAfterStall() {
        for gap in [0.159,0.167] {
            var profile=ProfileTracker()
            for i in 0..<18 {
                let t=i<8 ? Double(i)/20 : 0.35+gap+Double(i-8)/20
                let swapped=(8..<12).contains(i)
                var joints=[String:Landmark]()
                func put(_ key:String,_ x:Double,_ y:Double) {
                    joints[key]=Landmark(x:(600+x)/1280,y:(164+y)/720,confidence:0.9)
                }
                put("neck",0,0)
                put("root",0,157)
                for side in [-1.0,1.0] {
                    let name=side<0 ? "right_":"left_"
                    let s=swapped ? -side:side
                    put(name+"shoulder",50*s,0)
                    put(name+"hip",27.5*s,157)
                    put(name+"knee",27.5*s,285)
                }
                let f=PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:joints)
                guard let fit=profile.update(f,tracked:nil,torsoRatio:nil,group:true) else {
                    preconditionFailure("Lost broad torso after camera stall")
                }
                precondition(cos(fit.yaw)>0.95,"Reversed labels turned a stationary torso")
            }
        }
    }

    // A new entrant may have the wrong facing for the first few
    // frames. The same interruption after a steady view is a glitch.
    private static func checkFacingEvidence() {
        enum Start:CaseIterable {case reversed,interrupted,steady}
        for rate in [15,30,60] {
            for start in Start.allCases {
                var profile=ProfileTracker()
                for i in 0...rate*2 {
                    let t=Double(i)/Double(rate)
                    let flipped:Bool
                    switch start {
                    case .reversed: flipped=t<0.2
                    case .interrupted:
                        // Two isolated agreements cannot turn all the
                        // intervening contradictions into supporting time.
                        flipped=t<0.14 || i==rate/3 || i==rate/2
                    case .steady: flipped=(1.0..<1.4).contains(t)
                    }
                    var joints=[String:Landmark]()
                    func put(_ key:String,_ x:Double,_ y:Double) {
                        joints[key]=Landmark(x:(600+x)/1280,y:(164+y)/720,confidence:0.9)
                    }
                    put("neck",0,0)
                    put("root",0,166)
                    for s in [-1.0,1.0] {
                        let name=s<0 ? "right_":"left_"
                        let side=flipped ? -s:s
                        put(name+"shoulder",50*side,0)
                        put(name+"hip",27*side,166)
                        put(name+"knee",27*side,285)
                    }
                    let frame=PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:joints)
                    guard let fit=profile.update(frame,tracked:nil,torsoRatio:nil,group:true) else {
                        preconditionFailure("Lost broad torso")
                    }
                    let deadline:Double=start == .interrupted ? 1.23:0.85
                    if start == .steady || t>=deadline {
                        precondition(cos(fit.yaw)>0.95,"Entrant kept an unsupported reversal")
                    }
                }
            }
        }
        print("PASS broad facing evidence")
    }

    // Visibility alone points the wrong way when the whole near side
    // is missing. Opposing elbow and knee bends can resolve the turn.
    private static func checkOneSidedBend() {
        for direction:Double in [-1,1] {
            var profile=ProfileTracker()
            var j=[String:Landmark]()
            func put(_ name:String,_ x:Double,_ y:Double) {
                j[name]=Landmark(x:(640+x*direction)/1280,y:(220+y)/720,confidence:0.9)
            }
            let side=direction>0 ? "left_":"right_"
            put("neck",0,0)
            put("root",0,100)
            put(side+"shoulder",0,0)
            put(side+"hip",0,100)
            put(side+"elbow",-19,54)
            put(side+"wrist",0,104)
            put(side+"ankle",0,250)
            for i in 0..<18 {
                // Interrupt the first two samples with a straight leg.
                put(side+"knee",i==2 ? 0:30,175)
                let f=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(i)/25,personCount:1,joints:j)
                guard let fit=profile.update(f,tracked:nil,torsoRatio:nil,group:true) else {
                    preconditionFailure("Dropped one-sided bend")
                }
                if i<5 {precondition(sin(fit.yaw)*Float(direction) < -0.99)}
                if i==17 {precondition(sin(fit.yaw)*Float(direction)>0.95,"Wrong one-sided bend")}
            }
        }
        // A delayed bend cue arrives just as the measured shoulder
        // passes through profile. A half turn must take the arc toward
        // the new facing, in either direction.
        for toward:Double in [-1,1] {
            var profile=ProfileTracker()
            for i in 0..<6 {
                var j=[String:Landmark]()
                func put(_ name:String,_ x:Double,_ y:Double) {
                    j[name]=Landmark(x:(640+x)/1280,y:(220+y)/720,confidence:0.9)
                }
                let x=32*toward*Double(i-5)*0.09
                put("neck",0,0)
                put("root",0,100)
                put("left_shoulder",x,0)
                put("left_hip",x*0.55,100)
                put("left_elbow",x-19,54)
                put("left_wrist",x,104)
                put("left_ankle",x*0.55,250)
                put("left_knee",x*0.55+(i>=3 ? 32:0),175)
                let f=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(i)/30,personCount:1,joints:j)
                guard let fit=profile.update(f,tracked:nil,torsoRatio:nil,group:true) else {
                    preconditionFailure("Dropped one-sided turn")
                }
                if i==5 {precondition(cos(fit.yaw)*Float(toward)>0,"Bend reversed the turn")}
            }
        }
        print("PASS one-sided bend")
    }

    // With just one distant detection, both left/right pairs can swap
    // while their centers continue moving together. Follow the translation
    // to within half a shoulder width without changing the person's size.
    private static func checkDistantSwap() {
        for direction:Double in [-1,1] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            for i in 0..<8 {
                let y=310+direction*Double(max(0,i-3))*16
                var joints=[String:Landmark]()
                func point(_ name:String,_ dx:Double,_ dy:Double) {
                    joints[name]=Landmark(x:(670+dx)/1280,y:(y+dy)/720,confidence:0.73)
                }
                point("neck",0,0)
                point("root",0,75.45)
                for side:Double in [-1,1] {
                    let prefix=side>0 ? "left_":"right_"
                    let sign=i<4 ? side:-side
                    point(prefix+"shoulder",24*sign,0)
                    point(prefix+"hip",13*sign,75.45)
                }
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:Double(i+1)/24,
                    personCount:1,joints:joints,subjectID:1))
                guard let rig=session.exposure.rig else {preconditionFailure("Lost distant torso at frame \(i)")}
                let center=rig.pixel(rig.transforms[0],0,1315)
                precondition(simd_distance(center,V2(670,Float(y)))<24 && abs(rig.scale*320-48)<4,
                             "Stale or resized distant torso after a label swap at frame \(i)")
            }
        }
    }

    private static func checkDistantMember() {
        checkDistantSwap()
        // Replay both roles. A small member can already have priority
        // when a larger person enters nearer the camera.
        for lead in [false,true] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            func pose(_ id:Int,_ x:Double,_ span:Double,_ y:Double=260)->CrowdPose {
                var j=[String:Landmark]()
                func add(_ name:String,_ a:Double,_ b:Double) {
                    j[name]=Landmark(x:(x+span*a)/1280,y:(y+span*b)/720,confidence:0.84)
                }
                add("neck",0,0)
                let cropped=y+1.57*span>720
                if !cropped {add("root",0,1.57)}
                add("nose",0,-0.5)
                for side:Double in [-1,1] {
                    let prefix=side>0 ? "left_":"right_"
                    add(prefix+"shoulder",0.5*side,0)
                    if !cropped {add(prefix+"hip",0.275*side,1.57)}
                    add(prefix+"eye",0.10*side,-0.55)
                }
                return CrowdPose(id:id,joints:j)
            }
            let near=pose(1,850,112)
            for i in 0..<31 {
                let span=46-14*sin(Double(i)*Double.pi/30)
                let far=pose(2,230,span)
                let group=lead ? [far,near]:[near,far]
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:Double(i)/30,personCount:1,
                    joints:group[0].joints,crowd:group,subjectID:group[0].id))
                let view=session.exposure
                guard let primary=view.rig,view.others.count==1 else {
                    preconditionFailure("Lost distant member at frame \(i)")
                }
                let target=lead ? primary:view.others[0]
                let center=target.pixel(target.transforms[0],0,1315)
                precondition(simd_distance(center,V2(230,260))<5 && abs(target.scale*320-Float(span))<6)
            }
            // Only one distant person is still detected. Require
            // a moving rig even when this person was a guest.
            for i in 1...10 {
                let far=pose(2,230+Double(i)*3,35)
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:1+Double(i)/30,personCount:1,
                    joints:far.joints,subjectID:far.id))
                guard let rig=session.exposure.rig else {preconditionFailure("Lost sole detection")}
                if i==10 {
                    precondition(abs(rig.pixel(rig.transforms[0],0,1315).x-260)<10,"Stale distant rig")
                }
            }
            // Neither a new ID nor a long gap inherits group support.
            let next=pose(lead ? 3:2,260,35)
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:lead ? 1.4:2.3,personCount:1,
                joints:next.joints,subjectID:next.id))
            precondition(session.exposure.rig==nil,"Leaked group scale gate")

            // Keep the same group status if just one candidate is
            // usable. Exercise first acquisition, not a stale pose hold.
            session.transition(.off)
            session.transition(.live)
            for i in 0..<12 {
                let y=664+Double(i)
                let far=pose(2,230,36,y)
                let group=lead ? [far]:[near,far]
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:2+Double(i)/30,
                    personCount:1,joints:group[0].joints,crowd:group,subjectID:group[0].id))
                let view=session.exposure
                guard let primary=view.rig,view.others.count==group.count-1 else {
                    preconditionFailure("Lost cropped group member at frame \(i)")
                }
                let target=lead ? primary:view.others[0]
                let center=target.pixel(target.transforms[0],0,1315)
                precondition(simd_distance(center,V2(230,Float(y)))<5 && abs(target.scale*320-36)<6)
            }
        }
        print("PASS distant primary and guest")
    }
}

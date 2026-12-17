import Foundation
import simd

// Slide an eleven-frame failure across a turn past the rear. In particular,
// one view can have *exactly* coincident joints as the other swaps labels.
func checkAxisContinuity() {
    let rad=Float.pi/180,spans=V2(142,92)
    let body=Trunk(center:.zero,chestRoll:0,chestYaw:0,pitch:0,hipRoll:0,hipYaw:0,
                   hipScale:1,waist:0,spineLength:503,depth:[],support:1)
    func fit(_ span:Float,_ yaw:Float,_ joints:[String:Landmark]=[:])->TrackingFit {
        let p=Projection(origin:V2(640,153),right:V2(span/320,0),down:V2(0,span/320))
        return TrackingFit(projection:p,joints:joints,yaw:yaw,partial:false,bridging:false,
                           opacity:1,face:nil,head:nil)
    }
    func frame(_ x:Float,_ width:Float,_ tick:Int)->PoseFrame {
        var joints=[String:Landmark]()
        for sign:Float in [-1,1] {
            let name=sign>0 ? "left_":"right_"
            let dx=Double(sign*x*width)/1280
            joints[name+"shoulder"]=Landmark(x:0.5+0.50*dx,y:0.2,confidence:0.94)
            joints[name+"hip"]=Landmark(x:0.5+0.27*dx,y:0.2+Double(width)/480,confidence:0.94)
        }
        return PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,
                         personCount:1,joints:joints)
    }
    // With only one flank visible, two knees and ankles can constrain the
    // viewing angle. Staggered feet, carried tracks and conflicting joints
    // must not change camera calibration.
    enum Stance:CaseIterable {case level,oneKnee,intermittent,sparse,stagger,conflict,unreliable,torso}
    for degrees:Float in [-112,-70,70,112] {
        let sign=copysign(Float(1),degrees),profile=sign*90*rad
        let mac=HathaChecks.Lens(yaw:0,range:2600)
        let phone=HathaChecks.Lens(yaw:degrees*rad,range:3100,offset:SIMD3<Float>(sign*175,0,0))
        func view(_ side:Bool,_ mode:Stance,_ tick:Int)->PoseFrame {
            let lens=side ? phone:mac
            var joints=[String:Landmark]()
            for s:Float in [-1,1] {
                let name=s>0 ? "left_":"right_"
                let far=side && s==sign
                func mark(_ key:String,_ x:Float,_ y:Float,_ z:Float=0,_ quality:Double=0.95) {
                    let p=lens.project(SIMD3<Float>(s*x,y,s*z))/V2(1280,720)
                    joints[name+key]=Landmark(x:Double(p.x),y:Double(p.y),confidence:quality)
                }
                if !far || mode == .torso {
                    mark("shoulder",160,-1354)
                    mark("hip",87,-874)
                }
                let dz:Float=mode == .stagger || mode == .torso ? (abs(degrees)>90 ? -45:45):0
                if !far || mode != .oneKnee {mark("knee",91,-435,mode == .conflict ? 45:dz)}
                let hidden=mode == .intermittent && tick.isMultiple(of:2) || mode == .sparse && tick>2
                if !(far && hidden) {mark("ankle",103,-65,dz,mode == .unreliable ? 0.1:0.95)}
            }
            let optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
            return PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,personCount:1,joints:joints,optics:optics)
        }
        let widths=V2(320*mac.focal/mac.range,320*phone.focal/phone.range)
        let front=fit(widths.x,0)
        let side=fit(widths.y,profile,view(true,.level,1).joints)
        for mode in Stance.allCases {
            var pair=PairedPose()
            func submit(_ i:Int,_ mode:Stance) {
                pair.calibrate(view(false,mode,i),view(true,mode,i),front:front,side:side)
            }
            for i in 1...4 {submit(i,.level)}
            pair.resetMotion()
            for tick in 5...9 {
                submit(tick,mode)
                submit(tick,mode)
                if tick<9 {precondition(pair.offset==nil,"Duplicate or pre-reset sample counted")}
            }
            guard let angle=pair.offset else {fatalError("Stalled profile scan: \\(mode)")}
            switch mode {
            case .level,.intermittent,.oneKnee,.torso:
                precondition(abs(angle/rad-degrees)<(mode == .oneKnee ? 13:10),"Wrong placement \\(mode) \\(degrees) → \\(angle/rad)")
            default:
                precondition(abs(angle-profile)<0.001,"False stance cue \\(mode) \\(degrees) → \\(angle/rad)")
            }
        }
    }
    print("PASS 32 profile calibrations with hidden torso joints and interrupted leg evidence")

    // One near shoulder, one knee, no phone hip. Image roll must not
    // look like stagger. A matching swing of the arms and legs must not
    // become a new camera placement either.
    enum Sparse:CaseIterable {case neutral,stagger,swing,held,raised,late}
    for direction:Float in [-1,1] {
        let profile=direction*90*rad
        for mode in Sparse.allCases {
            let degrees:Float=mode == .stagger ? 90:71
            let angle=direction*degrees*rad
            let mac=HathaChecks.Lens(yaw:0,range:3100)
            let phone=HathaChecks.Lens(yaw:angle,range:3500,offset:SIMD3<Float>(direction*160,0,0))
            let widths=V2(320*mac.focal/mac.range,320*phone.focal/phone.range)
            let front=fit(widths.x,0),side=fit(widths.y,profile)
            for bank:Float in [-5,0,5] {
                func view(_ lateral:Bool,_ tick:Int)->PoseFrame {
                    let lens=lateral ? phone:mac
                    let turn=lateral ? 0:rad*bank
                    let u=V2(cos(turn),sin(turn))
                    var joints=[String:Landmark]()
                    for s:Float in [-1,1] {
                        let name=s>0 ? "left_":"right_"
                        func mark(_ key:String,_ x:Float,_ y:Float,_ z:Float=0,_ confidence:Double=0.95) {
                            let p=lens.project(SIMD3<Float>(s*x,y,s*z))-lens.principal
                            let q=(lens.principal+p.x*u+p.y*perpendicular(u))/V2(1280,720)
                            joints[name+key]=Landmark(x:Double(q.x),y:Double(q.y),confidence:confidence)
                        }
                        let stagger:Float=mode == .stagger ? 35:0
                        if !lateral || s != direction {
                            mark("shoulder",160,-1354)
                            mark("knee",91,-435)
                        }
                        if !lateral {mark("hip",87,-874)}
                        mark("ankle",100,-65,stagger)
                        mark("wrist",220,mode == .raised ? -1540:-854,
                             mode == .swing ? -78:2.2*stagger,mode == .held ? 0.63:0.95)
                    }
                    let skew:Double=lateral ? (mode == .late ? 0.12:0.018):0
                    let optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
                    return PoseFrame(pixelBuffer:ScanChecks.base,time:1+Double(tick)/30-skew,personCount:1,
                                     joints:joints,optics:optics)
                }
                var pair=PairedPose()
                for tick in 1...5 {pair.calibrate(view(false,tick),view(true,tick),front:front,side:side)}
                guard let offset=pair.offset else {fatalError("Blocked profile calibration")}
                let target=mode == .neutral ? angle:profile
                precondition(abs(offset-target)<(mode == .neutral ? 8*rad:0.001),
                             "Profile \(direction), \(mode), bank \(bank) estimated \(offset/rad)")
            }
        }
        // Alternating visibility of the near hip must not move the chest
        // to the near shoulder. Check against a separately projected center.
        for degrees:Float in [71,80,109] {
            let yaw=direction*degrees*rad
            let centered=degrees==80
            let offset=centered ? SIMD3<Float>(0,-524,0):SIMD3<Float>(direction*180,0,0)
            let lens=HathaChecks.Lens(yaw:yaw,range:centered ? 1820:3100,offset:offset)
            let center=lens.project(SIMD3<Float>(0,-1354,0))
            let shoulder=lens.project(SIMD3<Float>(-direction*160,-1354,0))
            let hip=lens.project(SIMD3<Float>(-direction*87,-858,0))
            let optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
            let k=lens.focal/lens.range
            let local=Projection(origin:shoulder,right:V2(k,0),down:V2(0,k))
            let near=direction>0 ? "right_":"left_"
            func point(_ p:V2)->Landmark {Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.94)}
            var prior=center
            for tick in 1...10 {
                var joints=[near+"shoulder":point(shoulder)]
                let hidden=centered || tick.isMultiple(of:2)
                if !hidden {joints[near+"hip"]=point(hip)}
                let f=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,personCount:1,
                                joints:joints,optics:optics)
                // TurnTracker can already have centered the same raw
                // observation and fitted both shoulders. Alternate sources.
                var projection=local
                if centered && tick.isMultiple(of:2) {
                    projection.origin=center
                    let far=direction>0 ? "left_shoulder":"right_shoulder"
                    let xy=(2*center-shoulder)/V2(1280,720)
                    joints[far]=Landmark(x:Double(xy.x),y:Double(xy.y),confidence:0.45)
                }
                let tracked=TrackingFit(projection:projection,joints:joints,yaw:profile,partial:hidden,
                                        bridging:false,opacity:1,face:nil,head:nil)
                let pose=BodyAxes(f).registered(f,tracked,ratio:1.55,yaw:yaw)!
                let origin=pose.projection.origin
                precondition(simd_distance(center,origin)<2 && simd_distance(prior,origin)<2,
                             "Shoulder took over as chest origin at \(yaw/rad) from \(prior) to \(origin)")
                prior=origin
            }
        }
    }
    print("PASS 36 sparse profiles and 60 single-shoulder handoffs")

    // A single near-frontal line cannot distinguish a modest width
    // error from a turn. Start on a neutral seed, then reveal a real turn.
    for direction:Float in [-1,1] {
        var pair=PairedPose()
        for i in 1...5 {
            pair.calibrate(frame(1,spans.x,i),frame(0,spans.y,i),front:fit(spans.x,0),side:fit(spans.y,90*rad))
        }
        for i in 6...95 {
            let turn=direction*min(1,max(0,Float(i-24)/24),max(0,Float(80-i)/20))*50*rad
            let front=frame(i<=24 ? 0.95:cos(turn),spans.x,i)
            let side=i<44 ? PoseFrame(pixelBuffer:ScanChecks.base,time:front.time,personCount:1,joints:[:])
                          : frame(-sin(turn),spans.y,i)
            pair.update(BodyAxes(front),BodyAxes(side),widths:spans,hipRatio:0.54,body:body)
            guard let state=pair.latest else {fatalError("Missing orientation")}
            if i<=24 || i>=55 && i<=60 || i>=90 {
                precondition(max(abs(state.chest-turn),abs(state.hips-turn))<3*rad,"Unstable one-view handoff")
            }
        }
    }
    typealias Pair=(BodyAxes,BodyAxes)
    var worst=V2.zero,runs=0
    for placement:Float in [-90,-75,75,90] {
        let offset=placement*rad
        var seed=PairedPose()
        for tick in 1...21 {
            let a=frame(1,spans.x,tick),b=frame(cos(offset),spans.y,tick)
            if tick<=5 {seed.calibrate(a,b,front:fit(spans.x,0),side:fit(spans.y,offset))}
            else {seed.update(BodyAxes(a),BodyAxes(b),widths:spans,hipRatio:0.54,body:body)}
        }
        precondition(seed.latest != nil)
        for direction:Float in [-1,1] {
            // Reuse the same input time series for each position of the window.
            var track=[(angle:Float,clean:Pair,swapped:Pair,invalid:Pair)]()
            for i in 0...116 {
                let yaw=direction*Float(2*i)*rad
                func pair(_ x:Float,_ z:Float)->Pair {
                    (BodyAxes(frame(x,spans.x,i+22)),BodyAxes(frame(z,spans.y,i+22)))
                }
                let x=cos(yaw),z=cos(yaw+offset)
                track.append((yaw,pair(x,z),pair(-x,-z),pair(0,0)))
            }
            for start in 20...94 {
                for fault in 0...1 {
                    var solver=seed
                    for (i,sample) in track.enumerated() {
                        let bad=(start...start+10).contains(i)
                        let (a,b)=bad ? (fault==0 ? sample.swapped:sample.invalid):sample.clean
                        solver.update(a,b,widths:spans,hipRatio:0.54,body:body)
                        guard let solution=solver.current(a.time) else {fatalError("Lost axis during turn")}
                        // No modulo here. A discontinuity of 360° is also a failure.
                        let error=max(abs(solution.chest-sample.angle),abs(solution.hips-sample.angle))/rad
                        precondition(error<(fault==0 ? 4:18),
                                     "Turn \(placement), sign \(direction), window \(start), fault \(fault), tick \(i), error \(error)°")
                        worst[fault]=max(worst[fault],error)
                    }
                }
                runs+=1
            }
        }
    }
    print("PASS",runs,"paired swaps and",runs,"invalid spans • peak heading error in degrees",worst)
}

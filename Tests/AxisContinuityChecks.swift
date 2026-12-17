import Foundation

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

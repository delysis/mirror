import CoreVideo
import simd

// Sample the *rendered* segments in the moving rib frame. Also check
// that clearing a collision never opens a joint or extends a link.
func checkRibClearance(_ rig:Rig,_ i:Int) {
    let chest=rig.transforms[0],k=rig.scale
    let center=chest.camera(CameraPoint(0,-105,1174),k)
    let q=chest.orientation(k).inverse
    let a=Rig.glenohumeral[i],b=CameraPoint(i==0 ? -212:212,-69,1040),c=EndAtlas.wrist[i]
    for (index,start,end) in [(10+i,a,b),(12+i,b,c)] {
        let link=rig.transforms[index]
        precondition(link.active)
        let left=link.camera(start,k),right=link.camera(end,k)
        let parent=rig.transforms[index<12 ? 28+i:10+i]
        precondition(simd_distance(left,parent.camera(start,k))<0.01)
        precondition(abs(simd_distance(left,right)/k-simd_distance(start,end)*rig.limbs[index-10].w)<0.01)
        for n in 0...32 {
            let sample=left+(right-left)*(Float(n)/32)
            let local=q.act(sample-center)/k
            precondition(simd_length(local/CameraPoint(164,137,238))>0.999,
                         "Arm \(index) passed through ribs at \(local)")
        }
    }
}

// Independently rotate a pair of canonical observations through the rear
// seam. Both cameras see the same true joints in their common frame.
func checkLimbMotion() {
    typealias P = CameraPoint
    let dt: Float = 1/30
    let chest = P(0,-77,1315), elbow = P(-212,-69,1040), knee = P(-73,-82,374)
    let wrist = EndAtlas.wrist[0], ankle = EndAtlas.ankle[0], gh = Rig.glenohumeral[0]
    var surface: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,32,32,kCVPixelFormatType_32BGRA,nil,&surface)==0)
    var marks = [String:Landmark]()
    for side in ["left_","right_"] {
        for joint in ["shoulder","elbow","wrist","knee","ankle"] {
            marks[side+joint] = Landmark(x:0.5,y:0.5,confidence:0.97)
        }
    }
    enum Input {case good, swapped, missing, spin}
    func solve(_ yaw:Float, _ previous:Rig?, _ input:Input = .good,
               reach:Float=0, elapsed:Float=dt, calibrated:Bool=false, pitch:Float=0) -> Rig {
        let torso = Bone.rotation(0,yaw,pitch)
        let basis = Bone.basis(torso,P(repeating:1),pivot:chest,target:.zero,scale:1)
        var observation = Rig(scale:1)
        if input != .missing {
            for id in [26,27,28,29] + Array(10...21) + Array(30...105) {
                observation.transforms[id] = basis
            }
            if input == .swapped {
                for (id,pivot) in [(28,gh),(10,elbow),(12,wrist),(16,knee),(18,ankle)] {
                    for i in 0...1 {
                        let p = pivot*P(i==0 ? 1:-1,1,1)
                        let other = basis.camera(p*P(-1,1,1),1)
                        observation.transforms[id+i] = Bone.basis(torso,P(repeating:1),pivot:p,target:other,scale:1)
                    }
                }
            }
            if reach != 0 || input == .spin {
                let q = torso * simd_quatf(angle: input == .spin ? .pi:reach, axis:P(0,1,0))
                let pivot = input == .spin ? wrist:gh
                for id in (input == .spin ? [14]:[10,12,14]) + Array(30...48) {
                    observation.transforms[id] = Bone.basis(q,P(repeating:1),pivot:pivot,target:basis.camera(pivot,1),scale:1)
                }
            }
        }
        let f = PoseFrame(pixelBuffer:surface!,time:0,personCount:1,joints:input == .missing ? [:]:marks)
        var model = Rig(scale:1)
        model.transforms[0] = basis
        model.transforms[130] = basis
        if calibrated {
            for i in 0..<12 {model.limbs[i]=V4(0.86,0,0,i%4<2 ? 1.14:0.91)}
        }
        model.mergeLimbs(observation,observation,offset:.pi/2,front:f,side:f,previous:previous,dt:elapsed)
        return model
    }
    func check(_ rig:Rig, _ yaw:Float, reach:Float=0) {
        let b = rig.transforms
        let q = Bone.rotation(0,yaw,0)
        func joint(_ a:Int,_ c:Int,_ p:P) {
            precondition(b[a].active && b[c].active)
            precondition(simd_distance(b[a].camera(p,1),b[c].camera(p,1))<0.004,"Split joint \(a) / \(c)")
        }
        for i in 0...1 {
            joint(0,26+i,Rig.sternoclavicular[i])
            joint(26+i,28+i,Rig.acromioclavicular[i])
            joint(28+i,10+i,Rig.glenohumeral[i])
            joint(10+i,12+i,elbow*P(i==0 ? 1:-1,1,1))
            joint(12+i,14+i,EndAtlas.wrist[i])
            joint(16+i,18+i,knee*P(i==0 ? 1:-1,1,1))
            joint(18+i,20+i,EndAtlas.ankle[i])
            var index=30+i*19
            for finger in EndAtlas.hand[i] {
                var parent=14+i
                for point in finger.dropLast() {
                    joint(parent,index,point)
                    parent=index
                    index+=1
                }
            }
        }
        let hand = gh + simd_quatf(angle:reach,axis:P(0,1,0)).act(wrist-gh)
        let distance=simd_distance(b[12].camera(wrist,1),q.act(hand-chest))
        precondition(distance<0.03,"Arm lagged or switched sides by \(distance), yaw \(yaw), reach \(reach)")
        precondition(simd_distance(b[18].camera(ankle,1),q.act(ankle-chest))<0.03,"Leg lagged or switched sides")
    }
    let initial:Float=2.5
    var last=solve(initial,nil)
    for n in 1...10 {
        let yaw=initial+Float(n)*0.13
        let input:Input = n==5 ? .swapped:(6...8).contains(n) ? .missing:.good
        last=solve(yaw,last,input)
        check(last,yaw)
    }
    let yaw:Float=3.8
    check(solve(yaw,last,reach:1.2,elapsed:0),yaw)
    let spin=solve(yaw,last,.spin)
    check(spin,yaw)
    let angle = (spin.transforms[14].orientation(1)*last.transforms[14].orientation(1).inverse).angle
    precondition(min(angle,2 * .pi-angle)<=14*dt+0.001,"Unbounded wrist roll")
    // The right humerus swings outward about the shoulder. The equal
    // inward arc below would drive the elbow through the ribs.
    for n in 1...5 {
        let reach=Float(n)*0.25
        last=solve(yaw,last,reach:reach)
        check(last,yaw,reach:reach)
    }
    var inward=solve(yaw,nil,pitch:1.1)
    for n in 1...5 {
        inward=solve(yaw,inward,reach:-Float(n)*0.25,pitch:1.1)
        checkRibClearance(inward,0)
    }
    // Sweep slowly through first contact, hold pressure and withdraw.
    var soft=solve(yaw,nil),peak:Float=0
    for n in 1...160 {
        let pressure=Float(min(n,160-n))*0.006
        let next=solve(yaw,soft,reach:-pressure)
        let distance=simd_distance(next.transforms[12].camera(wrist,1),soft.transforms[12].camera(wrist,1))
        peak=max(peak,distance)
        checkRibClearance(next,0)
        soft=next
    }
    print("Rib contact peak wrist step",peak)
    precondition(peak<9,"Contact jumped by \(peak) mm")
    for _ in 0..<9 {last=solve(yaw,last,.missing)}
    for id in Array(10...21)+Array(30...105) {precondition(!last.transforms[id].active,"Carried stale limb")}
    check(solve(yaw,last),yaw)
    let reset=solve(yaw,solve(yaw,nil),reach:1.8,elapsed:0.7)
    check(reset,yaw,reach:1.8)
    var calibrated=solve(yaw,nil,calibrated:true)
    for i in 1...5 {
        calibrated=solve(yaw+Float(i)*0.08,calibrated,.missing,calibrated:true)
        for (id,a,b) in [(10,gh,elbow),(12,elbow,wrist),(16,P(-87,-80,811),knee),(18,knee,ankle)] {
            let link=calibrated.transforms[id]
            let expected=simd_distance(a,b)*calibrated.limbs[id-10].w
            precondition(abs(simd_distance(link.camera(a,1),link.camera(b,1))-expected)<0.005,
                         "Changed calibrated length during a gap")
        }
    }
    checkSocketClearance(surface!,marks)
    checkPocketOcclusion(surface!)
    checkIsolatedWrist()
    print("PASS rear turn, swapped sides, limb gaps, wrist spin, fast reach and time discontinuity")
}

// One lens loses the fingers at the pocket. A body-only wrist still
// generates a complete rest hand, so active bones alone cannot certify it.
private func checkPocketOcclusion(_ buffer: CVPixelBuffer) {
    typealias P = CameraPoint
    for i in 0...1 {
        let sign:Float = i == 0 ? -1 : 1
        let name = i == 0 ? "right_" : "left_"
        let wrist = EndAtlas.wrist[i], elbow = P(212*sign,-69,1040)
        let palm = 14+i, finger = 30+19*i+4
        let curl = simd_quatf(angle:0.59,axis:P(1,0,0))
        enum Input {case measured, wristOnly, hidden, noElbow, sideOnly, palmOnly}
        func step(_ tick:Int, _ input:Input, _ prior:Rig?, rear:Bool, high:Bool=false) -> Rig {
            let q = Bone.rotation(0,Float(tick)*0.030,0)
            let torso = Bone.basis(q,P(repeating:1),pivot:P(0,-77,1315),target:.zero,scale:1)
            var model = Rig(scale:1), view = Rig(scale:1)
            model.transforms[0]=torso
            model.transforms[130]=torso
            for id in [26+i,28+i,10+i] {view.transforms[id]=torso}
            let mark = Landmark(x:0.47,y:0.48,confidence:0.97)
            var joints = [name+"hip":mark,name+"shoulder":mark]
            if input != .noElbow && input != .palmOnly {joints[name+"elbow"]=mark}
            var hand = ExtremityPose()
            if input == .measured || input == .wristOnly || input == .sideOnly || input == .palmOnly {
                joints[name+"wrist"]=mark
                let direction = high ? P(20,-200,95) : P(-sign*70,rear ? 108:-118,-195)
                let sweep = input == .palmOnly ? 0.36*sin(Float.pi*Float(tick)/15) : 0
                let lower = q * simd_quatf(angle:sweep,axis:P(1,0,0))
                              * simd_quatf(from:simd_normalize(wrist-elbow),to:simd_normalize(direction))
                let arm = Bone.basis(lower,P(repeating:1),pivot:elbow,target:torso.camera(elbow,1),scale:1)
                view.transforms[12+i]=arm
                view.transforms[palm]=arm
                for j in (30+19*i)..<(49+19*i) {view.transforms[j]=arm}
                if input != .wristOnly {
                    let knuckle = EndAtlas.hand[i][1][1]
                    let flex = input == .sideOnly ? curl.inverse : curl
                    view.transforms[finger] = Bone.basis(lower*flex,P(repeating:1),
                                                       pivot:knuckle,target:arm.camera(knuckle,1),scale:1)
                    let points = [wrist] + EndAtlas.hand[i].flatMap{$0.suffix(4)}
                    hand.hands[i] = .init(points:points.map{arm.point($0.x,$0.z,y:$0.y)})
                }
                if input == .palmOnly {
                    view.transforms[10+i]=Bone()
                    view.transforms[12+i]=Bone()
                }
            }
            let f = PoseFrame(pixelBuffer:buffer,time:Double(tick)/30,personCount:1,joints:joints,extremities:hand)
            var front = view, a = f
            if input == .sideOnly {
                front.transforms[finger] = front.transforms[palm]
                a.extremities.hands[i] = nil
            }
            model.mergeLimbs(front,view,offset:.pi/2,front:a,side:f,previous:prior,dt:1/30)
            if input == .palmOnly,model.transforms[12+i].active {
                let truth=view.transforms[palm].camera(wrist,1)
                let error=simd_distance(model.transforms[12+i].camera(wrist,1),truth)
                precondition(error<50,"Lost moving palm target by \(error) mm at tick \(tick)")
            }
            return model
        }
        for rear in [false,true] {
            var model=step(0,.measured,nil,rear:rear)
            for t in 1...12 {
                model=step(t,rear ? .hidden:.wristOnly,model,rear:rear)
                let bones=model.transforms
                precondition(bones[palm].active && bones[finger].active,"Lost hand during pocket transition")
                let local=bones[palm].orientation(1).inverse*bones[finger].orientation(1)
                precondition(abs(simd_dot(local.vector,curl.vector))>0.9999,"Lost finger pose at pocket")
                precondition(simd_distance(bones[12+i].camera(wrist,1),bones[palm].camera(wrist,1))<0.01)
            }
            var restored=model
            for t in 13...16 {restored=step(t,.sideOnly,restored,rear:rear)}
            let recovered = restored.transforms[palm].orientation(1).inverse * restored.transforms[finger].orientation(1)
            precondition(abs(simd_dot(recovered.vector,curl.inverse.vector))>0.9999,"Ignored returning side hand")
            for t in 13...30 {model=step(t,.hidden,model,rear:rear)}
            precondition(!model.transforms[palm].active,"Stale pocket hand")
        }
        for high in [true,false] {
            // Both views lose the elbow below the crop for longer than
            // a hold, but the shoulder, wrist and fingers stay measured.
            var cropped=step(0,.measured,nil,rear:false,high:high)
            for t in 1...16 {
                cropped=step(t,t<=14 ? .palmOnly:.measured,cropped,rear:false,high:high)
                let b=cropped.transforms
                precondition(b[10+i].active && b[12+i].active && b[palm].active && b[finger].active,
                             "Lost arm with visible palm on tick \(t), side \(i)")
                checkRibClearance(cropped,i)
                precondition(simd_distance(b[12+i].camera(wrist,1),b[palm].camera(wrist,1))<0.01)
            }
            var model=step(0,.measured,nil,rear:false,high:high)
            for t in 1...10 {model=step(t,high ? .hidden:.noElbow,model,rear:false,high:high)}
            precondition(!model.transforms[palm].active,"Unrelated gap gained pocket hold")
        }
    }
    print("PASS bilateral pocket occlusion, moving palms with hidden elbows, wrist attachment and expiry")
}

#if LIMB_MOTION_MAIN
@main enum LimbMotionChecks {
    static func main() {checkLimbMotion()}
}
#endif

// Both observations request the same impossible depression of each shoulder.
// A corrected arm must start on the moving girdle, outside the fitted ribs.
private func checkSocketClearance(_ image:CVPixelBuffer,_ marks:[String:Landmark]) {
    typealias P=CameraPoint
    let dt:Float=1/30
    for shape in [P(1,1,1),P(1.20,1.25,1.22)] {
        let radii=P(164,137,238)*shape
        var previous:Rig?
        for tick in 0...80 {
            let t=Float(tick)/80
            let q=Bone.rotation(0,1.4*t-0.7,0.85)
            let chest=Bone.basis(q,P(1,1,shape.z),pivot:P(0,-77,1315),target:.zero,scale:1)
            let center=chest.camera(P(0,-79-26*shape.y,1174),1)
            var observation=Rig(scale:1),rig=Rig(scale:1)
            rig.transforms[0]=chest
            rig.transforms[130]=chest
            rig.bands[10]=V4(shape.x,shape.y,0,0)
            for i in 0...1 {
                let sc=Rig.sternoclavicular[i],angle=sin(t * .pi)*(i==0 ? -1:1)
                let turn=q*simd_quatf(angle:angle,axis:P(0,1,0))
                let link=Bone.basis(turn,P(repeating:1),pivot:sc,target:chest.camera(sc,1),scale:1)
                for id in [26+i,28+i,10+i,12+i] {observation.transforms[id]=link}
            }
            let f=PoseFrame(pixelBuffer:image,time:Double(tick)/30,personCount:1,joints:marks)
            rig.mergeLimbs(observation,observation,offset:.pi/2,front:f,side:f,previous:previous,dt:dt)
            for i in 0...1 {
                let sc=Rig.sternoclavicular[i],ac=Rig.acromioclavicular[i],gh=Rig.glenohumeral[i]
                let collar=rig.transforms[26+i],blade=rig.transforms[28+i],arm=rig.transforms[10+i]
                let root=chest.camera(sc,1),tip=collar.camera(ac,1),socket=blade.camera(gh,1)
                precondition(arm.active && simd_distance(root,collar.camera(sc,1))<0.01 &&
                    simd_distance(tip,blade.camera(ac,1))<0.01 && simd_distance(socket,arm.camera(gh,1))<0.01)
                precondition(abs(simd_distance(root,tip)-simd_distance(sc,ac))<0.01 &&
                    abs(simd_distance(tip,socket)-simd_distance(ac,gh))<0.01)
                let radius=simd_length(q.inverse.act(socket-center)/radii)
                if radius<0.999 {print("BASE",shape,i,tick,radius)}
                if let previous {
                    let prior=previous.transforms[0].orientation(1).inverse*previous.transforms[26+i].orientation(1)
                    let current=q.inverse*collar.orientation(1)
                    let angle=2*acos(min(1,abs(simd_dot(prior.vector,current.vector))))
                    precondition(angle<3.6*dt+0.002,"Shoulder snapped during contact")
                }
            }
            previous=rig
        }
    }
}

// One elbow disappears in profile. The wrist is still visible there,
// but 100 mm of height disagreement precludes a stereo intersection.
// Rotate a reaching forearm across 95% extension, then repeat starting
// just below it. Freezing the previous wrist misses by ≥23 mm per tick.
private func checkIsolatedWrist() {
    typealias P = CameraPoint
    var buffer:CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil,640,480,kCVPixelFormatType_32BGRA,nil,&buffer)==0)
    let half=V2(320,240)
    let lens=PairedProjection.Lens(anchor:half,principal:half,focal:V2(repeating:480),scale:0.4)
    let offset=Float.pi/2
    let basis=Bone.rotation(0,0,0)
    let torso=Bone.basis(basis,P(repeating:1),pivot:P(0,-77,1315),target:.zero,scale:1)
    let gh=Rig.glenohumeral[0],elbow=P(-212,-69,1040),wrist=EndAtlas.wrist[0]
    let a=simd_distance(gh,elbow),b=simd_distance(elbow,wrist)
    let start=torso.camera(gh,1)
    func along(_ degrees:Float)->P {
        let angle=degrees*Float.pi/180
        return P(-sin(angle),0,-cos(angle))
    }
    let bend=start+along(10)*a
    var body=Rig(scale:1)
    for id in [0,26,27,28,29,130] {body.transforms[id]=torso}
    func arm(_ e:P,_ w:P)->Rig {
        var r=body
        r.transforms[10]=Bone.link(gh,elbow,start,e,basis:basis,width:1,scale:1)
        r.transforms[12]=Bone.link(elbow,wrist,e,w,basis:basis,width:1,scale:1)
        return r
    }
    // A monocular fit at z = −120 preserves both Mac pixels. Once the
    // elbow depth is corrected, that wrist is over 1.5 forearms away.
    func flat(_ p:P)->P {
        let u=1080/(1200+p.z)
        return P(u*p.x,u*p.y,-120)
    }
    // Independent pinhole observations, 480 px focal length at 1.2 m.
    func frame(_ side:Bool,_ tip:P,_ tick:Int)->PoseFrame {
        func mark(_ p:P)->Landmark {
            let q=side ? P(-p.z,p.y,p.x):p
            let pixel=(half+V2(q.x,q.y)*(480/(1200+q.z)))/V2(640,480)
            return Landmark(x:Double(pixel.x),y:Double(pixel.y),confidence:0.95)
        }
        var marks=["right_shoulder":mark(start),"left_shoulder":mark(torso.camera(Rig.glenohumeral[1],1)),
                   "right_wrist":mark(side ? tip+P(0,100,0):tip)]
        if !side {marks["right_elbow"]=mark(bend)}
        return PoseFrame(pixelBuffer:buffer!,time:1+Double(tick)/30,personCount:1,joints:marks)
    }
    for degrees:Float in [46,50] {
        let link=along(degrees)*b
        var prior=arm(bend,bend+link)
        for tick in 0...3 {
            let tip=bend+simd_quatf(angle:Float(tick)*0.14,axis:P(0,0,1)).act(link)
            let front=frame(false,tip,tick),side=frame(true,tip,tick)
            let pair=PairedProjection(front,side,offset:offset,mac:lens,phone:lens)!
            var model=body
            model.mergeLimbs(arm(flat(bend),flat(tip)),body,offset:offset,front:front,side:side,
                             previous:prior,dt:1/30,projection:pair)
            let e=simd_distance(model.transforms[10].camera(elbow,1),bend)
            let w=simd_distance(model.transforms[12].camera(wrist,1),tip)
            precondition(e<5 && w<8,"Isolated wrist \(degrees)° tick \(tick), elbow \(e) mm, wrist \(w) mm")
            checkRibClearance(model,0)
            prior=model
        }
    }
}

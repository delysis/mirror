import CoreVideo
import Foundation
import simd

// Both palms fill the foreground of the Mac picture. The torso detector
// sees shoulders but no hips, and each palm may hide its own elbow.
func checkForwardReach(_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
    enum Input:CaseIterable {case hands, assigned, wrists, elbows, sparse}
    let center=V2(640,420),size=V2(1280,720),k:Float=0.9
    let fan:[V2]=[
        .zero,V2(24,-24),V2(49,-43),V2(74,-54),V2(97,-63),
        V2(23,-86),V2(37,-124),V2(45,-146),V2(53,-166),
        V2(0,-91),V2(0,-134),V2(0,-160),V2(0,-182),
        V2(-19,-86),V2(-31,-125),V2(-38,-148),V2(-45,-168),
        V2(-37,-76),V2(-54,-103),V2(-66,-119),V2(-80,-133)]
    func mark(_ p:V2)->Landmark {
        Landmark(x:Double(p.x/size.x),y:Double(p.y/size.y),confidence:0.98)
    }
    var peakGap:Float=0,peakWrist:Float=0
    for zoom:Float in [1.8,2.5] {
        for input in Input.allCases {
            var joints=["nose":mark(center+V2(0,-180)*k)]
            var hands=[HandSample]()
            for i in 0...1 {
                let sign:Float=i==0 ? -1:1
                let side=i==0 ? "right_":"left_"
                let wrist=center+V2(sign*330,82)*k
                joints[side+"eye"]=mark(center+V2(sign*31,-203)*k)
                joints[side+"shoulder"]=mark(center+V2(sign*160,0)*k)
                if input == .elbows {joints[side+"elbow"]=mark(center+V2(sign*258,109)*k)}
                // A body wrist can be several pixels off the palm detector.
                if input == .wrists {joints[side+"wrist"]=mark(wrist+V2(sign*4,3))}
                if input == .elbows {joints[side+"wrist"]=mark(wrist)}
                let points=fan.map{wrist+V2(-sign*$0.x,$0.y)*(zoom*k)}
                hands.append(HandSample(points:points,side:i)!)
            }
            var tracker=ExtremityTracker()
            var ends=tracker.update(hands.reversed(),joints:&joints,mask:nil,size:size,time:1)
            if input == .hands {
                // Exercise the hand-only path even when the tracker normally
                // supplies a body wrist from each assigned palm.
                joints.removeValue(forKey:"right_wrist")
                joints.removeValue(forKey:"left_wrist")
            }
            if input == .sparse {
                // A wrist alone on the right cannot establish a reach.
                ends.hands[0]=nil
            }
            let session=Session()
            session.transition(.live)
            defer {session.transition(.off)}
            session.plate = .bones
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:1,personCount:1,
                                     joints:joints,extremities:ends))
            guard let rig=session.exposure.rig else {fatalError("Lost shoulder crop")}
            precondition(abs(rig.scale/k-1)<0.03,"Palm size changed the torso scale")
            if input == .assigned && zoom==2.5 {
                var view=session.exposure
                view.look = .cast
                let image=try draw("forward-palms",view,1280,720)
                for i in 10...13 {
                    var hidden=view
                    hidden.rig!.transforms[i].ink.w=0
                    let comparison=try draw(nil,hidden,1280,720)
                    let count=zip(image,comparison).filter{$0 != $1}.count
                    print("Mac reach visible pixels",i,count)
                    precondition(count>40,"Connected arm invisible in Bones")
                }
            }
            for i in 0...1 {
                let sign:Float=i==0 ? -1:1
                let upper=rig.transforms[10+i],lower=rig.transforms[12+i],palm=rig.transforms[14+i]
                if input == .sparse && i==0 {
                    precondition(!upper.active && !lower.active,"Inferred an arm without a palm or elbow")
                    continue
                }
                precondition(palm.active,"Lost assigned palm")
                precondition(upper.active && lower.active,"Palm lost its arm in the shoulder crop")
                let gain=rig.reach[i]
                precondition(gain.x>1 && gain.x<gain.y && abs(gain.y/zoom-1)<0.15,
                             "Foreshortened arm lost its local magnification")
                let gh=Rig.glenohumeral[i],e=CameraPoint(sign*212,-69,1040),w=EndAtlas.wrist[i]
                let shoulder=upper.camera(gh,rig.scale),elbow=upper.camera(e,rig.scale),wrist=lower.camera(w,rig.scale)
                peakGap=max(peakGap,simd_distance(shoulder,rig.transforms[28+i].camera(gh,rig.scale)),
                            simd_distance(elbow,lower.camera(e,rig.scale)),simd_distance(wrist,palm.camera(w,rig.scale)))
                peakWrist=max(peakWrist,simd_distance(V2(wrist.x,wrist.y),hands[i].base))
                precondition(simd_distance(V2(shoulder.x,shoulder.y),center+V2(sign*160,0)*k)<12)
                if input == .elbows {
                    precondition(simd_distance(V2(elbow.x,elbow.y),center+V2(sign*258,109)*k)<1,
                                 "Measured elbow displaced by inferred joint")
                } else {
                    precondition(wrist.z<elbow.z && elbow.z<shoulder.z && shoulder.z-wrist.z>230*k,
                                 "Forward reach flattened or reversed")
                    for (actual,rest) in [(simd_distance(shoulder,elbow),simd_distance(gh,e)),
                                           (simd_distance(elbow,wrist),simd_distance(e,w))] {
                        precondition(abs(actual/(rest*k)-1)<0.08,"Inferred reach resized an arm")
                    }
                }
            }
        }
    }
    print("Mac reach • peak gap",peakGap,"wrist error px",peakWrist)
    precondition(peakGap<0.02 && peakWrist<1,"Mac reach detached at a joint")
    checkLowerRibReach(fan)
    try checkHighHandCrop(fan,draw)
}

// Cold start with the hand beside the head. The bottom crop leaves
// little room below the shoulder, but an unseen elbow need not lie
// outside the image. It must still be reachable from both anchors.
private func checkHighHandCrop(_ fan:[V2],_ draw:(String?,Exposure,Int,Int)throws->[UInt32]) throws {
    let k:Float=1.1,center=V2(640,720-232*k)
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1,other=1-i
        let target=center+V2(266*sign,-89)*k
        var control:Rig?
        for zoom:Float in [0,1,1.15] {
            var joints=[String:Landmark](),ends=ExtremityPose()
            func mark(_ key:String,_ p:V2) {
                let v=(center+p*k)/V2(1280,720)
                joints[key]=Landmark(x:Double(v.x),y:Double(v.y),confidence:0.98)
            }
            mark("nose",V2(0,-180))
            for s:Float in [-1,1] {
                let side=s<0 ? "right_":"left_"
                mark(side+"eye",V2(s*31,-203))
                mark(side+"shoulder",V2(s*160,0))
                if s != sign {
                    mark(side+"elbow",V2(s*286,162))
                    mark(side+"wrist",V2(s*168,88))
                } else if zoom>0 {
                    mark(side+"wrist",V2(s*266,-89))
                    ends.hands[i] = .init(points:fan.map{target+V2(-s*$0.x,$0.y)*(zoom*k)})
                }
            }
            let session=Session()
            session.transition(.live)
            defer {session.transition(.off)}
            session.plate = .bones
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:1,personCount:1,
                                     joints:joints,extremities:ends))
            var view=session.exposure
            guard let rig=view.rig else {fatalError("Lost high hand crop")}
            guard let baseline=control else {control=rig;continue}
            for id in [10+other,12+other,14+other] {
                let a=baseline.transforms[id],b=rig.transforms[id]
                precondition(a.active && b.active && a.baseX==b.baseX && a.zDepth==b.zDepth &&
                             a.side==b.side && a.depth==b.depth,"Raised hand moved the opposite arm")
            }
            let upper=rig.transforms[10+i],lower=rig.transforms[12+i],palm=rig.transforms[14+i]
            precondition(upper.active && lower.active && palm.active,"Detached hand beside head")
            let gh=Rig.glenohumeral[i],e=CameraPoint(sign*212,-69,1040),w=EndAtlas.wrist[i]
            let shoulder=upper.camera(gh,rig.scale),elbow=upper.camera(e,rig.scale),wrist=lower.camera(w,rig.scale)
            precondition(simd_distance(shoulder,rig.transforms[28+i].camera(gh,rig.scale))<0.02 &&
                         simd_distance(elbow,lower.camera(e,rig.scale))<0.02 &&
                         simd_distance(wrist,palm.camera(w,rig.scale))<0.02,"High arm joint gap")
            precondition(simd_distance(V2(wrist.x,wrist.y),target)<1 && elbow.y>wrist.y &&
                         sign*(elbow.x-shoulder.x)>0,"Upper arm folded across the body")
            precondition(abs(simd_distance(shoulder,elbow)/rig.scale-simd_distance(gh,e))<1 &&
                         abs(simd_distance(elbow,wrist)/rig.scale-simd_distance(e,w))<1,"High arm stretched")
            if i==0 && zoom==1 {
                view.look = .cast
                _=try draw("high-hand-crop",view,1280,720)
            }
        }
    }
    print("PASS high hand crop on both sides with independent measured arm")
}

// At the lower ribs the palms are at torso scale. Both elbows slide
// below the camera crop. The wrists keep moving even after fingers
// vanish, then go unseen briefly before the hand detector returns.
private func checkLowerRibReach(_ fan:[V2]) {
    let session=Session()
    session.transition(.live)
    defer {session.transition(.off)}
    session.plate = .bones
    var prior=[(CameraPoint,CameraPoint)?](repeating:nil,count:2)
    var worst=V4.zero
    for tick in 0...52 {
        let center=V2(640,420+38*min(Float(tick)/16,1))
        let span=110-2*clipped(Float(tick-28),0,12)
        var joints=[String:Landmark](),ends=ExtremityPose()
        func mark(_ key:String,_ p:V2) {
            let v=(center+p)/V2(1280,720)
            joints[key]=Landmark(x:Double(v.x),y:Double(v.y),confidence:0.98)
        }
        mark("nose",V2(0,-180))
        for i in 0...1 {
            let side=i==0 ? "right_":"left_",s:Float=i==0 ? -1:1
            mark(side+"eye",V2(s*31,-203))
            mark(side+"shoulder",V2(s*160,0))
            if center.y+273<720 {mark(side+"elbow",V2(s*212,273))}
            let wrist=V2(s*span,178)
            if !(41...43).contains(tick) {mark(side+"wrist",wrist)}
            if tick<=28 || tick>=44 {
                ends.hands[i] = .init(points:fan.map{center+wrist+V2(-s*$0.x,$0.y)})
            }
        }
        session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:1+Double(tick)/30,personCount:1,
                                 joints:joints,extremities:ends))
        guard let rig=session.exposure.rig else {fatalError("Lost lower rib crop")}
        for i in 0...1 {
            let s:Float=i==0 ? -1:1
            let upper=rig.transforms[10+i],lower=rig.transforms[12+i],palm=rig.transforms[14+i]
            precondition(upper.active && lower.active && palm.active,"Lost arm below frame at tick \(tick)")
            let gh=Rig.glenohumeral[i],e=CameraPoint(s*212,-69,1040),w=EndAtlas.wrist[i]
            let shoulder=upper.camera(gh,rig.scale),elbow=upper.camera(e,rig.scale),wrist=lower.camera(w,rig.scale)
            let gap=max(simd_distance(shoulder,rig.transforms[28+i].camera(gh,rig.scale)),
                        simd_distance(elbow,lower.camera(e,rig.scale)),simd_distance(wrist,palm.camera(w,rig.scale)))
            let error=simd_distance(V2(wrist.x,wrist.y),center+V2(s*span,178))
            let step=prior[i].map{max(simd_distance(elbow,$0.0),simd_distance(wrist,$0.1))} ?? 0
            worst=simd_max(worst,V4(gap,error,step,shoulder.z-wrist.z))
            prior[i]=(elbow,wrist)
            precondition(elbow.y>wrist.y+40 && wrist.y>shoulder.y && rig.reach[i].y<1.2,
                         "Lower-rib reach mistaken for a palm extended toward the lens")
        }
    }
    print("Lower ribs • peak gap, wrist error, 3D step, forward depth",worst)
    precondition(worst.x<0.02 && worst.y<12 && worst.z<36 && worst.w<320,
                 "Cropped arm detached, froze or changed depth abruptly")
}

// A hand can also move the detector's shoulder marker independently of
// the silhouette. Alternate a broad false detection with the clear width,
// then advance and shrug with the fingers still crossing the cap.
func checkCoveredShoulder() {
    let center=V2(640,445),size=V2(1280,720)
    for sign:Float in [-1,1] {
        let session=Session()
        session.transition(.live)
        defer {session.transition(.off)}
        session.plate = .bones
        let i=sign<0 ? 0:1
        var tick=0
        func sample(_ hidden:Bool,_ shift:Float=0,_ zoom:Float=1,_ shrug:Float=0)->V4 {
            tick+=1
            var marks=[String:Landmark]()
            func mark(_ name:String,_ p:V2) {
                let v=(center+p*zoom)/size
                marks[name]=Landmark(x:Double(v.x),y:Double(v.y),confidence:0.97)
            }
            var ends=ExtremityPose()
            for s:Float in [-1,1] {
                let key=s<0 ? "right_":"left_"
                mark(key+"shoulder",V2(s*(160+(s==sign ? shift:0)),s==sign ? -shrug:0))
                mark(key+"eye",V2(32*s,-204))
                mark(key+"elbow",V2(280*s,155))
            }
            mark("nose",V2(0,-172))
            if hidden {
                var points=[V2?](repeating:nil,count:21)
                points[0]=center+V2(sign*282,46)*zoom
                for d in 1...4 {
                    for j in 1...4 {
                        let p=V2(sign*Float(226-22*j),Float(20*d-55))
                        points[4*d+j]=center+p*zoom
                    }
                }
                ends.hands[i] = .init(points:points)
            }
            let eyes=center+V2(0,-204)*zoom,dx=V2(32*zoom,0)
            let face=FaceFit(leftEye:eyes+dx,rightEye:eyes-dx,chin:eyes+V2(0,104)*zoom,yaw:0,pitch:0)
            let f=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,personCount:1,joints:marks,face:shift>0 ? nil:face,extremities:ends)
            session.accept(f)
            let rig=session.exposure.rig!
            let pivot=rig.transforms[0].point(0,1315)
            return V4(320*rig.scale,pivot.x,rig.guides[i].x,rig.guides[i].y)
        }
        for _ in 0..<15 {_=sample(false)}
        let rest=sample(false)
        var drift=V4.zero
        for frame in 0..<60 {
            drift=simd_max(drift,simd_abs(sample(true,frame%12<6 ? 44:0)-rest))
        }
        var approach=rest
        for step in 1...30 {approach=sample(true,0,1+Float(step)/120)}
        for _ in 0..<8 {approach=sample(true,0,1.25)}
        var lifted=approach
        for _ in 0..<18 {lifted=sample(true,0,1.25,32)}
        print("Finger crossing",sign,"rest",rest,"drift",drift,"approach",approach.x/rest.x,"shrug",approach.w-lifted.w)
        precondition(drift.max()<3,"Fingers moved the shoulder fit")
        precondition(abs(approach.x/rest.x-1.25)<0.03,"Covered shoulder blocked approach")
        precondition(approach.w-lifted.w>30,"Covered shoulder blocked a real shrug")
    }
}

// Switch shirts in a desk crop with identical shoulder and face landmarks.
// Check the rib cage and the guide independently, including reacquisition.
func checkShirtRange() {
    let camera=ScanChecks.base,front=ScanChecks.fixture(yaw:0,shoulders:142)
    let face=FaceFit(leftEye:V2(669,230),rightEye:V2(611,230),chin:V2(640,326),yaw:0,pitch:0)
    func shirt(_ width:Int)->CVPixelBuffer {
        let mask=ScanChecks.buffer(1280,720,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
        defer {CVPixelBufferUnlockBaseAddress(mask,[])}
        let row=CVPixelBufferGetBytesPerRow(mask)
        let bytes=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
        memset(bytes,0,row*720)
        for y in 146..<369 {memset(bytes+y*row+584,255,112)}
        for y in 369..<720 {memset(bytes+y*row+640-width/2,255,width)}
        return mask
    }
    let normal=shirt(406),loose=shirt(436),tight=shirt(382)
    for calibrated in [false,true] {
        let mac=Session()
        mac.guides=true
        mac.plate = .bones
        mac.transition(.live)
        defer {mac.transition(.off)}
        var tick=0
        func stamp()->Double {tick+=1;return Double(tick)/30}
        if calibrated {
            for frame in 0..<55 {
                if frame==5 {mac.calibrate(frontOnly:true)}
                mac.accept(PoseFrame(pixelBuffer:camera,time:stamp(),personCount:1,joints:front.joints,
                                     mask:front.mask,face:front.face,head:front.head))
            }
            precondition(mac.calibrated)
            mac.reset()
        }
        func sample(_ mask:CVPixelBuffer,_ confidence:Double=0.98,frames:Int=1)->V2 {
            func mark(_ x:Double,_ c:Double=0.98)->Landmark {
                Landmark(x:x/1280,y:420.0/720,confidence:c)
            }
            let joints=["neck":mark(640),"left_shoulder":mark(790,confidence),"right_shoulder":mark(490)]
            for _ in 0..<frames {
                mac.accept(PoseFrame(pixelBuffer:camera,time:stamp(),personCount:1,joints:joints,
                                     mask:mask,face:face))
            }
            guard let ribs=mac.exposure.rig?.transforms[0],ribs.active,
                  let scale=mac.guideReading?.scale else {fatalError("Lost cropped chest")}
            return V2(simd_distance(ribs.point(-120,1160),ribs.point(120,1160)),scale)
        }
        let rest=sample(normal,frames:30)
        var weak=V2.zero,gap=V2.zero
        for mask in [loose,tight] {
            for _ in 0..<30 {weak=simd_max(weak,simd_abs(sample(mask,0.39)/rest-1))}
        }
        for mask in [loose,tight] {
            for _ in 0..<18 {
                mac.accept(PoseFrame(pixelBuffer:camera,time:stamp(),personCount:0,joints:[:]))
            }
            for _ in 0..<20 {gap=simd_max(gap,simd_abs(sample(mask)/rest-1))}
        }
        print("Shirt width • calibrated",calibrated,"rib and guide drift, weak",weak,"gap",gap)
        precondition(max(weak.max(),gap.max())<0.02,"Clothing width changed the skeleton")
    }
}

import CoreVideo
import Foundation

// A real paired, stationary scan with a bulky waist outline followed by a
// sweep in fitted clothing. The two views have different image scales.
func checkTurnScan() {
    let rad=Float.pi/180, macSpan:Float=142, phoneSpan:Float=92
    let waist:Float=0.82,depth:Float=0.62
    func frame(_ f:PoseFrame,_ time:Double,people:Int=1)->PoseFrame {
        PoseFrame(pixelBuffer:f.pixelBuffer,time:time,personCount:people,joints:f.joints,
                  mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
    }
    func initial(_ offset:Float)->ScanShape {
        func fit(_ f:PoseFrame,_ span:Float,_ angle:Float)->TrackingFit {
            let p=Projection(origin:V2(640,153),right:V2(span/320,0),down:V2(0,span/320))
            return TrackingFit(projection:p,joints:f.joints,yaw:angle,partial:false,
                               bridging:false,opacity:1,face:f.face,head:f.head)
        }
        let a=ScanChecks.fixture(yaw:0,waist:0.91,depth:0.69,shoulders:macSpan)
        let b=ScanChecks.fixture(yaw:offset,waist:0.91,depth:0.69,shoulders:phoneSpan)
        let mac=fit(a,macSpan,0),phone=fit(b,phoneSpan,offset)
        var scan=BodyScan(frontOnly:false,paired:true)
        for i in 0..<32 {
            let t=1+Double(i)/20
            if let result=scan.consume(frame(a,t),tracked:mac,sideFrame:frame(b,t-0.02),sideFit:phone) {
                precondition(result.shape.valid && result.shape.sideViews>0)
                return result.shape
            }
        }
        fatalError("Paired initial scan did not complete at \(offset/rad)°")
    }

    // At 20 Hz, sweep 22° per second. Reuse the same silhouette for repeated
    // angles, but each sample has an independent pair of camera timestamps.
    let outward=(0..<50).map {Int((Double($0)*0.55).rounded())*2}
    let back=Array(outward.reversed())
    let straight=Array(repeating:0,count:16)
    let path=straight+outward+back+(outward+back).map{ -$0 }+straight
    var front=[Int:PoseFrame]()
    for placement in [75,-75,90,-90] {
        let offset=Float(placement)*rad
        let prior=initial(offset)
        let guess=Float(placement+(placement>0 ? 7:-7))*rad
        let start=TurnScan(shape:prior,offset:guess)
        var side=[Int:PoseFrame]()
        func sample(_ angle:Int,_ t:Double)->(PoseFrame,PoseFrame) {
            if front[angle]==nil {
                front[angle]=ScanChecks.fixture(yaw:Float(angle)*rad,waist:waist,depth:depth,shoulders:macSpan)
            }
            if side[angle]==nil {
                side[angle]=ScanChecks.fixture(yaw:Float(angle+placement)*rad,waist:waist,depth:depth,shoulders:phoneSpan)
            }
            return (frame(front[angle]!,t),frame(side[angle]!,t-0.02))
        }
        var scan=start
        var result:(shape:ScanShape,offset:Float)?
        for (i,angle) in path.enumerated() {
            let (a,b)=sample(placement>0 ? angle:-angle,4+Double(i)/20)
            result=scan.observe(a,b)
            precondition(!scan.failed && (0...1).contains(scan.progress),"Sweep failed at \(placement)° #\(i)")
            if result != nil {break}
            let progress=scan.progress
            precondition(scan.observe(a,b)==nil && scan.progress==progress,"Duplicate pair advanced scan")
        }
        guard let result else {fatalError("Incomplete sweep at \(placement)° · \(scan.stage) \(scan.progress)")}
        let band=result.shape.bands[17],seed=prior.bands[17]
        let error=abs(result.offset-offset)/rad
        print("Turn scan",placement,"offset error",error,"waist",seed.z,seed.w,"→",band.z,band.w)
        precondition(result.shape.valid && error<2,"Sweep missed signed camera offset")
        precondition(abs(band.z-waist)<0.04 && abs(band.w-depth)<0.04 &&
                     abs(band.z-waist)<abs(seed.z-waist) && abs(band.w-depth)<abs(seed.w-depth),
                     "Oblique silhouettes must improve both waist diameters")
        if abs(placement)==75 {checkSweepProfile(prior,offset:offset,sample:sample)}
        guard placement==75 else {continue}
        checkSweepEvidence(prior,offset:offset,path:path,sample:sample)

        var reused=start
        let (m,p)=sample(0,4)
        precondition(reused.observe(m,p)==nil && reused.progress>0)
        let progress=reused.progress
        precondition(reused.observe(frame(m,4.05),p)==nil && reused.progress==progress,
                     "A fresh Mac timestamp must not count the same phone frame twice")

        var stale=start,noMask=start,oneSided=start,still=start
        var calibrated=TurnScan(shape:result.shape,offset:offset)
        var repeatOffset:Float?
        for (i,angle) in path.enumerated() {
            let t=4+Double(i)/20
            let (u,v)=sample(angle,t)
            if let repeated=calibrated.observe(u,v) {repeatOffset=repeated.offset}
            let (a,b)=sample(abs(angle),t)
            precondition(oneSided.observe(a,b)==nil,"One side alone finished a sweep")
            let (x,y)=sample(0,t)
            precondition(still.observe(x,y)==nil,"Standing still finished a sweep")
            precondition(stale.observe(a,frame(b,t-0.3))==nil,"Stale pair used")
            var missing=b
            missing.mask=nil
            precondition(noMask.observe(a,missing)==nil,"Missing phone mask accepted")
        }
        precondition(repeatOffset==offset,"Repeat sweep changed an accurate offset")
        precondition(stale.progress==0 && stale.issue=="Timing")
        precondition(noMask.progress==0 && noMask.issue=="Outline")
        precondition(still.coverage==[0,0,0,1,0,0,0] && still.issue==nil,
                     "Valid stationary evidence should fill just the center bin")
        let (a,b)=sample(0,50)
        precondition(still.observe(a,b)==nil && still.failed && still.issue=="Coverage",
                     "A stationary timeout should identify insufficient angular coverage")
        precondition(stale.observe(a,b)==nil && stale.failed && stale.issue=="Timing",
                     "A timeout after persistent skew must retain the timing diagnosis")
        precondition(oneSided.observe(frame(a,16),frame(b,16,people:2))==nil &&
                     oneSided.failed && oneSided.issue=="Multiple",
                     "Second subject must abort a partial sweep")
    }
    checkSweepAdvice()
}

private func checkSweepProfile(_ shape:ScanShape,offset:Float,
                               sample:(Int,Double)->(PoseFrame,PoseFrame)) {
    let sign=offset>0 ? 1:-1
    func occlude(_ f:PoseFrame,_ name:String="left_hip",weak:Bool=false)->PoseFrame {
        var joints=f.joints
        let p=joints.removeValue(forKey:name)!
        if weak {joints[name]=Landmark(x:p.x,y:p.y,confidence:0.12)}
        return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:joints,mask:f.mask)
    }
    // At +75° the phone looks almost straight across the hips at the
    // 18° target. Only two of the four pairs have both hips in both views.
    let start=TurnScan(shape:shape,offset:offset)
    var scan=start
    var result:(shape:ScanShape,offset:Float)?
    var tick=0
    for angle in [0,18,29,45,-18,-29,-45,0] {
        for i in 0..<(angle==18 ? 4:10) {
            let (m,p)=sample(sign*angle,10+Double(tick)/20)
            tick+=1
            let phone=angle==18 && i%2==1 ? occlude(p,i==1 ? "left_hip":"right_hip",weak:i==3):p
            if let r=scan.observe(m,phone) {result=r; break}
        }
    }
    guard let result else {fatalError("Brief profile overlap stalled the sweep")}
    let waist=result.shape.bands[17]
    precondition(result.offset==offset && abs(waist.z-0.82)<0.04 && abs(waist.w-0.62)<0.04)

    var anchored=start
    let (m,p)=sample(sign*18,20)
    _=anchored.observe(m,p)
    let (a,b)=sample(sign*18,20.08)
    func refused(_ mac:PoseFrame,_ phone:PoseFrame,_ reason:String) {
        var test=anchored
        precondition(test.observe(mac,phone)==nil && test.issue==reason && test.coverage==anchored.coverage)
    }
    refused(occlude(a),b,"Hips")
    refused(occlude(a),occlude(b),"Hips")
    refused(a,occlude(occlude(b),"right_hip"),"Hips")
    let (late,stale)=sample(sign*18,20.8)
    refused(late,occlude(stale),"Hips")
    var lost=occlude(b)
    lost.mask=nil
    refused(a,lost,"Outline")
    // Keep the waist and upper torso visible but remove the silhouette
    // just above the hip. A hallucinated remaining point must not count.
    let cropped=ScanChecks.fixture(yaw:offset+Float(sign*18) * .pi/180,shoulders:92).mask!
    precondition(CVPixelBufferLockBaseAddress(cropped,[])==0)
    let stride=CVPixelBufferGetBytesPerRow(cropped),cut=Int((153+1.40*92)/2)
    memset(CVPixelBufferGetBaseAddress(cropped)!+cut*stride,0,(CVPixelBufferGetHeight(cropped)-cut)*stride)
    CVPixelBufferUnlockBaseAddress(cropped,[])
    lost.mask=cropped
    refused(a,lost,"Outline")
    var twist=a.joints
    twist["left_hip"]=twist["right_hip"]
    refused(PoseFrame(pixelBuffer:a.pixelBuffer,time:a.time,personCount:1,joints:twist,mask:a.mask),
            occlude(b),"Twist")
    // Even an uninterrupted silhouette cannot replace both measured
    // pairs needed for independent training and verification in each bin.
    for tick in 1...10 {
        let (m,p)=sample(sign*18,20+Double(tick)/20)
        _=anchored.observe(m,occlude(p))
    }
    precondition(anchored.coverage[3+sign]==0.75 && anchored.issue=="Hips")
    print("PASS profile overlap",sign,"sweep offset",result.offset,"waist",waist.z,waist.w)
}

private func checkSweepAdvice() {
    var guide=SweepGuide()
    var cues=[SweepCue]()
    for tick in 0..<400 {
        let fault=tick%100<70 ? "Hips":"Shoulders"
        let center=tick<180 ? 0.0:0.25
        if let cue=guide.update(time:Double(tick)/20,coverage:[0,0,0,center,0,0,0],
                                yaw:nil,fault:fault,busy:false) {cues.append(cue)}
    }
    print("Sweep stall prompts",cues.map{$0.rawValue})
    precondition(cues == [.hips])
    precondition(guide.update(time:20,coverage:[0,0,0,1,0,0,0],yaw:0,fault:nil,busy:false) == .left)
    precondition(guide.update(time:24,coverage:[0,0,0,1,0,0,0],yaw:0,fault:"Hips",busy:false) == .hips)
}

private func checkSweepEvidence(_ shape:ScanShape,offset:Float,path:[Int],
                                sample:(Int,Double)->(PoseFrame,PoseFrame)) {
    let start=TurnScan(shape:shape,offset:offset)
    var scan=start
    for i in 0..<15 {
        let (a,b)=sample(-45,4+Double(i)/20)
        precondition(scan.observe(a,b)==nil)
    }
    let plateau=scan.coverage
    precondition(plateau==[1,0,0,0,0,0,0] && scan.issue==nil &&
                 abs((scan.yaw ?? 0) + .pi/4)<0.04,"A filled bin is not a tracking failure")
    for (i,missing) in [("shoulder","Shoulders"),("hip","Hips")].enumerated() {
        let (a,b)=sample(45,5+Double(i)/10)
        let joints=b.joints.filter{!$0.key.hasSuffix(missing.0)}
        let phone=PoseFrame(pixelBuffer:b.pixelBuffer,time:b.time,personCount:1,joints:joints,mask:b.mask)
        precondition(scan.observe(a,phone)==nil && scan.coverage==plateau && scan.issue==missing.1,
                     "Missing \(missing.0) must explain the pause without advancing coverage")
    }
    let (a,b)=sample(45,5.2)
    precondition(scan.observe(a,b)==nil && scan.issue==nil && scan.coverage[6]>0 &&
                 abs((scan.yaw ?? 0) - .pi/4)<0.04,"Recovery must update yaw and clear the issue")

    // The fixture is 1280x720 with a half-size matte. A cut at 0.84
    // shoulder spans below the shoulder line lies between bands 15 and 16.
    // Keep complementary sets of bands in the two cameras. No row is ever
    // measured simultaneously, but both see every row at multiple angles.
    func partial(_ f:PoseFrame,span:Int,upper:Bool,tick:Int)->PoseFrame {
        let src=f.mask!,dest=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(src,.readOnly)==0 && CVPixelBufferLockBaseAddress(dest,[])==0)
        let cut=Int((153+0.84*Double(span))/2)
        for row in 0..<360 {
            let out=CVPixelBufferGetBaseAddress(dest)!+row*CVPixelBufferGetBytesPerRow(dest)
            if (row<cut)==upper {
                memcpy(out,CVPixelBufferGetBaseAddress(src)!+row*CVPixelBufferGetBytesPerRow(src),640)
            } else {memset(out,0,640)}
        }
        CVPixelBufferUnlockBaseAddress(dest,[])
        CVPixelBufferUnlockBaseAddress(src,.readOnly)
        var joints=f.joints
        for (i,key) in ["left_shoulder","right_shoulder","left_hip","right_hip"].enumerated() {
            let p=joints[key]!
            let dx=1.3*sin(Double(tick)*1.39+Double(span)+Double(i/2))*(i%2==0 ? 1.0:-1.0)
            joints[key]=Landmark(x:p.x+dx/Double(f.width),y:p.y,confidence:p.confidence)
        }
        return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:joints,mask:dest)
    }
    // A false foreground strip is wide enough for reliable edge detection
    // but irreconcilable with the measured body, even with perfect joints.
    func strip(_ span:Int)->CVPixelBuffer {
        let mask=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
        for row in 0..<360 {
            let p=CVPixelBufferGetBaseAddress(mask)!+row*CVPixelBufferGetBytesPerRow(mask)
            memset(p,0,640)
            memset(p+320-span/10,255,span/5)
        }
        CVPixelBufferUnlockBaseAddress(mask,[])
        return mask
    }
    let front=strip(142),side=strip(92)
    var bad=start,noisy=start,full=false,recovered:ScanShape?
    for (i,angle) in path.enumerated() {
        var (m,p)=sample(angle,6+Double(i)/20)
        if recovered==nil {
            let upper=i%7<3
            let u=partial(m,span:142,upper:upper,tick:i)
            let v=partial(p,span:92,upper:!upper,tick:i)
            recovered=noisy.observe(u,v)?.shape
        }
        if !bad.failed {
            m.mask=front
            p.mask=side
            precondition(bad.observe(m,p)==nil,"Impossible silhouettes produced a saved fit")
            if bad.coverage.count==7 && bad.coverage.allSatisfy({$0==1}) {full=true}
        }
    }
    precondition(full && bad.failed && bad.issue=="Geometry",
                 "Expected rejection after a complete sweep, got \(bad.issue ?? bad.stage), full \(full)")
    guard let fit=recovered,fit.valid else {fatalError("Partial rows failed · \(noisy.issue ?? noisy.stage)")}
    let band=fit.bands[17]
    precondition(abs(band.z-0.82)<0.04 && abs(band.w-0.62)<0.04,
                 "Complementary views must retain waist width and thickness")
    print("Turn scan partial rows",band.z,band.w,"inconsistent outline",bad.issue ?? "")
}

#if TURN_SCAN_MAIN
@main enum TurnScanChecks {
    static func main() {checkTurnScan()}
}
#endif

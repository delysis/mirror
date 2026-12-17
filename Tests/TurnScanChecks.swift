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
        guard placement==75 else {continue}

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
        precondition(stale.progress==0 && noMask.progress==0)
        let (a,b)=sample(0,50)
        precondition(still.observe(a,b)==nil && still.failed,"Stationary scan failed to time out")
        precondition(oneSided.observe(frame(a,16),frame(b,16,people:2))==nil && oneSided.failed,
                     "Second subject must abort a partial sweep")
    }
}

#if TURN_SCAN_MAIN
@main enum TurnScanChecks {
    static func main() {checkTurnScan()}
}
#endif

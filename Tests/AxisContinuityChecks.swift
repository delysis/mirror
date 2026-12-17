import Foundation

// Slide an eleven-frame failure across a turn past the rear. In particular,
// one view can have *exactly* coincident joints as the other swaps labels.
func checkAxisContinuity() {
    let rad=Float.pi/180,spans=V2(142,92)
    let body=Trunk(center:.zero,chestRoll:0,chestYaw:0,pitch:0,hipRoll:0,hipYaw:0,
                   hipScale:1,waist:0,spineLength:503,depth:[],support:1)
    func fit(_ span:Float,_ yaw:Float)->TrackingFit {
        let p=Projection(origin:V2(640,153),right:V2(span/320,0),down:V2(0,span/320))
        return TrackingFit(projection:p,joints:[:],yaw:yaw,partial:false,bridging:false,
                           opacity:1,face:nil,head:nil)
    }
    func axes(_ x:Float,_ width:Float,_ tick:Int)->BodyAxes {
        var joints=[String:Landmark]()
        for sign:Float in [-1,1] {
            let name=sign>0 ? "left_":"right_"
            let dx=Double(sign*x*width)/1280
            joints[name+"shoulder"]=Landmark(x:0.5+0.50*dx,y:0.2,confidence:0.94)
            joints[name+"hip"]=Landmark(x:0.5+0.27*dx,y:0.2+Double(width)/480,confidence:0.94)
        }
        return BodyAxes(PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,
                                  personCount:1,joints:joints))
    }
    typealias Pair=(BodyAxes,BodyAxes)
    var worst=V2.zero,runs=0
    for placement:Float in [-90,-75,75,90] {
        let offset=placement*rad
        var seed=PairedPose()
        for tick in 1...21 {
            let a=axes(1,spans.x,tick),b=axes(cos(offset),spans.y,tick)
            if tick<=5 {seed.calibrate(a,b,front:fit(spans.x,0),side:fit(spans.y,offset))}
            else {seed.update(a,b,widths:spans,hipRatio:0.54,body:body)}
        }
        precondition(seed.latest != nil)
        for direction:Float in [-1,1] {
            // Reuse the same input time series for each position of the window.
            var track=[(angle:Float,clean:Pair,swapped:Pair,invalid:Pair)]()
            for i in 0...116 {
                let yaw=direction*Float(2*i)*rad
                func pair(_ x:Float,_ z:Float)->Pair {
                    (axes(x,spans.x,i+22),axes(z,spans.y,i+22))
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

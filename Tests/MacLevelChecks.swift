import Foundation
import simd

/// Single Mac camera after the normal front, profile and return scan. Rotate
/// around the stationary hip so only the lifted landmark changes confidence.
func checkMacLevel() {
    let mac=Session(),span:Float=142,rad=Float.pi/180
    mac.transition(.live)
    defer {mac.transition(.off)}
    mac.plate = .bones; mac.stance=true; mac.guides=true
    let front=ScanChecks.fixture(yaw:0,shoulders:span)
    var tick=0
    func step(_ frame:PoseFrame,hips:Float=0,shoulders:Float=0,confidence:Double=0.94,
              depth:Float?=nil,depthTime:Double?=nil) {
        tick+=1
        let time=Double(tick)/30
        var joints=frame.joints
        let lifted:Float=hips<0 ? 1:-1
        for side:Float in [-1,1] {
            let name=side>0 ? "left_":"right_"
            for (part,a,d) in [("hip",hips*rad,(side+lifted)*0.27),("shoulder",shoulders*rad,side*0.5)] {
                let p=joints[name+part]!
                joints[name+part]=Landmark(x:p.x+Double((cos(a)-1)*d*span)/Double(frame.width),
                                           y:p.y+Double(sin(a)*d*span)/Double(frame.height),
                                           confidence:part=="hip" && side==lifted ? confidence:p.confidence)
            }
        }
        let spatial=depth.map{SpatialPose(shoulders:V2(640,153),hips:V2(640,366),spine:V2(640,260),
                     torsoYaw:0,pelvisYaw:0,pitch:0,roll:0,pelvisRoll:$0*rad,span:span,length:213,
                     quality:0.94,time:depthTime ?? time)}
        mac.accept(PoseFrame(pixelBuffer:frame.pixelBuffer,time:time,personCount:1,joints:joints,
                             mask:frame.mask,face:frame.face,head:frame.head,spatial:spatial))
    }
    for _ in 0..<18 {step(front)}
    mac.calibrate()
    for _ in 0..<55 {step(front)}
    for i in 1...13 {
        let frame=ScanChecks.fixture(yaw:Float(i)*0.111,shoulders:span)
        for _ in 0..<2 {step(frame)}
    }
    let side=ScanChecks.fixture(yaw:1.46,shoulders:span)
    for _ in 0..<65 {step(side)}
    for _ in 0..<80 {step(front)}
    precondition(mac.calibrated && mac.progress==nil && !mac.calibrationFailed)
    let rest=mac.exposure.rig!.scale
    func hold(_ hips:Float,confidence:Double=0.94,shoulders:Float=0,depth:Float?=nil)
        ->(sockets:Float,level:Float,yaw:Float) {
        for _ in 0..<15 {step(front)}
        for i in 1...36 {
            let t=min(Float(i)/12,1)
            step(front,hips:hips*t,shoulders:shoulders*t,confidence:confidence,depth:depth.map{$0*t})
        }
        let view=mac.exposure,rig=view.rig!,pelvis=rig.transforms[130]
        precondition(view.guides && !view.paired && pelvis.active && abs(rig.scale/rest-1)<0.03)
        let l=pelvis.point(87,811,y:-80),r=pelvis.point(-87,811,y:-80),line=l-r
        let strokes=view.checks(rig),indices=stride(from:0,to:strokes.count,by:2)
        let measured=confidence>=0.30
        for socket in [l,r] where measured {
            precondition(indices.contains {i in
                strokes[i+1].x==1 && simd_distance(V2(strokes[i].z,strokes[i].w),socket)<0.01
            },"Mac hip guide must terminate on its rendered socket")
        }
        let axis=indices.contains {i in
            let kind=strokes[i+1].x
            return (kind==0 || kind==4) && min(simd_distance(strokes[i],V4(r.x,r.y,l.x,l.y)),
                                              simd_distance(strokes[i],V4(l.x,l.y,r.x,r.y)))<0.01
        }
        let roll=atan2(line.y,line.x)/rad,level=mac.stanceReading.level.map{$0/rad}
        precondition(axis==measured,"Mac socket axis visibility at \(confidence) hip confidence")
        if measured {
            precondition(abs((level ?? .nan)-roll)<0.5,"Level \(String(describing:level)) vs socket roll \(roll)")
        } else {
            precondition(level==nil,"Low confidence hip should suppress Level")
        }
        return (roll,level ?? .nan,(mac.guideReading?.hips ?? .nan)/rad)
    }
    for degrees:Float in [-12,-5,-2,2,5,12] {
        for confidence in [0.94,0.30] {
            let a=hold(degrees,confidence:confidence)
            precondition(abs(a.sockets-degrees)<0.5 && abs(a.level-degrees)<0.5 && abs(a.yaw)<1,
                         "Mac hip lift \(degrees)° at \(confidence) confidence gave \(a)")
        }
    }
    let control=hold(0,shoulders:8)
    precondition(abs(control.sockets)<0.5 && abs(control.level)<0.5 && abs(control.yaw)<1)
    // The slower detector may reuse one bad sample across several video frames.
    for _ in 0..<15 {step(front)}
    let sample=Double(tick+1)/30
    for _ in 0..<4 {
        step(front,depth:12,depthTime:sample)
        let pelvis=mac.exposure.rig!.transforms[130]
        let line=pelvis.point(87,811,y:-80)-pelvis.point(-87,811,y:-80)
        precondition(abs(atan2(line.y,line.x)/rad)<1.5,"Repeated spatial sample counted as sustained lift")
    }
    let both=hold(12,depth:12)
    precondition(abs(both.sockets-12)<0.5 && abs(both.level-12)<0.5)
    // One flat detector should not erase a sustained, high quality lift.
    let flat3D=hold(12,depth:0),flat2D=hold(0,depth:12)
    precondition((8...13).contains(flat3D.sockets) && (8...13).contains(flat2D.sockets),
                 "Sustained lift, flat 3D \(flat3D), flat 2D \(flat2D)")
    _=hold(12,confidence:0.27)
    print("PASS Mac level ±2/5/12°, guide confidence, shoulder isolation, flat 3D \(flat3D.sockets)°, flat 2D \(flat2D.sockets)°")
}

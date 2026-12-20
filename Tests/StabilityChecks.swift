import CoreVideo
import Foundation
import simd

/// The image observations describe the true subject. Only the fitted projection
/// is corrupted, so holding every frame or trusting every fit must both fail.
@main enum StabilityChecks {
    static let size=V2(1280,800)
    static let camera:CVPixelBuffer = {
        var b:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,1280,800,kCVPixelFormatType_32BGRA,nil,&b)==kCVReturnSuccess)
        return b!
    }()
    static let ratio:Float=1.57
    static let scan=ScanShape(
        bands:Array(repeating:V4(1,1,1.10,0.71),count:33),
        limbs:Array(repeating:V4(1,0,0,1),count:12),frontViews:24,sideViews:18,
        headWidth:0.54,headHeight:0.72,headDepth:0.67,neckWidth:0.33,shoulderWidth:1.31,
        chestWidth:1.10,waistWidth:0.92,hipWidth:1.02,torsoLength:ratio,hipSpan:0.54)

    struct Replay {
        let yaw:Float
        var filter=Stability()
        var frame=0
        var side:Bool {yaw != 0}

        mutating func next(span:Float=190, error:Float=1, offset:Float=0,reach:Float=1)->Float {
            let origin=size*0.5+V2(offset,-span*0.45)
            let hip=origin+V2(0,ratio*span)
            var joints=[String:Landmark]()
            func mark(_ name:String,_ p:V2) {
                let q=p/size
                precondition((0...1).contains(q.x) && (0...1).contains(q.y))
                joints[name]=Landmark(x:Double(q.x),y:Double(q.y),confidence:0.96)
            }
            // At profile both pairs project to the same x. The station's
            // vertical torso baseline remains fully observable.
            let width:Float=side ? 0:span
            for sign:Float in [-1,1] {
                let key=sign<0 ? "right_":"left_"
                mark(key+"shoulder",origin+V2(sign*width*0.5*reach,0))
                mark(key+"hip",hip+V2(sign*width*0.27,0))
            }
            mark("neck",origin)
            mark("root",hip)
            let f=PoseFrame(pixelBuffer:camera,time:Double(frame)/30,personCount:1,joints:joints)
            let p=Projection(origin:origin,right:V2(span*error/320,0),down:(hip-origin)/503)
            let fit=TrackingFit(projection:p,joints:joints,yaw:yaw,partial:false,
                                bridging:false,opacity:1,face:nil,head:nil)
            guard let out=filter.update(f,fit:fit,shape:side || reach<1 ? scan:nil,side:side) else {
                fatalError("Lost single subject at frame \(frame)")
            }
            frame+=1
            precondition(out.opacity>0.9 && !out.bridging,"Strong observations turned into a hold")
            precondition(abs(out.yaw-yaw)<0.08,"Scale correction changed camera side")
            precondition(simd_distance(out.projection.origin,origin)<span*0.04,"Shoulder anchor drift")
            return simd_length(out.projection.right)*320
        }

        mutating func interrupt() {
            let f=PoseFrame(pixelBuffer:camera,time:Double(frame)/30,personCount:2,joints:[:])
            precondition(filter.update(f,fit:nil,shape:side ? scan:nil,side:side)==nil,
                         "Previous occupant remained visible")
            frame+=1
        }
    }

    static func run(_ yaw:Float) {
        var r=Replay(yaw:yaw)
        let rest:Float=190
        for _ in 0..<16 {_=r.next()}
        let spike=abs(r.next(error:1.67)/rest-1)
        precondition(spike<0.08,"Single bad frame changed apparent size")
        precondition(abs(r.next()/rest-1)<0.04,"Scale error persisted after the spike")
        var worst:Float=0,jump:Float=0,previous=rest
        for i in 0..<30 {
            let s=r.next(error:i.isMultiple(of:2) ? 0.63:1.58)
            worst=max(worst,abs(s/rest-1))
            jump=max(jump,abs(s-previous)/rest)
            previous=s
        }
        precondition(worst<0.10 && jump<0.09,"Alternating bad fits made the stationary subject pulse")

        var lag:Float=0
        for i in 1...72 {
            // Approach over 1.2 seconds and retreat over the same interval.
            let target=rest*(1.25-0.25*cos(Float.pi*Float(i)/36))
            let s=r.next(span:target)
            lag=max(lag,abs(s/target-1))
            precondition(abs(s/previous-1)<0.09,"Discontinuity during smooth distance change")
            if i==36 {precondition(s>rest*1.42,"Ignored a real approach")}
            previous=s
        }
        precondition(lag<0.09,"Filter lag during measured motion")
        for _ in 0..<8 {previous=r.next()}
        precondition(abs(previous/rest-1)<0.025,"Zoom stuck after a round trip")
        if yaw==0 {
            var shrink:Float=0
            for i in 0..<1800 {
                let reach:Float=i%180<120 ? 0.73:1
                let value=r.next(error:reach,reach:reach)
                shrink=max(shrink,abs(value/rest-1))
            }
            precondition(shrink<0.04,"Repeated overhead reaches shrank the calibrated body")
            print("One minute of overhead reaches, peak scale error",shrink)
        }
        r.interrupt()
        let fresh=r.next(span:285,offset:130)
        precondition(abs(fresh/285-1)<0.04,"New subject inherited old scale")
        print("yaw",yaw,"spike error",spike,"alternating error",worst,"largest jump",jump,"approach lag",lag)
    }

    // With the hips below the laptop crop, the incoming projection and
    // shoulder gap can be the same observation. Raising the arms moves both.
    static func cropped(_ calibrated:Bool) {
        var filter=Stability(),tick=0,drift=V2.zero,lag=V2.zero
        let origin=V2(640,470),rest:Float=312
        func sample(_ gap:Float,_ raised:Bool=false,zoom:Float=1,eyes:Bool=true,
                    sparse:Bool=false,weak:Bool=false)->V2 {
            let span=rest*zoom,width=span*gap,time=Double(tick)/30
            tick+=1
            var joints=[String:Landmark]()
            for sign:Float in [-1,1] {
                let name=sign<0 ? "right_":"left_"
                func mark(_ part:String,_ p:V2) {
                    let xy=(origin+p)/size
                    let weakShoulder=weak && sign<0 && part=="shoulder"
                    joints[name+part]=Landmark(x:Double(xy.x),y:Double(xy.y),confidence:weakShoulder ? 0.39:0.96)
                }
                if sparse {mark("eye",V2(sign*0.087,-0.6)*span)}
                mark("shoulder",V2(sign*width/2,0))
                mark("elbow",V2(sign*0.66,raised ? -0.68:0.62)*span)
            }
            let center=origin-V2(0,0.6*span),dx=V2(0.095*span,0)
            let face=eyes ? FaceFit(leftEye:center+dx,rightEye:center-dx,chin:origin-V2(0,0.31*span),
                                    yaw:0,pitch:0):nil
            let f=PoseFrame(pixelBuffer:camera,time:time,personCount:1,joints:joints,face:face)
            let q=Projection(origin:origin,right:V2(width/320,0),down:V2(0,width*ratio/503))
            let fit=TrackingFit(projection:q,joints:joints,yaw:0,partial:true,
                                bridging:false,opacity:1,face:face,head:nil)
            guard let result=filter.update(f,fit:fit,shape:calibrated ? scan:nil,side:false) else {
                fatalError("Lost cropped torso")
            }
            filter.accept(result,at:time)
            let p=result.projection
            return simd_abs(V2(simd_length(p.right)*320,simd_length(p.down)*503/ratio)/span-1)
        }
        for _ in 0..<18 {_=sample(1)}
        // Arms move in front of the trunk, below the shoulder caps. A
        // brief face loss, detector handoff or confidence dip must not
        // turn the change in shoulder spacing into a change in distance.
        for i in 0..<72 {
            let moving=i%12<6
            let gap:Float=moving ? (i%24<12 ? 1.15:0.83):1
            drift=simd_max(drift,sample(gap,eyes:!moving || i>=48,
                                        sparse:i>=24,weak:moving && i>=48))
        }
        for i in 0..<120 {
            let gap:Float=i<45 ? 0.72:i<70 ? 1.21:i<100 ? 0.84:1
            drift=simd_max(drift,sample(gap,i<70,eyes:!(20..<59).contains(i)))
        }
        for i in 1...90 {
            let zoom:Float=1.19-0.19*cos(Float(i)*Float.pi/45)
            lag=simd_max(lag,sample(1,zoom:zoom))
        }
        print("Cropped shoulder and torso • calibrated",calibrated,"arm drift",drift,"approach lag",lag)
        precondition(drift.max()<0.04,"Arm motion changed cropped torso size")
        precondition(lag.max()<0.06 && sample(1).max()<0.03,"Cropped approach stalled")
    }

    // A guest travels one shoulder width in a third of a second.
    // Weak continuation, a hold and the solo path keep the short cap.
    private static func checkGroupReturn() {
        let span:Float=160
        for mode in ["guest","weak","hold","solo","rejoin","ordinary"] {
            var filter=Stability()
            // A corrected ID may still have a bad center from the preceding
            // frame. Only the confirmed rejoin can spend the earlier gap.
            let quick=mode=="rejoin" || mode=="ordinary"
            for frame in [0,quick ? 1:10] {
                let x:Float=frame==0 ? 400:560
                let p=Projection(origin:V2(x,300),right:V2(span/320,0),down:V2(0,span*ratio/503))
                func point(_ u:Float)->Landmark {
                    Landmark(x:Double(u/size.x),y:Double(300/size.y),confidence:0.96)
                }
                let joints=["left_shoulder":point(x+span/2),"right_shoulder":point(x-span/2)]
                let f=PoseFrame(pixelBuffer:camera,time:Double(frame)/30,personCount:1,joints:joints)
                let fit=TrackingFit(projection:p,joints:joints,yaw:0,partial:false,
                                    bridging:mode=="hold" && frame>0,opacity:1,face:nil,head:nil)
                let recovery=frame>0 && mode != "ordinary" && mode != "guest" ? 1.0/3:0
                let guest=CrowdPose(id:2,joints:joints,recoveredAfter:recovery,partialMatch:mode=="weak" && frame>0)
                let out=filter.update(f,fit:fit,shape:nil,side:false,subject:mode=="solo" ? nil:guest)
                guard let center=out?.projection.origin.x else {preconditionFailure("Lost \(mode)")}
                if frame==0 || mode=="guest" {
                    precondition(abs(center-x)<1,"Stale guest center after crossing")
                } else if mode=="rejoin" {
                    precondition(abs(center-x)<=0.34*span && center<x,"Failed to settle the corrected group center")
                } else {
                    precondition(center<=400+0.46*span,"Unconfirmed \(mode) jumped after crossing")
                }
            }
        }
    }

    // The same first jump can be sustained travel or a detector spike.
    // Check both directions and keep the stationary second sample capped.
    private static func checkGroupTravel() {
        let span:Float=160
        for sign:Float in [-1,1] {
            for (waist,moving) in [("both",true),("both",false),("alternating",true),
                                   ("alternating",false),("conflict",true)] {
                var filter=Stability()
                for (frame,offset) in [Float(0),110,moving ? 168:110].enumerated() {
                    let x=600+sign*offset
                    let p=Projection(origin:V2(x,300),right:V2(span/320,0),down:V2(0,span*ratio/503))
                    func mark(_ dx:Float,_ dy:Float)->Landmark {
                        Landmark(x:Double((x+dx)/size.x),y:Double((300+dy)/size.y),confidence:0.96)
                    }
                    var joints=["left_shoulder":mark(80,0),"right_shoulder":mark(-80,0),
                                "left_hip":mark(46,span*ratio),"right_hip":mark(-46,span*ratio)]
                    if waist != "both" {
                        // A side change alone is as large as the true movement.
                        joints[frame==1 ? "left_hip":"right_hip"]=nil
                        joints["root"]=mark(waist=="conflict" ? 106:0,span*ratio)
                    }
                    let f=PoseFrame(pixelBuffer:camera,time:Double(frame)/30,personCount:1,joints:joints)
                    let fit=TrackingFit(projection:p,joints:joints,yaw:0,partial:false,
                                        bridging:false,opacity:1,face:nil,head:nil)
                    let guest=CrowdPose(id:2,joints:joints)
                    let out=filter.update(f,fit:fit,shape:nil,side:false,subject:guest)
                    guard let center=out?.projection.origin.x else {preconditionFailure("Lost walking guest")}
                    let distance=sign*(center-600)
                    if frame==2 && moving && waist != "conflict" {
                        precondition(distance>100 && distance<=121,"Guest outran center or snapped")
                    } else {
                        precondition(distance<=Float(frame)*25,"Unconfirmed jump moved the overlay")
                    }
                }
            }
        }
    }

    static func main() {
        precondition(scan.valid)
        checkGroupReturn()
        checkGroupTravel()
        run(0);run(.pi/2);run(-.pi/2)
        cropped(false);cropped(true)
        print("PASS front and bilateral side stability")
    }
}

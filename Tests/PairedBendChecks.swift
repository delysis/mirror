import Foundation
import simd

// A failed Sweep leaves the original paired calibration in effect. Reach
// forward over the Mac and look at it while the phone sees a long flank.
// No turn, lateral flexion, camera motion or change of body size.
func checkPairedBend() {
    typealias H=HathaChecks
    typealias P=H.P
    let front=H.Lens(yaw:0,range:1220,offset:P(0,-300,0))
    let cases:[(bearing:Float,lag:Float,peak:Float,loseAt:Float,narrowAt:Float?,oneHip:Bool)]=[
        (74,0.038,78,31,nil,false),
        (65,0.038,88,31,30,false),
        // The first bad pair arrives before the bend supplies a depth cue.
        (65,0.038,88,18,16,false),
        // The same reach with a later loss of the far shoulder. The
        // narrowed Mac span can now bias the paired heading before the
        // phone has to rely on the surviving flank.
        (65,0.038,88,52,30,false),
        (90,0.010,93,31,30,true),
        (103,0.038,93,31,30,true)
    ]
    var failures=[String]()
    for (bearing,lag,peak,loseAt,narrowAt,oneHip) in cases {
        for sign:Float in [-1,1] {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .bones
            mac.guides=true
            let side=H.Lens(yaw:sign*bearing*H.rad,range:1870,offset:P(0,-170,0))
            func pitch(_ t:Float)->Float {
                let u=clipped(min(t,4.8-t)/1.65,0,1)
                return peak*u*u*(3-2*u)
            }
            func body(_ t:Float)->[P] {
                let degrees=pitch(t),gain=degrees/peak
                let pose=H.Pose("Reach",874-gain*35,105*gain,degrees,5+62*gain)
                var m=H.mannequin(pose)
                // Keep looking up toward the Mac rather than at the floor.
                let eyes=(m[0]+m[1])*0.5+P(0,-203+gain*83,-72-gain*122)
                m[12]=eyes-P(30.5,0,0)
                m[13]=eyes+P(30.5,0,0)
                m[14]=eyes+P(0,30,-35)
                return m
            }
            func observe(_ lens:H.Lens,_ t:Float)->PoseFrame {
                let degrees=pitch(t),raw=lens.frame(body(t),Double(t+6),0,false)
                var joints=raw.joints
                let far=sign>0 ? "left_":"right_"
                if lens.yaw==0 {
                    precondition(raw.face != nil)
                    if degrees>28 {joints["right_hip"]=nil;joints["left_hip"]=nil}
                    if degrees>60 {joints[far+"shoulder"]=nil}
                    // While both arms reach toward the lens, the detector
                    // briefly reports the neck edges as shoulders. Leave
                    // the head, silhouette and other view untouched.
                    if let narrowAt,degrees>narrowAt && degrees<=60 {
                        for key in ["left_shoulder","right_shoulder"] {
                            let j=joints[key]!
                            joints[key]=Landmark(x:0.5+0.56*(j.x-0.5),y:j.y,confidence:j.confidence)
                        }
                    }
                } else {
                    if degrees>loseAt {joints[far+"shoulder"]=nil}
                    if oneHip && degrees>54 {joints[far+"hip"]=nil}
                }
                let optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
                return PoseFrame(pixelBuffer:raw.pixelBuffer,time:raw.time,personCount:1,joints:joints,mask:raw.mask,
                                 face:raw.face,head:lens.yaw==0 || degrees<30 ? raw.head:nil,optics:optics)
            }
            // Read the actual rendered spine guide, T1 through the sacrum.
            // Ensure that a missing segment cannot turn into a hip guide.
            func spine(_ exposure:Exposure)->[V2]? {
                guard exposure.opacity>0,let r=exposure.rig,(106...129).allSatisfy({r.transforms[$0].active}) else {return nil}
                let strokes=exposure.checks(r)
                var p=(7...23).map {V2(strokes[2*$0].x,strokes[2*$0].y)}
                p.append(V2(strokes[46].z,strokes[46].w))
                precondition(p.allSatisfy{$0.x.isFinite && $0.y.isFinite})
                return p
            }
            var missing=0,profiles=0
            var last:[V2]?,lastAngle:Float?,angleStep:Float=0
            var worst=V4.zero,held=V4.zero,rest=V4.zero
            var twist=P.zero
            for tick in -110...116 {
                let t=Float(tick)/20
                if !(-27 ... -8).contains(tick) {phone.accept(observe(side,t-lag))}
                mac.accept(observe(front,t))
                if tick == -94 {mac.calibrate()}
                if tick == -28 {precondition(mac.canSweep);mac.startSweep()}
                guard tick>=0 else {continue}
                precondition(mac.calibrated && mac.sweepFailure=="Timing")
                if mac.status=="Profile" && phone.status=="Profile" {profiles+=1}
                let main=mac.exposure
                guard let r=main.rig,let a=spine(main),let b=spine(phone.exposure(using:mac)) else {
                    missing+=1
                    last=nil
                    lastAngle=nil
                    continue
                }
                // A correct spinal chord can still hide an axial twist.
                // The reference bends about camera X, leaving the transverse
                // chest axis fixed even when the trunk is horizontal.
                let across=r.transforms[0].orientation(r.scale).act(P(1,0,0))
                let turn=acos(clipped(across.x,-1,1))/H.rad
                precondition(turn.isFinite)
                twist.x=max(twist.x,turn)
                if (40...60).contains(tick) {twist.y=max(twist.y,turn)}
                if tick>=106 {twist.z=max(twist.z,turn)}
                let m=body(t-lag),top=(m[0]+m[1])*0.5,bottom=(m[6]+m[7])*0.5
                // Proxy the upper and lower disc centers, respectively 51
                // and 98 mm superior to the shoulder and hip planes. Compare
                // projected chords, since a 65° camera sees a shorter reach.
                let up=simd_normalize(top-bottom)
                let neck=side.project(top+up*51),sacrum=side.project(bottom+up*98)
                let axis=b.first!-b.last!,truth=neck-sacrum
                let angle=atan2(simd_dot(perpendicular(truth),axis),simd_dot(truth,axis))/H.rad
                if let lastAngle {angleStep=max(angleStep,abs(angle-lastAngle))}
                lastAngle=angle
                let position=max(simd_distance(neck,b.first!),simd_distance(sacrum,b.last!))
                let lateral=a.map{abs($0.x-front.principal.x)}.max()!
                let jump=last.flatMap{zip($0,a).map{abs($0.x-$1.x)}.max()} ?? 0
                let error=V4(lateral,jump,abs(angle),position)
                worst=simd_max(worst,error)
                if (40...60).contains(tick) {held=simd_max(held,error)}
                if tick>=106 {rest=simd_max(rest,error)}
                last=a
            }
            print("Bend",sign*bearing,"drop at",loseAt,"missing",missing,"both Profile",profiles,
                  "front x and step px, side angle deg and position px",worst,
                  "side angle step error deg",angleStep,"hold",held,"return",rest,
                  "chest axis deg (all, hold, return)",twist)
            // At this resolution a 20 px lateral step is already about one
            // tenth of the upright shoulder width. Require tighter placement
            // when the frontal landmarks were never biased.
            if missing != 0 || twist.x>=25 || twist.y>=15 || twist.z>=4 ||
               worst.x >= (narrowAt == nil ? 24:36) || worst.y >= (narrowAt == nil ? 14:20) ||
               worst.z>=20 || angleStep>=10 || worst.w>=100 || held.x>=30 || held.w>=75 ||
               rest.x>=16 || rest.z>=4 || rest.w>=12 {
                failures.append("\(sign*bearing)° at \(loseAt)°")
            }
        }
    }
    precondition(failures.isEmpty,"Paired reach lost, twisted or displaced the spine at \(failures)")

    // Control for over-rejection. Keep looking at the Mac while the torso
    // really turns. The Mac loses hips and the phone loses a shoulder.
    let side=H.Lens(yaw:.pi/2,range:1870,offset:P(0,-170,0))
    for direction:Float in [-1,1] {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        func turn(_ t:Float)->simd_quatf {
            let u=clipped(min(t,1.65-t)/0.45,0,1)
            return simd_quatf(angle:-direction*62*u*u*(3-2*u)*H.rad,axis:P(0,1,0))
        }
        func observe(_ lens:H.Lens,_ t:Float)->PoseFrame {
            var m=H.mannequin(H.Pose("Turn",874,0,0,5))
            let q=turn(t)
            for j in 0..<12 {m[j]=q.act(m[j])}
            var f=lens.frame(m,Double(t+6),0,false)
            f.optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
            let hidden=lens.yaw==0 ? ["left_hip","right_hip"]:["left_shoulder"]
            return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,
                             joints:f.joints.filter{t<=0.08 || !hidden.contains($0.key)},
                             mask:f.mask,face:f.face,head:f.head,optics:f.optics)
        }
        var worst:Float=0
        for tick in -70...96 {
            let t=Float(tick)/20
            phone.accept(observe(side,t-0.008))
            mac.accept(observe(front,t))
            if tick == -56 {mac.calibrate()}
            guard tick>=0 else {continue}
            guard mac.calibrated,let r=mac.exposure.rig else {fatalError("Lost cropped turn")}
            guard (17...24).contains(tick) || tick>=90 else {continue}
            let x=P(1,0,0),across=r.transforms[0].orientation(r.scale).act(x)
            worst=max(worst,acos(clipped(simd_dot(across,turn(t).act(x)),-1,1))/H.rad)
        }
        print("Cropped turn",direction*62,"hold and return error deg",worst)
        precondition(worst<6,"A genuine turn was mistaken for a shoulder crop")
    }
}

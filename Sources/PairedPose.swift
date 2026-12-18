import Foundation
import simd

extension PoseFrame {
    // An inferred lens may belong to an earlier exposure. Keep its
    // original date and require the same pixel coordinate system.
    var compatibleOptics:CameraOptics? {
        guard let o=optics,o.size==V2(Float(width),Float(height)),
              abs(o.focal.y/o.focal.x-1)<0.03,(o.inferredAt ?? time)<=time else {return nil}
        return o
    }
}

/// Unmirrored image observations. Keep the sign of each anatomical baseline,
/// even when the left joint has crossed the right joint in the image.
struct BodyAxes {
    struct Axis {
        let middle:V2?
        let line:V2?
        let quality:Float
        var bearing:Float=0

        // In pinhole pixels, the signed width divided by the local span
        // is cos(yaw) − u sin(yaw), where u is the midpoint's x slope.
        // Multiplying by cos(atan(u)) makes this cos(yaw + bearing).
        // Leave the raw line intact for scale, crop and pitch measurements.
        func projection(_ width:Float)->V2? {
            guard let line,quality>0,width>0 else {return nil}
            return V2(line.x*cos(bearing),line.y)/width
        }
    }
    let chest,hip:Axis
    let time:Double
    let faceSpan:Float?
    let thighSpan:Float?
    // A visible near side is a longitudinal observation even when it
    // supplies no transverse baseline. Never synthesize a second joint.
    private let flank:(top:V2,bottom:V2,sign:Float)?
    private let optics:CameraOptics?
    // The same angular baseline spans fewer pixels on a wide lens. Retain
    // a pixel floor for noisy joints and the old gate on unknown cameras.
    var minimumSpan:Float {optics.map{clipped(35*$0.focal.x/910,26,35)} ?? 35}
    // A shoulder pair away from the optical centre spreads by parallax.
    // Remove the projected component of its depth before deciding if the
    // view can supply a profile. Use the observed flank as the local ruler.
    func profileAcross(_ yaw:Float,span:Float)->Float? {
        guard let optics,let p=chest.middle,let d=chest.line,span>minimumSpan,chest.quality>0.5 else {return nil}
        return d.x/span+sin(yaw)*(p.x-optics.center.x)/optics.focal.x
    }

    // A side hip outlier must not bend an upright measured front torso.
    // Project the proposed hip height including the change in depth from
    // shoulder to pelvis. Cropped hips cannot contradict a measurement.
    func allowsPitch(_ up:CameraPoint,length:Float)->Bool {
        guard hip.quality>0.5,let top=chest.middle,let bottom=hip.middle else {return true}
        let slope=optics.map{(bottom.y-$0.center.y)/$0.focal.y} ?? 0
        let aspect=optics.map{$0.focal.y/$0.focal.x} ?? 1
        let delta=length*aspect*(-up.y+slope*up.z)
        return abs(bottom.y-top.y-delta)<0.40*length
    }
    // Reconstruct the superior axis before limiting angular speed. In a
    // deep hinge the front vertical baseline vanishes and can even reverse.
    // The lateral camera still sees a signed, nearly full-length chord.
    static func hinge(front:BodyAxes?,side:BodyAxes,offset:Float,
                              spans:V2,ratio:Float,fitted:Bool)->CameraPoint? {
        guard let chord=side.profileChord(offset) else {return nil}
        let delta=chord.top-chord.bottom,span=simd_length(delta)
        guard abs(delta.x)>0.48*span else {return nil}
        let transverse=abs(side.chest.line?.x ?? 0)
        let ray=delta/span
        var x:Float=0
        if let f=front,let a=f.chest.middle,let b=f.hip.middle,
           min(f.chest.quality,f.hip.quality)>0.37 {
            x=clipped((a.x-b.x)/(spans.x*ratio),-0.60,0.60)
        }
        let z=(x*cos(offset)-ray.x)/sin(offset)
        let axis=simd_normalize(CameraPoint(x,ray.y,z))
        // A lagging scale can reject a whole side fit in a deep bend.
        // Recover only the direction, using a fresh, independently
        // corroborated profile. Never promote a held rig to a live one.
        if !fitted || transverse>0.63*spans.y || !(0.55...1.45).contains(span/(spans.y*ratio)) {
            guard let f=front,abs(f.time-side.time)<=0.09,
                  let baseline=f.chest.line,baseline.x>f.minimumSpan,
                  abs(baseline.y)<0.20*baseline.x,f.chest.quality>0.5,
                  abs(side.profileAcross(offset,span:span/ratio) ?? 1)<0.63,
                  abs(ray.x)>0.60,f.allowsPitch(axis,length:spans.x*ratio) else {return nil}
        }
        return axis
    }

    // The front lens measures the shoulders at a different range from
    // the pelvis during a fold. Account for the depth measured in profile
    // before interpreting a narrow hip line as a turn about the trunk.
    // Losing a frontal shoulder does not change the measured depth.
    func hipSpans(_ widths:V2,profile:BodyAxes,offset:Float,ratio:Float)->V2 {
        guard let optics,abs(time-profile.time)<=0.09,
              hip.quality>0.5,
              let up=Self.hinge(front:self,side:profile,offset:offset,
                                spans:widths,ratio:ratio,fitted:true),up.z<0,
              allowsPitch(up,length:widths.x*ratio) else {return widths}
        let depth = -up.z*widths.x*ratio/optics.focal.x
        return V2(widths.x/(1+depth),widths.y)
    }

    // A foreshortened shoulder span has two possible headings. Intersect
    // its image line with the plane normal to the measured trunk. Return
    // a camera-centred axis since this already removes perspective.
    func shoulders(normalTo up:CameraPoint,span:Float)->Axis {
        guard let line=chest.line,let center=chest.middle,abs(up.z)>0.35 else {return chest}
        let slope=optics.map{(center-$0.center)/$0.focal} ?? .zero
        let uv=V2(line.x,line.y*(optics.map{$0.focal.x/$0.focal.y} ?? 1))
        let vertical=V2(up.x,up.y)
        let denominator=up.z+simd_dot(vertical,slope)
        guard abs(denominator)>0.30,simd_length(uv)>minimumSpan else {return chest}
        let depth = -simd_dot(uv,vertical)/denominator
        let xy=uv+slope*depth
        return Axis(middle:center,line:xy*(span/hypot(simd_length(xy),depth)),quality:chest.quality)
    }

    // With only a profile, an element of the shoulder line running
    // along the measured trunk can be caused by foreshortening. Once
    // the trunk fills most of its length in the image that component
    // must be small. A conflicting pair cannot establish a new heading.
    func reliableProfile(_ offset:Float,span:Float)->Bool {
        guard let line=chest.line,let chord=profileChord(offset) else {return true}
        let d=chord.top-chord.bottom
        guard abs(d.x)>span else {return true}
        return abs(simd_dot(line,unit(d)))<0.55*span
    }

    // The nearer joint is displaced from the midline by its projected
    // half span, including perspective along that joint's own viewing ray.
    private func lateral(_ pixel:V2,yaw:Float)->V2 {
        let uv=optics.map{(pixel-$0.center)/$0.focal} ?? .zero
        return V2(cos(yaw),0)-sin(yaw)*uv
    }

    func profileChord(_ yaw:Float)->(top:V2,bottom:V2)? {
        guard abs(cos(yaw))<0.56 else {return nil}
        if let a=chest.middle,let b=hip.middle,min(chest.quality,hip.quality)>0.37 {
            return (a,b)
        }
        guard let flank else {return nil}
        let span=simd_distance(flank.top,flank.bottom)/1.55
        guard span>min(32,minimumSpan) else {return nil}
        func centered(_ p:V2,_ offset:Float)->V2 {
            p-flank.sign*(span*offset)*lateral(p,yaw:yaw)
        }
        return (chest.middle ?? centered(flank.top,0.5), hip.middle ?? centered(flank.bottom,0.27))
    }
    private static func point(_ frame:PoseFrame,_ name:String)->(V2,Float)? {
        guard frame.personCount==1,let j=frame.joints[name],j.confidence>=0.28,
              (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
        return (V2(Float(j.x)*Float(frame.width),Float(j.y)*Float(frame.height)),min(1,Float(j.confidence)))
    }

    // A cropped profile can still see the near shoulder and eye. During
    // a deep forward bend the head is level with the shoulders in front
    // and extends forward in profile. This can support the last measured
    // direction, but never establish a new bend or measure its pitch.
    func supportsBend(front:PoseFrame,side:PoseFrame,offset:Float)->Bool {
        guard abs(front.time-side.time)<0.09,abs(cos(offset))<0.56,
              hip.middle==nil,Self.point(front,"left_hip")==nil,Self.point(front,"right_hip")==nil,
              Self.point(side,"left_hip")==nil,Self.point(side,"right_hip")==nil,
              chest.quality>0.55,let span=chest.line,let top=chest.middle,
              span.x>minimumSpan,abs(span.y)<0.25*span.x,
              let l=Self.point(front,"left_eye"),let r=Self.point(front,"right_eye"),
              min(l.1,r.1)>0.5,l.0.x>r.0.x,
              abs((l.0.y+r.0.y)*0.5-top.y)<0.32*span.x else {return false}
        let near=offset<0 ? "left_":"right_"
        guard let eye=Self.point(side,near+"eye"),let shoulder=Self.point(side,near+"shoulder"),
              min(eye.1,shoulder.1)>0.5 else {return false}
        let delta=eye.0-shoulder.0
        let forward=delta.x*sin(offset)
        return forward>24 && abs(delta.y)<forward*0.55
    }

    private static func line(_ frame:PoseFrame,_ lens:CameraOptics?,_ part:String,_ center:String?=nil)->Axis {
        guard let l=point(frame,"left_"+part),let r=point(frame,"right_"+part) else {
            return Axis(middle:center.flatMap{point(frame,$0)?.0},line:nil,quality:0)
        }
        let mid=(l.0+r.0)*0.5
        let bearing=lens.map{atan2(mid.x-$0.center.x,$0.focal.x)} ?? 0
        return Axis(middle:mid,line:l.0-r.0,quality:min(l.1,r.1),bearing:bearing)
    }

    // A profile can hide both far torso joints during a neutral scan.
    // Measure each baseline against its own width in the front view.
    // The subject need not stand at a prescribed foot spacing.
    fileprivate func stanceAngle(_ mac:PoseFrame,_ phone:PoseFrame,side:BodyAxes,
                                  widths:V2,yaw:Float)->Float? {
        guard min(chest.quality,hip.quality)>0.6,let chest=chest.line,let pelvis=hip.line,
              abs(chest.y)<0.2*chest.x,abs(pelvis.y)<0.2*pelvis.x,
              let lens=side.optics,let optics else {return nil}
        let scale=widths.y/widths.x
        func bearing(_ part:String,_ front:Axis,quality:Float=0.6)->Float? {
            let b=Self.line(phone,lens,part)
            guard min(front.quality,b.quality)>quality,let u=front.line,let v=b.line,
                  u.x>max(24,0.30*widths.x),u.x<1.7*widths.x,
                  abs(u.y)<0.19*u.x,abs(v.y)<0.28*u.x*scale,
                  let ray=b.projection(u.x*scale),abs(ray.x)<0.64 else {return nil}
            return acos(ray.x)*copysign(1,yaw)-b.bearing
        }
        let near=yaw<0 ? "left_":"right_"
        let feet=Self.line(mac,optics,"ankle")
        guard let ankles=bearing("ankle",feet),
              let knee=Self.point(phone,near+"knee"),knee.1>0.6 else {return nil}
        var angle=ankles
        var votes:Float=1
        if let knees=bearing("knee",Self.line(mac,optics,"knee")) {
            guard abs(knees-ankles)<0.13 else {return nil}
            angle=(knees+ankles)*0.5
            votes+=1
        } else {
            guard phone.joints["left_knee"]==nil || phone.joints["right_knee"]==nil else {return nil}
        }
        if let flank=side.flank {
            // Staggered feet can turn both leg lines together. Check the
            // visible shoulder and hip before accepting their direction.
            let lever=(chest.x-pelvis.x)*0.5*scale
            let slope=(flank.top.x-lens.center.x)/lens.focal.x
            let expected=lever*(cos(angle)-sin(angle)*slope)
            let observed=(flank.top.x-flank.bottom.x)*flank.sign
            guard flank.sign*yaw<0,flank.bottom.y-flank.top.y>widths.y,
                  knee.0.y-flank.bottom.y>0.6*widths.y,lever>0.10*widths.y,
                  observed*expected>0,abs(observed-expected)<0.055*widths.y else {return nil}
        } else {
            // With no hip in profile, a relaxed pair of wrists can
            // corroborate the feet. A held hand can have confidence 0.63.
            let wrists=Self.line(mac,optics,"wrist")
            guard abs(mac.time-phone.time)<=0.08,
                  let shoulder=Self.point(phone,near+"shoulder"),shoulder.1>0.6,
                  knee.0.y-shoulder.0.y>1.6*widths.y,
                  let wrist=Self.point(phone,near+"wrist"),
                  wrist.0.y-shoulder.0.y>0.8*widths.y,wrist.0.y<knee.0.y,
                  let line=wrists.line,line.x>chest.x,
                  let hands=bearing("wrist",wrists,quality:0.7),abs(hands-angle)<0.13,
                  let d=feet.line,let mid=feet.middle,
                  let origin=hip.middle,mid.y-origin.y>widths.x else {return nil}
            // Wrists and feet can also stagger together. Intersect the
            // Mac ankle rays with an approximate level floor. On that
            // plane (X,Z) is proportional to (u/v,1/v) in normalized
            // pixels. Veto a large depth difference or a near-horizon
            // baseline. Camera pitch makes this unsuitable as a heading.
            // Measure vertical along the legs to tolerate modest camera
            // roll. The signed area on the right is rotation invariant.
            let down=unit(mid-origin),p=mid-optics.center
            guard simd_dot(p,down)>0.12*optics.focal.y,
                  abs(optics.focal.x*simd_dot(d,down))<0.25*(p.y*d.x-p.x*d.y) else {return nil}
            angle=(angle*votes+hands)/(votes+1)
            votes+=1
        }
        // These spans measure stance, which may turn a little relative
        // to the chest. Keep the profile prior as one independent vote.
        let estimate=yaw+(angle-yaw)*votes/(votes+1)
        return abs(cos(estimate))<0.54 ? estimate:nil
    }

    init(_ frame:PoseFrame,spatialLevel:Float?=nil) {
        let lens=frame.compatibleOptics.flatMap{frame.time-($0.inferredAt ?? frame.time)<=0.32 ? $0:nil}
        optics=lens
        func point(_ name:String)->(V2,Float)? {Self.point(frame,name)}
        chest=Self.line(frame,lens,"shoulder","neck")
        let observed=Self.line(frame,lens,"hip","root")
        // A confirmed frontal lift can replace a flattened vertical
        // component. Keep the measured center, signed width and confidence
        // for the turn solve. Never manufacture an absent hip pair.
        if let spatialLevel,let d=observed.line,d.x>0,abs(d.y)<0.06*d.x {
            hip=Axis(middle:observed.middle,line:V2(d.x,d.x*tan(spatialLevel)),quality:observed.quality,
                     bearing:observed.bearing)
        } else {hip=observed}
        var candidate:(V2,V2,Float)?
        for (key,sign) in [("left_",Float(1)),("right_",Float(-1))] {
            if let a=point(key+"shoulder"),let b=point(key+"hip"),min(a.1,b.1)>0.5 {
                candidate=(a.0,b.0,sign)
                break
            }
        }
        flank=candidate
        time=frame.time
        // Require two independent thigh detections. If one points down
        // the optical axis, the mean is no longer a distance witness.
        if let lh=point("left_hip"),let rh=point("right_hip"),
           let lk=point("left_knee"),let rk=point("right_knee"),
           min(lh.1,rh.1,lk.1,rk.1)>0.52 {
            let a=simd_distance(lh.0,lk.0),b=simd_distance(rh.0,rk.0)
            thighSpan=min(a,b)>32 && abs(a-b)<0.15*max(a,b) ? (a+b)*160/437:nil
        } else {thighSpan=nil}
        if let f=frame.face,abs(f.yaw)<0.48,abs(f.pitch)<0.42 {
            faceSpan=simd_distance(f.leftEye,f.rightEye)/cos(f.yaw)
        } else {faceSpan=nil}
    }

    // One camera has lost the pelvis. The other still has a measured
    // torso, and therefore an independent scale for its shoulder line.
    // Solve the unit-length constraint for this camera's inverse span r:
    // (x*r)^2 + (y*r)^2 + ((x*r*cos(offset)-b)/sin(offset))^2 = 1.
    // Do not divide by the fused yaw. That yaw already depends on our scale.
    func croppedFit(_ local:TrackingFit,other:BodyAxes,otherFit:TrackingFit,
                    offset:Float,yaw:Float,prior:Float?,ratio:Float)->TrackingFit {
        guard hip.middle==nil,let line=chest.line,other.hip.middle != nil,
              !local.bridging,!otherFit.bridging,abs(time-other.time)<=0.15 else {return local}
        var q=local.projection
        let raw=320*simd_length(q.right)
        let width=320*simd_length(otherFit.projection.right)
        guard raw>minimumSpan,width>other.minimumSpan else {return local}
        let c=cos(offset),s2=1-c*c
        var span=prior ?? raw
        if let second=other.chest.line,min(chest.quality,other.chest.quality)>0.39 {
            let b=second.x/width
            let a=line.x*line.x+s2*line.y*line.y
            let h=line.x*b*c
            let disc=h*h+a*(s2-b*b)
            // In profile the visible shoulder gap is nearly zero. Avoid
            // magnifying a pixel of noise into a large change in distance.
            if a>24*24,disc>0.16*a {
                let r=(h+sqrt(disc))/a
                if r>0,abs(line.x*r)>0.50,abs(line.y*r)<0.50 {
                    let estimate=1/r
                    span=clipped(estimate,span*0.84,span*1.19)
                }
            }
        }
        q.right *= span/raw
        q.down=unit(q.down)*(span*ratio/503)
        return TrackingFit(projection:q,joints:local.joints,yaw:yaw,partial:true,bridging:false,
                           opacity:local.opacity,face:local.face,head:local.head)
    }

    // In a forward fold both shoulder endpoints may remain visible even
    // when a frontal trunk fit disappears. Let profileChord decide whether
    // the angle supports a profile, including a single visible flank.
    // Require a long oblique trunk and check any visible transverse lines.
    func hingeSpan(profile:BodyAxes,offset:Float)->Float? {
        guard abs(time-profile.time)<0.12,
              chest.quality>0.52,
              let d=chest.line,d.x>36,abs(d.y)<0.28*d.x,
              let torso=profile.profileChord(offset) else {return nil}
        let chord=torso.top-torso.bottom,length=simd_length(chord)
        guard length>profile.minimumSpan*(60.0/35),abs(chord.x)>0.58*length else {return nil}
        if let gap=profile.chest.line,abs(gap.x/length*1.55-cos(offset))>0.24 {return nil}
        if let pelvic=hip.line,hip.quality>0.45,
           !(0.26...0.80).contains(pelvic.x/d.x) {return nil}
        return simd_length(d)
    }

    func folded(_ f:PoseFrame,local:TrackingFit?,span:Float,ratio:Float,yaw:Float)->TrackingFit? {
        guard let a=chest.middle,let d=chest.line else {return local}
        let u=unit(d)
        let p=Projection(origin:a,right:u*(span/320),down:perpendicular(u)*(span*ratio/503))
        return TrackingFit(projection:p,joints:f.joints,yaw:yaw,partial:true,bridging:false,
                           opacity:1,face:f.face,head:f.head)
    }

    // When both cameras see the shoulders descend to hip level, neither
    // the projected shoulder width nor the vertical trunk length is a
    // reliable scale. For orthogonal, equal-length axes in weak perspective
    // the larger singular value of their 2D projection retains that scale.
    private func foldScale(_ ratio:Float)->(span:Float,compression:Float)? {
        guard let optics,min(chest.quality,hip.quality)>0.55,
              let top=chest.middle,let bottom=hip.middle,let w=chest.line,let h=hip.line else {return nil}
        let d=perpendicular((bottom-top)/ratio)
        let span=0.5*(simd_length(w+d)+simd_length(w-d))
        // Near profile, the two lines lie on different viewing rays.
        // Their ratio is ill-conditioned even when both labels are correct.
        let slant=abs(top.x-bottom.x)/optics.focal.x
        let nearProfile=abs(w.x)<(0.20+slant)*span && abs(h.x)<0.20*span
        guard span>minimumSpan,abs(w.y)<max(0.25*span,0.55*abs(w.x)),
              nearProfile || (0.24...1.05).contains(h.x/w.x) else {return nil}
        let compression=clipped((1.26-(bottom.y-top.y)/span)/0.50,0,1)
        return (span,compression)
    }

    func obliqueFold(_ f:PoseFrame,_ partner:BodyAxes,ratio:Float,yaw:Float,offset:Float,phone:Bool,local:TrackingFit?,
                     prior:TrackingFit?,elapsed:Double)->TrackingFit? {
        guard abs(time-partner.time)<0.09,let here=foldScale(ratio),let there=partner.foldScale(ratio),
              let top=chest.middle else {return local}
        // Keep the frontal hinge solution when the side span agrees
        // with a forward reach, including parallax near the image edge.
        let side=phone ? self:partner
        let sideSpan=phone ? here.span:there.span
        // A profile can lose its upright fit even with four good joints.
        // Bridge with the paired scale and let it taper through recovery
        // instead of switching back at the first full local solution.
        let handoff=local == nil || (prior?.partial==true && local?.partial==false)
        guard let across=side.profileAcross(offset,span:sideSpan),
              handoff || abs(across-cos(offset))>0.10 else {return local}
        let compression=max(here.compression,there.compression)
        guard compression>0 else {return local}
        let blend=local?.bridging==false ? compression:1
        let current=local.map{simd_length($0.projection.right)*320} ?? here.span
        var span=current+(here.span-current)*blend
        if let prior,!prior.bridging,(0...0.13).contains(elapsed) {
            let previous=simd_length(prior.projection.right)*320
            guard previous>minimumSpan else {return local}
            let limit=Float(elapsed)*1.55
            span=previous*exp(clipped(log(span/previous),-limit,limit))
        }
        let p=Projection(origin:top,right:V2(span/320,0),down:V2(0,span*ratio/503))
        return TrackingFit(projection:p,joints:f.joints,yaw:yaw,partial:true,bridging:false,opacity:1,
                           face:f.face,head:f.head)
    }

    // The two monocular trackers switch roles during a turn. Use the
    // measured trunk length to transport scale and preserve a camera-right
    // basis through a zero or reversed shoulder gap, even if one fit drops.
    func registered(_ f:PoseFrame,_ local:TrackingFit?,ratio:Float,yaw:Float)->TrackingFit? {
        // With a single shoulder and no hip, ProfileTracker places its
        // filtered origin on the near joint. Apply the same midline
        // correction used with a full flank, keeping the filtered span.
        // TurnTracker also receives single-shoulder images, but already
        // centers its fit and supplies both joints, including the far one.
        if chest.middle==nil,hip.middle==nil,flank==nil,optics != nil,
           abs(cos(yaw))<0.56,let local,local.partial,!local.bridging,
           local.joints[sin(yaw)>0 ? "left_shoulder":"right_shoulder"]==nil,
           let shoulder=Self.point(f,sin(yaw)>0 ? "right_shoulder":"left_shoulder"),
           shoulder.1>0.6 {
            var q=local.projection
            let span=simd_length(q.right)*320
            if span>minimumSpan,simd_distance(q.origin,shoulder.0)<0.15*span {
                q.origin+=copysign(0.5*span,sin(yaw))*lateral(shoulder.0,yaw:yaw)
                return TrackingFit(projection:q,joints:local.joints,yaw:local.yaw,partial:true,
                                   bridging:false,opacity:local.opacity,face:local.face,head:local.head)
            }
        }
        let flank=profileChord(yaw)
        guard let a=chest.middle ?? flank?.top,let b=hip.middle ?? flank?.bottom,
              chest.line != nil || hip.line != nil || flank != nil,
              (1...2.2).contains(ratio) else {return local}
        let d=b-a, length=simd_length(d), width=length/ratio
        // A calibrated profile retains the full torso baseline through a
        // horizontal trunk and a forward fold. A short inverted detection
        // without both baselines is not evidence of a bend.
        let fold=abs(cos(yaw))<0.55 && abs(d.x)>length*0.56 &&
            flank != nil && (chest.line.map{abs($0.x)} ?? 0)<0.60*width
        guard width>minimumSpan,width<1.45*Float(min(f.width,f.height)),d.y>length*0.34 || fold else {return local}
        let observed=chest.line.map{abs($0.x)} ?? 0
        // A deep hinge toward this lens shortens the trunk in projection.
        // The broad, near-frontal shoulder pair is then the better baseline.
        if observed>width*1.21,abs(cos(yaw))>0.72 {return local}
        let k=local.map{simd_length($0.projection.right)*320} ?? width
        let span=width+clipped(k-width,-width*0.075,width*0.075)*0.33
        let roll=fold ? atan2(-d.x,d.y):clipped(atan2(-d.x,d.y),-1.20,1.20)
        let u=V2(cos(roll),sin(roll))
        var origin=a
        if let q=local?.projection,simd_distance(q.origin,a)<0.12*span {
            origin+=(q.origin-a)*0.42
        }
        let p=Projection(origin:origin,right:u*(span/320),down:(b-origin)/503)
        var joints=local?.joints ?? f.joints
        for name in ["left_shoulder","right_shoulder","right_hip","left_hip"] {
            joints[name]=f.joints[name]
        }
        return TrackingFit(projection:p,joints:joints,yaw:yaw,partial:false,bridging:false,
                           opacity:1,face:local?.face ?? f.face,head:local?.head ?? f.head)
    }
}

/// One signed orientation of the chest and one of the pelvis, in Mac
/// coordinates. The phone is a second projection of the same state.
struct PairedPose {
    // A change in depth at one lens also moves the shoulder midpoint
    // across the other image. Store each projection at the last supported
    // distance. Never infer a step just from the hips rising or falling.
    private struct Range {
        var here:Float
        var there:Float
        var span:Float
        var otherSpan:Float
        var time:Double
        let thigh:Float?
    }
    private var ranges=[Range?](repeating:nil,count:2)
    private var frontalReference:(face:Float,shoulders:Float)?

    mutating func constrain(_ local:TrackingFit,_ axes:BodyAxes,other:BodyAxes,
                            second:TrackingFit,phone:Bool,ratio:Float,confirmedCrop:Bool)->TrackingFit {
        let index=phone ? 1:0
        guard let offset,let b=other.chest.middle,!second.bridging,
              abs(axes.time-other.time)<=0.15 else {return local}
        guard let a=axes.chest.middle,!local.bridging else {
            // A visible pelvis and the other camera's trunk maintain
            // continuity through a shoulder crop. Keep the original
            // baseline so any travel during the gap is still measurable.
            if axes.hip.middle != nil,other.hip.middle != nil,
               var ref=ranges[index],(0...0.65).contains(axes.time-ref.time) {
                ref.time=axes.time
                ranges[index]=ref
            }
            return local
        }
        var p=local.projection
        let width=simd_length(p.right)*320,otherWidth=simd_length(second.projection.right)*320
        guard width>axes.minimumSpan,otherWidth>other.minimumSpan else {return local}
        let now=Range(here:a.x,there:b.x,span:width,otherSpan:otherWidth,time:axes.time,thigh:axes.thighSpan)
        // A camera can move on its own axis without producing parallax
        // in the other camera. Verify the change against two independent
        // baselines before allowing it through the travel constraint.
        var verified=confirmedCrop
        // Reject a stationary parallax anchor if three independent long
        // bones establish another range. This also works with a cropped
        // head, and through a hinge when viewed side-on.
        if let thigh=axes.thighSpan,let hips=axes.hip.middle,
           let line=axes.chest.line,let hip=axes.hip.line,
           min(axes.chest.quality,axes.hip.quality)>0.52 {
            let axial=simd_distance(a,hips)/ratio
            let profile=phone && abs(line.x)<0.29*axial && abs(hip.x)<0.17*axial
            let broad = !phone && line.x>0 && abs(simd_length(line)/axial-1)<0.085 &&
                abs(hip.x/axial-0.54)<0.095 && (axes.faceSpan.map{abs($0/axial-0.19)<0.045} ?? true)
            // A raised hip shortens the thigh projection while lengthening
            // the trunk (or vice versa). A genuine change in range moves
            // both in the same direction.
            if (profile || broad),abs(thigh/axial-1)<0.11,
               let ref=ranges[index] {
                let step=log(width/ref.span)
                let leg=log(thigh/(ref.thigh ?? ref.span))
                let common=log(axial/ref.span)
                if step*leg>0 && abs(step-leg)<0.09 ||
                   (abs(common)>0.16 && abs(log(thigh/axial))<0.065 && step*common>0) {
                    verified=true
                }
            }
        }
        if !phone,let optical=axes.hingeSpan(profile:other,offset:offset),
           abs(log(width/optical))<0.13 {verified=true}
        if !phone,let face=axes.faceSpan,face>8,let line=axes.chest.line,
           line.x>35,axes.chest.quality>0.50,abs(local.yaw)<0.34,
           let shoulder=other.chest.line,abs(shoulder.x/otherWidth-cos(offset))<0.20 {
            let across=simd_length(line)/cos(local.yaw)
            if let zero=frontalReference {
                let zoom=log(across/zero.shoulders)
                if abs(zoom)>0.07,abs(log(face/zero.face)-zoom)<0.075,
                   abs(width/across-1)<0.10 {verified=true}
            } else if abs(across/width-1)<0.06 && axes.hip.line != nil {
                frontalReference=(face,across)
            }
        }
        guard var ref=ranges[index],(0...0.65).contains(axes.time-ref.time) else {
            ranges[index]=now
            return local
        }
        let dx=(a.x-ref.here)/ref.span
        let otherDX=(b.x-ref.there)/ref.otherSpan
        let travel=abs((otherDX-dx*cos(offset))/sin(offset))
        // Allow for timing jitter and for apparent motion off the optical
        // axis. Bound the total change since the anchor, not the last frame.
        let change=log(width/ref.span)
        let allowed=0.009+0.62*max(0,travel-0.035)
        // A tight profile can stop moving laterally even as the wearer
        // approaches. Re-anchor when the upper face and shoulders independently
        // confirm the cropped distance, so losing either cannot undo the move.
        let span=verified ? width:ref.span*exp(clipped(change,-allowed,allowed))
        if verified || (travel>0.25 && abs(change)<allowed) {
            ref=now
        }
        ref.time=axes.time
        ranges[index]=ref
        p.right *= span/width
        var joints=local.joints
        let length=axes.hip.middle.map{simd_distance($0,a)} ?? simd_length(p.down)*503
        let axial=length/(span*ratio)
        let otherUpright=other.hip.middle.map{abs($0.x-b.x)<0.48*otherWidth} ?? false
        let suspect=abs(log(width/span))>0.17 || (otherUpright && axial<0.70) || axial>1.41
        if local.partial {p.down=unit(p.down)*(span*ratio/503)}
        if suspect && abs(log(axial))>0.18 {
            // Do not let a miniature detection drag the sacrum up to the
            // ribs. Keep raw guide markers separate from accepted joints.
            p.down=unit(p.down)*(span*ratio/503)
            joints["left_hip"]=nil
            joints["right_hip"]=nil
        }
        return TrackingFit(projection:p,joints:joints,yaw:local.yaw,partial:local.partial,
                           bridging:local.bridging,opacity:local.opacity,face:local.face,head:local.head)
    }

    // The atlas uses z up. Every view, including a lone phone after a
    // dropout, must rotate that basis into camera coordinates exactly once.
    private static func pelvis(_ yaw:Float,_ roll:Float,_ pitch:Float)->simd_quatf {
        simd_quatf(angle: -yaw,axis:CameraPoint(0,1,0)) *
            simd_quatf(angle:roll,axis:CameraPoint(0,0,1)) * Bone.rotation(0,0,pitch)
    }
    struct Solution {
        let time:Double
        let offset:Float
        let chest:Float
        let hips:Float
        let hipsObserved:Bool
        let hipRoll:Float
        let levelObserved:Bool
        let chestRoll:Float
        let pitch:Float
        let rock:Float?
        let hipSize:Float
        var reversed:UInt8=0

        // Each detector can exchange left and right independently, and
        // it can exchange the arms without exchanging the legs.
        func swapped(phone:Bool,hips:Bool)->Bool {
            reversed & ((phone ? 2:1) << (hips ? 2:0)) != 0
        }

        func project(_ body:inout Trunk,phone:Bool) {
            let delta=phone ? offset:0
            let camera=simd_quatf(angle: -delta,axis:CameraPoint(0,1,0))
            body.chestYaw=chest+delta
            body.hipYaw=hips+delta
            body.hipScale=hipSize
            body.hipRoll=hipRoll
            body.pairedChest=camera*Bone.rotation(chestRoll,chest,pitch)
            body.pairedPelvis=PairedPose.pelvis(body.hipYaw,hipRoll,rock == nil ? pitch*0.45:0)
            body.pelvicRock=rock
        }
    }
    private struct AxisFilter {
        var angle:Float=0
        var speed:Float=0
        var seen:Double?
        var updated:Double?
        var reversed:UInt8=0
        var undecided:UInt8=0
        var recoveringUntil:Double = -.infinity
        var roll:Float=0
        var levelTime:Double?
        // A known heading can disambiguate the next left/right assignment
        // without advertising an observed joint or a measured roll.
        var seededUntil:Double = -.infinity

        mutating func seed(_ yaw:Float,until time:Double) {
            self=AxisFilter()
            angle=yaw
            seededUntil=time
        }
        mutating func observe(_ first:BodyAxes.Axis,_ second:BodyAxes.Axis,
                              widths:V2,offset:Float,time:Double,reference:Float?=nil,
                              rays:[AxisRay]=[]) {
            guard time>(updated ?? -.infinity) else {return}
            let dt=clipped(Float(time-(updated ?? time)),0.004,0.10)
            let interrupted=time-(updated ?? time)>0.065
            let age=time-(seen ?? time)
            let fresh=seen==nil
            let seeded=fresh && time<=seededUntil
            let prediction=fresh ? (seeded ? angle:reference ?? angle):angle+speed*dt*0.85
            updated=time
            func projection(_ axis:BodyAxes.Axis,_ width:Float)->V2? {
                guard let p=axis.projection(width) else {return nil}
                return abs(p.x)<1.38 && abs(p.y)<0.72 ? p:nil
            }
            let a=projection(first,widths.x),b=projection(second,widths.y)
            let offsets=V2(first.bearing,offset+second.bearing)
            func wrap(_ x:Float)->Float {atan2(sin(x),cos(x))}
            // The observed x components are cos(yaw+offsets[i]).
            // Test their label assignments against the
            // *unwrapped* body trajectory and the calibrated unit span.
            // A negative x is expected behind a camera, not a reason to
            // reflect the axis. No head orientation enters this decision.
            var best:(error:Float,quality:Float,level:Float?,labels:UInt8)?
            var cost=Float.infinity
            let present:UInt8=(a == nil ? 0:1) | (b == nil ? 0:2)
            // At profile the two shoulders can cross between observations.
            // After a gap, coasting through that crossing and relabelling a
            // correct pair is cheaper than braking for a real reversal.
            // Keep the established labels unless the evidence is decisive.
            if interrupted || present != 3 {recoveringUntil=time+0.18}
            for labels in UInt8(0)...3 {
                let changes=labels ^ reversed
                if changes & ~present != 0 || (fresh && !seeded && changes != 0) {continue}
                let left=a.map{labels & 1 == 0 ? $0 : -$0}
                let right=b.map{labels & 2 == 0 ? $0 : -$0}
                var target:Float,quality:Float,level:Float?
                // A broad line can confirm a reversal while the other
                // camera, near profile, has too short a baseline to vote.
                var penalty:Float=0
                if changes & ~undecided != 0 {
                    // It takes less evidence to return to the detector's
                    // ordinary assignment. After an outage give the last
                    // assignment time to catch up before changing sides.
                    penalty=time<recoveringUntil ? 0.54:(labels==0 ? 0.045:0.16)
                }
                if let fit=Self.solve(left,right,first.quality,second.quality,offsets,rays,
                                      prior:fresh ? nil:prediction) {
                    target=fit.yaw
                    quality=fit.quality
                    level=fit.level
                    penalty+=0.55*abs(fit.radius-cos(level ?? 0))
                } else if present==1 || present==2,let single=left ?? right,!fresh || seeded || reference != nil {
                    // Only one axis remains. Preserve the branch through
                    // profile. At a width extremum acos magnifies pixel
                    // noise, so carry the recent velocity through it.
                    let bias=left == nil ? offsets.y:offsets.x
                    guard abs(single.y)<0.56,simd_length(single)<1.24 else {continue}
                    let horizontal=sqrt(1-single.y*single.y)
                    let x=acos(clipped(single.x/horizontal,-1,1))
                    let plus=wrap(x-bias-prediction),minus=wrap(-x-bias-prediction)
                    let projected=cos(prediction+bias)
                    // A neutral seed is already a heading observation.
                    // Do not turn noisy width into a lasting initial twist.
                    if (!fresh || seeded),abs(projected)>0.925,projected*single.x>0.77*horizontal {
                        target=prediction
                    } else {
                        target=prediction+(abs(plus)<abs(minus) ? plus:minus)
                    }
                    quality=(left == nil ? second.quality:first.quality)*(0.23+0.46*sin(x))
                    if abs(single.x)>0.35 || abs(single.y)>0.055 {level=asin(single.y)}
                } else {continue}
                let error=wrap(target-prediction)
                if abs(error)+penalty<cost {
                    cost=abs(error)+penalty
                    best=(error,quality,level,labels)
                }
            }
            // An invalid radius or a dropped line must not restart the
            // filter in the front-facing hemisphere on the next frame.
            guard let fit=best,(fresh && !seeded) || abs(fit.error)<0.54+3*dt || age>0.16 else {
                recoveringUntil=time+0.22
                angle=prediction
                speed*=exp(-dt/0.15)
                return
            }
            let error=fit.error
            // A swap in the broad camera tells us nothing about the
            // other detector if its two joints coincide in this frame.
            // Leave that assignment open for the next observation.
            undecided=0
            if fit.labels != reversed {
                if let a,abs(a.x)<0.019 {undecided|=1}
                if let b,abs(b.x)<0.019 {undecided|=2}
            }
            reversed=fit.labels
            if let level=fit.level {
                let tau:Float=abs(level-roll)>0.045 ? 0.038:0.082
                roll+=(level-roll)*(fresh ? 1:1-exp(-dt/tau))
                levelTime=time
            } else if let last=levelTime,time-last>0.20 {
                roll*=exp(-dt/0.18)
            }
            if fresh {
                angle=prediction+error
                speed=0
            } else {
                let gain=1-exp(-dt/(abs(error)>0.055 ? 0.025:0.052))
                let correction=error*gain*clipped(fit.quality*1.3,0.32,1)
                let step=clipped(prediction-angle+correction,-dt*4.4,dt*4.4)
                angle+=step
                speed+=(step/dt-speed)*(1-exp(-dt/0.095))
            }
            seen=time
        }

        // Solve once ignoring the trajectory. A filter stuck on a reflected
        // branch can otherwise explain every later frame as another swap.
        static func independent(_ a:BodyAxes.Axis,_ b:BodyAxes.Axis,widths:V2,offset:Float)->Float? {
            guard let l=a.projection(widths.x),let r=b.projection(widths.y),min(a.quality,b.quality)>=0.35,
                  let fit=solve(l,r,a.quality,b.quality,V2(a.bearing,offset+b.bearing),[],prior:nil),
                  abs(fit.radius-cos(fit.level ?? 0))<0.29 else {return nil}
            return fit.yaw
        }
        // Weighted least squares in the Mac's horizontal plane. A narrow
        // projection still constrains yaw but says little about roll.
        private static func solve(_ a:V2?,_ b:V2?,_ qa:Float,_ qb:Float,_ offsets:V2,
                                  _ extra:[AxisRay],prior:Float?)->(yaw:Float,quality:Float,level:Float?,radius:Float)? {
            var xx:Float=0,xz:Float=0,zz:Float=0,x:Float=0,z:Float=0
            var vertical:Float=0,weight:Float=0
            func add(_ ray:AxisRay) {
                guard abs(ray.x)<1.4,ray.quality>0 else {return}
                let u=cos(ray.offset),v = -sin(ray.offset)
                var w=ray.quality
                if let prior,!extra.isEmpty {
                    let error=abs(ray.x-cos(prior+ray.offset))
                    // Resist an anatomical label swap from just one lens.
                    w *= min(1,0.30/max(0.01,error))
                }
                xx+=w*u*u;xz+=w*u*v;zz+=w*v*v
                x+=w*ray.x*u;z+=w*ray.x*v
                if let y=ray.y,abs(y)<0.56 {
                    let strength=w*ray.x*ray.x
                    vertical+=strength*y;weight+=strength
                }
            }
            if let a {add(AxisRay(offset:offsets.x,x:a.x,y:a.y,quality:qa))}
            if let b {add(AxisRay(offset:offsets.y,x:b.x,y:b.y,quality:qb))}
            for r in extra {add(r)}
            let det=xx*zz-xz*xz
            guard det>0.075 else {return nil}
            let dx=(x*zz-z*xz)/det,dz=(z*xx-x*xz)/det
            let radius=hypot(dx,dz)
            guard (0.48...1.52).contains(radius) else {return nil}
            return (atan2(dz,dx),min(1,sqrt(det)),weight>0.05 ? atan2(vertical/weight,radius):nil,radius)
        }
    }
    private var chest=AxisFilter(),hips=AxisFilter()
    private var conflict:(start:Double,last:Double,count:Int,yaw:Float)?
    private var samples=[(profile:Float,stance:Float?)]()
    private var lastPhone:Double?
    private(set) var offset:Float?
    private(set) var latest:Solution?
    private var single:Solution?

    // Session-only camera placement. The next new frame pair uses it for
    // both axes. Keep the range anchors and the current motion history.
    mutating func refineOffset(_ angle:Float) {
        guard let old=offset,old*angle>0,abs(sin(angle))>0.72 else {return}
        offset=angle
    }

    mutating func resetMotion() {
        let last=latest ?? single
        latest=nil;single=nil;lastPhone=nil
        samples.removeAll()
        ranges=[nil,nil]
        frontalReference=nil
        conflict=nil
        chest=AxisFilter();hips=AxisFilter()
        if let last {
            chest.seed(last.chest,until:last.time+0.45)
            hips.seed(last.hips,until:last.time+0.45)
        }
    }

    mutating func neutral(at time:Double) {
        guard offset != nil else {return}
        conflict=nil
        chest.seed(0,until:time+0.45)
        hips.seed(0,until:time+0.45)
    }

    // Use a short consensus in the neutral pose. This only estimates the
    // horizontal separation of the cameras under weak perspective.
    mutating func calibrate(_ mac:PoseFrame,_ phone:PoseFrame,front:TrackingFit,side:TrackingFit) {
        guard offset==nil,abs(mac.time-phone.time)<=0.15,phone.time>(lastPhone ?? -.infinity),
              !front.bridging,!side.bridging,abs(front.yaw)<0.26,abs(side.yaw)>1.05 else {return}
        let a=BodyAxes(mac),b=BodyAxes(phone)
        let span=320*simd_length(front.projection.right),width=320*simd_length(side.projection.right)
        guard span>0,width>35,let left=a.chest.line,left.x>0.78*span else {return}
        if let lastPhone,b.time-lastPhone>0.40 {samples.removeAll()}
        let measured=b.chest.line.map{$0.x/width} ?? b.hip.line.map{$0.x/(0.54*width)}
        let cosine=measured ?? cos(side.yaw)
        guard abs(cosine)<0.54 else {return}
        let angle=acos(abs(cosine)<0.045 ? 0:cosine)*copysign(1,side.yaw)
        if let last=samples.last,abs(last.profile-angle)>0.24 {samples.removeAll()}
        // Only use this exposure's raw legs when the phone has neither
        // torso pair. A carried ankle must not vote twice. Gaps in this
        // optional evidence cannot restart the ordinary profile scan.
        let stance=measured==nil ? a.stanceAngle(mac,phone,side:b,widths:V2(span,width),yaw:side.yaw):nil
        lastPhone=b.time
        samples.append((angle,stance))
        if samples.count>=5 {
            offset=samples.map(\.profile).sorted()[samples.count/2]
            let legs=samples.compactMap(\.stance).sorted()
            if legs.count>=3 {
                let median=legs[legs.count/2]
                if legs.filter({abs($0-median)<0.12}).count>=3 {offset=median}
            }
            samples.removeAll()
            neutral(at:max(a.time,b.time))
        }
    }

    func current(_ time:Double)->Solution? {
        guard let latest,abs(time-latest.time)<=0.18 else {return nil}
        return latest
    }

    // A prediction for the local landmark fit can survive loss of one
    // lens. Keep it distinct from current(), which certifies a linked pair.
    func prior(_ time:Double)->Solution? {
        if let linked=current(time) {return linked}
        guard let single,(0...0.18).contains(time-single.time) else {return nil}
        return single
    }

    // Keep the common orientation through a one-camera crop, without
    // advertising paired evidence until both streams return.
    mutating func observeSingle(_ axes:BodyAxes,width:Float,phone:Bool,hipRatio:Float,body:inout Trunk) {
        guard let offset,width>axes.minimumSpan,axes.time>(chest.updated ?? -.infinity) else {return}
        let previous=latest ?? single
        if phone {lastPhone=axes.time}
        latest=nil
        let absent=BodyAxes.Axis(middle:nil,line:nil,quality:0)
        chest.observe(phone ? absent:axes.chest,phone && axes.reliableProfile(offset,span:width) ? axes.chest:absent,
                      widths:V2(repeating:width),offset:offset,time:axes.time,reference:0)
        hips.observe(phone ? absent:axes.hip,phone ? axes.hip:absent,
                     widths:V2(repeating:width*hipRatio),offset:offset,time:axes.time,reference:chest.angle)
        var world=body
        if phone {
            // The surviving profile measures the direction of the trunk
            // *in its own image*. Solve the projected superior axis
            // (sin(r)cos(p), -cos(r)cos(p), -sin(p)) for world pitch p.
            // The unobservable front roll r is a short-lived motion prior.
            let dt=Float(axes.time-(previous?.time ?? axes.time))
            let r=(previous?.chestRoll ?? 0)*exp(-max(0,dt)/0.45)
            let u=body.chestRoll
            let s=sin(offset),c=cos(offset)
            let depth=sin(u)*cos(r)-cos(u)*c*sin(r)
            world.chestRoll=r
            world.pitch=clipped(atan2(depth*copysign(1,s),cos(u)*abs(s)),-1.48,1.54)
        }
        single=solution(time:axes.time,offset:offset,hipRatio:hipRatio,body:world)
        single?.project(&body,phone:phone)
    }

    mutating func update(_ a:BodyAxes,_ b:BodyAxes,widths:V2,hipRatio:Float,body:Trunk,
                         extra:SensorEvidence=SensorEvidence(),head:PairedHead?=nil,ratio:Float=1.575) {
        guard let offset,abs(a.time-b.time)<=0.15,widths.x>a.minimumSpan,widths.y>b.minimumSpan,
              b.time != lastPhone else {return}
        lastPhone=b.time
        let t=max(a.time,b.time)
        if let latest,t<=latest.time {return}
        var frontal=a.chest
        if b.chest.line==nil,a.hip.middle==nil,
           let up=BodyAxes.hinge(front:a,side:b,offset:offset,spans:widths,ratio:ratio,fitted:true) {
            frontal=a.shoulders(normalTo:up,span:widths.x)
        }
        // An occlusion can move both detections to the neck before
        // the profile sees the bend. A real turn also narrows the hips.
        // With hips cropped require a bend visible in the other image.
        if let u=frontal.line,let face=a.faceSpan,let ref=frontalReference,
           cos(chest.angle)>0.90,simd_length(u)<0.78*min(widths.x,face*ref.shoulders/ref.face),
           let chord=b.profileChord(offset) {
            let d=chord.top-chord.bottom
            let disproportionate=a.hip.line.map{simd_length(u)*hipRatio<0.78*simd_length($0)}
            if disproportionate ?? (abs(d.x)>0.36*simd_length(d)) {
                frontal=BodyAxes.Axis(middle:frontal.middle,line:nil,quality:0)
            }
        }
        let useSide=frontal.line != nil || b.reliableProfile(offset,span:widths.y)
        chest.observe(frontal,useSide ? b.chest:BodyAxes.Axis(middle:nil,line:nil,quality:0),
                      widths:widths,offset:offset,time:t,rays:extra.chest)
        let pelvis=a.hipSpans(widths,profile:b,offset:offset,ratio:ratio)*hipRatio
        hips.observe(a.hip,b.hip,widths:pelvis,offset:offset,time:t,reference:chest.angle,rays:extra.hips)
        reconcile(a,b,widths:widths,pelvis:pelvis,offset:offset,time:t,head:head)
        latest=solution(time:t,offset:offset,hipRatio:hipRatio,body:body)
        single=nil
    }

    // Only challenge history on an inconsistent pose. The head can veto
    // a backwards chest but must never steer it during a shoulder glance.
    private mutating func reconcile(_ a:BodyAxes,_ b:BodyAxes,widths:V2,pelvis:V2,
                                    offset:Float,time t:Double,head:PairedHead?) {
        func delta(_ x:Float)->Float {atan2(sin(x),cos(x))}
        let look=head?.rotation.map { q -> Float in
            let axis=q.act(CameraPoint(1,0,0))
            return atan2(axis.z,axis.x)
        }
        let backwards=look.map{abs(delta($0-chest.angle))>2.0} ?? false
        let twisted=abs(delta(hips.angle-chest.angle))>1.18
        guard backwards || twisted,
              let upper=AxisFilter.independent(a.chest,b.chest,widths:widths,offset:offset),
              look.map({abs(delta($0-upper))<1.35}) ?? true else {conflict=nil;return}
        let lower=AxisFilter.independent(a.hip,b.hip,widths:pelvis,offset:offset)
        guard lower.map({abs(delta($0-upper))<0.95}) ?? backwards,
              abs(delta(upper-chest.angle))>0.8 || (lower.map{abs(delta($0-hips.angle))>0.8} ?? false)
        else {conflict=nil;return}
        // Several independent pairs must agree. A brief detector swap,
        // a repeated pair or a gap cannot overturn a continuous rear turn.
        guard let prior=conflict,t-prior.last<=0.15,abs(delta(upper-prior.yaw))<0.28 else {
            conflict=(t,t,1,upper);return
        }
        conflict=(prior.start,t,prior.count+1,upper)
        guard prior.count>=5,t-prior.start>=0.45 else {return}
        // Restore the detector's assignment in the nearest unwrapped turn.
        // SharedBody retains angular velocity and limits the rendered motion.
        chest.seed(chest.angle+delta(upper-chest.angle),until:t+0.45)
        hips.seed(chest.angle+delta((lower ?? upper)-upper),until:t+0.45)
        chest.observe(a.chest,b.chest,widths:widths,offset:offset,time:t)
        hips.observe(a.hip,b.hip,widths:pelvis,offset:offset,time:t,reference:chest.angle)
        conflict=nil
    }

    private func solution(time t:Double,offset:Float,hipRatio:Float,body:Trunk)->Solution? {
        let age=hips.seen.map{Float(t-$0)} ?? .infinity
        guard let stamp=chest.seen,t-stamp<0.8 || age<0.18 else {return nil}
        // During a complete dropout fade the relative twist, rather than
        // snapping the pelvis to the ribcage or reporting it as measured.
        let twist=hips.angle-chest.angle
        let weight=clipped((0.62-age)/0.36,0,1)
        let pelvis=chest.angle+clipped(atan2(sin(twist),cos(twist)),-1.18,1.18)*weight
        return Solution(time:t,offset:offset,chest:chest.angle,hips:pelvis,
                        hipsObserved:age<0.18,hipRoll:hips.roll*weight,
                        levelObserved:hips.levelTime.map{t-$0<0.18} ?? false,
                        chestRoll:body.chestRoll,pitch:body.pitch,rock:body.pelvicRock,
                        hipSize:clipped(hipRatio*320/174,0.86,1.17),
                        reversed:chest.reversed | (hips.reversed << 2))
    }
}

import simd

/// Perspective constraints in the same chest-relative units as the rig.
/// Each camera supplies its own measured intrinsics, shoulder origin and
/// pixels per atlas mm. No extrinsic translation or metric height is assumed.
struct PairedProjection {
    struct Lens {
        let anchor,principal,focal:V2
        let scale:Float
        func supported(by frame:PoseFrame,yaw:Float)->Bool {
            let axes=BodyAxes(frame)
            let middle=axes.chest.quality>=0.5 ? axes.chest.middle:axes.profileChord(yaw)?.top
            guard scale>0.06,let middle else {return false}
            return simd_distance(middle,anchor)<max(12,65*scale)
        }
        func image(_ point:CameraPoint)->V2? {
            let depth=1+point.z*scale/focal.x
            guard depth>0.2 else {return nil}
            let step=V2(point.x,point.y*focal.y/focal.x)*scale
            return principal+(anchor-principal+step)/depth
        }
        func ray(_ pixel:V2,c:Float,s:Float)->(origin:CameraPoint,direction:CameraPoint) {
            let uv=(pixel-principal)/focal
            let xy=(pixel-anchor)/scale
            func world(_ p:CameraPoint)->CameraPoint {
                CameraPoint(c*p.x+s*p.z,p.y,c*p.z-s*p.x)
            }
            return (world(CameraPoint(xy.x,xy.y*focal.x/focal.y,0)),
                    simd_normalize(world(CameraPoint(uv.x,uv.y,1))))
        }
    }
    let mac,phone:Lens
    let c,s:Float
    init?(_ front:PoseFrame,_ side:PoseFrame,offset:Float,mac a:Lens?,phone b:Lens?,supportedCrop:Bool=false) {
        guard abs(front.time-side.time)<=0.09,abs(sin(offset))>0.70,
              let a,let b,supportedCrop || a.supported(by:front,yaw:0),b.supported(by:side,yaw:offset) else {return nil}
        self.init(mac:a,phone:b,c:cos(offset),s:sin(offset))
    }

    fileprivate init(mac:Lens,phone:Lens,c:Float,s:Float) {
        self.mac=mac;self.phone=phone;self.c=c;self.s=s
    }

    // Subtract the projected shoulder midpoint before intersecting rays.
    // x - u*z = deltaU / scale, with u the absolute normalized image ray.
    // The second equation has its own local x = c*x - s*z, z = s*x + c*z.
    func locate(_ left:V2,_ right:V2,verticalTolerance:Float=48)->CameraPoint? {
        guard let result=intersection(left,right,verticalTolerance:verticalTolerance),result.aligned else {return nil}
        return result.point
    }

    // Keep height disagreement distinct from a bad baseline or a point
    // behind either camera. Only the former can support a relative link.
    func intersection(_ left:V2,_ right:V2,verticalTolerance:Float=48)->(point:CameraPoint,gap:Float,aligned:Bool)? {
        let a=(left-mac.principal)/mac.focal,b=(right-phone.principal)/phone.focal
        let p=(left-mac.anchor)/mac.scale,q=(right-phone.anchor)/phone.scale
        let coefficient=c-s*b.x,denominator=s+c*b.x-a.x*coefficient
        guard abs(denominator)>0.48 else {return nil}
        let z=(p.x*coefficient-q.x)/denominator,x=p.x+a.x*z
        let otherZ=s*x+c*z
        guard z*mac.scale > -0.80*mac.focal.x,otherZ*phone.scale > -0.80*phone.focal.x else {return nil}
        let y1=p.y*mac.focal.x/mac.focal.y+a.y*z
        let y2=q.y*phone.focal.x/phone.focal.y+b.y*otherZ
        let point=CameraPoint(x,0.5*(y1+y2),z)
        let distance=simd_length(point)
        guard distance<1650 else {return nil}
        return (point,abs(y1-y2),abs(y1-y2)<max(verticalTolerance,0.12*distance))
    }

    func ray(pixel:V2,side:Bool)->(origin:CameraPoint,direction:CameraPoint) {
        side ? phone.ray(pixel,c:c,s:s):mac.ray(pixel,c:1,s:0)
    }

}


/// Both inputs are in the same chest-centred Mac coordinates, in atlas
/// units. Only the screen components of each original observation are
/// measured. The unseen component is a prior when just one camera sees it.
private struct LimbViews {
    let a, b: Rig
    let front, side: PoseFrame
    let c, s: Float
    var projection:PairedProjection?
    let single:(phone:Bool,lens:PairedProjection.Lens)?
    var reverseFrontArms = false, reverseSideArms = false
    private(set) var chestBasis = simd_quatf(angle:0,axis:CameraPoint(1,0,0))

    // When a single shoulder survives, its detector can reverse both arm
    // labels without reversing the torso. Test each image before fusion:
    // projected humeri cannot be much longer than the calibrated bones.
    // Wrist order alone is never evidence of a reversal.
    mutating func assignArms(_ chest: Bone, _ elbows: [CameraPoint], lengths: [V4]) {
        chestBasis=chest.orientation(1)
        func reversed(_ rig: Rig, _ lens: Int) -> Bool {
            for i in 0...1 {
                let key = i == 0 ? "right_elbow" : "left_elbow"
                guard confidence(key)[lens] > 0.3, rig.transforms[10+i].active else { return false }
                let elbow = rig.transforms[10+i].camera(elbows[i],1)
                func distance(_ j: Int) -> Float {
                    let d = elbow - chest.camera(Rig.glenohumeral[j],1)
                    return hypot(lens == 0 ? d.x : c*d.x-s*d.z, d.y)
                }
                let length = simd_distance(Rig.glenohumeral[i],elbows[i])*lengths[i].w
                guard distance(i) > length*1.24, distance(1-i) < length*1.13 else {return false}
            }
            return true
        }
        reverseFrontArms = reversed(a,0)
        reverseSideArms = reversed(b,1)
    }

    // If a camera loses the opposite shoulder, the chest origin for that
    // view is no longer measured. Register just this arm at its own socket.
    func shoulderPair(_ name:String, socket:CameraPoint, lens:PairedProjection.Lens) -> PairedProjection? {
        guard projection==nil, let single, !reverseFrontArms, !reverseSideArms,
              abs(front.time-side.time)<=0.050, abs(s)>0.70, lens.scale>0.06,
              front.personCount==1, side.personCount==1,
              confidence(name+"elbow").min()>=0.70 else {return nil}
        // single is the fully supported lens. Its partner must supply the
        // entire observed arm, including the wrist missing in single.
        let frame=single.phone ? front:side
        let wrist=confidence(name+"wrist")
        let other=name=="right_" ? "left_shoulder":"right_shoulder"
        guard wrist[single.phone ? 0:1]>0.5, wrist[single.phone ? 1:0]==0,
              pixel(frame,other)==nil, let optics=frame.compatibleOptics,
              frame.time-(optics.inferredAt ?? frame.time)<=0.32,
              (frame.joints[name+"shoulder"]?.confidence ?? 0)>=0.70,
              let p=pixel(frame,name+"shoulder") else {return nil}
        let q=single.phone ? socket:CameraPoint(c*socket.x-s*socket.z,socket.y,s*socket.x+c*socket.z)
        guard let projected=lens.image(q) else {return nil}
        // Invert the perspective divide at the fitted shoulder depth.
        // The old origin cancels in the sum. Use it only to reject large
        // disagreements, with the same tolerance as Lens.supported.
        let shift=(p-projected)*(1+q.z*lens.scale/lens.focal.x)
        guard simd_length(shift)<max(12,65*lens.scale) else {return nil}
        let anchored=PairedProjection.Lens(anchor:lens.anchor+shift,principal:lens.principal,
                                           focal:lens.focal,scale:lens.scale)
        return PairedProjection(mac:single.phone ? anchored:single.lens,
                                phone:single.phone ? single.lens:anchored,c:c,s:s)
    }

    // One camera can lose the elbow yet still have the only measured
    // chest origin. Use its wrist for the two observable coordinates.
    // Depth stays with the partner arm or the last connected wrist.
    func supportedWrist(_ name:String, elbow:V2, bend:CameraPoint, length:Float,
                        depth:CameraPoint)->CameraPoint? {
        guard let single,projection==nil,!reverseFrontArms,!reverseSideArms,
              front.personCount==1,side.personCount==1,abs(front.time-side.time)<=0.050,
              elbow[single.phone ? 1:0]==0,elbow.max()>0.5,
              let p=pixel(single.phone ? side:front,name+"wrist") else {return nil}
        let (o,d)=single.lens.ray(p,c:single.phone ? c:1,s:single.phone ? s:0)
        // A wrist that cannot reach the elbow at any depth may belong
        // to the other arm. Don't let it redirect the chain.
        guard simd_length(simd_cross(bend-o,d))<=1.38*length else {return nil}
        return atDepth(depth,origin:o,ray:d,phone:single.phone)
    }

    func confidence(_ key: String) -> V2 {
        func read(_ f: PoseFrame) -> Float {
            guard let j = f.joints[key], j.confidence >= 0.25,
                  (0...1).contains(j.x), (0...1).contains(j.y) else { return 0 }
            return min(1, Float(j.confidence))
        }
        return V2(read(front), read(side))
    }

    func basis(_ id: Int, _ confidence: V2) -> simd_quatf {
        let first = a.transforms[id], second = b.transforms[id]
        guard first.active else { return second.orientation(1) }
        guard second.active else { return first.orientation(1) }
        let total = confidence.x + confidence.y
        let fraction = total > 0 ? confidence.y / total : 0.5
        return simd_slerp(first.orientation(1), second.orientation(1), fraction)
    }

    typealias ArmConflict = (mac:V2,phone:V2,point:CameraPoint,gap:Float)

    func point(_ id: Int, _ pivot: CameraPoint, _ confidence: V2) -> CameraPoint? {
        var support = confidence
        var ignored:ArmConflict?
        return point(id, pivot, support: &support, pairedElbow: false, conflict:&ignored)
    }

    // A hidden shoulder can disable the local arm even if that camera
    // still sees the elbow and wrist. Try the calibrated rays first.
    // If fusion fails, report only the views that supplied the point so
    // the single-ray solver transports the missing depth. A wrist alone
    // cannot replace an elbow observation in that camera.
    func point(_ id: Int, _ pivot: CameraPoint, support confidence: inout V2,
               pairedElbow: Bool, conflict:inout ArmConflict?) -> CameraPoint? {
        conflict=nil
        let arm = (10...13).contains(id)
        let swapA = arm && reverseFrontArms, swapB = arm && reverseSideArms
        let first = a.transforms[swapA ? id^1:id], second = b.transforms[swapB ? id^1:id]
        guard first.active || second.active else { return nil }
        let reflected = CameraPoint(-pivot.x,pivot.y,pivot.z)
        let p = first.camera(swapA ? reflected:pivot, 1), q = second.camera(swapB ? reflected:pivot, 1)
        let both = first.active && second.active
        if let projection, both || pairedElbow, confidence.min() >= 0.50 {
            let joint:String?
            switch id {
            case 10,11:joint="elbow"
            case 12,13:joint="wrist"
            case 16,17:joint="knee"
            case 18,19:joint="ankle"
            default:joint=nil
            }
            if let joint {
                func pixel(_ f:PoseFrame,_ swap:Bool)->V2? {
                    let name=((id%2==0) != swap ? "right_":"left_")+joint
                    guard let p=f.joints[name],p.confidence>=0.5,
                          (0...1).contains(p.x),(0...1).contains(p.y) else {return nil}
                    return V2(Float(p.x)*Float(f.width),Float(p.y)*Float(f.height))
                }
                if let l=pixel(front,swapA),let r=pixel(side,swapB),
                   let pair=projection.intersection(l,r) {
                    if pair.aligned {return pair.point}
                    if pairedElbow {conflict=(l,r,pair.point,pair.gap)}
                }
            }
        }
        if pairedElbow, !both, confidence.min() > 0 {
            confidence[first.active ? 1 : 0] = 0
        }
        guard first.active else { return q }
        guard second.active else { return p }
        if confidence.x == 0 || confidence.y == 0 || abs(s) < 0.45 {
            return confidence.y > confidence.x ? q : p
        }
        // u = X cos(phi) - Z sin(phi). Project the second rig back onto
        // its measured horizontal axis to cancel its monocular depth guess.
        let u = c * q.x - s * q.z
        let z = (c * p.x - u) / s
        let y = simd_dot(confidence, V2(p.y, q.y)) / (confidence.x + confidence.y)
        return CameraPoint(p.x, y, z)
    }

    // Select one internally consistent finger or toe chain. Blending the
    // matrices separately would shorten the knuckles when a palm turns.
    func distal(_ i: Int, hand: Bool, quality: V2) -> Rig? {
        let id = (hand ? 14 : 20) + i
        guard a.transforms[id].active || b.transforms[id].active else { return nil }
        guard a.transforms[id].active else { return b }
        guard b.transforms[id].active else { return a }
        func evidence(_ f: PoseFrame) -> Float {
            if hand { return Float(f.extremities.hands[i]?.points.compactMap { $0 }.count ?? 0) }
            return f.extremities.feet[i] == nil ? 0 : 2
        }
        return evidence(front) + quality.x >= evidence(side) + quality.y ? a : b
    }

    private func ray(_ pixel:V2,phone:Bool)->(origin:CameraPoint,direction:CameraPoint)? {
        if let projection {return projection.ray(pixel:pixel,side:phone)}
        guard let single,single.phone==phone else {return nil}
        return single.lens.ray(pixel,c:phone ? c:1,s:phone ? s:0)
    }

    // Preserve depth along the lens axis. Taking the closest point of
    // successive oblique rays makes a rising hand drift toward the camera.
    private func atDepth(_ expected:CameraPoint,origin:CameraPoint,ray:CameraPoint,phone:Bool)->CameraPoint {
        let axis=phone ? CameraPoint(s,0,c):CameraPoint(0,0,1)
        return origin+ray*(simd_dot(expected-origin,axis)/simd_dot(ray,axis))
    }

    // At tangency the carried depth can keep the wrong sign.
    // A missing arm can only challenge it if
    // both visible markers line up in height with the nearer arm,
    // the alternative projects behind that arm and a fresh silhouette
    // rules out the old depth. Never transfer the nearer arm's pose.
    private func occlusionWeight(_ key:String,phone:Bool,root:CameraPoint,point:CameraPoint,alternative:CameraPoint,
                             length:Float)->Float {
        guard let projection,!reverseFrontArms,!reverseSideArms,
              abs(front.time-side.time)<=0.050 else {return 0}
        let blind=phone ? front:side,visible=phone ? side:front
        let left=key.hasPrefix("left_")
        let peer=left ? "right_":"left_",own=left ? "left_":"right_"
        let joint=key.hasSuffix("elbow") ? "elbow":"wrist"
        let lens=phone ? projection.mac:projection.phone
        let local=phone ? projection.phone:projection.mac
        for part in ["elbow","wrist"] {
            guard pixel(blind,own+part)==nil,
                  let p=pixel(visible,own+part),let q=pixel(visible,peer+part),
                  abs(p.y-q.y)<0.06*length*local.scale else {return 0}
        }
        guard let a=pixel(front,peer+joint),let b=pixel(side,peer+joint),
              let nearer=projection.locate(a,b) else {return 0}
        func relative(_ v:CameraPoint)->CameraPoint {
            phone ? v:CameraPoint(c*v.x-s*v.z,v.y,s*v.x+c*v.z)
        }
        // The silhouette alone cannot justify tipping a raised arm
        // backwards. A low forearm can turn either way as the hand
        // bears weight, even when the shoulder is flexed.
        let below = joint=="wrist" && simd_dot(point-root,chestBasis.act(CameraPoint(0,0,1)))<0
        guard below || simd_dot(alternative-point,chestBasis.act(CameraPoint(0,-1,0)))>0,
              relative(alternative-nearer).z>0.45*length,
              let target=lens.image(relative(alternative)),let current=lens.image(relative(point)),
              let elbow=pixel(blind,peer+"elbow") else {return 0}
        func miss(_ p:V2)->Float {
            var distance=simd_distance(p,elbow)
            for part in joint=="elbow" ? ["shoulder","wrist"]:["wrist"] {
                guard let end=pixel(blind,peer+part) else {continue}
                let v=end-elbow
                let t=clipped(simd_dot(p-elbow,v)/max(1,simd_length_squared(v)),0,1)
                distance=min(distance,simd_distance(p,elbow+v*t))
            }
            return distance/lens.scale
        }
        let residual=miss(target)
        // Crossing the overlap boundary by a fraction of a pixel must
        // not exchange two roots hundreds of millimeters apart. Fade the
        // correction over two mask samples, bounded by the height tolerance.
        let margin=0.30*length-residual
        guard miss(current)>residual+0.32*length else {return 0}
        guard margin > -0.06*length else {return 0}
        return Silhouette.read(blind.mask,size:V2(Float(blind.width),Float(blind.height))) {mask in
            guard let mask,mask.inside(target)==true,mask.inside(current)==false else {return 0}
            let r=max(2,0.10*length*lens.scale)
            for step in [V2(r,0),V2(0,r)] {
                if mask.inside(current+step) != false || mask.inside(current-step) != false {return 0}
            }
            let width=min(2/min(mask.scale.x,mask.scale.y)/lens.scale,0.06*length)
            return clipped(1+margin/width,0,1)
        }
    }

    // A raised arm can pass through tangency and inherit the wrong
    // depth sign. The Mac wrist and elbow share an exposure, so
    // reach still constrains depth if the phone sees just the wrist
    // but the two wrist rays do not agree on a 3D point.
    private func overheadReturn(_ key:String,phone:Bool,carried:CameraPoint,
                                current:CameraPoint,alternate:CameraPoint,
                                roots:(current:CameraPoint,alternate:CameraPoint),upper:Float,forearm:Float?)->Bool {
        guard !phone,!reverseSideArms,key.hasSuffix("elbow") else {return false}
        let distal=key.hasPrefix("left_") ? "left_wrist":"right_wrist"
        guard let p=pixel(front,distal),pixel(side,key)==nil else {return false}
        let profile=pixel(side,distal)
        let local=chestBasis.inverse
        let prior=local.act(carried)
        guard prior.z>0.84 else {return false}
        let other=local.act(alternate)
        // The provisional direction already favors one root. Use
        // the transported bend instead, unless it is within the link
        // fit uncertainty of vertical. A near-zero sign on its own
        // cannot justify reversing an arm moving through the apex.
        let tolerance:Float=0.04
        let bend=abs(prior.y)>tolerance ? prior.y:local.act(current).y
        if let forearm,let projection,bend*other.y>0 {
            let (origin,ray)=projection.ray(pixel:p,side:false)
            // The distance to the wrist ray is a lower bound. Both
            // reachable roots cost zero, even when one is much closer.
            func excess(_ elbow:CameraPoint)->Float {
                max(0,simd_length(simd_cross(elbow-origin,ray))-forearm)
            }
            // The elbow is itself fitted at the end of the upper arm.
            // Both lengths affect reach, whether the wrist is constrained
            // to a ray or located along it by the other camera. Compare
            // the two roots with the tighter forearm margin as before.
            let reachTolerance=tolerance*hypot(upper,forearm)
            let alternative=excess(roots.alternate)
            if alternative<=reachTolerance,excess(roots.current)>alternative+tolerance*forearm {
                guard let profile else {return true}
                // A height disagreement can prevent triangulation even
                // when the profile gives useful depth. Test the closest
                // point on the Mac wrist ray first.
                guard abs(front.time-side.time)<=0.050 else {return false}
                let (q,v)=projection.ray(pixel:profile,side:true)
                let u=ray-v*simd_dot(v,ray)
                let separation=simd_length_squared(u)
                guard separation>0.25 else {return false}
                let wrist=origin+ray*(simd_dot(q-origin,u)/separation)
                let gap=simd_length(simd_cross(wrist-q,v))
                guard gap<0.5*forearm else {return false}
                let miss=abs(simd_distance(roots.alternate,wrist)-forearm)
                if miss<=reachTolerance {return true}
                // When the profile is uncertain, require a tighter fit
                // in the simultaneous Mac image before changing roots.
                guard alternative<=tolerance*forearm else {return false}
                // At distance t along the Mac ray from the closest point,
                // squared profile miss is gap² + t² sin²(angle). Allow a
                // transverse error of half the gap, only if the resulting
                // segment intersects just the alternate forearm shell.
                let shift=0.5*gap/sqrt(separation)
                func reachable(_ elbow:CameraPoint)->Bool {
                    let d=elbow-wrist
                    let nearest=clipped(simd_dot(d,ray),-shift,shift)
                    let farthest = -copysign(shift,nearest)
                    let high=forearm+reachTolerance,low=forearm-reachTolerance
                    return simd_length_squared(d-nearest*ray)<=high*high &&
                        simd_length_squared(d-farthest*ray)>=low*low
                }
                return reachable(roots.alternate) && !reachable(roots.current)
            }
        }
        // Only infer flexion from posture when the entire arm is
        // hidden in profile. A visible wrist may still contradict it.
        return profile==nil && abs(prior.x)<0.36 &&
            local.act(current).y>0.08 && other.y<0 && other.z>0.78
    }

    private typealias Ray = (origin:CameraPoint,direction:CameraPoint)

    // Express a target ray as a link displacement. The parent lands
    // on its own detection in this view at the fitted parent's depth.
    private func relativeRay(_ target:Ray,parent:Ray,root:CameraPoint,phone:Bool)->Ray {
        let anchor=atDepth(root,origin:parent.origin,ray:parent.direction,phone:phone)
        return (target.origin-anchor,target.direction)
    }

    // If absolute triangulation failed, a shared offset at the shoulder
    // or elbow can still leave the link direction well observed. Anchor
    // the other view at its own parent pixel at the fitted parent's depth.
    private func relativeArm(_ key:String,phone:Bool,root:CameraPoint,plane:CameraPoint,
                             ray:CameraPoint)->(depth:Float,error:Float)? {
        guard let projection,!reverseFrontArms,!reverseSideArms,front.personCount==1,side.personCount==1,
              abs(front.time-side.time)<=0.050 else {return nil}
        let frame=phone ? front:side
        let prefix=key.hasPrefix("left_") ? "left_":"right_"
        let distal=key.hasSuffix("wrist")
        let base=prefix+(distal ? "elbow":"shoulder")
        // Require the whole chain. A suspect palm can still score 0.63.
        guard confidence(prefix+"wrist").min()>=0.70,confidence(prefix+"shoulder").min()>=0.50,
              confidence(prefix+"elbow").min()>=(distal ? 0.50:0.70),
              let parent=pixel(frame,base),let target=pixel(frame,key) else {return nil}
        let p=projection.ray(pixel:parent,side:!phone)
        let t=relativeRay(projection.ray(pixel:target,side:!phone),parent:p,root:root,phone:!phone)
        // Minimize distance from anchor + plane + x*ray to the target
        // sightline. Reject nearly parallel views (sin² below 30°).
        let n=simd_cross(t.direction,ray)
        let denom=simd_length_squared(n)
        guard denom>0.25 else {return nil}
        let y=simd_cross(t.direction,t.origin-plane)
        let x=simd_dot(n,y)/denom
        return (x,simd_length(y-x*n))
    }

    // A view can lose its local arm while both detectors still see
    // the whole chain. When absolute heights disagree, ask whether
    // measuring the link from its own parent reconciles the two views.
    func relativeAim(_ pair:ArmConflict,_ name:String,wrist:Bool,root:CameraPoint,
                     length:Float,estimate:CameraPoint)->CameraPoint? {
        guard let projection,front.personCount==1,side.personCount==1,
              abs(front.time-side.time)<=0.050,confidence(name+"elbow").min()>=0.70,
              confidence(name+"wrist").min()>=0.70,confidence(name+"shoulder").min()>=0.50 else {return nil}
        let parent=name+(wrist ? "elbow":"shoulder")
        guard let p=pixel(front,parent),let q=pixel(side,parent) else {return nil}
        let left=projection.ray(pixel:pair.mac,side:false),right=projection.ray(pixel:pair.phone,side:true)
        let (u,d)=relativeRay(left,parent:projection.ray(pixel:p,side:false),root:root,phone:false)
        let (v,e)=relativeRay(right,parent:projection.ray(pixel:q,side:true),root:root,phone:true)
        let n=simd_cross(d,e)
        let den=simd_length_squared(n)
        guard den>0.25 else {return nil}
        // Midpoint of the shortest segment between the displacement rays.
        let a=u+d*(simd_dot(simd_cross(v-u,e),n)/den)
        let b=v+e*(simd_dot(simd_cross(v-u,d),n)/den)
        let mid=(a+b)*0.5
        let raw=simd_dot(n,right.origin-left.origin)
        let gap=simd_distance_squared(a,b)
        // Compare squared separations before and after shifting origins.
        // The same normal applies to both pairs. Reject opposed aims so
        // blending two directions cannot collapse the link through zero.
        let margin=0.30*length
        guard gap*den<raw*raw,gap<margin*margin,abs(simd_length(mid)-length)<margin,
              simd_dot(estimate-root,mid)>0 else {return nil}
        let agreement=1-gap*den/(raw*raw)
        func residual(_ link:CameraPoint)->Float {
            let first=simd_cross(d,link-u),second=simd_cross(e,link-v)
            return 0.5*(simd_length_squared(first)+simd_length_squared(second))
        }
        // Score the length-constrained proposal. Keep small discrepancies
        // inside the existing 15% depth allowance for the ordinary solver.
        let target=root+length*simd_normalize(mid)
        func projectable(_ point:CameraPoint)->Bool {
            let other=CameraPoint(c*point.x-s*point.z,point.y,s*point.x+c*point.z)
            return projection.mac.image(point) != nil && projection.phone.image(other) != nil
        }
        guard projectable(root),projectable(target) else {return nil}
        let tolerance=0.15*length
        let cost=max(tolerance*tolerance,residual(target-root))
        let loss:Float
        if wrist {
            // Only relieve a stretched forearm. A good wrist observation
            // must still be able to pull a misplaced elbow into line.
            let stretch=simd_distance(estimate,root)-length
            guard stretch>0 else {return nil}
            loss=stretch*stretch
        } else {
            let prior=simd_normalize(estimate-root)*length
            loss=residual(prior)
        }
        guard loss>cost else {return nil}
        return estimate+agreement*(1-cost/loss)*(target-estimate)
    }

    // Even when a wrist leaves the image, the visible forearm can
    // distinguish two wrist depths. Follow each candidate from the
    // measured elbow to the crop, using only the other exposure.
    private func croppedWrist(_ key:String,phone:Bool,current:CameraPoint,other:CameraPoint,
                              length:Float)->Bool {
        guard key.hasSuffix("wrist"),let projection,!reverseFrontArms,!reverseSideArms,
              abs(front.time-side.time)<=0.050 else {return false}
        let frame=phone ? front:side
        guard frame.personCount==1,frame.mask != nil,frame.joints[key]==nil,
              let elbow=pixel(frame,String(key.dropLast(5))+"elbow") else {return false}
        let lens=phone ? projection.mac:projection.phone
        func image(_ p:CameraPoint)->V2? {
            lens.image(phone ? p:CameraPoint(c*p.x-s*p.z,p.y,s*p.x+c*p.z))
        }
        guard let a=image(current),let b=image(other) else {return false}
        let size=V2(Float(frame.width),Float(frame.height))
        let r=max(2,0.06*length*lens.scale)
        // Both rays must cross the same edge. No outside pixel counts
        // against a candidate. Keep a margin of one mask sample.
        for i in 0...1 {
            let high=a[i]>=size[i] && b[i]>=size[i]
            guard high || (a[i]<0 && b[i]<0) else {continue}
            let edge:Float=high ? size[i] : 0
            guard abs(edge-elbow[i])>5*r else {continue}
            return Silhouette.read(frame.mask,size:size) { mask in
                guard let mask,mask.inside(elbow)==true else {return false}
                let span=edge-elbow[i]+(high ? -1:1)/mask.scale[i]
                let u=(a-elbow)*(span/(a[i]-elbow[i]))
                let v=(b-elbow)*(span/(b[i]-elbow[i]))
                guard simd_distance(u,v)>4*r else {return false}
                let step:V2=i==0 ? V2(0,r):V2(r,0)
                for t:Float in [0.25,0.5,0.75,1] {
                    guard mask.inside(elbow+t*v)==true else {return false}
                    if t>=0.75 {
                        let p=elbow+t*u
                        guard mask.inside(p)==false,mask.inside(p+step)==false,
                              mask.inside(p-step)==false else {return false}
                    }
                }
                return true
            }
        }
        return false
    }

    // Intersect one viewing ray with a fixed-length link. Use the direction
    // transported from the last frame to disambiguate its two roots.
    // At tangency a few pixels of noise disproportionately affect depth.
    private func link(key:String,origin:CameraPoint,ray:CameraPoint,phone:Bool,root:CameraPoint,length:Float,
                      expected:CameraPoint,wrist:(point:CameraPoint,length:Float)?,forearm:Float?)->CameraPoint? {
        if projection==nil {
            // A single torso fit has no independent baseline to choose
            // between roots. Carry depth along the lens axis instead.
            let candidate=atDepth(expected,origin:origin,ray:ray,phone:phone)
            return simd_distance(candidate,root)<1.38*length ? candidate:nil
        }
        let d=origin-root
        let plane=d-ray*simd_dot(d,ray)
        let radius=simd_length(plane)
        guard radius<1.38*length else {return nil}
        let predicted=simd_dot(expected-root,ray)
        let h=sqrt(max(0,length*length-radius*radius))
        let weight=clipped((h/length-0.2)/0.55,0,1)
        var axis=predicted+weight*(copysign(h,predicted)-predicted)
        if wrist==nil,h>0.15*length,abs(predicted)<0.55*length {
            let other = -copysign(h,predicted)
            let current=root+plane+ray*axis,alternate=root+plane+ray*other
            // Compare full sphere intersections for reach. The carried
            // point is damped near tangency and can lie inside the sphere.
            let overhead=overheadReturn(key,phone:phone,carried:(expected-root)/length,
                                        current:(plane+ray*axis)/length,alternate:(plane+ray*other)/length,
                                        roots:(root+plane-ray*other,alternate),upper:length,forearm:forearm)
            // Compare the actual transported prediction with the other
            // root only while its depth sign is uncertain. Testing the
            // full intersection instead can reject an accurate carry.
            let crop=abs(predicted)<0.20*length &&
                croppedWrist(key,phone:phone,current:current,other:alternate,length:length)
            let support:Float = overhead || crop ? 1 : occlusionWeight(key,phone:phone,root:root,
                                                        point:current,alternative:alternate,length:length)
            if support>0 {
                // Limit the depth correction before the ordinary angular
                // limiter. A full root switch can jump two link lengths.
                let limit=length*(crop ? 0.15:overhead ? 0.20:0.32)
                let adjusted=clipped(other,predicted-limit,predicted+limit)
                axis=support==1 ? adjusted : axis+support*(adjusted-axis)
            }
        }
        if wrist==nil,let partner=relativeArm(key,phone:phone,root:root,plane:plane,ray:ray),
           // Keep the existing branch if the proposed depth change
           // is smaller than the disagreement between the two rays.
           partner.error<abs(partner.depth-axis),partner.error<0.30*length,
           abs(hypot(radius,partner.depth)-length)<0.30*length {
            // Bound the target by the two roots, allowing a small depth
            // cue near tangency. Also bound the change from carried depth.
            let limit=0.15*length
            let bound=max(h,limit)
            let depth=clipped(partner.depth,-bound,bound)
            axis=clipped(depth,predicted-limit,predicted+limit)
        }
        let target=plane+ray*axis
        guard simd_length(target)>1 else {return nil}
        let result=root+simd_normalize(target)*length
        // A single elbow ray has two depth solutions. A wrist triangulated
        // independently from both cameras can disprove the transported one
        // before the forearm goes out of reach and disappears.
        // The wrist must be reachable from the shoulder. A conflicting
        // triangulation cannot pick a branch for either link.
        if let wrist,h>0 {
            let span = simd_distance(root,wrist.point)
            let reach = length + wrist.length
            guard span <= reach else { return result }
            // A bent arm can accommodate different elbow depths. Require
            // the wrist to rule out the previous elbow as well. Near full
            // extension the paired wrist constrains the whole arm, and
            // retaining a stale bend can send it behind the shoulder.
            let current = simd_distance(result,wrist.point)
            let nearest = span > 0.90*reach ? current : min(current,simd_distance(expected,wrist.point))
            let excess = nearest - wrist.length
            let other = root + plane - ray*copysign(h,predicted)
            let alternate=abs(simd_distance(other,wrist.point)-wrist.length)
            if excess>0.30*wrist.length && alternate<0.5*excess {return other}
        }
        return result
    }

    // At full extension the wrist fixes the elbow. Check both total reach
    // and the elbow's perpendicular distance from its own observed ray.
    private func straightElbow(_ start:CameraPoint,_ wrist:CameraPoint,upper:Float,lower:Float,
                               origin:CameraPoint,axis:CameraPoint,prior:CameraPoint?=nil)->CameraPoint? {
        let span=simd_distance(start,wrist)
        guard span>1 else {return nil}
        let elbow=start+(wrist-start)*(upper/span)
        let miss=simd_length(simd_cross(elbow-origin,axis))
        // Tighten the fit before replacing a substantially different
        // elbow bend. A noisy wrist alone can otherwise flip the elbow.
        let disagrees = prior.map {simd_distance($0,elbow)>0.35*upper} ?? false
        let tolerance:Float = disagrees ? 0.15:0.20
        return hypot(span-upper-lower,miss)<tolerance*upper ? elbow:nil
    }

    func stereoWrist(_ name:String,quality:V2,start:CameraPoint,upper:Float,lower:Float)->CameraPoint? {
        guard let projection,abs(front.time-side.time)<=0.050,
              !reverseFrontArms,!reverseSideArms,confidence(name+"wrist").min()>0.5,
              let a=pixel(front,name+"wrist"),let b=pixel(side,name+"wrist") else {return nil}
        if let wrist=projection.locate(a,b) {return wrist}
        // A profile pitch error can separate the two wrist rays vertically.
        // Let the elbow's independent ray corroborate a near-straight reach.
        let phone=quality.y>quality.x
        guard abs(front.time-side.time)<=0.020,quality.max()>0.5,
              let p=pixel(phone ? side:front,name+"elbow"),
              let wrist=projection.locate(a,b,verticalTolerance:0.40*lower) else {return nil}
        let (origin,axis)=projection.ray(pixel:p,side:phone)
        guard straightElbow(start,wrist,upper:upper,lower:lower,origin:origin,axis:axis) != nil else {return nil}
        return wrist
    }

    // Only one camera sees the elbow. Its own fit and the transported
    // forearm can give very different wrist depths along that camera ray.
    func resolveWrist(_ key:String,otherIsPhone:Bool,carried:CameraPoint,local:CameraPoint?,
                      length:Float,extended:Bool)->CameraPoint? {
        guard let projection,let local,let p=pixel(otherIsPhone ? side:front,key) else {
            return extended ? carried:local
        }
        let (origin,axis)=projection.ray(pixel:p,side:otherIsPhone)
        func miss(_ point:CameraPoint)->Float {
            simd_length(simd_cross(axis,point-origin))
        }
        let carriedMiss=miss(carried),localMiss=miss(local),margin=0.25*length
        // Preserve a near-straight reach unless the local fit wins clearly.
        if extended {return carriedMiss<=localMiss+margin ? carried:local}
        let better=carriedMiss+margin<localMiss
        let fallback=better && carriedMiss<0.38*length ? carried:local
        guard abs(front.time-side.time)<=0.050,let q=pixel(otherIsPhone ? front:side,key) else {return fallback}
        let first=projection.ray(pixel:q,side:!otherIsPhone)
        // The part of the first viewing direction observable across the
        // second ray excludes the height offset between two skew rays.
        let depth=first.direction-axis*simd_dot(first.direction,axis)
        let separation=simd_length(depth)
        guard separation>0.48 else {return fallback}
        let x=simd_dot(carried-origin,depth),y=simd_dot(local-origin,depth)
        if better,abs(x)<0.38*length*separation,
           simd_length(simd_cross(first.direction,carried-first.origin))<=0.15*length,
           simd_length(simd_cross(first.direction,local-first.origin))<=0.15*length {
            return carried
        }
        // Intersect the observed depth with the segment joining the
        // two targets. Keep a near miss at the carried endpoint only
        // when the second camera also favors it. Otherwise a tiny
        // bearing change can switch to the far end of the segment.
        guard abs(x-y)>margin*separation else {return fallback}
        let fraction=x/(x-y)
        if fraction>=0 && fraction<=1 {return carried+(local-carried)*fraction}
        if fraction<0,abs(x)<margin*separation,carriedMiss<localMiss {return carried}
        return fallback
    }

    func singleArm(_ name:String,quality:V2,start:CameraPoint,length:Float,
                   expected:CameraPoint,wrist:(point:CameraPoint,length:Float)?=nil,forearm:Float?=nil)
                   ->(point:CameraPoint,wrist:CameraPoint?)? {
        guard quality.min()==0,quality.max()>0.5 else {return nil}
        let phone=quality.y>quality.x
        let frame=phone ? side:front
        guard !(phone ? reverseSideArms:reverseFrontArms),let p=frame.joints[name] else {return nil}
        let xy=V2(Float(p.x)*Float(frame.width),Float(p.y)*Float(frame.height))
        guard let (origin,axis)=ray(xy,phone:phone) else {return nil}
        // With more than 20 ms skew a wrist can overstate reach as
        // the arm passes behind the head. Only let it reverse the carried
        // bend on a clear forward reach. Both the local elbow (checked
        // by the caller) and this independent wrist estimate must put
        // the elbow across the shoulder plane, away from tangency.
        if let wrist,simd_distance(start,wrist.point)>length+wrist.length,
           let elbow=straightElbow(start,wrist.point,upper:length,lower:wrist.length,origin:origin,axis:axis,prior:expected) {
            let view=phone ? CameraPoint(s,0,c) : CameraPoint(0,0,1)
            let depth=simd_dot(elbow-start,view)
            let forward=chestBasis.act(CameraPoint(0,-1,0))
            let margin=0.20*length
            let crossed=depth*simd_dot(expected-start,view)<0 && abs(depth)>margin
            if abs(front.time-side.time)<=0.020 || (crossed && simd_dot(elbow-start,forward)>margin) {
                return (elbow,wrist.point)
            }
        }
        return link(key:name,origin:origin,ray:axis,phone:phone,root:start,length:length,
                    expected:expected,wrist:wrist,forearm:forearm).map{($0,nil)}
    }

    // A shoulder-level cross can look like a raised arm in profile.
    // Use the overhead prior only above the front crop. When the Mac
    // cannot fit a torso, check for visible hips and a cropped upper body.
    func aboveFront(_ point:CameraPoint)->Bool {
        if let projection {
            guard let p=projection.mac.image(point) else {return false}
            return p.y<0
        }
        return single?.phone==true && pixel(front,"left_shoulder")==nil &&
            pixel(front,"right_shoulder")==nil && pixel(front,"nose")==nil &&
            (pixel(front,"left_hip") != nil || pixel(front,"right_hip") != nil)
    }

    // The hand detector can see the wrist even when neither local body
    // fit can form an elbow. Prefer intersecting actual rays. With one ray
    // keep the last wrist depth relative to the moving shoulder.
    func independentWrist(_ i:Int,_ name:String,quality:inout V2,expected:CameraPoint?)->CameraPoint? {
        guard !reverseFrontArms,!reverseSideArms else {return nil}
        func pixel(_ f:PoseFrame,_ index:Int)->V2? {
            if quality[index]>=0.35,let j=f.joints[name+"wrist"] {
                return V2(Float(j.x)*Float(f.width),Float(j.y)*Float(f.height))
            }
            if let p=f.extremities.hands[i]?.points,p.count==21,let palm=p[0],
               [5,9,13,17].filter({p[$0] != nil}).count>=3 {
                quality[index]=0.7
                return palm
            }
            quality[index]=0
            return nil
        }
        let l=pixel(front,0),r=pixel(side,1)
        guard quality != .zero else {return nil}
        if let projection,let l,let r {return projection.locate(l,r)}
        if let expected,let p=l ?? r,l==nil || r==nil {
            let phone=l==nil
            if let (o,d)=ray(p,phone:phone) {
                return atDepth(expected,origin:o,ray:d,phone:phone)
            }
        }
        var q=quality
        if !a.transforms[14+i].active {q.x=0}
        if !b.transforms[14+i].active {q.y=0}
        guard q != .zero,let palm=point(14+i,EndAtlas.wrist[i],q) else {return nil}
        guard q.min()==0,let expected else {return palm}
        let ray=q.x==0 ? CameraPoint(s,0,c):CameraPoint(0,0,1)
        return palm+simd_dot(expected-palm,ray)*ray
    }

    // The near hand can cover its elbow in one view and leave the frame
    // in the other. Intersect the palm's viewing ray with the sphere
    // around the fused elbow. Apparent hand size helps select near vs far.
    func wrist(_ i: Int, quality: V2, elbow: CameraPoint, length: Float) -> CameraPoint? {
        guard quality.min() == 0, quality.max() >= 0.35 else { return nil }
        let phone = quality.y > quality.x
        let rig = phone ? b : a, frame = phone ? side : front
        guard rig.transforms[14+i].active,
              let points = frame.extremities.hands[i]?.points, points.count == 21, points[0] != nil,
              [5,9,13,17].filter({points[$0] != nil}).count >= 3 else { return nil }
        let ray = phone ? CameraPoint(s,0,c) : CameraPoint(0,0,1)
        let target = rig.transforms[14+i].camera(EndAtlas.wrist[i],1)
        let delta = target - elbow
        let projected = delta - simd_dot(delta,ray)*ray
        let radius = simd_length_squared(projected)
        guard radius <= length*length else { return nil }
        let h = sqrt(max(0,length*length-radius))
        let near = rig.reach[i].y > 1.14 || simd_dot(delta,ray) < 0
        return elbow + projected + (near ? -h : h)*ray
    }
}

private extension LimbViews {
    // A cropped torso in one view can still supply the hip marker
    // missing from the other. The calibrated lens sees an ankle ray,
    // but cannot build a local leg without that hip. Retain only the
    // unobserved depth from a connected previous leg.
    func splitAnkle(_ name:String,lastKnee:CameraPoint,lastAnkle:CameraPoint,shin:Float)->CameraPoint? {
        guard let single,abs(front.time-side.time)<=0.05 else {return nil}
        let phone=single.phone,eye=phone ? 1:0
        let hips=confidence(name+"hip"),foot=confidence(name+"ankle")
        guard hips[eye]==0,hips[1-eye]>=0.5,foot[eye]>=0.5,foot[1-eye]==0 else {return nil}
        let f=phone ? side:front
        guard let p=f.joints[name+"ankle"] else {return nil}
        let image=V2(Float(p.x)*Float(f.width),Float(p.y)*Float(f.height))
        guard let (o,d)=ray(image,phone:phone) else {return nil}
        let point=atDepth(lastAnkle,origin:o,ray:d,phone:phone)
        guard (0.55...1.45).contains(simd_distance(point,lastKnee)/shin) else {return nil}
        return point
    }

    private func pixel(_ frame:PoseFrame,_ key:String)->V2? {
        guard let j=frame.joints[key],j.confidence>=0.5,
              (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
        return V2(Float(j.x)*Float(frame.width),Float(j.y)*Float(frame.height))
    }

    // Signed distance inside the image at the shoulder scale.
    // An out-of-range depth cannot provide evidence of a crop.
    private func margin(_ point:CameraPoint,inPhone:Bool)->Float? {
        guard let projection else {return nil}
        let lens=inPhone ? projection.phone:projection.mac
        let frame=inPhone ? side:front
        let local=inPhone ? CameraPoint(c*point.x-s*point.z,point.y,s*point.x+c*point.z):point
        guard let p=lens.image(local) else {return nil}
        return min(p.x,p.y,Float(frame.width)-p.x,Float(frame.height)-p.y)/lens.scale
    }

    // A local ankle without a knee inherits hip depth. During a fold
    // that puts a distant foot close to the chest. Test extension on
    // the measured ray, away from the chest, only on first acquisition.
    func extendedAnkle(_ i:Int,hip:CameraPoint,span:CameraPoint,reach:Float,
                       local:CameraPoint,obstructed:Bool)->CameraPoint? {
        let own=i==0 ? "right_":"left_",peer=i==0 ? "left_":"right_"
        let q=confidence(own+"ankle")
        let phone=q.x==0
        guard let projection,abs(front.time-side.time)<=0.05,
              q.min()==0,q.max()>=0.5,
              let foot=pixel(phone ? side:front,own+"ankle") else {return nil}
        let (o,d)=projection.ray(pixel:foot,side:phone)
        let mid=o+d*simd_dot(hip-o,d)
        let miss=simd_distance(mid,hip)
        guard miss<reach else {return nil}
        let endpoint=mid+d*copysign(sqrt(reach*reach-miss*miss),simd_dot(d,hip))
        let link=endpoint-hip
        if obstructed, simd_dot(link,simd_normalize(hip))>0.50*reach,
           abs(simd_dot(link,simd_normalize(span)))<0.35*reach {return endpoint}

        // If the foot projects inward toward the other hip, the visible
        // leg is a poor guide to a potentially tucked leg. Use the raw
        // image for this test so an incorrect depth cannot justify itself.
        let image=phone ? side:front
        if let h=pixel(image,own+"hip"),let other=pixel(image,peer+"hip") {
            let width=h-other
            if simd_dot(foot-h,width) < -0.35*simd_length_squared(width) {return nil}
        }
        // A low image residual can hide a leg folded back on itself.
        // Prefer extension away from the chest if it explains the crop,
        // the opposite endpoint is well inside, and a tucked heel halfway
        // along the extension would still have been in frame.
        let localReach=simd_distance(hip,local)
        if localReach<0.4*reach,miss<0.32*reach,simd_dot(link,simd_normalize(hip))>0.60*reach,
           abs(simd_dot(link,simd_normalize(span)))<0.50*reach,
           let center=margin((hip+endpoint)*0.5,inPhone:!phone),center>0,
           let far=margin(endpoint,inPhone:!phone),far < -0.025*reach,
           let near=margin(2*mid-endpoint,inPhone:!phone),near>0.10*reach {return endpoint}

        // Otherwise require agreement with both links of the nearer leg.
        let profile=phone ? front:side,view=phone ? 0:1
        guard localReach<0.35*reach,miss<0.24*reach,
              confidence(own+"hip")[view]==0,
              let h=pixel(profile,peer+"hip"),let k=pixel(profile,peer+"knee"),
              let a=pixel(profile,peer+"ankle") else {return nil}
        let lens=phone ? projection.mac:projection.phone
        let (_,v)=projection.ray(pixel:h,side:!phone)
        guard simd_dot(span,v)>0.5*simd_length(span),simd_distance(a,h)>0.72*reach*lens.scale else {return nil}
        let u=phone ? link:CameraPoint(c*link.x-s*link.z,link.y,s*link.x+c*link.z)
        let axis=V2(u.x,u.y)-(h-lens.principal)/lens.focal*u.z
        let direction=simd_normalize(axis*lens.focal)
        let thigh=simd_dot(direction,simd_normalize(k-h))
        let shin=simd_dot(direction,simd_normalize(a-k))
        guard thigh>0.90,shin>0.90 else {return nil}
        return endpoint
    }

    // After a long dropout a single ankle ray has no depth. If the legs
    // overlap in the profile and both feet have the expected separation
    // in the other view, use the visible foot as a one-frame depth prior.
    // Minimize distance to its ray over the reachable interval. A bent
    // knee can place the solution anywhere between the two endpoints.
    func ankleReturn(_ i:Int,hip:CameraPoint,span:CameraPoint,reach:Float,shin:Float)->CameraPoint? {
        let own=i==0 ? "right_":"left_",other=i==0 ? "left_":"right_"
        let q=confidence(own+"ankle")
        // In a deep fold, the front knee can vanish behind the
        // torso. The profile still has to see that knee and ankle.
        let phone=q.x==0
        let kneeSupport=confidence(other+"knee")
        guard let projection,q.min()==0,q.max()>=0.5,abs(front.time-side.time)<=0.05,
              confidence(other+"ankle").min()>=0.5,kneeSupport[phone ? 0:1]>=0.5,
              hip.y<0 || kneeSupport.min()>=0.5 else {return nil}
        guard let foot=pixel(phone ? side:front,own+"ankle"),
              let ankleA=pixel(front,other+"ankle"),let ankleB=pixel(side,other+"ankle"),
              let profileKnee=pixel(phone ? front:side,other+"knee") else {return nil}
        // One bad partner observation could otherwise seed the entire
        // dropout. Check the shin in 3D whenever stereo is well conditioned.
        if kneeSupport.min()>=0.5,let ankle=projection.locate(ankleA,ankleB),
           let kneeA=pixel(front,other+"knee"),
           let kneeB=pixel(side,other+"knee"),let knee=projection.locate(kneeA,kneeB),
           !(0.55...1.45).contains(simd_distance(ankle,knee)/shin) {return nil}
        let (o,d)=projection.ray(pixel:foot,side:phone)
        let (a,u)=projection.ray(pixel:phone ? ankleB:ankleA,side:phone)
        let (b,v)=projection.ray(pixel:phone ? ankleA:ankleB,side:!phone)
        // The lost ankle must be on the far side of the other leg.
        guard simd_dot(span,v)>0.5*simd_length(span) else {return nil}
        let mid=o+d*simd_dot(hip-o,d)
        let r2=reach*reach-simd_distance_squared(mid,hip)
        guard r2>0 else {return nil}
        // Remove components parallel to the profile sightline before
        // minimizing. Reject nearly parallel rays and inconsistent spans.
        let axis=d-v*simd_dot(d,v)
        let length2=simd_length_squared(axis)
        guard length2>0.25 else {return nil}
        let t=simd_dot(b+span-mid,axis)/length2
        let radius=sqrt(r2)
        let ankle=mid+d*clipped(t,-radius,radius)
        let expected=ankle-span
        guard simd_length(simd_cross(expected-a,u))<0.3*simd_length(span),
              simd_length(simd_cross(expected-b,v))<0.35*reach else {return nil}
        // Even without triangulation, the visible shin must reach the
        // partner ankle at some depth on the observed profile knee ray.
        let mate=b+v*simd_dot(expected-b,v)
        let (k,w)=projection.ray(pixel:profileKnee,side:!phone)
        guard simd_length(simd_cross(mate-k,w))<1.25*shin else {return nil}
        return ankle
    }

    // With only a profile torso fit, a cropped front view may still
    // see a hip and leg. Its held chest anchor can invert the visible
    // link. Intersect the distal ray with the sagittal plane through
    // the hip ray, using a unit hip range (only direction is needed).
    func croppedLeg(_ name:String,_ end:String,lateral:CameraPoint,estimate:CameraPoint)->CameraPoint? {
        guard single?.phone==true,abs(front.time-side.time)<=0.05,
              let k=front.compatibleOptics,front.time-(k.inferredAt ?? front.time)<=0.1,
              confidence(name+"hip").x>=0.5,confidence(name+end).x>=0.5,
              confidence(name+end).y==0 else {return nil}
        func ray(_ key:String)->CameraPoint? {
            guard let p=front.joints[name+key] else {return nil}
            let uv=(V2(Float(p.x)*Float(front.width),Float(p.y)*Float(front.height))-k.center)/k.focal
            return CameraPoint(uv.x,uv.y,1)
        }
        guard let h=ray("hip"),let v=ray(end) else {return nil}
        let screen=estimate-h*estimate.z
        guard simd_dot(screen,v-h)<0 else {return nil}
        let align=simd_dot(v,lateral)
        guard abs(align)>0.10 else {return nil}
        let d=simd_dot(h,lateral)/align
        guard (0.5...1.5).contains(d) else {return nil}
        let axis=d*v-h
        guard simd_length(axis)>0.05 else {return nil}
        return simd_normalize(axis)
    }

    // A cropped knee or ankle still constrains a ray. Intersect that
    // ray with the sphere swept out by its fixed-length parent link.
    // Keep both roots until the whole bend can be evaluated.
    func legTargets(_ name:String,hip:CameraPoint,thigh:Float,shin:Float,lateral:CameraPoint,
                    localKnee:CameraPoint?,lastKnee:CameraPoint?,lastAnkle:CameraPoint?,
                    oppositeAnkle:CameraPoint?,span:CameraPoint,folded:Bool,allowProfile:Bool)
                    ->(knee:CameraPoint?,ankle:CameraPoint?)? {
        var allowFlexion=false,allowExtension=false
        let lone=confidence(name+"ankle") == .zero
        // When a fold places the hip well behind the chest, a carried
        // knee can be on the wrong depth branch after a phone dropout.
        // Recheck both solutions of the Mac ray.
        if projection==nil {
            guard let single,!single.phone else {return nil}
            if lone {
                guard lastKnee==nil || folded else {return nil}
            } else {
                // The frontal hip is hidden and the shin nearly end-on.
                // Extension needs either recent depth or a collapsed local
                // thigh with both ankles on similar rows.
                let knee=confidence(name+"knee"),foot=confidence(name+"ankle")
                let pixels=shin*single.lens.scale
                guard knee.x>0.5,foot.x>0.5,knee.y==0,foot.y==0,confidence(name+"hip").x==0,
                      let k=pixel(front,name+"knee"),let a=pixel(front,name+"ankle"),
                      simd_distance(k,a)<0.5*pixels else {return nil}
                let peer=name=="right_" ? "left_ankle":"right_ankle"
                let level=pixel(front,peer).map{abs(a.y-$0.y)<0.2*pixels} ?? false
                // A deep fold can leave the thigh nearly vertical and
                // the shin pointing straight away. Require level feet
                // and validate that geometry on the solved rays below.
                allowFlexion=folded && level && (lastKnee.map{($0-hip).y>0.65*thigh} ?? true)
                allowExtension=lastAnkle.map{$0.z-hip.z>=0.5*(thigh+shin)}
                    ?? (level && (localKnee.map{simd_distance($0,hip)<0.5*thigh} ?? false))
                guard allowExtension || allowFlexion else {return nil}
            }
        }
        if lone {
            let knee=confidence(name+"knee")
            guard knee.x>=0.5,knee.y==0,
                  projection==nil || abs(hip.z)>0.55*simd_length(hip) else {return nil}
        }
        func points(_ key:String,_ root:CameraPoint,_ length:Float)->[(CameraPoint,Float)] {
            let p=pixel(front,name+key),q=pixel(side,name+key)
            if let p,let q {
                guard let point=projection?.locate(p,q) else {return []}
                return [(point,0)]
            }
            guard let image=p ?? q else {return []}
            let phone=p==nil
            guard let (origin,ray)=self.ray(image,phone:phone) else {return []}
            let closest=origin+ray*simd_dot(root-origin,ray)
            let radius2=length*length-simd_distance_squared(closest,root)
            guard radius2 > -0.65*length*length else {return []}
            let d=ray*sqrt(max(0,radius2))
            // With just a knee, compare both roots. With both rays and
            // evidence of extension, test only the far intersections.
            guard let projection else {
                if allowFlexion,key=="knee",let lastKnee {
                    // Depth along a tangent ray is ill conditioned. Project
                    // the previous knee onto this ray, giving the new root
                    // weight in proportion to the observed radial slope.
                    let t=simd_dot(lastKnee-closest,ray)
                    let gain=min(1,simd_length(d)/length)
                    let adjusted=closest+gain*d+(1-gain)*t*ray
                    if abs(simd_distance(root,adjusted)-length)<0.10*length {return [(adjusted,0)]}
                }
                if !lone {return [(closest+d,0)]}
                return [(closest-d,0),(closest+d,0)]
            }
            // Prefer an explanation for the dropout when one solution
            // leaves the other frame and the alternative stays well inside.
            let f=phone ? front:side
            func margin(_ v:CameraPoint)->Float {self.margin(v,inPhone:!phone) ?? .infinity}
            let near=margin(closest-d),far=margin(closest+d)
            let crop=min(near,far)<20 && confidence(name+key).min()==0
            // For an off-axis joint, the optical axis is a poor proxy
            // for the actual line of sight through the knee.
            let alignment=simd_dot(ray,lateral)
            if lone {
                // Require a clear difference in visibility before trusting
                // a near-profile pelvis, where lateral depth is ambiguous.
                let clear=min(near,far)<0 && max(near,far)>0.12*length
                guard abs(alignment)<(clear ? 0.76:0.55) else {return []}
                if !crop {
                    // A knee can disappear behind its partner in profile.
                    // On first return use the partner only to corroborate
                    // one of our own two depths. Never borrow its position.
                    let otherName=name=="right_" ? "left_":"right_"
                    let direction=simd_normalize(hip)
                    let u=simd_dot(closest-d-hip,direction)
                    let v=simd_dot(closest+d-hip,direction)
                    guard lastKnee==nil,min(u,v) < -0.55*length,max(u,v)>0,
                          let peer=pixel(side,otherName+key) else {return []}
                    let (o,w)=projection.ray(pixel:peer,side:true)
                    let miss=simd_length(simd_cross(closest+(u<v ? d:-d)-o,w))
                    guard miss<0.5*length else {return []}
                }
            }
            var candidates=[(closest-d,crop ? clipped(near,0,180):0),(closest+d,crop ? clipped(far,0,180):0)]
            // For a standing leg, offer the point on the current ray
            // nearest the last joint. Require a tight length residual
            // so the prior cannot hold a foot back during knee flexion.
            if !phone,!crop,!lone,abs(alignment)<0.55,Self.upright(root),
               let prior=key=="knee" ? lastKnee:lastAnkle {
                let point=closest+ray*simd_dot(prior-closest,ray)
                let error=abs(simd_distance(point,root)-length)
                if error<0.06*length,Self.upright(point-root) {
                    candidates.append((point,error*0.32))
                }
            }
            // Near tangency a tiny change in scale can separate the two
            // roots by most of a bone length. Test intermediate depths at
            // the prior lateral position and, for a profile alone, in the
            // sagittal plane of the parent joint. Charge the length error
            // because each candidate will be projected back onto the link.
            if abs(alignment)>0.76 {
                func addPlane(through point:CameraPoint) {
                    let p=closest+ray*(simd_dot(point-closest,lateral)/alignment)
                    let error=abs(simd_distance(p,root)-length)
                    if error<length*0.32 {
                        candidates.append((p,0.75*error+(crop ? clipped(margin(p),0,180):0)))
                    }
                }
                if phone,confidence(name+"knee").x==0,confidence(name+"ankle").x==0 {
                    addPlane(through:root)
                }
                if let prior=key=="knee" ? lastKnee:lastAnkle {addPlane(through:prior)}
            }
            // A missing far ankle may be behind its partner in profile.
            // Only penalize large steps that also leave that sightline.
            // A small step or an already staggered stance can stay put.
            if key == "ankle", !crop, abs(alignment) < 0.55, let lastAnkle {
                let peer = name == "left_" ? "right_ankle" : "left_ankle"
                let scale = phone ? projection.phone.scale : projection.mac.scale
                if let level = pixel(phone ? side : front,peer), abs(level.y-image.y) < 0.10*length*scale,
                   let profile = pixel(f,peer) {
                    let (o,d) = projection.ray(pixel:profile,side:!phone)
                    let across = simd_dot(d,lateral)
                    if (name == "left_" ? across : -across) > 0.76 {
                        for j in candidates.indices {
                            let point = candidates[j].0
                            let miss = simd_length(simd_cross(point-o,d)) - 0.55*length
                            let travel = simd_distance(point,lastAnkle) - 0.30*length
                            candidates[j].1 += 0.24*clipped(min(miss,travel),0,0.60*length)
                        }
                    }
                }
            }
            return candidates
        }
        var knees=points("knee",hip,thigh)
        if lone {
            // With no ankle and a cropped profile the knee can cross
            // tangency while hidden. Penalize a thigh doubling back
            // towards the chest, even on first reacquisition. A visible
            // side knee or ankle always takes precedence over this prior.
            guard knees.count==2 else {return nil}
            let down=simd_normalize(hip)
            func cost(_ sample:(CameraPoint,Float))->Float {
                let (k,margin)=sample
                let trunk=simd_dot(k-hip,down)
                let travel=lastKnee.map{min(simd_distance(k,$0),0.30*thigh)} ?? 0
                return margin+0.15*travel+max(0,-0.55*thigh-trunk)
            }
            let a=cost(knees[0]),b=cost(knees[1])
            guard abs(a-b)>0.001 else {return nil}
            return (knees[a<b ? 0:1].0,nil)
        }
        if knees.isEmpty,let lastKnee {
            let q=confidence(name+"knee")
            if q == .zero {knees=[(lastKnee,0)]}
            else if q.min()>=0.5,confidence(name+"ankle").min()==0,
                    let localKnee,simd_distance(localKnee,lastKnee)<0.30*thigh {
                // The two rays can miss on a scale mismatch. Keep the
                // ordinary fit for the knee and still solve the cropped shin.
                knees=[(localKnee,0)]
            }
        }
        // With only a frontal view, depth can change branch after a
        // tangent. Limit the cost of moving both points together so a
        // crop can disprove the old knee depth.
        let kneeSupport=confidence(name+"knee")
        let seen=kneeSupport+confidence(name+"ankle")
        let alignment=seen.y==0 ? lateral.z:s*lateral.x+c*lateral.z
        let travelScale:Float=seen.min()==0 && abs(alignment)<0.55 ? 0.30*thigh:.infinity
        // A tangency can reverse a shin in depth while fitting every
        // frontal pixel. When both feet were level, use the peer ray to
        // break the tie. With a stereo knee the ambiguity is confined
        // to the ankle. Require an upright shin and matching foot rows.
        let stereoKnee=kneeSupport.min()>0.5
        let level:Float? = {
            let peer=name=="left_" ? "right_ankle":"left_ankle"
            let tolerance:Float=(stereoKnee ? 0.20:0.10)*shin
            guard kneeSupport.x>0.5,confidence(name+"ankle").x>0.5,confidence(name+"ankle").y==0,
                  let lastAnkle,let lastKnee,let oppositeAnkle,
                  abs(oppositeAnkle.y-lastAnkle.y)<tolerance,
                  let projection,let p=pixel(front,peer) else {return nil}
            if stereoKnee {
                guard Self.upright(lastAnkle-lastKnee),let own=pixel(front,name+"ankle"),
                      abs(p.y-own.y)<0.05*shin*projection.mac.scale else {return nil}
            } else {
                guard seen.y==0,travelScale.isFinite,abs(lastKnee.y-lastAnkle.y)<tolerance else {return nil}
            }
            let (origin,ray)=projection.ray(pixel:p,side:false)
            let point=atDepth(oppositeAnkle,origin:origin,ray:ray,phone:false)
            guard simd_distance(point,oppositeAnkle)<tolerance else {return nil}
            return point.y
        }()
        var best:(CameraPoint,CameraPoint)?,cost=Float.infinity
        for (knee,kneeCost) in knees {
            let a=knee-hip
            guard (0.65...1.35).contains(simd_length(a)/thigh) else {continue}
            for (ankle,footCost) in points("ankle",knee,shin) {
                let b=ankle-knee
                guard (0.55...1.45).contains(simd_length(b)/shin) else {continue}
                // A knee carried through occlusion is only a depth hint.
                // Do not choose a root the subsequent hinge cannot use.
                if kneeSupport == .zero,
                   !Rig.hingeReachable(simd_distance(hip,ankle),upper:thigh,lower:shin) {continue}
                // In camera coordinates (right, down, away), ordinary
                // knee flexion has a positive moment about the hip line.
                // Use this as a soft vote, alongside travel and abduction.
                let bend=simd_dot(simd_cross(a,b),lateral)/(thigh*shin)
                // The extension and flexion hypotheses require different
                // orientations. Both must satisfy the same knee polarity.
                if projection==nil {
                    let flexed=allowFlexion && a.y>0.7*thigh && b.z>0.7*shin && bend>0.6
                        && abs(simd_length(a)-thigh)<0.10*thigh
                    let extended=allowExtension && a.z>0 && b.z>0 && simd_dot(a,b)>0 && bend > -0.10
                    guard flexed || extended else {continue}
                }
                let travel=(lastKnee.map{simd_distance(knee,$0)} ?? 0)
                          + (lastAnkle.map{simd_distance(ankle,$0)} ?? 0)
                let across=abs(simd_dot(a,lateral))+abs(simd_dot(b,lateral))
                // Moving both joints along the ray leaves the shin
                // vector unchanged. Reversing just the shin does not.
                // Keep a diminishing penalty for that relative swing
                // even when both candidates exceed the travel cap.
                var distance=min(travel,travelScale)
                if travel>travelScale,let lastKnee,let lastAnkle {
                    let swing=simd_distance(b,lastAnkle-lastKnee)
                    if swing>travelScale {distance+=travelScale*log(swing/travelScale)}
                }
                let heightCost=level.map{min(abs(ankle.y-$0)*(stereoKnee ? 0.25:1),0.045*thigh)} ?? 0
                let score=kneeCost+footCost+0.15*distance+0.45*across+300*max(0,-0.08-bend)+heightCost
                if score<cost {best=(knee,ankle);cost=score}
            }
        }
        // The ankle can reappear in both cameras before either
        // sees the knee. When the previous thigh has expired, let
        // the hinge solver rebuild the knee from a reachable ankle.
        if best==nil,kneeSupport == .zero,seen.min()>0.5,let projection,
           abs(front.time-side.time)<=0.05,
           let p=pixel(front,name+"ankle"),let q=pixel(side,name+"ankle"),
           let ankle=projection.locate(p,q,verticalTolerance:(lastKnee == nil ? 0.50:0.30)*shin),
           Rig.hingeReachable(simd_distance(hip,ankle),upper:thigh,lower:shin) {
            return (lastKnee,ankle)
        }
        // A folded leg can put the knee and ankle in different
        // cameras. A near-tangent profile ray can produce a plausible
        // shin length while moving the foot across the other leg.
        if folded,abs(front.time-side.time)<=0.05,let lastKnee,let lastAnkle,let projection,
           kneeSupport.min()==0,confidence(name+"ankle").min()==0,seen.min()>=0.5,
           abs(simd_dot(lastAnkle-lastKnee,lateral))<0.50*shin {
            if let best,abs(simd_dot(best.1-best.0,lateral))<=0.20*shin {return best}
            let phone=kneeSupport.x==0
            if let k=pixel(phone ? side:front,name+"knee"),let a=pixel(phone ? front:side,name+"ankle") {
                let (o,d)=projection.ray(pixel:k,side:phone)
                let (u,v)=projection.ray(pixel:a,side:!phone)
                let knee=atDepth(lastKnee,origin:o,ray:d,phone:phone)
                // The front knee anchors lateral position. Intersect
                // the profile ray with its sagittal plane when the shin
                // was folded. Otherwise keep a valid solution, or fall
                // back to each marker's previous depth on its own ray.
                let ankle:CameraPoint
                let alignment=simd_dot(v,lateral)
                if abs(alignment)>0.76,!Self.upright(lastAnkle-lastKnee) {
                    ankle=u+v*(simd_dot(knee-u,lateral)/alignment)
                } else if let best {return best}
                else {ankle=atDepth(lastAnkle,origin:u,ray:v,phone:!phone)}
                if (0.65...1.35).contains(simd_distance(hip,knee)/thigh),
                   (0.55...1.55).contains(simd_distance(knee,ankle)/shin) {return (knee,ankle)}
            }
        }
        // The profile can see a planted ankle while neither camera
        // sees the knee. Both offsets must have retained their depth
        // in mergeChain. A folded thigh can otherwise postpone a real
        // correction until the next exposure and double the jump.
        if let best,let lastAnkle,let lastKnee,kneeSupport == .zero,seen.x==0,seen.y>0.5,
           Self.upright(lastKnee-hip),Self.upright(lastAnkle-hip),
           simd_distance(best.1,lastAnkle)>0.32*shin,
           let image=pixel(side,name+"ankle"),let (origin,ray)=self.ray(image,phone:true) {
            let p=atDepth(lastAnkle,origin:origin,ray:ray,phone:true)
            // Require the same pixel with less than half the travel.
            if simd_distance(p,lastAnkle)*2<simd_distance(best.1,lastAnkle),
               Rig.hingeReachable(simd_distance(hip,p),upper:thigh,lower:shin) {return (best.0,p)}
        }
        // If the near hip hides the far one, project their fitted span
        // from the visible marker at the far hip's depth. This supplies
        // only a direction for the profile fallback, never a second ray.
        func profileHip(_ projection:PairedProjection)->V2? {
            if let h=pixel(side,name+"hip") {return h}
            guard let h=pixel(side,name=="left_" ? "right_hip":"left_hip") else {return nil}
            let lens=projection.phone
            let slope=(h-lens.principal)/lens.focal
            let z=s*span.x+c*span.z
            let depth=1+(s*hip.x+c*hip.z)*lens.scale/lens.focal.x
            guard depth>0.2 else {return nil}
            let xy=V2(c*span.x-s*span.z,span.y)
            return h+(xy-z*slope)*(lens.focal/lens.focal.x)*(lens.scale/depth)
        }
        // If neither local rig can reach the ankle, the chest anchor
        // may be biased. A profile still constrains two long, visible
        // links independently of absolute placement and body scale.
        if best==nil,allowProfile,let projection,abs(s*lateral.x+c*lateral.z)>0.7,
           let h=profileHip(projection),let k=pixel(side,name+"knee"),let f=pixel(side,name+"ankle"),
           simd_distance(h,k)>0.5*thigh*projection.phone.scale,
           simd_distance(k,f)>0.5*shin*projection.phone.scale {
            func axis(_ d:V2)->CameraPoint {
                let v=simd_normalize(d/projection.phone.focal)
                return CameraPoint(c*v.x,v.y,-s*v.x)
            }
            let u=axis(k-h),v=axis(f-k)
            if simd_dot(simd_cross(u,v),lateral) >= -0.08,
               Rig.hingeReachable(simd_length(thigh*u+shin*v),upper:thigh,lower:shin) {
                let knee=hip+thigh*u
                // A profile direction can still be wrong in depth.
                // Test it against a visible front knee at that depth
                // before displacing an existing chain in the other view.
                if let seen=pixel(front,name+"knee") {
                    let (o,d)=projection.ray(pixel:seen,side:false)
                    let observed=atDepth(knee,origin:o,ray:d,phone:false)
                    if simd_distance(knee,observed)>0.32*thigh {return nil}
                }
                return (knee,knee+shin*v)
            }
        }
        return best
    }

    static func upright(_ d:CameraPoint)->Bool { d.y>0.74*simd_length(d) }
}

private struct LimbMotion {
    let prior: Rig
    let dt: Float
    // One 15 Hz exposure, the longest step the angular limiter accepts.
    static let horizon: Float = 0.067
    var jumpLimit: Float { max(95,dt*4200) }

    // A small stereo overreach can otherwise switch the wrist straight
    // back to monocular depth. Compare feasible endpoints after carrying
    // the old arm with the chest. Never extend a link to meet a noisy ray.
    func wristAim(_ tip: CameraPoint, _ stereo: CameraPoint, excess: Float,
                  start: CameraPoint, bend: CameraPoint, lengths: (Float,Float),
                  chest: simd_quatf, upper: Int, lower: Int,
                  pivots: (CameraPoint,CameraPoint,CameraPoint)) -> CameraPoint {
        let old = prior.transforms
        guard dt <= 0.10, old[upper].active, old[lower].active,
              simd_distance(stereo,bend) > 1, simd_distance(tip,bend) > 1 else { return tip }
        let (root,mid,end) = pivots
        let (a,b) = lengths
        let transfer = chest * old[0].orientation(1).inverse
        let origin = old[upper].camera(root,1)
        let elbow = start + transfer.act(old[upper].camera(mid,1) - origin)
        let wrist = start + transfer.act(old[lower].camera(end,1) - origin)
        let local = bend + b * simd_normalize(tip - bend)
        let paired = bend + b * simd_normalize(stereo - bend)
        let travel = simd_distance(paired,wrist)
        let saving = simd_distance(local,wrist) - travel
        // Discount the ray by its reach error. Use the same 20% upper-arm
        // tolerance as a straight reach, spending that budget first on
        // elbow motion and then on half of the wrist travel.
        let remaining = 0.20 * a - simd_distance(elbow,bend)
        let weight = clipped(saving / max(1,excess),0,1) * clipped(remaining / max(1,0.5 * travel),0,1)
        let aim = local + weight * (paired - local)
        return weight > 0 && simd_distance(aim,bend) > 1 ? aim : tip
    }

    // Compare observations in their own image planes. A dropped lens
    // removes one constraint, it does not supply a new depth measurement.
    func legPoint(_ views:LimbViews,_ id:Int,_ pivot:CameraPoint,_ quality:inout V2,
                  expected:CameraPoint?) -> CameraPoint? {
        if !views.a.transforms[id].active {quality.x=0}
        if !views.b.transforms[id].active {quality.y=0}
        guard quality != .zero else {return nil}
        if let expected,quality.min()>0 {
            let a=views.a.transforms[id].camera(pivot,1)-expected
            let b=views.b.transforms[id].camera(pivot,1)-expected
            let front=hypot(a.x,a.y),side=hypot(views.c*b.x-views.s*b.z,b.y)
            // A sudden large step in one image, including a height change
            // contradicted by the other, is usually a misplaced landmark.
            let jump=jumpLimit
            if abs(a.y-b.y)>0.30*jump,min(front,side)<0.32*jump,max(front,side)>jump {
                quality[front>side ? 0:1]=0
            }
        }
        guard let p=views.point(id,pivot,quality) else {return nil}
        guard quality.min()==0,let expected else {return p}
        let ray=quality.x==0 ? CameraPoint(views.s,0,views.c):CameraPoint(0,0,1)
        return p+simd_dot(expected-p,ray)*ray
    }

    // Bone.link can stretch just its long axis to match a scan.
    // Recover that exact direction before constraining the swing.
    func frame(_ b: Bone, _ axis: CameraPoint?) -> simd_quatf {
        let q = b.orientation(1)
        guard b.active, let axis else { return q }
        let d = simd_normalize(b.camera(axis, 1) - b.camera(.zero, 1))
        return simd_quatf(from: q.act(simd_normalize(axis)), to: d) * q
    }

    // A faster lens may see the link again just after a slower update
    // retired it. Keep the last displayed angle for one motion step.
    // Another blank update can only age this record, never renew it.
    func hiddenLink(_ id: Int) -> Rig.LinkLimit? {
        guard let old = prior.hiddenLinks[id], old.age + dt <= Self.horizon else { return nil }
        return (old.rotation, old.age + dt)
    }

    func retireLink(_ id: Int, parent: Int, axis: CameraPoint) -> Rig.LinkLimit? {
        guard dt <= Self.horizon, prior.transforms[id].active, prior.transforms[parent].active else {
            return hiddenLink(id)
        }
        let q = prior.transforms[parent].orientation(1).inverse * frame(prior.transforms[id], axis)
        return (q, dt)
    }

    // Transport the previous joint in its moving parent's frame. A whole
    // body turn should consume none of a joint's angular travel allowance.
    func rotation(_ id: Int, parent: Int, in rig: Rig, rate: Float, hold: Bool,
                  axis: CameraPoint? = nil, hipTransfer: simd_quatf? = nil) -> simd_quatf {
        let current = frame(rig.transforms[id], axis)
        let expected:simd_quatf
        if prior.transforms[id].active, prior.transforms[parent].active {
            let transfer = hipTransfer ?? (rig.transforms[parent].orientation(1) * prior.transforms[parent].orientation(1).inverse)
            expected = transfer * frame(prior.transforms[id], axis)
        } else if let limit = hiddenLink(id) {
            expected = rig.transforms[parent].orientation(1) * limit.rotation
        } else {
            return current
        }
        if hold || dt == 0 { return expected }
        let angle = 2 * acos(min(1, abs(simd_dot(current.vector, expected.vector))))
        let travel = rate * min(dt, Self.horizon)
        guard angle > travel else { return current }
        // Treat a near reversal in one frame as weaker evidence than a
        // slightly over-limit reach. Sustained observations still catch up.
        let weight = clipped(travel * 2 / angle, 0.25, 1)
        return simd_slerp(expected, current, travel * weight / angle)
    }

    // At full extension a modest rotation at each joint can add up to a
    // large step at the tip. Give the entire chain one travel budget in
    // the chest or pelvis frame, so turning the torso does not slow a reach.
    @discardableResult
    func limitChain(_ rig:inout Rig, _ upper:Int, hand:Bool,
                    root:CameraPoint, mid:CameraPoint, end:CameraPoint, hipTransfer:simd_quatf?=nil,
                    budget:Float?=nil) -> Bool {
        let lower=upper+2,parent=hand ? 0:130
        guard rig.transforms[lower].active, prior.transforms[lower].active,
              prior.transforms[upper].active, prior.transforms[parent].active else {return false}
        let pivot=rig.transforms[upper].camera(root,1)
        let transfer=hipTransfer ?? (rig.transforms[parent].orientation(1)*prior.transforms[parent].orientation(1).inverse)
        let expected=pivot+transfer.act(prior.transforms[lower].camera(end,1)-prior.transforms[upper].camera(root,1))
        let step=simd_distance(expected,rig.transforms[lower].camera(end,1))
        // A short interval between different cameras can resolve depth
        // accumulated over a full exposure. Allow the same correction
        // floor as legPoint, with extra travel for the faster wrist.
        let limit=budget ?? (hand ? max(115,dt*5500):jumpLimit)
        guard step>limit else {return false}
        // Advance both relative rotations by the same fraction. Rebuild
        // against their two fixed lengths before checking rib clearance.
        var fraction=limit/step
        let a=frame(prior.transforms[upper],mid-root)
        let b=frame(prior.transforms[lower],end-mid)
        let c=frame(rig.transforms[upper],mid-root)
        let d=frame(rig.transforms[lower],end-mid)
        let proximal=rig.limbs[upper-10], distal=rig.limbs[lower-10]
        var q=simd_slerp(transfer*a,c,fraction)
        var r=q*simd_slerp(a.inverse*b,c.inverse*d,fraction)
        var bend=pivot+q.act(mid-root)*proximal.w
        // The wrist travels an arc. Refine a display correction if its
        // chord overshoots, before giving rib clearance final priority.
        if budget != nil {
            for _ in 0..<3 {
                let travel=simd_distance(expected,bend+r.act(end-mid)*distal.w)
                if travel<=limit+0.1 {break}
                fraction*=limit/travel
                q=simd_slerp(transfer*a,c,fraction)
                r=q*simd_slerp(a.inverse*b,c.inverse*d,fraction)
                bend=pivot+q.act(mid-root)*proximal.w
            }
        }
        rig.transforms[upper]=Bone.link(root,mid,pivot,bend,basis:q,width:proximal.x,scale:1)
        rig.transforms[lower]=Bone.link(mid,end,bend,bend+r.act(end-mid)*distal.w,basis:r,width:distal.x,scale:1)
        return true
    }

    // Compare both sides before fitting segment lengths. A mislabeled
    // elbow projected back onto its own sphere can look like a real reach.
    func exchanged(_ views: LimbViews, _ id: Int, _ points: [CameraPoint], _ name: String,
                   parent: Int, pivot: CameraPoint, in rig: Rig) -> Bool {
        let old = prior.transforms[parent], now = rig.transforms[parent]
        guard old.active, now.active else { return false }
        let transfer = now.orientation(1) * old.orientation(1).inverse
        let origin = now.camera(pivot, 1)
        let previous = old.camera(pivot, 1)
        var own: Float = 0, opposite: Float = 0
        for i in 0...1 {
            let confidence = views.confidence((i == 0 ? "right_" : "left_") + name)
            guard confidence != .zero, prior.transforms[id+i].active,
                  let measured = views.point(id+i, points[i], confidence) else { return false }
            func error(_ j: Int) -> Float {
                let last = prior.transforms[id+j].camera(points[j], 1)
                return simd_distance_squared(origin + transfer.act(last - previous), measured)
            }
            own += error(i)
            opposite += error(1-i)
        }
        let margin = 50 + dt * 950
        return opposite < 0.22 * own && own > 2 * margin * margin
    }
}

extension Rig {
    private static let armElbows = [CameraPoint(-212, -69, 1040), CameraPoint(212, -69, 1040)]

    // A new profile can resolve several frames of depth at once. Give
    // the displayed arm one exposure for the first correction. Keep a
    // nominal 30 Hz allowance for nearly coincident cameras and bound
    // slow feeds by the same horizon as the angular constraints.
    mutating func paceArms(from prior:Rig,dt:Float,solved:Rig?=nil,period:Float=1/30) -> Bool {
        let motion=LimbMotion(prior:prior,dt:dt)
        var changed=false
        for i in 0...1 {
            let root=Self.glenohumeral[i],mid=Self.armElbows[i],end=EndAtlas.wrist[i]
            let forearm=transforms[12+i]
            // Once correction has started, a second submission receives
            // only its elapsed time, even if the two timestamps coincide.
            let continuing=solved.map {
                simd_distance_squared(prior.transforms[12+i].camera(end,1),$0.transforms[12+i].camera(end,1))>0.001
            } ?? false
            let allowance:Float=(continuing ? dt:max(dt,clipped(period,1/30,LimbMotion.horizon)))*5500
            guard transforms[10+i].active,
                  motion.limitChain(&self,10+i,hand:true,root:root,mid:mid,end:end,budget:allowance) else {continue}
            changed=true
            clearRibs(10+i,root,mid,end)
            guard transforms[14+i].active else {continue}
            // Carry the observed articulation as a rigid unit about the
            // wrist. Missing links and their observation ages stay missing.
            let next=transforms[12+i],start=forearm.camera(end,1),target=next.camera(end,1)
            let q=motion.frame(next,end-mid)*motion.frame(forearm,end-mid).inverse
            let size=CameraPoint(repeating:limbs[4+i].w)
            func carry(_ bone:Bone) -> Bone {
                let p=target+q.act(bone.camera(end,1)-start)
                return Bone.basis(q*bone.orientation(1),size,pivot:end,target:p,scale:1)
            }
            transforms[14+i]=carry(transforms[14+i])
            let base=30+19*i
            for j in base..<(base+19) where transforms[j].active {transforms[j]=carry(transforms[j])}
        }
        return changed
    }

    mutating func mergeLimbs(_ a: Rig, _ b: Rig, offset: Float, front: PoseFrame, side: PoseFrame,
                             previous: Rig? = nil, dt: Float = 0, projection:PairedProjection?=nil,
                             single:(phone:Bool,lens:PairedProjection.Lens)?=nil,
                             armLens:PairedProjection.Lens?=nil) {
        var views = LimbViews(a:a,b:b,front:front,side:side,c:cos(offset),s:sin(offset),
                              projection:projection,single:single)
        // An asynchronous camera update can leave the pair's latest time
        // unchanged. Do not give a repeated timestamp a fresh motion budget.
        let motion = previous.flatMap { dt >= 0 && dt <= 0.25 ? LimbMotion(prior: $0, dt: dt) : nil }
        hiddenLinks.removeAll()
        let chest = CameraPoint(0, -77, 1315), pelvis = CameraPoint(0, -80, 811)
        let elbows = Self.armElbows
        views.assignArms(transforms[0], elbows, lengths:limbs)
        let knees = [CameraPoint(-73, -82, 374), CameraPoint(73, -82, 374)]
        let swappedShoulders = motion?.exchanged(views, 28, Self.glenohumeral, "shoulder", parent: 0, pivot: chest, in: self) == true
        let swappedArms = (swappedShoulders && (views.reverseFrontArms || views.reverseSideArms)) ||
            motion?.exchanged(views, 10, elbows, "elbow", parent: 0, pivot: chest, in: self) == true ||
            motion?.exchanged(views, 12, EndAtlas.wrist, "wrist", parent: 0, pivot: chest, in: self) == true
        let swappedLegs = motion?.exchanged(views, 16, knees, "knee", parent: 130, pivot: pelvis, in: self) == true ||
            motion?.exchanged(views, 18, EndAtlas.ankle, "ankle", parent: 130, pivot: pelvis, in: self) == true
        if guides.count < 4 {
            guides = [.zero, .zero, transforms[0].point(0, 1315),
                      transforms[130].point(0, 811, y: -80)]
        }
        for i in 0...1 {
            let name = i == 0 ? "right_" : "left_"
            let sign: Float = i == 0 ? -1 : 1
            let sc = Self.sternoclavicular[i], ac = Self.acromioclavicular[i], gh = Self.glenohumeral[i]
            let start = transforms[0].camera(sc, 1)
            let strength = views.confidence(name + "shoulder")
            let collar = views.basis(26 + i, strength)
            let blade = views.basis(28 + i, strength)
            let socket = blade.act(gh - ac)
            let rest = collar.act(ac - sc)
            let request = views.point(28 + i, gh, strength).map { $0 - socket - start } ?? rest
            // Keep the collar attached at the sternum and the scapula rigid
            // between AC and GH, even when the two shoulders overlap.
            let length = simd_length(rest)
            let reliable = simd_dot(request, rest) > 0.32 * length * length
            var tip = start + (reliable ? simd_normalize(request) * length : rest)
            transforms[26 + i] = Bone.link(sc, ac, start, tip, basis: collar, width: 1, scale: 1)
            transforms[28 + i] = Bone.basis(blade, CameraPoint(repeating: 1), pivot: ac, target: tip, scale: 1)
            if let motion {
                let hold = strength == .zero || swappedShoulders
                let clavicle = motion.rotation(26+i, parent: 0, in: self, rate: 3.6, hold: hold)
                transforms[26+i] = Bone.basis(clavicle, CameraPoint(repeating: 1), pivot: sc, target: start, scale: 1)
                tip = transforms[26+i].camera(ac, 1)
                let scapula = motion.rotation(28+i, parent: 26+i, in: self, rate: 5.5, hold: hold)
                transforms[28+i] = Bone.basis(scapula, CameraPoint(repeating: 1), pivot: ac, target: tip, scale: 1)
            }
            clearSocket(i,start)
            let shoulder = transforms[28+i].camera(gh, 1)
            guides[i] = V2(shoulder.x, shoulder.y)
            var arm=views
            if projection==nil, let armLens, !swappedShoulders, !swappedArms,
               motion?.prior.transforms[10+i].active == true {
                arm.projection=views.shoulderPair(name,socket:shoulder,lens:armLens)
            }
            mergeChain(arm, i, name, hand: true, start: shoulder, root: gh,
                       mid: elbows[i], end: EndAtlas.wrist[i], motion: motion, swapped: swappedArms,
                       swappedShoulders: swappedShoulders)
            let hip = CameraPoint(sign * 87, -80, 811)
            mergeChain(views, i, name, hand: false, start: transforms[130].camera(hip, 1),
                       root: hip, mid: knees[i], end: EndAtlas.ankle[i], motion: motion, swapped: swappedLegs)
        }
    }

    private mutating func mergeChain(_ views: LimbViews, _ i: Int, _ name: String, hand: Bool,
                                     start: CameraPoint, root: CameraPoint, mid: CameraPoint, end: CameraPoint,
                                     motion: LimbMotion?, swapped: Bool, swappedShoulders:Bool=false) {
        let upper = (hand ? 10 : 16) + i, lower = upper + 2
        var joint = views.confidence(name + (hand ? "elbow" : "knee"))
        // point() can discount a detector when its local chain was lost.
        // Preserve whether the wrist really disappeared from either image.
        let observedDistal = views.confidence(name + (hand ? "wrist" : "ankle"))
        var distal = observedDistal
        let upperSize = limbs[upper - 10], lowerSize = limbs[lower - 10]
        let a = simd_distance(root, mid) * upperSize.w
        let b = simd_distance(mid, end) * lowerSize.w
        let pairedElbow = hand && joint.min() >= 0.5 && !views.reverseFrontArms && !views.reverseSideArms
        var elbowConflict,wristConflict:LimbViews.ArmConflict?
        var middle = views.point(upper, mid, support: &joint, pairedElbow: pairedElbow, conflict:&elbowConflict)
        var tip = views.point(lower, end, support: &distal, pairedElbow: pairedElbow, conflict:&wristConflict)
        let folded = !hand && start.z>0.75*simd_length(start)
        var heldHipTransfer:simd_quatf?, observedHipTransfer:simd_quatf?
        var carriedAnkle: (point:CameraPoint, basis:simd_quatf)?
        var inferredElbow=false
        var upperBasis:simd_quatf?,lowerBasis:simd_quatf?
        if hand,joint == .zero,!swapped,views.confidence(name+"shoulder").max()>=0.35 {
            let chest=transforms[0].orientation(1)
            var arm:CameraPoint?,expected:CameraPoint?
            if let prior=motion?.prior.transforms,prior[upper].active {
                let transfer=chest*prior[0].orientation(1).inverse
                let origin=prior[upper].camera(root,1)
                arm=transfer.act(prior[upper].camera(mid,1)-origin)
                upperBasis=transfer*prior[upper].orientation(1)
                if prior[lower].active {
                    expected=start+transfer.act(prior[lower].camera(end,1)-origin)
                    lowerBasis=transfer*prior[lower].orientation(1)
                }
            }
            let pole=chest.act(CameraPoint(i==0 ? -0.32:0.32,0.35,-1))
            if let wrist=views.independentWrist(i,name,quality:&distal,expected:expected),
               let bend=Self.hingePosition(start,wrist,upper:a,lower:b,previous:arm,preferred:pole) {
                middle=bend
                tip=wrist
                inferredElbow=true
            }
        }
        if !hand {
            let pelvis=transforms[130].orientation(1)
            var thigh:CameraPoint?
            if let motion,motion.prior.transforms[130].active {
                let old=motion.prior.transforms
                // When the hip rises above the shoulders, the fitted
                // pelvis pitches with the chest. A hidden, bent leg need
                // not follow that arc. Carry only the turn of the hip line
                // when the hip is paired, otherwise keep the prior axes.
                var transfer=pelvis*old[130].orientation(1).inverse
                if start.y<0,distal == .zero,joint.y==0,old[lower].active,
                   !LimbViews.upright(old[lower].camera(end,1)-old[lower].camera(mid,1)) {
                    let lateral=CameraPoint(1,0,0)
                    if views.confidence(name+"hip").min()>=0.5 {
                        transfer=simd_quatf(from:old[130].orientation(1).act(lateral),to:pelvis.act(lateral))
                    } else {transfer=simd_quatf(angle:0,axis:lateral)}
                    heldHipTransfer=transfer
                }
                let origin=old[130].camera(root,1)
                func offset(_ id:Int,_ point:CameraPoint)->CameraPoint? {
                    guard old[id].active else {return nil}
                    let d=old[id].camera(point,1)-origin
                    // When only the side view remains, a pelvic lift
                    // does not imply the planted leg swung sideways.
                    if joint.x==0,distal.x==0,distal.y>0.5,LimbViews.upright(d) {
                        let ray=CameraPoint(views.s,0,views.c)
                        let moved=transfer.act(d)
                        return moved+simd_dot(d-moved,ray)*ray
                    }
                    return transfer.act(d)
                }
                thigh=offset(upper,mid)
                // With only an ankle ray, the two possible depths can
                // be far apart. A just-hidden pose may break that tie,
                // but cannot supply a missing ankle or keep a shoe alive.
                var lastAnkle=offset(lower,end).map{start+$0}
                if !swapped, tip != nil, joint == .zero, distal.min()==0, distal.max()>=0.5, views.projection != nil,
                   let shin=motion.hiddenLink(lower) {
                    let q:simd_quatf
                    if let leg=motion.hiddenLink(upper) {
                        q=pelvis*leg.rotation
                        thigh=q.act(mid-root)*upperSize.w
                    } else {
                        q=transfer*old[upper].orientation(1)
                    }
                    if let thigh {lastAnkle=start+thigh+(q*shin.rotation).act(end-mid)*lowerSize.w}
                }
                let lastKnee=thigh.map{start+$0}
                let span=start-transforms[130].camera(root*CameraPoint(-1,1,1),1)
                if let solve=views.legTargets(name,hip:start,thigh:a,shin:b,
                    lateral:pelvis.act(CameraPoint(1,0,0)),localKnee:middle,lastKnee:lastKnee,lastAnkle:lastAnkle,
                    oppositeAnkle:swapped ? nil:offset(19-i,EndAtlas.ankle[1-i]).map{start+$0},
                    span:span,folded:folded,allowProfile:!swapped && tip==nil) {
                    middle=solve.knee
                    tip=solve.ankle
                    // The recovered leg is constrained in camera space.
                    // Do not add the hidden pelvis pitch to either limit.
                    if views.projection==nil,tip != nil {
                        observedHipTransfer=simd_quatf(angle:0,axis:CameraPoint(1,0,0))
                    }
                    // Two legal link rotations can add up to a large
                    // foot jump. Limit the combined correction when a
                    // stereo ankle has no knee, or a single view must
                    // pick a depth for a standing leg. A horizontal
                    // leg needs the full correction during a fold.
                    let stereoFoot = joint == .zero && distal.min()>0.5
                    let monocular = (joint+distal).min()==0 && simd_dot(joint,distal)>0.25
                    if let lastAnkle,let ankle=tip,
                       stereoFoot || (monocular && LimbViews.upright(lastAnkle-start) && LimbViews.upright(ankle-start)) {
                        let d=ankle-lastAnkle
                        if simd_length(d)>motion.jumpLimit {
                            let limited=lastAnkle+simd_normalize(d)*motion.jumpLimit
                            if Self.hingeReachable(simd_distance(limited,start),upper:a,lower:b) {tip=limited}
                        }
                    }
                } else if !swapped,joint == .zero,tip==nil,let lastKnee,let lastAnkle,
                          let observed=views.splitAnkle(name,lastKnee:lastKnee,lastAnkle:lastAnkle,shin:b),
                          simd_distance(observed,lastAnkle)<=motion.jumpLimit {
                    tip=observed
                } else if !swapped,joint == .zero,thigh==nil,let foot=tip,
                          let target=views.extendedAnkle(i,hip:start,span:span,reach:a+b,local:foot,
                              obstructed:foldsIntoRibs(start,foot,a,b,pelvis)) {
                    tip=target
                } else if !swapped,joint == .zero,thigh==nil,(tip==nil || start.y<0),
                          let recovered=views.ankleReturn(i,hip:start,span:span,reach:a+b,shin:b) {
                    tip=recovered
                } else {
                    middle=motion.legPoint(views,upper,mid,&joint,expected:lastKnee)
                    tip=motion.legPoint(views,lower,end,&distal,expected:lastAnkle)
                    // The knee may retain its shared depth after the shin
                    // has expired. With one returning ankle observation,
                    // transfer the local shin's depth relative to that
                    // knee, preserving the local transverse components.
                    if lastAnkle==nil,let knee=middle,let target=tip,distal.min()==0,
                       !swapped,simd_dot(joint,distal)>0.25 {
                        let source=distal.x>0 ? views.a:views.b
                        let local=source.transforms[lower].camera(mid,1)
                        let axis=distal.x>0 ? CameraPoint(0,0,1):CameraPoint(views.s,0,views.c)
                        tip=target+axis*simd_dot(knee-local,axis)
                    }
                }
                if !swapped,folded {
                    let lateral=pelvis.act(CameraPoint(1,0,0))
                    func direction(_ key:String,_ target:CameraPoint?)->CameraPoint? {
                        guard let target else {return nil}
                        return views.croppedLeg(name,key,lateral:lateral,estimate:target-start)
                    }
                    let knee=direction("knee",middle),ankle=direction("ankle",tip)
                    if let knee {middle=start+a*knee}
                    // A single ray does not establish full extension.
                    // Preserve the last flexion when both knees are lost.
                    if let ankle {
                        let reach=joint == .zero ? lastAnkle.map{simd_distance($0,start)}:nil
                        tip=start+(reach ?? a+b)*ankle
                    }
                    if knee != nil || ankle != nil {
                        upperBasis=old[upper].active ? transfer*old[upper].orientation(1):pelvis
                    }
                }
                if tip==nil,let lastAnkle,joint != .zero,!swapped {
                    carriedAnkle=(lastAnkle,transfer*old[lower].orientation(1))
                }
            }
            if joint == .zero,let ankle=tip,distal != .zero {
                // An ankle ray alone cannot set knee flexion. For a
                // standing leg, gently bias the bend toward the positive
                // hinge direction while the knee remains hidden. Only the
                // pole changes, leaving the observed ankle unconstrained.
                if distal.x==0,distal.y>0.5,LimbViews.upright(ankle-start),let old=thigh,let motion {
                    let pole=simd_cross(ankle-start,pelvis.act(CameraPoint(1,0,0)))
                    thigh=old+pole*min(0.24,4.5*motion.dt)
                }
                middle=Self.hingePosition(start,ankle,upper:a,lower:b,previous:thigh,
                                          preferred:pelvis.act(CameraPoint(0,-1,0)))
            }
        }
        var anchor: CameraPoint?
        transforms[upper] = Bone()
        transforms[lower] = Bone()
        if var measured = middle, simd_distance(measured, start) > 1 {
            let stereo = hand && joint.min() == 0 && joint.max() > 0
                ? views.stereoWrist(name,quality:joint,start:start,upper:a,lower:b) : nil
            // The remaining camera has no measurement along its optical
            // axis. Carry that component of the elbow in the moving upper
            // body frame instead of accepting a new monocular depth guess.
            if hand, joint.min() == 0, joint.max() > 0, let motion,
               motion.prior.transforms[upper].active {
                let last = motion.prior.transforms[upper]
                let transfer = transforms[0].orientation(1) * motion.prior.transforms[0].orientation(1).inverse
                var expected = start + transfer.act(last.camera(mid,1)-last.camera(root,1))
                if joint.x==0 {
                    // An overhead arm can run almost tangentially to a
                    // profile ray. In that case the torso's rotation is
                    // much stronger evidence than a depth sign change.
                    let body=transforms[0].orientation(1)
                    let up=body.act(CameraPoint(0,0,1))
                    let support=clipped((simd_dot(up,expected-start)/a-0.62)/0.24,0,1)
                    let plane=body.act(CameraPoint(i==0 ? -0.12:0.12,0,0.99))
                    expected+=(start+plane*a-expected)*(support*0.64)
                }
                let ray = joint.x == 0 ? CameraPoint(views.s,0,views.c) : CameraPoint(0,0,1)
                // With unequal frame rates, the closest pair can arrive
                // after most of the angular budget was spent. Let a wider
                // pair challenge depth only if the local upper arm also
                // points across the shoulder plane, clear of tangency.
                let depth = simd_dot(measured-start,ray)
                let disagrees = depth*simd_dot(expected-start,ray) < 0 && abs(depth) > 0.20*a
                let wrist = disagrees || abs(views.front.time-views.side.time) <= 0.020 ? stereo : nil
                // Do not use the reach fallback to reintroduce a stereo
                // wrist deliberately withheld for timing.
                let arm = views.singleArm(name+"elbow",quality:joint,start:start,length:a,expected:expected,
                                          wrist:wrist.map{($0,b)},forearm:stereo==nil ? b:nil)
                let corrected = arm?.point ?? (measured + simd_dot(expected-measured,ray)*ray)
                if let wrist=arm?.wrist {tip=wrist}
                if simd_distance(corrected,start) > 1 { measured = corrected }
            }
            // Reacquiring a raised arm in profile gives no signed depth along
            // the shoulder line. Start at the same shoulder's sagittal plane
            // when its projected direction is clear, then transport as usual.
            if hand, joint.x == 0, joint.y > 0.5, distal.x == 0,
               motion?.prior.transforms[upper].active != true, !swapped {
                let body = transforms[0].orientation(1)
                let lateral = body.act(CameraPoint(1,0,0))
                let up = body.act(CameraPoint(0,0,1))
                let expected = start + a * (up + lateral * (i == 0 ? -0.12:0.12))
                if abs(simd_dot(lateral, CameraPoint(views.s,0,views.c))) > 0.85,
                   let arm = views.singleArm(name+"elbow",quality:joint,start:start,length:a,expected:expected),
                   simd_dot(arm.point-start,up) > 0.4*a, views.aboveFront(arm.point) {
                    measured = arm.point
                }
            }
            if !swapped,!swappedShoulders,let elbowConflict,
               let elbow=views.relativeAim(elbowConflict,name,wrist:false,root:start,length:a,estimate:measured) {
                measured=elbow
            }
            // Losing one wrist removes the relative arm check. A small
            // height error can then make the elbow jump to the single-view
            // depth and back. Accept the wider stereo fit only if it better
            // preserves both link length and the transported arm direction.
            if hand,!swapped,!swappedShoulders,let conflict=elbowConflict,
               observedDistal.min()==0,distal.max()>=0.5,joint.min()>=0.70,
               views.front.personCount==1,views.side.personCount==1,
               abs(views.front.time-views.side.time)<=0.050,
               let motion,motion.prior.transforms[upper].active,
               transforms[0].active,motion.prior.transforms[0].active,
               conflict.gap<a*0.30,simd_distance(start,conflict.point)>1,let projection=views.projection {
                let p=conflict.point
                // Preserve the depth branch along the surviving view. Near
                // tangency a small change of sign can reverse a later reach
                // when the second camera also loses the elbow.
                let phone=observedDistal.x==0
                let ray=projection.ray(pixel:phone ? conflict.phone:conflict.mac,side:phone).direction
                let prior=motion.prior.transforms[upper]
                let q=transforms[0].orientation(1)*motion.prior.transforms[0].orientation(1).inverse
                let carried=q.act(prior.camera(mid,1)-prior.camera(root,1))
                func lengthError(_ target:CameraPoint)->Float {abs(simd_distance(start,target)-a)}
                func step(_ target:CameraPoint)->Float {simd_distance(a*simd_normalize(target-start),carried)}
                // Require more reduction in endpoint travel than the
                // disagreement that originally disqualified the two rays.
                if simd_dot(measured-start,ray)*simd_dot(p-start,ray)>0,
                   lengthError(p)<lengthError(measured),step(p)+conflict.gap<step(measured) {
                    measured=p
                }
            }
            var bend = start + simd_normalize(measured - start) * a
            // Without stereo agreement, anchor the arm in the view
            // that sees the elbow. The other wrist can constrain depth.
            let isolated = hand && joint.min()==0 && joint.max()>0.5 && distal.min()>0.5 &&
                views.projection != nil && stereo == nil && !views.reverseFrontArms && !views.reverseSideArms
            if hand,!inferredElbow,let wrist = views.wrist(i, quality: distal, elbow: bend, length: b) {
                tip = wrist
            } else if hand,!inferredElbow,distal.min()==0 || isolated {
                // A profile wrist can disappear above the image, then
                // return before the front view sees it. Carry forearm
                // direction with the upper arm, never across the chest.
                var expected=bend+simd_normalize(bend-start)*b
                if let motion,motion.prior.transforms[lower].active,
                   motion.prior.transforms[upper].active {
                    let upperBone=motion.prior.transforms[upper],lowerBone=motion.prior.transforms[lower]
                    let axis=upperBone.camera(mid,1)-upperBone.camera(root,1)
                    let delta=lowerBone.camera(end,1)-lowerBone.camera(mid,1)
                    let carry=simd_quatf(from:simd_normalize(axis),to:simd_normalize(bend-start))
                    expected=bend+carry.act(delta)
                    if distal.x==0,joint.x==0 {
                        let up=transforms[0].orientation(1).act(CameraPoint(0,0,1))
                        let overhead=clipped((simd_dot(up,bend-start)/a-0.65)/0.25,0,1)
                        let aligned=clipped((simd_dot(up,expected-bend)/b-0.45)/0.4,0,1)
                        expected+=(bend+(bend-start)*(b/a)-expected)*(overhead*aligned*0.7)
                        if views.projection==nil,let measured=tip {
                            let ray=CameraPoint(views.s,0,views.c)
                            tip=measured+ray*(simd_dot(expected-measured,ray)*overhead*aligned)
                        }
                    }
                }
                // A local wrist can still refer to the old elbow depth.
                // If it would overextend the corrected forearm, allow the
                // carried depth to compete even with a flexed elbow. The
                // second wrist ray must still corroborate the result.
                let stretched=tip.map{simd_distance($0,bend)>1.38*b} ?? false
                let extended=simd_distance(expected,start)>0.95*(a+b)
                if !isolated || stretched || extended,
                   let tracked=views.singleArm(name+"wrist",quality:isolated ? joint:distal,start:bend,length:b,expected:expected) {
                    tip = isolated ? views.resolveWrist(name+"wrist",otherIsPhone:joint.x>0,carried:tracked.point,
                                                        local:tip,length:b,extended:extended) : tracked.point
                }
            }
            if !swapped,let wristConflict,distal.min()>=0.5,let fallback=tip,
               let wrist=views.relativeAim(wristConflict,name,wrist:true,root:bend,length:b,estimate:fallback) {
                tip=wrist
            }
            // With just one connected arm, reject a wrist that would
            // stretch the forearm before it can drag the elbow across
            // the body. Prefer a paired elbow to a suspect wrist. If
            // only the wrist is paired, require it to fit both links.
            let oneChain = views.a.transforms[lower].active != views.b.transforms[lower].active
            if oneChain, let candidate = tip, simd_distance(candidate,bend) > 1.38*b {
                if pairedElbow, distal.min() >= 0.5 {
                    let source = views.a.transforms[lower].active ? views.a : views.b
                    tip = source.transforms[lower].camera(end,1)
                } else if let stereo, simd_distance(stereo,start) < a+b,
                          abs(simd_distance(stereo,bend)-b) < 0.38*b {
                    tip = stereo
                }
            }
            if hand,!swapped,!swappedShoulders,(oneChain || tip==nil),observedDistal.min()>0.5,
               let single=views.single {
                var depth=tip
                if depth==nil,let old=motion?.prior.transforms,old[lower].active,old[upper].active {
                    depth=start+old[lower].camera(end,1)-old[upper].camera(root,1)
                }
                if let depth,
                   var wrist=views.supportedWrist(name,elbow:joint,bend:bend,length:b,depth:depth),
                   simd_distance(wrist,start)<1.20*(a+b) {
                    // A shared reference error in the local arm can put
                    // the elbow on the wrong side of a straight reach.
                    // Share that displacement by link length before IK.
                    // Taper small jitter and corrections approaching a
                    // full forearm reversal. A carried depth alone tells
                    // us nothing about an error in the current elbow.
                    if let tip {
                        // A wrist alone cannot reliably shorten the other
                        // camera's reach. Keep that chain's image components
                        // and project its prior depth onto the interval
                        // between the two estimates.
                        if views.confidence(name+"shoulder")[single.phone ? 1:0]<0.5,
                           simd_distance_squared(wrist,start)<simd_distance_squared(tip,start) {
                            let axis=single.phone ? CameraPoint(0,0,1):CameraPoint(views.s,0,views.c)
                            let change=simd_dot(wrist-tip,axis)
                            wrist=tip
                            if let old=motion?.prior.transforms,old[upper].active,old[lower].active {
                                let last=start+old[lower].camera(end,1)-old[upper].camera(root,1)
                                let previous=simd_dot(last-tip,axis)
                                wrist+=axis*clipped(previous,min(0,change),max(0,change))
                            }
                        }
                        let correction=wrist-tip
                        let span=simd_length(correction)/b
                        let weight=max(0,min(span,2-span))
                        let shifted=measured+correction*(a/(a+b)*weight)
                        if simd_distance(shifted,start)>1 {
                            measured=shifted
                            bend=start+simd_normalize(measured-start)*a
                        }
                    }
                    tip=wrist
                }
            }
            if let tip, simd_distance(tip, bend) > 1 {
                // Project both residuals onto the two fixed-length spheres.
                // Trust the elbow/knee directly rather than inferring a bend
                // plane from a nearly straight wrist or ankle vector.
                let weight = clipped((distal.x + distal.y) / max(0.2, joint.x + joint.y), 0.2, 1.5)
                for _ in 0..<4 {
                    guard simd_distance(tip, bend) > 1 else { break }
                    let suggested = tip + simd_normalize(bend - tip) * b
                    let d = measured - start + weight * (suggested - start)
                    guard simd_length(d) > 1 else { break }
                    bend = start + simd_normalize(d) * a
                }
                // The extra wrist ray can guide the final forearm without
                // dragging the elbow through an ambiguous depth during fitting.
                var target = tip
                if oneChain, !pairedElbow, joint.max() >= 0.5, let stereo {
                    let excess = simd_distance(stereo, start) - (a + b)
                    if excess < 0 {
                        target = stereo
                    } else if !swapped, !swappedShoulders, let motion {
                        target = motion.wristAim(tip, stereo, excess: excess, start: start, bend: bend,
                                                  lengths: (a,b), chest: transforms[0].orientation(1),
                                                  upper: upper, lower: lower, pivots: (root,mid,end))
                    }
                }
                if simd_distance(target, bend) > 1 {
                    let last = bend + simd_normalize(target - bend) * b
                    let source=lowerBasis ?? (views.a.transforms[lower].active || views.b.transforms[lower].active
                        ? views.basis(lower,distal):views.basis(upper,joint))
                    transforms[lower] = Bone.link(mid, end, bend, last, basis: source,
                                                  width: lowerSize.x, scale: 1)
                    anchor = last
                }
            }
            // A hidden foot should not swing forward in lockstep with a
            // lifting knee. Balance the nearest point on the shin sphere
            // with keeping the heel under its previous horizontal position.
            // Neither estimate feeds back into the observed thigh.
            if let carriedAnkle {
                let oldShin=carriedAnkle.basis.act(end-mid)*lowerSize.w
                var d=carriedAnkle.point-bend
                // The rotation limit below can reject a new knee long
                // after this point. Keep an unseen shin from compensating
                // for the entire rejected swing in the opposite direction.
                if let motion,folded,simd_distance(d,oldShin)>motion.jumpLimit {
                    d=oldShin
                }
                if simd_length(d)>0.35*b {
                    let down=transforms[130].orientation(1).act(CameraPoint(0,0,-1))
                    let drop=simd_dot(d,down),horizontal=d-drop*down
                    let h=sqrt(max(0,b*b-simd_length_squared(horizontal)))
                    var direction=simd_normalize(d)
                    if drop>0,h>0 {
                        let support=clipped(min(drop,h)/(0.5*b),0,1)
                        direction=simd_normalize(direction+(horizontal+h*down)*(support/b))
                    }
                    transforms[lower]=Bone.link(mid,end,bend,bend+direction*b,
                                                basis:carriedAnkle.basis,width:lowerSize.x,scale:1)
                }
            }
            transforms[upper] = Bone.link(root, mid, start, bend, basis: upperBasis ?? views.basis(upper,joint),
                                          width: upperSize.x, scale: 1)
        }

        // Rebuild from proximal to distal. Constraining the projected
        // endpoints independently would open gaps at elbows and wrists.
        let liveHip = !hand && views.confidence(name+"hip").max()>=0.30
        func bridge(_ id: Int, missing: Bool, pocket: Bool = false) -> Bool {
            limbGaps[id-10] = 0
            guard let motion, missing || swapped, motion.prior.transforms[id].active else { return false }
            let age = motion.prior.limbGaps[id-10] + motion.dt
            limbGaps[id-10] = age
            return age < (liveHip ? 0.55:0.25) || pocket
        }
        // A tracked wrist alone produces a full rest hand in either local
        // rig. Never let those inferred fingers renew their own observation.
        var observed = views.distal(i, hand: hand, quality: distal)
        var pocket = false
        if hand {
            func resolved(_ frame: PoseFrame, _ rig: Rig) -> Bool {
                guard rig.transforms[14+i].active, let p = frame.extremities.hands[i]?.points,
                      p.count == 21, p[0] != nil else { return false }
                var rays = 0
                for j in stride(from: 5, through: 17, by: 4) where p[j] != nil && p[j+1] != nil && p[j+2] != nil {
                    rays += 1
                }
                return rays >= 3
            }
            let front = resolved(views.front, views.a), side = resolved(views.side, views.b)
            if !swapped && (front || side) {
                if front != side { observed = front ? views.a : views.b }
                handAge[i] = 0
            } else if let motion, !swapped, joint != .zero, transforms[upper].active,
                      views.confidence(name+"hip") != .zero || views.confidence("root") != .zero,
                      motion.prior.handAge[i] + motion.dt < 0.55,
                      motion.prior.wristAtHip(i) {
                handAge[i] = motion.prior.handAge[i] + motion.dt
                pocket = true
            } else {
                handAge[i] = .infinity
            }
        }
        if let motion {
            let axes = [mid - root, end - mid]
            for j in 0...1 {
                let id = upper + 2*j
                let parent = j == 0 ? (hand ? 28+i : 130) : upper
                let missing = !transforms[id].active || (j == 0 ? hand && joint == .zero && !inferredElbow : distal == .zero)
                let hold = bridge(id, missing: missing, pocket: pocket && id == lower)
                guard transforms[parent].active, hold || !missing else {
                    // A paired wrist can outlive the connected arm by
                    // one exposure. Preserve the angular bound in that
                    // gap, but let an entirely unseen arm reacquire freely.
                    if !hand || views.confidence(name+"wrist").min() >= 0.5 {
                        hiddenLinks[id] = motion.retireLink(id, parent: parent, axis: axes[j])
                    }
                    transforms[id] = Bone()
                    continue
                }
                let rate: Float = hand ? (j == 0 ? 10 : 13) : (j == 0 ? 7.5 : 10)
                let projected = id == lower && carriedAnkle != nil && transforms[id].active
                // A single knee ray can disagree with a stereo ankle,
                // or the other camera may see only the ankle. Aim from
                // the rate-limited knee to avoid moving the foot twice.
                if !hand,j==1,!hold,let tip,joint.min()==0,joint.max()>=0.5,
                   distal.max()>=0.5,(distal.min()>=0.5 || simd_dot(joint,distal)==0) {
                    let base=transforms[parent].camera(mid,1)
                    if simd_distance(base,tip)>0.5*b {
                        transforms[id]=Bone.link(mid,end,base,base+simd_normalize(tip-base)*b,
                            basis:transforms[id].orientation(1),width:lowerSize.x,scale:1)
                    }
                }
                let transfer = hold ? heldHipTransfer : observedHipTransfer
                let q = motion.rotation(id, parent: parent, in: self, rate: rate, hold: hold && !projected,
                                        axis: axes[j], hipTransfer: j == 0 ? transfer : nil)
                let pivot = j == 0 ? root : mid
                let base = transforms[parent].camera(pivot, 1)
                let size = limbs[id-10]
                transforms[id] = Bone.link(pivot, pivot + axes[j], base, base + q.act(axes[j]) * size.w,
                                           basis: q, width: size.x, scale: 1)
            }
            motion.limitChain(&self,upper,hand:hand,root:root,mid:mid,end:end,hipTransfer:observedHipTransfer)
            anchor = transforms[lower].active ? transforms[lower].camera(end, 1) : nil
        }

        if hand, transforms[upper].active {
            clearRibs(upper, root, mid, end)
            anchor = transforms[lower].active ? transforms[lower].camera(end, 1) : nil
        }
        let base = (hand ? 30 : 68) + 19 * i
        // Preserve articulation relative to the moving forearm. A raised
        // elbow or a wrist leaving the hip ends the extra grace immediately.
        if pocket && !wristAtHip(i) {
            handAge[i] = .infinity
            pocket = false
            if limbGaps[lower-10] >= 0.25 { transforms[lower] = Bone(); anchor = nil }
        }
        // A distal detector may survive a lost chain. Never leave a hand
        // or shoe floating without an attached forearm or shin.
        if anchor == nil || (!hand && distal == .zero) {observed=nil}
        let hold = bridge(upper + 4, missing: observed == nil || pocket, pocket: pocket) && anchor != nil
        guard let source = hold ? motion?.prior : observed else {
            transforms[upper + 4] = Bone()
            for j in base..<(base + 19) { transforms[j] = Bone() }
            return
        }
        let donor = source.transforms[upper + 4]
        let size = CameraPoint(repeating: limbs[upper - 6].w)
        transforms[upper + 4] = donor
        let q = anchor == nil ? nil : motion?.rotation(upper + 4, parent: lower, in: self, rate: 14, hold: hold)
        let palm = Bone.basis(q ?? donor.orientation(1), size, pivot: end,
                              target: anchor ?? donor.camera(end, 1), scale: 1)
        transforms[upper + 4] = palm
        var index = base
        for digit in 0..<5 {
            var parent = palm
            for j in 0..<(digit == 0 ? 3 : 4) {
                let child = source.transforms[index]
                if child.active && (hand || j > 0) {
                    let pivot = hand ? EndAtlas.hand[i][digit][j] : EndAtlas.mtp[i][digit]
                    transforms[index] = child
                    let parentID = j == 0 ? upper + 4 : index - 1
                    let rotation = motion?.rotation(index, parent: parentID, in: self, rate: 19, hold: hold)
                    parent = Bone.basis(rotation ?? child.orientation(1), size, pivot: pivot,
                                        target: parent.camera(pivot, 1), scale: 1)
                }
                transforms[index] = parent
                index += 1
            }
        }
    }

    // Test the same hinge the unobserved knee would use. Expand the
    // fitted rib ellipsoid by the approximate 50 mm thigh radius in
    // atlas space, then find the closest point along the thigh segment.
    private func foldsIntoRibs(_ hip:CameraPoint,_ foot:CameraPoint,_ thigh:Float,
                               _ shin:Float,_ pelvis:simd_quatf)->Bool {
        // An ankle below the hip along the trunk axis is compatible
        // with a crouch even when the thigh grazes the expanded ribs.
        guard simd_dot(foot-hip,hip)<0,
              let knee=Self.hingePosition(hip,foot,upper:thigh,lower:shin,previous:nil,
                                         preferred:pelvis.act(CameraPoint(0,-1,0))) else {return false}
        let (q,center,rib)=ribFrame()
        guard rib.min()>1 else {return false}
        let radii=rib+50
        let p=q.inverse.act(hip-center)/radii
        let d=q.inverse.act(knee-hip)/radii
        let t=clipped(-simd_dot(p,d)/simd_length_squared(d),0,1)
        return simd_length_squared(p+t*d)<1
    }

    private func ribFrame()->(simd_quatf,CameraPoint,CameraPoint) {
        let chest=transforms[0]
        let axial=hypot(simd_length(chest.dz),chest.depth.z)
        let center=chest.camera(CameraPoint(0,-79-26*bands[10].y,1174),1)
        return (chest.orientation(1),center,CameraPoint(164*bands[10].x,137*bands[10].y,238*axial))
    }

    // Rotate the entire shoulder about the sternum. Preserve both link
    // lengths and the angle at AC. The gradient along the SC-to-GH sphere
    // gives the shortest local step out of the moving chest.
    private mutating func clearSocket(_ i:Int,_ start:CameraPoint) {
        let (q,center,radii)=ribFrame()
        guard radii.min()>1 else {return}
        let sc=Self.sternoclavicular[i],ac=Self.acromioclavicular[i],gh=Self.glenohumeral[i]
        let clavicle=transforms[26+i],blade=transforms[28+i]
        let a=q.inverse.act(start-center)
        let v=q.inverse.act(blade.camera(gh,1)-start)
        let r=simd_length(v), p=(a+v)/radii
        guard simd_length_squared(p)<1,r>1 else {return}
        let normal=p/radii
        let initial=v/r
        let tangent=normal-initial*simd_dot(normal,initial)
        // If the tangent points back through a wide chest, search
        // outward from the attachment instead. Keep the last feasible
        // direction as the far endpoint of the contact bracket.
        var safe=simd_length_squared(tangent)>1e-12 ? simd_normalize(tangent) : CameraPoint.zero
        if safe == .zero || simd_length_squared((a+r*safe)/radii)<1 {
            safe=simd_normalize(a/radii/radii)
            for _ in 0..<3 where simd_length_squared((a+r*safe)/radii)<1 {
                safe=simd_normalize((a+r*safe)/radii/radii)
            }
        }
        guard simd_length_squared((a+r*safe)/radii)>=1 else {return}
        var lo:Float=0,hi:Float=1
        for _ in 0..<14 {
            let m=(lo+hi)*0.5
            let trial=initial+(safe-initial)*m
            guard simd_length_squared(trial)>1e-10 else {lo=m;continue}
            let axis=simd_normalize(trial)
            if simd_length_squared((a+r*axis)/radii)<1 {lo=m} else {hi=m}
        }
        let target=simd_normalize(initial+(safe-initial)*hi)
        let delta=simd_quatf(from:q.act(initial),to:q.act(target))
        transforms[26+i]=Bone.basis(delta*clavicle.orientation(1),CameraPoint(repeating:1),pivot:sc,target:start,scale:1)
        let tip=transforms[26+i].camera(ac,1)
        transforms[28+i]=Bone.basis(delta*blade.orientation(1),CameraPoint(repeating:1),pivot:ac,target:tip,scale:1)
    }

    // Bound atlas part 0 in the *moving* thorax frame, including the
    // scanned width, depth and spine length. Test the whole segment: a
    // wrist and elbow can both be outside while the forearm cuts the ribs.
    // This runs after angular limiting and before attaching the hand.
    private mutating func clearRibs(_ upper: Int, _ root: CameraPoint, _ mid: CameraPoint, _ end: CameraPoint) {
        let (q,center,radii)=ribFrame()
        guard radii.min()>1 else { return }
        func clear(_ start: CameraPoint,_ goal: CameraPoint,_ length: Float) -> CameraPoint {
            let p = q.inverse.act(start-center)/radii
            let d = q.inverse.act(goal-start)
            let radius = simd_length(p)
            guard radius>0.01,simd_length_squared(d)>0.001 else { return goal }
            let direction = simd_normalize(d)
            func enters(_ axis: CameraPoint) -> Bool {
                let delta = axis*length/radii
                let t = clipped(-simd_dot(p,delta)/simd_length_squared(delta),0,1)
                return simd_length_squared(p+t*delta) < min(1,simd_length_squared(p))-0.00001
            }
            if !enters(direction) { return start+q.act(direction*length) }
            // Move only as far as first contact. A tangent to the infinite
            // ray would snap a hand that barely brushed the lower ribs.
            let radial = p/radius, v = direction/radii
            let across = v-radial*simd_dot(v,radial)
            let axis = abs(radial.z)<0.9 ? CameraPoint(0,0,-1):CameraPoint(1,0,0)
            let safe = simd_normalize((simd_length_squared(across)>1e-12 ? across:simd_cross(radial,axis))*radii)
            var low:Float = 0, high:Float = 1
            for _ in 0..<12 {
                let t = (low+high)*0.5
                let axis = simd_normalize(direction*(1-t)+safe*t)
                if enters(axis) {low=t} else {high=t}
            }
            return start+q.act(simd_normalize(direction*(1-high)+safe*high)*length)
        }
        var start = transforms[upper].camera(root,1)
        var swing = simd_quatf(angle:0,axis:CameraPoint(1,0,0))
        for (index,a,b) in [(upper,root,mid),(upper+2,mid,end)] where transforms[index].active {
            let link = transforms[index], size = limbs[index-10]
            let goal = link.camera(b,1)
            // Carry the existing elbow angle with a redirected humerus.
            // Pulling the forearm back toward the rejected wrist position
            // would amplify a gentle contact into a large angular step.
            let delta = goal-link.camera(a,1)
            let target = clear(start,start+swing.act(delta),simd_distance(a,b)*size.w)
            if simd_distance_squared(goal,target)>0.000001 || simd_distance_squared(start,link.camera(a,1))>0.000001 {
                if index==upper {
                    swing=simd_quatf(from:simd_normalize(delta),to:simd_normalize(target-start))
                }
                transforms[index] = Bone.link(a,b,start,target,basis:link.orientation(1),width:size.x,scale:1)
            }
            start=target
        }
    }

    // Compare in the turning pelvis frame, independent of lens scale.
    // Both front and back pockets are close to the same-side hip socket.
    private func wristAtHip(_ i: Int) -> Bool {
        let pelvis = transforms[130], forearm = transforms[12+i]
        guard pelvis.active, forearm.active else { return false }
        let side:Float = i == 0 ? -1 : 1
        let hip = pelvis.camera(CameraPoint(side*87,-80,811),1)
        let d = pelvis.orientation(1).inverse.act(forearm.camera(EndAtlas.wrist[i],1)-hip)
        return (-95...175).contains(side*d.x) && abs(d.y)<205 && abs(d.z)<175
    }
}

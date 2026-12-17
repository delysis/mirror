import Foundation
import simd

// Camera depth of each segment is expressed as the fraction of its own
// length pointing towards the lens. Elevation and reach are thorax-relative.
struct ArmEstimate {
    var upper:Float=0
    var lower:Float=0
    var elevation:Float=0
    var reach:Float=0
    var medial:Float=0
    struct Depth {
        var value:Float,quality:Float
        var vector:V2
        var age:Double
        var weight:Float {quality*clipped(Float((0.34-age)/0.16),0,1)}
    }
    var upperDepth:Depth?
    var lowerDepth:Depth?
    var palmZoom:Float?
    var elbowHint:V2?

    // A single splayed finger or a bent wrist is a poor ruler. Estimate
    // the image scale along the palm, across it and along the fingers,
    // using medians before selecting the least foreshortened baseline.
    static func magnification(_ sample:ExtremityPose.Hand?,_ i:Int,_ k:Float,
                              _ size:V4)->Float? {
        guard let p=sample?.points,p.count==21,let origin=p[0],k>0 else {return nil}
        let fan=EndAtlas.hand[i],root=EndAtlas.wrist[i]
        var lengths=[Float](),widths=[Float](),links=[Float]()
        for d in 1...4 {
            let j=d*4+1
            guard let a=p[j] else {continue}
            lengths.append(simd_distance(a,origin)/simd_distance(fan[d][1],root))
            for e in 1..<d {
                guard let b=p[e*4+1] else {continue}
                widths.append(simd_distance(a,b)/simd_distance(fan[d][1],fan[e][1]))
            }
            if let b=p[j+1] {
                links.append(simd_distance(a,b)/simd_distance(fan[d][1],fan[d][2]))
            }
        }
        guard lengths.count>=3 else {return nil}
        func median(_ values:[Float])->Float {
            let v=values.sorted()
            return (v[(v.count-1)/2]+v[v.count/2])*0.5
        }
        let along=median(lengths)/size.w
        // One bad knuckle contaminates three of the six pair distances.
        let across=widths.sorted()[(widths.count-1)/2]/size.x
        let fingers=links.count>=3 ? median(links)/size.w:0
        // Adjacent MCP spacing can be noisy. A flared fan on its own must
        // not inflate a stationary arm. A tipped palm can still show width.
        let supported=max(along,fingers)
        let apparent=max(along,0.94*fingers,min(across,max(1.12*k,1.2*supported)))/k
        guard apparent.isFinite,apparent>0.35 else {return nil}
        let gain=clipped(apparent,1,3.4)
        return 1+(gain-1)*clipped((gain-1.06)/0.16,0,1)
    }

    // Foreshortening is unsigned. At a turn a lateral abduction can bring
    // the nearer elbow forward, while a bent forearm usually reaches in.
    // Near full extension suppress the square-root singularity. With real
    // depth, retain the measured sign even for an arm behind the torso.
    static func fraction(_ projected:Float,_ prior:Float,_ measured:Float?,_ quality:Float) -> Float {
        let bound=sqrt(max(0,1-projected*projected))
        let estimate=bound*clipped((1-projected)/0.22,0,1)
        let assumed=clipped(prior,-1,1)*estimate
        guard let measured,measured.isFinite else {return assumed}
        let actual=clipped(measured,-bound-0.15,bound+0.15)
        let weight=clipped(quality*1.5,0,1)
        let signed=copysign(estimate,actual)
        return assumed+((actual*0.82+signed*0.18)-assumed)*weight
    }

    static func measure(_ m:PoseMap,_ i:Int,_ base:V2,_ k:Float,_ posture:simd_quatf,
                        _ scan:ScanShape?,_ spatial:SpatialPose?,_ old:ArmEstimate?,_ dt:Double)->ArmEstimate {
        let sign:Float=i==0 ? -1:1
        let name=i==0 ? "right_":"left_"
        let observed=m.joint(name+"elbow",0.28)
        let elbow=observed ?? projectedElbow(m,name)
        let wrist=m.joint(name+"wrist",0.28)
        let depth=spatial?.armDepth
        // The same 2D elbow can project both in front of and behind the
        // chest. Carry its sign through short detector gaps, but only for
        // the same vector relative to the moving parent, in body units.
        func cue(_ index:Int,_ vector:V2,_ previous:Depth?)->Depth? {
            if let depth,depth.count==4,let d=depth[index],d.isFinite,let spatial {
                return Depth(value:d,quality:spatial.quality,vector:vector,age:0)
            }
            guard var saved=previous,dt>0,saved.age+dt<0.34,
                  simd_distance(saved.vector,vector)<0.18 else {return nil}
            saved.age+=dt
            return saved
        }
        func smooth(_ a:Float?,_ b:Float,_ slow:Double)->Float {
            guard let a else {return b}
            let tau=abs(a-b)>0.18 ? min(slow,0.040):slow
            return a+(b-a)*Float(1-exp(-max(0.001,dt)/tau))
        }
        let measured=Self.magnification(m.extremities.hands[i],i,k,scan?.limbs[4+i] ?? .one)
        // The hand tracker already bridges a short dropout. Beyond that
        // ease back to the camera's body scale instead of snapping smaller.
        var zoom=measured.map {smooth(old?.palmZoom,$0,0.065)}
        if measured==nil,let last=old?.palmZoom,last>1.01 {
            zoom=1+(last-1)*Float(exp(-max(0.001,dt)/0.14))
        }
        guard let e=elbow,simd_distance(e,base)<k*480 else {
            var faded=old ?? ArmEstimate()
            let decay=Float(exp(-max(0.001,dt)/0.16))
            faded.elevation*=decay;faded.reach*=decay;faded.medial*=decay
            faded.upper*=decay;faded.lower*=decay
            faded.upperDepth=nil;faded.lowerDepth=nil
            faded.palmZoom=zoom
            if let last=faded.elbowHint {
                // A tracked wrist still constrains the arm while the
                // elbow is below the crop. Age out unsupported holds.
                let hint=wrist != nil || measured != nil ? last:last*decay
                faded.elbowHint=simd_length_squared(hint)>0.000001 ? hint:nil
            }
            return faded
        }
        let axis=e-base
        let projected=simd_length(axis)
        let humerus=k*280*(scan?.limbs[i].w ?? 1)
        let forearm=k*238*(scan?.limbs[i+2].w ?? 1)
        let lateral=posture.act(CameraPoint(sign,0,0))
        let horizontal=V2(lateral.x,lateral.y)
        let outward=simd_dot(axis,horizontal)/humerus
        let direction=clipped(0.84-2.1*outward*lateral.z,-1,1)
        let proximal=cue(i,axis/humerus,old?.upperDepth)
        let d=Self.fraction(projected/humerus,direction,proximal?.value,proximal?.weight ?? 0)
        let upper=smooth(old?.upper,d,proximal==nil ? 0.093:0.060)
        let arm=CameraPoint(axis.x,axis.y,-upper*humerus)
        let length=max(1,simd_length(arm))
        let local=posture.inverse.act(arm)/length
        let lower:Float
        var cross:Float=0
        var distal:Depth?
        if let w=wrist {
            distal=cue(i+2,(w-e)/forearm,old?.lowerDepth)
            let d=Self.fraction(simd_distance(w,e)/forearm,1,distal?.value,distal?.weight ?? 0)
            lower=smooth(old?.lower,d,0.060)
            cross=clipped(-simd_dot(w-base,horizontal)/humerus,0,1)
        } else {lower=0}
        let valid=clipped((length/humerus-0.08)*4,0,1)
        let elevation=acos(clipped(-local.z,-1,1))*valid
        let reach=clipped(-local.y,-0.65,1)*valid
        let medial=clipped(-sign*local.x+0.18*cross,0,1)*valid
        return ArmEstimate(upper:upper,lower:lower,
            elevation:smooth(old?.elevation,elevation,0.055),
            reach:smooth(old?.reach,reach,0.071),
            medial:smooth(old?.medial,medial,0.077),upperDepth:proximal,lowerDepth:distal,
            palmZoom:zoom,elbowHint:observed.map{($0-base)/humerus})
    }

    static func projectedElbow(_ m:PoseMap,_ name:String)->V2? {
        guard let j=m.joints[name+"elbow_extended"],j.y>1 else {return nil}
        return V2(Float(j.x),Float(j.y))*m.frameSize
    }
    var lift:Float {clipped((elevation-0.24)/2.18,0,1.18)}
}

extension Rig {
    // A palm can be tracked independently of a body elbow. In a single
    // view, its size is evidence of a forward reach but cannot measure
    // flexion. Pick a bounded reach, then solve the elbow on the circle
    // where the two scanned segment lengths intersect. Never feed this
    // estimate back as a measurement to either camera.
    mutating func bridgeReach(_ map:PoseMap,_ i:Int,_ arm:ArmEstimate) {
        let name=i==0 ? "right_":"left_"
        guard !transforms[12+i].active,map.joint(name+"elbow",0.28)==nil,
              map.joint(name+"shoulder",0.35) != nil else {return}
        let sign:Float=i==0 ? -1:1
        let gh=Self.glenohumeral[i],e=CameraPoint(sign*212,-69,1040),w=EndAtlas.wrist[i]
        let shoulder=transforms[28+i].camera(gh,scale)
        let a=simd_distance(gh,e)*limbs[i].w*scale,b=simd_distance(e,w)*limbs[2+i].w*scale
        let hand=map.extremities.hands[i],origin=hand?.points.first ?? nil
        guard let wrist=map.joint(name+"wrist",0.27) ?? origin else {return}
        let base=V2(shoulder.x,shoulder.y)
        let delta=wrist-base
        let span=simd_length(delta)
        let zoom=arm.palmZoom ?? 1
        guard a>0,b>0,span<(a+b)*0.995 else {return}
        if let origin,simd_distance(wrist,origin)>0.35*b*zoom {return}
        let visible=ArmEstimate.magnification(hand,i,scale,limbs[4+i])
        let enlarged=(visible ?? 1)>1.14 && zoom>1.10
        // An ordinary palm by the face can still belong to an elbow just
        // beyond the crop. Follow the last upper arm or sleeve direction
        // while the wrist moves. Avoid inferring from a lone cold wrist.
        let edge=map.frameSize.y-shoulder.y
        let sleeve=ArmEstimate.projectedElbow(map,name)
        let cropped=edge<1.06*a && edge>0 && (visible != nil || arm.elbowHint != nil || sleeve != nil)
        guard cropped || enlarged else {return}
        let hint=arm.elbowHint ?? .zero
        let extensionRatio=clipped(1-0.30/(zoom*zoom),0.76,0.98)
        let reachDistance=max((a+b)*extensionRatio,span*1.005)
        var forward=sqrt(max(0,reachDistance*reachDistance-span*span))
        var pole=CameraPoint(sign*0.32+hint.x,1+hint.y,0)
        let weight=cropped ? clipped((zoom-1.12)/0.55,0,1):1
        if weight<1 {
            // Project the preferred elbow into the forearm's reach disk.
            // Complete both links in depth, without lengthening either
            // bone just to put an unobserved joint outside the image.
            var direction=sleeve.map{($0-base)/a} ?? hint
            if direction.y<0.03 {direction=V2(sign*0.19,1)}
            let goal=simd_normalize(direction)*a
            let toGoal=goal-delta
            let p=delta+toGoal*min(1,b/max(0.001,simd_length(toGoal)))
            if simd_length_squared(p)<=a*a+0.01*a {
                let dz=sqrt(max(0,a*a-simd_length_squared(p)))
                let fore=sqrt(max(0,b*b-simd_length_squared(p-delta)))
                // Blend depth and bend direction before solving. Crossing
                // the palm-size threshold must not jump between two arms.
                let t=weight*weight*(3-2*weight)
                forward=(dz+fore)*(1-t)+forward*t
                pole=CameraPoint(p.x,p.y,-dz)*((1-t)/a)+pole*t
            }
        }
        let end=CameraPoint(wrist.x,wrist.y,shoulder.z-forward)
        let distance=simd_distance(end,shoulder)
        guard distance>0.001 else {return}
        let axis=(end-shoulder)/distance
        let along=(distance*distance+a*a-b*b)/(2*distance)
        let radius=sqrt(max(0,a*a-along*along))
        let radial=pole-axis*simd_dot(pole,axis)
        guard simd_length_squared(radial)>0.000001 else {return}
        let elbow=shoulder+axis*along+simd_normalize(radial)*radius
        let blade=transforms[28+i].orientation(scale)
        transforms[10+i]=Bone.link(gh,e,shoulder,elbow,basis:blade,width:scale*limbs[i].x,scale:scale)
        transforms[12+i]=Bone.link(e,w,elbow,end,basis:transforms[10+i].orientation(scale),
                                   width:scale*limbs[2+i].x,scale:scale)
        let share=clipped((shoulder.z-elbow.z)/max(0.001,shoulder.z-end.z),0,1)
        reach[i]=V4(1/(1-share*(1-1/zoom)),zoom,1,1)
        arms[i]=V4(elbow.x,elbow.y,wrist.x,wrist.y)
    }

    // Native BodyParts3D pivots in millimetres. Keep the small asymmetry.
    static let sternoclavicular=[CameraPoint(-17.12,-137.31,1314.78),CameraPoint(16.22,-137.13,1315.17)]
    static let acromioclavicular=[CameraPoint(-144.04,-67.68,1346.83),CameraPoint(143.03,-67.02,1346.30)]
    static let glenohumeral=[CameraPoint(-162.37,-75.68,1315.47),CameraPoint(161.68,-75.45,1315.6)]

    // Adjust only the depth and radial components necessary to keep the
    // coronal projection close to the measured shoulder. Remain continuous
    // when the collarbone crosses the image plane during a side turn.
    private static func constrained(_ requested:CameraPoint,_ length:Float)->CameraPoint {
        var v=requested
        for _ in 0..<4 {
            let distance=simd_length(v)
            guard distance>0.001 else {break}
            let n=v/distance
            let step=n*CameraPoint(1,1,4.5)
            v-=step*((distance-length)/simd_dot(step,n))
        }
        return v*(length/max(0.001,simd_length(v)))
    }

    mutating func attachSide(_ m:PoseMap,_ torso:Bone,_ measured:Bone,_ state:Trunk,
                             _ i:Int,_ adjustment:Float) {
        let key=i==0 ? "right_":"left_",sign:Float=i==0 ? -1:1
        let k=scale,q=torso.orientation(k)
        let x=CameraPoint(1,0,0),y=CameraPoint(0,1,0),z=CameraPoint(0,0,1)
        let sc=Self.sternoclavicular[i],ac=Self.acromioclavicular[i],gh=Self.glenohumeral[i]
        let e=CameraPoint(sign*212,-69,1040),w=CameraPoint(sign*252,-116,810)
        let s=torso.camera(sc,k)
        let arm=state.arm[i],lift=arm.lift
        if let zoom=arm.palmZoom {
            // Image magnification is reciprocal in distance. Divide the
            // approach between links using their signed camera depths.
            let upper=arm.upper*280*limbs[i].w,lower=arm.lower*238*limbs[2+i].w
            let share=clipped((max(0,upper)+30)/(max(0,upper)+max(0,lower)+60),0.08,0.92)
            self.reach[i]=V4(1/(1-share*(1-1/zoom)),zoom,1,1)
        }
        let reach=arm.reach,adduction=arm.medial
        let offset=clipped(5+adjustment,-12,25)
        let target=measured.point(gh.x,gh.z,y:gh.y)+state.shoulders[i]
        let diff=target-torso.point(gh.x,gh.z,y:gh.y)
        let anatomical=q.inverse.act(CameraPoint(diff.x,diff.y,0))/k
        let shrug=clipped(anatomical.z-30*lift,-36,48)
        // Relative rotations around the thorax, not the screen. Approximate
        // rhythm and posterior tilt at abduction follow the pin measurements
        // in Ludewig et al., doi:10.2106/JBJS.G.01483. A forward reach adds
        // protraction, a backwards movement draws the medial border inward.
        let up=clipped(max(0,arm.elevation-0.19)*0.325+shrug*0.0023+offset*0.0035,-0.08,0.97)
        let posterior=0.245*lift+0.022*reach
        let protraction=clipped(0.21*reach+0.24*adduction-0.075*lift+offset*0.0078,-0.26,0.48)
        let blade=q * simd_quatf(angle:-sign*protraction,axis:z)
            * simd_quatf(angle:-posterior,axis:x) * simd_quatf(angle:-sign*up,axis:y)
        let retraction=clipped(0.143*lift-0.195*reach-0.15*adduction-offset*0.0049,-0.35,0.28)
        let elevation=clipped(0.109*lift+shrug/156,-0.26,0.41)
        let clavicle=q * simd_quatf(angle:sign*retraction,axis:z)
            * simd_quatf(angle:-sign*elevation,axis:y)
        let prior=clavicle.act(ac-sc)*k
        let socket=blade.act(gh-ac)*k
        let out=q.act(x*sign)
        let wish=target+V2(out.x,out.y)*(offset*0.43*k)
        let observed=wish-V2(s.x+socket.x,s.y+socket.y)
        let proposed=CameraPoint(observed.x,observed.y,prior.z)
        let length=simd_distance(sc,ac)*k
        let axis=Self.constrained(prior+(proposed-prior)*0.93,length)
        let tip=s+axis
        let joint=tip+socket
        let clavicleTwist=simd_quatf(angle:-sign*0.48*lift,axis:axis/length)
        let swing=simd_quatf(from:prior/length,to:axis/length)
        transforms[26+i]=Bone.basis(clavicleTwist*swing*clavicle,CameraPoint(repeating:k),pivot:sc,target:s,scale:k)
        transforms[28+i]=Bone.basis(blade,CameraPoint(repeating:k),pivot:ac,target:tip,scale:k)
        let shoulder=V2(joint.x,joint.y)
        guides[i]=shoulder
        // Use measured screen positions as hard endpoints, ink thickness from
        // the scan and fore/aft orientation from the common camera frame.
        let visible=m.joint(key+"elbow",0.28)
        if let elbow=visible ?? ArmEstimate.projectedElbow(m,key),simd_distance(shoulder,elbow)<k*480 {
            let upperLength=k*simd_distance(gh,e)*limbs[i].w
            let elbow3=CameraPoint(elbow.x,elbow.y,joint.z-arm.upper*upperLength)
            if simd_distance(elbow3,joint)>k*36 {
                // Start the arm in the blade frame. This keeps the swing
                // below 180 degrees even with the hand directly overhead.
                let humeral=blade*simd_quatf(angle:sign*0.39*lift,axis:z)
                transforms[10+i]=Bone.link(gh,e,joint,elbow3,basis:humeral,width:k*limbs[i].x,scale:k)
            }
            if visible != nil,transforms[10+i].active,let wrist=m.joint(key+"wrist",0.28),
               simd_distance(elbow,wrist)<k*410*min(1.6,self.reach[i].y) {
                let endDepth=elbow3.z-arm.lower*simd_distance(e,w)*k*limbs[2+i].w
                let wrist3=CameraPoint(wrist.x,wrist.y,endDepth)
                if simd_distance(elbow3,wrist3)>k*30 {
                    let parent=transforms[10+i].orientation(k)
                    transforms[12+i]=Bone.link(e,w,elbow3,wrist3,basis:parent,width:k*limbs[2+i].x,scale:k)
                    if arm.upper*upperLength > sign*sin(state.chestYaw)*k*128-k*80 {
                        arms[i]=V4(elbow.x,elbow.y,wrist.x,wrist.y)
                    }
                }
            }
        }
        leg(m,i,sign,state.chestYaw)
    }
}

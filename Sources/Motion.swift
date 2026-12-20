import Foundation
import simd

// State for one subject, expressed in camera coordinates. Pixel dimensions
// change with camera distance. Angles and fitted body proportions do not.
struct Trunk {
    var center: V2
    var chestRoll: Float
    var chestYaw: Float
    var pitch: Float
    var hipRoll: Float
    var hipYaw: Float
    var hipScale: Float
    var waist: Float
    var spineLength: Float
    var depth: [Float?]
    var support: Float
    var levelObserved=false
    var backBend:Float?
    var spatialLevel:Float?
    var pelvicRock:Float? = nil
    var pelvicDepth:Float? = nil
    var pairedChest:simd_quatf? = nil
    var pairedPelvis:simd_quatf? = nil
    var shoulders=[V2.zero,V2.zero]
    var arm=[ArmEstimate(),ArmEstimate()]
}

struct Motion {
    private var previous:Trunk?
    private var origin=V2.zero
    private var span:Float=0
    private var time:Double=0
    private var seen:Double = -.infinity
    private var backSeen:Double = -.infinity
    private var frontal:Float?
    private var referenceLength:Float?
    private var lastDepth:Double = -.infinity
    private var hipDirection:Float?
    private var directionTime:Double = -.infinity
    private var spatialLift:(time:Double,angle:Float,confirmed:Bool)?

    private var belt:TurnTracker.GarmentTexture?
    private var beltTime:Double = -.infinity
    private var beltVote:Float=0

    // Track displacement of a zipper or other asymmetric waist detail relative
    // to the hip midpoint. Pure translation must not count as a turn. Learn
    // only with both hips square, then require agreement across rows and time.
    private mutating func waistTurn(_ frame:PoseFrame?,center:V2,axis:V2,width:Float,
                                    ratio:Float,time:Double,neutral:Bool)->Float? {
        guard let frame,ratio>0.36,ratio<1.25,
              let current=TurnTracker.GarmentTexture.sample(frame,
                  center:center-perpendicular(axis)*(width*0.36),axis:axis,span:width)
        else {beltVote=0;return nil}
        if neutral && ratio>0.984 {
            belt=current.hasDetail ? current:nil;beltTime=time;beltVote=0
            return nil
        }
        guard let belt,time-beltTime<6,ratio<0.978 else {beltVote=0;return nil}
        let vote=belt.displacement(to:current,compression:ratio)
        defer {beltVote=vote}
        return vote != 0 && vote == beltVote ? vote:nil
    }

    // A lateral offset needs several bilateral cuts of plausible width.
    // Exclude the common case of a hand or elbow merging with one flank.
    private static func waist(_ mask:Silhouette?,_ start:V2,_ end:V2,_ span:Float,_ angle:Float)->Float? {
        guard let mask,abs(angle)<1.17,simd_distance(start,end)>span*0.80 else {return nil}
        let right = -perpendicular(unit(end-start))*span
        var offsets=[Float]()
        for f:Float in [0.48,0.54,0.60,0.66,0.72] {
            let center=start+(end-start)*f
            guard let a=mask.edge(from:center,along:-right,limit:0.74),
                  let b=mask.edge(from:center,along:right,limit:0.74),
                  (0.53...1.28).contains(a+b),abs(a-b)<0.31 else {continue}
            offsets.append((b-a)*0.5)
        }
        guard offsets.count>=3 else {return nil}
        offsets.sort()
        let mid=offsets[offsets.count/2]
        guard offsets.filter({abs($0-mid)<0.033}).count>=3 else {return nil}
        return clipped(mid,-0.105,0.105)
    }

    // On abduction, the visible arm is a long baseline on which to
    // estimate where the humeral head sits below the shoulder cap.
    private static func humeralHead(_ mask:Silhouette?,_ shoulder:V2,_ elbow:V2?,_ span:Float,_ down:V2)->V2 {
        guard let mask,let elbow,simd_distance(shoulder,elbow)>span*0.54 else {return .zero}
        let direction=unit(elbow-shoulder)
        let flatness=1-abs(simd_dot(down,direction))
        guard flatness>0.35 else {return .zero}
        let normal=perpendicular(direction)
        var samples=[Float]()
        for t:Float in [0.28,0.36,0.44,0.52,0.60] {
            let here=shoulder+(elbow-shoulder)*t
            guard let a=mask.edge(from:here,along:-normal*span,limit:0.36),
                  let b=mask.edge(from:here,along:normal*span,limit:0.36),
                  (0.14...0.45).contains(a+b) else {continue}
            samples.append((b-a)*0.5/(1-t))
        }
        guard samples.count>=3 else {return .zero}
        samples.sort()
        let center=samples[samples.count/2]
        guard samples.filter({abs($0-center)<0.036}).count>=3 else {return .zero}
        return normal*(clipped(center,-0.093,0.093)*span*clipped((flatness-0.35)*2.0,0,0.86))
    }

    // Search the cap on each side separately, outside the neck and jaw.
    // The center of a raised upper arm is a better vertical baseline when
    // the shoulder and the sleeve form a continuous horizontal silhouette.
    private static func shoulderCap(_ mask:Silhouette?,_ pivot:V2,_ width:Float,
                                    _ outside:V2,_ down:V2,_ yaw:Float)->V2 {
        guard let mask,width>50,abs(yaw)<0.83 else {return .zero}
        var offsets=[Float]()
        for d:Float in [0.013,0.042,0.066,0.085,0.106] {
            let start=pivot-outside*(d*width)+down*(width*0.036)
            guard let h=mask.edge(from:start,along:-down*width,limit:0.31),
                  (0.082...0.284).contains(h) else {continue}
            offsets.append(0.036+0.134+d*0.20-h)
        }
        guard offsets.count>=3 else {return .zero}
        offsets.sort()
        let mid=offsets[offsets.count/2]
        guard offsets.filter({abs($0-mid)<0.029}).count>=3 else {return .zero}
        return down*(clipped(mid,-0.067,0.067)*width*0.58)
    }

    mutating func update(_ map:PoseMap,_ p:Projection,yaw:Float,time t:Double,mask:Silhouette?,
                         shape:ScanShape?,spatial:SpatialPose?,raw:[String:Landmark],source:PoseFrame?=nil,
                         pairedYaw:Float?=nil,pairedHip:Float?=nil,pairedRoll:Float?=nil,
                         liveLandmarks:Bool=false,group:Bool=false) -> Trunk {
        let frame=map.frameSize, k=simd_length(p.right), width=max(1,k*320)
        let u=unit(p.right),v=perpendicular(u)
        let dt=t-time
        if dt<=0 || dt>0.48 || width<span*0.55 || width>span*1.8 ||
            simd_distance(origin,p.origin)>width*0.85 { self=Motion() }
        let old=previous
        func gain(_ tau:Double) -> Float {old == nil ? 1:Float(1-exp(-clipped(dt,0.001,0.48)/tau))}
        let shoulderRoll=atan2(u.y,u.x)
        let expected=p.origin+p.down*504
        let carried=old.map{p.origin+($0.center-origin)*(width/max(1,span))} ?? expected
        let nearHip=pairedHip ?? old?.hipYaw ?? yaw
        func observed(_ key:String)->V2? {
            guard let j=raw[key],j.confidence>=0.29,(0...1).contains(j.x),(0...1).contains(j.y),
                  let h=map.joint(key,0.25) else {return nil}
            let dist=simd_distance(h,p.origin)/width
            guard (0.35...2.39).contains(dist),simd_dot(h-p.origin,v)>0.22*width,
                  h.x<frame.x,h.y<frame.y else {return nil}
            return h
        }
        let left=observed("left_hip"),right=observed("right_hip")
        let evidence:SpatialPose?=spatial.flatMap{ s in
            guard s.quality>0.15,t-s.time >= -0.01,t-s.time<0.28,
                  simd_distance(s.shoulders,p.origin)<width*0.32,
                  (0.57...1.65).contains(s.span/width),s.length.isFinite,
                  s.pitch.isFinite,s.torsoYaw.isFinite,s.pelvisYaw.isFinite,s.pelvisRoll.isFinite else {return nil}
            return s
        }
        let quality=clipped(evidence?.quality ?? 0,0,1)
        var center=expected, hipRoll=old?.hipRoll ?? 0, confidence:Float=0
        var natural:Float=frontal ?? (174.0/320), projected:Float?
        // A turn compresses the horizontal distance between the sockets.
        // The lift of one hip remains visible even at profile.
        let half:V2
        if let pairedRoll {
            let radius=width*(shape?.hipSpan ?? natural)*0.5
            half=V2(cos(nearHip)*cos(pairedRoll),sin(pairedRoll))*radius
        } else {
            half=V2(cos(hipRoll),sin(hipRoll))*(width*natural*0.5*cos(nearHip))
        }
        if let l=left,let r=right {
            // The order of the sockets reverses when the wearer turns
            // past profile. Preserve both endpoints in the camera plane.
            let swap=pairedHip.map{cos($0)<0} ?? (group && cos(yaw)<0)
            let line=swap ? r-l:l-r, length=simd_length(line)
            let c=(l+r)*0.5
            if length<width*1.09 && simd_dot(line,u) > -0.105*width &&
                (evidence != nil || simd_distance(c,expected)<width*0.65 || simd_distance(c,carried)<width*0.43) {
                center=c
                confidence=1
                if simd_dot(line,u)>width*0.08 {
                    let angle=atan2(line.y,line.x)
                    let trust=clipped((length/width-0.09)/0.18,0,1)
                    let bound=clipped(angle,shoulderRoll-0.88,shoulderRoll+0.88)
                    hipRoll += (bound-hipRoll)*trust
                    projected=length/width
                    if abs(yaw)<0.24 && abs(evidence?.pelvisYaw ?? 0)<0.28 &&
                       (0.435...0.68).contains(length/width) && abs(hipRoll)<0.36 {
                        let w=length/width
                        let neutral=clipped(w,0.465,0.63)
                        let learned=frontal ?? (natural*0.65+neutral*0.35)
                        natural=learned+(neutral-learned)*gain(1.35)
                        frontal=natural
                    }
                } else {projected=0}
            }
        }
        let levelObserved=liveLandmarks && abs(yaw)<0.68 && confidence==1 &&
            (0.25...0.92).contains(projected ?? 0) && abs(hipRoll)<0.61
        var spatialLevel:Float?
        var garment:Float?
        if let projected,confidence==1 {
            let square=evidence.map{abs($0.pelvisYaw)<0.14} ?? (abs(yaw)<0.15 && abs(nearHip)<0.18)
            garment=waistTurn(source,center:center,axis:V2(cos(hipRoll),sin(hipRoll)),
                              width:width,ratio:projected/natural,time:t,neutral:square)
        } else {beltVote=0}
        if confidence==0, let h=left ?? right {
            let point=h+(left == nil ? half:-half)
            if simd_distance(point,carried)<width*0.29 {
                center=carried+(point-carried)*0.73
                confidence=0.55
            }
        }
        if confidence>0 {seen=t}
        else if let s=evidence,simd_distance(s.hips,carried)<0.30*width {
            center=carried+(s.hips-carried)*quality
            confidence=0.4*quality
        } else if old != nil {
            let recover=clipped(Float((t-seen-0.24)/0.52),0,1)
            center=carried+(expected-carried)*recover*gain(0.10)
            hipRoll += (shoulderRoll*0.24-hipRoll)*recover*gain(0.22)
        }
        let travel=simd_distance(center,carried)/width
        if old != nil {
            let follow=gain(travel>0.08 ? 0.012:travel>0.014 ? 0.022:0.054)
            center=carried+(center-carried)*follow
        }
        let long=center-p.origin, length=simd_length(long)
        let lean=atan2(-long.x,long.y)
        let silhouette=Self.waist(mask,p.origin,center,width,yaw)
        let axis = -perpendicular(unit(long))
        var waist=(silhouette ?? 0)*0.68
        var heading=yaw
        var depth=[Float?](repeating:nil,count:4)
        var pitch:Float=0
        var hipYaw=yaw
        // A counter-rotation cannot reverse sign without passing through
        // square. Keep the last supported direction across depth gaps.
        // Release on a frontal observation or after an extended absence.
        let confidentTurn=evidence.flatMap { s -> Float? in
            guard quality>0.34,abs(s.pelvisYaw)>0.115 else {return nil}
            return copysign(1,s.pelvisYaw)
        }
        if let confidentTurn {
            hipDirection=confidentTurn
            directionTime=t
        } else if evidence==nil,let garment,t-lastDepth>0.24 {
            hipDirection=garment
            directionTime=t
        } else if t-directionTime>0.95 || (projected ?? 0)>natural*0.982 {
            hipDirection=nil
        }
        if let w=projected {
            let ratio=clipped(w/natural,0,1)
            let turn=acos(ratio)
            // Width alone gives a magnitude, never the direction of a twist.
            // Stay square if the pelvis is wide while the shoulders turn.
            let dir:Float
            if let hipDirection {dir=hipDirection}
            else {dir=abs(yaw)>0.13 ? copysign(1,yaw):abs(nearHip)>0.34 ? copysign(1,nearHip):0}
            let inferred=turn*dir*clipped((0.998-ratio)/0.07,0,1)
            let prior:Float=hipDirection != nil && yaw*dir<0 ? 0.035:0.15
            hipYaw=inferred*(1-prior)+yaw*prior
            // The first few degrees of projected narrowing precede reliable
            // lateral travel. Wait for a vote rather than turning the wrong
            // way first. Fall back smoothly if the detail becomes occluded.
            if hipDirection==nil,evidence==nil,belt != nil,t-beltTime<6 {
                hipYaw *= clipped((0.86-ratio)/0.22,0,1)
            }
        }
        if let s=evidence {
            // The 3D detector gives independent depth, but its absolute
            // projected location is less precise than the dense 2D fit.
            lastDepth=t
            let certainty=quality*clipped(1-Float(t-s.time)*2.1,0.35,1)
            let consistent=s.torsoYaw*yaw >= 0 || abs(yaw)<0.24
            let turnWeight=consistent ? 0.64*certainty:0.13*certainty
            heading += clipped(s.torsoYaw-yaw,-0.54,0.54)*turnWeight
            hipYaw += (s.pelvisYaw-hipYaw)*min(0.94,certainty*1.05)
            // A nearly horizontal 2D pair can be a detector default, even
            // through a sustained lift. Let independent, fresh 3D samples
            // override that default, never a reprojected copy of one frame.
            var weight:Float=certainty*0.23
            if levelObserved {
                if abs(s.pelvisRoll)<0.035 {weight=0}
                if abs(hipRoll)<0.052, (0.060...0.48).contains(abs(s.pelvisRoll)),
                   abs(s.pelvisYaw)<0.50,abs(s.torsoYaw)<0.55,quality>0.55,
                   simd_distance(s.hips,center)<width*0.17,t-s.time<0.16 {
                    let last=spatialLift
                    if s.time != last?.time {
                        let consistent=last.map {s.time>$0.time && s.time-$0.time<0.24 &&
                            s.pelvisRoll*$0.angle>0 && abs(s.pelvisRoll-$0.angle)<0.10} ?? false
                        spatialLift=(s.time,s.pelvisRoll,consistent)
                    }
                    weight=spatialLift?.confirmed==true ? min(0.96,certainty):0
                    if weight>0 {spatialLevel=hipRoll+(s.pelvisRoll-hipRoll)*weight}
                } else {spatialLift=nil}
            } else {spatialLift=nil}
            hipRoll=spatialLevel ?? (hipRoll+clipped(s.pelvisRoll-hipRoll,-0.24,0.24)*weight)
            pitch=clipped(s.pitch,-1.08,1.08)*min(1,certainty*1.35)
            let lateral=simd_dot(s.spine-(s.shoulders+s.hips)*0.5,axis)/width
            if abs(lateral)<0.19 {waist += (lateral-waist)*certainty*0.57}
            if s.legDepth.count==4 {
                depth=s.legDepth.map{$0.flatMap{d in d.isFinite ? clipped(d,-0.99,0.99):nil}}
            }
        } else if let old,t-lastDepth<0.21 {
            pitch=old.pitch
            depth=old.depth
        }
        if let old,evidence == nil,projected == nil {
            let recovery=clipped(Float((t-lastDepth-0.24)/0.52),0,1)
            hipYaw=old.hipYaw+(hipYaw-old.hipYaw)*recovery
        }
        // At the back of a group turn a single image cannot resolve
        // pelvic twist. Keep the sockets in the observed hemisphere.
        if group && pairedHip == nil && evidence == nil && cos(yaw)<0 {hipYaw=yaw}
        let norm=length/width
        if confidence>0.85,abs(pitch)<0.21,abs(heading)<0.25,(1.11...1.98).contains(norm) {
            let base=referenceLength ?? norm
            referenceLength=base+(norm-base)*gain(1.34)
        }
        let neutralLength=clipped(shape?.torsoLength ?? referenceLength ?? 1.575,1.05,2.12)
        let measured=norm/max(0.51,cos(pitch))
        let fittedLength=clipped(measured,neutralLength*0.82,neutralLength*1.16)
        // Match centerline tangent at the upper rib cage. Shoulder elevation
        // is handled by the clavicles, separate from axial flexion.
        var roll=clipped(lean,shoulderRoll-0.51,shoulderRoll+0.51)
        roll += clipped(shoulderRoll-roll,-0.37,0.37)*0.15
        if confidence>0.1 {
            roll -= clipped(waist*width/max(1,length)*0.78,-0.20,0.20)
        } else if t-seen>0.56 {roll=shoulderRoll*0.28}
        if let old {
            func angular(_ prev:Float,_ next:Float)->Float {
                let d=atan2(sin(next-prev),cos(next-prev))
                return prev+clipped(d,-Float(dt)*5.8,Float(dt)*5.8)*gain(abs(d)>0.06 ? 0.017:0.053)
            }
            roll=angular(old.chestRoll,roll)
            hipRoll=angular(old.hipRoll,hipRoll)
            hipYaw=angular(old.hipYaw,hipYaw)
            heading=angular(old.chestYaw,heading)
            pitch=angular(old.pitch,pitch)
            waist=old.waist+(waist-old.waist)*gain(0.081)
            for i in depth.indices {
                if let a=old.depth[i],let b=depth[i] {depth[i]=a+(b-a)*gain(0.073)}
            }
        }
        // A width discrepancy can be scale or yaw. Correct a bounded amount
        // of the remaining foreshortening only if both femoral heads are seen.
        var size=clipped(natural*320/174,0.86,1.17)
        if let projected,abs(hipYaw)<1.08,projected>0.25 {
            let observed=projected*320/(174*max(0.40,cos(hipYaw)))
            size += clipped(observed-size,-0.055,0.055)*0.64
        }
        if let old {size=old.hipScale+(size-old.hipScale)*gain(0.12)}
        if let pairedYaw {heading=pairedYaw}
        var state=Trunk(center:center,chestRoll:roll,chestYaw:heading,pitch:pitch,
                        hipRoll:hipRoll,hipYaw:pairedHip ?? (group ? atan2(sin(hipYaw),cos(hipYaw)):clipped(hipYaw,-1.49,1.49)),hipScale:size,
                        waist:waist,spineLength:fittedLength*width,depth:depth,support:confidence,
                        levelObserved:levelObserved,spatialLevel:spatialLevel)
        // A missing cut is not evidence of a straight back. Carry the last
        // local curve briefly through a crossing arm, then ease it out.
        let current=source == nil || (liveLandmarks && source?.mask != nil)
        let contour=Rig.backBend(map,current ? mask:nil,p.origin,center,width,heading,shape?.bands)
        let last=old?.backBend ?? 0
        if contour != nil {backSeen=t}
        let target=contour ?? (t-backSeen<0.23 ? last:0)
        state.backBend=last+(target-last)*gain(contour != nil ? 0.09:0.20)
        let posture=Bone.rotation(roll,heading,pitch)
        for i in 0...1 {
            let side=i==0 ? "right_":"left_",sign:Float=i==0 ? -1:1
            let shoulder=p.origin+u*(sign*0.5*width*cos(heading))
            let raised=Self.humeralHead(mask,shoulder,map.joint(side+"elbow",0.4),width,v)
            let cap=Self.shoulderCap(mask,shoulder,width,u*sign,v,heading)
            var offset=raised+cap*clipped(1-simd_length(raised)/(width*0.043),0,1)
            // Raw shoulder positions are independent of the smoothed
            // frontal-width estimate and the face. Preserve the calibration
            // while correcting a large one-sided offset from that estimate.
            if let a=raw[side+"shoulder"],a.confidence>0.34,
               (0...1).contains(a.x),(0...1).contains(a.y) {
                let point=V2(Float(a.x),Float(a.y))*frame
                let d=point-shoulder-offset
                if simd_length(d)<width*0.19 {
                    let weight=clipped(Float(a.confidence)*0.75,0,0.62)
                    let across=clipped(simd_dot(d,u),-0.069*width,0.069*width)
                    let along=clipped(simd_dot(d,v),-0.063*width,0.063*width)
                    offset += (u*across+v*along*0.61)*(weight*clipped(1.1-abs(heading)*0.50,0.26,1))
                }
            }
            let before=(old?.shoulders[i] ?? .zero)*(width/max(1,span))
            if map.extremities.coversCap(shoulder,down:v*width) {offset=before}
            let rapid=simd_distance(before,offset)>0.04*width
            state.shoulders[i]=before+(offset-before)*gain(rapid ? 0.027:0.073)
            state.arm[i]=ArmEstimate.measure(map,i,shoulder+state.shoulders[i],k,posture,shape,
                                              evidence,old?.arm[i],dt)
        }
        previous=state;time=t;origin=p.origin;span=width
        return state
    }
}

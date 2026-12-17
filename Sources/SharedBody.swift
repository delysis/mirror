import simd

// The rig is a set of affine maps from the atlas into a right handed frame
// (right, down, away). Only at the GPU boundary is depth positive *toward*
// the viewer and expressed in body units instead of image pixels.
private extension Rig {
    func converted(to k:Float, rotation:simd_quatf, translation:CameraPoint) -> Rig {
        var out=Rig(scale:k)
        out.bands=bands
        out.limbs=limbs
        let ratio=k/scale
        for (i,b) in transforms.enumerated() where b.active {
            func rotated(_ xy:V2,_ depth:Float)->CameraPoint {
                rotation.act(CameraPoint(xy.x,xy.y,-depth*scale))*ratio
            }
            let x=rotated(b.dx,b.depth.x),y=rotated(b.dy,b.depth.y),z=rotated(b.dz,b.depth.z)
            let p=rotated(V2(b.baseX.x,b.baseX.y),b.depth.w)+translation
            var t=Bone(V2(p.x,p.y),V2(x.x,x.y),V2(z.x,z.y),V2(y.x,y.y),
                       V4(x.z,y.z,z.z,p.z)/(-k))
            t.side.z=b.side.z
            t.ink=b.ink
            out.transforms[i]=t
        }
        return out
    }
}

/// One continuous model in shoulder-centred, Mac-aligned atlas units.
/// Camera fits are evidence. Neither of them goes to Metal once registered.
struct SharedBody {
    private static let chest=CameraPoint(0,-77,1315)
    private static let pelvis=CameraPoint(0,-80,811)
    private static let eye=CameraPoint(-0.66,-161.16,1517.74)
    private struct Lens {
        let rotation:simd_quatf
        let k:Float
        let reach:[V4]
        var origin:CameraPoint
        var headZoom:Float=1
        var faceTime:Double?
        init(_ rig:Rig,angle:Float) {
            k=rig.scale
            reach=rig.reach
            rotation=simd_quatf(angle:-angle,axis:CameraPoint(0,1,0))
            origin=rig.transforms[0].camera(SharedBody.chest,k)
        }
        func unproject(_ rig:Rig)->Rig {
            var body=rig.converted(to:1,rotation:rotation.inverse,translation:rotation.inverse.act(-origin/k))
            body.reach=reach
            return body
        }
        // A portrait has no observed shoulder origin. Infer that camera's
        // translation from the eyes, not from an imagined upright trunk.
        mutating func registerEyes(_ view:Rig,_ body:Rig) {
            guard view.transforms[1].active,body.transforms[1].active else {return}
            let model=body.transforms[1].camera(SharedBody.eye,1)
            origin=view.transforms[1].camera(SharedBody.eye,k)-rotation.act(model)*k
        }
        // A close face and the shoulder plane are at different ranges.
        // Only accept a larger apparent eye span when the face rectangle
        // corroborates it. A profile, jaw opening or a single bad landmark
        // cannot independently resize the shared skeleton.
        mutating func focus(_ frame:PoseFrame,body:Rig,breadth:Float,trim:Trim,prior:Lens?,dt:Float) {
            var gain:Float=1
            if let f=frame.face,let box=frame.head,abs(f.yaw)<0.65,abs(f.pitch)<0.45,
               box.center.y>0.5*box.size.y,box.center.y+0.5*box.size.y<Float(frame.height) {
                let scale=k/Float(trim.width)
                let eyes=simd_distance(f.leftEye,f.rightEye)/(60.84*breadth*scale*cos(f.yaw))
                let extent=box.size.y/(152*scale)
                if (0.8...1.55).contains(eyes),abs(eyes-extent)<0.15 {
                    // At a distance, keep the exact weak-perspective map.
                    let near=clipped((box.size.y/Float(frame.height)-0.12)/0.08,0,1)
                    gain=1+clipped(eyes-1,0,0.36)*near
                    faceTime=frame.time
                }
            }
            // The pose detector can keep both eyes through a brief gap in
            // dense landmarks. Carry the last verified lens ratio only.
            if frame.face==nil,let prior,let t=prior.faceTime,(0...0.36).contains(frame.time-t),
               let l=frame.joints["left_eye"],let r=frame.joints["right_eye"],
               min(l.confidence,r.confidence)>0.4,l.x>r.x {
                headZoom=prior.headZoom
                faceTime=t
                return
            }
            let previous=prior?.headZoom ?? 1
            headZoom=previous+(gain-previous)*(1-exp(-dt/0.09))
            // An arm lift can move the inferred sternum down in a chest
            // crop. Recenter this lens only by the vertical residual common
            // to the observed shoulder pair and the eyes, never one alone.
            guard gain>1,let face=frame.face,trim.y==0 else {return}
            let axes=BodyAxes(frame)
            guard axes.hip.middle==nil,axes.chest.quality>0.4,let center=axes.chest.middle else {return}
            func y(_ index:Int,_ p:CameraPoint)->Float {
                rotation.act(body.transforms[index].camera(p,1)).y*k+origin.y
            }
            let joint=y(1,Rig.discs[0])
            let eyes=joint+(y(1,SharedBody.eye)-joint)*headZoom
            let sockets=(y(28,Rig.glenohumeral[0])+y(29,Rig.glenohumeral[1]))*0.5
            let a=(face.leftEye.y+face.rightEye.y)*0.5-eyes,b=center.y-sockets
            if a*b>0 {origin.y += copysign(min(abs(a),abs(b),14*k),a)*min(1,(headZoom-1)/0.08)}
        }
        func project(_ body:Rig,_ plate:Plate)->Rig {
            var rig=body.converted(to:k,rotation:rotation,translation:origin)
            if headZoom>1.001,rig.transforms[1].active {
                let top=Rig.discs[0]
                let pivot=rig.transforms[1].point(top.x,top.z,y:top.y)
                // Project the skull and hinged jaw together about C1.
                // World dimensions and the other lens remain unchanged.
                for i in [1,25] {
                    let b=rig.transforms[i]
                    var projected=b.pivoted(pivot,0,.zero,headZoom)
                    projected.side.z=b.side.z
                    rig.transforms[i]=projected
                }
            }
            rig.finishSurfaces(plate)
            let bones=rig.transforms
            func image(_ i:Int,_ p:CameraPoint)->V2 {bones[i].point(p.x,p.z,y:p.y)}
            rig.guides=[image(28,Rig.glenohumeral[0]),image(29,Rig.glenohumeral[1]),
                        image(0,SharedBody.chest),image(130,SharedBody.pelvis)]
            // Shared fingers have their scanned dimensions again. Reapply
            // the lens magnification at draw time, around the fused wrist.
            for i in 0...1 where reach[i].w>0 {
                rig.reach[i]=reach[i]
                rig.reach[i].z=reach[i].y
            }
            for i in 0...1 where bones[12+i].active {
                let s:Float=i==0 ? -1:1
                let p=bones[12+i].camera(CameraPoint(212*s,-69,1040),k)
                let q=bones[12+i].camera(CameraPoint(252*s,-116,810),k)
                let shoulder=bones[10+i].camera(Rig.glenohumeral[i],k)
                if shoulder.z-q.z>60*k && reach[i].y>1 {
                    let t=clipped((shoulder.z-p.z)/(shoulder.z-q.z),0,1)
                    rig.reach[i].x=1/(1-t*(1-1/reach[i].y))
                }
                if p.z<80*k {rig.arms[i]=V4(p.x,p.y,q.x,q.y)}
            }
            return rig
        }
    }

    private let world:Rig
    private let plate:Plate
    private let mac,phone:Lens
    private var chestSpeed=CameraPoint.zero
    private var hipSpeed=CameraPoint.zero
    private var headSpeed=CameraPoint.zero
    let time:Double
    func view(phone side:Bool)->Rig {(side ? phone:mac).project(world,plate)}

    // Horizontal image equations are x and x cos(phi) - z sin(phi).
    // The two vertical measurements constrain the same height. If a view
    // lacks an anchor, retain the other estimate in all three dimensions.
    private static func locate(_ a:CameraPoint,_ b:CameraPoint,_ offset:Float,
                               _ wa:Float,_ wb:Float)->CameraPoint {
        if wa<=0 {return b}
        if wb<=0 {return a}
        let z=b.z+(a.x-b.x)*cos(offset)/sin(offset)
        return CameraPoint(a.x,(a.y*wa+b.y*wb)/(wa+wb),z)
    }
    private static func limited(_ delta:CameraPoint,_ length:Float)->CameraPoint {
        delta*min(1,length/max(0.001,simd_length(delta)))
    }

    // Shortest rotation on SO(3). The sign of a quaternion and the branch
    // of a camera's yaw angle have no physical significance.
    private static func step(_ from:simd_quatf,_ to:simd_quatf,_ radians:Float)->simd_quatf {
        let d=abs(simd_dot(from.vector,to.vector))
        guard d.isFinite else {return from}
        if d>=cos(radians*0.5) {return to}
        return simd_normalize(simd_slerp(from,to,radians/(2*acos(d))))
    }

    // Bound angular acceleration in the common camera frame. Approach the
    // target at a speed we can brake from in the remaining arc. This also
    // limits an isolated shoulder roll spike as a profile is reacquired.
    private static func advance(_ from:simd_quatf,_ target:simd_quatf,_ dt:Float,
                                velocity:inout CameraPoint,rate:Float,acceleration:Float)->simd_quatf {
        guard dt>0 else {return from}
        let change=simd_normalize(target*from.inverse)
        let arc=2*atan2(simd_length(change.imag),abs(change.real))
        guard arc.isFinite else {velocity = .zero;return from}
        let dv=acceleration*dt
        let brake=(sqrt(dv*dv+8*acceleration*arc)-dv)*0.5
        let axis=change.imag*(change.real<0 ? -1:1)/max(1e-7,simd_length(change.imag))
        let desired=axis*min(rate,arc/dt,brake)
        velocity += limited(desired-velocity,dv)
        let speed=simd_length(velocity)
        guard speed>1e-5 else {return from}
        return simd_normalize(simd_quatf(angle:speed*dt,axis:velocity/speed)*from)
    }

    // In atlas space Z runs along the column. Separate axial twist from
    // inclination so a glance can turn the head without twisting the trunk.
    private static func joint(_ parent:simd_quatf,_ proposed:simd_quatf,
                              twist:Float,bend:Float)->simd_quatf {
        let q=parent.inverse*proposed
        let z=CameraPoint(0,0,1)
        let identity=simd_quatf(angle:0,axis:z)
        guard hypot(q.imag.z,q.real)>0.001 else {return parent}
        let roll=simd_normalize(simd_quatf(ix:0,iy:0,iz:q.imag.z,r:q.real))
        return parent * step(identity,q*roll.inverse,bend) * step(identity,roll,twist)
    }

    // Bound both the direction and the length of a chord in its parent's
    // frame. A vanished baseline must never pull the endpoints together.
    private static func chord(_ v:CameraPoint,rest:Float,cone:Float,
                              lower:Float,upper:Float,prior:CameraPoint?,travel:Float)->CameraPoint {
        let axis=CameraPoint(0,0,rest.sign == .minus ? -1:1)
        let length=abs(rest)
        func valid(_ p:CameraPoint)->CameraPoint {
            let span=simd_length(p)
            guard span.isFinite,span>0.2*length,simd_dot(axis,p)>0 else {return axis*length}
            let side=CameraPoint(p.x,p.y,0)
            let distance=clipped(span,lower*length,upper*length)
            let forward=max(cos(cone),simd_dot(axis,p)/span)
            let horizontal=limited(side/span,sqrt(max(0,1-forward*forward)))
            return (axis*forward+horizontal)*distance
        }
        guard let prior else {return valid(v)}
        let base=valid(prior)
        guard simd_dot(axis,v)>length*0.18 else {return base}
        return valid(base+limited(valid(v)-base,travel))
    }

    init?(_ main:Rig,_ side:Rig,front:PoseFrame,other:PoseFrame,
          frontBody:Bool,sideBody:Bool,offset:Float,head:PairedHead?,
          plate:Plate,shape:ScanShape?,headFactor:Float,trim:Trim,
          previous:SharedBody?=nil,onlyPhone:Bool?=nil) {
        guard abs(sin(offset))>0.70,main.scale>0.01,side.scale>0.01,
              main.transforms[0].active,side.transforms[0].active else {return nil}
        var left=Lens(main,angle:0),right=Lens(side,angle:offset)
        self.plate=plate
        let stamp=max(front.time,other.time)
        let elapsed=stamp-(previous?.time ?? stamp)
        let old=elapsed >= -0.1 && elapsed<0.65 ? previous?.world:nil
        time=old != nil ? max(stamp,previous?.time ?? stamp):stamp
        let dt=clipped(Float(elapsed),0,0.067)
        let a=onlyPhone==true ? right.unproject(side):left.unproject(main)
        let b=onlyPhone != nil ? a:right.unproject(side)
        let primary=frontBody || !sideBody ? a:b
        var model=Rig(scale:1)
        model.bands=primary.bands
        model.limbs=primary.limbs

        let qa=frontBody ? Float(1):0, qb=sideBody ? Float(1):0
        let hip=Self.pelvis,eyes=Self.eye
        let priorChest=old?.transforms[0].orientation(1)
        let observedChest=primary.transforms[0].orientation(1)
        var chestQ=observedChest
        if let priorChest {
            chestQ=priorChest
            if frontBody || sideBody {
                chestSpeed=previous?.chestSpeed ?? .zero
                chestQ=Self.advance(priorChest,observedChest,dt,velocity:&chestSpeed,rate:4.8,acceleration:42)
            }
        }
        let rawPelvis=Self.joint(chestQ,primary.transforms[130].orientation(1),twist:1.18,bend:1.10)
        var pelvisQ=rawPelvis
        if let old {
            hipSpeed=previous?.hipSpeed ?? .zero
            let prior=old.transforms[130].orientation(1)
            let next=Self.advance(prior,frontBody || sideBody ? rawPelvis:prior,dt,
                                   velocity:&hipSpeed,rate:5.4,acceleration:52)
            pelvisQ=Self.joint(chestQ,next,twist:1.18,bend:1.10)
        }
        let axial=shape?.torsoLength.map{$0*320/504} ?? 1
        let length=clipped(axial*Float(trim.height/trim.width),0.76,1.27)
        let thorax=Bone.basis(chestQ,CameraPoint(1,1,length),pivot:Self.chest,target:.zero,scale:1)
        for i in [0,2,3,4,5,6,7,8,9,22,23,24] {model.transforms[i]=thorax}

        func hipWeight(_ f:PoseFrame,_ base:Float)->Float {
            base * (BodyAxes(f).hip.middle == nil ? 0:1)
        }
        let ha=hipWeight(front,qa),hb=hipWeight(other,qb)
        let pa=a.transforms[130].camera(hip,1),pb=b.transforms[130].camera(hip,1)
        let measured=ha+hb>0 ? Self.locate(pa,pb,offset,ha,hb):primary.transforms[130].camera(hip,1)
        let priorCenter=old.map { $0.transforms[0].orientation(1).inverse.act($0.transforms[130].camera(hip,1)) }
        let center=chestQ.act(Self.chord(chestQ.inverse.act(measured),rest:-504*length,
                              cone:0.93,lower:0.82,upper:1.07,prior:priorCenter,travel:1150*dt))
        let hipWidth=clipped((shape?.hipSpan ?? 174.0/320)*320/174,0.86,1.17)
        model.transforms[130]=Bone.basis(pelvisQ,CameraPoint(hipWidth,1,1),pivot:hip,target:center,scale:1)

        let sa=a.transforms[1],sb=b.transforms[1]
        let useA=sa.active && (front.face != nil || front.head != nil || front.joints["left_eye"] != nil)
        let useB=sb.active && (other.face != nil || other.head != nil || other.joints["left_eye"] != nil)
        let best=useA || (!useB && sa.active) ? sa:sb
        let neckBase=thorax.camera(Rig.discs[7],1)
        let breadth=1+0.30*(clipped((shape?.headWidth ?? 174.0/320)*320/174,0.86,1.14)-1)
        var top=thorax.camera(Rig.discs[0],1),headQ=chestQ
        if best.active || old?.transforms[1].active==true {
            let lastHead=old.flatMap { $0.transforms[1].active ? $0.transforms[1].orientation(1):nil }
            // A body detector can hallucinate eyes on the nape. A face
            // facing the opposite way from the ribs is not a new heading.
            let transported=priorChest.map {chestQ * $0.inverse * (lastHead ?? $0)} ?? chestQ
            // A profile box often becomes usable before both eyes do. Only
            // accept it near the current prediction, in the correct lens.
            func hint(_ box:HeadBox?,_ lens:Lens)->simd_quatf? {
                guard let box,abs(box.yaw)>0.30,abs(box.yaw)<1.56,box.pitch.isFinite else {return nil}
                let estimate=lens.rotation.inverse*Bone.rotation(0,box.yaw,clipped(box.pitch,-0.6,0.6))
                guard abs(simd_dot(transported.vector,estimate.vector))>0.94 else {return nil}
                return estimate
            }
            let observed=head?.rotation ?? hint(front.head,left) ?? hint(other.head,right)
            let credible=observed.map{abs(simd_dot(chestQ.vector,$0.vector))>0.54} ?? false
            let desired:simd_quatf
            if let observed,credible {desired=observed}
            else {desired=simd_slerp(transported,chestQ,1-exp(-dt/0.21))}
            let bounded=Self.joint(chestQ,desired,twist:1.57,bend:1.06)
            headQ=bounded
            if let lastHead {
                headSpeed=previous?.headSpeed ?? .zero
                let next=Self.advance(lastHead,bounded,dt,velocity:&headSpeed,rate:7.5,acceleration:78)
                headQ=Self.joint(chestQ,next,twist:1.57,bend:1.06)
            }
            let k=headFactor/Float(trim.width)
            let depth=clipped((shape?.headDepth ?? 218.0/320)*320/218,0.78,1.22)
            let size=CameraPoint(breadth,1+0.56*(depth-1),1)*k
            let wa=useA ? qa:0,wb=useB ? qb:0
            var neck=Rig.discs[0]-Rig.discs[7]
            if wa+wb>0 && credible {
                let target=Self.locate(sa.camera(eyes,1),sb.camera(eyes,1),offset,wa,wb)
                let joint=target+headQ.act((Rig.discs[0]-eyes)*size)
                neck=chestQ.inverse.act(joint-neckBase)
            }
            var priorNeck:CameraPoint?
            if let old,let priorChest,lastHead != nil {
                let start=old.transforms[1].camera(Rig.discs[0],1)
                let end=old.transforms[0].camera(Rig.discs[7],1)
                priorNeck=priorChest.inverse.act(start-end)
            }
            top=neckBase+chestQ.act(Self.chord(neck,rest:116,cone:0.92,lower:0.78,upper:1.22,
                                               prior:priorNeck,travel:390*dt))
            var skull=Bone.basis(headQ,size,pivot:Rig.discs[0],target:top,scale:1)
            skull.side.z=best.side.z
            model.transforms[1]=skull
            model.transforms[25]=JawTravel.opening(head?.gape ?? 0).applied(to:skull)
        }
        model.chain(0,7,top,neckBase,headQ,chestQ,headFactor,1,.zero)
        // Preserve the lower back evidence from both outlines. Transfer
        // deviation from the chord, never the absolute screen coordinates.
        func curve(_ r:Rig)->CameraPoint {
            let p=r.transforms[113].camera(Rig.discs[7],1)
            let q=r.transforms[130].camera(Rig.discs[24],1)
            let mid=r.transforms[122].camera(Rig.discs[16],1)
            let t=(Rig.discs[7].z-Rig.discs[16].z)/(Rig.discs[7].z-Rig.discs[24].z)
            return mid-(p+(q-p)*t)
        }
        let sacrum=model.transforms[130].camera(Rig.discs[24],1)
        model.chain(7,24,neckBase,sacrum,chestQ,pelvisQ,1,1,.zero)
        let observed=Self.locate(curve(a),curve(b),offset,qa,qb)
        let baseline=curve(model)
        var correction=Self.limited(observed-baseline,42)
        if let old,let priorChest {
            let prior=chestQ.act(priorChest.inverse.act(curve(old)))-baseline
            correction=Self.limited(prior+Self.limited(correction-prior,260*dt),42)
        }
        if simd_length(correction)>0.5 {
            model.chain(7,24,neckBase,sacrum,chestQ,pelvisQ,1,1,correction)
        }
        model.transforms[24]=model.transforms[109]
        model.mergeLimbs(a,b,offset:offset,front:front,side:other,previous:old,dt:max(0,Float(elapsed)))
        if frontBody && model.transforms[1].active {
            left.focus(front,body:model,breadth:breadth,trim:trim,prior:old==nil ? nil:previous?.mac,dt:dt)
        }
        if sideBody && model.transforms[1].active {
            right.focus(other,body:model,breadth:breadth,trim:trim,prior:old==nil ? nil:previous?.phone,dt:dt)
        }
        if !frontBody && useA {left.registerEyes(main,model)}
        if !sideBody && useB {right.registerEyes(side,model)}
        self.mac=left
        self.phone=right
        self.world=model
    }
}

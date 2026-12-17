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

/// One instantaneous model in shoulder-centred, Mac-aligned atlas units.
/// Camera fits are evidence. Neither of them goes to Metal once registered.
struct SharedBody {
    private static let chest=CameraPoint(0,-77,1315)
    private static let pelvis=CameraPoint(0,-80,811)
    private static let eye=CameraPoint(-0.66,-161.16,1517.74)
    private struct Lens {
        let rotation:simd_quatf
        let k:Float
        var origin:CameraPoint
        init(_ rig:Rig,angle:Float) {
            k=rig.scale
            rotation=simd_quatf(angle:-angle,axis:CameraPoint(0,1,0))
            origin=rig.transforms[0].camera(SharedBody.chest,k)
        }
        func unproject(_ rig:Rig)->Rig {
            rig.converted(to:1,rotation:rotation.inverse,translation:rotation.inverse.act(-origin/k))
        }
        // A portrait has no observed shoulder origin. Infer that camera's
        // translation from the eyes, not from an imagined upright trunk.
        mutating func registerEyes(_ view:Rig,_ body:Rig) {
            guard view.transforms[1].active,body.transforms[1].active else {return}
            let model=body.transforms[1].camera(SharedBody.eye,1)
            origin=view.transforms[1].camera(SharedBody.eye,k)-rotation.act(model)*k
        }
        func project(_ body:Rig)->Rig {
            var rig=body.converted(to:k,rotation:rotation,translation:origin)
            let bones=rig.transforms
            func image(_ i:Int,_ p:CameraPoint)->V2 {bones[i].point(p.x,p.z,y:p.y)}
            rig.guides=[image(28,Rig.glenohumeral[0]),image(29,Rig.glenohumeral[1]),
                        image(0,SharedBody.chest),image(130,SharedBody.pelvis)]
            for i in 0...1 where bones[12+i].active {
                let s:Float=i==0 ? -1:1
                let p=bones[12+i].camera(CameraPoint(212*s,-69,1040),k)
                let q=bones[12+i].camera(CameraPoint(252*s,-116,810),k)
                if p.z<80*k {rig.arms[i]=V4(p.x,p.y,q.x,q.y)}
            }
            return rig
        }
    }

    private let world:Rig
    private let mac,phone:Lens
    func view(phone side:Bool)->Rig {(side ? phone:mac).project(world)}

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

    init?(_ main:Rig,_ side:Rig,front:PoseFrame,other:PoseFrame,
          frontBody:Bool,sideBody:Bool,offset:Float,head:PairedHead?,
          plate:Plate,shape:ScanShape?,headFactor:Float,trim:Trim) {
        guard abs(sin(offset))>0.70,main.scale>0.01,side.scale>0.01,
              main.transforms[0].active,side.transforms[0].active else {return nil}
        var left=Lens(main,angle:0),right=Lens(side,angle:offset)
        let a=left.unproject(main),b=right.unproject(side)
        let primary=frontBody || !sideBody ? a:b
        var model=Rig(scale:1)
        model.bands=primary.bands
        model.limbs=primary.limbs

        let qa=frontBody ? Float(1):0, qb=sideBody ? Float(1):0
        let hip=Self.pelvis,eyes=Self.eye
        let chestQ=primary.transforms[0].orientation(1)
        let pelvisQ=primary.transforms[130].orientation(1)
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
        let center=Self.limited(measured,504*length*1.07)
        let hipWidth=clipped((shape?.hipSpan ?? 174.0/320)*320/174,0.86,1.17)
        model.transforms[130]=Bone.basis(pelvisQ,CameraPoint(hipWidth,1,1),pivot:hip,target:center,scale:1)

        let sa=a.transforms[1],sb=b.transforms[1]
        let useA=sa.active && (front.face != nil || front.head != nil || front.joints["left_eye"] != nil)
        let useB=sb.active && (other.face != nil || other.head != nil || other.joints["left_eye"] != nil)
        let best=useA || (!useB && sa.active) ? sa:sb
        let neckBase=thorax.camera(Rig.discs[7],1)
        var top=thorax.camera(Rig.discs[0],1),headQ=chestQ
        if best.active {
            headQ=best.orientation(1)
            let k=headFactor/Float(trim.width)
            let breadth=clipped((shape?.headWidth ?? 174.0/320)*320/174,0.86,1.14)
            let depth=clipped((shape?.headDepth ?? 218.0/320)*320/218,0.78,1.22)
            let size=CameraPoint(1+0.30*(breadth-1),1+0.56*(depth-1),1)*k
            let wa=useA ? qa:0,wb=useB ? qb:0
            if wa+wb>0 {
                let target=Self.locate(sa.camera(eyes,1),sb.camera(eyes,1),offset,wa,wb)
                let joint=target+headQ.act((Rig.discs[0]-eyes)*size)
                // Reject a false eye or a carried face on the other side
                // of the body before it can invert the cervical chain.
                let neck=joint-neckBase
                let neutral=chestQ.act(CameraPoint(0,0,116))
                let constrained=neutral+Self.limited(neck-neutral,115)
                top=neckBase+Self.limited(constrained,156)
            }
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
        let correction=Self.limited(observed-curve(model),42)
        if simd_length(correction)>0.5 {
            model.chain(7,24,neckBase,sacrum,chestQ,pelvisQ,1,1,correction)
        }
        model.transforms[24]=model.transforms[109]
        model.mergeLimbs(a,b,offset:offset,front:front,side:other)
        model.finishSurfaces(plate)
        if !frontBody && useA {left.registerEyes(main,model)}
        if !sideBody && useB {right.registerEyes(side,model)}
        self.mac=left
        self.phone=right
        self.world=model
    }
}

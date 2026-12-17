import simd

/// Test-only calibrated reconstruction. The synthetic lenses are known to
/// the audit, never inferred from the reference joints or fitted to them.
enum HathaGeometry {
    typealias P = SIMD3<Float>
    typealias Lens = HathaChecks.Lens
    static let chest = P(0,-77,1315)

    struct Ray {
        let origin, direction:P
        // Midpoint of the shortest segment joining two rays, in mm. Keep
        // its length as a disagreement metric. Do not extrapolate backwards.
        func closest(_ other:Ray)->(point:P,gap:Float)? {
            let u=SIMD3<Double>(direction),v=SIMD3<Double>(other.direction)
            let w=SIMD3<Double>(other.origin)-SIMD3<Double>(origin)
            let n=simd_cross(u,v),den=simd_length_squared(n)
            guard den>1e-8*simd_length_squared(u)*simd_length_squared(v) else {return nil}
            let a=simd_dot(simd_cross(w,v),n)/den
            let b=simd_dot(simd_cross(w,u),n)/den
            guard a>0,b>0,a.isFinite,b.isFinite else {return nil}
            let left=SIMD3<Double>(origin)+u*a,right=SIMD3<Double>(other.origin)+v*b
            return (P((left+right)*0.5),Float(simd_distance(left,right)))
        }
    }

    struct Camera {
        let origin:P
        let focal:Float
        let principal:V2
        let toWorld:simd_float3x3
        init(_ lens:Lens) {
            // Lens.local(p) = R p + t. Direction vectors need only Rᵀ.
            focal=lens.focal
            principal=lens.principal
            let rotation=simd_float3x3(columns:(lens.direction(P(1,0,0)),
                                                lens.direction(P(0,1,0)),
                                                lens.direction(P(0,0,1))))
            toWorld=rotation.transpose
            origin=toWorld * (-lens.local(.zero))
        }
        func ray(_ p:P)->Ray {
            // Bone.camera's z is a rendering depth, not the lens range.
            Ray(origin:origin,direction:toWorld * P(p.x-principal.x,p.y-principal.y,focal))
        }
    }

    struct View {
        let lens:Camera
        let origin:P?              // projected chest anchor
        let axis:P?                // thorax superior axis, in world axes
        let camera:[P?]            // rendered x/y and depth in source pixels
        let relative:[P?]          // chest-relative, in world axes and mm
        let world:[P?]             // absolute only with a paired anchor
        let pixels:[Float?]        // per-joint distance to pinhole truth
    }
    struct Audit {
        let center:P?
        let gap:Float?
        let mac,phone:View
        let triangulated:[P?]      // independent paired pixel rays per joint
    }

    static func audit(_ a:Lens,_ front:Rig?,_ b:Lens,_ side:Rig?,truth:[P])->Audit {
        let left=Camera(a),right=Camera(b)
        func anchor(_ rig:Rig?)->P? {
            guard let r=rig,r.scale>0,r.transforms[0].active else {return nil}
            return r.transforms[0].camera(chest,r.scale)
        }
        func pair(_ x:P?,_ y:P?)->(point:P,gap:Float)? {
            guard let x,let y else {return nil}
            return left.ray(x).closest(right.ray(y))
        }
        func display(_ rig:Rig?,_ point:P?)->P? {
            guard let rig,let point else {return nil}
            let xy=rig.projected(point)
            return P(xy.x,xy.y,point.z)
        }
        let x=anchor(front),y=anchor(side)
        let root=pair(display(front,x),display(side,y))
        func read(_ lens:Lens,_ camera:Camera,_ rig:Rig?,_ anchor:P?)->View {
            let local=HathaChecks.recover(anchor == nil ? nil:rig)
            var projected=[P?](repeating:nil,count:local.count)
            var pixels=[Float?](repeating:nil,count:local.count)
            var axis:P?
            if let rig,let anchor {
                let up=rig.transforms[0].orientation(rig.scale).act(P(0,0,1))
                axis=camera.toWorld * up
                for i in local.indices {
                    guard let delta=local[i],let rendered=display(rig,anchor+delta*rig.scale) else {continue}
                    projected[i]=rendered
                    let error=simd_distance(V2(rendered.x,rendered.y),lens.project(truth[i]))
                    if error.isFinite {pixels[i]=error}
                }
            }
            let relative=local.map { $0.map { camera.toWorld * $0 } }
            let world=relative.map { p in p.flatMap { d in root.map { $0.point+d } } }
            return View(lens:camera,origin:display(rig,anchor),axis:axis,camera:projected,
                        relative:relative,world:world,pixels:pixels)
        }
        let mac=read(a,left,front,x),phone=read(b,right,side,y)
        let joints=mac.camera.indices.map { pair(mac.camera[$0],phone.camera[$0])?.point }
        return Audit(center:root?.point,gap:root?.gap,mac:mac,phone:phone,triangulated:joints)
    }

    static func check() {
        let a=Ray(origin:.zero,direction:P(0,0,2))
        let b=Ray(origin:P(4,3,8),direction:P(-3,0,0))
        let skew=a.closest(b)!
        precondition(simd_distance(skew.point,P(0,1.5,8))<0.001 && abs(skew.gap-3)<0.001)
        precondition(a.closest(a)==nil && a.closest(Ray(origin:b.origin,direction:-b.direction))==nil)

        let center=P(164,-1100,206)
        let front=Lens(yaw:0.11,range:2180,pitch:0.09,offset:P(61,-70,113))
        let frontCamera=Camera(front)
        func ray(_ lens:Lens,_ p:P)->Ray {
            let uv=lens.project(p)
            return Camera(lens).ray(P(uv.x,uv.y,0))
        }
        // Known rendered weak-perspective chest and right upper arm. The
        // image and world errors are deliberately different for this link.
        let up=simd_normalize(P(0,-3,-4))
        let pose=simd_quatf(from:P(0,0,1),to:up)
        let elbow=P(-212,-69,1040)
        let expected=center+pose.act(elbow-chest)
        func render(_ lens:Lens,shift:P = .zero)->Rig {
            let k=lens.focal/lens.local(center+shift).z
            let uv=lens.project(center+shift)
            let rotation=simd_quatf(Camera(lens).toWorld.transpose)*pose
            let bone=Bone.basis(rotation,P(repeating:k),pivot:chest,
                                target:P(uv.x,uv.y,47),scale:k)
            var r=Rig(scale:k)
            r.transforms[0]=bone; r.transforms[10]=bone
            return r
        }
        let frontRig=render(front)
        let truth=[P](repeating:expected,count:12)
        for yaw:Float in [-1.72,1.29] {
            var side=Lens(yaw:yaw,range:3540,pitch:-0.14,offset:P(-51,78,-96))
            side.focal=835
            for p in [center,expected,P(-510,-211,601)] {
                let hit=ray(front,p).closest(ray(side,p))!
                precondition(simd_distance(hit.point,p)<0.003 && hit.gap<0.003)
            }
            let result=audit(front,frontRig,side,render(side),truth:truth)
            precondition(simd_distance(result.center!,center)<0.003 && result.gap!<0.003)
            for (view,lens) in [(result.mac,front),(result.phone,side)] {
                precondition(simd_distance(view.axis!,up)<0.00001)
                precondition(simd_distance(view.world[2]!,expected)<0.003)
                let delta=lens.direction(expected-center)
                let xy=lens.project(center)+V2(delta.x,delta.y)*(lens.focal/lens.local(center).z)
                let residual=simd_distance(xy,lens.project(expected))
                precondition(residual>0.01 && abs(view.pixels[2]!-residual)<0.001)
                precondition(view.world[3]==nil && view.pixels[3]==nil)
            }
            var calibratedA=frontRig,calibratedB=render(side)
            calibratedA.perspective=V4(640,360,47,1/front.focal)
            calibratedB.perspective=V4(640,360,47,1/side.focal)
            let calibrated=audit(front,calibratedA,side,calibratedB,truth:truth)
            for (now,prior) in [(calibrated.mac,result.mac),(calibrated.phone,result.phone)] {
                precondition(now.pixels[2]!<0.001 && now.relative[2]==prior.relative[2])
                precondition(simd_distance(now.world[2]!,expected)<0.003)
            }
            precondition(simd_distance(calibrated.triangulated[2]!,expected)<0.004)
            // A common translation is invisible in chest-relative scores.
            // The paired world estimate must retain the entire 150 mm miss.
            let shift=P(90,0,120)
            let moved=audit(front,render(front,shift:shift),side,render(side,shift:shift),truth:truth)
            for view in [moved.mac,moved.phone] {
                precondition(simd_distance(view.relative[2]!,expected-center)<0.003)
                precondition(abs(simd_distance(view.world[2]!,expected)-150)<0.003)
            }
        }
        let partial=audit(front,frontRig,front,nil,truth:truth)
        precondition(partial.center==nil && partial.mac.world[2]==nil && partial.phone.pixels[2]==nil)
        precondition(partial.mac.pixels[2] != nil && partial.mac.relative[2] != nil)
        precondition(simd_length(front.local(frontCamera.origin))<0.001)
        print("PASS Hatha geometry • skew, missing and reversed rays, two pitched cameras, absolute mm and pixel residuals")
    }
}

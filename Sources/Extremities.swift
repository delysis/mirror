import Foundation
import simd

private typealias D3 = SIMD3<Float>

private struct JointTransform {
    // Camera x, y, anterior depth. Only x and y are scaled to image pixels.
    var basis: simd_float3x3
    let scale: Float
    let anchor: D3
    let target: D3
    let depthScale: Float

    func place(_ point:D3) -> D3 {
        let d=basis*(point-anchor)
        return target+D3(d.x*scale,d.y*scale,d.z*depthScale)
    }
    var bone: Bone {
        let a=place(.zero)
        let (x,y,z)=basis.columns
        return Bone(V2(a.x,a.y),V2(x.x,x.y)*scale,V2(z.x,z.y)*scale,
                    V2(y.x,y.y)*scale,V4(x.z*depthScale,y.z*depthScale,z.z*depthScale,a.z))
    }

    /// Align two perpendicular reference axes with an observed pair.
    /// Switching the sign of the third axis accounts for the y-down camera.
    static func basis(_ ref:D3, _ transverse:D3, _ axis:D3, _ lateral:D3) -> simd_float3x3 {
        let a=simd_normalize(ref)
        let c=simd_normalize(simd_cross(a,transverse))
        let b=simd_cross(c,a)
        let x=simd_normalize(axis)
        let z=simd_normalize(simd_cross(x,lateral))
        let y=simd_cross(z,x)
        return simd_float3x3(x,y,-z)*simd_float3x3(a,b,c).transpose
    }

    /// Rotate each link from its parent's frame about its proximal end, so
    /// flexion doesn't detach the knuckles. Missing joints inherit the parent.
    func link(_ a:D3, _ b:D3, to measurement:V2?, tip:Bool) -> JointTransform {
        let start=place(a)
        guard let measurement else {return self}
        let ref=b-a, length=simd_length(ref)
        let real=(measurement-V2(start.x,start.y))/scale
        let distance=simd_length(real)
        guard distance.isFinite, distance<length*2.65 else {return self}
        // Vision reports the skin of the fingertip. The tuft finishes inside it.
        // The hand already has its own measured scale. A misplaced
        // fingertip must not lengthen one phalanx to twice its length.
        let vector=real*min(tip ? 0.86:1,1.16*length/max(0.001,distance))
        let forward=basis*ref
        let dz=sqrt(max(0,length*length-simd_length_squared(vector)))
        let depth=dz*(forward.z > 0 ? 1:Float(-1))
        let desired=D3(vector.x,vector.y,depth)
        let a1=simd_normalize(forward),a2=simd_normalize(desired)
        guard simd_dot(a1,a2) > -0.999 else {return self}
        let r=simd_quatf(from:a1,to:a2)
        // Strip the parent's longitudinal fit before rotating the child.
        // Otherwise finger joints accumulate scale and shear down the ray.
        let x=simd_normalize(basis.columns.0)
        let z = -simd_normalize(simd_cross(x,basis.columns.1))
        let frame=simd_float3x3(x,simd_cross(x,z),z)
        let adjust=simd_quatf(from:simd_normalize(frame*ref),to:a1)
        var rotation=simd_float3x3(r*adjust)*frame
        // Only adapt length along this segment, never the bone's thickness.
        let error=(desired-rotation*ref)/simd_length_squared(ref)
        rotation.columns.0 += error*ref.x
        rotation.columns.1 += error*ref.y
        rotation.columns.2 += error*ref.z
        return JointTransform(basis:rotation,scale:scale,anchor:a,target:start,depthScale:depthScale)
    }
}

extension Rig {
    mutating func attachExtremities(_ map:PoseMap, yaw:Float, armsOnly:Bool=false) {
        guard transforms.count>=106,scale>0 else {return}
        for i in 0..<2 {
            let name=i==0 ? "right_":"left_"
            let side:Float=i==0 ? -1:1
            let forearm=transforms[12+i]
            let hand=map.extremities.hands[i]
            let wrist=map.joint(name+"wrist",0.27)
            if let pt=hand?.points.first ?? nil, wrist == nil || !forearm.active {
                attachHand(i,origin:pt,elbow:map.joint(name+"elbow"),sample:hand,yaw:yaw)
            } else if let wrist,forearm.active || hand != nil {
                attachHand(i,origin:wrist,elbow:map.joint(name+"elbow"),sample:hand,yaw:yaw)
            }
            if !armsOnly,let ankle=map.joint(name+"ankle"), transforms[18+i].active || map.extremities.feet[i] != nil {
                let direction=map.extremities.feet[i]?.direction
                let prior=V2(155*sin(yaw+side*0.24),68+54*abs(cos(yaw)))*scale
                attachFoot(i,origin:ankle,delta:direction ?? prior,yaw:yaw,
                           lift:map.extremities.feet[i]?.toeLift ?? 0)
            }
        }
    }

    private mutating func attachHand(_ i:Int, origin:V2, elbow:V2?,
                                    sample:ExtremityPose.Hand?, yaw:Float) {
        let side:Float=i==0 ? -1:1
        let wrist=EndAtlas.wrist[i], rays=EndAtlas.hand[i]
        let base=30+19*i
        let marks=sample?.points ?? []
        func point(_ j:Int)->V2? {
            guard marks.count==21,let p=marks[j],let start=marks[0] else {return nil}
            // Ease the correction between tracked hand and filtered body wrist
            // over the palm, leaving the fingertip locations nearly unchanged.
            let anchorCorrection=origin-start
            let w=clipped(1-simd_distance(start,p)/(scale*160),0.06,1)
            return p+anchorCorrection*w
        }
        let forwardRef=rays[2][1]-wrist
        let acrossRef=rays[1][1]-rays[4][1]
        // Fit the full knuckle fan, with the wrist fixed. A missing middle
        // knuckle must not rotate the palm toward the index or little finger.
        let f=simd_normalize(forwardRef)
        let lateral=simd_normalize(acrossRef-f*simd_dot(acrossRef,f))
        var aa:Float=0,ab:Float=0,bb:Float=0,fa=V2.zero,fb=V2.zero
        var seen=0
        for digit in 1...4 {
            guard let pt=point(digit*4+1) else {continue}
            let v=rays[digit][1]-wrist
            let a=simd_dot(v,f),b=simd_dot(v,lateral)
            aa+=a*a; ab+=a*b; bb+=b*b
            fa+=(pt-origin)*a; fb+=(pt-origin)*b
            seen+=1
        }
        let det=aa*bb-ab*ab
        let measured=seen>=2 && det>1
        let along=measured ? (fa*bb-fb*ab)/det:elbow.map{unit(origin-$0)*scale} ?? V2(0,scale)
        let across=measured ? (fb*aa-fa*ab)/det:.zero
        let direction=simd_length(along)>0.01 ? unit(along):V2(0,1)
        let n=perpendicular(direction)
        let k:Float
        let width:Float
        var bend:Float=0
        if measured {
            // Largest singular value of the observed 2x2 palm projection.
            // An orthographic rotation can shorten either in-plane axis.
            let p=simd_length_squared(along),q=simd_length_squared(across)
            let dot=simd_dot(along,across)
            let peak=sqrt(0.5*(p+q+hypot(p-q,2*dot)))
            let span=clipped(peak,0.69*scale,3.4*scale)
            // Two adjacent knuckles are too short a baseline for full depth.
            let fraction:Float = seen>2 ? 0.86:0.30
            let fallback=clipped(simd_length(along),scale*0.70,scale*3.4)
            let estimate=fallback+(span-fallback)*fraction
            // Folded or edge-on palms can foreshorten both image baselines
            // while the fingers still span the frame. Use several independent
            // proximal and middle phalanges as a robust lower bound on size.
            var ratios=[Float]()
            for digit in 1...4 {
                let chain=rays[digit]
                for segment in 1...2 {
                    let j=4*digit+segment
                    if let a=point(j),let b=point(j+1) {
                        let ratio=simd_distance(a,b)/simd_distance(chain[segment],chain[segment+1])
                        if (0.30...1.78).contains(ratio/estimate) {ratios.append(ratio)}
                    }
                }
            }
            ratios.sort()
            let lower=ratios.count>=4 ? ratios[(ratios.count*2)/3]*0.94:estimate
            k=max(estimate,min(estimate*1.45,lower,scale*3.4))
            width=clipped(simd_dot(across,n)/k,-1,1)
            let z=sqrt(max(0,1-width*width))
            let parallel=simd_dot(across,direction)/k
            bend=clipped(asin(clipped(-parallel*z/(z*z+0.15),-0.88,0.88)),-0.98,0.98)
        } else {
            k=scale*limbs[4+i].x*reach[i].y
            width = -side*(abs(direction.x)>0.80 ? 0.22:0.84)
        }
        let axis=D3(direction.x*cos(bend),direction.y*cos(bend),sin(bend))
        let normal=D3(-direction.x*sin(bend),-direction.y*sin(bend),cos(bend))
        let transverse=D3(n.x,n.y,0)*width+normal*sqrt(max(0,1-width*width))
        let frame=JointTransform.basis(forwardRef,acrossRef,axis,transverse)
        let forearm=transforms[12+i]
        let depth=forearm.active ? simd_dot(forearm.depth,V4(wrist.x,wrist.y,wrist.z,1)):148
        let palm=JointTransform(basis:frame,scale:k,anchor:wrist,
                                target:D3(origin.x,origin.y,depth),depthScale:k/scale)
        if measured,forearm.active,seen>=3 {
            alignForearm(i,wrist,acrossRef,palm)
        }
        transforms[14+i]=palm.bone
        let start=[0,3,7,11,15]
        for digit in 0..<5 {
            var parent=palm
            let chain=rays[digit]
            for j in 0..<(chain.count-1) {
                let targetIndex=digit==0 ? j+2:digit*4+1+j
                let last=j==chain.count-2
                parent=parent.link(chain[j],chain[j+1],to:point(targetIndex),tip:last)
                transforms[base+start[digit]+j]=parent.bone
            }
        }
    }

    // The atlas groups radius and ulna. Approximate pronation by rotating
    // their shared surface about the elbow-wrist line, with the hand's
    // transverse axis as evidence. Preserve both 3D endpoints exactly.
    private mutating func alignForearm(_ i:Int,_ wrist:D3,_ transverse:D3,_ palm:JointTransform) {
        let elbow=D3(i==0 ? -212:212,-69,1040)
        let forearm=transforms[12+i]
        let origin=forearm.camera(wrist,scale)
        let axis=origin-forearm.camera(elbow,scale)
        guard simd_length(axis)>scale*38 else {return}
        let n=simd_normalize(axis)
        func plane(_ point:D3)->D3 {point-n*simd_dot(point,n)}
        let a=plane(forearm.camera(wrist+transverse,scale)-origin)
        let b=plane(palm.bone.camera(wrist+transverse,scale)-origin)
        guard simd_length(a)>scale*10,simd_length(b)>scale*10 else {return}
        let angle=atan2(simd_dot(n,simd_cross(a,b)),simd_dot(a,b))
        // An edge-on hand cannot distinguish a half turn from a depth
        // reflection. Fade out that branch before the atan2 sign changes.
        let gain=clipped((Float.pi-abs(angle))/0.83,0,1)
        let r=simd_quatf(angle:clipped(angle,-1.18,1.18)*gain,axis:n)
        let current=forearm.orientation(scale)
        let thickness=scale*limbs[2+i].x
        transforms[12+i]=Bone.link(elbow,wrist,origin-axis,origin,basis:r*current,
                                   width:thickness,scale:scale)
    }

    /// The ankle and the visible end of a shoe identify a common foot frame.
    /// Preserve the tarsal arch and individual toe shapes; no toe landmarks
    /// are claimed from an opaque shoe or a few pixels of a bare foot.
    private mutating func attachFoot(_ i:Int,origin:V2,delta:V2,yaw:Float,lift:Float) {
        let ankle=EndAtlas.ankle[i], ray=EndAtlas.toe[i]-ankle
        let side:Float=i==0 ? -1:1
        // Solve yaw about the floor normal first, then the angle at which
        // we look down on the sole. Using ankle-to-toe itself as the lateral
        // constraint rolls the foot onto its edge as the leg approaches the
        // camera, collapsing all five toes and pushing the heel medially.
        let horizontal=V2(ray.x,ray.y)
        let reach=simd_length(horizontal), drop = -ray.z
        let lateralRatio=abs(delta.x)/max(1,simd_length(delta))
        let profile=clipped((lateralRatio-0.62)/0.34,0,1)
        let visibility=0.90+0.073*profile
        let k=min(scale*1.44,max(scale*limbs[10+i].x,simd_length(delta)/(simd_length(ray)*visibility)))
        let turn=asin(clipped(delta.x/(reach*k),-0.975,0.975))
        let s=sin(turn),c=cos(turn)
        let ahead=reach*c
        let span=hypot(ahead,drop)
        let pitch=clipped(asin(clipped(delta.y/(k*span),-0.99,0.99))-atan2(drop,ahead),-0.22,0.96)
        let p=sin(pitch),q=cos(pitch)
        let axis=D3(s,c*p,c*q)
        let across=D3(c,-s*p,-s*q)
        let frame=JointTransform.basis(D3(ray.x,ray.y,0),D3(-ray.y,ray.x,0),axis,across)
        let shin=transforms[18+i]
        let joint=CameraPoint(side*74,-74,-3)
        let depth=shin.active ? -shin.camera(joint,scale).z/scale:-sin(yaw)*side*78-3
        let target=D3(origin.x,origin.y,depth)
        let root=JointTransform(basis:frame,scale:k,anchor:ankle,target:target,depthScale:k/scale)
        let foot=root.bone
        transforms[20+i]=foot
        let base=68+i*19
        let rotation=simd_quatf(angle:-clipped(lift,0,0.65),
                                axis:simd_normalize(D3(-ray.y,ray.x,0)))
        let toeFrame=frame*simd_float3x3(rotation)
        for (digit,start) in [0,3,7,11,15].enumerated() {
            transforms[base+start]=foot
            let pivot=EndAtlas.mtp[i][digit]
            let downstream=JointTransform(basis:toeFrame,scale:k,anchor:pivot,
                                         target:root.place(pivot),depthScale:k/scale).bone
            for j in 1...(digit==0 ? 2:3) {transforms[base+start+j]=downstream}
        }
    }
}

// Derived from the adjacent bone surfaces in parts.json. Keep these constants
// available to standalone tests and avoid loading a resource on the camera queue.
enum EndAtlas {
    typealias D3 = CameraPoint
    static let hand: [[[D3]]] = [
        [
            [D3(-277.655, -128.481, 792.569), D3(-303.775, -148.816, 764.09), D3(-314.888, -160.678, 739.072), D3(-322.37, -170.691, 720.148)],
            [D3(-269.607, -121.485, 785.102), D3(-285.542, -139.132, 720.942), D3(-299.369, -154.96, 688.198), D3(-306.115, -171.545, 673.66), D3(-307.947, -186.132, 663.371)],
            [D3(-260.295, -118.033, 784.042), D3(-265.768, -138.654, 722.615), D3(-272.197, -161.75, 685.73), D3(-275.651, -180.067, 664.22), D3(-277.744, -194.809, 654.713)],
            [D3(-248.608, -119.524, 783.187), D3(-247.573, -139.697, 727.35), D3(-247.966, -160.513, 691.833), D3(-249.829, -179.738, 671.344), D3(-250.832, -193.498, 665.666)],
            [D3(-241.068, -124.928, 785.12), D3(-229.715, -142.329, 734.545), D3(-225.832, -157.595, 704.672), D3(-222.915, -170.305, 688.087), D3(-221.515, -180.858, 677.528)],
        ],
        [
            [D3(278.081, -127.814, 792.824), D3(303.833, -148.761, 764.208), D3(314.839, -161.832, 740.272), D3(322.797, -171.17, 720.192)],
            [D3(270.06, -121.385, 784.869), D3(285.333, -138.965, 720.994), D3(298.497, -155.046, 687.92), D3(305.702, -171.561, 673.284), D3(308.325, -185.909, 663.188)],
            [D3(259.229, -118.137, 783.754), D3(265.661, -138.83, 722.478), D3(272.355, -161.305, 685.419), D3(275.571, -179.91, 663.634), D3(277.291, -193.953, 654.678)],
            [D3(248.735, -119.593, 783.23), D3(247.345, -138.929, 726.75), D3(248.837, -160.168, 691.674), D3(248.609, -180.019, 671.614), D3(250.172, -193.792, 665.787)],
            [D3(241.561, -124.977, 785.214), D3(230.317, -141.601, 733.864), D3(225.79, -158.12, 704.956), D3(223.287, -170.347, 687.988), D3(221.415, -181.088, 677.296)],
        ],
    ]
    static let mtp:[[D3]]=[
        [D3(-95.722,-189.569,-57.17),D3(-116.246,-186.171,-58.084),D3(-130.109,-177.85,-61.087),D3(-138.748,-167.527,-60.738),D3(-147.383,-152.581,-63.865)],
        [D3(97.239,-188.847,-58.252),D3(118.356,-185.681,-59.379),D3(129.048,-178.753,-60.05),D3(139.445,-166.904,-60.743),D3(147.869,-152.392,-63.704)],
    ]
    static let wrist = [D3(-252.0, -116.0, 810.0), D3(252.0, -116.0, 810.0)]
    static let ankle = [D3(-74.0, -74.0, -3.0), D3(74.0, -74.0, -3.0)]
    static let toe = [D3(-139.3, -232.897, -67.537), D3(139.96, -232.907, -68.618)]
}

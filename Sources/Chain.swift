import Foundation
import simd

typealias CameraPoint=SIMD3<Float>

// Solve in a right-handed camera frame: x right, y down, z away.
// Camera z uses the same unit as x and y. Only the GPU boundary converts
// back to positive-towards-viewer depth in nominal atlas millimetres.
extension Bone {
    func camera(_ p:CameraPoint,_ scale:Float) -> CameraPoint {
        let v=point(p.x,p.z,y:p.y)
        return CameraPoint(v.x,v.y,-scale*simd_dot(depth,V4(p,1)))
    }
    static func basis(_ posture:simd_quatf,_ size:CameraPoint,
                      pivot:CameraPoint,target:CameraPoint,scale:Float)->Bone {
        let m=simd_float3x3(posture)*simd_float3x3(diagonal:size)
        return placed(m,pivot,target,scale)
    }
    private static func placed(_ rotation:simd_float3x3,_ pivot:CameraPoint,_ target:CameraPoint,_ scale:Float)->Bone {
        let (x,y,z)=rotation.columns
        let origin=target-rotation*pivot
        return Bone(V2(origin.x,origin.y),V2(x.x,x.y),V2(z.x,z.y),V2(y.x,y.y),
                    V4(x.z,y.z,z.z,origin.z)/(-max(scale,0.001)))
    }
    func orientation(_ k:Float) -> simd_quatf {
        let lateral=CameraPoint(dx.x,dx.y,-k*depth.x)
        let cranial=CameraPoint(dz.x,dz.y,-k*depth.z)
        let posterior=simd_cross(cranial,lateral)
        guard simd_length(posterior)>1e-6 else {return Bone.rotation(0,0,0)}
        let y=simd_normalize(posterior),z=simd_normalize(cranial)
        return simd_quatf(simd_float3x3(columns:(simd_cross(y,z),y,z)))
    }
    static func rotation(_ roll:Float,_ yaw:Float,_ pitch:Float) -> simd_quatf {
        let x=CameraPoint(1,0,0),y=CameraPoint(0,1,0),z=CameraPoint(0,0,1)
        return simd_quatf(angle:roll,axis:z)*simd_quatf(angle:pitch,axis:x) *
               simd_quatf(angle:-yaw,axis:y)*simd_quatf(angle:.pi/2,axis:x)
    }
    // Swing a rest axis onto the solved link. Twist comes from the local
    // anatomical frame. Only the axial component takes the fitted length.
    static func link(_ a:CameraPoint,_ b:CameraPoint,_ start:CameraPoint,_ end:CameraPoint,
                     basis:simd_quatf,width:Float,scale:Float)->Bone {
        let axis=b-a, direction=end-start
        let nominal=simd_length(axis), length=simd_length(direction)
        guard nominal>0.1,length>0.001,width>0 else {return Bone()}
        let d=axis/nominal
        let rotated=basis.act(d), target=direction/length
        let swing:simd_quatf
        if simd_dot(rotated,target) < -0.99995 {
            let up=abs(rotated.y)>0.85 ? CameraPoint(1,0,0):CameraPoint(0,1,0)
            swing=simd_quatf(angle:.pi,axis:simd_normalize(simd_cross(rotated,up)))
        } else {swing=simd_quatf(from:rotated,to:target)}
        let frame=simd_float3x3(swing*basis)
        let delta=(target*(length/nominal)-frame*d*width)
        let columns=simd_float3x3(columns:(delta*d.x,delta*d.y,delta*d.z))
        return placed(frame*width+columns,a,start,scale)
    }
}

extension Rig {
    // Exact BodyParts3D joint interfaces in superior-to-inferior order.
    // First is the skull interface; last is shared with the sacral surface.
    static let discs:[CameraPoint] = [
        CameraPoint(-0.64,-64.0,1482.0),
        CameraPoint(-0.64,-68.0,1463.5),
        CameraPoint(-0.878,-78.237,1446.195),
        CameraPoint(-0.655,-80.676,1429.98),
        CameraPoint(-0.661,-82.749,1414.02),
        CameraPoint(-0.665,-83.751,1397.95),
        CameraPoint(-0.736,-81.912,1381.965),
        CameraPoint(-0.696,-78.694,1365.835),
        CameraPoint(-0.764,-73.845,1348.325),
        CameraPoint(-0.652,-66.81,1328.18),
        CameraPoint(-0.669,-58.637,1307.065),
        CameraPoint(-0.63,-52.21,1284.68),
        CameraPoint(-0.646,-49.43,1259.75),
        CameraPoint(-0.651,-48.403,1233.115),
        CameraPoint(-0.665,-51.168,1207.065),
        CameraPoint(-0.657,-56.282,1182.045),
        CameraPoint(-0.658,-61.608,1154.825),
        CameraPoint(-0.648,-68.738,1127.61),
        CameraPoint(-0.672,-77.0,1099.925),
        CameraPoint(-0.654,-85.462,1070.195),
        CameraPoint(-0.649,-93.418,1040.565),
        CameraPoint(-0.66,-97.06,1006.845),
        CameraPoint(-0.646,-93.716,972.0),
        CameraPoint(-0.677,-83.511,942.11),
        CameraPoint(-0.681,-72.512,909.298),
    ]
    static let levels=discs.dropFirst().map{$0.z}
    static let back=discs.dropFirst().map{$0.y}

    static func thorax(_ q:Projection,_ state:Trunk,_ trim:Trim,restLength:Float?)->Bone {
        let k=simd_length(q.right)
        let lift=clipped(atan2(q.right.y,q.right.x)-state.chestRoll,-0.32,0.32)
        let both=(state.shoulders[0]+state.shoulders[1])*0.5
        // Both shoulders rise during abduction. Recover the sternal level
        // instead of carrying the rib cage up by the full observed amount.
        let raised=(state.arm[0].lift+state.arm[1].lift)*0.5
        let o=q.origin+unit(q.down)*((abs(sin(lift))*84+raised*30)*k)+both*0.71
        let size=clipped((restLength ?? state.spineLength)/504*Float(trim.height),k*0.76,k*1.27)
        let orientation=state.pairedChest ?? Bone.rotation(state.chestRoll,state.chestYaw,state.pitch)
        return .basis(orientation,CameraPoint(k,k,size),pivot:CameraPoint(0,-77,1315),
                      target:CameraPoint(o.x,o.y,0),scale:k)
    }

    mutating func articulate(_ m:PoseMap,_ q:Projection,_ chest:Bone,_ state:Trunk,_ trim:Trim,
                             mask:Silhouette? = nil) {
        let k=scale, root=CameraPoint(0,-80,811)
        let correction=(unit(q.right)*Float(trim.x)+unit(q.down)*Float(trim.y))*(320*k)
        let fitted=state.center+correction
        let projected=chest.point(0,811,y:-80)
        let weight=clipped(state.support,0,1)
        let manual=abs(Float(trim.height-1))+abs(Float(trim.width-1))
        let center=fitted+(projected-fitted)*clipped(0.22*(1-weight)+manual*0.50,0,0.45)
        let depth=state.pelvicDepth ?? (sin(state.pitch)*state.spineLength)
        let hipSize=k*state.hipScale
        let pitch=state.pelvicRock == nil ? state.pitch*0.45:0
        let compensate=atan2(sin(pitch)*sin(state.hipYaw),max(0.24,cos(state.hipYaw)))
        // Apply a measured rock about the pelvis's own left-right axis so
        // the same motion projects correctly from either side.
        let pelvisQ=(state.pairedPelvis ?? Bone.rotation(state.hipRoll+compensate,state.hipYaw,pitch)) *
            simd_quatf(angle:state.pelvicRock ?? 0,axis:CameraPoint(1,0,0))
        let pelvis=Bone.basis(pelvisQ,CameraPoint(hipSize,k,k),pivot:root,
                              target:CameraPoint(center.x,center.y,depth),scale:k)
        transforms[130]=pelvis
        guides[3]=center

        let head=transforms[1].active ? transforms[1]:chest
        let skull=head.camera(Self.discs[0],k)
        let thorax=chest.camera(Self.discs[7],k)
        let sacrum=pelvis.camera(Self.discs[24],k)
        // Face pose supplies rotation but its depth origin is arbitrary.
        // Register it to the same depth frame as T1, including a forward lean.
        let restUpper=chest.camera(Self.discs[0],k)
        let headOffset=restUpper.z-skull.z
        for i in [1,25] where transforms[i].active {transforms[i].depth.w -= headOffset/k}
        let top=CameraPoint(skull.x,skull.y,restUpper.z)
        let bodyOrientation=chest.orientation(k)
        let headK=clipped(simd_length(head.dz),k*0.74,k*1.40)
        chain(0,7,top,thorax,head.orientation(k),bodyOrientation,headK,k,.zero)
        let axis = -perpendicular(unit(center-q.origin))
        let waist=axis*(state.waist*k*320)
        let back=state.backBend ?? Self.backBend(m,mask,q.origin,state.center,k*320,state.chestYaw,bands)
        chain(7,24,thorax,sacrum,bodyOrientation,pelvisQ,k,k,CameraPoint(waist.x,waist.y,0),
              profile:(back ?? 0)*sin(state.chestYaw))
        transforms[24]=transforms[109]
    }

    // Horizontal cuts of BodyParts3D FJ2810 (|x| < 110 mm) at discs 15...22.
    // Each pair gives disc-to-back distance and full sagittal width in mm.
    private static let posteriorCuts:[V2]=[
        V2(91.2,259.5),V2(91.8,249.2),V2(93.1,245.7),V2(95.1,237.7),
        V2(96.7,230.6),V2(99.0,220.1),V2(97.8,212.4),V2(90.3,203.1)
    ]

    // Measure the contour in the moving shoulder-to-hip frame. No previous
    // correction or display trim feeds back into the next observation.
    // nil means hidden or unreliable, zero means a visible neutral contour.
    static func backBend(_ m:PoseMap,_ mask:Silhouette?,_ origin:V2,_ hip:V2,_ span:Float,
                         _ yaw:Float,_ bands:[V4]?)->Float? {
        let view=clipped((acos(abs(cos(yaw)))-1.12)/0.32,0,1)
        guard view>0 else {return 0}
        let axis=hip-origin
        guard let mask,span*min(mask.scale.x,mask.scale.y)>20,
              (1.0...2.2).contains(simd_length(axis)/span) else {return nil}
        let back=perpendicular(unit(axis))*(sin(yaw)>0 ? span:-span)
        // A forearm crossing behind the waist can merge with the silhouette.
        func onArm(_ p:V2)->Bool {
            for side in ["left_","right_"] {
                guard let elbow=m.joint(side+"elbow",0.38) else {continue}
                for key in ["shoulder","wrist"] {
                    guard let end=m.joint(side+key,0.38) else {continue}
                    let link=end-elbow
                    let t=clipped(simd_dot(p-elbow,link)/max(1,simd_length_squared(link)),0,1)
                    if simd_distance(p,elbow+link*t)<span*0.14 {return true}
                }
            }
            return false
        }
        var residuals=[Float]()
        for (j,cut) in Self.posteriorCuts.enumerated() {
            let i=j+15,disc=Self.discs[i]
            let t=(1315-disc.z)/504
            let seed=origin+axis*t+back*((disc.y+77+3*t)/320)
            guard let rear=mask.edge(from:seed,along:back,limit:0.56),
                  let front=mask.edge(from:seed,along:-back,limit:0.75),
                  (0.14...0.53).contains(rear),(0.15...0.69).contains(front) else {continue}
            let edge=seed+back*rear
            guard edge.x>1,edge.y>1,edge.x<m.frameSize.x-1,edge.y<m.frameSize.y-1,!onArm(edge) else {continue}
            let band=Int(((1420-Self.discs[i].z)/25).rounded())
            let depth=bands.flatMap{$0.indices.contains(band) ? $0[band].y:nil} ?? 1
            let nominal=cut*(depth/320)
            let extra=rear+front-nominal.y
            guard (-0.16...0.17).contains(extra) else {continue}
            // Require both edges to move together. A jacket or a sleeve
            // can increase thickness on just one side of the silhouette.
            residuals.append(rear-nominal.x-max(0,extra))
        }
        guard residuals.count>=5 else {return nil}
        residuals.sort()
        let gap=(residuals[residuals.count/2]+residuals[(residuals.count-1)/2])*0.5
        let support=residuals.filter{abs($0-gap)<0.058}.count
        guard support>=5 else {return nil}
        return clipped((gap-0.025)*0.72,0,0.09)*view*min(1,Float(support)/7)
    }

    // All 24 links use a single shared chain of 25 joints. Set the endpoint
    // constraints exactly. Fit intermediate joints against rest curvature
    // and a measured waist offset, distributing length error over the arc.
    mutating func chain(_ a:Int,_ b:Int,_ start:CameraPoint,_ end:CameraPoint,
                                _ first:simd_quatf,_ last:simd_quatf,_ width0:Float,_ width1:Float,_ waist:CameraPoint,
                                profile:Float = 0) {
        let rest=Self.discs
        let n=b-a
        var target=[CameraPoint](),lengths=[Float](),rotations=[simd_quatf]()
        let span=rest[a].z-rest[b].z
        let k=scale
        let world=end-start
        let back=perpendicular(unit(V2(world.x,world.y)))*(320*k*profile)
        let per=simd_length(world)/max(1,simd_distance(rest[a],rest[b]))
        let along=clipped(per,k*0.60,k*1.45)
        var arc:Float=0
        for j in 0...n {
            let t=(rest[a].z-rest[a+j].z)/span
            let ease=t*t*(3-2*t)
            let bend=a==0 ? ease : ease*(0.54+0.46*t)
            let frame=simd_slerp(first,last,bend)
            rotations.append(frame)
            let curve=rest[a+j]-(rest[a]+(rest[b]-rest[a])*t)
            let width=width0+(width1-width0)*t
            var point=start+world*t+frame.act(curve)*width
            // Tangents at both ends preserve local lean independently of
            // the line between the shoulders and the two hip sockets.
            let tangent=CameraPoint(0,0,-span*along)
            let atStart=first.act(tangent)-world,atEnd=last.act(tangent)-world
            let tangentGain:Float = a==0 ? 0.36:0.61
            point += (atStart*(1-t)-atEnd*t)*(t*(1-t)*tangentGain)
            point += waist*(16*t*t*(1-t)*(1-t))
            // Peak at two thirds of the arc, preserving both end tangents.
            point += CameraPoint(back.x,back.y,0)*(Float(729.0/16.0)*t*t*t*t*(1-t)*(1-t))
            target.append(point)
            if j>0 {
                let dist=simd_distance(rest[a+j],rest[a+j-1])
                lengths.append(dist)
            }
        }
        for j in 1...n {arc += simd_distance(target[j],target[j-1])}
        let ratio=arc/max(0.001,lengths.reduce(0,+))
        let ideal=lengths.map{max(0.001,$0*ratio)}
        var joints=target
        for _ in 0..<6 {
            for pass in 0...1 {
                for index in 0..<n {
                    let i=pass==0 ? index:n-1-index
                    let d=joints[i+1]-joints[i]
                    let diff=d*(1-ideal[i]/max(0.001,simd_length(d)))
                    if i==0 {joints[1]-=diff}
                    else if i+1==n {joints[i]+=diff}
                    else {joints[i]+=diff*0.5;joints[i+1]-=diff*0.5}
                }
            }
            for i in 1..<n {joints[i] += (target[i]-joints[i])*0.09}
        }
        for j in 0..<n {
            let width=width0+(width1-width0)*(Float(j)+0.5)/Float(n)
            let rot=simd_slerp(rotations[j],rotations[j+1],0.50)
            transforms[106+a+j]=Bone.link(rest[a+j],rest[a+j+1],joints[j],joints[j+1],
                                          basis:rot,width:width,scale:k)
        }
    }

    static func hingeReachable(_ distance:Float,upper:Float,lower:Float)->Bool {
        let reach=upper+lower
        return distance>max(abs(upper-lower),0.16*reach) && distance<1.20*reach
    }

    // Two lengths give a circle of possible elbows or knees. Choose
    // the point nearest the transported upper link, then the preferred bend.
    static func hingePosition(_ start:CameraPoint,_ end:CameraPoint,upper:Float,lower:Float,
                              previous:CameraPoint?,preferred:CameraPoint)->CameraPoint? {
        let axis=end-start,d=simd_length(axis),reach=upper+lower
        guard hingeReachable(d,upper:upper,lower:lower) else {return nil}
        if d>=reach {return start+axis*(upper/reach)}
        let u=axis/d
        let along=(upper*upper-lower*lower+d*d)/(2*d)
        let radius=sqrt(max(0,upper*upper-along*along))
        func perpendicular(_ v:CameraPoint)->CameraPoint {v-u*simd_dot(v,u)}
        var direction=perpendicular(previous ?? .zero)
        if simd_length(direction)<0.05*upper {direction=perpendicular(preferred)}
        guard simd_length(direction)>0.001 else {return nil}
        return start+u*along+simd_normalize(direction)*radius
    }

    // Reconstruct missing limb depth from segment length. The observed knee
    // and ankle always set projected endpoints, including in a deep squat.
    mutating func leg(_ m:PoseMap,_ i:Int,_ direction:Float,_ yaw:Float) {
        let name=i==0 ? "right_":"left_"
        let k=scale
        let hip=CameraPoint(87*direction,-80,811)
        let joint=CameraPoint(73*direction,-82,374)
        let ankle=CameraPoint(74*direction,-74,-3)
        let pelvis=transforms[130]
        let start=pelvis.camera(hip,k)
        let angle=m.trunk?.hipYaw ?? yaw
        let turn=Bone.rotation(0,angle,0)
        guard let knee=m.joint(name+"knee",0.28) else {
            // Preserve the measured ankle for fusion even if this camera
            // missed the knee. The other camera may still see the bend.
            guard m.joint(name+"hip") != nil,let foot=m.joint(name+"ankle",0.30) else {return}
            let end=CameraPoint(foot.x,foot.y,start.z+turn.act(ankle-hip).z*k)
            guard let middle=Self.hingePosition(start,end,upper:simd_distance(hip,joint)*k*limbs[6+i].w,
                lower:simd_distance(joint,ankle)*k*limbs[8+i].w,previous:nil,
                preferred:turn.act(CameraPoint(0,-1,0))) else {return}
            transforms[16+i]=Bone.link(hip,joint,start,middle,basis:turn,width:k*limbs[6+i].x,scale:k)
            transforms[18+i]=Bone.link(joint,ankle,middle,end,basis:turn,width:k*limbs[8+i].x,scale:k)
            return
        }
        func endpoint(_ from:CameraPoint,_ xy:V2,_ length:Float,_ index:Int,_ sign:Float)->CameraPoint {
            let projected=simd_distance(V2(from.x,from.y),xy)
            let natural=length*k*limbs[6+index].w
            let d=m.trunk?.depth[index]
            let bounded=sqrt(max(0,natural*natural-projected*projected))
            let inferred=bounded*clipped((natural-projected)/(natural*0.20),0,1)*sign
            var toward=inferred
            if let d {
                let prior=clipped(d*natural,-bounded-0.14*natural,bounded+0.14*natural)
                toward=prior*0.82+copysign(abs(inferred),prior)*0.18
            }
            return CameraPoint(xy.x,xy.y,from.z-toward)
        }
        let middle=endpoint(start,knee,437,i,1)
        guard simd_distance(start,middle)<k*740 else {return}
        transforms[16+i]=Bone.link(hip,joint,start,middle,basis:turn,width:k*limbs[6+i].x,scale:k)
        if let foot=m.joint(name+"ankle") {
            let end=endpoint(middle,foot,377,2+i,-1)
            if simd_distance(middle,end)<k*660 {
                transforms[18+i]=Bone.link(joint,ankle,middle,end,basis:turn,width:k*limbs[8+i].x,scale:k)
            }
        }
    }
}

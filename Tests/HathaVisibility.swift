import simd

/// Test-only occlusion of joint centres. A nearer, unrelated body part
/// must interrupt the line of sight before the target's own surface.
enum HathaVisibility {
    typealias P=SIMD3<Float>
    typealias Lens=HathaChecks.Lens

    private struct Capsule {
        let a,d:P
        let radius:Float
        let owners:UInt16
        init(_ start:P,_ end:P,_ r:Float,_ joints:Int...) {
            a=start;d=end-start;radius=r
            owners=joints.reduce(0){$0 | (1 << $1)}
        }
        func blocks(_ axis:P,_ near:Float,_ far:Float,_ joint:Int)->Bool {
            guard owners & (1 << joint)==0 else {return false}
            // Minimize separation of two finite segments in camera space.
            // Project onto the plane transverse to the ray first. If the
            // closest point lies beyond an end, minimize against that end.
            let z=simd_dot(axis,a),dz=simd_dot(axis,d)
            guard min(z,z+dz)<far+radius,max(z,z+dz)>near-radius else {return false}
            let plane=d-axis*dz
            let length=simd_length_squared(plane)
            var u:Float=length>1e-6 ? min(1,max(0,-simd_dot(plane,a-axis*z)/length)):0
            let depth=z+u*dz,t=min(far,max(near,depth))
            if t != depth {
                let dd=simd_length_squared(d)
                if dd>0 {u=min(1,max(0,simd_dot(axis*t-a,d)/dd))}
            }
            return simd_length_squared(a+u*d-axis*t)<radius*radius
        }
    }

    static func hidden(_ lens:Lens,_ model:[P])->Set<String> {
        let names=HathaChecks.names
        precondition(model.count==names.count)
        let p=model.map(lens.local)
        let chest=(p[0]+p[1])*0.5,hip=(p[6]+p[7])*0.5
        let right=simd_normalize(p[13]-p[12])
        let g=lens.build.proportions,w=g.girth
        let (skull,front)=HathaChecks.skull(p,g.head)
        var volumes=[Capsule(skull,skull,103*g.head,12,13,14),Capsule(chest,skull,55*w,12,13,14),
                     Capsule(p[0],p[1],58*w,0,1),Capsule(p[6],p[7],85*w,6,7)]
        for i in 0...1 {
            let upper=chest+(p[i]-chest)*0.41,lower=hip+(p[6+i]-hip)*0.66
            volumes.append(Capsule(upper,lower,103*w,i,6+i))
            volumes.append(Capsule(p[i],p[i+2],46*w,i,i+2))
            volumes.append(Capsule(p[i+2],p[i+4],34*w,i+2,i+4))
            volumes.append(Capsule(p[i+4],p[i+4],40*g.arm,i+4))
            volumes.append(Capsule(p[i+6],p[i+8],68*w,i+6,i+8))
            volumes.append(Capsule(p[i+8],p[i+10],46*g.leg,i+8,i+10))
        }
        let surface:[Float]=[58,58,40,40,40,40,85,85,56,56,35,35,6,6,6]
        var result=Set<String>()
        for i in names.indices {
            guard p[i].z>=Lens.near else {result.insert(names[i]);continue}
            let length=simd_length(p[i]),axis=p[i]/length
            if i>=12 {
                // Ignore the eyes' own skull capsule. A far eye turns
                // out of view in profile, while the near eye remains.
                let normal=front+right*(i==12 ? -0.45:i==13 ? 0.45:0)
                if simd_dot(axis,normal)>0.08 {result.insert(names[i]);continue}
            }
            let thickness=i>=12 ? g.head:(i>=8 ? g.leg:(i==4 || i==5 ? g.arm:w))
            let near=Lens.near/axis.z,far=length-surface[i]*thickness
            if far>near && volumes.contains(where:{$0.blocks(axis,near,far,i)}) {
                result.insert(names[i])
            }
        }
        return result
    }

    static func check() {
        let mac=Lens(yaw:0,range:2600),rear=Lens(yaw:.pi,range:2600)
        var m=HathaChecks.mannequin(HathaChecks.sequence()[0])
        precondition(hidden(mac,m).isEmpty)
        let a=hidden(Lens(yaw:.pi/2,range:2600),m)
        let b=hidden(Lens(yaw: -.pi/2,range:2600),m)
        precondition(a.contains("left_knee") && !a.contains("right_knee"))
        precondition(b.contains("right_knee") && !b.contains("left_knee"))
        // Position the right wrist directly over the opposite shoulder
        // in the front image, keeping both arm segments at full length.
        let eye=P(0,-830,-2600)
        (m[2],m[4])=HathaChecks.limb(m[0],eye+(m[1]-eye)*0.88,280,236,-1)
        precondition(simd_distance(mac.project(m[1]),mac.project(m[4]))<0.01)
        let f=hidden(mac,m),r=hidden(rear,m)
        precondition(f.contains("left_shoulder") && !f.contains("right_wrist"))
        precondition(r.contains("right_wrist") && !r.contains("left_shoulder"))
    }
}

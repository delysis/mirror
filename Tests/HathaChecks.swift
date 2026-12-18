import CoreVideo
import Foundation
import simd

/// Motion capture benchmark. The reference uses fixed length links and
/// independently placed pinhole cameras. No inverse tracking code runs here.
enum HathaChecks {
    typealias P = SIMD3<Float>
    static let rad = Float.pi / 180
    static let names = ["right_shoulder","left_shoulder","right_elbow","left_elbow",
                        "right_wrist","left_wrist","right_hip","left_hip","right_knee",
                        "left_knee","right_ankle","left_ankle","right_eye","left_eye","nose"]
    struct Pose {
        let name:String
        // World coordinates in mm, with y down and positive z away from the Mac.
        var height,depth,hinge,sideBend:Float
        var elevation,reach,feet:V2
        var tilt:Float
        init(_ name:String,_ height:Float,_ depth:Float,_ hinge:Float,_ lift:Float,
             lean:Float=0,tilt:Float=0,feet:V2 = .zero,place:V2 = .zero) {
            self.name=name
            self.height=height; self.depth=depth; self.hinge=hinge; self.sideBend=lean
            self.elevation=V2(repeating:lift); self.tilt=tilt; self.feet=feet; self.reach=place
        }
        func blend(_ next:Pose,_ t:Float)->Pose {
            let a=t*t*(3-2*t)
            func mix(_ x:Float,_ y:Float)->Float { x+(y-x)*a }
            var p=Pose(next.name,mix(height,next.height),mix(depth,next.depth),
                       mix(hinge,next.hinge),0,lean:mix(sideBend,next.sideBend),tilt:mix(tilt,next.tilt))
            p.elevation=elevation+(next.elevation-elevation)*a
            p.feet=feet+(next.feet-feet)*a
            p.reach=reach+(next.reach-reach)*a
            return p
        }
    }
    enum Holding:String,CaseIterable {
        case right="-right-low",left="-left-low"
        var arm:Int {self == .right ? 0:1}
    }
    static func sequence(holding:Holding?=nil)->[Pose] {
        let mountain=Pose("Mountain",874,0,0,5)
        let salute=Pose("Upward salute",874,0,-4,172)
        let chair=Pose("Chair",706,193,31,146)
        let half=Pose("Half lift",813,173,71,7)
        let fold=Pose("Forward fold",750,161,115,0,place:V2(1,-265))
        let back=V2(repeating:1012)
        var poses=[mountain,salute,Pose("Crescent left",851,0,0,172,lean:24,tilt:-8),
                   salute,Pose("Crescent right",851,0,0,172,lean:-24,tilt:8),salute,chair]
        for lead in 0...1 {
            var feet=V2.zero
            feet[lead]=1012
            let lunge=Pose(lead==0 ? "Left lunge":"Right lunge",471,335,84,0,feet:feet,place:V2(1,-230))
            let plank=Pose("Plank",447,325,80,0,feet:back,place:V2(1,-209))
            let table=Pose("Tabletop",472,554,86,0,feet:V2(repeating:928),place:V2(1,50))
            let dog=Pose("Downward dog",688,538,135,48,feet:back,place:V2(1,-209))
            poses += [half,fold,lunge,plank,
                      Pose("Low cobra",132,208,51,0,feet:back,place:V2(1,-207)),
                      table,Pose("Cat",472,555,92,0,feet:table.feet,place:table.reach),
                      Pose("Cow",455,545,83,0,feet:table.feet,place:table.reach),
                      table,dog,lunge,fold,half,chair,salute,mountain]
        }
        // Change the free raises only. Enrollment and floor contacts
        // are identical, including the reach into and out of the fold.
        if let holding {
            for i in poses.indices where poses[i].elevation.x>90 {
                precondition(poses[i].reach.x==0)
                poses[i].elevation[holding.arm]=mountain.elevation[holding.arm]
            }
        }
        return poses
    }
    // Intersection of two spheres in the sagittal plane. Choose the knee
    // in front, elbow behind. Clamp the target, never scale a link.
    static func limb(_ root:P,_ target:P,_ a:Float,_ b:Float,_ sign:Float)->(P,P) {
        let d=target-root
        let r=min(simd_length(d),a+b-0.05)
        precondition(r>abs(a-b))
        let axis=simd_normalize(d)
        let pole=simd_normalize(P(0,axis.z,-axis.y))*sign
        let x=(a*a-b*b+r*r)/(2*r)
        return (root+axis*x+pole*sqrt(max(0,a*a-x*x)),root+axis*r)
    }
    // Synthetic proportions, independent of the single bundled anatomy.
    // Ratios vary by segment. No global height multiplier is applied to the
    // finished pose, so hand and ankle contacts remain on the same floor.
    struct Proportions {
        let leg,trunk,arm,shoulders,hips,head,girth:Float
    }
    enum Build:String,CaseIterable {
        case standard,compact,tall,broad
        var proportions:Proportions {
            switch self {
            case .standard: return .init(leg:1,trunk:1,arm:1,shoulders:1,hips:1,head:1,girth:1)
            case .compact: return .init(leg:0.87,trunk:0.92,arm:0.91,shoulders:0.91,hips:0.98,head:0.97,girth:0.96)
            case .tall: return .init(leg:1.13,trunk:1.08,arm:1.14,shoulders:1.06,hips:1.04,head:1.03,girth:0.99)
            case .broad: return .init(leg:0.98,trunk:1.01,arm:1.02,shoulders:1.22,hips:1.18,head:1.04,girth:1.22)
            }
        }
    }
    // Recover the head frame from the same eye and nose offsets used in
    // the forward model. The crown follows a nod during a fold.
    static func skull(_ p:[P],_ scale:Float)->(center:P,front:P) {
        let eyes=(p[12]+p[13])*0.5,right=simd_normalize(p[13]-p[12])
        let nose=p[14]-eyes
        let front=simd_normalize(nose*35-simd_cross(right,nose)*30)
        return (eyes-(front*70+simd_cross(right,front)*20)*scale,front)
    }
    static func mannequin(_ p:Pose,build:Build = .standard)->[P] {
        let g=build.proportions
        let thigh=437*g.leg,shank=377*g.leg,trunk=480*g.trunk
        let depth=p.depth*g.leg,feet=p.feet*g.leg
        let roll=simd_quatf(angle:rad*p.sideBend,axis:P(0,0,1))
        let hipAxis=simd_quatf(angle:rad*p.tilt,axis:P(0,0,1))
        // A planted ankle sets the lowest possible hip before the front
        // of the knee reaches the floor. Raise the pelvis as one rigid link
        // throughout the step instead of clipping either knee.
        var height=p.height*g.leg
        let shin=sqrt(Float(377*377-9*9))*g.leg // ankle and knee centres at 65 and 56 mm
        for i in 0...1 {
            let dz=feet[i]-shin-depth
            if abs(dz)<thigh {
                let dy=hipAxis.act(P((i==0 ? -87:87)*g.hips,0,0)).y
                height=max(height,56*g.leg+dy+sqrt(thigh*thigh-dz*dz))
            }
        }
        let pelvis=P(0,-height,depth)
        // Set the hand target relative to each build's reach. A long-legged
        // subject may need to plant closer to the feet in downward dog.
        var hinge=p.hinge*rad,wristZ=p.reach.y*g.leg
        let wristY = -48*g.arm,spread=15*g.arm
        if p.reach.x==1 {
            let a=height+wristY,reach=510*g.arm
            let arm=sqrt(reach*reach-spread*spread)
            let limit=arm+trunk
            wristZ=max(wristZ,depth-sqrt(max(0,limit*limit-a*a)))
            let b=depth-wristZ,d=hypot(a,b)
            let c=(arm*arm-trunk*trunk-d*d)/(2*trunk*d)
            let minimum=acos(max(-1,min(1,c)))-atan2(b,a)
            hinge=max(hinge,minimum)
        }
        let turn=roll*simd_quatf(angle:hinge,axis:P(1,0,0))
        let chest=pelvis+turn.act(P(0,-trunk,0))
        let head=roll*simd_quatf(angle:max(0,hinge-28*rad),axis:P(1,0,0))
        let eyes=chest+head.act(P(0,-203,-72)*g.head)
        var joints=[P](repeating:.zero,count:names.count)
        for i in 0...1 {
            let sign:Float=i==0 ? -1:1
            let hip=pelvis+hipAxis.act(P(sign*87*g.hips,0,0))
            let shoulder=chest+turn.act(P(sign*160*g.shoulders,0,0))
            let arm=p.elevation[i]*rad
            let free=shoulder+roll.act(P(sign*63,502*cos(arm),-502*sin(arm))*g.arm)
            let planted=P(sign*(160*g.shoulders+spread),wristY,wristZ)
            let wrist=free+(planted-free)*p.reach.x
            let foot=P(sign*87*g.hips,-65*g.leg,feet[i])
            joints[i]=shoulder
            (joints[2+i],joints[4+i])=limb(shoulder,wrist,280*g.arm,236*g.arm,-1)
            joints[6+i]=hip
            (joints[8+i],joints[10+i])=limb(hip,foot,thigh,shank,1)
            precondition(joints[8+i].y <= -56*g.leg+0.01 && simd_distance(joints[10+i],foot)<0.01)
            if p.reach.x==1 {precondition(simd_distance(joints[4+i],planted)<0.01)}
            joints[12+i]=eyes+head.act(P(sign*30.5*g.head,0,0))
        }
        joints[14]=eyes+head.act(P(0,30,-35)*g.head)
        return joints
    }

    static func checkBuilds(holding:Holding?=nil) {
        let poses=sequence(holding:holding)
        for build in Build.allCases {
            let g=build.proportions
            var last=mannequin(poses[0],build:build)
            var length:Float=0,contact:Float=0,step:Float=0
            for (index,next) in poses.enumerated() {
                let previous=poses[max(0,index-1)]
                for tick in 1...23 {
                    let pose=previous.blend(next,Float(tick)/23)
                    let m=mannequin(pose,build:build)
                    let trunk=(m[0]+m[1]-m[6]-m[7])*0.5
                    length=max(length,abs(simd_length(trunk)-480*g.trunk),
                               abs(simd_distance(m[0],m[1])-320*g.shoulders),
                               abs(simd_distance(m[6],m[7])-174*g.hips),
                               abs(simd_distance(m[12],m[13])-61*g.head))
                    for i in 0...1 {
                        for (j,size) in [(0,280*g.arm),(2,236*g.arm),(6,437*g.leg),(8,377*g.leg)] {
                            length=max(length,abs(simd_distance(m[i+j],m[i+j+2])-size))
                        }
                        contact=max(contact,abs(m[10+i].y+65*g.leg),m[8+i].y+56*g.leg)
                        if pose.reach.x==1 {contact=max(contact,abs(m[4+i].y+48*g.arm))}
                    }
                    for i in m.indices {step=max(step,simd_distance(m[i],last[i]))}
                    last=m
                }
            }
            print("Ground",build.rawValue,"link mm",length,"floor mm",contact,"maximum step mm",step)
            precondition(length<0.01 && contact<0.01 && step<140)
        }
    }

    // Each garment has its own elliptical cross sections in world space.
    // The loose jacket rides up with a reach and its sleeves drape downward.
    // Neither camera participates in constructing these surfaces.
    struct Section {
        let center,u,v:P
        init(_ center:P,_ u:P,_ v:P) {self.center=center;self.u=u;self.v=v}
        static let circle:[V2]=(0..<16).map { i in
            let a=Float(i)*Float.pi/8
            return V2(cos(a),sin(a))
        }
    }
    enum Outfit:String,CaseIterable {
        case baseline,fitted,loose

        func garments(_ m:[P],build:Build = .standard)->[[Section]] {
            guard self != .baseline else {return []}
            let g=build.proportions
            let slack:Float=self == .loose ? 1:0
            let c=(m[0]+m[1])*0.5,h=(m[6]+m[7])*0.5
            let u=simd_normalize(m[1]-m[0]),axis=simd_normalize(h-c)
            let v=simd_normalize(simd_cross(u,axis))
            var layers=[[Section]](),lift=V2.zero
            func tube(_ a:P,_ b:P,_ cuts:[(Float,Float,Float)]) {
                let d=simd_normalize(b-a)
                // Use the body's lateral axis throughout the sagittal sweep.
                let x=simd_normalize(simd_cross(d,abs(simd_dot(d,u))<0.95 ? u:v))
                let y=simd_cross(d,x)
                layers.append(cuts.map { t,radius,sag in
                    let center=a+(b-a)*t+P(0,slack*sag,0)
                    let r=radius*g.girth
                    return Section(center,x*r,y*r)
                })
            }
            for i in 0...1 {
                let s=m[i],e=m[i+2],w=m[i+4],hip=m[i+6],knee=m[i+8],ankle=m[i+10]
                lift[i]=max(0,-simd_dot(simd_normalize(e-s),axis))
                let cuff=0.96-slack*(0.04+0.11*lift[i])
                tube(s,e,[(-0.10,56+slack*13,0),(0.45,52+slack*24,19),(1.08,44+slack*18,9)])
                tube(e,w,[(-0.09,43+slack*18,8),(cuff-0.22,36+slack*24,16),(cuff,30+slack*6,0)])
                tube(hip,knee,[(-0.08,85+slack*15,0),(0.55,72+slack*22,10),(1.02,59+slack*19,6)])
                tube(knee,ankle,[(-0.06,60+slack*18,0),(0.49,51+slack*20,12),(0.95,40+slack*15,0)])
            }
            let liftMean=(lift.x+lift.y)*0.5,tilt=(lift.x-lift.y)*0.5
            let rise=(20+slack*65)*g.trunk
            let hem=h+axis*((12+slack*32)*g.trunk-liftMean*rise)
            let upper=u*g.shoulders,lower=u*g.hips,depth=v*g.girth
            layers.append([
                Section(c-axis*(32*g.trunk),upper*(181+slack*24),depth*(92+slack*16)),
                Section(c+axis*(94*g.trunk),upper*(178+slack*37),depth*(109+slack*31)),
                Section(h-axis*(153*g.trunk),lower*(145+slack*58),depth*(100+slack*43)),
                Section(hem,lower*(168+slack*48)+axis*(tilt*rise),depth*(114+slack*39))])
            return layers
        }
    }
    struct Lens {
        let yaw,range,pitch:Float
        let offset:P
        let outfit:Outfit
        let build:Build
        private let right,down,forward:P
        private let origin:P
        var focal:Float=910
        var principal=V2(640,360)
        static let near:Float=200
        // Millimetres relative to the level camera. Positive x moves right,
        // y lowers the camera, z moves toward the subject. Pitch aims down.
        init(yaw:Float,range:Float,pitch:Float=0,offset:P = .zero,outfit:Outfit = .baseline,
             build:Build = .standard) {
            self.yaw=yaw;self.range=range;self.pitch=pitch
            self.offset=offset;self.outfit=outfit;self.build=build
            let c=cos(yaw),s=sin(yaw),cp=cos(pitch),sp=sin(pitch)
            right=P(c,0,-s)
            down=P(-s*sp,cp,-c*sp)
            forward=P(s*cp,sp,c*cp)
            let d=P(0,830,range)-offset
            origin=P(d.x,d.y*cp-d.z*sp,d.z*cp+d.y*sp)
        }
        func direction(_ v:P)->P {
            P(simd_dot(v,right),simd_dot(v,down),simd_dot(v,forward))
        }
        func local(_ p:P)->P {
            direction(p)+origin
        }
        private func image(_ q:P)->V2 {
            return principal+V2(q.x,q.y)*(focal/q.z)
        }
        func project(_ p:P)->V2 {
            let q=local(p)
            return q.z>=Self.near ? image(q):V2(repeating:.nan)
        }
        // Rasterize the projected body as a union of tapered capsules.
        // Overlapping hands and limbs alter the outline presented to Mirror.
        func silhouette(_ model:[P])->CVPixelBuffer {
            let mask=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
            precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
            defer {CVPixelBufferUnlockBaseAddress(mask,[])}
            let stride=CVPixelBufferGetBytesPerRow(mask)
            let ptr=CVPixelBufferGetBaseAddress(mask)!
            memset(ptr,0,360*stride)
            func disk(_ p:P,_ radius:Float) {
                let q=local(p)
                guard q.z>=Self.near else {return}
                let center=image(q)*0.5
                let r=radius*0.5*focal/q.z
                let y0=max(0,Int(ceil(center.y-r))),y1=min(359,Int(center.y+r))
                guard y0<=y1 else {return}
                for y in y0...y1 {
                    let dy=Float(y)-center.y
                    let d=sqrt(max(0,r*r-dy*dy))
                    let a=max(0,Int(ceil(center.x-d))),b=min(639,Int(center.x+d))
                    if a<=b {memset(ptr+stride*y+a,255,b+1-a)}
                }
            }
            func link(_ a:P,_ b:P,_ ra:Float,_ rb:Float) {
                let n=max(1,Int(ceil(simd_distance(a,b)/min(ra,rb)*2)))
                for i in 0...n {
                    let t=Float(i)/Float(n)
                    disk(a+(b-a)*t,ra+(rb-ra)*t)
                }
            }
            let c=(model[0]+model[1])*0.5,h=(model[6]+model[7])*0.5
            let g=build.proportions,w=g.girth
            let skull=HathaChecks.skull(model,g.head).center
            link(c,skull,55*w,66*g.head)
            disk(skull,103*g.head)
            link(model[0],model[1],58*w,58*w)
            for i in 0...1 {
                link(model[i],model[2+i],52*w,38*w)
                link(model[2+i],model[4+i],40*w,27*g.arm)
                disk(model[4+i],40*g.arm)
                link(model[6+i],model[8+i],82*w,52*g.leg)
                link(model[8+i],model[10+i],56*g.leg,35*w)
                let waist=h+(c-h)*0.32
                link(c+(model[i]-c)*0.41,waist+(model[6+i]-h)*0.41,103*w,95*w)
                link(waist+(model[6+i]-h)*0.41,h+(model[6+i]-h)*0.66,95*w,115*w)
            }
            if outfit != .baseline {
                // Fill each band between sections independently. Clip its
                // edges in camera space before the perspective division.
                var bounds=Array(repeating:V2(640,-1),count:360)
                var first=360,last = -1
                func edge(_ a:P,_ b:P) {
                    guard max(a.z,b.z)>=Self.near else {return}
                    func endpoint(_ q:P,_ r:P)->V2 {
                        let point=q.z>=Self.near ? q:q+(r-q)*((Self.near-q.z)/(r.z-q.z))
                        return image(point)*0.5
                    }
                    let p=endpoint(a,b),q=endpoint(b,a)
                    let low=max(0,Int(ceil(min(p.y,q.y)))),high=min(359,Int(floor(max(p.y,q.y))))
                    guard low<=high else {return}
                    first=min(first,low);last=max(last,high)
                    let dx=q.y==p.y ? 0:(q.x-p.x)/(q.y-p.y)
                    for row in low...high {
                        let x=p.x+dx*(Float(row)-p.y)
                        bounds[row]=V2(min(bounds[row].x,x),max(bounds[row].y,x))
                    }
                }
                for garment in outfit.garments(model,build:build) {
                    var previous=[P]()
                    for section in garment {
                        let ring=Section.circle.map { uv -> P in
                            var p=section.center+section.u*uv.x+section.v*uv.y
                            p.y=min(0,p.y)
                            return local(p)
                        }
                        if !previous.isEmpty {
                            for i in ring.indices {
                                let j=(i+1)%ring.count
                                edge(previous[i],previous[j]);edge(ring[i],ring[j]);edge(previous[i],ring[i])
                            }
                            if first<=last {
                                for row in first...last {
                                    let a=max(0,Int(ceil(bounds[row].x))),b=min(639,Int(floor(bounds[row].y)))
                                    if a<=b {memset(ptr+row*stride+a,255,b+1-a)}
                                    bounds[row]=V2(640,-1)
                                }
                                first=360;last = -1
                            }
                        }
                        previous=ring
                    }
                }
            }
            return mask
        }
        func frame(_ model:[P],_ t:Double,_ pitch:Float,_ gap:Bool)->PoseFrame {
            let xy=model.map(project)
            let frontal=abs(yaw)<Float.pi/4
            var joints=[String:Landmark]()
            for i in names.indices {
                let p=xy[i]
                guard p.x.isFinite,p.y.isFinite,(0..<1280).contains(p.x),(0..<720).contains(p.y) else {continue}
                if gap && frontal && i<12 {continue}
                if gap && !frontal && (i==8 || i==3) {continue}
                joints[names[i]]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.95)
            }
            var face:FaceFit?,head:HeadBox?
            if joints["left_eye"] != nil && joints["right_eye"] != nil && pitch<88 {
                let center=(xy[12]+xy[13])*0.5
                let k=focal*build.proportions.head/local(model[12]).z
                let angle=min(0.8,max(-0.8,max(0,pitch-28)*rad+self.pitch))
                if frontal {
                    face=FaceFit(leftEye:xy[13],rightEye:xy[12],chin:center+V2(0,100*k),
                                 yaw:yaw,pitch:angle)
                }
                head=HeadBox(center:center+V2(0,26*k),size:V2(166*k,189*k),yaw:yaw,pitch:angle)
            }
            return PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:joints,
                             mask:silhouette(model),face:face,head:head)
        }
    }

    // Read back the actual model used for rendering, in the chest frame
    // with axes parallel to the Mac. No best-fit rotation or length fitting.
    static func recover(_ rig:Rig?)->[P?] {
        var result=[P?](repeating:nil,count:12)
        guard let r=rig,r.transforms[0].active else {return result}
        let origin=r.transforms[0].camera(P(0,-77,1315),r.scale)
        for i in 0...1 {
            let s:Float=i==0 ? -1:1
            let points=[Rig.glenohumeral[i],P(s*212,-69,1040),EndAtlas.wrist[i],
                        P(s*87,-80,811),P(s*73,-82,374),EndAtlas.ankle[i]]
            for (j,id) in [28+i,10+i,12+i,130,16+i,18+i].enumerated() {
                let bone=r.transforms[id]
                guard bone.active else {continue}
                let p=(bone.camera(points[j],r.scale)-origin)/r.scale
                precondition(p.x.isFinite && p.y.isFinite && p.z.isFinite)
                result[2*j+i]=p
            }
        }
        return result
    }

}

import Foundation
import simd

/// Shared by the keyboard, inspector and renderer. The sequence also determines
/// the keyboard shortcuts printed in VoiceOver descriptions.
enum Plate: String, CaseIterable, Identifiable {
    case torso = "Torso", heart = "Heart", breath = "Breath", viscera = "Viscera"
    case back = "Back", bones = "Bones", whole = "Whole"
    case head = "Head", muscle = "Muscle", radiant = "Radiance"
    case pelvis = "Pelvis"
    var id: Self { self }
    var detailed: String {
        switch self {
        case .torso: "Chest and abdomen"
        case .heart: "Cardiac chambers and great vessels"
        case .breath: "Pulmonary branches and diaphragm"
        case .viscera: "Stomach, kidneys and liver"
        case .back: "Spine, shoulder blades, backs of the arms, nape and scalp"
        case .bones: "Articulated skeleton"
        case .whole: "Skeleton, muscles and organs"
        case .head: "Head, jaw and upper neck • tracking close-up"
        case .muscle: "Musculature and its skeletal attachments"
        case .radiant: "The luminous heart • translucent whole body"
        case .pelvis: "Pelvic ring, hip muscles, pelvic floor and bladder"
        }
    }
    var showsLimbs: Bool {self == .whole || self == .bones || self == .muscle || self == .radiant || self == .pelvis}
}

enum PelvicLayer:String, CaseIterable {
    case whole = "Whole", bones = "Bones", muscle = "Muscle", floor = "Floor", bladder = "Bladder"

    var center:Float {
        switch self {
        case .floor: 796
        case .bladder: 810
        default: 841
        }
    }
    var height:Float {
        switch self {
        case .floor: 192
        case .bladder: 176
        default: 404
        }
    }
}

typealias V2 = SIMD2<Float>
typealias V4 = SIMD4<Float>
extension CGPoint {
    var v: V2 { V2(Float(x),Float(y)) }
}
func unit(_ p: V2) -> V2 { p / max(0.0001, simd_length(p)) }
func perpendicular(_ p: V2) -> V2 { V2(-p.y, p.x) }
func clipped<T: Comparable>(_ v:T,_ a:T,_ b:T) -> T { min(b,max(a,v)) }

/// Values are fractions of shoulder span, not screen space. A correction moves
/// with the subject, and does not change sides when the display is reflected.
struct Trim: Equatable {
    var x=0.0, y=0.0, width=1.0, height=1.0
}
struct Projection {
    var origin, right, down: V2
    func at(_ x:Float,_ z:Float) -> V2 { origin + right*x + down*(1315-z) }
    func applying(_ trim: Trim) -> Projection {
        Projection(origin: origin + right * Float(320*trim.x) + down * Float(320*trim.y),
                   right:right * Float(trim.width),down:down * Float(trim.height))
    }
}
// Orthographic camera basis per rigid segment. Both projected coordinates
// and depth depend on all three anatomical axes, including through a turn.
// The renderer uses the inverse transpose of this basis for surface normals.
struct Bone {
    var baseX=V4.zero, zDepth=V4.zero, ink=V4.zero, side=V4.zero
    var depth=V4(0,-1,0,-77)
    init() {}
    init(_ o:V2,_ dx:V2,_ dz:V2,_ dy:V2 = .zero,_ z:V4=V4(0,-1,0,-77)) {
        baseX=V4(o.x,o.y,dx.x,dx.y)
        zDepth=V4(dz.x,dz.y,0,1)
        side=V4(dy.x,dy.y,0,0)
        depth=z
    }
    var active:Bool {zDepth.w>0}
    func point(_ x:Float,_ z:Float,y:Float = -77)->V2 {
        V2(baseX.x,baseX.y)+x*V2(baseX.z,baseX.w)+z*V2(zDepth.x,zDepth.y)+y*V2(side.x,side.y)
    }
    // Rotate the mandible around the line between the condyles, then project
    // it with the same head pose as the cranium. The teeth share the hinge.
    func hinged(_ angle:Float)->Bone {
        let y:Float = -95.2, z:Float = 1500.62
        let c=cos(angle),s=sin(angle)
        let oy=y*(1-c)+z*s, oz=z*(1-c)-y*s
        let dy=V2(side.x,side.y), dz=V2(zDepth.x,zDepth.y)
        let base=V2(baseX.x,baseX.y)+dy*oy+dz*oz
        let tz=V4(depth.x,depth.y*c+depth.z*s,depth.z*c-depth.y*s,depth.w+oy*depth.y+oz*depth.z)
        return Bone(base,V2(baseX.z,baseX.w),dz*c-dy*s,dy*c+dz*s,tz)
    }
    // Rotate and translate in the tangent plane around an anatomical pivot.
    func pivoted(_ anchor:V2,_ angle:Float,_ shift:V2 = .zero,_ factor:Float=1)->Bone {
        let c=cos(angle)*factor,s=sin(angle)*factor
        func rot(_ d:V2)->V2 {V2(d.x*c-d.y*s,d.x*s+d.y*c)}
        let base=anchor+shift+rot(V2(baseX.x,baseX.y)-anchor)
        return Bone(base,rot(V2(baseX.z,baseX.w)),rot(V2(zDepth.x,zDepth.y)),rot(V2(side.x,side.y)),depth)
    }
    static func trunk(_ p:Projection,yaw:Float)->Bone {
        let c=cos(yaw),s=sin(yaw)
        let dy = -s*p.right
        return Bone(p.at(0,0)+dy*77,p.right*c,-p.down,dy,V4(-s,-c,0,-77*c))
    }
}

func bone(from a:V2,to b:V2,start:V2,end:V2,thickness:Float,near:Float=0) -> Bone {
    let ref=b-a, real=end-start
    let l=simd_length(ref)
    guard l>1,simd_length(real)>max(3,0.075*l*thickness),
          simd_length(real)<l*thickness*2.05 else {return Bone()}
    let radial=unit(ref),tangent=perpendicular(radial)
    let along=real/l,across = -perpendicular(unit(real))*thickness
    let dx=along*radial.x+across*tangent.x,dz=along*radial.y+across*tangent.y
    return Bone(start-a.x*dx-a.y*dz,dx,dz,.zero,V4(0,-1,0,near-77))
}

/// Independent, scale-free evidence for close crops. A rectangle around
/// visible facial features can stop at the top of a mask. Never use that
/// rectangle alone to set the height of the skull.
struct HeadEnvelope {
    let center,chin:V2
    let breadth:Float
    let crown:V2
    let axis:V2
    let incomplete:Bool

    // An upright hand merging with the hairline can supply a very
    // consistent but false outer edge across every brow sample.
    static func coveredTemple(_ ends:ExtremityPose,center:V2,across:V2)->Bool {
        let half=across*0.5
        let r2=simd_length_squared(across)*0.25*0.25
        return ends.hands.contains { hand in
            hand?.points.contains { point in
                guard let point else {return false}
                let offset=point-center
                return min(simd_length_squared(offset-half),simd_length_squared(offset+half)) < r2
            } ?? false
        }
    }

    /// At the top of the image Vision can fit an entire small face into
    /// the visible patch. Its eyes and chin then agree with one another but
    /// disagree with both the torso and the width of the head in the matte.
    static func cropped(_ m:PoseMap,_ p:Projection,_ mask:Silhouette?,_ shape:ScanShape?,
                        yaw:Float)->HeadEnvelope? {
        let span=simd_length(p.right)*320
        let angle=m.face?.yaw ?? m.head?.yaw ?? yaw
        guard span>45,abs(angle)<0.65 else {return nil}
        let u=unit(p.right),v=perpendicular(u)
        let eye:V2
        if let f=m.face {eye=(f.leftEye+f.rightEye)*0.5}
        else if let l=m.joint("left_eye"),let r=m.joint("right_eye") {eye=(l+r)*0.5}
        else if let box=m.head {eye=box.center-v*(0.155*box.size.y)}
        else {return nil}
        let height=simd_dot(p.origin-eye,v)/span
        guard (0.38...1.02).contains(height),
              eye.y<span*0.34 || min(eye.x,m.frameSize.x-eye.x)<span*0.25 else {return nil}
        let smallBox=m.head.map{$0.size.y<0.37*span} ?? false
        let compressed=m.face.map { f in
            simd_distance(f.leftEye,f.rightEye)<0.147*span*cos(angle) &&
                simd_distance(eye,f.chin)<0.238*span
        } ?? smallBox
        guard compressed else {return nil}

        // Cross-sections below the brow can still have two visible edges
        // even when no ray through the crown ever leaves the foreground.
        var cuts=[Float]()
        if let mask {
            for level:Float in [-0.06,-0.03,0,0.035,0.07,0.105] {
                let seed=eye+v*(level*span)
                guard let a=mask.edge(from:seed,along:-u*span,limit:0.52),
                      let b=mask.edge(from:seed,along:u*span,limit:0.52),
                      abs(a-b)<0.31,(0.39...0.76).contains(a+b) else {continue}
                cuts.append(a+b)
            }
        }
        let prior=clipped(shape?.headWidth ?? 0.535,0.43,0.64)
        var width=prior
        if cuts.count>=3 {
            let measured=cuts.sorted()[cuts.count/2]
            width=prior+clipped(measured-prior,-0.105,0.105)*0.84
        } else if !smallBox && shape?.headWidth==nil {return nil}
        let breadth=width*span
        let chin=eye+v*(0.565*breadth)
        return HeadEnvelope(center:eye,chin:chin,breadth:breadth,
                            crown:eye-v*(0.745*breadth),axis:u,incomplete:true)
    }

    static func measure(_ f:PoseFrame,fit:TrackingFit)->HeadEnvelope? {
        let size=V2(Float(f.width),Float(f.height))
        let p=PoseMap(frameSize:size,joints:fit.joints)
        guard let l=p.joint("left_eye",0.25),let r=p.joint("right_eye",0.25),
              abs(fit.head?.yaw ?? fit.yaw)<0.56 else {return nil}
        let mid=(l+r)*0.5,delta=l-r
        let gap=simd_length(delta),span=simd_length(fit.projection.right)*320
        guard gap>0.115*span,gap<0.32*span,delta.x>gap*0.78 else {return nil}
        let axis=unit(delta),normal=perpendicular(axis)
        return Silhouette.read(f.mask,size:size) { mask -> HeadEnvelope? in
            guard let m=mask else {return nil}
            func cross(_ q:V2)->(w:Float,c:V2)? {
                guard let a=m.edge(from:q,along:-axis*gap,limit:2.32),
                      let b=m.edge(from:q,along:axis*gap,limit:2.32) else {return nil}
                return ((a+b)*gap,q+(b-a)*0.5*gap*axis)
            }
            let widths:[Float]=[-0.40,-0.22,0,0.20,0.37].compactMap {cross(mid+normal*(gap*$0))?.w}.sorted()
            guard widths.count>=3 else {return nil}
            // A wider matte alone must not demote a good face to a partial
            // detection. Eye spacing follows a real approach in either mode.
            let orbitalWidth=gap*(174/60.84)/cos(fit.head?.yaw ?? fit.yaw)
            var width=widths[widths.count/2]
            if width>orbitalWidth,coveredTemple(f.extremities,center:mid,across:axis*orbitalWidth) {
                width=orbitalWidth
            }
            guard width>gap*2.08,width<gap*3.40,width>span*0.32,width<span*0.79 else {return nil}
            let tops=[Float]([-0.13,0,0.13]).compactMap {offset -> Float? in
                m.edge(from:mid+axis*(width*offset),along:-normal*width,limit:1.05)
            }.sorted()
            guard tops.count>=2 else {return nil}
            let above=tops[tops.count/2]*width
            var waist:Float=width,neck:V2?
            for i in 0...25 {
                let q=mid+normal*(width*(0.49+Float(i)*0.016))
                guard let row=cross(q) else {continue}
                if row.w < waist {waist=row.w;neck=row.c}
            }
            guard let narrow=neck,waist<width*0.87,waist>width*0.37 else {return nil}
            let edge=mid-normal*above
            let h=simd_dot(narrow-edge,normal)
            guard h>width*1.10,h<width*1.83 else {return nil}
            let approximate=fit.head.map{$0.size.y < 0.83*width} ?? true
            let line=clipped(h*0.511-above,-width*0.085,width*0.105)
            // Losing the dense face alone does not invalidate the body eyes.
            // While both still agree with the outline, keep the same optical
            // scale instead of measuring jaw height from a hand or a collar.
            let reliableEyes=fit.face == nil && p.joint("left_eye",0.55) != nil &&
                p.joint("right_eye",0.55) != nil && abs(orbitalWidth-width)<0.16*orbitalWidth &&
                (0.43...0.75).contains(orbitalWidth/span) && abs(line)<0.08*width
            let incomplete = !reliableEyes && (fit.face == nil || approximate)
            let center=mid+normal*(line*0.89)
            let eyesToChin=clipped(simd_dot(narrow-center,normal)-0.024*width,width*0.55,width*0.715)
            let jaw=center+normal*eyesToChin+axis*clipped(simd_dot(narrow-center,axis),-0.08*width,0.08*width)
            return HeadEnvelope(center:center,chin:jaw,breadth:width,crown:edge,axis:axis,incomplete:incomplete)
        }
    }
}

struct PoseMap {
    let frameSize: V2
    var joints: [String:Landmark]
    var face:FaceFit?
    var head:HeadBox?
    var envelope:HeadEnvelope?
    var extremities=ExtremityPose()
    var trunk:Trunk?
    func joint(_ name:String, _ minConfidence:Double=0.25)->V2? {
        guard let j=joints[name],j.confidence>=minConfidence,
              (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
        return V2(Float(j.x),Float(j.y))*frameSize
    }
}

struct Rig {
    var limbGaps = [Float](repeating: 0, count: 12)
    // Parent-local limb rotations, separate from drawable transforms.
    typealias LinkLimit = (rotation:simd_quatf, age:Float)
    var hiddenLinks = [Int:LinkLimit]()
    var handAge = V2(repeating: .infinity)
    static let count=175
    var transforms=Array(repeating:Bone(),count:Rig.count)
    var bands=[V4](repeating:V4(1,1,0,0),count:33)
    var limbs=[V4](repeating:V4(1,0,0,1),count:12)
    var guides=[V2]()
    var arms=[V4](repeating:V4(-9000,-9000,-9000,-9000),count:2)
    // Elbow, wrist and remaining palm magnification, local to this lens.
    // The fourth channel marks a resolved hand. Never part of the scan.
    var reach=[V4](repeating:V4(1,1,1,0),count:2)
    // Principal pixel, chest camera depth in pixels, inverse focal length.
    // Keep all bone transforms affine. Only apply this lens at display time.
    var perspective:V4 = .zero
    // Chest row and vertical/horizontal focal ratio in the delivered frame.
    var verticalLens=V2(0,1)
    func lensGain(_ depth:Float)->Float {
        1/max(0.45,1+(depth-perspective.z)*perspective.w)
    }
    func projected(_ camera:CameraPoint)->V2 {
        var p=V2(camera.x,camera.y)
        guard perspective.w>0 else {return p}
        p.y+=(verticalLens.y-1)*(p.y-verticalLens.x)
        let principal=V2(perspective.x,perspective.y)
        return principal+(p-principal)*lensGain(camera.z)
    }
    func pixel(_ bone:Bone,_ x:Float,_ z:Float,y:Float = -77)->V2 {
        guard perspective.w>0 else {return bone.point(x,z,y:y)}
        return projected(bone.camera(CameraPoint(x,y,z),scale))
    }
    let scale:Float
    init(scale:Float) {self.scale=scale}
    init(_ p:Projection,map:PoseMap?,trim:Trim,plate:Plate,idle:Bool=false,yaw:Float=0,headSize:Float=1, shape:ScanShape?=nil,mask:Silhouette?=nil,scapula:Float=0,pairedHead:PairedHead?=nil,monocular:Bool=true) {
        if let bands=shape?.bands,bands.count==33 {self.bands=bands}
        if let limbs=shape?.limbs,limbs.count==12 {self.limbs=limbs}
        let q=p.applying(trim)
        scale=simd_length(q.right)
        let state:Trunk?
        if let measured=map?.trunk {state=measured}
        else if let m=map {
            var initial=Motion()
            state=initial.update(m,p,yaw:yaw,time:0,mask:mask,shape:shape,spatial:nil,raw:m.joints)
        } else {state=nil}
        let heading=state?.chestYaw ?? yaw
        let shoulderFrame=Bone.trunk(q,yaw:heading)
        // A bend changes the shoulder-to-pelvis chord, not the ribcage or
        // its contents. Convert the scan's rest length at this camera's
        // current scale before applying independent width and height trims.
        let restLength=shape?.torsoLength.map{$0*320*simd_length(p.right)}
        let torso=state.map{Self.thorax(q,$0,trim,restLength:restLength)} ?? shoulderFrame
        let u=unit(q.right),v=unit(q.down)
        for k in [0,2,3,4,5,6,7,8,9,22,23,24,26,27,28,29] {transforms[k]=torso}
        guides=[shoulderFrame.point(-160,1315),shoulderFrame.point(160,1315),q.at(0,1315),q.at(0,812)]
        for i in 106...130 {transforms[i]=torso}
        if idle {
            for i in 0...130 {transforms[i]=torso}
        } else if var m=map,let state {
            // Both the initial attachment and the dense refinement must see
            // the same evidence, before the cervical chain is fitted.
            if m.envelope?.incomplete != true,
               let crop=HeadEnvelope.cropped(m,p,mask,shape,yaw:heading) {m.envelope=crop}
            if let pairedHead { m.face?.gape=pairedHead.gape }
            attachHead(m,q,u,v,heading,headSize,shape,mask)
            refineHead(m,q,headSize,mask,shape,fixedJaw:pairedHead != nil)
            boundHeadScale(m,p,headSize,mask,shape)
            if let pairedHead {
                transforms[1]=pairedHead.orient(transforms[1],scale:scale,map:m)
            }
            articulate(m,q,torso,state,trim,mask:mask)
            // Even a profile with no face fit gets the same condylar
            // advance, drop and rotation on its final, depth-aligned skull.
            if let pairedHead,transforms[1].active {
                transforms[25]=JawTravel.opening(pairedHead.gape).applied(to:transforms[1])
            }
            for i in 0...1 {attachSide(m,torso,shoulderFrame,state,i,scapula)}
            if plate.showsLimbs || plate == .back {
                if monocular {
                    for i in 0...1 {bridgeReach(m,i,state.arm[i])}
                }
                attachExtremities(m,yaw:heading,armsOnly:plate == .back)
            }
        }
        finishSurfaces(plate)
    }
    mutating func finishSurfaces(_ plate:Plate) {
        // Rigid parents for each soft-tissue region. At multi-joint insertions
        // the vertex shader blends the parents, keeping tendons connected.
        let parents=[25,25,109,109,10,11,28,29,0,0,125,125,10,11,12,13,14,15,130,130,16,17,18,19,20,21,0,0,130,
                     125,0,130,0,0,25,1,1,1,1,1,1]
        for (i,parent) in parents.enumerated() {transforms[131+i]=transforms[parent]}
        // Both occipitofrontal bellies and the galea share the fitted skull
        // pose, including the per-frame cranial height correction.
        for i in 172...174 {transforms[i]=transforms[1]}
        materials(plate)
    }
    private mutating func attachHead(_ m:PoseMap,_ q:Projection,_ u:V2,_ v:V2,_ trunkAngle:Float,_ headSize:Float,_ shape:ScanShape?,_ mask:Silhouette?) {
        let eyes:V2,axis:V2,k:Float,angle:Float,pitch:Float
        var chin:V2?
        let gap=clipped(m.envelope?.incomplete == true ? 0:m.face?.gape ?? 0,0,45)
        // Fit the opening of the incisal edges 84 mm in front of the hinge.
        var hinge=gap/84
        for _ in 0..<3 {
            hinge -= (84*sin(hinge)-48*(1-cos(hinge))-gap)/max(32,84*cos(hinge)-48*sin(hinge))
            hinge=clipped(hinge,0,0.60)
        }
        let chinDrop=70.8*sin(hinge)-78.62*(1-cos(hinge))
        if let band=m.envelope, band.incomplete {
            eyes=band.center
            let corrected=unit(band.axis*0.45+u*0.55)
            axis=corrected
            angle=clipped(m.head?.yaw ?? 0,-0.55,0.55)
            pitch=clipped((m.head?.pitch ?? 0)*0.11,-0.06,0.06)
            let w=band.breadth*0.91/151
            let h=simd_distance(band.chin,band.crown)*0.90/214
            k=clipped(w*0.65+h*0.35,0.75*scale,1.55*scale)
            chin=band.chin
        } else if let f=m.face, (m.head?.size.y ?? 1000)>scale*109 || abs(f.yaw)>0.60 {
            let delta=f.leftEye-f.rightEye
            axis=unit(delta)
            eyes=(f.leftEye+f.rightEye)*0.5
            angle=clipped(f.yaw,-1.39,1.39)
            pitch=clipped(f.pitch,-0.62,0.62)
            let eyeScale=simd_length(delta)/(60.84*max(0.32,cos(angle)))
            let chinScale=simd_dot(f.chin-eyes,perpendicular(axis))/(96+chinDrop)
            k=clipped(0.80*eyeScale+0.20*chinScale,0.64*scale,1.60*scale)
            chin=f.chin
        } else if let box=m.head {
            // An occluded face can yield a rectangle around only the visible
            // eyes. Fuse body landmarks and the scale prior in that case.
            angle=clipped(box.yaw,-1.50,1.50)
            pitch=clipped(box.pitch,-0.32,0.32)
            if let l=m.joint("left_eye"),let r=m.joint("right_eye"),
               abs(angle)<0.72,simd_distance(l,r)>scale*35 {
                let span=simd_distance(l,r)/(60.84*cos(angle))
                axis=unit(l-r)
                eyes=(l+r)*0.5
                // When the outline independently confirmed the body eyes,
                // the box expiring must not change their scale a second time.
                k=clipped(m.envelope == nil ? span*0.84+scale*0.16:span,0.85*scale,1.40*scale)
            } else {
                axis=u
                k=clipped(box.size.y/153,0.81*scale,1.45*scale)
                eyes=box.center-v*box.size.y*0.155+u*(sin(angle)*box.size.x*0.095)
            }
        } else if let l=m.joint("left_eye"),let r=m.joint("right_eye"),simd_dot(l-r,u)>scale*36 {
            axis=unit(l-r)
            eyes=(l+r)*0.5
            angle=trunkAngle
            pitch=0
            let limit:Float=m.envelope == nil ? 1.24:1.40
            k=clipped(simd_distance(l,r)/(60.84*max(0.45,cos(angle))),0.72*scale,limit*scale)
        } else {
            // No landmark fit on this frame. Keep a restrained skull on the
            // cervical axis if a head is visible in the segmentation.
            axis=u; angle=trunkAngle; pitch=0; k=scale
            eyes=transforms[0].point(0,1518,y:-161)
        }
        guard simd_distance(eyes,q.origin)<scale*435 else {return}
        let normal=perpendicular(axis)
        let c=cos(angle),s=sin(angle),a=cos(pitch),b=sin(pitch)
        let dx=axis*(k*c)
        let dy = -(axis*(s*a)+normal*b)*k
        var dz=(axis*(s*b)-normal*a)*k
        // Fit the orbital centres and chin separately. Preserve measured
        // jaw height even when the head is nearer the camera than the chest.
        if let chin {
            let measured=(eyes-chin-dy*4.84)/(96+chinDrop)
            let length=clipped(-simd_dot(measured,normal),k*0.73,k*1.29)
            let lean=clipped(simd_dot(measured,axis),-0.32*k,0.32*k)
            dz=axis*lean-normal*length
        }
        let base=eyes+0.66*dx+161.16*dy-1517.74*dz
        let depth=V4(-s,-a*c,b*c,-77*a*c-1518*b*c)
        var skull=Bone(base,dx,dz,dy,depth).pivoted(eyes,0,.zero,headSize)
        if let band=m.envelope,band.incomplete {
            let aboveEye=simd_dot(eyes-band.crown,normal)-band.breadth*0.077
            let projected = -simd_dot(dz,normal)*118
            let posterior = -simd_dot(dy,normal)*93
            skull.side.z=clipped((aboveEye-posterior)/max(1,projected),0.76,1.07)
        }
        if let face=m.face,m.envelope?.incomplete != true {
            skull=profileHead(m,face,u,perpendicular(u),k,skull,headSize)
        }
        if m.envelope?.incomplete != true {
            skull=skull.sized(to:shape,scale:scale)
            skull.containCrown(mask)
        }
        transforms[1]=skull
        transforms[25]=skull.hinged(hinge)
        let occiput=skull.point(0,1473,y:-64)
        transforms[24]=bone(from:V2(0,1347),to:V2(0,1473),
                            start:transforms[0].point(0,1347,y:-58),end:occiput,thickness:scale)
    }
}

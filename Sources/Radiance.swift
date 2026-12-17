import Foundation
import simd

/// The glass follows the projected calvarium. The light stays vertical.
struct CrownLens {
    static let focusZ:Float=1556
    static let halfAngle:Float=80 * .pi/180
    static let summit=CameraPoint(-0.65,-79,1638)
    static func height(_ z:Float,_ skull:Bone)->Float {
        skull.side.z>0 ? 1518+(z-1518)*skull.side.z:z
    }
    var center=V2.zero
    var vault=V2.zero
    var radius:Float=0
    var visibility:Float=0

    init(_ rig:Rig?,_ framing:Framing,_ light:Illumination) {
        guard let rig,light.lens>0,light.surround<0.5 else {return}
        let skull=rig.transforms[1]
        guard skull.active else {return}
        // Same above-eye height adjustment and projection as the cranial mesh.
        func at(_ x:Float,_ y:Float,_ z:Float)->V2 {
            return framing.offset+framing.k*rig.pixel(skull,x,Self.height(z,skull),y:y)
        }
        let z=Self.focusZ
        center=at(-0.65,-79,z)
        vault=at(Self.summit.x,Self.summit.y,Self.summit.z)-center
        let height=simd_length(vault)
        guard height>1 else {return}
        let across=V2(-vault.y,vault.x)/height
        // Support radius of the 154 × 196 mm oval at the temples. Include
        // both axes so the cap also fits a head seen edge-on by the phone.
        let width=(at(76.35,-79,z)-at(-77.65,-79,z))*0.5
        let depth=(at(-0.65,19,z)-at(-0.65,-177,z))*0.5
        radius=hypot(simd_dot(width,across),simd_dot(depth,across))
        guard radius>1 else {return}
        // Avoid a spinning fan when looking straight down the optical axis.
        visibility=simd_smoothstep(0.12,0.42,height/radius)
            * simd_smoothstep(0,0.13,light.lens)
            * (1-simd_smoothstep(0.06,0.5,light.surround))
    }

    // Intersection of an ascending ray with the upper edge of the rotated
    // oval. Keep the shaft straight even when it misses the glass entirely.
    func impact(_ lamp:V4,_ settled:Float)->V4 {
        // Z also drives the column and return light on either side of Dome.
        let response=simd_smoothstep(0.06,0.85,settled)
        let h=simd_length(vault)
        guard visibility>0,h>1,radius>1 else {return V4(0,0,response,0)}
        let right=V2(-vault.y,vault.x)*(radius/h)
        let x=(lamp.x-center.x)/hypot(vault.x,right.x)
        let t=asin(clipped(x,-1,1))-atan2(vault.x,right.x)
        let y=center.y+vault.y*cos(t)+right.y*sin(t)
        let contact=(1-simd_smoothstep(0.55,0.96,abs(x)))*simd_smoothstep(0,0.55,cos(t))
        return V4(lamp.x,y,response,contact)
    }
}

/// One sample in the solve's right/down/away frame, before camera
/// projection. Head and heart can line up in one image yet miss in depth.
struct PillarPose {
    let route, head, chest:CameraPoint
    let quality:Float
    init?(_ rig:Rig,_ light:Illumination) {
        let h=rig.transforms[1],b=rig.transforms[2],k=rig.scale
        guard h.active,b.active,k>0 else {return nil}
        var tip=CrownLens.summit
        tip.z=CrownLens.height(tip.z,h)
        let path=h.camera(tip,k)-b.camera(light.origin(rig.bands),k)
        guard (200...700).contains(simd_length(path)/k) else {return nil}
        route=simd_normalize(path)
        head=simd_normalize(CameraPoint(h.dz.x,h.dz.y,-h.depth.z*k))
        chest=simd_normalize(CameraPoint(b.dz.x,b.dz.y,-b.depth.z*k))
        // Camera vertical is shared by the two yaw-related views. These
        // tolerances control an effect, not a classification of posture.
        let up=CameraPoint(0,-1,0)
        let miss=simd_distance(route,up)
        let tilt=max(simd_distance(head,up),simd_distance(chest,up))
        guard miss.isFinite,tilt.isFinite else {return nil}
        quality=(1-simd_smoothstep(0.072,0.20,miss))*(1-simd_smoothstep(0.16,0.41,tilt))
    }
}

/// Responses never advance a cue. Only fresh observations can brighten the
/// effect. Compare to a moving reference so small breathing motions are free.
struct PillarResponse {
    private(set) var value:Float=0
    private var last:Double?
    private var reference:(route:CameraPoint,head:CameraPoint,chest:CameraPoint)?
    mutating func update(_ pose:PillarPose?,stamp:Double,now:Double,dt:Double) {
        var target:Float=0
        var duration=Float(min(0.15,max(0,dt)))
        if let pose,(-0.025...0.25).contains(now-stamp) {
            let gap=stamp-(last ?? -.infinity)
            guard gap>0 else {return}
            last=stamp
            if let r=reference,gap<0.25 {
                duration=min(0.15,Float(gap))
                let drift=max(simd_distance(pose.route,r.route),simd_distance(pose.head,r.head),
                              simd_distance(pose.chest,r.chest))
                target=pose.quality*(1-simd_smoothstep(0.035,0.115,drift))
                let a=1-exp(-duration/0.32)
                reference=(r.route+(pose.route-r.route)*a,r.head+(pose.head-r.head)*a,
                           r.chest+(pose.chest-r.chest)*a)
            } else {
                reference=(pose.route,pose.head,pose.chest)
            }
        } else if now-(last ?? -.infinity)>0.25 {
            reference=nil
        }
        let tau:Float=target>value ? 0.60:0.34
        value+=(target-value)*(1-exp(-duration/tau))
    }
}

/// Physical directions live in the atlas. Only the completed image is mirrored.
struct Illumination {
    var depth:Float=0.82
    var pitch:Float=0
    var yaw:Float=0
    var focus:Float=0
    var opposite:Float=0
    var lens:Float=0
    var surround:Float=0
    var region:Region = .none
    var accent:Float=0
    var strength:Float=1
    var guided=false
    var cameraTech=false
    var alignment:Float=1
    var sheet:LightSheet?
    var band=false
    var pulse:Float=0
    var usesPillar:Bool {cameraTech && (opposite>0 || surround>0)}
    init(_ aim:Bearing = .all,depth:Float=0.82,yaw:Float=0,pitch:Float=0) {
        self.depth=depth
        self.pitch=aim == .free ? pitch:aim.angle
        self.yaw=aim == .free ? yaw:0
        focus=aim == .all ? 0:1
        opposite=aim == .axial ? 1:0
    }

    // Camera Tech: the near-midline left atrial cavity crosses −94.06 to
    // −74.88 mm at Z 1224. Stay inside that interval throughout the dial.
    // Free lighting and the recitation retain their ventricular source.
    func origin(_ bands:[V4])->SIMD3<Float> {
        let d=clipped(depth,0,1)
        var p=cameraTech ? CameraPoint(-0.65,-91.2+d*10,1224):CameraPoint(23,-124+d*23,1224)
        guard bands.count==33 else {return p}
        let t=(1420-p.z)*0.04
        let i=Int(t)
        let sample=bands[i]+(bands[i+1]-bands[i])*(t-Float(i))
        let h=clipped((p.z-1190)/130,0,1)
        let w=1-0.79*h*h*(3-2*h)
        p.x *= 1+(sample.x-1)*w
        p.y = -79+(p.y+79)*(1+(sample.y-1)*w)
        return p
    }

    func position(_ rig:Rig,_ framing:Framing)->V4 {
        let p=origin(rig.bands),heart=rig.transforms[2]
        let xy=framing.offset+framing.k*rig.pixel(heart,p.x,p.z,y:p.y)
        return V4(xy.x,xy.y,simd_dot(heart.depth,V4(p,1)),0)
    }

    func direction(_ rig:Rig)->V4 {
        if cameraTech && opposite>0 {return V4(0,sin(pitch)<0 ? 1:-1,0,focus)}
        let heart=rig.transforms[2], k=max(0.001,rig.scale)
        let local=SIMD3<Float>(-sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch))
        let xy=(heart.dx*local.x+heart.dy*local.y+heart.dz*local.z)/k
        let vector=SIMD3<Float>(xy.x,xy.y,simd_dot(heart.depth,V4(local,0)))
        let d=vector/max(0.0001,simd_length(vector))
        return V4(d,focus)
    }
}

extension Cue.Stage {
    var isSlice: Bool {
        switch self {
        case .down,.up,.posterior,.anterior,.rightward,.leftward,.turn,.volume:return true
        default:return false
        }
    }
}

/// Plane in millimetres about the middle of the thorax. +X is anatomical
/// left, +Y posterior, +Z superior. A moving hand cuts the plane at its
/// posed position, even if the bind mesh has it hanging at the thigh.
struct LightSheet {
    let normal:CameraPoint
    let offset:Float
    var halfWidth:Float=14
    init(_ stage:Cue.Stage,_ fraction:Float) {
        let t=clipped(fraction,0,1)
        switch stage {
        case .down,.up:
            normal=CameraPoint(0,0,1)
            offset=410-1708*(stage == .down ? t:1-t)
        case .posterior,.anterior:
            normal=CameraPoint(0,1,0)
            offset=298*(stage == .posterior ? t:1-t)-169
        case .rightward,.leftward:
            normal=CameraPoint(1,0,0)
            offset=272-544*(stage == .rightward ? t:1-t)
        case .turn:
            let angle=t * .pi
            normal=CameraPoint(cos(angle),sin(angle),0)
            offset=0
        case .volume:
            normal=CameraPoint(-1,0,0)
            offset=0
            halfWidth += 920*t*t
        default:preconditionFailure("No sheet in this cue")
        }
    }

    func equation(in rig:Rig)->V4 {
        let chest=rig.transforms[2],k=rig.scale
        guard chest.active,k>0 else {return .zero}
        let center=chest.camera(CameraPoint(0,-79,1224),k)
        let axis=chest.orientation(k).act(normal)
        // Dot with camera-space vertices (source pixels) before either lens.
        let n=axis/(k*halfWidth)
        return V4(n,-simd_dot(center,n)-offset/halfWidth)
    }
}

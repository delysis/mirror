import Foundation
import simd

/// Profile through the centre of the projected calvarium. The light opens
/// about the skull's superior axis, independently of the chest and the crop.
struct CrownLens {
    static let focusZ:Float=1556
    static let halfAngle:Float=80 * .pi/180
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
            let h=skull.side.z>0 ? 1518+(z-1518)*skull.side.z:z
            return framing.offset+framing.k*rig.pixel(skull,x,h,y:y)
        }
        let z=Self.focusZ
        center=at(-0.65,-79,z)
        vault=at(-0.65,-79,1638)-center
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
    var reserveDomeSpace=false
    init(_ aim:Bearing = .all,depth:Float=0.82,yaw:Float=0,pitch:Float=0) {
        self.depth=depth
        self.pitch=aim == .free ? pitch:aim.angle
        self.yaw=aim == .free ? yaw:0
        focus=aim == .all ? 0:1
        opposite=aim == .axial ? 1:0
    }

    // At X 23, Z 1224, a posterior ray intersects the atlas heart at
    // -173.2 and -72.6 mm. Keep the source inside the inner interval
    // [-126.9, -99.1]. Match the shader's 25 mm scan bands exactly.
    func origin(_ bands:[V4])->SIMD3<Float> {
        var p=SIMD3<Float>(23,-124+clipped(depth,0,1)*23,1224)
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
        let heart=rig.transforms[2], k=max(0.001,rig.scale)
        let local=SIMD3<Float>(-sin(yaw)*cos(pitch),-cos(yaw)*cos(pitch),sin(pitch))
        let xy=(heart.dx*local.x+heart.dy*local.y+heart.dz*local.z)/k
        let vector=SIMD3<Float>(xy.x,xy.y,simd_dot(heart.depth,V4(local,0)))
        let d=vector/max(0.0001,simd_length(vector))
        return V4(d,focus)
    }
}

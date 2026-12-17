import Foundation
import simd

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

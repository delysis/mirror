import Foundation
import simd

/// Each joint moves a separate surface. The curve through the trunk and head
/// is a kinematic prior, not a per-vertebra camera measurement.
extension Bone {
    var dx:V2 { V2(baseX.z,baseX.w) }
    var dy:V2 { V2(side.x,side.y) }
    var dz:V2 { V2(zDepth.x,zDepth.y) }
    func translated(_ delta:V2)->Bone {
        var m=self
        m.baseX.x += delta.x; m.baseX.y += delta.y
        return m
    }
    func blended(with b:Bone, by t:Float)->Bone {
        var m=self
        m.baseX += (b.baseX-baseX)*t
        m.zDepth += (b.zDepth-zDepth)*t
        m.side += (b.side-side)*t
        m.depth += (b.depth-depth)*t
        return m
    }
}

extension PoseMap {
    // When one thigh is almost horizontal the detected hip tends to follow
    // the waistband. Measure cross sections between the knee and groin. Use
    // the two sides together for a coherent pelvic tilt and translation.
    mutating func centerHips(_ mask:Silhouette?, projection p:Projection) {
        guard let mask,let left=joint("left_hip"),let right=joint("right_hip") else {return}
        let span=simd_length(p.right)*320,down=unit(p.down)
        guard span>45 else {return}
        func fit(_ name:String,_ hip:V2) -> V2? {
            guard let knee=joint(name+"_knee",0.42) else {return nil}
            let leg=knee-hip,axis=unit(leg)
            let horizontal=abs(simd_dot(axis,unit(p.right)))
            guard horizontal>0.69,simd_length(leg)>0.78*span else {return nil}
            var normal=perpendicular(axis)
            if simd_dot(down,normal)<0 {normal = -normal}
            var offsets=[Float]()
            for t:Float in [0.31,0.38,0.45,0.52,0.59,0.66] {
                let mid=hip+leg*t
                guard let top=mask.edge(from:mid,along: -normal*span,limit:0.50),
                      let bottom=mask.edge(from:mid,along:normal*span,limit:0.50),
                      (0.24...0.68).contains(top+bottom) else {continue}
                offsets.append((bottom-top)*0.50/(1-t))
            }
            guard offsets.count>=3 else {return nil}
            offsets.sort()
            let w=clipped((horizontal-0.69)*4.5,0,1)
            return normal*(clipped(offsets[offsets.count/2],-0.18,0.20)*span*w)
        }
        let a=fit("left",left),b=fit("right",right)
        guard a != nil || b != nil else {return}
        let l=a ?? (b ?? .zero)*0.36, r=b ?? (a ?? .zero)*0.36
        for (name,pt) in [("left_hip",left+l),("right_hip",right+r)] {
            guard let old=joints[name] else {continue}
            joints[name]=Landmark(x:Double(pt.x/frameSize.x),y:Double(pt.y/frameSize.y),confidence:old.confidence)
        }
    }
}

extension Rig {
    // The tiny projected interocular distance in a profile makes roll and
    // apparent pitch ill-conditioned. A side view offers a long ear-to-nose
    // baseline instead. Interpolate into that frame as the far eye disappears.
    func profileHead(_ m:PoseMap,_ face:FaceFit,_ u:V2,_ v:V2,_ k:Float,_ original:Bone,_ size:Float)->Bone {
        let a=abs(face.yaw)
        guard a>0.43, let nose=m.joint("nose",0.44) else {return original}
        let sign:Float=face.yaw>0 ? 1:-1
        guard let ear=m.joint(sign>0 ? "right_ear":"left_ear",0.43) else {return original}
        let line=nose-ear,span=simd_length(line)
        guard sign*simd_dot(line,u)>74*scale, span<scale*202 else {return original}
        let gap:Float
        if let l=m.joint("left_eye"),let r=m.joint("right_eye") {gap=simd_distance(l,r)}
        else {gap=simd_distance(face.leftEye,face.rightEye)}
        let side=clipped((a-0.43)/0.38,0,1)
        let confidence=clipped((span/scale-74)/46,0,1)
        let weight=side*side*(3-2*side)*confidence
        guard weight>0.002 else {return original}
        let scaleEstimate=clipped(0.48*k+0.52*span/125,scale*0.82,scale*1.36)
        let compressed=acos(clipped(gap/(60.84*scaleEstimate),0.04,1))
        let yaw=min(1.48,max(a,compressed+0.19))*sign
        let t=simd_dot(line,v)
        let roll=clipped((t/span-0.135)*sign,-0.44,0.44)
        let axis=unit(u*cos(roll)+v*sin(roll)),normal=perpendicular(axis)
        let pitch=clipped(face.pitch*0.16,-0.18,0.18)
        let c=cos(yaw),s=sin(yaw),cp=cos(pitch),sp=sin(pitch)
        let dx=axis*(scaleEstimate*c)
        let dy = -(axis*(s*cp)+normal*sp)*scaleEstimate
        let dz=(axis*(s*sp)-normal*cp)*scaleEstimate
        // Use the bony nasal terminus behind the soft-tissue landmark.
        let origin=nose+192*dy-1499*dz
        let depth=V4(-s,-cp*c,sp*c,-77*cp*c-1518*sp*c)
        let lateral=Bone(origin,dx,dz,dy,depth).pivoted(nose,0,.zero,size)
        return original.blended(with:lateral,by:weight)
    }
}

extension Bone {
    // Retain eye registration while fitting width and posterior depth.
    func sized(to shape:ScanShape?,scale:Float)->Bone {
        guard let shape else {return self}
        let anchor=point(-0.66,1517.74,y:-161.16)
        var m=self
        let k=max(0.001,hypot(simd_length(dx),simd_length(dy)))
        let width=shape.headWidth.map{clipped($0*scale*320/(k*174),0.86,1.14)} ?? 1
        let depthFactor=shape.headDepth.map{clipped($0*scale*320/(k*218),0.78,1.22)} ?? 1
        let a=1+0.30*(width-1),b=1+0.56*(depthFactor-1)
        m.baseX.z*=a; m.baseX.w*=a
        m.side.x*=b; m.side.y*=b
        let z0=simd_dot(m.depth,V4(-0.66,-161.16,1517.74,1))
        m.depth.x*=a; m.depth.y*=b
        m.depth.w += z0-simd_dot(m.depth,V4(-0.66,-161.16,1517.74,1))
        return m.translated(anchor-m.point(-0.66,1517.74,y:-161.16))
    }

    mutating func containCrown(_ mask:Silhouette?) {
        guard let mask,side.z==0,simd_length(dz)>0.06 else {return}
        // Mid-sagittal vault samples from the skull surface. Trace up at a
        // number of depths so hair or a gap in the matte cannot set the fit.
        var limits=[Float]()
        let vault:[(Float,Float)]=[(-142,1622),(-121,1628),(-101,1633),(-82,1636),(-65,1635),(-49,1632),(-34,1629),(-15,1618)]
        for (y,z) in vault {
            let origin=point(0,1518,y:y)
            guard let h=mask.edge(from:origin,along:dz*118,limit:1.47) else {continue}
            let ratio=(h*118-7)/(z-1518)
            if (0.47...1.49).contains(ratio) {limits.append(ratio)}
        }
        guard limits.count>=4 else {return}
        limits.sort()
        side.z=clipped(limits[limits.count/3],0.79,1)
    }
}

import Foundation
import simd

enum Articulation {
    static func check() {
        let base=Projection(origin:V2(400,400),right:V2(1,0),down:V2(0,1))
        let map=PoseMap(frameSize:V2(800,800),joints:[:],
                        face:FaceFit(leftEye:V2(430,197),rightEye:V2(370,197),chin:V2(400,293),yaw:0,pitch:0))
        var wide=map
        wide.face=FaceFit(leftEye:V2(430,197),rightEye:V2(370,197),chin:V2(400,314),yaw:0,pitch:0,gape:30)
        let rest=Rig(base,map:map,trim:Trim(),plate:.whole)
        let open=Rig(base,map:wide,trim:Trim(),plate:.whole)
        func incisor(_ rig:Rig,_ index:Int)->V2 {rig.transforms[index].point(-0.6,1453,y:-179)}
        let gape=incisor(open,25).y-incisor(open,1).y
        precondition((26...34).contains(gape))
        precondition(abs(incisor(open,1).y-incisor(rest,1).y)<3)
        let pivot=open.transforms[1].point(-0.63,1500.62,y:-95.2)
        precondition(simd_distance(pivot,open.transforms[25].point(-0.63,1500.62,y:-95.2))<0.01)
        // Raise the subject's left shoulder. Check the anchor on the sternum
        // and the acromion on the shoulder blade separately.
        let lift=Projection(origin:V2(400,372),right:V2(1,-0.175),down:V2(0,1))
        let raised=Rig(lift,map:map,trim:Trim(),plate:.whole)
        let collar=raised.transforms[27],sternum=raised.transforms[0],scapula=raised.transforms[29]
        func sc(_ b:Bone)->V2 {b.point(16.22,1315.17,y:-137.13)}
        func ac(_ b:Bone)->V2 {b.point(143.03,1346.30,y:-67.02)}
        precondition(simd_distance(sc(collar),sc(sternum))<0.01)
        precondition(simd_distance(ac(collar),ac(scapula))<0.01)
        precondition(ac(collar).y<ac(sternum).y-14)
        // The near shoulder changes sides with turn direction. Anterior and
        // posterior points remain separated even when both shoulders overlap.
        for sign:Float in [-1,1] {
            let lateral=Bone.trunk(base,yaw:sign*Float.pi/2)
            precondition(abs(lateral.point(162,1315).x-lateral.point(-162,1315).x)<0.1)
            precondition(sign*(lateral.point(0,1315,y:-153).x-lateral.point(0,1315,y:-43).x)>109)
        }
        print("PASS jaw rotation, upper teeth, hinge, clavicle, scapula, side projection")
    }

    static func desk(_ rig:Rig,_ dir:URL) throws {
        let data=try Data(contentsOf:dir.appendingPathComponent("mesh.bin"))
        var lo=V2(repeating:Float.infinity),hi=V2(repeating:-Float.infinity)
        data.withUnsafeBytes { raw in
            let n=Int(raw.loadUnaligned(as:UInt32.self))
            for i in 0..<n {
                let p=raw.loadUnaligned(fromByteOffset:8+16*i,as:SIMD4<Int16>.self)
                if p.w != 1 && p.w != 25 {continue}
                let b=rig.transforms[Int(p.w)]
                var z=Float(p.z)/16
                if p.w==1 && b.side.z>0 && z>1518 {z=1518+(z-1518)*b.side.z}
                let xy=b.point(Float(p.x)/16,z,y:Float(p.y)/16)
                lo=simd_min(lo,xy);hi=simd_max(hi,xy)
            }
        }
        // Visible reference in the 1280 x 720 fixture: hair y=162, eyes
        // near y=298, mask bottom y=437, width at ear level about 180 px.
        let eye=rig.transforms[1].point(-0.66,1517.74,y:-161.16)
        print("Desk skull",lo,hi,"eye midpoint",eye)
        precondition((139...177).contains(hi.x-lo.x))
        precondition((161...207).contains(lo.y) && (399...437).contains(hi.y))
        precondition((283...310).contains(eye.y) && abs(eye.x-658)<15)
        precondition(rig.transforms[10].active && rig.transforms[11].active)
        for (i,x) in [(10,-212),(11,212)] {
            let tip=rig.transforms[i].point(Float(x),1040)
            precondition(tip.y>720)
        }
        print("PASS cropped shoulder shafts and projected skull bounds")
    }
}

extension Articulation {
    // Independently annotated on the public 1000 x 667 lunge photograph.
    // The nose is near x=458. The ear canal lies near x=497.
    // The upper neck stays over the C7/T1 junction under a turned skull.
    static func lunge(_ rig:Rig) {
        let skull=rig.transforms[1]
        let nose=skull.point(0,1499,y:-192)
        let ear=skull.point(68,1501,y:-78)
        let upper=rig.transforms[106].point(0,1463.5,y:-68)
        let lower=rig.transforms[112].point(0,1366,y:-78.7)
        let tilt=atan2(upper.x-lower.x,lower.y-upper.y)*180/Float.pi
        let hip=rig.transforms[130].point(-87,811,y:-80)
        let shaft=rig.transforms[16].point(-80,593)
        print("Lunge C1–C7",upper,lower,"angle",tilt,"nose",nose,"ear",ear,"hip",hip,"thigh",shaft)
        precondition(abs(tilt)<8 && (25...40).contains(lower.y-upper.y))
        precondition(simd_distance(ear,V2(497,270))<6 && simd_distance(nose,V2(458,278))<6)
        precondition((471...494).contains(hip.y) && (474...500).contains(shaft.y))
        precondition(abs(rig.transforms[130].dx.y-rig.transforms[0].dx.y)>0.015)
        for i in 106..<129 {
            let j=i-106
            let z=Rig.levels[j],y=Rig.back[j]
            let gap=simd_distance(rig.transforms[i].point(0,z,y:y),rig.transforms[i+1].point(0,z,y:y))
            precondition(gap<rig.scale*14,"Spinal separation at \(i)")
        }
        print("PASS profile ear, nose, cervical axis, spine continuity and raised thigh")
    }
}

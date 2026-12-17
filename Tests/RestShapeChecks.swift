import Foundation
import simd

@main enum RestShapeChecks {
    static func shape(_ length:Float?) -> ScanShape {
        ScanShape(bands:Array(repeating:V4(1.06,0.96,1,0.8),count:33),
                  limbs:Array(repeating:V4(1,0,0,1),count:12),frontViews:20,sideViews:20,
                  headWidth:nil,headHeight:nil,headDepth:nil,neckWidth:nil,shoulderWidth:nil,
                  chestWidth:1,waistWidth:nil,hipWidth:nil,torsoLength:length,hipSpan:0.55)
    }

    // Evaluate in camera xyz. Screen-space distances alone shrink on a turn.
    static func check(_ scan:ScanShape?,_ k:Float,_ yaw:Float,_ pitch:Float,_ factor:Float,
                      paired:Bool,trim:Trim=Trim()) {
        let roll:Float=0.12, across=V2(cos(roll),sin(roll))
        let measured=(scan?.torsoLength ?? 1.575)*320*k*factor
        let p=Projection(origin:V2(520,260),right:across*k,
                         down:perpendicular(across)*(measured*cos(pitch)/504))
        let hip=p.at(0,811)
        var trunk=Trunk(center:hip,chestRoll:roll,chestYaw:yaw,pitch:pitch,
                        hipRoll:0,hipYaw:yaw,hipScale:1,waist:0,spineLength:measured,
                        depth:[],support:1)
        let orientation=Bone.rotation(roll,yaw,pitch)
        if paired {
            trunk.pairedChest=orientation
            trunk.pitch=0 // The paired orientation must still win.
            trunk.pelvicDepth=measured*sin(pitch)
        }
        let map=PoseMap(frameSize:V2(1040,1200),joints:[:],trunk:trunk)
        let rig=Rig(p,map:map,trim:trim,plate:.whole,shape:scan)
        let bones=rig.transforms
        let width=k*Float(trim.width)
        let height=(scan?.torsoLength.map{$0*320*k} ?? measured)*Float(trim.height)/504
        let pivot=CameraPoint(0,-77,1315)
        let origin=p.applying(trim).origin
        let anchor=CameraPoint(origin.x,origin.y,0)
        let shift=CameraPoint(115,-80,-230)
        let target=anchor+orientation.act(shift*CameraPoint(width,width,height))
        for group in [0,2,3,4,5,6,7,8,22,23] {
            let bone=bones[group]
            precondition(simd_distance(bone.camera(pivot,rig.scale),anchor)<0.002,"Moved chest pivot")
            precondition(simd_distance(bone.camera(pivot+shift,rig.scale),target)<0.002,
                         "Changed dimensions or articulation in group \(group), span scale \(k), factor \(factor)")
        }
        if let scan {precondition(rig.bands==scan.bands)}
        func attached(_ a:Int,_ b:Int,_ point:CameraPoint) {
            precondition(simd_distance(bones[a].camera(point,rig.scale),bones[b].camera(point,rig.scale))<0.003,
                         "Separated \(a) and \(b)")
        }
        for i in 0...1 {
            attached(0,26+i,Rig.sternoclavicular[i])
            attached(26+i,28+i,Rig.acromioclavicular[i])
        }
        attached(0,112,Rig.discs[7])
        attached(0,113,Rig.discs[7])
        attached(129,130,Rig.discs[24])
        if trim==Trim() {
            precondition(simd_distance(bones[130].point(0,811,y:-80),hip)<0.002,"Moved pelvis")
        }
    }

    static func main() {
        for length:Float in [1.36,1.76] {
            let scan=shape(length)
            precondition(scan.valid)
            for factor:Float in [0.82,1,1.16] {
                check(scan,1,0,0,factor,paired:false)
                check(scan,0.48,.pi/2,0.64,factor,paired:true)
                check(scan,1.28,-1.32,-0.24,factor,paired:false)
                check(scan,0.79,0.4,0.32,factor,paired:true,trim:Trim(x:0.03,y:-0.02,width:1.1,height:1.15))
            }
        }
        check(nil,0.8,0.6,0.36,0.88,paired:false)
        check(shape(nil),0.7,-0.5,0.22,1.09,paired:true)
        print("PASS calibrated thorax and organ dimensions, paired orientation, anchors and unmeasured fallback")
    }
}

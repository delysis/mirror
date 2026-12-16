import CoreImage
import Foundation
import Vision
import simd

@main enum SpatialChecks {
    typealias P=SIMD3<Float>
    typealias V=SIMD2<Float>
    static var count=0
    static let keys=["right_shoulder","left_shoulder","right_hip","left_hip",
                     "right_knee","left_knee","right_ankle","left_ankle"]
    static func test(_ ok:Bool,_ name:String) {
        precondition(ok,"Spatial check failed: "+name)
        count+=1
    }
    static func buffer(_ w:Int,_ h:Int) -> CVPixelBuffer {
        var b:CVPixelBuffer?
        let attrs=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,attrs,&b)==kCVReturnSuccess)
        return b!
    }
    static func rig(_ yaw:Float,_ twist:Float,_ pitch:Float,_ roll:Float) -> (SpatialGeometry,[String:Landmark]) {
        func lateral(_ angle:Float,_ r:Float)->P {
            P(cos(angle)*cos(r),cos(angle)*sin(r),-sin(angle))
        }
        let hip=P(0.09,0.06,-2.76)
        let shoulder=hip+P(0,-cos(pitch),sin(pitch))*0.54
        let a=lateral(yaw,roll)*0.174,b=lateral(twist,-roll)*0.153
        var joints=[shoulder-a,shoulder+a,hip-b,hip+b]
        joints.append(hip-b+P(-0.02,0.31,0.28))
        joints.append(hip+b+P(0.07,0.37,-0.14))
        joints.append(joints[4]+P(-0.03,0.41,-0.13))
        joints.append(joints[5]+P(0.07,0.38,0.15))
        joints.append((hip+shoulder)*0.5+P(0.024,0,-0.015))
        let size=V(1152,900)
        let image=joints.map { size*0.5+V($0.x,$0.y)*(904 / -$0.z) }
        var projected=[String:Landmark]()
        for (i,key) in keys.enumerated() {
            let q=image[i]/size
            projected[key]=Landmark(x:Double(q.x),y:Double(q.y),confidence:0.96)
        }
        return (SpatialGeometry(camera:joints,image:image,confidence:1),projected)
    }

    static func synthetic() {
        let b=buffer(1152,900)
        for i in -12...12 {
            let yaw=Float(i)/10
            let twist = -yaw*0.52
            let pitch=sin(Float(i))*0.26
            let roll=sin(Float(i)*0.5)*0.10
            let (g,m)=rig(yaw,twist,pitch,roll)
            guard let p=g.solve(b,joints:m,people:1,time:0) else {fatalError("Rejected valid pose at \(yaw)")}
            test(abs(p.torsoYaw-yaw)<0.001 && abs(p.pelvisYaw-twist)<0.001,"independent yaw")
            test(abs(p.pitch-pitch)<0.001,"pitch")
            test(abs(p.roll-roll)<0.026 && abs(p.pelvisRoll+roll)<0.001,"roll")
            test(simd_distance((g.image[2]+g.image[3])*0.5,p.hips)<0.002,"pelvic center")
            test(simd_distance(g.image[8],p.spine)<0.002,"midpoint")
            test(abs(p.length-0.54*904/(2.76-sin(pitch)*0.27))<0.02,"length")
            let depth=p.legDepth.compactMap{$0}
            test(depth.count==4 && depth[0]>0.5 && depth[1]<0 && depth[2]<0 && depth[3]>0,"leg ordering and signs")
        }
        let (g,m)=rig(0.3,-0.26,0.1,-0.06)
        var sparse=m
        sparse["right_hip"]=nil
        let partial=g.solve(b,joints:sparse,people:1,time:1)
        test(partial != nil && partial!.legDepth[0]==nil,"single hip")
        sparse["left_hip"]=nil
        test(g.solve(b,joints:sparse,people:1,time:2)==nil,"desk")
        test(g.solve(b,joints:m,people:2,time:2)==nil,"multiple people")
        var crossed=m
        crossed["right_shoulder"]=m["left_shoulder"]
        crossed["left_shoulder"]=m["right_shoulder"]
        test(g.solve(b,joints:crossed,people:1,time:3)==nil,"crossed labels")
        var bad=g.camera
        bad[1].z = .nan
        test(SpatialGeometry(camera:bad,image:g.image,confidence:1).solve(b,joints:m,people:1,time:3)==nil,"nan")
        bad[1].z=1
        test(SpatialGeometry(camera:bad,image:g.image,confidence:1).solve(b,joints:m,people:1,time:3)==nil,"behind camera")
        var wrong=g.image
        wrong[0].x+=34
        test(SpatialGeometry(camera:g.camera,image:wrong,confidence:1).solve(b,joints:m,people:1,time:3)==nil,"reprojection")
        test(SpatialGeometry(camera:g.camera,image:g.image,confidence:0.05).solve(b,joints:m,people:1,time:3)==nil,"confidence")
        let shifted=m.mapValues{Landmark(x:$0.x+0.14,y:$0.y,confidence:$0.confidence)}
        test(g.solve(b,joints:shifted,people:1,time:3)==nil,"unrelated landmarks")
    }

    static func vision(_ folder:String) throws {
        let context=CIContext(),detector=SpatialDetector()
        let dir=URL(fileURLWithPath:folder,isDirectory:true)
        let names:[VNHumanBodyPoseObservation.JointName]=[
            .rightShoulder,.leftShoulder,.rightHip,.leftHip,.rightKnee,.leftKnee,.rightAnkle,.leftAnkle]
        for name in ["male_full_height_hands","pose","portrait","laptop720b"] {
            let base=CIImage(contentsOf:dir.appendingPathComponent(name+".jpg"))!
            for reflected in [false,true] {
                let image=reflected ? base.oriented(.upMirrored):base
                let pixels=buffer(Int(image.extent.width),Int(image.extent.height))
                context.render(image,to:pixels)
                let req=VNDetectHumanBodyPoseRequest()
                try VNImageRequestHandler(cvPixelBuffer:pixels,orientation:.up).perform([req])
                var marks=[String:Landmark]()
                if let observation=req.results?.first {
                    for (key,joint) in zip(keys,names) {
                        guard let q=try? observation.recognizedPoint(joint),q.confidence>0 else {continue}
                        marks[key]=Landmark(x:q.x,y:1-q.y,confidence:Double(q.confidence))
                    }
                }
                let people=req.results?.count ?? 0
                let result=detector.measure(pixels,joints:marks,people:people,time:1)
                if name=="portrait" || name=="laptop720b" {
                    test(result==nil,"no hidden pelvis in crop")
                    continue
                }
                guard let p=result else {fatalError("3D coverage missing for \(name)")}
                print("Spatial",name,reflected,"quality",p.quality,"yaw",p.torsoYaw,p.pelvisYaw,"pitch",p.pitch)
                test(p.quality>0.35 && p.legDepth.compactMap{$0}.count>=2,"depth quality")
                test(abs(p.length/p.span-1.56)<0.24,"torso ratio")
                if name=="pose" {
                    let sign:Float=reflected ? 1:-1
                    test(p.torsoYaw*sign>0.1 && p.pelvisYaw*sign>0.1,"reflected turn")
                } else {
                    test(abs(p.torsoYaw)<0.22 && abs(p.pelvisYaw)<0.20,"frontal pose")
                }
                if !reflected && name=="male_full_height_hands" {
                    // Exercise the live queue, including current-frame translations,
                    // age expiry and invalidation while inference is still running.
                    let d=SpatialDetector()
                    test(d.update(pixels,joints:marks,people:1,time:0)==nil,"first frame")
                    let translated=marks.mapValues{Landmark(x:$0.x+0.01,y:$0.y,confidence:$0.confidence)}
                    var recovered:SpatialPose?
                    let start=ProcessInfo.processInfo.systemUptime
                    while recovered==nil,ProcessInfo.processInfo.systemUptime-start<8 {
                        Thread.sleep(forTimeInterval:0.01)
                        // Keep source time fixed to avoid tying this test to wall speed.
                        recovered=d.update(pixels,joints:translated,people:1,time:0.04)
                    }
                    guard let live=recovered else {fatalError("Async request timed out")}
                    test(abs(live.hips.x-p.hips.x-Float(image.extent.width)*0.01)<0.1,"frame transport")
                    test(d.update(pixels,joints:marks,people:1,time:0.36)==nil,"stale depth")
                    test(d.update(pixels,joints:marks,people:2,time:0.37)==nil,"multi reset")
                    Thread.sleep(forTimeInterval:0.20)
                    test(d.update(pixels,joints:marks,people:1,time:0.38)==nil,"old completion rejected")
                    d.reset()
                }
            }
        }
    }

    static func main() throws {
        synthetic()
        if CommandLine.arguments.count>1 {try vision(CommandLine.arguments[1])}
        print("PASS",count,"3D projection, torso, pelvis, leg and eligibility checks")
    }
}

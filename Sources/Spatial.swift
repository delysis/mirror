import CoreImage
import CoreVideo
import Foundation
import Vision
import simd

/// A depth observation registered back onto the unreflected camera image.
/// Distances are pixels at the corresponding depth, not metric body dimensions.
/// +yaw brings the anatomical right side forward. +pitch brings the shoulders
/// toward the lens relative to the pelvis. Rolls are clockwise on the image.
struct SpatialPose {
    var shoulders, hips, spine: SIMD2<Float>
    var torsoYaw, pelvisYaw, pitch, roll, pelvisRoll: Float
    var span, length, quality: Float
    var time: Double
    // Right thigh, left thigh, right shin, left shin, nearer endpoint positive.
    var legDepth:[Float?] = [nil,nil,nil,nil]
    // Same convention, right and left upper arm, right and left forearm.
    var armDepth:[Float?] = [nil,nil,nil,nil]
    var inferredOptics:CameraOptics?=nil

    // The asynchronous result keeps its original timestamp even when
    // registered onto newer 2D landmarks in the same camera stream.
    func optics(at t:Double)->CameraOptics? {
        guard (0...0.32).contains(t-time),quality>0.16,var o=inferredOptics else {return nil}
        o.inferredAt=time
        return o
    }
}

private typealias XY = SIMD2<Float>
private typealias XYZ = SIMD3<Float>

private func limit(_ v:Float,_ minValue:Float = 0,_ maxValue:Float = 1)->Float {
    min(maxValue,max(minValue,v))
}

private struct SpatialAnchors {
    struct Mark {let point:XY;let confidence:Float}
    let marks:[Mark?]
    let size:XY
    let time:Double
    static let keys=["right_shoulder","left_shoulder","right_hip","left_hip",
                     "right_knee","left_knee","right_ankle","left_ankle",
                     "right_elbow","left_elbow","right_wrist","left_wrist"]
    init?(_ buffer:CVPixelBuffer,_ joints:[String:Landmark],_ count:Int,_ t:Double) {
        guard count==1,t.isFinite else {return nil}
        let s=XY(Float(CVPixelBufferGetWidth(buffer)),Float(CVPixelBufferGetHeight(buffer)))
        size=s;time=t
        marks=Self.keys.map { key in
            guard let j=joints[key],(0.24...1.001).contains(j.confidence),
                  (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return Mark(point:XY(Float(j.x),Float(j.y))*s,confidence:Float(j.confidence))
        }
        // A face or one shoulder may generate a plausible full synthetic body
        // below the camera crop. Require independent coverage of BOTH levels.
        let usable=marks.prefix(4).compactMap{$0}
        guard usable.count>=3,usable.filter({$0.confidence>=0.42}).count>=2 else {return nil}
        let top=marks[0] ?? marks[1],bottom=marks[2] ?? marks[3]
        guard let top,let bottom,simd_distance(top.point,bottom.point)>34 else {return nil}
    }
}

/// Joint order is the eight anchors above followed by Vision's mid-spine.
struct SpatialGeometry {
    let camera:[SIMD3<Float>]
    let image:[SIMD2<Float>]
    let confidence:Float
    // Arms are optional. A bad wrist must not invalidate a good spine.
    var arms:[(point:SIMD3<Float>,pixel:SIMD2<Float>)?] = []

    fileprivate static func read(_ buffer:CVPixelBuffer,_ size:XY,_ request:VNDetectHumanBodyPose3DRequest) throws ->SpatialGeometry? {
        try VNImageRequestHandler(cvPixelBuffer:buffer,orientation:.up).perform([request])
        guard let results=request.results,results.count==1,let pose=results.first else {return nil}
        let names:[VNHumanBodyPose3DObservation.JointName] = [
            .rightShoulder,.leftShoulder,.rightHip,.leftHip,
            .rightKnee,.leftKnee,.rightAnkle,.leftAnkle,.spine]
        let points=try pose.recognizedPoints(.all)
        var camera=[XYZ](),image=[XY]()
        for name in names {
            guard let j=points[name] else {return nil}
            // Model-space hip axes are canonical. Apply the complete transform,
            // including the root rotation, before ever looking at a z difference.
            let p=pose.cameraOriginMatrix*j.position.columns.3
            let v=try pose.pointInImage(name)
            camera.append(XYZ(p.x,-p.y,p.z))
            image.append(XY(Float(v.x),1-Float(v.y))*size)
        }
        var geometry=SpatialGeometry(camera:camera,image:image,confidence:pose.confidence)
        let namesArm:[VNHumanBodyPose3DObservation.JointName]=[.rightElbow,.leftElbow,.rightWrist,.leftWrist]
        geometry.arms=namesArm.map { key in
            guard let j=points[key],let v=try? pose.pointInImage(key) else {return nil}
            let p=pose.cameraOriginMatrix*j.position.columns.3
            return (XYZ(p.x,-p.y,p.z),XY(Float(v.x),1-Float(v.y))*size)
        }
        return geometry
    }

    /// Independent reprojection check. Infer focal length and principal point
    /// from the per-observation rays, so neither preview scaling nor a cropped
    /// sensor can impose the wrong perspective. Reject reflected or skewed maps.
    private func inferOptics(_ size:XY)->CameraOptics? {
        guard camera.count==9,image.count==9,(0.38...1.001).contains(confidence),
              camera.allSatisfy({$0.x.isFinite && $0.y.isFinite && $0.z < -0.10 && $0.z > -18}),
              image.allSatisfy({$0.x.isFinite && $0.y.isFinite}) else {return nil}
        let rays=camera.map{XY($0.x,$0.y)/(-$0.z)}
        let center=rays.reduce(.zero,+)/Float(rays.count)
        let pixel=image.reduce(.zero,+)/Float(image.count)
        var variance:Float=0,covariance:Float=0
        for i in rays.indices {
            variance+=simd_length_squared(rays[i]-center)
            covariance+=simd_dot(rays[i]-center,image[i]-pixel)
        }
        guard variance>0.0005 else {return nil}
        let f=covariance/variance
        let origin=pixel-f*center
        let scale=max(size.x,size.y)
        for i in rays.indices where simd_distance(image[i],origin+rays[i]*f)>max(2,scale*0.009) {return nil}
        return CameraOptics(focal:XY(repeating:f),center:origin,size:size)
    }

    func solve(_ buffer:CVPixelBuffer,joints:[String:Landmark],people:Int,time:Double)->SpatialPose? {
        guard let marks=SpatialAnchors(buffer,joints,people,time) else {return nil}
        return solve(marks)
    }

    fileprivate func solve(_ anchors:SpatialAnchors)->SpatialPose? {
        guard let optics=inferOptics(anchors.size) else {return nil}
        let f=optics.focal.x
        let a=camera[1]-camera[0],b=camera[3]-camera[2]
        let top=(camera[1]+camera[0])*0.5,bottom=(camera[2]+camera[3])*0.5
        let up=top-bottom
        let span=simd_length(a)*f / -top.z
        let length=simd_length(up)*f / (-(top.z+bottom.z)*0.5)
        guard span.isFinite,length.isFinite,span>25,length>39,
              (0.87...2.60).contains(length/span),
              (0.49...1.40).contains(simd_length(b)/simd_length(a)),
              abs(simd_dot(simd_normalize(a),simd_normalize(up)))<0.68,
              abs(simd_dot(simd_normalize(b),simd_normalize(up)))<0.76 else {return nil}
        let sourceTop=(image[1]+image[0])*0.5,sourceBottom=(image[2]+image[3])*0.5
        let base=sourceBottom-sourceTop
        guard simd_length(base)>length*0.28 else {return nil}

        // The model's hip landmarks lie further apart than the centers Vision
        // marks in 2D. Compare centroids, then directions; do not fit bone
        // length by forcing the two different hip definitions to coincide.
        var score:Float=0,coverage:Float=0,error:Float=0
        func target(_ i:Int,_ center:XY)->XY? {
            let right=anchors.marks[i],left=anchors.marks[i+1]
            guard let any=right ?? left else {return nil}
            if let l=left,let r=right {
                let x=l.point-r.point,y=image[i+1]-image[i]
                let w=simd_length(x),projected=simd_length(y)
                guard w<span*1.48 else {return nil}
                if min(w,projected)>span*0.25 {
                    let alignment=simd_dot(x,y)/(w*projected)
                    guard alignment>0.43 else {return nil}
                    error += (1-alignment)*0.54
                }
                if i==0 {
                    let difference=abs(w-projected)/span
                    guard difference<0.44 else {return nil}
                    error += difference*0.45
                }
                let observed=(l.point+r.point)*0.5
                let residual=simd_distance(center,observed)/span
                guard residual<0.37 else {return nil}
                error += residual
                coverage += 1
                score += (l.confidence+r.confidence)*0.5
                return observed
            }
            let delta=any.point-image[right==nil ? i+1:i]
            guard simd_length(delta)<0.36*span else {return nil}
            error += simd_length(delta)/span+0.10
            score += any.confidence*0.68
            coverage += 0.74
            return center+delta*0.72
        }
        guard let shoulders=target(0,sourceTop),let hips=target(2,sourceBottom) else {return nil}
        let shaft=hips-shoulders
        let ratio=simd_length(shaft)/simd_length(base)
        guard (0.63...1.39).contains(ratio),simd_dot(base,shaft)>0.74*simd_length(base)*simd_length(shaft) else {return nil}
        let quality=limit(confidence*coverage*0.5*limit(score/1.32)*exp(-1.17*error))
        guard quality>0.23 else {return nil}
        let mid=image[8]-sourceTop
        let along=simd_dot(mid,base)/simd_length_squared(base)
        let sideways=(base.x*mid.y-base.y*mid.x)/simd_length_squared(base)
        guard (0.20...0.81).contains(along),abs(sideways)<0.30 else {return nil}
        let spine=shoulders+shaft*along+XY(-shaft.y,shaft.x)*sideways
        func yaw(_ d:XYZ)->Float {atan2(-d.z,hypot(d.x,d.y))}
        func roll(_ d:XYZ)->Float {
            let w=hypot(d.x,d.y)/simd_length(d)
            return atan2(d.y,max(0.001,d.x))*limit((w-0.10)/0.32)
        }
        // Back-facing 3D predictions cannot safely drive a frontal rig.
        guard a.x > -0.20*simd_length(a),b.x > -0.25*simd_length(b) else {return nil}
        var pose=SpatialPose(shoulders:shoulders,hips:hips,spine:spine,
                             torsoYaw:yaw(a),pelvisYaw:yaw(b),pitch:atan2(up.z,hypot(up.x,up.y)),
                             roll:roll(a),pelvisRoll:roll(b),span:span,length:length,quality:quality,time:anchors.time,
                             inferredOptics:optics)
        for i in 0..<4 {
            let start=i+2,end=i+4
            guard let p=anchors.marks[start],let q=anchors.marks[end],
                  p.confidence>0.30,q.confidence>0.30,
                  simd_distance(q.point,image[end])<span*0.42 else {continue}
            let delta=camera[end]-camera[start]
            let len=simd_length(delta)
            guard len>0.10,len<0.89 else {continue}
            let observed=q.point-p.point,projected=image[end]-image[start]
            guard simd_distance(observed,projected)<span*0.53 else {continue}
            pose.legDepth[i]=limit(delta.z/len,-0.98,0.98)
        }
        if arms.count==4 {
            let projectionOrigin=image[0]-XY(camera[0].x,camera[0].y)*(f / -camera[0].z)
            for i in 0..<4 {
                let j=i<2 ? i:i+6
                guard let a=anchors.marks[j],let b=anchors.marks[i+8],
                      min(a.confidence,b.confidence)>0.32,let end=arms[i],
                      (-18 ... -0.1).contains(end.point.z) else {continue}
                let start:(point:XYZ,pixel:XY)
                if i<2 {start=(camera[i],image[i])}
                else if let elbow=arms[i-2] {start=elbow}
                else {continue}
                let reproject=projectionOrigin+XY(end.point.x,end.point.y)*(f / -end.point.z)
                let direction=end.point-start.point
                let distance=simd_length(direction)
                guard (0.10...0.57).contains(distance),
                      simd_distance(end.pixel,reproject)<max(2,0.03*span),
                      simd_distance(b.point,end.pixel)<0.34*span,
                      simd_distance(b.point-a.point,end.pixel-start.pixel)<0.31*span else {continue}
                pose.armDepth[i]=limit(direction.z/distance,-0.996,0.996)
            }
        }
        return pose
    }
}

private struct SpatialResult {
    let pose:SpatialPose
    let source:SpatialAnchors

    func registered(_ current:SpatialAnchors)->SpatialPose? {
        let age=current.time-source.time
        guard current.size==source.size, (0...0.32).contains(age) else {return nil}
        var out=pose
        func shift(_ i:Int)->XY? {
            var delta=XY.zero
            var n:Float=0
            for j in i...i+1 {
                if let now=current.marks[j],let then=source.marks[j] {
                    let d=now.point-then.point
                    guard simd_length(d)<pose.span*0.40 else {return nil}
                    delta+=d;n+=1
                }
            }
            return n>0 ? delta/n:nil
        }
        guard let top=shift(0),let bottom=shift(2) else {return nil}
        let dt=simd_length(top-bottom)/pose.span
        guard dt<0.27 else {return nil}
        out.shoulders+=top
        out.hips+=bottom
        out.spine+=(top+bottom)*0.5
        out.quality *= limit(Float((0.32-age)/0.16))*exp(-2.5*dt)
        for i in 0..<4 {
            let j=i+4
            guard let a=source.marks[j],let b=current.marks[j],
                  simd_distance(b.point,a.point+bottom)<pose.span*0.23 else {
                out.legDepth[i]=nil
                continue
            }
        }
        for i in 0..<4 where out.armDepth[i] != nil {
            let a=i<2 ? i:i+6,b=i+8
            guard let begin=source.marks[a],let end=source.marks[b],
                  let now=current.marks[a],let tip=current.marks[b],
                  simd_distance(tip.point-now.point,end.point-begin.point)<pose.span*0.19 else {
                out.armDepth[i]=nil
                continue
            }
        }
        return out.quality>0.16 ? out:nil
    }
}

/// One in-flight observation, no work queue of old camera frames. The camera
/// queue never waits for 3D. An epoch prevents an old result crossing a reset,
/// a multiple-person interval, a resolution change or a new capture sequence.
final class SpatialDetector {
    // The first 3D request can take seconds to initialize. A generated blank
    // warms Vision asynchronously, without holding a camera buffer or borrowing
    // one of the camera inference slots during model initialization.
    private static let warmOnce:DispatchGroup = {
        let group=DispatchGroup()
        DispatchQueue.global(qos:.userInitiated).async(group:group) {
            autoreleasepool {
                let blank=CIImage(color:.black).cropped(to:CGRect(x:0,y:0,width:640,height:360))
                let request=VNDetectHumanBodyPose3DRequest()
                try? VNImageRequestHandler(ciImage:blank,orientation:.up).perform([request])
            }
        }
        return group
    }()
    static func prepare() { _ = warmOnce }
    private let warm:DispatchGroup
    init(prewarm:Bool=false) {warm=prewarm ? Self.warmOnce:DispatchGroup()}
    private let queue=DispatchQueue(label:"mirror.capture.spatial",qos:.userInitiated)
    private let lock=NSLock()
    private var epoch:UInt64=0
    private var busy=false
    private var latest:SpatialResult?
    private var last:SpatialAnchors?
    private var scheduled = -Double.infinity
    // Owned by queue only. Vision's stateful request is both more efficient
    // and less jittery on one stream, but must never span subject changes.
    private var liveRequest:VNDetectHumanBodyPose3DRequest?
    private var liveEpoch:UInt64?


    func reset() {
        let ended=lock.withLock { () -> UInt64? in
            guard last != nil else {return nil}
            let old=epoch
            epoch &+= 1
            latest=nil;last=nil;scheduled = -.infinity
            return old
        }
        if let ended {
            queue.async { [weak self] in
                if let self,self.liveEpoch==ended {self.liveRequest=nil;self.liveEpoch=nil}
            }
        }
    }

    private static func run(_ buffer:CVPixelBuffer,_ anchors:SpatialAnchors,_ request:VNDetectHumanBodyPose3DRequest)->SpatialPose? {
        autoreleasepool {
            guard let g=try? SpatialGeometry.read(buffer,anchors.size,request) else {return nil}
            return g.solve(anchors)
        }
    }

    /// Synchronous measurement is for offline diagnostics and deterministic replay.
    func measure(_ buffer:CVPixelBuffer,joints:[String:Landmark],people:Int,time:Double)->SpatialPose? {
        guard let anchors=SpatialAnchors(buffer,joints,people,time) else {return nil}
        return Self.run(buffer,anchors,VNDetectHumanBodyPose3DRequest())
    }

    func update(_ buffer:CVPixelBuffer,joints:[String:Landmark],people:Int,time:Double)->SpatialPose? {
        guard let anchors=SpatialAnchors(buffer,joints,people,time) else {reset();return nil}
        guard warm.wait(timeout:.now()) == .success else {return nil}
        var token:UInt64?
        let prior=lock.withLock { () -> SpatialResult? in
            if let last,last.size != anchors.size || time<last.time || time-last.time>0.36 {
                epoch &+= 1
                latest=nil;scheduled = -.infinity
            }
            last=anchors
            if !busy,time-scheduled>=0.088 {
                busy=true;token=epoch;scheduled=time
            }
            return latest
        }
        if let token {
            queue.async { [weak self] in
                guard let self else {return}
                if self.liveEpoch != token {
                    self.liveRequest=VNDetectHumanBodyPose3DRequest()
                    self.liveEpoch=token
                }
                let pose=self.liveRequest.flatMap{SpatialDetector.run(buffer,anchors,$0)}
                self.lock.withLock {
                    self.busy=false
                    if self.epoch==token,let pose {self.latest=SpatialResult(pose:pose,source:anchors)}
                }
            }
        }
        return prior?.registered(anchors)
    }
}

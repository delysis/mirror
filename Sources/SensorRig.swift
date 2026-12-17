import Foundation
import simd

extension SensorRole {
    var azimuth:Float {
        switch self {case .left:return -.pi/2;case .right:return .pi/2;case .back:return .pi}
    }
}

// One signed component of the anatomical left-minus-right unit vector.
// A depth difference measures the component perpendicular to the image.
struct AxisRay {
    var offset:Float
    var x:Float
    var y:Float?
    var quality:Float
}

struct SensorEvidence {
    var chest=[AxisRay]()
    var hips=[AxisRay]()
}

struct SensorRig {
    // Keep compact observations, never the JPEG or the silhouette.
    private struct Sample {
        let time:Double
        let size:V2
        let fx:Float
        let joints:[String:SensorJoint]
        func pair(_ part:String)->(SensorJoint,SensorJoint)? {
            guard let l=joints["left_"+part],let r=joints["right_"+part],
                  min(l.confidence,r.confidence)>=0.30 else {return nil}
            return (l,r)
        }
        func middle(_ part:String,_ fallback:String)->V2? {
            if let (l,r)=pair(part) {return V2(l.x+r.x,l.y+r.y)*size*0.5}
            guard let p=joints[fallback],p.confidence>=0.38 else {return nil}
            return V2(p.x,p.y)*size
        }
        var distance:Float? {
            guard let z=joints["chest"]?.meters,(0.35...5.5).contains(z) else {return nil}
            if let other=joints["pelvis"]?.meters,abs(other-z)>0.45 {return nil}
            return z
        }
        func span(_ ratio:Float)->Float? {
            guard let a=middle("shoulder","neck"),let b=middle("hip","root"),
                  b.y-a.y>45 else {return nil}
            return simd_distance(a,b)/ratio
        }
    }
    private struct Mount {
        var last:Double
        var cosine=[Float]()
        var widths=[Float]()
        var meters:Float? {widths.count>=4 ? widths.sorted()[widths.count/2]:nil}
        func angle(_ role:SensorRole)->Float? {
            guard cosine.count>=5 else {return nil}
            let c=cosine.sorted()[cosine.count/2]
            return role == .back ? .pi:copysign(acos(abs(c)<0.045 ? 0:c),role.azimuth)
        }
        var flip:Float {cosine.sorted()[cosine.count/2]>0.55 ? -1:1}
    }
    private var latest=[SensorRole:Sample]()
    private var mounts=[SensorRole:Mount]()
    func calibrated(_ role:SensorRole)->Bool {mounts[role]?.angle(role) != nil}
    mutating func reset() {mounts.removeAll()}
    mutating func remove(_ role:SensorRole) {mounts[role]=nil;latest[role]=nil}
    mutating func ingest(_ frame:SensorFrame,time:Double) {
        guard time>(latest[frame.role]?.time ?? -.infinity) else {return}
        guard frame.personCount==1 else {latest[frame.role]=nil;return}
        latest[frame.role]=Sample(time:time,size:V2(Float(frame.width),Float(frame.height)),
                                  fx:frame.fx,joints:frame.joints)
    }

    // Each accepted neutral frame calibrates all available positions at
    // once. Duplicate observations cannot fill the consensus window.
    mutating func calibrate(time:Double,ratio:Float) {
        guard (1...2.2).contains(ratio) else {return}
        for (role,s) in latest where abs(time-s.time)<=0.15 {
            guard let span=s.span(ratio),span>35,let (l,r)=s.pair("shoulder") else {continue}
            var ref=mounts[role] ?? Mount(last:-.infinity)
            guard s.time>ref.last,ref.cosine.count<14 else {continue}
            let c=(l.x-r.x)*s.size.x/span
            guard role == .back ? (0.66...1.34).contains(abs(c)):abs(c)<0.54 else {continue}
            if ref.cosine.count<5,s.time-ref.last>0.4 {ref=Mount(last:s.time)}
            ref.last=s.time
            ref.cosine.append(c)
            if let distance=s.distance {
                let width=span*distance/s.fx
                if (0.17...0.69).contains(width) {ref.widths.append(width)}
            }
            mounts[role]=ref
        }
    }

    func depthSpan(_ role:SensorRole,time:Double)->Float? {
        guard let s=latest[role],abs(s.time-time)<=0.15,calibrated(role),
              let width=mounts[role]?.meters,let z=s.distance else {return nil}
        return width*s.fx/z
    }
    func constrain(_ fit:TrackingFit,role:SensorRole,time:Double)->TrackingFit {
        guard !fit.bridging,let span=depthSpan(role,time:time) else {return fit}
        var p=fit.projection
        let width=320*simd_length(p.right)
        guard width>35,(0.68...1.48).contains(span/width) else {return fit}
        // Surface depth can change with clothing and arm occlusion. Bound
        // its correction even when the high-confidence depth patch is real.
        let factor=1+clipped(span/width-1,-0.13,0.13)*0.55
        p.right *= factor
        if fit.partial {p.down *= factor}
        return TrackingFit(projection:p,joints:fit.joints,yaw:fit.yaw,partial:fit.partial,
                           bridging:false,opacity:fit.opacity,face:fit.face,head:fit.head)
    }

    func evidence(time:Double,primary:SensorRole,ratio:Float,hipRatio:Float)->SensorEvidence {
        var result=SensorEvidence()
        for role in SensorRole.allCases {
            guard let s=latest[role],abs(time-s.time)<=0.15,
                  let ref=mounts[role],let angle=ref.angle(role),
                  let span=depthSpan(role,time:time) ?? s.span(ratio),span>35 else {continue}
            let sign:Float=role == .back ? ref.flip:1
            func rays(_ part:String,_ factor:Float)->[AxisRay] {
                guard let (l,r)=s.pair(part) else {return []}
                let line=V2(l.x-r.x,l.y-r.y)*s.size*(sign/(span*factor))
                guard abs(line.x)<1.38,abs(line.y)<0.6 else {return []}
                let confidence=min(l.confidence,r.confidence)*Float(1-abs(time-s.time)*3)
                var rays=[AxisRay]()
                // The primary 2D baseline is already used by PairedPose.
                if role != primary {
                    rays.append(AxisRay(offset:angle,x:line.x,y:line.y,quality:confidence))
                }
                if abs(line.x)>0.48,let width=ref.meters,let z=s.distance,
                   let a=l.meters,let b=r.meters,max(abs(a-z),abs(b-z))<0.50 {
                    let dz=sign*(a-b)/(width*factor)
                    if (0.68...1.30).contains(hypot(line.x,dz)) {
                        rays.append(AxisRay(offset:angle - .pi/2,x:dz,y:nil,quality:confidence*0.48))
                    }
                }
                return rays
            }
            result.chest+=rays("shoulder",1)
            result.hips+=rays("hip",hipRatio)
        }
        return result
    }
}

import Foundation
import simd

/// Measurements in each sensor's unmirrored coordinates. An ear over the
/// shoulder and a shoulder over the hip are useful comparisons, not targets.
struct StandingSample {
    var line:Float?
    var lean:Float?
    var neck:Float?
    var separation:Float?
    var ratio:Float?
    var hipOffset:Float
    var hipCenter:V2
    var direction:Float
    var time:Double
    var scale:Float

    init?(_ f:PoseFrame,_ fit:TrackingFit?,side:Bool) {
        guard let fit,!fit.bridging,f.personCount==1,f.time.isFinite else {return nil}
        let yaw=fit.yaw
        guard side ? abs(yaw)>1.08:abs(yaw)<0.68 else {return nil}
        let span=simd_length(fit.projection.right)*320
        guard span>44,span.isFinite else {return nil}
        let size=V2(Float(f.width),Float(f.height))
        func point(_ key:String)->V2? {
            guard let j=f.joints[key],j.confidence>=0.32,(0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return V2(Float(j.x),Float(j.y))*size
        }
        func center(_ key:String)->V2? {
            let a=point("right_"+key),b=point("left_"+key)
            if let a,let b {return (a+b)*0.5}
            return side ? a ?? b:nil
        }
        guard let shoulder=center("shoulder") ?? (side ? point("neck"):nil),
              let hip=center("hip") ?? (side ? point("root"):nil),
              (0.80...2.35).contains(simd_distance(hip,shoulder)/span),
              (hip.y-shoulder.y)>(side ? 0.04:0.65)*span else {return nil}
        time=f.time
        direction=side && yaw<0 ? -1:1
        hipOffset=(hip.x-shoulder.x)*direction/span
        hipCenter=hip
        scale=span
        let length=simd_distance(hip,shoulder)
        ratio=length/span
        lean=atan2((shoulder.x-hip.x)*direction,hip.y-shoulder.y)
        if let l=point("left_hip"),let r=point("right_hip") {
            let d=(l-r)/span
            if abs(d.x)<0.92,abs(d.y)<0.35 {
                separation=d.x
                if !side,d.x>0.23 {line=atan2(d.y,d.x)}
            }
        }
        if side,let ear=center("ear"),(0.19...1.08).contains((shoulder.y-ear.y)/span),
           abs(ear.x-shoulder.x)<span*0.85 {
            neck=atan2((ear.x-shoulder.x)*direction,shoulder.y-ear.y)
        }
    }
}

struct StanceReading {
    var level:Float?
    var lean:Float?
    var head:Float?
    var turn:Float?
    var shift:Float?
    var rock:Float?
    var paired=false
    var relative=false
}

/// Learn the stationary offsets between the front and profile projections.
/// No pixel coordinates cross cameras. Only fresh angular differences and
/// normalized lateral spans are compared, in the Mac's anatomical frame.
struct Standing {
    private struct Reference {
        var lean:Float
        var head:Float?
        var width:Float?
        var cross:Float?
        var offset:Float
        var direction:Float
    }
    private var samples=[(StandingSample,StandingSample)]()
    private var zero:Reference?

    private var previous=StanceReading()
    private var last:Double?
    private var lastSide:Double?
    private var flexion:Float?
    private var flexTime:Double?

    private var lastTurn:Float?
    private var votes=0
    private(set) var reading=StanceReading()

    mutating func finishScan() {
        defer {samples.removeAll();previous=StanceReading();last=nil}
        func stable(_ a:[Float],_ spread:Float)->Float? {
            guard a.count>=5,a.count*2>=samples.count else {return nil}
            let m=a.sorted()[a.count/2]
            return a.map{abs($0-m)}.sorted()[a.count/2]<spread ? m:nil
        }
        guard let first=samples.first,samples.count>=6,
              let lean=stable(samples.compactMap{$0.1.lean},0.08) else {self=Standing();return}
        zero=Reference(lean:lean,head:stable(samples.compactMap{$0.1.neck},0.16),
                       width:stable(samples.compactMap{$0.0.separation},0.075),
                       cross:stable(samples.compactMap{$0.1.separation},0.065),
                       offset:stable(samples.map{$0.1.hipOffset},0.12) ?? first.1.hipOffset,
                       direction:first.1.direction)
    }

    mutating func update(time t:Double,front:StandingSample?,side:StandingSample?,
                         rock:Float?,sampling:Bool,torso:inout Trunk?,
                         projection:Projection?=nil,ratio:Float?=nil) {
        let dt=t-(last ?? t)
        let gain:Float = dt>0 && dt<0.3 ? Float(1-exp(-dt/0.060)):1
        func smooth(_ v:Float?,_ old:Float?)->Float? {
            guard let v,let old else {return v}
            return old+(v-old)*gain
        }
        previous=reading
        reading=StanceReading(level:smooth(front?.line,previous.level))
        last=t
        // A cropped frontal hip is not a reason to discard a current
        // measurement of forward travel or pelvic tilt from the other view.
        let b=side.flatMap {abs(t-$0.time)<=0.15 ? $0:nil}
        // Profile flexion foreshortens the frontal shoulder-to-hip vector.
        // Rotate a fixed-length segment, preserving a measured front anchor.
        // Filter the angle separately so sparse phone frames do not switch
        // the entire torso between the frontal and paired solutions.
        if !sampling,let q=projection,var body=torso,abs(body.chestYaw)<0.85 {
            if let b,let angle=b.lean,zero == nil || zero?.direction==b.direction {
                let base=zero?.lean ?? 0
                let target=clipped(angle-base,-1.48,1.54)
                let lastAngle=flexion ?? body.pitch
                let step=clipped(Float(dt),0.008,0.1)
                flexion=lastAngle+clipped((target-lastAngle)*gain,-step*5.8,step*5.8)
                flexTime=t
            }
            if let angle=flexion,let start=flexTime {
                let weight=clipped(1-Float(t-start-0.08)/0.24,0,1)
                if weight<=0 {flexion=nil}
                let deep=clipped((abs(angle)-0.18)/0.46,0,1)
                let trust=weight*(0.82+0.17*deep)
                let span=simd_length(q.right)*320
                let length=span*clipped(ratio ?? body.spineLength/span,1.05,2.12)
                body.pitch += (angle-body.pitch)*trust
                body.spineLength += (length-body.spineLength)*deep*weight
                if front==nil || body.support<0.85 {
                    let projected=q.origin.y+length*cos(angle)*cos(body.chestRoll)
                    body.center.y += (projected-body.center.y)*deep*weight
                }
                body.pelvicDepth=sin(body.pitch)*body.spineLength
                torso=body
            }
        }
        guard let b,let slope=b.lean else {votes=0;return}
        reading.paired=true
        let fresh=lastSide != b.time
        if fresh {
            lastSide=b.time
            if sampling,let a=front {
                if let prior=samples.last,b.direction != prior.1.direction || b.time-prior.1.time>0.45 {
                    samples.removeAll()
                }
                samples.append((a,b))
                if samples.count>90 {samples.removeFirst()}
            }
        }
        if !sampling {reading.rock=rock}
        guard !sampling,let ref=zero,b.direction==ref.direction else {
            reading.lean=smooth(slope,previous.lean)
            reading.head=smooth(b.neck,previous.head)
            torso?.pelvicRock=reading.rock
            return
        }
        reading.relative=true
        reading.lean=smooth(slope-ref.lean,previous.relative ? previous.lean:nil)
        reading.shift=smooth(b.hipOffset-ref.offset,previous.shift)
        if let head=b.neck,let base=ref.head {
            reading.head=smooth(head-base,previous.relative ? previous.head:nil)
        }
        guard var trunk=torso else {return}
        if let shift=reading.shift,let q=projection {
            let span=simd_length(q.right)*320
            let toward = -clipped(shift,-1.55,1.55)*span
            let depth=trunk.pelvicDepth ?? 0
            let deep=clipped((abs(trunk.pitch)-0.24)/0.40,0,1)
            trunk.pelvicDepth=toward+(depth-toward)*deep
        }
        trunk.pelvicRock=reading.rock
        guard let a=front else {torso=trunk;votes=0;return}
        // At a side-on camera, the normally hidden hip baseline becomes
        // visible during a twist. Compare its signed change with the front
        // projection. Reject swapped hips or a poor fit to the same segment.
        if let x=a.separation,let z=b.separation,let w=ref.width,let c=ref.cross,
           (0.32...0.82).contains(w),abs(c)<0.25,x>0.22,abs(z)<0.6,trunk.support>0.85 {
            let dz=(c-z)*b.direction
            let turn=atan2(dz,x)
            if fresh {
                let credible=abs(hypot(x,dz)-w)<0.12 && abs(turn)<0.98 &&
                    (abs(turn)<0.20 || x<w*0.99 || abs(trunk.hipYaw)>0.07)
                let continuous=lastTurn.map{abs(turn-$0)<0.20} ?? false
                votes=credible ? (continuous ? votes+1:1):0
                lastTurn=turn
            }
            if votes>=3,abs(turn)>0.045,turn*trunk.hipYaw >= -0.032 {
                let angle=smooth(turn,previous.turn) ?? turn
                trunk.hipYaw += clipped(angle-trunk.hipYaw,-0.52,0.52)*0.72
                reading.turn=angle
            }
        } else {votes=0}
        torso=trunk
    }
}

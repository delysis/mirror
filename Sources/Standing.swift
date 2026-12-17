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
        guard let shoulder=center("shoulder"),let hip=center("hip"),
              (0.82...2.35).contains((hip.y-shoulder.y)/span) else {return nil}
        time=f.time
        direction=side && yaw<0 ? -1:1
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
        var direction:Float
    }
    private var samples=[(StandingSample,StandingSample)]()
    private var zero:Reference?
    private var rock=PelvicRock()
    private var previous=StanceReading()
    private var last:Double?
    private var lastSide:Double?
    private var lastRock:Float?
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
                       direction:first.1.direction)
    }

    mutating func update(front:StandingSample?,side:StandingSample?,sideFrame:PoseFrame?,
                         sideFit:TrackingFit?,sampling:Bool,torso:inout Trunk?) {
        guard let a=front else {
            reading=StanceReading();last=nil;votes=0
            return
        }
        let t=a.time
        let dt=t-(last ?? t)
        let gain:Float = dt>0 && dt<0.3 ? Float(1-exp(-dt/0.105)):1
        func smooth(_ v:Float?,_ old:Float?)->Float? {
            guard let v,let old else {return v}
            return old+(v-old)*gain
        }
        previous=reading
        reading=StanceReading(level:smooth(a.line,previous.level))
        last=t
        guard let b=side,let f=sideFrame,abs(t-b.time)<=0.15,b.time==f.time,
              let slope=b.lean else {votes=0;lastRock=nil;return}
        reading.paired=true
        let fresh=lastSide != b.time
        if fresh {
            lastSide=b.time
            if sampling {
                if let prior=samples.last,b.direction != prior.1.direction || b.time-prior.1.time>0.45 {
                    samples.removeAll();rock=PelvicRock()
                }
                samples.append((a,b))
                if samples.count>90 {samples.removeFirst()}
            }
            if sampling || zero != nil {
                lastRock=rock.update(f,sideFit,reference:sampling)
            }
        }
        guard !sampling,let ref=zero,b.direction==ref.direction else {
            reading.lean=smooth(slope,previous.lean)
            reading.head=smooth(b.neck,previous.head)
            return
        }
        reading.relative=true
        reading.lean=smooth(slope-ref.lean,previous.relative ? previous.lean:nil)
        if let head=b.neck,let base=ref.head {
            reading.head=smooth(head-base,previous.relative ? previous.head:nil)
        }
        reading.rock=smooth(lastRock,previous.rock)
        guard var trunk=torso else {return}
        if let lean=reading.lean,abs(lean)<0.85 {
            trunk.pitch += clipped(lean-trunk.pitch,-0.46,0.46)*0.69
        }
        trunk.pelvicRock=reading.rock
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

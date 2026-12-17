import Foundation
import simd

/// Unmirrored image observations. Keep the sign of each anatomical baseline,
/// even when the left joint has crossed the right joint in the image.
struct BodyAxes {
    struct Axis {
        let middle:V2?
        let line:V2?
        let quality:Float
    }
    let chest,hip:Axis
    let time:Double
    init(_ frame:PoseFrame) {
        let size=V2(Float(frame.width),Float(frame.height))
        func point(_ name:String)->(V2,Float)? {
            guard frame.personCount==1,let j=frame.joints[name],j.confidence>=0.28,
                  (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return (V2(Float(j.x),Float(j.y))*size,min(1,Float(j.confidence)))
        }
        func line(_ part:String,_ center:String)->Axis {
            guard let l=point("left_"+part),let r=point("right_"+part) else {
                return Axis(middle:point(center)?.0,line:nil,quality:0)
            }
            return Axis(middle:(l.0+r.0)*0.5,line:l.0-r.0,quality:min(l.1,r.1))
        }
        chest=line("shoulder","neck")
        hip=line("hip","root")
        time=frame.time
    }

    // One camera has lost the pelvis. The other still has a measured
    // torso, and therefore an independent scale for its shoulder line.
    // Solve the unit-length constraint for this camera's inverse span r:
    // (x*r)^2 + (y*r)^2 + ((x*r*cos(offset)-b)/sin(offset))^2 = 1.
    // Do not divide by the fused yaw. That yaw already depends on our scale.
    func croppedFit(_ local:TrackingFit,other:BodyAxes,otherFit:TrackingFit,
                    offset:Float,yaw:Float,prior:Float?,ratio:Float)->TrackingFit {
        guard hip.middle==nil,let line=chest.line,other.hip.middle != nil,
              !local.bridging,!otherFit.bridging,abs(time-other.time)<=0.15 else {return local}
        var q=local.projection
        let raw=320*simd_length(q.right)
        let width=320*simd_length(otherFit.projection.right)
        guard raw>35,width>35 else {return local}
        let c=cos(offset),s2=1-c*c
        var span=prior ?? raw
        if let second=other.chest.line,min(chest.quality,other.chest.quality)>0.39 {
            let b=second.x/width
            let a=line.x*line.x+s2*line.y*line.y
            let h=line.x*b*c
            let disc=h*h+a*(s2-b*b)
            // In profile the visible shoulder gap is nearly zero. Avoid
            // magnifying a pixel of noise into a large change in distance.
            if a>24*24,disc>0.16*a {
                let r=(h+sqrt(disc))/a
                if r>0,abs(line.x*r)>0.50,abs(line.y*r)<0.50 {
                    let estimate=1/r
                    span=clipped(estimate,span*0.84,span*1.19)
                }
            }
        }
        q.right *= span/raw
        q.down=unit(q.down)*(span*ratio/503)
        return TrackingFit(projection:q,joints:local.joints,yaw:yaw,partial:true,bridging:false,
                           opacity:local.opacity,face:local.face,head:local.head)
    }

    // The two monocular trackers switch roles during a turn. Use the
    // measured trunk length to transport scale and preserve a camera-right
    // basis through a zero or reversed shoulder gap, even if one fit drops.
    func registered(_ f:PoseFrame,_ local:TrackingFit?,ratio:Float,yaw:Float)->TrackingFit? {
        guard let a=chest.middle,let b=hip.middle,chest.line != nil || hip.line != nil,
              (1...2.2).contains(ratio) else {return local}
        let d=b-a, length=simd_length(d), width=length/ratio
        guard width>35,width<1.45*Float(min(f.width,f.height)),d.y>length*0.34 else {return local}
        let observed=chest.line.map{abs($0.x)} ?? 0
        // A deep hinge toward this lens shortens the trunk in projection.
        // The broad, near-frontal shoulder pair is then the better baseline.
        if observed>width*1.21,abs(cos(yaw))>0.72 {return local}
        let k=local.map{simd_length($0.projection.right)*320} ?? width
        let span=width+clipped(k-width,-width*0.075,width*0.075)*0.33
        let roll=clipped(atan2(-d.x,d.y),-1.20,1.20)
        let u=V2(cos(roll),sin(roll))
        var origin=a
        if let q=local?.projection,simd_distance(q.origin,a)<0.12*span {
            origin+=(q.origin-a)*0.42
        }
        let p=Projection(origin:origin,right:u*(span/320),down:(b-origin)/503)
        var joints=local?.joints ?? f.joints
        for name in ["left_shoulder","right_shoulder","right_hip","left_hip"] {
            joints[name]=f.joints[name]
        }
        return TrackingFit(projection:p,joints:joints,yaw:yaw,partial:false,bridging:false,
                           opacity:1,face:local?.face ?? f.face,head:local?.head ?? f.head)
    }
}

/// One signed orientation of the chest and one of the pelvis, in Mac
/// coordinates. The phone is a second projection of the same state.
struct PairedPose {
    // A change in depth at one lens also moves the shoulder midpoint
    // across the other image. Store each projection at the last supported
    // distance. Never infer a step just from the hips rising or falling.
    private struct Range {
        var here:Float
        var there:Float
        var span:Float
        var otherSpan:Float
        var time:Double
    }
    private var ranges=[Range?](repeating:nil,count:2)

    mutating func constrain(_ local:TrackingFit,_ axes:BodyAxes,other:BodyAxes,
                            second:TrackingFit,phone:Bool,ratio:Float)->TrackingFit {
        let index=phone ? 1:0
        guard let offset,let b=other.chest.middle,!second.bridging,
              abs(axes.time-other.time)<=0.15 else {return local}
        guard let a=axes.chest.middle,!local.bridging else {
            // A visible pelvis and the other camera's trunk maintain
            // continuity through a shoulder crop. Keep the original
            // baseline so any travel during the gap is still measurable.
            if axes.hip.middle != nil,other.hip.middle != nil,
               var ref=ranges[index],(0...0.65).contains(axes.time-ref.time) {
                ref.time=axes.time
                ranges[index]=ref
            }
            return local
        }
        var p=local.projection
        let width=simd_length(p.right)*320,otherWidth=simd_length(second.projection.right)*320
        guard width>35,otherWidth>35 else {return local}
        let now=Range(here:a.x,there:b.x,span:width,otherSpan:otherWidth,time:axes.time)
        guard var ref=ranges[index],(0...0.65).contains(axes.time-ref.time) else {
            ranges[index]=now
            return local
        }
        let dx=(a.x-ref.here)/ref.span
        let otherDX=(b.x-ref.there)/ref.otherSpan
        let travel=abs((otherDX-dx*cos(offset))/sin(offset))
        // Allow for timing jitter and for apparent motion off the optical
        // axis. Bound the total change since the anchor, not the last frame.
        let change=log(width/ref.span)
        let allowed=0.009+0.62*max(0,travel-0.035)
        let span=ref.span*exp(clipped(change,-allowed,allowed))
        if travel>0.25,abs(change)<allowed {
            ref=now
        }
        ref.time=axes.time
        ranges[index]=ref
        p.right *= span/width
        var joints=local.joints
        let length=axes.hip.middle.map{simd_distance($0,a)} ?? simd_length(p.down)*503
        let axial=length/(span*ratio)
        let otherUpright=other.hip.middle.map{abs($0.x-b.x)<0.48*otherWidth} ?? false
        let suspect=abs(log(width/span))>0.17 || (otherUpright && axial<0.70) || axial>1.41
        if local.partial {p.down=unit(p.down)*(span*ratio/503)}
        if suspect && abs(log(axial))>0.18 {
            // Do not let a miniature detection drag the sacrum up to the
            // ribs. Keep raw guide markers separate from accepted joints.
            p.down=unit(p.down)*(span*ratio/503)
            joints["left_hip"]=nil
            joints["right_hip"]=nil
        }
        return TrackingFit(projection:p,joints:joints,yaw:local.yaw,partial:local.partial,
                           bridging:local.bridging,opacity:local.opacity,face:local.face,head:local.head)
    }

    // The atlas uses z up. Every view, including a lone phone after a
    // dropout, must rotate that basis into camera coordinates exactly once.
    private static func pelvis(_ yaw:Float,_ roll:Float,_ pitch:Float)->simd_quatf {
        simd_quatf(angle: -yaw,axis:CameraPoint(0,1,0)) *
            simd_quatf(angle:roll,axis:CameraPoint(0,0,1)) * Bone.rotation(0,0,pitch)
    }
    struct Solution {
        let time:Double
        let offset:Float
        let chest:Float
        let hips:Float
        let hipsObserved:Bool
        let hipRoll:Float
        let levelObserved:Bool
        let chestRoll:Float
        let pitch:Float
        let rock:Float?
        let hipSize:Float

        func project(_ body:inout Trunk,phone:Bool) {
            let delta=phone ? offset:0
            let camera=simd_quatf(angle: -delta,axis:CameraPoint(0,1,0))
            body.chestYaw=chest+delta
            body.hipYaw=hips+delta
            body.hipScale=hipSize
            body.hipRoll=hipRoll
            body.pairedChest=camera*Bone.rotation(chestRoll,chest,pitch)
            body.pairedPelvis=PairedPose.pelvis(body.hipYaw,hipRoll,rock == nil ? pitch*0.45:0)
            body.pelvicRock=rock
        }
    }
    private struct AxisFilter {
        var angle:Float=0
        var speed:Float=0
        var seen:Double?
        var roll:Float=0
        var levelTime:Double?
        mutating func observe(_ first:BodyAxes.Axis,_ second:BodyAxes.Axis,
                              widths:V2,offset:Float,time:Double,reference:Float?=nil,
                              rays:[AxisRay]=[]) {
            let elapsed=time-(seen ?? time)
            let fresh=seen==nil || elapsed>0.42
            let dt=clipped(Float(elapsed),0.004,0.10)
            let prediction=fresh ? (reference ?? angle):angle+speed*dt*0.74
            let a=first.line.map{$0/widths.x}, b=second.line.map{$0/widths.y}
            func wrap(_ x:Float)->Float {atan2(sin(x),cos(x))}
            // For unit vector (x,y,z), the two horizontal projections are
            // x and x*cos(offset)-z*sin(offset). Depth sign comes from the
            // actual phone placement, never from the direction of the face.
            var target:Float
            var quality:Float
            var level:Float?
            if !rays.isEmpty,let fit=Self.solve(a,b,first.quality,second.quality,offset,rays,
                                               prior:fresh ? nil:prediction) {
                target=fit.yaw
                quality=fit.quality
                level=fit.level
            } else if let a,let b {
                let z=(a.x*cos(offset)-b.x)/sin(offset)
                let radius=hypot(a.x,z)
                guard (0.48...1.52).contains(radius) else {return}
                target=atan2(z,a.x)
                quality=min(first.quality,second.quality)
                // A side view often merges the two hip detections and
                // silently reports zero elevation. Prefer the long baseline
                // for roll, while still using both signed x values for yaw.
                let wa=a.x*a.x*first.quality,wb=b.x*b.x*second.quality
                let dy=(a.y*wa+b.y*wb)/(wa+wb)
                if abs(dy)<0.56 {level=atan2(dy,radius)}
            } else if let single=a ?? b, !fresh || reference != nil {
                // A profile baseline is sensitive to yaw even when the
                // other camera never saw both hips. Choose the cosine
                // branch nearest the prediction, or the trunk on acquisition.
                let bias=a == nil ? offset:0
                guard abs(single.y)<0.56,simd_length(single)<1.24 else {return}
                let horizontal=sqrt(1-single.y*single.y)
                let x=acos(clipped(single.x/horizontal,-1,1))
                let plus=wrap(x-bias-prediction),minus=wrap(-x-bias-prediction)
                target=prediction+(abs(plus)<abs(minus) ? plus:minus)
                // Near a frontal view a few pixels of width error imply
                // a large change in yaw. Reduce the gain accordingly.
                let confidence=a == nil ? second.quality:first.quality
                quality=confidence*(0.23+0.46*sin(x))
                if abs(single.x)>0.35 || abs(single.y)>0.055 {level=asin(single.y)}
            } else {return}
            let error=wrap(target-prediction)
            // A detector can swap anatomical labels for an isolated frame.
            // Do not start a high-speed spin on the strength of that frame.
            if !fresh,abs(error)>0.54+3*dt,elapsed<0.16 {return}
            if let level {
                let tau:Float=abs(level-roll)>0.045 ? 0.038:0.082
                roll+=(level-roll)*(fresh ? 1:1-exp(-dt/tau))
                levelTime=time
            } else if let last=levelTime,time-last>0.20 {
                roll*=exp(-dt/0.18)
            }
            if fresh {
                angle=target
                speed=0
            } else {
                let gain=1-exp(-dt/(abs(error)>0.055 ? 0.025:0.052))
                let correction=error*gain*clipped(quality*1.3,0.32,1)
                let step=clipped(prediction-angle+correction,-dt*4.4,dt*4.4)
                angle+=step
                speed+=(step/dt-speed)*(1-exp(-dt/0.095))
            }
            seen=time
        }
        // Weighted least squares in the Mac's horizontal plane. A narrow
        // projection still constrains yaw but says little about roll.
        private static func solve(_ a:V2?,_ b:V2?,_ qa:Float,_ qb:Float,_ offset:Float,
                                  _ extra:[AxisRay],prior:Float?)->(yaw:Float,quality:Float,level:Float?)? {
            var xx:Float=0,xz:Float=0,zz:Float=0,x:Float=0,z:Float=0
            var vertical:Float=0,weight:Float=0
            func add(_ ray:AxisRay) {
                guard abs(ray.x)<1.4,ray.quality>0 else {return}
                let u=cos(ray.offset),v = -sin(ray.offset)
                var w=ray.quality
                if let prior {
                    let error=abs(ray.x-cos(prior+ray.offset))
                    // Resist an anatomical label swap from just one lens.
                    w *= min(1,0.30/max(0.01,error))
                }
                xx+=w*u*u;xz+=w*u*v;zz+=w*v*v
                x+=w*ray.x*u;z+=w*ray.x*v
                if let y=ray.y,abs(y)<0.56 {
                    let strength=w*ray.x*ray.x
                    vertical+=strength*y;weight+=strength
                }
            }
            if let a {add(AxisRay(offset:0,x:a.x,y:a.y,quality:qa))}
            if let b {add(AxisRay(offset:offset,x:b.x,y:b.y,quality:qb))}
            for r in extra {add(r)}
            let det=xx*zz-xz*xz
            guard det>0.075 else {return nil}
            let dx=(x*zz-z*xz)/det,dz=(z*xx-x*xz)/det
            let radius=hypot(dx,dz)
            guard (0.48...1.52).contains(radius) else {return nil}
            return (atan2(dz,dx),min(1,sqrt(det)),weight>0.05 ? atan2(vertical/weight,radius):nil)
        }
    }
    private var chest=AxisFilter(),hips=AxisFilter()
    private var samples=[Float]()
    private var lastPhone:Double?
    private(set) var offset:Float?
    private(set) var latest:Solution?

    // Session-only camera placement. The next new frame pair uses it for
    // both axes. Keep the range anchors and the current motion history.
    mutating func refineOffset(_ angle:Float) {
        guard let old=offset,old*angle>0,abs(sin(angle))>0.72 else {return}
        offset=angle
    }

    mutating func resetMotion() {
        latest=nil;lastPhone=nil
        ranges=[nil,nil]
        chest=AxisFilter();hips=AxisFilter()
    }

    // Use a short consensus in the neutral pose. This only estimates the
    // horizontal separation of the cameras under weak perspective.
    mutating func calibrate(_ a:BodyAxes,_ b:BodyAxes,front:TrackingFit,side:TrackingFit) {
        guard offset==nil,abs(a.time-b.time)<=0.15,b.time != lastPhone,
              !front.bridging,!side.bridging,abs(front.yaw)<0.26,
              abs(side.yaw)>1.05,let left=a.chest.line,
              left.x>0.78*320*simd_length(front.projection.right) else {return}
        let width=320*simd_length(side.projection.right)
        guard width>35 else {return}
        if let lastPhone,b.time-lastPhone>0.40 {samples.removeAll()}
        lastPhone=b.time
        // At true profile the far shoulder may disappear for the entire
        // scan. Use the hip line, then the established profile direction.
        let cosine=b.chest.line.map{$0.x/width} ?? b.hip.line.map{$0.x/(0.54*width)} ?? cos(side.yaw)
        guard abs(cosine)<0.54 else {return}
        let angle=acos(abs(cosine)<0.045 ? 0:cosine)*copysign(1,side.yaw)
        if let last=samples.last,abs(last-angle)>0.24 {samples.removeAll()}
        samples.append(angle)
        if samples.count>=5 {
            offset=samples.sorted()[samples.count/2]
            samples.removeAll()
        }
    }

    func current(_ time:Double)->Solution? {
        guard let latest,abs(time-latest.time)<=0.18 else {return nil}
        return latest
    }

    // The front view can be completely cropped while the phone still
    // observes a pelvis. Advance the same axis history once per phone
    // image, without advertising a two-camera solution during the gap.
    mutating func profileHip(_ b:BodyAxes,width:Float,hipRatio:Float,body:inout Trunk) {
        guard let offset,width>35,b.time != lastPhone else {return}
        latest=nil
        guard b.hip.line != nil,b.time>(hips.seen ?? -.infinity) else {return}
        lastPhone=b.time
        let absent=BodyAxes.Axis(middle:nil,line:nil,quality:0)
        hips.observe(absent,b.hip,widths:V2(repeating:width*hipRatio),offset:offset,
                     time:b.time,reference:body.chestYaw-offset)
        guard hips.seen==b.time else {return}
        let twist=hips.angle+offset-body.chestYaw
        body.hipYaw=body.chestYaw+clipped(atan2(sin(twist),cos(twist)),-1.18,1.18)
        body.hipScale=clipped(hipRatio*320/174,0.86,1.17)
        body.hipRoll=hips.roll
        body.pairedPelvis=Self.pelvis(body.hipYaw,hips.roll,body.pelvicRock == nil ? body.pitch*0.45:0)
    }

    mutating func update(_ a:BodyAxes,_ b:BodyAxes,widths:V2,hipRatio:Float,body:Trunk,
                         extra:SensorEvidence=SensorEvidence()) {
        guard let offset,abs(a.time-b.time)<=0.15,widths.x>35,widths.y>35,
              b.time != lastPhone else {return}
        lastPhone=b.time
        let t=max(a.time,b.time)
        if let latest,t<=latest.time {return}
        chest.observe(a.chest,b.chest,widths:widths,offset:offset,time:t,rays:extra.chest)
        guard let stamp=chest.seen,t-stamp<0.25 else {return}
        hips.observe(a.hip,b.hip,widths:widths*hipRatio,offset:offset,time:t,reference:chest.angle,rays:extra.hips)
        let age=hips.seen.map{Float(t-$0)} ?? .infinity
        // During a complete dropout fade the relative twist, rather than
        // snapping the pelvis to the ribcage or reporting it as measured.
        let twist=hips.angle-chest.angle
        let weight=clipped((0.62-age)/0.36,0,1)
        let pelvis=chest.angle+clipped(atan2(sin(twist),cos(twist)),-1.18,1.18)*weight
        latest=Solution(time:t,offset:offset,chest:chest.angle,hips:pelvis,
                        hipsObserved:age<0.18,hipRoll:hips.roll*weight,
                        levelObserved:hips.levelTime.map{t-$0<0.18} ?? false,
                        chestRoll:body.chestRoll,pitch:body.pitch,rock:body.pelvicRock,
                        hipSize:clipped(hipRatio*320/174,0.86,1.17))
    }
}

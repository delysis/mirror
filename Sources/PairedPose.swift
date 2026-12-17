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
    struct Solution {
        let time:Double
        let offset:Float
        let chest:Float
        let hips:Float
        let hipRoll:Float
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
            body.pairedChest=camera*Bone.rotation(chestRoll,chest,pitch)
            let lift=simd_quatf(angle:hipRoll,axis:CameraPoint(0,0,1))
            body.pairedPelvis=camera*simd_quatf(angle: -hips,axis:CameraPoint(0,1,0)) *
                lift*Bone.rotation(0,0,rock == nil ? pitch*0.45:0)
            body.pelvicRock=rock
        }
    }
    private struct AxisFilter {
        var angle:Float=0
        var speed:Float=0
        var seen:Double?
        var roll:Float=0
        mutating func observe(_ first:BodyAxes.Axis,_ second:BodyAxes.Axis,
                              widths:V2,offset:Float,time:Double) {
            let elapsed=time-(seen ?? time)
            let fresh=seen==nil || elapsed>0.42
            let dt=clipped(Float(elapsed),0.004,0.10)
            let prediction=angle+(fresh ? 0:speed*dt*0.74)
            let a=first.line.map{$0/widths.x}, b=second.line.map{$0/widths.y}
            func wrap(_ x:Float)->Float {atan2(sin(x),cos(x))}
            // For unit vector (x,y,z), the two horizontal projections are
            // x and x*cos(offset)-z*sin(offset). Depth sign comes from the
            // actual phone placement, never from the direction of the face.
            var target:Float
            var quality:Float
            if let a,let b {
                let z=(a.x*cos(offset)-b.x)/sin(offset)
                let radius=hypot(a.x,z)
                guard (0.48...1.52).contains(radius) else {return}
                target=atan2(z,a.x)
                quality=min(first.quality,second.quality)
                let dy=(a.y*first.quality+b.y*second.quality)/(first.quality+second.quality)
                if abs(dy)<0.56 {
                    let tilt=atan2(dy,radius)
                    roll+=(tilt-roll)*(fresh ? 1:1-exp(-dt/0.078))
                }
            } else if let single=a ?? b,let seen,time-seen<0.30 {
                // One projected length admits two angles. Continue on the
                // branch nearest the motion prediction during an occlusion.
                let bias=a == nil ? offset:0
                let x=acos(clipped(single.x,-1,1))
                let plus=wrap(x-bias-prediction),minus=wrap(-x-bias-prediction)
                target=prediction+(abs(plus)<abs(minus) ? plus:minus)
                quality=0.38
            } else {return}
            let error=wrap(target-prediction)
            // A detector can swap anatomical labels for an isolated frame.
            // Do not start a high-speed spin on the strength of that frame.
            if !fresh,abs(error)>0.54+3*dt,elapsed<0.16 {return}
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
    }
    private var chest=AxisFilter(),hips=AxisFilter()
    private var samples=[Float]()
    private var lastPhone:Double?
    private(set) var offset:Float?
    private(set) var latest:Solution?

    mutating func resetMotion() {
        latest=nil;lastPhone=nil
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

    mutating func update(_ a:BodyAxes,_ b:BodyAxes,widths:V2,hipRatio:Float,body:Trunk) {
        guard let offset,abs(a.time-b.time)<=0.15,widths.x>35,widths.y>35,
              b.time != lastPhone else {return}
        lastPhone=b.time
        let t=max(a.time,b.time)
        if let latest,t<=latest.time {return}
        chest.observe(a.chest,b.chest,widths:widths,offset:offset,time:t)
        hips.observe(a.hip,b.hip,widths:widths*hipRatio,offset:offset,time:t)
        guard let stamp=chest.seen,t-stamp<0.25 else {return}
        let pelvis=hips.seen.map{t-$0<0.32} == true ? hips.angle:chest.angle
        latest=Solution(time:t,offset:offset,chest:chest.angle,hips:pelvis,hipRoll:hips.roll,
                        chestRoll:body.chestRoll,pitch:body.pitch,rock:body.pelvicRock,
                        hipSize:clipped(hipRatio*320/174,0.86,1.17))
    }
}

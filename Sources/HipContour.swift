import Foundation
import simd

/// Side-camera estimate of local posterior surface rotation about the hip.
/// Coordinates are posterior-positive and down-positive, in shoulder spans.
/// No front contour, brightness, camera frame or matte enters the baseline.
struct HipContour {
    private struct Sample {
        var back:[Float]
        let yaw:Float
        let torso:Float
        let leg:Float?
        let time:Double

        func radius(_ y:Float)->Float? {
            let index=y*40+22
            guard index>=0,index<44 else {return nil}
            let i=Int(index)
            guard back[i].isFinite,back[i+1].isFinite else {return nil}
            return back[i]+(back[i+1]-back[i])*(index-Float(i))
        }
    }
    private var zero:Sample?
    var calibrated:Bool {zero != nil}
    private var samples=[Sample]()
    private var calibrating=false
    private var time:Double = -.infinity
    private var seen:Double = -.infinity
    private var value:Float=0

    mutating func update(_ f:PoseFrame,_ fit:TrackingFit?,reference:Bool,hipCenter:V2?=nil)->Float? {
        let t=f.time
        guard t.isFinite,t>time else {return nil}
        if reference && !calibrating || f.personCount>1 {self=HipContour()}
        time=t
        calibrating=reference
        guard f.personCount==1,let fit,!fit.bridging,fit.opacity>0.90,
              (1.00...1.98).contains(abs(atan2(sin(fit.yaw),cos(fit.yaw)))),
              let sample=Self.measure(f,fit,hipCenter) else {return nil}
        if reference {
            if let last=samples.last,t-last.time>0.45 || abs(sample.yaw-last.yaw)>0.32 {
                samples.removeAll();zero=nil
            }
            samples.append(sample)
            if samples.count>20 {samples.removeFirst()}
            guard samples.count>=4,t-samples[0].time>=0.17 else {return nil}
            var base=samples[samples.count/2]
            for i in base.back.indices {
                let rows=samples.map{$0.back[i]}.filter{$0.isFinite}.sorted()
                base.back[i]=rows.count*2>=samples.count ? rows[rows.count/2]:.nan
            }
            zero=base
            seen=t
            return nil
        }
        guard let zero,abs(zero.yaw-sample.yaw)<0.35,
              var angle=Self.register(sample,against:zero) else {return nil}
        // A nearly rigid sway about the feet rotates both segments by the
        // same amount. Isolate it only when the leg, torso and outline agree.
        if let leg=sample.leg,let old=zero.leg {
            let sway=leg-old
            if abs(sample.torso-zero.torso-sway)<0.07 && abs(angle-sway)<0.09 {
                angle-=sway
            }
        }
        let dt=t-seen
        if dt>0.35 {value=0}
        seen=t
        let target=abs(angle)<0.027 ? 0:clipped(angle,-0.35,0.35)
        value+=clipped(target-value,-0.18,0.18)*Float(1-exp(-min(dt,0.10)/0.09))
        return value
    }

    private static func measure(_ f:PoseFrame,_ fit:TrackingFit,_ hipCenter:V2?)->Sample? {
        let p=fit.projection,span=simd_length(p.right)*320
        guard span>=54,span<=Float(f.height) else {return nil}
        let size=V2(Float(f.width),Float(f.height))
        let yaw=atan2(sin(fit.yaw),cos(fit.yaw))
        let facing:Float=yaw>0 ? 1:-1
        func point(_ name:String)->V2? {
            guard let j=f.joints[name],j.confidence>=0.29,
                  (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return V2(Float(j.x),Float(j.y))*size
        }
        func middle(_ name:String)->V2? {
            let l=point("left_"+name),r=point("right_"+name)
            if let l,let r {return (l+r)*0.5}
            return l ?? r
        }
        let projected=p.at(0,811)
        let hip=hipCenter ?? middle("hip") ?? point("root") ?? projected
        guard simd_distance(hip,projected)<span*0.46,
              (0.95...2.21).contains((hip.y-p.origin.y)/span) else {return nil}
        let torso=atan2((p.origin.x-hip.x)*facing,hip.y-p.origin.y)
        let leg=middle("ankle").flatMap { ankle -> Float? in
            guard (1.6...3.3).contains((ankle.y-hip.y)/span) else {return nil}
            return atan2((hip.x-ankle.x)*facing,ankle.y-hip.y)
        }
        return Silhouette.read(f.mask,size:size) { mask -> Sample? in
            guard let mask,span*min(mask.scale.x,mask.scale.y)>=18 else {return nil}
            let across=V2(-facing*span,0)
            var rows=[Float]()
            for i in -22...22 {
                let at=hip+V2(0,Float(i)*0.025*span)
                if let x=mask.edge(from:at,along:across,limit:0.81),(0.09...0.77).contains(x) {
                    rows.append(x)
                } else {rows.append(.nan)}
            }
            // Low-resolution person mattes have stair steps and tiny holes.
            // Smooth locally without inventing support outside the frame.
            var back=rows
            for i in 1..<rows.count-1 {
                let a=rows[i-1],b=rows[i],c=rows[i+1]
                if a.isFinite && c.isFinite && abs(a-c)<0.13 {
                    back[i]=b.isFinite && abs(b-(a+c)*0.5)<0.08 ? (a+2*b+c)*0.25:(a+c)*0.5
                }
            }
            guard back[10...18].filter({$0.isFinite}).count>=6,
                  back[23...30].filter({$0.isFinite}).count>=5 else {return nil}
            return Sample(back:back,yaw:yaw,torso:torso,leg:leg,time:f.time)
        }
    }

    // Undo candidate rotations about the hip. A forward rock raises the
    // posterior surface. Compare high and low rows after compensating for
    // their vertical displacement. Trim local occlusions and a common lateral
    // offset, so a small error in the hip center does not become rotation.
    private static func register(_ current:Sample,against base:Sample)->Float? {
        var best:Float=0,loss=Float.infinity,neutral=Float.infinity
        for i in -21...21 {
            let angle=Float(i)*0.02,c=cos(angle),s=sin(angle)
            var offsets=[Float]()
            var high=0,low=0
            for j in 10...31 {
                let x=current.back[j],y=Float(j-22)*0.025
                guard x.isFinite,let r=base.radius(x*s+y*c) else {continue}
                offsets.append(x*c-y*s-r)
                if j<=17 {high+=1}
                if j>=24 {low+=1}
            }
            guard offsets.count>=17,high>=5,low>=4 else {continue}
            offsets.sort()
            let shift=offsets[offsets.count/2]
            guard abs(shift)<0.135 else {continue}
            var error:Float=0
            for dx in offsets {
                let d=dx-shift
                error+=min(d*d,0.055*0.055)
            }
            error=error/Float(offsets.count)+0.008*shift*shift
            if i==0 {neutral=error}
            if error<loss {best=angle;loss=error}
        }
        guard loss<0.031*0.031,abs(best)<0.415 else {return nil}
        return neutral-loss<0.00003 ? 0:best
    }
}

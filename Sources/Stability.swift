import Foundation
import simd

/// One per camera. Log projected span is a relative inverse-depth estimate.
/// This layer sees the raw landmarks too, before the fitted skeleton has
/// replaced any of them. It never advances on redraws or learns from a hold.
struct Stability {
    private struct State {
        var size:V2
        var time:Double
        var logSpan:Float
        var rate:Float
        var center:V2
        var clippedHip:V2?
        var height:Float
    }
    private var prior:State?
    private struct Reference {
        let span,eyes,shoulders:Float
    }
    // Face landmarks and body landmarks have different eye baselines.
    // A switch between them must not reset the range to a moving shoulder.
    private var faceReference:Reference?
    private var poseReference:Reference?
    private var lastRange:Double = -.infinity
    private var raisedUntil:Double = -.infinity
    private(set) var confirmedCrop=false

    // Both shoulder width and shoulder-to-hip height change during a reach.
    // Remember independent lengths from before the shoulder girdle moved.
    private struct LiftReference {
        let span,yaw:Float
        let eyes,poseEyes,box,eyeToHip,eyeToNeck,neckToHip,eyeToShoulder:Float?

        func estimate(from ref:LiftReference)->(span:Float,elevated:Bool)? {
            guard abs(yaw-ref.yaw)<0.40 else {return nil}
            func change(_ key:KeyPath<LiftReference,Float?>)->Float? {
                guard let a=ref[keyPath:key],let b=self[keyPath:key],min(a,b)>9 else {return nil}
                return log(b/a)
            }
            // Require corroboration from a separate baseline. In profile
            // the eye pair overlaps, but the long axis is still visible.
            let face=change(\.eyes) ?? change(\.poseEyes),head=change(\.box)
            let distance:Float
            if let body=change(\.eyeToHip) {
                guard let other=face ?? head ?? change(\.neckToHip),abs(body-other)<0.10 else {return nil}
                distance=body
            } else if let face,let head,abs(face-head)<0.06 {
                // A virtual neck joint can follow the shoulders upward too.
                distance=face
            } else {
                guard let other=face ?? head,let neck=change(\.eyeToNeck),abs(neck-other)<0.06 else {return nil}
                distance=neck
            }
            let elevated=change(\.eyeToShoulder).map{$0<distance-0.07} ?? false
            return (ref.span+distance,elevated)
        }
    }
    private var lift:LiftReference?

    // The paired or depth solve may reject an apparently coherent monocular
    // estimate. Keep the accepted projection as the next prediction. Otherwise
    // the first detector gap reveals an entirely different, hidden scale.
    mutating func accept(_ fit:TrackingFit,at time:Double) {
        guard !fit.bridging,var p=prior,p.time==time else {return}
        let q=fit.projection
        let span=simd_length(q.right)*320, height=simd_length(q.down)*503
        guard span.isFinite,span>12,height.isFinite,height>1 else {return}
        let accepted=log(span)
        if abs(accepted-p.logSpan)>0.001 {p.rate=0}
        p.logSpan=accepted
        p.height=height
        prior=p
    }

    mutating func update(_ f:PoseFrame,fit:TrackingFit?,shape:ScanShape?,side:Bool,subject:CrowdPose?=nil)->TrackingFit? {
        confirmedCrop=false
        guard f.personCount<=1,f.time.isFinite else {self=Stability();return nil}
        let size=V2(Float(f.width),Float(f.height))
        // A contiguous silhouette can outlive the detector's joint labels.
        // It can carry an existing projection, never create a new one.
        if let p=prior,p.size != size || f.time-p.time>0.50 || f.time<p.time {self=Stability()}
        guard let fit else {return nil}
        var q=fit.projection
        let raw=simd_length(q.right)*320
        let height=simd_length(q.down)*503
        guard raw.isFinite,raw>12,height.isFinite,height>1,
              q.origin.x.isFinite,q.origin.y.isFinite,fit.yaw.isFinite else {return nil}
        // A moving waist corroborates chest travel even where the projected
        // shoulders are too narrow for the ordinary frontal scale check.
        let m=PoseMap(frameSize:size,joints:f.joints)
        let anchored:Bool = {
            guard f.personCount==1 else {return false}
            let l=m.joint("left_shoulder",0.4),r=m.joint("right_shoulder",0.4)
            let neck=m.joint("neck",0.4)
            let a=m.joint("left_hip",0.4),b=m.joint("right_hip",0.4)
            let single=(l ?? r).map {simd_distance($0,q.at((l != nil ? 160:-160)*cos(fit.yaw),1315))<0.25*raw} ?? false
            if let a,let b {
                guard simd_distance((a+b)*0.5,q.at(0,812))<0.33*raw else {return false}
                if let l,let r {
                    guard subject != nil || (f.subjectID != nil && raw<0.10*min(size.x,size.y)) else {return false}
                    return simd_distance((l+r)*0.5,q.origin)<0.30*raw
                }
                guard subject != nil else {return false}
                if let neck {return simd_distance(neck,q.origin)<0.26*raw}
                return single
            }
            guard let subject else {return false}
            // When one hip is occluded, validate the root against both
            // the predicted pelvis and the remaining socket. The socket
            // itself is not a center and can change sides between frames.
            if let socket=a ?? b,let root=m.joint("root",0.48),
               simd_distance(socket-root,q.right*((a != nil ? 88:-88)*cos(fit.yaw)))<0.20*raw {
                let delta=(root-q.origin)/raw
                guard (0.86...2.05).contains(simd_dot(delta,unit(q.down))),
                      abs(simd_dot(delta,unit(q.right)))<0.26 else {return false}
                if let l,let r {return simd_distance((l+r)*0.5,q.origin)<0.24*raw}
                return single
            }
            // Without waist evidence require both upper landmarks on a
            // short-lived match. This branch cannot acquire a new body.
            guard a==nil,b==nil,let neck,simd_distance(neck,q.origin)<0.17*raw else {return false}
            if l != nil,let r {
                // A close shoulder pair and neck can keep a recently
                // measured torso visible even if both hips are obscured.
                guard let prior,f.time-prior.time<=0.15 else {return false}
                return single && simd_distance(r,q.at(-160*cos(fit.yaw),1315))<0.25*raw
            }
            return subject.partialMatch && single
        }()
        let held=(fit.bridging && !anchored) || f.personCount != 1
        func point(_ key:String)->V2? {held ? nil:m.joint(key,0.4)}
        let profile=side && abs(fit.yaw)>1.05
        func center(_ a:V2?,_ b:V2?,fallback:String)->V2? {
            if let a,let b {return (a+b)*0.5}
            return profile ? a ?? b ?? point(fallback):nil
        }
        let left=point("left_shoulder"),right=point("right_shoulder")
        let shoulder=center(left,right,fallback:"neck")
        let lh=point("left_hip"),rh=point("right_hip")
        let hip=center(lh,rh,fallback:"root")
        let ratio=shape?.torsoLength.flatMap{(1.0...2.2).contains($0) ? $0:nil} ?? 503/320
        var measured:Float?
        if let hip,let shoulder,simd_distance(hip,shoulder)>45 {
            measured=simd_distance(hip,shoulder)
        }
        // A forward bend shortens the projected front torso. In profile it
        // is shoulder separation that collapses. Never average the two blindly.
        var target=log(raw)
        var supported=false
        if profile,let measured {
            let axial=log(measured/ratio)
            if abs(target-axial)>0.16 {target=axial}
            supported=true
        } else if abs(fit.yaw)<0.59,let left,let right,left.x-right.x>24 {
            let width=simd_distance(left,right)/cos(fit.yaw)
            let across=log(width)
            let agrees=measured.map{abs(log($0/(ratio*width)))<0.14} ?? false
            supported=agrees || abs(target-across)<0.11
            if agrees,abs(target-across)>0.14 {
                target=across
            } else if abs(fit.yaw)<0.36,target>across+0.15 {
                // Both hips can leave the image on approach. A face filling
                // the camera cannot push both clavicles outside the shoulders.
                target=across+0.07
            }
        }
        // Both acromia can move inward on an overhead reach. Check two
        // lengths independent of that gap before accepting a smaller body.
        if !side,abs(fit.yaw)<0.65,let measured,let lh,let rh,let scale=shape?.hipSpan,
           let shoulder,let hip,hip.y-shoulder.y>0.88*measured,lh.x>rh.x {
            let axial=measured/ratio
            let pelvic=simd_distance(lh,rh)/scale
            if abs(pelvic-axial)<0.19*axial,raw<axial*0.90 {
                let vote=log(0.58*axial+0.42*pelvic)
                let continuous=prior.map{abs($0.logSpan-vote)<0.13} ?? false
                target=continuous ? vote:log(axial)
                supported=true
            }
        }
        // In a laptop crop the fit and shoulder gap may both come from
        // the same two points. A raised arm can shift them for seconds.
        // Confirm a distance change against the rigid upper face. Neither
        // eye spacing nor shoulder motion alone can drive a zoom.
        var fixed=held
        if !held {
            let span=prior.map{exp($0.logSpan)} ?? raw
            for (name,p) in [("left_",left),("right_",right)] {
                guard let p else {continue}
                if let e=point(name+"elbow"),e.y<p.y+0.48*span {
                    raisedUntil=f.time+0.36
                } else if let w=point(name+"wrist"),w.y<p.y-0.12*span {
                    raisedUntil=f.time+0.36
                }
            }
            let yaw=f.face?.yaw ?? f.head?.yaw ?? 0
            let l=point("left_eye"),r=point("right_eye"),neck=point("neck")
            let eye=f.face.map{($0.leftEye+$0.rightEye)*0.5} ?? center(l,r,fallback:"nose")
            let face=abs(yaw)<0.66 ? f.face.map{simd_distance($0.leftEye,$0.rightEye)/cos(yaw)}:nil
            let pose=abs(yaw)<0.66 ? l.flatMap { a in r.map{simd_distance(a,$0)/cos(yaw)} }:nil
            func length(_ a:V2?,_ b:V2?)->Float? {
                guard let a,let b else {return nil}
                return simd_distance(a,b)
            }
            let sample=LiftReference(span:log(span),yaw:fit.yaw,eyes:face,poseEyes:pose,box:f.head?.size.y,
                eyeToHip:length(eye,hip),eyeToNeck:length(eye,neck),neckToHip:length(neck,hip),
                eyeToShoulder:length(eye,shoulder))
            let range=lift.flatMap{sample.estimate(from:$0)}
            // Once overhead, elbow and wrist can both leave the crop.
            let raised=f.time<raisedUntil || (raisedUntil.isFinite && range?.elevated==true)
            let cropped=measured==nil
            if !side,cropped && (raised || f.time-lastRange<0.45) {fixed=true}
            if !side,let left,let right,abs(fit.yaw)<0.62,abs(yaw)<0.66 {
                let width=simd_distance(left,right)/cos(fit.yaw)
                func anchor(_ eyes:Float?,_ saved:Reference?)->Reference? {
                    guard let eyes,eyes>9,width>42,!raised,(!cropped || saved==nil) else {return saved}
                    return Reference(span:log(span),eyes:eyes,shoulders:width)
                }
                faceReference=anchor(face,faceReference)
                poseReference=anchor(pose,poseReference)
                if width>42 {
                    let dense=(face ?? 0)>9 && faceReference != nil
                    if cropped,let old=prior,let ref=dense ? faceReference:poseReference,
                       let eyes=dense ? face:pose,eyes>9 {
                        lastRange=f.time
                        let eye=ref.span+log(eyes/ref.eyes)
                        let across=ref.span+log(width/ref.shoulders)
                        // Limit the proposed move to the interval supported
                        // by *both* measurements relative to the same anchor.
                        let low=min(old.logSpan,max(eye,across))
                        let high=max(old.logSpan,min(eye,across))
                        // A disappearing profile baseline can leave the paired
                        // width at the previous distance. Two independent
                        // lengths still measure the change from the same scan.
                        if abs(eye-across)<0.08 {
                            target=across
                            supported=true
                            confirmedCrop=true
                        }
                        target=clipped(target,low,high)
                        fixed=target==old.logSpan
                    } else if (face ?? 0)>9 || (pose ?? 0)>9 {lastRange=f.time}
                }
            }
            if !raised {
                lift=sample
                raisedUntil = -.infinity
            } else if let range {
                target=range.span
                confirmedCrop=false
                fixed=false
                supported=true
            }
        }
        var rate:Float=0
        var axialHeight=height
        var clippedHip:V2?
        if let old=prior {
            let dt=Float(f.time-old.time)
            guard dt>0 else {return nil}
            let step=min(0.10,dt)
            let predicted=old.logSpan+old.rate*step*exp(-step/0.16)
            let innovation=target-predicted
            let tau:Float = supported ? (abs(innovation)>0.022 ? 0.020:0.054):0.10
            let maximum=step*(supported ? 1.55:0.69)
            let delta=fixed ? 0:clipped(predicted-old.logSpan+innovation*(1-exp(-step/tau)),-maximum,maximum)
            target=old.logSpan+delta
            if !fixed {rate=old.rate+(delta/dt-old.rate)*(1-exp(-step/0.084))}

            let travel=q.origin-old.center
            // Group members can be absent while the stream keeps running.
            // A solid return gets the distance budget for the elapsed time,
            // capped by prior expiry above. Keep zoom, weak crops and holds
            // on the short step so they cannot spend the gap as motion.
            let full = !held && (subject?.partialMatch == false || (subject == nil && anchored))
            let span=exp(old.logSpan)
            let centerRate:Float=supported || anchored ? 4.5:2.6
            var limit=span*(full ? dt:step)*centerRate
            if full,let subject,subject.recoveredAfter>0 {
                // A bad first return may have put the center on a neighbor.
                // Move back within a third of a width, preserving the speed
                // bound since the last trusted match. Never spend this time
                // on zoom, or project an unobserved point.
                let catchUp=max(span*0.10*centerRate,simd_length(travel)-span/3)
                limit=max(limit,min(catchUp,span*Float(subject.recoveredAfter)*centerRate))
            }
            // A small guest walking across the image can outrun the
            // shoulder-relative speed limit. Require two clipped samples
            // and independent progress of the raw pelvis along the lag.
            if full,anchored,let hip=hip ?? point("root"),simd_length(travel)>limit {
                if let priorHip=old.clippedHip,simd_dot(travel,hip-priorHip)>span*0.04*simd_length(travel) {
                    let catchUp=simd_length(travel)-span/4
                    limit=max(limit,min(catchUp,span*0.60))
                }
                clippedHip=hip
            }
            q.origin=old.center+travel*min(1,limit/max(0.001,simd_length(travel)))
            // Preserve measured foreshortening. Limit independent vertical
            // jumps when the fit switches to a predicted or cropped torso.
            let bound=step*(measured != nil ? 3.2:1.3)
            if !side && measured==nil {
                // The inferred vertical axis carries no new observation.
                axialHeight=old.height*exp(delta)
            } else {
                axialHeight=held ? old.height:old.height*exp(clipped(log(height/old.height),-bound,bound))
            }
        }
        let span=exp(target)
        if let measured,abs(height-measured)>0.22*measured,
           abs(log(measured/(span*ratio)))<0.16 {
            axialHeight=measured
        }
        if !held {
            prior=State(size:size,time:f.time,logSpan:target,rate:rate,center:q.origin,clippedHip:clippedHip,height:axialHeight)
        } else if let old=prior,Silhouette.read(f.mask,size:size,{ $0?.inside(q.origin)==true }) {
            prior=State(size:size,time:f.time,logSpan:old.logSpan,rate:0,center:q.origin,height:old.height)
        }
        q.right *= span/raw
        q.down *= axialHeight/height
        return TrackingFit(projection:q,joints:fit.joints,yaw:fit.yaw,partial:fit.partial,
                           bridging:fit.bridging && !anchored,opacity:fit.opacity,face:fit.face,head:fit.head)
    }
}

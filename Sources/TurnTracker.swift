import Foundation
import CoreVideo
import simd

struct TrackingFit {
    /// Right is the recovered *frontal* basis. The renderer applies yaw once.
    let projection:Projection
    let joints:[String:Landmark]
    let yaw:Float
    let partial:Bool
    let bridging:Bool
    let opacity:Float
    let face:FaceFit?
    let head:HeadBox?
}

/// Temporal weak-perspective fit. Measure the magnitude of a turn with the
/// shoulders against independent scale cues. Resolve its sign from the motion
/// of the chest, the near side, and (as a fallback) the current facial pose.
/// Head yaw alone must never drag the sternum through a turn.
struct TurnTracker {
    private struct Tracked {
        var pose:TrackingFit
        let size:V2
        let time:Double
        var seen:Double
        var identified:Double
        var fullTime:Double
        var faceTime:Double
        var headTime:Double
        var limbTime:[String:Double]
        var frontalSpan:Float
        var aspect:Float?
        var headRatio:Float?
        var orbitalRatio:Float?
        var noseRatio:Float?
        var pairedRatio:Float
        var neckOffset:V2?
        var shirtRatio:Float?
        var capDepth:Float?
        var turn:Polarity
        var frontalGlance:Float
        var texture:GarmentTexture?
    }
    private var previous:Tracked?
    mutating func reset() {previous = nil}

    fileprivate struct Frame {
        let frame:PoseFrame
        let size:V2
        func point(_ key:String, _ minimum:Double = 0.28) -> V2? {
            guard let j = frame.joints[key], j.confidence >= minimum,
                  (0...1).contains(j.x), (0...1).contains(j.y) else {return nil}
            return V2(Float(j.x),Float(j.y))*size
        }
        // A smile can move both lips with the jaw closed. Neither lip nor
        // the chin is a rigid reference for shoulder spacing.
        var expressive:Bool {
            guard let face=frame.face else {return false}
            if max(face.gape,face.lipGap)>4 {return true}
            guard let a=face.anchors else {return false}
            return simd_distance(a.upperLip,a.lowerLip)>0.085*simd_distance(face.leftEye,face.rightEye)
        }
        var orbits:Float? {
            guard let face=frame.face,abs(face.yaw)<1.07,abs(face.pitch)<0.54 else {return nil}
            let distance=simd_distance(face.leftEye,face.rightEye)
            guard distance>7 else {return nil}
            return distance/cos(face.yaw)
        }
        var nasalHeight:Float? {
            guard let face=frame.face,let anchors=face.anchors,
                  abs(face.yaw)<1.22,abs(face.pitch)<0.47 else {return nil}
            let axis=face.leftEye-face.rightEye
            guard simd_length(axis)>6 else {return nil}
            let normal=perpendicular(unit(axis))
            // Use the nasal ridge, including its out-of-plane component
            // from the same rest anchors as the cranial fit.
            let d=simd_dot(anchors.nose-anchors.root,normal)
            let height=d/(cos(face.pitch)+0.71*sin(face.pitch))
            return height>8 && height.isFinite ? height:nil
        }
        func skullScale(orbitalRatio:Float?,noseRatio:Float?) -> Float? {
            var distances=[Float]()
            if let ratio=orbitalRatio,ratio>0.085,let orbits {
                distances.append(orbits/ratio)
            }
            if let ratio=noseRatio,ratio>0.054,let nasalHeight {
                distances.append(nasalHeight/ratio)
            }
            guard let first=distances.first else {return nil}
            if distances.count==1 {return first}
            let other=distances[1]
            // At a steep angle a small error in the eye line is amplified.
            if abs(other-first)>0.14*first {return nil}
            return abs(frame.face?.yaw ?? 0)>0.65 ? other*0.67+first*0.33:(other+first)*0.5
        }
        func facing(_ u:V2, span:Float) -> Float {
            if let a = frame.face?.yaw ?? frame.head?.yaw {return abs(a)>0.25 ? a:0}
            guard let n = point("nose") else {return 0}
            let l = point("left_ear"), r = point("right_ear")
            if let l, let r {
                let dx = simd_dot(n-(l+r)*0.5,u)/span
                return abs(dx)>0.054 ? clipped(dx*5,-1.5,1.5):0
            }
            // A single ear is offset by half a head even when facing forward.
            // Require a displaced nose relative to the eyes as well, or an
            // occluded far eye. Missing an ear alone supplies no direction.
            if let ear = l ?? r, let eye = point(l == nil ? "right_eye":"left_eye") {
                let side:Float = l == nil ? 1:-1
                let dx = simd_dot(n-ear,u)*side/span
                let far = point(l == nil ? "left_eye":"right_eye")
                let displaced = far.map {simd_dot(n-(eye+$0)*0.5,u)*side>0.026*span} ?? true
                if displaced, dx>0.225, simd_dot(n-eye,u)*side>0.047*span {return side}
            }
            return 0
        }
        // Width loses its sign on projection. With positive yaw the anatomical
        // right shoulder is nearer. Require a second same-side cue before
        // treating a confidence difference as proof of the visible side.
        func nearSide() -> Float {
            func contrast(_ part:String) -> Double {
                let r = frame.joints["right_"+part]?.confidence ?? 0
                let l = frame.joints["left_"+part]?.confidence ?? 0
                return r-l
            }
            let d = contrast("shoulder")
            guard abs(d)>0.16 else {return 0}
            let sign:Float = d>0 ? 1:-1
            let confirmed = ["hip","elbow","wrist"].contains {contrast($0)*Double(sign)>0.14}
            if confirmed {return sign}
            return abs(d)>0.55 ? 0.6*sign:0
        }

        // Both projected knees must bend to the same side of the
        // hip-to-ankle lines. The result survives a left/right swap.
        func kneeDirection(left:V2,right:V2,span:Float,confidence:Double) -> Float? {
            func bend(_ prefix:String,_ socket:V2) -> Float {
                guard let knee=point(prefix+"knee",confidence),
                      let ankle=point(prefix+"ankle",confidence) else {return 0}
                let leg=ankle-socket
                let length2=simd_length_squared(leg)
                guard length2>span*span else {return 0}
                return simd_dot(knee-socket,-perpendicular(leg))/length2
            }
            let l=bend("left_",left),r=bend("right_",right)
            guard min(abs(l),abs(r))>0.05,l*r>0 else {return nil}
            return copysign(1,l)
        }

        // If a whole side disappears there are no paired lengths.
        // A forward knee and a backward elbow can still agree. Allow
        // for sideways splay of a full thigh projected onto the image.
        func bendDirection(left:Bool,span:Float,axis:V2,across:Float)->Float? {
            let seen=left ? "left_":"right_",hidden=left ? "right_":"left_"
            guard ["elbow","wrist","knee","ankle"].allSatisfy({point(hidden+$0)==nil}),
                  let s=point(seen+"shoulder",0.45),let e=point(seen+"elbow",0.45),let w=point(seen+"wrist",0.45),
                  let h=point(seen+"hip",0.45),let k=point(seen+"knee",0.45),let a=point(seen+"ankle",0.45),
                  (0.60...1.90).contains(simd_distance(h,k)/span),(0.60...1.90).contains(simd_distance(k,a)/span),
                  (0.45...1.45).contains(simd_distance(s,e)/span),(0.45...1.45).contains(simd_distance(e,w)/span),
                  min(a.y-h.y,w.y-s.y)>0.8*span else {return nil}
            let knee=simd_dot(k-0.5*(h+a),axis)/span
            let elbow=simd_dot(e-0.5*(s+w),axis)/span
            guard abs(knee)>0.18+abs(across)*1.3,abs(elbow)>0.10,knee*elbow<0 else {return nil}
            return copysign(1,knee)
        }

        // With both near-side torso landmarks hidden, visibility alone
        // can reverse a turn. Check for perspective enlargement on two
        // separate pairs of bones. A flexing limb can fake one cue.
        func limbPerspective(span:Float) -> V2? {
            func contrast(_ top:String,_ bottom:String) -> Float? {
                guard let l=point("left_"+top),let r=point("right_"+top),
                      let a=point("left_"+bottom),let b=point("right_"+bottom) else {return nil}
                let left=a-l,right=b-r
                let x=simd_length(left),y=simd_length(right)
                guard min(x,y)>0.33*span,max(x,y)<1.95*span else {return nil}
                return clipped(2*(y-x)/(x+y),-0.18,0.18)
            }
            guard let arm=contrast("elbow","wrist"),let leg=contrast("knee","ankle") else {return nil}
            return V2(arm,leg)
        }
    }

    /// Positive = anterior anatomy moves towards larger *camera* x. The lock
    /// lasts one excursion from front. It has no permanent handedness. A new
    /// body cue can repair a wrong initial guess, but an independent head turn
    /// cannot reverse an already established profile.
    private struct Polarity {
        var sign:Float = 0
        private var candidate:Float = 0
        private var since:Double = 0
        private var fromBody = false
        private var narrowest:Float = 1
        mutating func resolve(time:Double, ratio:Float?, head:Float, near:Float,
                              motion:Float) {
            let width = ratio ?? narrowest
            let deepening = width < narrowest-0.006
            narrowest = min(narrowest,width)
            let strongSide = abs(near)>0.9 || near*head>0
            let body = motion != 0 ? motion : strongSide ? near:0
            let evidence = body != 0 ? body : head != 0 ? head:near
            let next:Float = evidence>0 ? 1:evidence<0 ? -1:0
            if next == 0 || next == sign {
                candidate = 0
                if body != 0 {fromBody = true}
                return
            }
            // A brief detection swap is common exactly at occlusion.
            let reconsider = body != 0 && (!fromBody || body*head>0 || motion != 0)
            let advancing = !fromBody && deepening && width>0.44 && abs(head)>0.34
            guard sign == 0 || reconsider || advancing else {candidate=0;return}
            if candidate != next {candidate=next;since=time}
            let delay:Double = sign == 0 ? (body != 0 ? 0.025:0.050) : (fromBody ? 0.15:0.09)
            if time-since >= delay {
                sign=next
                fromBody=body != 0
                candidate=0
            }
        }
    }

    /// Sparse signed horizontal gradients at four levels of the chest or waist. A
    /// seam or an asymmetric print travels with the anterior surface relative
    /// to the joint midpoint, even when the eyes stay on the screen. Keep
    /// only this transient descriptor from the last frontal view, never video.
    struct GarmentTexture {
        let rows:[[Float]]
        static func sample(_ f:PoseFrame,center:V2,axis:V2,span:Float) -> GarmentTexture? {
            let b=f.pixelBuffer
            guard span>68, CVPixelBufferGetPixelFormatType(b)==kCVPixelFormatType_32BGRA,
                  CVPixelBufferLockBaseAddress(b,.readOnly)==kCVReturnSuccess else {return nil}
            defer {CVPixelBufferUnlockBaseAddress(b,.readOnly)}
            guard let ptr=CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to:UInt8.self) else {return nil}
            let w=f.width, h=f.height, stride=CVPixelBufferGetBytesPerRow(b)
            var rows=[[Float]]()
            for level:Float in [0.085,0.16,0.24,0.33] {
                let mid=center+perpendicular(axis)*(level*span)
                var values=[Float]()
                for x in -33...33 {
                    let at=mid+axis*(Float(x)*span/80)
                    let i=Int(at.x.rounded()),j=Int(at.y.rounded())
                    guard i>=0,i<w,j>=1,j<h-1 else {break}
                    let k=j*stride+4*i
                    let y=Int(ptr[k])+2*Int(ptr[k+1])+Int(ptr[k+2])
                    let neighbors=Int(ptr[k-stride+1])+Int(ptr[k+stride+1])
                    values.append(Float(y+neighbors)/6)
                }
                guard values.count==67 else {rows.append([]);continue}
                let gradient=(0..<65).map {values[$0+2]-values[$0]}
                rows.append(gradient)
            }
            return rows.filter{!$0.isEmpty}.count >= 2 ? GarmentTexture(rows:rows):nil
        }
        var hasDetail:Bool {
            var usable=0
            for row in rows where !row.isEmpty {
                var energy:Float=0
                for i in 19...45 {energy += row[i]*row[i]}
                if energy>1850 {usable+=1}
            }
            return usable>=2
        }
        func displacement(to current:GarmentTexture,compression:Float) -> Float {
            var votes=[Int]()
            // Search in body-relative coordinates and compensate for the
            // shrinking projected width of the same patch. Reject flat rows,
            // periodic patterns and equally good matches on opposite sides.
            let indices=(-13...13).map{Int((Float($0)*compression).rounded())}
            for (a,b) in zip(rows,current.rows) where !a.isEmpty && !b.isEmpty {
                var energy:Float=0
                for i in 19...45 {energy += a[i]*a[i]}
                guard energy>1850 else {continue}
                var peaks=[Float](repeating:0,count:3)
                for dx in -17...17 {
                    var cross:Float=0, norm:Float=0
                    for i in 0...26 {
                        let x=b[32+indices[i]+dx]
                        norm += x*x
                        cross += x*a[19+i]
                    }
                    guard norm>1300 else {continue}
                    let score=cross/sqrt(norm*energy)
                    let group=dx < -3 ? 0:dx > 3 ? 2:1
                    if score>peaks[group] {peaks[group]=score}
                }
                guard max(peaks[0],peaks[2])>0.69, abs(peaks[2]-peaks[0])>0.18,
                      max(peaks[0],peaks[2])>peaks[1]+0.055 else {continue}
                votes.append(peaks[2]>peaks[0] ? 1:-1)
            }
            let total=votes.reduce(0,+)
            return abs(total)>=2 ? (total>0 ? 1:-1):0
        }
    }

    /// Measurements from connected runs across the predicted upper chest.
    /// Pure background, a frame-filling mask, and detached slivers all fail.
    fileprivate struct Chest {
        let center:V2
        let width:Float
        // Distance from the shoulder midpoint to the top of the shirt.
        // Positive means that the cap was above the initial sample line.
        let level:Float?
        let slope:Float?
        func midpoint(_ axis:V2,_ span:Float,_ inset:Float) -> V2? {
            guard let level else {return nil}
            return center+perpendicular(axis)*(inset*span-level)
        }
        // Once the body and face detectors have both gone silent, a
        // single foreground rectangle is insufficient. A live head shape,
        // neck and chest still form three connected measurements in profile.
        func supportsProfile(_ m:Silhouette?,at base:V2,across:V2) -> Bool {
            guard let m else {return false}
            let down=perpendicular(across), span=simd_length(across)
            var seed=base, valid=0
            for k:Float in [0.19,0.29,0.39,0.50,0.59] {
                let row=seed-down*k
                guard let a=m.edge(from:row,along:-across,limit:0.77),
                      let b=m.edge(from:row,along:across,limit:0.77),
                      (0.16...0.87).contains(a+b), abs(b-a)<0.38 else {return false}
                seed+=across*((b-a)*0.5)
                if (a+b)*span<width*0.91 {valid+=1}
            }
            return valid>=3
        }
        static func sample(_ m:Silhouette?, at o:V2, across:V2) -> Chest? {
            guard let m else {return nil}
            let normal = perpendicular(across)
            func median(_ values:[Float])->Float {
                let a=values.sorted()
                return (a[a.count/2]+a[(a.count-1)/2])*0.5
            }
            var widths = [Float](), shifts = [Float]()
            for t:Float in [0.015,0.070,0.13,0.20,0.265] {
                let p = o + normal*t
                guard let left = m.edge(from:p,along:-across,limit:1.22),
                      let right = m.edge(from:p,along:across,limit:1.22),
                      (0.38...1.91).contains(left+right) else {continue}
                widths.append(left+right)
                shifts.append((right-left)*0.5)
            }
            guard widths.count>=2 else {return nil}
            let shift = clipped(median(shifts),-0.49,0.49)
            let center = o+across*shift
            let span = simd_length(across)
            let breadth = median(widths)
            // Four shafts on each side survive stray hairs, an ear or a
            // single bad segmentation row. This measurement is independent
            // of head movement and remains usable at a tight desk crop.
            func cap(_ sign:Float) -> Float? {
                var heights=[Float]()
                for k:Float in [0.295,0.325,0.355,0.385] {
                    let line = center + across*(sign*clipped(breadth*k,0.215,0.565))
                    for level:Float in [0.115,0.045,0.225] {
                        let seed=line+normal*level
                        guard let t=m.edge(from:seed,along:-normal,limit:0.64) else {continue}
                        if (-0.16...0.42).contains(t-level) {heights.append(t-level)}
                        break
                    }
                }
                guard heights.count>=2 else {return nil}
                let value=median(heights)
                return median(heights.map{abs($0-value)})<0.065 ? value:nil
            }
            var level:Float?,slope:Float?
            if let right=cap(-1),let left=cap(1),abs(right-left)<0.31 {
                level=(left+right)*span*0.5
                slope=(right-left)/max(0.46,breadth*0.68)
            }
            return Chest(center:center,width:breadth*span,level:level,slope:slope)
        }
    }

    /// If the hips are crossed, occluded or badly localized, the primary
    /// whole-body solve can be rejected despite two good shoulders. Recover
    /// their line directly. Respect profile foreshortening and reject swaps.
    private static func recoverPair(_ data:Frame,prior:Tracked?,mask:Silhouette?) -> RefinedFit? {
        guard data.frame.personCount==1,
              let l=data.point("left_shoulder",0.36),let r=data.point("right_shoulder",0.36) else {return nil}
        let mid=(l+r)*0.5,across=l-r,d=simd_length(across)
        guard d>max(24,min(data.size.x,data.size.y)*0.075),across.x>0.66*d else {return nil}
        let u=across/d, normal=perpendicular(u)
        let neck=data.point("neck",0.38)
        let outline=Chest.sample(mask,at:mid,across:across)
        let supported = outline?.level != nil && (outline?.width ?? 0)>d*0.86
        if let h=prior {
            let p=h.pose.projection,s=simd_length(p.right)*320
            guard simd_distance(mid,p.origin)<s*0.55,d>s*0.55,d<s*1.42,
                  simd_dot(u,unit(p.right))>0.65 else {return nil}
            guard supported || neck.map({simd_distance(mid,$0)<0.10*s})==true ||
                    (data.frame.head != nil && abs(d/s-cos(h.pose.yaw))<0.14) else {return nil}
        } else {
            guard supported,let box=data.frame.head,abs(box.yaw)<0.72,
                  (0.26...0.82).contains(box.size.y/d),
                  abs(simd_dot(mid-box.center,u))<0.5*d,
                  (0.30...1.05).contains(simd_dot(mid-box.center,normal)/d) else {return nil}
        }
        var origin=mid
        if let measured=outline?.midpoint(u,d,prior?.capDepth ?? 0.17) {
            origin+=normal*clipped(simd_dot(measured-mid,normal),-0.045*d,0.075*d)*0.76
        }
        let q=Projection(origin:origin,right:across/320,down:perpendicular(across)/320)
        return RefinedFit(projection:q,joints:data.frame.joints,yaw:0)
    }

    private static func lerp(_ x:Float, _ y:Float, _ a:Float) -> Float {x+(y-x)*a}
    private static func gain(_ dt:Double,_ tau:Double) -> Float {Float(1-exp(-dt/tau))}
    private static func learn(_ old:Float?, _ value:Float, _ alpha:Float) -> Float {
        guard let old else {return value}
        return lerp(old,clipped(value,old*0.84,old*1.16),alpha)
    }

    mutating func update(_ f:PoseFrame, refined:RefinedFit?, partial:Bool,
                         aspect:Float?, eyes:Float?) -> TrackingFit? {
        guard f.personCount <= 1, f.time.isFinite, f.width>0, f.height>0 else {reset();return nil}
        let size = V2(Float(f.width),Float(f.height))
        if let old = previous {
            if old.size != size || f.time-old.time > 0.85 {reset()}
            else if f.time<=old.time {return old.pose}
        }
        let frame = Frame(frame:f,size:size)
        let current = f.personCount == 1 ? refined:nil
        if let old = previous, let candidate = current {
            let radius = simd_length(old.pose.projection.right)*320
            if simd_distance(old.pose.projection.origin,candidate.projection.origin)>radius*0.95 {
                reset()
            }
        }
        return Silhouette.read(f.mask,size:size) {mask in
            let current=current ?? Self.recoverPair(frame,prior:previous,mask:mask)
            guard let prior = previous else {
                guard let current else {return nil}
                let q = current.projection
                let span = simd_length(q.right)*320
                guard span>12, span.isFinite else {return nil}
                let shirt = f.extremities.coversShirt(q.origin,across:q.right*320) ? nil
                    : Chest.sample(mask,at:q.origin,across:q.right*320)
                let u = unit(q.right), v = perpendicular(u)
                let texture = GarmentTexture.sample(f,center:q.origin,axis:u,span:span)
                let measured=frame.point("left_shoulder").flatMap {a in
                    frame.point("right_shoulder").map {simd_distance(a,$0)}
                } ?? span
                let pose = TrackingFit(projection:q,joints:current.joints,yaw:0,partial:partial,
                                       bridging:false,opacity:1,face:f.face,head:f.head)
                let offset = f.head.map {head -> V2 in
                    let delta = (q.origin-head.center)/span
                    return V2(simd_dot(delta,u),simd_dot(delta,v))
                }
                previous = Tracked(pose:pose,size:size,time:f.time,seen:f.time,identified:f.time,
                    fullTime:partial ? -.infinity:f.time,faceTime:f.face == nil ? -.infinity:f.time,
                    headTime:f.head == nil ? -.infinity:f.time,limbTime:current.joints.mapValues{_ in f.time},
                    frontalSpan:span,aspect:partial ? aspect:span/(simd_length(q.down)*503),headRatio:frame.expressive ? nil:f.head.map{$0.size.y/span},
                    orbitalRatio:eyes ?? frame.orbits.map{$0/span},
                    noseRatio:frame.nasalHeight.map{$0/span},pairedRatio:clipped(span/max(1,measured),0.91,1.09),
                    neckOffset:offset,shirtRatio:shirt.map{$0.width/span},
                    capDepth:shirt?.level.map{clipped($0/span,0.09,0.24)},
                    turn:Polarity(),frontalGlance:0,texture:texture)
                return pose
            }
            return track(frame,prior:prior,refined:current,partial:partial,aspect:aspect,eyes:eyes,mask:mask)
        }
    }

    private mutating func track(_ data:Frame,prior h:Tracked,refined:RefinedFit?,partial:Bool,
                                aspect:Float?,eyes:Float?,mask:Silhouette?) -> TrackingFit? {
        let f = data.frame, dt = f.time-h.time
        let last = h.pose, p = last.projection, s = simd_length(p.right)*320
        let u = unit(p.right), v = perpendicular(u)
        let l = data.point("left_shoulder",0.22), r = data.point("right_shoulder",0.22)
        let pair:V2? = l.flatMap {a in r.map {b in a-b}}
        let center:V2? = l.flatMap {a in r.map {b in (a+b)*0.5}}
        let headCenter = f.head.flatMap { box -> V2? in
            guard let offset = h.neckOffset else {return nil}
            // Move from facial features back toward the neck in a profile.
            return box.center + s*(u*(offset.x-0.15*sin(box.yaw)) + v*offset.y)
        }
        let validHead = headCenter.map {simd_distance($0,p.origin) < 0.69*s} ?? false
        let shoulder = l ?? r
        let closeShoulder = shoulder.map {simd_distance($0,p.origin)<0.89*s} ?? false
        let neck=data.point("neck",0.39).flatMap {simd_distance($0,p.origin)<0.51*s ? $0:nil}
        // Use the last chest or a measured neck as seed. Seed from the
        // face only after independent chest measurements failed.
        let seed=refined?.projection.origin ?? center ?? neck ?? p.origin
        var chest=Chest.sample(mask,at:seed,across:u*s)
        if chest == nil, validHead,let headCenter {
            chest=Chest.sample(mask,at:headCenter,across:u*s)
        }
        if let c=chest {
            let ratio=c.width/(s*(h.shirtRatio ?? 1.355))
            if !(0.405...1.57).contains(ratio) || simd_distance(c.center,p.origin)>0.64*s {chest=nil}
        }
        // The estimated torso can translate while the detector swaps its
        // labels. This updates the center of a recent fit only. Do not use a
        // reversed shoulder or hip pair to initialize a pose. Require
        // travel along the torso since switching the visible shoulder
        // during a turn can shift the center sideways on its own.
        let movingPair:Bool = {
            guard refined==nil,!f.isGroup,f.subjectID != nil,dt<=0.16,s<min(data.size.x,data.size.y)*0.1,
                  f.time-h.seen<=0.16,let center,let pair,
                  simd_distance(center,p.origin)<0.95*s,simd_length(pair)<1.4*s,
                  abs(simd_dot(center-p.origin,v))>0.25*s,
                  let a=data.point("left_hip",0.40),let b=data.point("right_hip",0.40),
                  data.point("left_shoulder",0.40) != nil,data.point("right_shoulder",0.40) != nil else {return false}
            let waist=(a+b)*0.5
            return simd_distance(waist-center,p.down*503)<0.20*s
        }()
        let nearPair = center.map {simd_distance($0,p.origin)<0.54*s} == true &&
            (pair.map {simd_length($0)<1.40*s && simd_dot($0,u) > -0.16*s} == true)
        // A hand touching the shirt can pass the cap symmetry check even
        // though the apparent slope belongs to a finger. Keep the measured
        // pair, and neither steer nor update the shirt reference from it.
        if nearPair, f.extremities.coversShirt(seed,across:u*s) {chest=nil}
        let person = validHead || closeShoulder || nearPair || refined != nil
        var caps = chest?.midpoint(u,s,h.capDepth ?? 0.17)
        let connected = !person && f.time-h.identified>2.5 && abs(last.yaw)>0.64 &&
            chest?.supportsProfile(mask,at:caps ?? p.origin,across:u*s)==true
        let identified = person || connected ? f.time:h.identified
        let torso = nearPair || (chest != nil && (person || f.time-identified<3.5))
        // A residual face rectangle or isolated wrist/shoulder in a blank
        // image must not keep a stale torso alive. A fresh moving outline
        // still bridges an extended loss of the profile joints.
        let alive = refined != nil || torso || (neck != nil && closeShoulder)
        let seen = alive ? f.time:h.seen
        let age = f.time-seen
        if age>0.43 {reset();return nil}
        let visibility = Float(clipped((0.43-age)/0.34,0,1))
        let faceSign = data.facing(u,span:s)
        var turn = h.turn, texture = h.texture, glance = h.frontalGlance
        // If the wearer was already looking to one side while their shoulders
        // were square, that stationary glance is not a new body direction.
        let persistentGlance = abs(glance)>0.40 && glance*faceSign>0 && abs(faceSign)<abs(glance)+0.16
        let headCue:Float = persistentGlance ? 0:faceSign
        let observed = refined.map {simd_length($0.projection.right)*320}
            ?? (nearPair ? pair.map {abs(simd_dot($0,u))}:nil)
        let anchors = refined?.projection.origin ?? center ?? p.origin
        var hipScale:Float?, hipAxis:V2?
        if let a = data.point("left_hip",0.33), let b = data.point("right_hip",0.33),
           let ratio = h.aspect ?? aspect {
            let delta = (a+b)*0.5-anchors
            let scale = simd_length(delta)*ratio
            if simd_dot(delta,v)>0.62*s, (0.53*s...1.85*s).contains(scale) {
                hipScale=scale
                hipAxis=delta/503
            }
        }
        var headScale:Float?
        if let box = f.head, let ratio = h.headRatio, ratio>0.05, !data.expressive {
            // A profile face rectangle is often shorter than an upright one.
            // Limit its influence, particularly when the head itself turned.
            let x = box.size.y/ratio
            if (0.56*s...1.7*s).contains(x) {
                headScale = x
            }
        } else if let orbits=data.orbits,let ratio=h.orbitalRatio ?? eyes,ratio>0.085 {
            headScale = clipped(orbits/ratio,0.81*s,1.19*s)
        }
        // Use independent lengths to distinguish a change in camera
        // distance from foreshortening. Do this before interpreting a
        // narrower shoulder pair as rotation. All terms are absolute pixel
        // measurements, never incremental resizings of the previous frame.
        let skull=data.skullScale(orbitalRatio:h.orbitalRatio ?? eyes,noseRatio:h.noseRatio)
        let rawSpan=pair.map{simd_length($0)*h.pairedRatio}
        let garment=chest.flatMap{ c in h.shirtRatio.map{c.width/$0} }
        let support=skull ?? (abs(faceSign)<0.28 ? headScale:nil)
        func close(_ a:Float?,_ b:Float?,_ tolerance:Float) -> Bool {
            guard let a,let b,a.isFinite,b.isFinite,a>0,b>0 else {return false}
            return abs(a-b)<tolerance*max(a,b)
        }
        let supportedWidth=close(rawSpan,support,0.068) || close(rawSpan,hipScale,0.065)
        let outlineWidth=close(rawSpan,garment,0.043)
        let movingFace=abs(faceSign)>0.36 || data.expressive
        let reliableCaps=chest?.level != nil && abs(chest?.slope ?? 1)<0.27
        let shirtSupported=reliableCaps && close(garment,support,0.083)
        // At sub-threshold shoulder widths a contrast in landmark
        // confidence alone can lock a turn to the wrong side. Retain
        // it as weak evidence until head direction or motion agrees.
        let contrast=data.nearSide()
        let nearSide = s < Float(Registration.minimumSpan) ? 0.6*contrast:contrast
        // In a forward bend the face can be much closer to the camera
        // than the shoulder girdle. Its apparent size cannot establish
        // foreshortening while both shoulders are broad and still square.
        // Require agreement with the current contour or the last frontal
        // span, never a shrinking pair in a supported turn.
        let square:Bool
        if let rawSpan,let pair,partial,nearSide==0,abs(faceSign)<0.32,abs(last.yaw)<0.23,
           data.point("left_shoulder",0.55) != nil,data.point("right_shoulder",0.55) != nil,
           simd_dot(unit(pair),u)>0.95,rawSpan>0.20*min(data.size.x,data.size.y) {
            square=rawSpan>=h.frontalSpan*0.94 || outlineWidth
        } else {square=false}
        let cropped=f.head.map{$0.center.y-$0.size.y*0.5<1} ?? false
        let independentHead=square && (cropped || max(headScale ?? 0,skull ?? 0)>(rawSpan ?? 0)*1.085)
        var distance:Float?, capWeight:Float=0
        if let rawSpan,let observed,rawSpan>0, nearSide==0,
           independentHead || supportedWidth || (outlineWidth && support==nil && hipScale==nil && movingFace && f.head != nil && abs(faceSign)>0.72) {
            // Follow unfiltered image scale during translation in depth.
            // At rest let the registered span suppress subpixel jitter.
            let weight=clipped((abs(rawSpan-s)/s-0.006)*24,0.12,0.90)
            distance=Self.lerp(observed,rawSpan,weight)
        }
        if let garment,let c=chest,shirtSupported,movingFace,abs(last.yaw)<0.32,
           let midpoint=c.midpoint(u,garment,h.capDepth ?? 0.17) {
            let direction=unit(u+v*(c.slope ?? 0))
            let expected=direction*(garment*0.5/h.pairedRatio)
            let a=l.map{simd_distance($0,midpoint+expected)/garment}
            let b=r.map{simd_distance($0,midpoint-expected)/garment}
            // One cap and the opposite shoulder still agree. If one of
            // Vision's two shoulders slides toward the face, prefer the
            // measured sleeve caps to the corrupted pair. Let a genuine
            // shrug through when the shoulder and its cap rise together.
            let best=min(a ?? 1,b ?? 1),worst=max(a ?? 0,b ?? 0)
            if best<0.072 && worst>0.037 {
                capWeight=clipped((worst-0.037)/0.044,0,1)*0.94
                distance=Self.lerp(distance ?? observed ?? garment,garment,capWeight)
            } else if observed==nil && best<0.10 {
                distance=garment
            }
        }
        if observed==nil,shirtSupported,abs(last.yaw)<0.24,distance==nil {
            distance=garment
        }
        // Anchor turns to the last *frontal* scale. Compounding a clipped
        // per-frame scale estimate still collapses the model during a slow
        // turn or when Vision shrinks a profile face rectangle.
        let sideCue = abs(faceSign)>0.24 || abs(last.yaw)>0.31
        let independent = hipScale ?? headScale
        let reference:Float
        if let hipScale {reference = hipScale}
        else if sideCue {
            reference = clipped(headScale ?? h.frontalSpan,h.frontalSpan*0.975,h.frontalSpan*1.035)
        } else {reference = headScale ?? h.frontalSpan}
        var targetSpan = reference, targetAngle = last.yaw
        if observed==nil && hipScale==nil {
            // The size of an opening mouth or a tilting head is not a
            // measurement of thorax depth. Require a coherent scale change
            // in both the shirt and face before changing the trunk.
            targetSpan=s
            if let c=chest,let garment=h.shirtRatio,let headScale,
               abs(last.yaw)<0.28,abs(faceSign)<0.26 {
                let width=c.width/garment
                if abs(width-headScale)<0.09*s {
                    targetSpan=clipped(width*0.66+headScale*0.34,0.87*s,1.14*s)
                }
            }
        }
        let outlineRatio = chest.flatMap {c in h.shirtRatio.map {c.width/($0*max(1,targetSpan))}}
        let turning = sideCue || (outlineRatio ?? 1)<0.86
        var foreshortened = false
        if let distance {
            targetSpan=distance
            targetAngle=0
            turn=Polarity()
            if abs(last.yaw)>0.35 {glance=0}
            let facing=close(rawSpan,hipScale ?? support ?? h.frontalSpan,0.022)
            if facing {
                glance=Self.lerp(glance,faceSign,Self.gain(dt,0.22))
            }
            if facing,let center,abs(last.yaw)<0.23,capWeight<0.2 {
                texture=GarmentTexture.sample(f,center:center,axis:u,span:distance)
            }
        } else if let width = observed {
            let ratio = clipped(width/max(1,reference),0,1)
            let compressed = ratio<0.935 && (turning || hipScale != nil || ratio<0.89 && headScale != nil)
            foreshortened = compressed
            if compressed {
                var motion:Float=0
                if let texture, let center, (0.49...0.93).contains(ratio),
                   let current=GarmentTexture.sample(f,center:center,axis:u,span:reference) {
                    motion=texture.displacement(to:current,compression:ratio)
                }
                turn.resolve(time:f.time,ratio:ratio,head:headCue,near:nearSide,motion:motion)
                if turn.sign != 0 {
                    let cosine = clipped(ratio + 0.055*ratio*ratio,0.055,1)
                    targetAngle = turn.sign*acos(cosine)
                } else {targetAngle=0}
                if independent == nil || (hipScale == nil && turning) {
                    targetSpan = reference
                }
            } else {
                if ratio>0.95 {
                    turn=Polarity()
                    if ratio>0.978,let center,abs(last.yaw)<0.30 {
                        glance=Self.lerp(glance,faceSign,Self.gain(dt,0.22))
                        texture=GarmentTexture.sample(f,center:center,axis:u,span:width)
                    }
                }
                targetAngle = 0
                // A simultaneous change in face and shoulder scale is motion
                // toward or away from the camera. Follow it without a turn.
                targetSpan = width
                if abs(last.yaw)>0.5, width<0.84*s {targetSpan = reference}
            }
        } else if alive {
            let narrow = (outlineRatio ?? 1)<0.91
            if narrow || abs(last.yaw)>0.30 {
                turn.resolve(time:f.time,ratio:nil,head:headCue,near:nearSide,motion:0)
            } else if (outlineRatio ?? 0)>0.96 {turn=Polarity()}
            let direction=turn.sign
            if let ratio = outlineRatio, ratio<0.91, direction != 0 {
                // Fallback ellipse with a finite side-on chest depth.
                let c = sqrt(max(0,(ratio*ratio-0.29)/0.71))
                let estimate = direction*acos(clipped(c,0.06,1))
                targetAngle = Self.lerp(last.yaw,estimate,0.44)
            } else if let ratio = outlineRatio, ratio>0.96, abs(faceSign)<0.23 {
                targetAngle = 0
            }
            if let only = shoulder, direction != 0 {
                if let chest {
                    let x = abs(simd_dot(only-chest.center,u))*2/reference
                    if x<0.80 && (abs(faceSign)>0.35 || abs(last.yaw)>0.35) {
                        let single = direction*acos(clipped(x,0.07,1))
                        targetAngle = Self.lerp(targetAngle,single,0.42)
                    }
                }
            }
        }
        let da = clipped(targetAngle-last.yaw,-Float(dt)*6.4,Float(dt)*6.4)
        let yaw = last.yaw + da*Self.gain(dt,abs(targetAngle-last.yaw)>0.3 ? 0.025:0.063)
        let tau:Double=distance != nil && abs(targetSpan-s)>0.018*s ? 0.022:
            (abs(targetSpan-s)>0.075*s ? 0.031:0.087)
        let span = Self.lerp(s,clipped(targetSpan,0.76*s,1.28*s),Self.gain(dt,tau))
        if distance != nil {caps=chest?.midpoint(u,span,h.capDepth ?? 0.17)}
        var axis = u
        if let q = refined?.projection, (observed ?? 0)>0.54*span {
            let a = unit(q.right)
            if simd_dot(a,u)>0.74 {
                let capAxis=unit(u+v*(chest?.slope ?? 0))
                let direction=unit(a+(capAxis-a)*capWeight)
                axis=unit(u+(direction-u)*Self.gain(dt,0.055))
            }
        }
        if refined==nil,let slope=chest?.slope,abs(yaw)<0.58,
           abs(slope)<0.30, (outlineRatio ?? 0.0)>0.82 {
            let turn=clipped(slope,-0.14,0.14)*Self.gain(dt,0.18)
            axis=unit(u+v*turn)
        }
        let normal = perpendicular(axis)
        var aim = p.origin
        var recovered=false
        if let q = refined?.projection {aim=q.origin}
        else if let center, nearPair || movingPair {aim=center}
        else if let single = shoulder, closeShoulder {
            let sign:Float = l == nil ? -1:1
            let estimate=single-axis*(sign*0.5*span*cos(yaw))
            if simd_distance(estimate,p.origin)<0.51*s {aim=estimate}
            if let neck,simd_distance(neck,aim)<0.24*s {
                aim += (neck-aim)*0.42
            }
        } else if let neck {aim=neck}
        if refined == nil, let c=chest {
            let lateral=simd_dot(c.center-aim,u)
            let blend:Float = nearPair ? 0.28:closeShoulder ? 0.64:1
            aim += u*(lateral*blend)
            if let caps {
                let height=simd_dot(caps-aim,v)
                let consistent=abs(height)<0.19*s && abs(lateral)<0.26*s
                let alpha:Float = nearPair ? 0.26:closeShoulder && consistent ? 0.57:1.0
                aim += v*clipped(height,-0.22*s,0.22*s)*alpha
                // A measured, compatible shoulder and two cap crossings
                // constrain the torso even when the other joint is hidden.
                recovered=closeShoulder && consistent && f.personCount==1
            } else if shoulder==nil,neck==nil,let headCenter,validHead {
                aim += v*clipped(simd_dot(headCenter-aim,v),-0.10*s,0.10*s)*0.20
            }
        }
        if let caps,capWeight>0 {aim += (caps-aim)*capWeight}
        // Without shoulders or neck the contour can follow a sleeve. Limit
        // contour travel in excess of corroborating motion of the eyes.
        // Head motion by itself never supplies a new chest position.
        var eyeMotion:V2?
        if let a=data.point("left_eye",0.42),let b=data.point("right_eye",0.42),
           let l=last.joints["left_eye"],let r=last.joints["right_eye"] {
            let dl=a-V2(Float(l.x),Float(l.y))*data.size
            let dr=b-V2(Float(r.x),Float(r.y))*data.size
            if simd_distance(dl,dr)<0.052*span,simd_length(dl+dr)<0.34*span {
                eyeMotion=(dl+dr)*0.5
            }
        }
        if refined==nil,shoulder==nil,neck==nil,dt<0.12,let eyeMotion,
           let l=last.joints["left_eye"],let r=last.joints["right_eye"],min(l.confidence,r.confidence)>=0.42 {
            let d=aim-p.origin,amount=simd_length(d)
            if amount>0 {
                // Allow independent drift of 0.45 shoulder spans per second.
                let budget=max(0,simd_dot(eyeMotion,d/amount))+0.45*Float(dt)*s
                aim=p.origin+d*min(1,budget/amount)
            }
        }
        let movement = simd_distance(aim,p.origin)/s
        let alpha = Self.gain(dt,movement>0.069 ? 0.019:0.061)
        let origin = p.origin + (aim-p.origin)*alpha
        let k = span/s
        var down = p.down*k
        if partial {
            // A disappearing pelvis should not instantaneously straighten a
            // leaning spine. Transport its last direction with the shoulders.
            down = (axis*simd_dot(p.down,u)+normal*simd_dot(p.down,v))*k
        }
        if let hipAxis, abs(yaw)>0.24 {
            down += (hipAxis-down)*Self.gain(dt,0.105)
        } else if let q = refined?.projection {
            let basis = q.down
            if !partial || !foreshortened && abs(yaw)<0.29 {
                let length = simd_length(basis)
                let target:V2
                if partial {
                    target = normal*clipped(length,0.83*span/320,1.20*span/320)
                } else {
                    target = basis
                }
                let tau = partial && f.time-h.fullTime<0.55 ? 0.80:0.105
                down += (target-down)*Self.gain(dt,tau)
            }
        }
        let q = Projection(origin:origin,right:axis*(span/320),down:down)
        let shift = origin-p.origin
        func move(_ point:V2) -> V2 {origin + (point-p.origin)*k}
        var j = refined?.joints ?? f.joints
        var times = h.limbTime
        for side in ["left_","right_"] {
            let sign:Float = side == "left_" ? 1:-1
            let sh = (origin+axis*(sign*span*0.5*cos(yaw)))/data.size
            let key = side+"shoulder"
            j[key] = Landmark(x:Double(sh.x),y:Double(sh.y),confidence:f.joints[key]?.confidence ?? 0.45)
            let ext = side+"elbow_extended"
            if j[ext]==nil,abs(yaw)<0.72,let mask,let c=chest,
               c.level != nil, j[side+"elbow"] == nil,j[side+"wrist"] == nil,
               let end=mask.croppedArm(start:sh*data.size,across:axis*span,side:sign,size:data.size,priorSlope:nil) {
                j[ext]=Landmark(x:Double(end.x/data.size.x),y:Double(end.y/data.size.y),confidence:0.37)
            }
            if abs(yaw)>0.74 {j[ext]=nil}
            else if j[ext] != nil {times[ext]=f.time}
            else if j[side+"elbow"] == nil, let old = last.joints[ext], let time = times[ext], f.time-time<0.16 {
                let point = move(V2(Float(old.x),Float(old.y))*data.size)
                if point.y>data.size.y+span*0.068 {
                    j[ext] = Landmark(x:Double(point.x/data.size.x),y:Double(point.y/data.size.y),confidence:old.confidence)
                }
            }
            for part in ["elbow","wrist","hip","knee","ankle"] {
                let name = side+part
                if j[ext] != nil && (part == "elbow" || part == "wrist") {continue}
                if let observed = j[name], observed.confidence > 0.30 {times[name] = f.time;continue}
                guard let old = last.joints[name],let time = times[name], f.time-time<0.21 else {continue}
                let xy = move(V2(Float(old.x),Float(old.y))*data.size)
                if mask?.inside(xy) == false {continue}
                let point = xy/data.size
                j[name] = Landmark(x:Double(point.x),y:Double(point.y),confidence:old.confidence)
            }
        }
        // If Vision's dense fit drops but body eyes still follow a nod,
        // transport the face on their common motion, not on the sternum.
        let faceShift = f.face==nil && f.head==nil ? (eyeMotion ?? shift):shift
        let face = Self.smoothFace(f.face,prior:last.face,age:f.time-h.faceTime,dt:dt,span:span,
                                   shift:faceShift,box:f.head,previous:last.head)
        var head = f.head
        if head == nil, f.time-h.headTime<0.26, let box = last.head {
            head = HeadBox(center:box.center+faceShift,size:box.size*k,yaw:box.yaw,pitch:box.pitch)
        }
        let pose = TrackingFit(projection:q,joints:j,yaw:yaw,partial:partial || refined == nil,
                               bridging:refined == nil && !recovered,opacity:visibility,face:face,head:head)
        var state = Tracked(pose:pose,size:data.size,time:f.time,seen:seen,identified:identified,
                          fullTime:partial ? h.fullTime:f.time,
                          faceTime:f.face == nil ? h.faceTime:f.time,headTime:f.head == nil ? h.headTime:f.time,
                          limbTime:times,frontalSpan:h.frontalSpan,aspect:h.aspect,headRatio:h.headRatio,
                          orbitalRatio:h.orbitalRatio,noseRatio:h.noseRatio,pairedRatio:h.pairedRatio,
                          neckOffset:h.neckOffset,shirtRatio:h.shirtRatio,capDepth:h.capDepth,turn:turn,frontalGlance:glance,texture:texture)
        if let distance {
            // A slowly narrowing shoulder pair with steady facial dimensions
            // is the beginning of a turn. Retain the independent upper bound.
            let correcting=independentHead ? nil:(close(distance,support,0.10) ? support:hipScale)
            let reference=(correcting.map{max(distance,$0)} ?? distance)
            state.frontalSpan=Self.lerp(h.frontalSpan,reference,Self.gain(dt,0.049))
        }
        if refined != nil, !foreshortened, abs(yaw)<0.23, abs(targetAngle)<0.24, capWeight<0.20 {
            let rate = Self.gain(dt,1.4)
            if distance==nil && (!sideCue || span > h.frontalSpan) {
                let tau = independent == nil ? 0.68:0.16
                state.frontalSpan = Self.lerp(h.frontalSpan,span,Self.gain(dt,tau))
            }
            if !partial {state.aspect = Self.learn(h.aspect,span/(simd_length(down)*503),rate)}
            if !independentHead,let box = f.head, abs(box.yaw)<0.34, !data.expressive {
                state.headRatio = Self.learn(h.headRatio,box.size.y/span,rate)
                let delta = (origin-box.center)/span, offset = V2(simd_dot(delta,axis),simd_dot(delta,normal))
                state.neckOffset = h.neckOffset.map{$0+(offset-$0)*rate} ?? offset
            }
            if !independentHead,!movingFace,let rawSpan,close(rawSpan,span,0.045),close(span,s,0.01) {
                if let d=data.orbits {state.orbitalRatio=Self.learn(h.orbitalRatio,d/span,rate)}
                if let d=data.nasalHeight {state.noseRatio=Self.learn(h.noseRatio,d/span,rate)}
                state.pairedRatio=clipped(Self.learn(h.pairedRatio,h.pairedRatio*span/rawSpan,rate),0.91,1.09)
            }
            if let chest {
                state.shirtRatio = Self.learn(h.shirtRatio,chest.width/span,rate)
                if let level=chest.level,(0.07...0.27).contains(level/span) {
                    state.capDepth=Self.learn(h.capDepth,level/span,rate)
                }
            }
        }
        previous = state
        return pose
    }
    private static func smoothFace(_ face:FaceFit?,prior:FaceFit?,age:Double,dt:Double,span:Float,
                                   shift:V2,box:HeadBox?,previous:HeadBox?) -> FaceFit? {
        guard let old=prior,age<0.17 else {return face}
        guard let f=face else {
            if let box,let previous {
                let move=box.center-previous.center
                guard abs(box.yaw-old.yaw)<0.24,abs(box.pitch-old.pitch)<0.22,
                      simd_length(move)<0.22*span,
                      abs(box.size.y-previous.size.y)<0.12*span else {return nil}
                return old.moved(by:move)
            }
            return old.moved(by:shift)
        }
        let movement=max(simd_distance(f.leftEye,old.leftEye),simd_distance(f.rightEye,old.rightEye))/span
        let fast=movement>0.025 || abs(f.yaw-old.yaw)>0.08 || abs(f.pitch-old.pitch)>0.07
        let a=gain(dt,fast ? 0.012:0.039)
        var result=f.mixed(with:old,alpha:a)
        result.gape=lerp(old.gape,f.gape,gain(dt,abs(f.gape-old.gape)>5 ? 0.013:0.026))
        return result
    }
}

/// The second camera looks across a standing subject. In this view the two
/// shoulders can occupy the same pixel. Recover scale from the long axis of
/// the torso using proportions from the front camera, never its pixel size.
struct ProfileTracker {
    private static let maxTurnRate=11.0   // radians per second
    private struct State {
        var size, origin, shaft:V2
        var span, yaw, upper:Float
        var side:Float?
        var shear:Float?
        var headHeight:Float?
        var time, observed:Double
        var perspective:Perspective?
        var confirmed:Bool
    }
    private struct Perspective {
        let leftVisible:Bool
        let bend:Float?
        var contrast=V2.zero
        var samples=0
    }
    private var prior:State?
    // A contradictory observation may bridge a continuous sequence but
    // cannot refresh the timestamp of the last agreeing measurement.
    private var square:(rear:Bool,seen:Double,confirmed:Double,hold:Double)?
    private var disputed:Double?
    mutating func reset() { prior=nil;square=nil;disputed=nil }

    mutating func update(_ f:PoseFrame, tracked:TrackingFit?, torsoRatio:Float?, group:Bool=false) -> TrackingFit? {
        guard f.personCount<=1, f.time.isFinite else {reset();return nil}
        let size=V2(Float(f.width),Float(f.height))
        if let p=prior, p.size != size || f.time<=p.time || f.time-p.time>0.48 {reset()}
        let data=TurnTracker.Frame(frame:f,size:size)
        let ratio=torsoRatio.flatMap{(1.0...2.2).contains($0) ? $0:nil} ?? 503/320
        let l=data.point("left_shoulder",0.34), r=data.point("right_shoulder",0.34)
        let a=data.point("left_hip",0.34), b=data.point("right_hip",0.34)
        func midpoint(_ x:V2?,_ y:V2?) -> V2? {
            if let x, let y {return (x+y)*0.5}
            return x ?? y
        }
        // In a crowd a lone shoulder can sit half a span off center.
        let neck=data.point("neck",0.48)
        var shoulder=group && (l==nil || r==nil) ? (neck ?? l ?? r):(midpoint(l,r) ?? neck)
        let root=data.point("root",0.48)
        var hip=midpoint(a,b) ?? root
        // A missing shoulder can look like a turn into profile. Estimate
        // signed shoulder and pelvic widths from their visible halves.
        // The atlas places the hip socket 88 / 320 spans off center.
        // A cold track at the edge may lack both neck and far shoulder.
        // Locate the center from paired ears and hips, subject to the
        // same checks on the visible halves as a measured neck.
        var centerHint=neck
        if group,neck==nil,(l==nil) != (r==nil),a != nil,b != nil,let hip,
           let le=data.point("left_ear",0.48),let re=data.point("right_ear",0.48) {
            centerHint=hip+((le+re)*0.5-hip)*(ratio/(ratio+0.59))
        }
        var unilateral:(upper:Float,lower:Float)?
        if group,(l==nil) != (r==nil),let endpoint=l ?? r,let socket=a ?? b,
           let waist=(a != nil && b != nil ? hip:root),
           let center=centerHint ?? prior.map({waist-$0.shaft}) {
            let down=unit(waist-center),axis = -perpendicular(down)
            let scale=max(1,simd_distance(waist,center)/ratio)
            let lower=simd_dot(socket-waist,axis)*(a != nil ? 1:-1)/scale
            let upper=simd_dot(endpoint-center,axis)*(l != nil ? 2:-2)/scale
            if abs(upper)<1.45,abs(lower)<0.46,abs(lower-0.275*upper)<0.14,
               abs(simd_dot(endpoint-center,down))<0.20*scale,
               abs(simd_dot(socket-waist,down))<0.14*scale {
                if centerHint != nil {
                    shoulder=center
                    hip=waist
                    unilateral=(upper,2*lower)
                } else if let p=prior,f.time-p.observed<=0.30,
                          upper*cos(p.yaw)>0.60,lower*cos(p.yaw)>0.16 {
                    hip=waist
                    shoulder=endpoint-axis*(l != nil ? 0.5:-0.5)*scale*cos(p.yaw)
                    unilateral=(upper,2*lower)
                }
            }
        }
        let ears=midpoint(data.point("left_ear"),data.point("right_ear"))
        let head=ears
            ?? f.head?.center ?? midpoint(data.point("left_eye"),data.point("right_eye"))
        let measured=shoulder != nil && hip != nil && f.personCount==1
        var origin:V2, shaft:V2, span:Float
        if let shoulder,let hip,measured {
            origin=shoulder
            shaft=hip-shoulder
            span=simd_length(shaft)/ratio
        } else if let p=prior, f.time-p.observed<0.65 {
            shaft=p.shaft
            span=p.span
            // A head turn changes the face box. Only resize a cropped trunk
            // if the visible vertical joint baseline independently agrees.
            if shaft.y>0.72*simd_length(shaft),let head,let height=f.head?.size.y,let fraction=p.headHeight,
               let anchor=shoulder ?? hip {
                let scale=height/fraction
                let check=(anchor.y-head.y)/(shoulder != nil ? 0.59:ratio+0.59)
                if (0.60...1.65).contains(scale/span),abs(check-scale)<0.11*scale {
                    shaft *= scale/span
                    span=scale
                }
            }
            // An arm can hide the hip while the subject moves away.
            // Check the current neck and shoulder-to-knee spans together
            // before sampling the silhouette at a stale magnification.
            if hip==nil,let shoulder,let head,shaft.y>0.92*simd_length(shaft),
               let knee=midpoint(l==nil ? nil:data.point("left_knee",0.55),
                                 r==nil ? nil:data.point("right_knee",0.55)) {
                let d=knee-shoulder
                let current=d.y/(ratio+437.0/320)
                let neck=(shoulder.y-head.y)/0.59
                // A flexing knee can shorten the second span at fixed
                // range. Require the neck to favor changing scale.
                if current>35,abs(d.x)<0.55*current,
                   abs(neck-current)<min(0.23*current,0.65*abs(neck-span)),
                   abs(current-span)>0.15*span {
                    shaft *= current/span
                    span=current
                }
            }
            origin=shoulder ?? hip.map{$0-shaft} ?? p.origin
        } else if let shoulder,let head {
            // A cropped pelvis still leaves the neck-to-ear baseline. Its
            // initial estimate must be supported by a connected chest below.
            span=(shoulder.y-head.y)/0.59
            origin=shoulder
            shaft=V2(0,span*ratio)
        } else if let hip,let head {
            span=(hip.y-head.y)/(ratio+0.59)
            shaft=V2(0,span*ratio)
            origin=hip-shaft
        } else {return nil}
        guard span.isFinite,span >= Float(Registration.minimumSpan),span<min(size.x,size.y)*1.42,
              shaft.y>0.025*simd_length(shaft) else {return nil}
        // At small scales require two complete torso axes and independent
        // leg support to acquire. A recent profile can coast without knees.
        let axes=group && measured && ["left_shoulder","right_shoulder","left_hip","right_hip"].allSatisfy {
            data.point($0,0.4) != nil
        }
        let continuing=unilateral != nil && neck != nil && root != nil
        let knees=(axes || continuing) && ["left_knee","right_knee"].allSatisfy { key in
            guard let point=data.point(key,0.4) else {return false}
            let leg=point-origin-shaft
            let length=simd_length(leg)
            return simd_dot(leg,unit(shaft))>0.50*length && (0.60...1.90).contains(length/span)
        }
        let legs=axes && knees
        let distant=span<=35 && !legs
        if distant {
            guard let prior,f.time-prior.observed<0.15,axes || (continuing && knees) else {return nil}
        }
        let deep=shaft.y<0.72*simd_length(shaft)
        // One current endpoint plus the chest outline may briefly support
        // the last measured axis. A lost anchor cannot renew this interval.
        if deep && !measured {
            guard let prior,abs(prior.yaw)>0.95,f.time-prior.observed<=0.32,
                  shoulder != nil || hip != nil else {return nil}
        }
        let u = -perpendicular(unit(shaft))
        let across=l.flatMap { left in r.map{simd_dot(left-$0,u)/span} }
        let pelvis=a.flatMap { left in b.map{simd_dot(left-$0,u)/span} }
        let spread=across.map {abs($0)}
        let face=data.facing(u,span:span)
        // The pinhole projects shoulder width in proportion to
        // cos(yaw) - (X/Z)*sin(yaw). Near an edge this can look frontal
        // when someone faces inward. Require a compressed pelvis and a
        // short frontal estimate before widening the acquisition range.
        let off=(origin.x-size.x*0.5)/span
        let inward=abs(off)>1 && off*face<0 && abs(face)>0.66
        let narrow=tracked.map{abs($0.yaw)<0.28 && simd_length($0.projection.right)*320<span*0.90} ?? true
        let oblique=group && !deep && abs(pelvis ?? 1)<0.49 && inward && narrow
        // Allow more spread on the way back to avoid bouncing between
        // two scale estimates when the observations straddle the cutoff.
        let limit:Float=group && prior != nil ? 0.93:(oblique ? 0.88:0.68)
        // Signed shoulder and pelvic chords distinguish facing away from
        // a frontal pose. A real turn narrows first. Do not flip a broad
        // frontal pose when both labels reverse for a few frames.
        // Normalize the upper width bound for oblique rays near the edge.
        var magnification:Float=1
        if axes,let lens=f.optics,lens.size==size,lens.inferredAt==nil {
            let slope=simd_dot((origin-lens.center)/lens.focal,u)
            magnification=min(1.25,sqrt(1+slope*slope))
        }
        let broad = axes && (spread ?? 0)>0.66 && (spread ?? 0)<1.30*magnification &&
                    (0.24...0.82*magnification).contains(abs(pelvis ?? 0))
        let upper=across ?? unilateral?.upper ?? 0
        let lower=pelvis ?? unilateral?.lower ?? 0
        let squareSupport=broad || (unilateral != nil && abs(upper)>0.66 && abs(lower)>0.24)
        let front=squareSupport && upper>0 && lower>0
        let reversed=squareSupport && upper<0 && lower<0
        // A brief swap is common even on entry, but the first observation
        // can itself be reversed. Only extend the hold for time between
        // consecutive agreements, never across a contradiction or gap.
        // A genuine change from front to back must pass edge-on.
        // Limit the inferred chord by the observed pelvic breadth. A
        // closing hip axis can be evidence of a turn already in progress.
        let travel=min(abs(upper-(prior?.upper ?? upper)),2,2*abs(lower)/0.55)
        let passage=max(0.16,Double(travel)/Self.maxTurnRate)
        let lock:Bool
        if !front && !reversed {
            square=nil
            lock=false
        } else if let old=square,(0...passage).contains(f.time-old.seen),
                  old.rear != reversed,f.time-old.confirmed<old.hold {
            square=(old.rear,f.time,old.confirmed,old.hold)
            lock=true
        } else {
            var hold=0.10
            if let old=square,old.rear==reversed,(0...0.16).contains(f.time-old.seen) {
                let agreement=old.seen==old.confirmed ? f.time-old.seen:0
                hold=min(0.94,old.hold+agreement)
            }
            square=(reversed,f.time,f.time,hold)
            lock=false
        }
        let rear=square?.rear ?? false
        // On entry an entire set of labels can be backwards. Give
        // conflicting face and torso observations time to settle.
        if prior==nil && rear,
           let l=data.point("left_eye",0.50),let r=data.point("right_eye",0.50),
           let nose=data.point("nose",0.50),abs(l.x-r.x)>0.10*span,nose.y<origin.y-0.18*span {
            let start=min(disputed ?? f.time,f.time)
            disputed=start
            if f.time-start<0.21 {
                square=nil
                return nil
            }
        } else {disputed=nil}
        let direct=legs && !rear && (lock || (tracked==nil && front))
        if let spread,spread>limit && !rear && !direct {
            prior=nil
            return f.personCount==1 && tracked?.bridging==false ? tracked:nil
        }
        if let p=prior {
            // A hinge can move the shoulder by more than a shoulder span
            // around a stationary hip. Preserve polarity at the fixed end.
            let anchored=measured && simd_distance(p.origin+p.shaft,origin+shaft)<0.32*span
            if (!anchored && simd_distance(p.origin,origin)>0.85*span) ||
                !(0.58...1.72).contains(span/p.span) {reset()}
        }
        let old=prior
        if distant && old == nil {return nil} // Motion check rejected continuity.
        let near=data.nearSide()
        let depth=f.spatial.flatMap { s -> Float? in
            guard s.quality>0.35,(0...0.23).contains(f.time-s.time),
                  abs(s.torsoYaw)>0.75,simd_distance(s.shoulders,origin)<0.31*span,
                  simd_distance(s.hips,origin+shaft)<0.35*span else {return nil}
            return s.torsoYaw
        }
        // The sign of π on a cold rear start says nothing about which
        // shoulder will come forward. Commit to a side only on evidence
        // and allow a new decision as the subject passes through square.
        var side=old?.side
        if group,let old,abs(cos(old.yaw))>0.93 {side=nil}
        // A narrow torso can pass through square without reaching
        // the atlas width. In perspective the shoulder and pelvic
        // lines converge on the farther side. Subtract their slopes
        // at equal breadth to cancel shared roll. Require two samples
        // above the noise floor before revising the turn direction.
        var shear:Float?
        if axes,!deep,!lock,depth==nil,let old,
           let lens=f.optics,lens.size==size,lens.inferredAt==nil,
           let l,let r,let a,let b,
           abs(upper)>0.56,abs(lower)>0.26,upper*lower>0 {
            let tilt=simd_dot((l-r)-(a-b)/0.55,unit(shaft))/span
            let slope=tilt/simd_length(shaft/lens.focal)
            if abs(tilt)>0.025,(0.18..<1.4).contains(abs(slope)) {
                shear=slope
                if f.time-old.time<=0.15,let previous=old.shear,slope*previous>0 {
                    side=slope
                }
            }
        }
        let partial=unilateral != nil && neck != nil && (l==nil)==(a==nil) && (r==nil)==(b==nil)
        // One obstruction can hide both joints. A brief loss should not
        // redirect a turn. Restart the count if the visible side, type
        // of evidence or direction of a single-side bend changes.
        let dt=old.map { f.time-$0.time } ?? 0
        let continuous=dt>0 && dt<=0.15
        var perspective:Perspective?
        if partial,depth==nil,abs(face)<0.42 {
            let signal=data.limbPerspective(span:span)
            let bend=signal==nil ? data.bendDirection(left:l != nil,span:span,axis:u,across:upper):nil
            if signal != nil || bend != nil {
                var sample=Perspective(leftVisible:l != nil,bend:bend)
                if continuous,let p=old?.perspective,p.leftVisible==sample.leftVisible,p.bend==bend {sample=p}
                if let signal {
                    sample.contrast += (signal-sample.contrast)*Float(1-exp(-min(dt,0.05)/0.07))
                }
                sample.samples+=1
                perspective=sample
            }
        }
        // An established profile cannot rotate to the opposite side
        // without first widening. A limb label swap must not reverse it.
        let narrowView=group && (axes || partial) && abs(upper)<0.54 && abs(lower)<0.38
        var confirmed=narrowView && continuous && old?.confirmed==true
        let supported=(perspective?.samples ?? 0)>=3
        if supported,abs(upper)<0.88,let perspective {
            let v=perspective.contrast
            let total=v.x+v.y
            var direction=perspective.bend
            if abs(total)>0.027,v.x*v.y>0,let root,
               !narrowView || (data.kneeDirection(left:root,right:root,span:span,confidence:0.28) ?? 0)*total>=0 {
                direction=total
            }
            if !confirmed,let direction {
                side=direction
                if narrowView,let old,sin(old.yaw)*copysign(1,direction)>0.82 {confirmed=true}
            } else if let previous=old?.side {
                // The display can pass through square during correction.
                side=previous
            }
        }
        // An obstructed shoulder and elbow do not establish which
        // side is nearer. Use both legs only on a narrowed pelvis,
        // before the turn is confirmed. Use symmetric anchors.
        if unilateral != nil,abs(lower)<0.40,depth==nil,!confirmed,let waist=hip {
            let sockets:(V2,V2)
            if let a,let b {sockets=(a,b)} else {sockets=(waist,waist)}
            if let direction=data.kneeDirection(left:sockets.0,right:sockets.1,span:span,confidence:0.42) {
                side=direction
            }
        }
        // An occluder can hide both a shoulder and an elbow. When
        // visibility and head direction disagree, use the visibility
        // cue for this sample without latching it for the entire turn.
        let tentative=group && side==nil && depth==nil && (l==nil || r==nil) &&
                      abs(near)>0.9 && near*face < -0.42
        if side==nil {
            if let depth {side=depth}
            else if abs(near)>0.9 {side=near}
            else if abs(face)>0.42 {side=face}
            else if let ears,let nose=data.point("nose",0.38),
                    abs(simd_dot(nose-ears,u))>0.245*span {side=simd_dot(nose-ears,u)}
            else if group && axes && (spread ?? 1)<0.87 {
                var votes=0
                for part in ["shoulder","hip","elbow","wrist"] {
                    guard let l=f.joints["left_"+part],let r=f.joints["right_"+part] else {continue}
                    let d=r.confidence-l.confidence
                    if abs(d)>0.12 {votes += d>0 ? 1:-1}
                }
                if abs(votes)>=3 {side=Float(votes)}
            }
            if side==nil,let tracked,!tracked.bridging,abs(tracked.yaw)>0.85 {side=tracked.yaw}
        }
        let sign:Float
        if let side {sign=side}
        else if let old {sign=old.yaw}
        else if rear || direct || (unilateral != nil && lock) {sign=1}
        else {return nil}

        // A measured bend can reacquire without an upright frame after a
        // gap. Require independent profile evidence on that first frame.
        if deep && old==nil {
            guard measured,depth != nil || abs(near)>0.9 || abs(face)>0.72 ||
                  (spread ?? 1)<0.38 && abs(sign)>0.9 else {return nil}
        }
        var bridge=false
        if !measured {
            guard f.personCount==1 || (old != nil && head != nil) else {return nil}
            let across=u*span
            guard let chest=Silhouette.read(f.mask,size:size,{ mask -> TurnTracker.Chest? in
                guard let c=TurnTracker.Chest.sample(mask,at:origin,across:across),
                      (0.38...1.21).contains(c.width/span),
                      simd_distance(c.center,origin)<0.32*span else {return nil}
                if shoulder==nil && hip==nil && !c.supportsProfile(mask,at:c.center,across:across) {return nil}
                return c
            }) else {return nil}
            if shoulder==nil {
                origin=chest.midpoint(u,span,0.135) ?? chest.center
                if let hip {shaft=hip-origin}
            }
            // Outline-only continuity is short and cannot refresh itself.
            bridge=deep || (shoulder==nil && hip==nil) || head==nil
            if bridge, old.map({f.time-$0.observed>0.32}) ?? true {return nil}
        }
        // Near 90 degrees the projected separation is dominated by landmark
        // noise. Suppress this floor before resolving a genuine oblique turn.
        let cosine=abs(upper)*clipped((abs(upper)-0.09)/0.18,0,1)
        // Past profile, taking the absolute width alone exchanges the
        // near and far shoulders. Require both baselines to reverse.
        let beyond=group && upper<0 && lower<0
        var yaw=acos(clipped(beyond ? -cosine:cosine,-1,1))*(sign>0 ? 1:-1)
        if direct || (rear && (lock || cosine>0.88 || side==nil)) {yaw=rear ? copysign(.pi,sign):0}
        if unilateral != nil,lock || cosine>0.88 {
            let away=lock ? rear:beyond
            yaw=away ? copysign(.pi,sign):0
        }
        if let old {
            func gain(_ tau:Double)->Float {Float(1-exp(-dt/tau))}
            let fast=simd_distance(origin,old.origin)>span*0.065
            origin=old.origin+(origin-old.origin)*gain(fast ? 0.02:0.055)
            let alpha=gain(abs(span-old.span)>0.07*span ? 0.038:0.12)
            span=old.span+(span-old.span)*alpha
            let swing=gain(simd_distance(shaft,old.shaft)>0.06*span ? 0.027:0.062)
            shaft=unit(old.shaft+(shaft-old.shaft)*swing)*(span*ratio)
            if group {
                var delta=atan2(sin(yaw-old.yaw),cos(yaw-old.yaw))
                // Near profile a delayed bend cue can ask for a half
                // turn. The shortest arc can lead back through the side
                // just left. Predict one sample of signed shoulder width
                // and choose the arc that moves cos(yaw) toward it.
                if supported,perspective?.bend != nil,abs(delta)>2.1 {
                    let projected=upper+(upper-old.upper)
                    if abs(projected)>0.05,delta*sin(old.yaw)*projected>0 {
                        delta -= copysign(2*Float.pi,delta)
                    }
                }
                let step=delta*gain(axes || unilateral != nil ? 0.042:0.11)
                // A sign repair can be nearly a half turn. Bound both
                // rotation per second and travel on the first frame back.
                let limit=Float(min(dt,0.06)*Self.maxTurnRate)
                yaw=old.yaw+clipped(step,-limit,limit)
                yaw=atan2(sin(yaw),cos(yaw))
            } else {yaw=old.yaw+(yaw-old.yaw)*gain(0.11)}
        }
        if tentative {side=nil}
        if axes,narrowView,side != nil,abs(sin(yaw))>0.82 {confirmed=true}
        var headHeight=old?.headHeight
        if measured,let box=f.head,(0.30...0.83).contains(box.size.y/span) {
            headHeight=box.size.y/span
        }
        prior=State(size:size,origin:origin,shaft:shaft,span:span,yaw:yaw,upper:upper,
                    side:side,shear:shear,headHeight:headHeight,time:f.time,
                    observed:bridge ? (old?.observed ?? f.time):f.time,perspective:perspective,confirmed:confirmed)
        let q=Projection(origin:origin,right: -perpendicular(unit(shaft))*(span/320),down:shaft/503)
        return TrackingFit(projection:q,joints:f.joints,yaw:yaw,partial:!measured,
                           bridging:bridge,opacity:bridge ? 0.75:1,face:f.face,head:f.head)
    }
}

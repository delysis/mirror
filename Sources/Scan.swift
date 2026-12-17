import Foundation
import simd

/// All screen coordinates here are in the original, unmirrored camera image.
/// Only dimensionless numbers leave this measurement pass.
enum ScanStage: String { case front, side, returning }
enum ScanQuality: String {
    case searching, single, front, turn, closer, center, steady, outline, capturing
}
struct ScanStatus {
    let stage: ScanStage
    let quality: ScanQuality
    let stageProgress: Double
    let count: Int
    let frontOnly: Bool
    let paired: Bool
    let sideProgress: Double
}

private func median(_ values:[Float]) -> Float? {
    guard !values.isEmpty else {return nil}
    let sorted = values.sorted()
    return (sorted[(sorted.count-1)/2]+sorted[sorted.count/2])*0.5
}

/// Reference silhouettes from the original BodyParts3D 4.0 skin mesh,
/// FJ2810, SHA256 7d5fa2f0de617feb2616082900d8bc7319591b6ce7c0aba10f074573b9f95f0b.
/// Intersect the triangles with horizontal planes every 25 mm. Join edge
/// crossings into connected loops. At each level take the outer loop of
/// the torso, excluding separate arms. Combine both thighs below the pelvis.
/// The high thoracic loops include the attached arms. The second width
/// series measures the anterior 84 mm at these levels to compare to a
/// silhouette in which an air gap separates the arm from the flank.
private enum AtlasEnvelope {
    static let width:[Float] = [
        117,162,255,378,443,470,480,480,477,479,488,494,312,307,301,294,284,
        281,284,294,302,312,321,327,329,331,335,337,338,339,337,332,327
    ]
    static let depth:[Float] = [
        167,124,138,168,201,224,245,257,264,263,254,249,244,236,231,222,215,
        209,203,205,209,220,229,232,227,212,216,183,181,179,176,175,173
    ]
    static let core:[Float] = [104,161,251,377,435,438,407,361,322,308,305,302]
    // The hand measure is the span of the index and little finger MCP
    // joints. End lengths use the same wrist, ankle and toe anchors as the rig.
    static let limbWidth:[Float] = [99,99,84,84,57.5,57.5,144,144,110,110,95,95]
    static let limbLength:[Float] = [279,279,233,233,176,176,438,438,377,377,184,184]
}

struct ScanShape:Codable {
    /// Index i is the horizontal atlas section at z = 1420 − 25*i mm.
    /// x,y are regularized scale factors. z,w are actual frontal width and
    /// inferred sagittal thickness in shoulder spans. Zero denotes no data.
    let bands:[SIMD4<Float>]
    /// In mesh group order 10...21. x and w are thickness and length scales.
    /// y and z are measured segment length and breadth in shoulder spans.
    /// Hands require separate finger observations. Feet require supported
    /// surface rays. Missing geometry always keeps the neutral scale.
    let limbs:[SIMD4<Float>]
    let frontViews, sideViews:Int
    /// All dimensions below are fractions of one fitted humeral-head span.
    /// They describe the observed exterior, including hair and clothing.
    let headWidth, headHeight, headDepth, neckWidth, shoulderWidth:Float?
    let chestWidth, waistWidth, hipWidth, torsoLength:Float?
    // Joint spacing is independent of the exterior pants measurement.
    var hipSpan:Float?

    var valid:Bool {
        guard bands.count==33, limbs.count==12, (8...400).contains(frontViews),
              sideViews == 0 || (6...200).contains(sideViews) else {return false}
        if let hipSpan,!(0.32...0.82).contains(hipSpan) {return false}
        let values=[headWidth,headHeight,headDepth,neckWidth,shoulderWidth,chestWidth,waistWidth,hipWidth,torsoLength]
        guard values.compactMap({$0}).allSatisfy({(0.06...2.50).contains($0)}) else {return false}
        guard bands.allSatisfy({(0.72...1.32).contains($0.x) && (0.72...1.32).contains($0.y)
            && (0...2.5).contains($0.z) && (0...2.5).contains($0.w)}),
            limbs.allSatisfy({(0.72...1.32).contains($0.x) && (0.72...1.32).contains($0.w)
            && (0...2.5).contains($0.y) && (0...1.0).contains($0.z)}) else {return false}
        return bands.filter{$0.z>0}.count>=5 && (sideViews==0 || bands.filter{$0.w>0}.count>=3)
    }
}

struct ScanResult {
    let shape:ScanShape
    let breadth, depth:Float
    let eyes:Float?
}

private struct ScanSample {
    var sections = [Float?](repeating:nil,count:33)
    var lengths = [Float?](repeating:nil,count:12)
    var widths = [Float?](repeating:nil,count:12)
    var headWidth, headHeight, neck, eyes, shoulders, inset, torsoLength, hipSpan, correction:Float?
    let span:Float
    let origin:V2
    let yaw:Float
    let time:Double

    static func capture(_ f:PoseFrame,_ pose:TrackingFit,_ mask:Silhouette,side:Bool) -> ScanSample? {
        let q=pose.projection, size=V2(Float(f.width),Float(f.height))
        let u=unit(q.right), v=perpendicular(u), span=simd_length(q.right)*320
        let across=u*span, down=v*span
        var s=ScanSample(span:span,origin:q.origin,yaw:pose.yaw,time:f.time)
        func joint(_ key:String,_ threshold:Double=0.30) -> V2? {
            guard let j=f.joints[key],j.confidence>=threshold,(0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
            return V2(Float(j.x),Float(j.y))*size
        }
        func cut(_ p:V2,_ direction:V2,limit:Float=1.08) -> (w:Float,c:Float)? {
            guard let a=mask.edge(from:p,along:-direction,limit:limit),
                  let b=mask.edge(from:p,along:direction,limit:limit) else {return nil}
            return (a+b,(b-a)*0.5)
        }
        guard mask.inside(q.origin)==true else {return nil}
        // Three closely spaced cuts per band reject isolated matte holes.
        // Only use cross-sections with an observed edge on both sides.
        for i in 0..<33 {
            let z:Float = 1420-Float(i)*25
            let center=q.at(0,z)
            var hits=[Float]()
            for offset:Float in [-4,0,4] {
                guard let row=cut(center+offset*q.down,across), abs(row.c)<(side ? 0.32:0.19),
                      (0.19...1.89).contains(row.w) else {continue}
                // Below the armpit, a connected sleeve can inflate a flank.
                // Reject a merged stripe instead of inferring hidden skin.
                if i>=12 && !side && row.w>1.37 {continue}
                if side && row.w>1.32 {continue}
                hits.append(row.w)
            }
            if hits.count>=2 {s.sections[i]=median(hits)}
        }
        guard s.sections.compactMap({$0}).count>=5 else {return nil}
        s.shoulders=median((4...7).compactMap{s.sections[$0]})
        guard let envelope=s.shoulders,(side ? 0.36...1.31:0.91...1.86).contains(envelope) else {return nil}

        var top=[Float]()
        for x:Float in [-0.475,-0.42,0.42,0.475] {
            if let edge=mask.edge(from:q.origin+across*x+down*0.08,along:-down,limit:0.42) {
                top.append(edge-0.08)
            }
        }
        if top.count>=3 {s.inset=median(top)}
        var neckCuts=[Float]()
        for i in 0...9 {
            let p=q.origin-down*(0.215+Float(i)*0.019)
            if let edge=cut(p,across,limit:0.69),abs(edge.c)<0.17,(0.24...0.72).contains(edge.w) {
                neckCuts.append(edge.w)
            }
        }
        if neckCuts.count>=3 {s.neck=median(Array(neckCuts.sorted().prefix(3)))}
        // Measure the actual head outline. Use the eyes for a sampling level,
        // never the dimensions of a face rectangle that may stop at a mask.
        var eyeMid:V2?
        if let a=joint("left_eye"),let b=joint("right_eye") {
            eyeMid=(a+b)*0.5
            let d=simd_distance(a,b)/span
            if (0.105...0.32).contains(d) {s.eyes=d}
        }
        if let face=f.face {
            let d=simd_distance(face.leftEye,face.rightEye)/span
            if (0.105...0.32).contains(d) {
                eyeMid=(face.leftEye+face.rightEye)*0.5
                s.eyes=d
            }
        }
        if eyeMid == nil {eyeMid=f.head?.center}
        if let eye=eyeMid {
            var breadths=[Float]()
            for y:Float in [-0.10,-0.05,0,0.05,0.10] {
                if let c=cut(eye+y*down,across,limit:0.96),(0.29...1.02).contains(c.w) {breadths.append(c.w)}
            }
            if breadths.count>=3 {s.headWidth=median(breadths)}
            if !side, let chin=f.face?.chin, let crown=mask.edge(from:eye,along:-down,limit:0.72) {
                let below=simd_dot(chin-eye,v)/span
                let total=crown+below
                if (0.18...0.48).contains(below),(0.47...1.08).contains(total),
                   f.face?.gape ?? 0 < 12 {s.headHeight=total}
            }
        }
        // Use the hand detector only when the palm is open in the camera
        // plane. A folded hand would systematically shorten the fitted rays.
        for i in 0..<2 {
            if !side, let h=f.extremities.hands[i], h.points.count==21,
               let wrist=h.points[0],let a=h.points[5],let b=h.points[17],
               let knuckle=h.points[9], let tip=h.points[12] {
                let axis=tip-wrist
                let breadth=simd_distance(a,b)/span
                let length=simd_length(axis)/span
                let straight=simd_dot(unit(knuckle-wrist),unit(tip-knuckle))
                let transverse=abs(simd_dot(unit(axis),unit(a-b)))
                if straight>0.84,transverse<0.56,(0.11...0.31).contains(breadth),
                    (0.34...0.77).contains(length) {
                    s.widths[4+i]=breadth
                    s.lengths[4+i]=length
                }
            }
            if let foot=f.extremities.feet[i],let ankle=joint(i==0 ? "right_ankle":"left_ankle",0.39) {
                let direction=foot.direction
                let extent=simd_length(direction)/span
                if side,abs(pose.yaw)>1.13,(0.36...0.78).contains(extent) {s.lengths[10+i]=extent}
                if !side,abs(simd_dot(unit(direction),v))>0.67,(0.18...0.6).contains(extent) {
                    let normal=perpendicular(unit(direction))*span
                    var values=[Float]()
                    for t:Float in [0.48,0.59,0.7,0.79] {
                        if let row=cut(ankle+t*direction,normal,limit:0.28),
                           (0.19...0.44).contains(row.w),abs(row.c)<0.074 {values.append(row.w)}
                    }
                    if values.count>=3 {s.widths[10+i]=median(values)}
                }
            }
        }
        if side {return s}
        if let a=joint("left_shoulder"),let b=joint("right_shoulder") {
            let d=simd_distance(a,b)
            if d>12 {s.correction=clipped(span/d,0.91,1.09)}
        }
        if !pose.partial, let a=joint("left_hip"),let b=joint("right_hip") {
            let d=simd_distance((a+b)*0.5,q.origin)/span
            if (0.95...2.2).contains(d) {s.torsoLength=d}
            let spacing=simd_distance(a,b)/span
            if (0.32...0.82).contains(spacing),abs(a.y-b.y)<0.18*span {s.hipSpan=spacing}
        }
        for (index,name) in ["right_","left_"].enumerated() {
            for (i,keys) in [(0,("shoulder","elbow")),(2,("elbow","wrist")),(6,("hip","knee")),(8,("knee","ankle"))] {
                let g=i+index
                guard let a=joint(name+keys.0,0.39), let b=joint(name+keys.1,0.39) else {continue}
                let d=simd_distance(a,b)/span, nominal=AtlasEnvelope.limbLength[g]/320
                guard (0.57*nominal...1.45*nominal).contains(d) else {continue}
                s.lengths[g]=d
                let normal=perpendicular(unit(b-a))*span
                let w=AtlasEnvelope.limbWidth[g]/320
                var widths=[Float]()
                for t:Float in [0.26,0.38,0.5,0.62,0.74] {
                    guard let row=cut(a+(b-a)*t,normal,limit:w*1.06),abs(row.c)<0.34*w,
                          (0.55*w...1.61*w).contains(row.w) else {continue}
                    widths.append(row.w)
                }
                if widths.count>=3 {s.widths[g]=median(widths)}
            }
        }
        return s
    }
}

struct BodyScan {
    let frontOnly:Bool
    let paired:Bool
    private var phase:ScanStage = .front
    private var quality:ScanQuality = .searching
    private var started:Double?
    private var recent:ScanSample?, recentSide:ScanSample?
    private var front=[ScanSample](), side=[ScanSample](), current=[ScanSample]()
    private(set) var failed=false
    private var lastTime:Double?, lastSideTime:Double?
    private var lastPerson:Double?
    private var duration:Double {phase == .returning ? 0.78:phase == .front ? 1.25:1.12}
    private var minimum:Int {phase == .returning ? 7:phase == .front ? 11:9}
    private func fraction(_ samples:[ScanSample]) -> Double {
        guard let a=samples.first,let b=samples.last else {return 0}
        return min(1,Double(samples.count)/Double(minimum),(b.time-a.time)/duration)
    }
    var progress:Double {
        if paired {return min(fraction(current),fraction(side))}
        if frontOnly {return fraction(current)}
        let index:Double=phase == .front ? 0:phase == .side ? 1:2
        return (index + fraction(current))/3
    }
    var status:ScanStatus {
        ScanStatus(stage:phase,quality:quality,stageProgress:fraction(current),count:current.count,
                   frontOnly:frontOnly,paired:paired,sideProgress:paired ? fraction(side):0)
    }
    init(frontOnly:Bool,paired:Bool = false) {
        self.frontOnly=frontOnly
        self.paired=paired && !frontOnly
    }

    private mutating func clearWindow() {
        current.removeAll(keepingCapacity:true)
        if paired {side.removeAll(keepingCapacity:true)}
    }
    private mutating func resetSubject() {
        front.removeAll(); side.removeAll(); current.removeAll()
        phase = .front; recent=nil; recentSide=nil; lastPerson=nil
    }
    private mutating func reject(_ reason:ScanQuality,at t:Double) {
        quality=reason
        if let prior=current.last,t-prior.time>0.45 {clearWindow()}
    }

    // A side camera has its own pixel scale and orientation. Normalize in
    // that view before comparing silhouettes or combining atlas sections.
    private mutating func sample(_ f:PoseFrame,_ pose:TrackingFit,sideways:Bool,at t:Double) -> ScanSample? {
        let p=pose.projection, span=simd_length(p.right)*320
        guard span.isFinite,span>=70 else {reject(.closer,at:t);return nil}
        let width=Float(f.width),height=Float(f.height)
        let vertical=simd_dot(p.down,perpendicular(unit(p.right)))
        guard p.origin.x>0.48*span,p.origin.x<width-0.48*span,
              p.origin.y>=0.18*span,p.origin.y<height-0.29*span,
              vertical.isFinite,vertical>0 else {reject(.center,at:t);return nil}
        let yaw=abs(pose.yaw)
        if sideways {
            // Unlike a turning subject, the phone can establish a lateral
            // observation directly, without a bridged pose or oblique start.
            guard yaw>0.91, !paired || ((1.13...2.01).contains(yaw) && !pose.bridging)
            else {reject(.turn,at:t);return nil}
        } else {
            guard yaw<0.26, abs(f.face?.yaw ?? f.head?.yaw ?? 0)<0.53,
                  !pose.bridging,f.personCount==1 else {reject(.front,at:t);return nil}
        }
        let size=V2(width,height)
        guard let x=Silhouette.read(f.mask,size:size,{ m -> ScanSample? in
            guard let m else {return nil}
            return ScanSample.capture(f,pose,m,side:sideways)
        }) else {reject(.outline,at:t);return nil}
        return x
    }

    private static func moving(_ x:ScanSample,_ last:ScanSample?) -> Bool {
        guard let last,(0...0.44).contains(x.time-last.time) else {return false}
        let dt=Float(max(x.time-last.time,0.016))
        return simd_distance(last.origin,x.origin)>x.span*(0.028+0.41*dt) ||
            abs(last.span/x.span-1)>0.034+0.34*dt || abs(last.yaw-x.yaw)>0.058+0.73*dt
    }
    private static func drifted(_ x:ScanSample,_ first:ScanSample?) -> Bool {
        guard let first else {return false}
        return abs(x.span/first.span-1)>0.105 || simd_distance(first.origin,x.origin)>x.span*0.15 ||
            abs(first.yaw-x.yaw)>0.235
    }

    mutating func consume(_ f:PoseFrame,tracked pose:TrackingFit?,sideFrame:PoseFrame? = nil,
                          sideFit:TrackingFit? = nil) -> ScanResult? {
        guard !failed else {return nil}
        let t=f.time
        if !t.isFinite {failed=true;return nil}
        if let lastTime, t<=lastTime {return nil}
        lastTime=t
        if started == nil {started=t}
        if t-(started ?? t)>45 {failed=true;return nil}
        if f.personCount>1 || (paired && (sideFrame?.personCount ?? 0)>1) {
            // Never combine evidence across two occupants. Require a fresh sweep.
            resetSubject()
            reject(.single,at:t)
            return nil
        }
        guard let pose,pose.opacity>0.94,f.mask != nil else {
            if let seen=lastPerson,t-seen>1.50 {resetSubject()}
            reject(.searching,at:t)
            return nil
        }
        lastPerson=t
        var y:ScanSample?
        if paired {
            // Both clocks use host uptime. A slower phone frame may accompany
            // several Mac callbacks, but can contribute to only one pair.
            guard let phone=sideFrame,abs(phone.time-t)<=0.15,phone.personCount==1,
                  let sideFit,sideFit.opacity>0.94,phone.mask != nil else {
                reject(.searching,at:t)
                return nil
            }
            if let lastSideTime,phone.time<=lastSideTime {return nil}
            lastSideTime=phone.time
            guard let lateral=sample(phone,sideFit,sideways:true,at:t) else {return nil}
            y=lateral
        }
        let sideways = phase == .side
        guard let x=sample(f,pose,sideways:sideways,at:t) else {return nil}
        if let y {
            // A second frontal image can lose all its broad shoulder rows
            // to the profile width cap while retaining a narrow chest row.
            // Require actual overlap through the shoulder girdle.
            let overlap=(4...7).filter{x.sections[$0] != nil && y.sections[$0] != nil}
            guard overlap.count>=2 else {reject(.outline,at:t);return nil}
            if let a=y.shoulders,let b=x.shoulders,a/b>0.90 {reject(.turn,at:t);return nil}
        } else if let ref=front.first {
            guard (0.73...1.32).contains(x.span/ref.span) else {reject(.center,at:t);return nil}
            if let a=x.shoulders, let b=ref.shoulders {
                if sideways && a/b>0.90 {reject(.turn,at:t);return nil}
                if phase == .returning && abs(a/b-1)>0.21 {reject(.front,at:t);return nil}
            }
        }
        defer {recent=x;recentSide=y}
        if Self.moving(x,recent) || y.map({Self.moving($0,recentSide)}) == true {
            reject(.steady,at:t)
            return nil
        }
        if let prev=current.last,t-prev.time>0.45 {clearWindow()}
        if let y,let prev=side.last,y.time-prev.time>0.45 {clearWindow()}
        if Self.drifted(x,current.first) || y.map({Self.drifted($0,side.first)}) == true {
            clearWindow()
            quality = .steady
            return nil
        }
        quality = .capturing
        if let prev=current.last,t-prev.time<0.016 {return nil}
        if let y,let prev=side.last,y.time-prev.time<0.016 {return nil}
        current.append(x)
        if let y {side.append(y)}
        guard fraction(current)>=1, !paired || fraction(side)>=1 else {return nil}
        switch phase {
        case .front:
            front=current
            if frontOnly || paired {return finish()}
            phase = .side
        case .side:
            side=current
            phase = .returning
        case .returning:
            front += current
            return finish()
        }
        quality = phase == .side ? .turn:.front
        current.removeAll(keepingCapacity:true)
        recent=nil
        started=t
        return nil
    }

    private mutating func finish() -> ScanResult? {
        // Robust per-feature estimates leave missing rows missing. A high
        // dropout rate or a large median absolute deviation is not a scan.
        func consensus(_ values:[Float],of count:Int) -> Float? {
            guard values.count>=max(4,count/3),let value=median(values),
                  let mad=median(values.map{abs($0-value)}),mad<max(0.025,0.095*value) else {return nil}
            return value
        }
        func measured(_ samples:[ScanSample],_ feature:(ScanSample)->Float?) -> Float? {
            consensus(samples.compactMap(feature),of:samples.count)
        }
        func thickness(_ a:Float?,_ b:Float?,yaw:Float) -> Float? {
            // An elliptical cross-section at angle θ projects to a squared
            // diameter W² cos²θ + D² sin²θ. A true lateral view needs no
            // hidden opposite-side width to recover its depth.
            guard let b,abs(yaw)>0.91 else {return nil}
            if abs(cos(yaw))<0.17 {return b}
            guard let a else {return nil}
            let d2=(b*b-a*a*cos(yaw)*cos(yaw))/(sin(yaw)*sin(yaw))
            guard d2>0.04,d2<2.25 else {return nil}
            return sqrt(d2)
        }
        // Use the simultaneous width for foreshortening. A row observed
        // at different times by the two cameras cannot count as a pair.
        func depth(_ width:Float?,_ feature:(ScanSample)->Float?) -> Float? {
            if !paired {return measured(side){thickness(width,feature($0),yaw:$0.yaw)}}
            guard width != nil else {return nil}
            let values=zip(front,side).compactMap { f,s -> Float? in
                guard let w=feature(f) else {return nil}
                return thickness(w,feature(s),yaw:s.yaw)
            }
            return consensus(values,of:front.count)
        }
        var bands=[SIMD4<Float>]()
        for i in 0..<33 {
            let w=measured(front){$0.sections[i]}
            let d=depth(w){$0.sections[i]}
            let envelope:Float
            if i>=6 && i<12,let w,w<1.17 {envelope=AtlasEnvelope.core[i]}
            else {envelope=AtlasEnvelope.width[i]}
            // The outside contour includes soft tissue and clothing. Keep
            // some of the reference shape and damp differences from clothing.
            let x=w.map{clipped(1+($0*320/envelope-1)*0.57,0.82,1.23)} ?? 1
            let y=d.map{clipped(1+($0*320/AtlasEnvelope.depth[i]-1)*0.62,0.80,1.25)} ?? 1
            bands.append(SIMD4<Float>(x,y,w ?? 0,d ?? 0))
        }
        // Smooth the applied deformation only. The raw measured spans remain
        // available for the inspection view, including explicit coverage gaps.
        let raw=bands
        for i in bands.indices {
            for k in 0...1 {
                var sum:Float=0,weight:Float=0
                for j in max(0,i-2)...min(32,i+2) where raw[j][k+2]>0 {
                    let w=Float(3-abs(j-i))
                    sum += w*raw[j][k]; weight += w
                }
                if weight>0 {bands[i][k]=1+(sum/weight-1)*min(1,weight/6)}
            }
        }
        var limbs=[SIMD4<Float>]()
        for i in 0..<12 {
            let length=measured(i>=10 ? side:front){$0.lengths[i]}
            let width=measured(front){$0.widths[i]}
            let k=width.map{clipped(1+0.55*($0*320/AtlasEnvelope.limbWidth[i]-1),0.83,1.20)} ?? 1
            let a=length.map{clipped($0*320/AtlasEnvelope.limbLength[i],0.8,1.2)} ?? 1
            limbs.append(SIMD4<Float>(k,length ?? 0,width ?? 0,a))
        }
        let headWidth=measured(front){$0.headWidth}
        let headDepth=depth(headWidth){$0.headWidth}
        let length=measured(front){$0.torsoLength}
        func span(_ range:ClosedRange<Int>)->Float? {
            median(range.compactMap{bands[$0].z>0 ? bands[$0].z:nil})
        }
        let shape=ScanShape(bands:bands,limbs:limbs,frontViews:front.count,sideViews:side.count,
            headWidth:headWidth,headHeight:measured(front){$0.headHeight},headDepth:headDepth,
            neckWidth:measured(front){$0.neck},shoulderWidth:measured(front){$0.shoulders},
            chestWidth:span(8...12),waistWidth:span(15...19),hipWidth:span(22...26),torsoLength:length,
            hipSpan:measured(front){$0.hipSpan})
        guard shape.valid else {failed=true;return nil}
        let breadth=measured(front){$0.correction} ?? 1
        let top=measured(front){$0.inset} ?? 0.17
        return ScanResult(shape:shape,breadth:breadth,depth:clipped(0.45*top+0.55*0.17,0.14,0.21),
                          eyes:measured(front){$0.eyes})
    }
}

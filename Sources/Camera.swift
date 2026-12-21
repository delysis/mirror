import AppKit
import AVFoundation
import CoreImage
import CoreVideo
import Vision
import simd

/// Array order is anatomical right, then anatomical left, in native camera
/// pixels. Samples are only retained for short dropout recovery on this stream.
struct ExtremityPose {
    struct Hand {
        var points: [SIMD2<Float>?]   // wrist followed by four landmarks per ray
    }
    struct Foot {
        var direction: SIMD2<Float>   // projected vector from ankle to forefoot tip
        var toeLift:Float=0          // common MTP extension from visible sole contact
    }
    var hands: [Hand?] = [nil,nil]
    var feet: [Foot?] = [nil,nil]
}


struct CrowdPose {
    let id:Int
    let joints:[String:Landmark]
    // Keep detections intact for association diagnostics. Only the fit
    // may use the same measured endpoints with their labels exchanged.
    var aligned:[String:Landmark]?=nil
    var recoveredAfter:Double=0  // seconds from the pre-gap observation on a confirmed rejoin
    var partialMatch=false  // previously supported ID under a brief crop
}

/// Per-stream, short-lived associations. Keep only geometry between frames.
/// A new bystander must not take over simply because Vision changed its order.
struct CrowdTracker {
    static let retention=0.5
    // An individual landmark can drop out before the detector loses the
    // whole person. Its age never extends the ID lifetime.
    private static let geometryAge=0.70
    private static let predictionHorizon=0.22
    private typealias P=SIMD2<Double>
    private struct Track {
        let id:Int
        let cues:[P?]
        let direct:[P?]  // last measurement, before smoothing or filling gaps
        var seen:[Double]
        let span:Double
        let time,supported:Double
        let separated:Double? // last observation away from competing centers
        var velocity=P.zero
        var lag=P.zero
        var arms:ArmHistory?
        // A second path can distinguish a crossing from a coherent
        // detector jump on the first frame back. Never render this guess.
        var coast:Coast?

        // A shoulder or hip can return on the other side of a still
        // torso. Only discount its old offset when both centers agree.
        // A change in the neck-to-root vector can signal a different
        // person at the same location. Keep more of the shape test then.
        func shapeFloor(_ current:[P?],span:Double)->Double {
            guard let neck=direct[2],let waist=direct[5],
                  let upper=current[2],let lower=current[5],
                  simd_distance(neck,upper)<0.30*span,
                  simd_distance(waist,lower)<0.30*span else {return 1}
            return simd_distance(neck-waist,upper-lower)/span
        }

        func reliability(_ k:Int,at now:Double,floor:Double)->Double {
            guard floor<1,now>time,k<6,k%3 != 2,direct[k]==nil else {return 1}
            let dt=now-time
            return max(floor,dt/max(dt,now-seen[k]))
        }
    }
    // Offset is relative to the last accepted torso observation. The
    // timestamp and velocity stay fixed at the start of the gap.
    private struct Coast {
        let offset,velocity:P
        let since:Double
        func predicted(after dt:Double)->P {offset+velocity*dt}
        func valid(at time:Double,step:Double)->Bool {
            step>0 && step<=predictionHorizon*0.5 && time-since<=retention
        }
    }
    private struct Edge {
        var cost:Double
        let returnCost:Double?
        let exchange,shapeError,shapeFloor:Double
        let rejoined,pairedOnly:Bool
        let old,new:Int
        let residual,motion:P
        let count:Double
        let cues:[P?]
    }
    private struct Candidate {
        let joints:[String:Landmark]
        let center:P
        var cues:[P?]
        var direct:[P?]
        var aligned:[String:Landmark]?=nil
        var recoveredAfter:Double=0
        var separated=false
        let complete,weak:Bool
        let hasHips:Bool
        let span,priority:Double

        // Confidence may change when a crop repeats the same detection.
        // Keep one whole observation. Never construct a hybrid skeleton.
        func covers(_ other:Candidate)->Bool {
            joints.count>=other.joints.count && other.joints.allSatisfy { key,point in
                guard let match=joints[key] else {return false}
                return point.x==match.x && point.y==match.y
            }
        }

        var resolved:Bool {
            complete && direct[3] != nil && direct[4] != nil && joints.count>=12
        }
        // Two walkers can briefly share a sightline. Require recent
        // separation on each trajectory. An echo must never renew its
        // own evidence, or count twice beside another overlapping body.
        func overlaps(_ other:Candidate)->Bool {
            simd_distance(center,other.center)<0.25*min(span,other.span)
        }
        func crossing(_ tracks:[Track],at time:Double,among observed:[Candidate],pixels:P)->Bool {
            guard tracks.count>=2 else {return false}
            // The same pair must have been seen apart at the same
            // instant. Alternating IDs beside a third person is insufficient.
            var owners=[Double:Int]()
            for track in tracks {
                let dt=time-track.time
                guard dt<=CrowdTracker.predictionHorizon,let seen=track.separated,
                      time-seen<=CrowdTracker.retention,
                      let l=track.direct[0],let r=track.direct[1] else {continue}
                let prior=(l+r)*0.5
                let error=prior+track.velocity*dt-center
                guard simd_length(error)+abs(track.span-span)<0.32*span else {continue}
                // A visitor can leave just when the two centers meet.
                // Their last arm path can rule out the remaining pose.
                if let arms=track.arms,arms.observed==track.time,
                   CrowdTracker.armKeys.enumerated().contains(where:{ i,key in
                       guard let p=joints[key],p.confidence>=0.4 else {return false}
                       let offset=P(p.x,p.y)*pixels-center
                       return simd_distance(arms.points[i]-prior,offset)>span*(0.08+3*dt)
                   }) {continue}
                owners[seen,default:0]+=1
            }
            guard let count=owners.values.max(),count>=2 else {return false}
            return observed.filter{overlaps($0)}.count<=count
        }
        func reversed(from other:Candidate)->Bool {
            guard let l=direct[0],let r=direct[1],let a=other.direct[0],let b=other.direct[1] else {return false}
            return simd_dot(l-r,a-b)<0
        }
        var torsoConfidence:Double {
            ["left_shoulder","right_shoulder","left_hip","right_hip"].reduce(0) {
                $0+(joints[$1]?.confidence ?? 0)
            }
        }
        // Overlapping crops can report a slightly displaced copy.
        // Require agreement across the shared points, including distal
        // joints. A large single disagreement rules out a repeat.
        func repeats(_ other:Candidate,pixels:P,limit budget:Double)->Bool {
            // Without a shoulder pair, two fragments can even share a
            // bad neck midpoint. Use the tighter splice tolerance.
            let limit=complete || other.complete ? budget:budget*0.75
            guard min(joints.count,other.joints.count)>=8,
                  !complete || !other.complete || simd_distance(center,other.center)<=limit*1.5 else {return false}
            // A bilateral label swap must agree across the entire
            // pose under one permutation. Never swap individual points.
            let flip=reversed(from:other)
            if flip && !(resolved && other.resolved) {return false}
            var count=0,shared=0,energy=0.0
            var upper=false,lower=false
            for (key,p) in joints {
                let name:String
                if flip && key.hasPrefix("left_") {name="right_"+key.dropFirst(5)}
                else if flip && key.hasPrefix("right_") {name="left_"+key.dropFirst(6)}
                else {name=key}
                guard let q=other.joints[name] else {continue}
                shared+=1
                let d=simd_length_squared(P(p.x-q.x,p.y-q.y)*pixels)
                guard d<=2.25*limit*limit else {return false}
                if min(p.confidence,q.confidence)>=0.4 {
                    count+=1
                    if key.hasSuffix("_shoulder") {upper=true}
                    if key=="root" || key.hasSuffix("_hip") || key.hasSuffix("_knee") || key.hasSuffix("_ankle") {lower=true}
                }
                energy+=d
            }
            // Different crops can each lose a different landmark.
            // Never infer a duplicate from just the face or just the legs.
            return count>=8 && upper && lower && energy<=Double(shared)*limit*limit
        }

        // A wrist can be missing from the only chart with usable eyes.
        // Compare fits only for geometrically redundant detections, before
        // choosing the more complete one. Never update a live tracker here.
        func canFit(width:Int,height:Int)->Bool {
            var probe=Registration()
            return probe.update(joints:joints,people:1,width:width,height:height,time:0,group:true) != nil
        }

        // Overlapping detections can repeat a subset of another body or
        // splice two bodies together. Only use fully supported originals
        // as donors. Reciprocal blends have no independent donors.
        // A single distinct measurement preserves the candidate.
        static func removeCopies(from observed:inout [Candidate],width:Int,height:Int,tracks:[Track],time:Double) {
            guard observed.count>1 else {return}
            let pixels=P(Double(width),Double(height))
            // RMS budget in source pixels, 1.6 px at 720p. Bound the
            // per-point cap independently of large sensor resolutions.
            let limit=min(3,Double(min(width,height))/450)
            // Sort first so the winner of an exact tie is independent of
            // detector order. Keep distinct measurements at the same center.
            observed.sort(by:precedes)
            // Measure separation before pruning. Losing a copy cannot
            // establish fresh evidence for two independent trajectories.
            for i in observed.indices where !observed[i].weak {
                let nearby=observed.indices.contains { i != $0 && observed[i].overlaps(observed[$0]) }
                observed[i].separated = !nearby
            }
            var unique=[Candidate]()
            for candidate in observed {
                if let i=unique.firstIndex(where:{ old in
                    if old.center==candidate.center {
                        if old.joints.count==candidate.joints.count && old.covers(candidate) {return true}
                        if old.complete && candidate.complete && old.hasHips && candidate.hasHips &&
                            (old.covers(candidate) || candidate.covers(old)) {return true}
                    }
                    return old.repeats(candidate,pixels:pixels,limit:limit) &&
                           !old.crossing(tracks,at:time,among:observed,pixels:pixels)
                }) {
                    // Weak tracks cannot acquire an ID. Keep the first
                    // (strong) chart even if the hint has more joints.
                    if unique[i].weak != candidate.weak {continue}
                    let oldFits=unique[i].canFit(width:width,height:height)
                    let newFits=candidate.canFit(width:width,height:height)
                    let old=unique[i]
                    if oldFits != newFits {
                        if newFits {unique[i]=candidate}
                    } else if candidate.complete != old.complete {
                        if candidate.complete {unique[i]=candidate}
                    } else if candidate.reversed(from:old) {
                        if candidate.torsoConfidence>old.torsoConfidence {unique[i]=candidate}
                    } else if candidate.joints.count>old.joints.count ||
                                (candidate.joints.count==old.joints.count && candidate.torsoConfidence>old.torsoConfidence) {
                        unique[i]=candidate
                    }
                } else {
                    unique.append(candidate)
                }
            }
            observed=unique
            let full=observed.filter { $0.complete && $0.direct[3] != nil && $0.direct[4] != nil }
            // Splices must match multiple independent sources point by
            // point. Use a tighter radius than for two complete copies.
            func supplies(_ donor:Candidate,_ body:Candidate,_ key:String,_ point:Landmark)->Bool {
                guard donor.joints.count>=body.joints.count,let q=donor.joints[key] else {return false}
                if point.x==q.x && point.y==q.y {return true}
                guard donor.resolved,body.resolved,min(point.confidence,q.confidence)>=0.4 else {return false}
                return simd_length(P(point.x-q.x,point.y-q.y)*pixels)<=limit*0.75
            }
            let donors=full.indices.compactMap { i -> Candidate? in
                let body=full[i]
                let independent=body.joints.contains { key,point in
                    !full.indices.contains { j in
                        i != j && supplies(full[j],body,key,point)
                    }
                }
                return independent ? body:nil
            }
            observed.removeAll { body in
                // Even an incomplete chart can take the original's ID.
                if donors.contains(where: { donor in
                    !donor.weak && donor.joints.count>body.joints.count && donor.covers(body)
                }) {return true}
                guard donors.count>1,body.complete,body.direct[5] != nil,
                      body.direct[3] != nil || body.direct[4] != nil else {return false}
                let others=donors.filter { donor in
                    donor.joints != body.joints && body.joints.contains { supplies(donor,body,$0.key,$0.value) }
                }
                // Two copies with different broken joints are not evidence
                // for a splice. Require spatially distinct sources.
                guard let first=others.first,others.contains(where:{ !first.overlaps($0) }),
                      body.joints.allSatisfy({ key,point in others.contains { supplies($0,body,key,point) } })
                      else {return false}
                // Never drop the only usable measurement in favor of
                // otherwise plausible, but unfit, donor fragments.
                return body.weak || !body.canFit(width:width,height:height) ||
                    others.contains { !$0.weak && $0.canFit(width:width,height:height) }
            }
        }

        static func precedes(_ a:Candidate,_ b:Candidate)->Bool {
            if a.weak != b.weak {return !a.weak}
            if a.complete != b.complete {return a.complete}
            if a.priority != b.priority {return a.priority>b.priority}
            if a.center.x != b.center.x {return a.center.x<b.center.x}
            if a.center.y != b.center.y {return a.center.y<b.center.y}
            // Distinct bodies can share quantized torso measurements.
            // Break exact ties without relying on detector order.
            if a.joints.count != b.joints.count {return a.joints.count>b.joints.count}
            for key in Set(a.joints.keys).union(b.joints.keys).sorted() {
                guard let x=a.joints[key],let y=b.joints[key] else {return a.joints[key] != nil}
                if x.x != y.x {return x.x.isTotallyOrdered(belowOrEqualTo:y.x)}
                if x.y != y.y {return x.y.isTotallyOrdered(belowOrEqualTo:y.y)}
                if x.confidence != y.confidence {return x.confidence.isTotallyOrdered(belowOrEqualTo:y.confidence)}
            }
            return false
        }
    }
    private var tracks=[Track]()
    private var lastGroup:Double?
    private var primary:Int?
    private var nextID=1
    private var size=P.zero

    // Keep arms out of torso association. Reorder only complete, current
    // measurements, and only after the torso has an established owner.
    private static let armKeys=["left_elbow","right_elbow","left_wrist","right_wrist"]
    private struct ArmHistory {
        var points:[P]
        let since,observed:Double
    }
    private struct ArmMatch {
        let index:Int
        let history:ArmHistory
        let points,expected:[P]
        let cues:[P?]
        let span,dt:Double

        // Longest visible upper arm in units of projected torso span.
        private func reach(_ source:ArmMatch,flip:Bool=false)->Double {
            var length=0.0
            for i in 0...1 {
                if let p=cues[i] {length=max(length,simd_distance(p,source.points[flip ? 1-i:i]))}
            }
            return length/span
        }

        func accepts(_ source:ArmMatch)->Bool {
            let flip=index==source.index
            let proposed=reach(source,flip:flip)
            guard proposed<1 else {return false}
            if flip {
                // Crossed wrists are common. Require a stretched upper arm.
                guard reach(self)>1 else {return false}
            } else {
                // A bad initial assignment can look stable. An exchange
                // must also improve the current pair's combined geometry.
                guard reach(self)+source.reach(source)>proposed+source.reach(self)+0.10 else {return false}
            }
            for k in [0,2] {
                func error(_ p:[P],_ reverse:Bool)->Double {
                    let a=reverse ? k+1:k,b=reverse ? k:k+1
                    return max(simd_distance(expected[k],p[a]),simd_distance(expected[k+1],p[b]))
                }
                let before=error(points,false),after=error(source.points,flip)
                guard before>span*(0.20+dt),after<span*(0.14+5*dt),after<0.65*before else {return false}
            }
            return true
        }
    }

    private static func alignArms(_ tests:[ArmMatch],_ observed:inout [Candidate],_ matches:inout [Int:Track]) {
        // Each assignment must be unique and reciprocal. A self-match
        // reverses sides, a mutual match trades both arm chains intact.
        let choices=tests.map { target -> Int? in
            let possible=tests.indices.filter {target.accepts(tests[$0])}
            return possible.count==1 ? possible[0]:nil
        }
        for (i,test) in tests.enumerated() {
            guard let j=choices[i],choices[j]==i else {continue}
            let source=tests[j],index=test.index
            var fit=observed[index].aligned ?? observed[index].joints
            var history=test.history
            for (k,key) in armKeys.enumerated() {
                let other=i==j ? (k ^ 1):k
                fit[key]=observed[source.index].joints[armKeys[other]]
                history.points[k]=source.points[other]
            }
            observed[index].aligned=fit
            // Corrections cannot renew their own evidence.
            matches[index]?.arms=history
        }
    }

    // Each torso row stores left, right, then center. Test only the
    // measurements on this association edge, before smoothing or gap fill.
    private static func reversed(_ row:Int,from old:Track,to new:Candidate,
                                 span:Double,time:Double)->Bool {
        guard let l=new.cues[row],let r=new.cues[row+1],
              time-min(old.seen[row],old.seen[row+1])<=retention else {return false}
        let margin=span*(row==0 ? 0.50:0.30)
        let now=l-r
        guard simd_length_squared(now)>margin*margin else {return false}
        if let a=old.direct[row],let b=old.direct[row+1] {
            // With only one axis to judge the turn, require full width
            // on both frames. A fast pivot can skip profile completely.
            if row==3 && (old.direct[0]==nil || old.direct[1]==nil) &&
               min(simd_length_squared(a-b),simd_length_squared(now))<0.25*span*span {return false}
            return simd_length_squared(a-b)>margin*margin && simd_dot(a-b,now) < -margin*margin
        }

        // One endpoint just returned. Require a simultaneous reversal
        // of the other pair. Its midpoint measures translation even
        // when mislabeled. The surviving point must match its opposite.
        let peer=3-row
        guard time-old.time<=0.10,let prior=old.direct[row] ?? old.direct[row+1],
              let a=old.direct[peer],let b=old.direct[peer+1],
              let x=new.cues[peer],let y=new.cues[peer+1] else {return false}
        let width=span*(peer==0 ? 0.50:0.30)
        guard simd_dot(a-b,x-y) < -width*width,
              simd_dot(a-b,now) < -0.10*span*span else {return false}
        let target=prior+((x+y)-(a+b))*0.5
        let left=old.direct[row] != nil
        return simd_distance(target,left ? r:l)<margin*0.5 && simd_distance(target,left ? l:r)>margin
    }

    // A different person can emerge in the same place after an occlusion.
    // A depth change scales lengths together. A turn can narrow both
    // widths. Compare proportions only when both poses are broad.
    private static func incompatibleShape(_ a:[P?],_ b:[P?],distant:Bool)->Bool {
        func spans(_ points:[P?])->SIMD4<Double>? {
            guard let l=points[0],let r=points[1],let neck=points[2],
                  let h=points[3],let g=points[4],let root=points[5] else {return nil}
            let length=simd_distance(neck,root)
            let shoulders=simd_distance(l,r),hips=simd_distance(h,g)
            guard length>20,shoulders>0.43*length,hips>0.23*length else {return nil}
            let trunk=simd_length((l+r)-(h+g))*0.5
            guard trunk>0 else {return nil}
            return SIMD4(shoulders,hips,length,trunk)
        }
        guard let first=spans(a),let last=spans(b),
              let n=a[2],let nose=a[6],let m=b[2],let tip=b[6] else {return false}
        let ratio=first.z>last.z ? last/first:first/last
        // Beyond the motion prediction window a tiny stationary return
        // has little evidence of identity. Require consistent relative
        // shoulder width, hip width and torso length. Keep the motion
        // model for walkers crossing the old location.
        if distant,simd_distance(n,m)<0.4*min(first.z,last.z),
           max(ratio.x,ratio.y,ratio.z)>1.14*min(ratio.x,ratio.y,ratio.z) {return true}
        // A fold can shorten the torso but often brings the face closer.
        let smaller=min(ratio.x,ratio.y)
        let (longHead,shortHead)=first.z>last.z ? (nose-n,tip-m):(tip-m,nose-n)
        return smaller>1.10 && max(ratio.z,ratio.w)<0.88 &&
               simd_length(shortHead)<1.10*simd_length(longHead) &&
               simd_distance(nose-n,tip-m)<0.12*max(first.z,last.z)
    }

    mutating func update(_ candidates:[[String:Landmark]],width:Int,height:Int,time:Double)->[CrowdPose] {
        let pixels=P(Double(width),Double(height))
        guard width>0,height>0,time.isFinite else {return []}
        if pixels != size {tracks.removeAll();size=pixels}
        tracks.removeAll {time<$0.time || time-$0.time>Self.retention}
        let shortSide=min(pixels.x,pixels.y)
        let minimum=max(12,0.03*shortSide)
        var observed=[Candidate]()
        for joints in candidates {
            func point(_ name:String)->P? {
                guard let j=joints[name],(0.25...1).contains(j.confidence),
                      (0...1).contains(j.x),(0...1).contains(j.y) else {return nil}
                return P(j.x,j.y)*pixels
            }
            let l=point("left_shoulder"),r=point("right_shoulder")
            let neck=point("neck")
            guard let shoulder=l ?? r ?? neck else {continue}
            let center:P,across:Double
            if let l,let r {center=(l+r)*0.5;across=simd_distance(l,r)}
            else {center=neck ?? shoulder;across=0}
            let hip=point("root") ?? point("right_hip") ?? point("left_hip")
            let torso=hip.map {simd_distance($0,center)*0.64} ?? 0
            // A neck with hips or a single shoulder can briefly continue
            // an existing ID. Never acquire someone from that alone.
            var weak=(l==nil && r==nil) || (across==0 && hip==nil)
            if weak && (candidates.count<2 || tracks.isEmpty || neck==nil) {continue}
            let span:Double
            if weak && hip==nil,let neck {span=2*simd_distance(neck,shoulder)}
            else {span=max(across,torso)}
            // Preserve the identity of a distant, resolved torso through
            // a handoff. A partial hint cannot create a tiny new track.
            if span<minimum {
                let floor=max(12,0.025*shortSide)
                guard span+min(1,shortSide/720)>=floor, l != nil, r != nil,
                      point("left_hip") != nil, point("right_hip") != nil else {continue}
                // Subpixel noise at the cutoff can briefly hide both
                // copies. Permit continuity only, never a new identity.
                if span<floor {weak=true}
            }
            let fromCenter=simd_distance(center/pixels,P(repeating:0.5))
            let score=span*(1-fromCenter)*(across>=minimum ? 1:0.55)
            // Keep the independently moving head cue last for weighting.
            let cues=[l,r,neck,point("left_hip"),point("right_hip"),point("root"),point("nose")]
            let candidate=Candidate(joints:joints,center:center,cues:cues,direct:cues,
                                    complete:l != nil && r != nil,weak:weak,hasHips:hip != nil,span:span,priority:score)
            observed.append(candidate)
        }
        Candidate.removeCopies(from:&observed,width:width,height:height,tracks:tracks,time:time)
        observed.sort(by:Candidate.precedes)
        guard !observed.isEmpty else {return []}

        // A crossing can leave only one detection for several frames.
        // Keep group matching for the same window as the absent subjects,
        // but do not carry hidden offsets through a solo turn.
        if tracks.isEmpty {lastGroup=nil}
        if observed.count>1 {lastGroup=time}
        let competing=lastGroup.map {time-$0<=Self.retention} ?? false

        // Compare the same landmarks in both observations. A lone
        // shoulder jumping to the other side is not torso motion.
        var edges=[Edge]()
        for (i,old) in tracks.enumerated() {
            let dt=time-old.time
            let horizon=min(dt,Self.predictionHorizon)
            let predicted=old.velocity*horizon+old.lag
            // When a pair was already narrowing before a gap, the unseen
            // motion may have taken it through profile. Trust the new labels.
            let narrowing=competing && dt>0.10 && [0,3].contains { k in
                guard let a=old.direct[k],let b=old.direct[k+1],
                      let p=old.cues[k],let q=old.cues[k+1] else {return false}
                return simd_length(a-b)<0.92*simd_length(p-q)
            }
            // Slow capture alone is not an individual tracking gap.
            let interrupted=competing && dt>0.10 && tracks.contains { $0.time>old.time }
            for (j,new) in observed.enumerated() {
                let span=(old.span+new.span)*0.5
                if new.weak && time-old.supported>0.35 {continue}
                if interrupted,Self.incompatibleShape(old.direct,new.direct,
                    distant:dt>Self.predictionHorizon && span<0.04*shortSide) {continue}
                // A full-width pair reversing abruptly during a crossing
                // suggests a detector label swap. A turn passes through
                // profile. Compare consecutive measured axes here, since
                // the smoothed cues can keep pointing the old way.
                var cues=new.cues
                if competing && dt<=0.40 && !narrowing {
                    for row in [0,3] where Self.reversed(row,from:old,to:new,span:span,time:time) {
                        cues.swapAt(row,row+1)
                    }
                    // A noisy first observation can itself be backwards.
                    // Never split two clearly agreeing axes into a twist.
                    if (cues[0] != new.cues[0]) != (cues[3] != new.cues[3]),
                       let l=cues[0],let r=cues[1],let a=cues[3],let b=cues[4],
                       simd_dot(l-r,a-b) < -0.10*span*span {
                        cues=new.cues
                    }
                }
                let floor=competing ? old.shapeFloor(cues,span:span):1
                var count=0.0,error=0.0
                var start=P.zero,end=P.zero,aa=0.0,bb=0.0
                for (k,pair) in zip(old.cues,cues).enumerated() {
                    let (a,b)=pair
                    guard let a,let b else {continue}
                    guard time-old.seen[k]<=Self.geometryAge else {continue}
                    // A head turn can move the nose across a still chest.
                    // Keep more weight on it when the hips vanish.
                    let weight=k==old.cues.count-1 ? (competing && new.hasHips ? 0.03:0.25)
                        : old.reliability(k,at:time,floor:floor)
                    let change=b-a
                    start+=a*weight;end+=b*weight
                    aa+=weight*simd_length_squared(a);bb+=weight*simd_length_squared(b)
                    error+=weight*simd_length_squared(change-predicted)
                    count+=weight
                }
                // A weak crop needs two shared points. If the visible
                // shoulder switches sides, the neck and nose can still agree.
                guard count>(new.weak ? 1:0) else {continue}
                // Compare the spread of the *common* cues only. A sudden
                // near/far substitution can have almost zero center motion.
                if count>1 {
                    let u=aa-simd_length_squared(start)/count
                    let v=bb-simd_length_squared(end)/count
                    // With several common points a sudden size discontinuity
                    // is stronger evidence of a new entrant than translation.
                    let minRatio=competing && dt<0.10 && count>=5 ? 0.36:0.16
                    if max(u,v)>minimum*minimum && min(u,v)<minRatio*max(u,v) {continue}
                }
                let squared=error/count
                let limit=(new.weak ? 0.30:0.82+2*horizon)*span
                let motion=(end-start)/count,residual=motion-predicted
                // As extrapolation gets less certain, relative torso shape
                // carries more information than the predicted center.
                let shape=max(0,squared-simd_length_squared(residual))
                let weight=min(5,dt*20)
                var cost=sqrt(squared+weight*shape)/span

                // A coherent first return can put the next measurement
                // outside its normal gate. Compare the same torso against
                // the pre-gap path before discarding it. This alternate
                // needs a tight match and never extends the ID lifetime.
                // Three common cues still test relative geometry if the
                // hips drop out on the frame after the initial return.
                var recovery:P?
                var pairedOnly=false
                if let coast=old.coast,coast.valid(at:time,step:dt),count>=3 {
                    let delta=motion-coast.predicted(after:dt)
                    let d=sqrt(simd_length_squared(delta)+(1+weight)*shape)/span
                    // Distances include shape error in body widths. Favor
                    // recent evidence unless the older path wins clearly.
                    // A complete torso gives a more precise prediction.
                    // Allow modest extra motion error for a cropped return.
                    if d<(count>=6 ? 0.14:0.20),d+0.06<cost {
                        cost=d+0.06
                        recovery=delta
                    } else if squared>=limit*limit,d<0.50,count>=4 {
                        // A rebound after a dropout can throw the correct
                        // candidate outside the step limit. Keep this edge
                        // only for a reciprocal exchange with strong shape
                        // evidence. It cannot acquire a new observation.
                        pairedOnly=true
                        recovery=delta
                        cost=d
                    }
                }
                // A pair can slow down or turn back while hidden. Keep a
                // stopped prediction only for a reciprocal shape check.
                // It cannot claim a detection on its own.
                if recovery==nil && squared>=limit*limit {
                    guard competing,dt>Self.predictionHorizon*0.5,count>=5,
                          simd_length_squared(motion-old.lag)+shape<limit*limit else {continue}
                    pairedOnly=true
                }

                // Two walkers emerging together may have already crossed
                // beyond the prediction horizon. For reciprocal exchanges
                // only, measure distance to the segment between braking
                // uniformly to rest (half travel) and coasting. Open the
                // segment gradually after half the horizon. Keep the gate
                // and greedy cost unchanged for an entrant or stale rival.
                var exchange=cost
                let earliest=max(dt,Self.predictionHorizon)*0.5
                let speedSquared=simd_length_squared(old.velocity)
                if dt>earliest,speedSquared>0 {
                    let travel=motion-old.lag
                    let duration=simd_dot(travel,old.velocity)/speedSquared
                    let offPath=travel-old.velocity*min(dt,max(earliest,duration))
                    exchange=sqrt(simd_length_squared(offPath)+(1+weight)*shape)/span
                }
                let shapeError=sqrt(shape)/span
                let age=dt*0.35
                let returning=competing && dt>0.10 && count>=5 && recovery==nil
                    ? sqrt(squared+min(8,dt*30)*shape)/span+age:nil
                edges.append(Edge(cost:cost+age,returnCost:returning,exchange:exchange,
                                  shapeError:shapeError,shapeFloor:floor,
                                  rejoined:recovery != nil,pairedOnly:pairedOnly,
                                  old:i,new:j,residual:recovery ?? residual,
                                  motion:motion,count:count,cues:cues))
            }
        }
        // Several walkers may have only one possible assignment. If
        // all were absent, give shape more weight than stale velocity.
        // Displacing an active walker needs a visible discontinuity.
        if edges.contains(where:{$0.returnCost != nil}) {
            let available=edges.indices.filter {!edges[$0].pairedOnly}
            let choices=Dictionary(grouping:available,by:{edges[$0].old})
            for group in Dictionary(grouping:available,by:{edges[$0].new}).values where group.count>1 {
                guard group.allSatisfy({choices[edges[$0].old]?.count==1}) else {continue}
                if group.allSatisfy({edges[$0].returnCost != nil}) {
                    for k in group {
                        if let alternate=edges[k].returnCost {edges[k].cost=alternate}
                    }
                } else if group.count==2,let k=group.first(where:{edges[$0].returnCost != nil}),
                          let j=group.first(where:{edges[$0].returnCost==nil}) {
                    let alt=edges[k],current=edges[j],active=tracks[current.old]
                    // Both recent centers must overlap this measurement.
                    // A slow change in depth can look abrupt against the
                    // filtered shape. Check the unfiltered step and reject
                    // ongoing motion or a gap in the current observations.
                    guard !current.rejoined,min(alt.count,current.count)>=6,
                          time>active.time,time-active.time<0.06,
                          !tracks.contains(where:{$0.time>active.time}),
                          !active.direct.prefix(6).contains(nil),
                          !tracks[alt.old].direct.prefix(6).contains(nil),
                          simd_length(alt.motion)<0.30*tracks[alt.old].span,
                          simd_length(current.motion)<0.25*active.span,
                          current.shapeError>0.045,alt.shapeError<0.025,
                          alt.shapeError*2<current.shapeError,
                          let neck=active.direct[2],let root=active.direct[5],
                          let upper=active.cues[2],let lower=active.cues[5],
                          let now=current.cues[2],let waist=current.cues[5] else {continue}
                    let last=simd_distance(neck,root)
                    let change=abs(last-simd_distance(now,waist))
                    guard change>0.05*last,change>2*abs(last-simd_distance(upper,lower)) else {continue}
                    edges[k].cost=alt.shapeError
                }
            }
        }
        edges.sort {$0.cost<$1.cost}
        // Start with the cheapest available edges. At a crossing the cheapest
        // edge can force a very poor match for its neighbor. Test exchanges
        // among simultaneous tracks only, so a stale track cannot displace
        // a new measurement. At most five tracks, ten pairs.
        var used=Set<Int>(),targets=Set<Int>(),chosen=[Int]()
        for k in edges.indices {
            let e=edges[k]
            guard !e.pairedOnly,!used.contains(e.old),!targets.contains(e.new) else {continue}
            used.insert(e.old)
            targets.insert(e.new)
            chosen.append(k)
        }

        // With one side hidden, two assignments can be scored on different
        // sets of joints. Compare both on the same measured torso axis.
        // Its length generally changes more slowly than its midpoint,
        // especially when both people reverse direction at a crossing.
        func axisCost(_ edge:Edge)->Double? {
            let old=tracks[edge.old]
            guard let neck=old.direct[2],let root=old.direct[5],
                  let upper=edge.cues[2],let lower=edge.cues[5] else {return nil}
            let predicted=old.velocity*min(time-old.time,Self.predictionHorizon)+old.lag
            let motion=simd_length(((upper-neck)+(lower-root))*0.5-predicted)
            let change=abs(simd_distance(neck,root)-simd_distance(upper,lower))
            return (motion+4*change)/old.span
        }

        // Someone can turn back while hidden and travel almost no net
        // distance. During an ambiguous return, cap the motion penalty
        // only if both torso shapes fit closely and BOTH alternatives
        // disagree. A single clean torso cannot decide for a neighbor.
        func pairCost(_ a:Edge,_ b:Edge,against c:Edge,_ d:Edge)->Double {
            let moving=a.exchange+b.exchange
            let fallback=a.pairedOnly ? Double.infinity:moving
            let dt=time-tracks[a.old].time
            let gap=dt>Self.predictionHorizon*0.5
            let common=min(a.count,b.count,c.count,d.count)
            let shape=max(a.shapeError,b.shapeError)
            guard gap || tracks[a.old].coast?.valid(at:time,step:dt)==true ||
                  tracks[b.old].coast?.valid(at:time,step:dt)==true,
                  common>=4,shape<0.05 else {return fallback}
            if shape>=0.04 || min(c.shapeError,d.shapeError)<=0.08 {
                // A stopped pair can look like a crossing if the torsos
                // project to similar widths. Require both to return in
                // place and both head heights to reject the exchange.
                // Lateral nose motion can just be a turn.
                // A first return has to land at rest. On the next
                // sample allow the pair to start moving apart again.
                let still=gap ? 0.04:0.15
                guard !a.pairedOnly,common>=6,simd_length(a.motion)<still*tracks[a.old].span,
                      simd_length(b.motion)<still*tracks[b.old].span else {return fallback}
                func height(_ edge:Edge)->Double? {
                    let old=tracks[edge.old]
                    guard let nose=edge.cues[6],let prior=old.cues[6],
                          time-old.seen[6]<=Self.retention else {return nil}
                    let span=(old.span+observed[edge.new].span)*0.5
                    return abs(nose.y-prior.y-edge.motion.y)/span
                }
                guard let ah=height(a),let bh=height(b),let ch=height(c),let dh=height(d),
                      max(ah,bh)<0.06,min(ch,dh)>0.08 else {return fallback}
            }
            return min(moving,0.15+a.shapeError+b.shapeError)
        }
        func lengthError(_ edge:Edge)->Double {
            func torso(_ cues:[P?])->Double? {
                guard let l=cues[0],let r=cues[1],let h=cues[3],let g=cues[4] else {return nil}
                return simd_length((l+r)-(h+g))*0.5
            }
            let old=tracks[edge.old]
            guard torso(old.direct) != nil,let before=torso(old.cues),
                  let now=torso(edge.cues) else {return 0}
            return abs(now-before)/old.span
        }
        func travelError(_ edge:Edge,stopped:Bool)->Double {
            let old=tracks[edge.old]
            let error=stopped ? edge.motion-old.lag:edge.residual
            return simd_length_squared(error)/(old.span*old.span)
        }
        for i in chosen.indices {
            for j in 0..<i {
                let a=edges[chosen[i]],b=edges[chosen[j]]
                guard !a.pairedOnly,!b.pairedOnly,
                      let u=edges.firstIndex(where:{$0.old==a.old && $0.new==b.new}),
                      let v=edges.firstIndex(where:{$0.old==b.old && $0.new==a.new}) else {continue}
                let c=edges[u],d=edges[v]
                let first=tracks[a.old].time,second=tracks[b.old].time
                // Two complete torsos fit their previous lengths after braking.
                // Require both to reject the original assignment and
                // the stopped pair to improve the position prediction.
                if time-min(first,second)>Self.predictionHorizon*0.5,
                   !a.rejoined,!b.rejoined,!c.rejoined,!d.rejoined,
                   min(lengthError(a),lengthError(b))>0.16,
                   max(lengthError(c),lengthError(d))<0.10,
                   travelError(c,stopped:true)+travelError(d,stopped:true) <
                   travelError(a,stopped:false)+travelError(b,stopped:false) {
                    chosen[i]=u
                    chosen[j]=v
                    continue
                }
                guard c.pairedOnly==d.pairedOnly,!c.pairedOnly || (c.rejoined && d.rejoined) else {continue}
                // For incomplete torsos either the observations were
                // simultaneous or both tracks must have been absent.
                // Use the axis alone only when both shoulder pairs are
                // incomplete and there is no common shoulder to compare.
                let bothMissing=time-max(first,second)>Self.predictionHorizon*0.5
                if !c.pairedOnly,(first==second || bothMissing),
                   !observed[a.new].complete,!observed[b.new].complete,
                   a.cues[0]==nil || b.cues[0]==nil,
                   a.cues[1]==nil || b.cues[1]==nil,
                   let keepA=axisCost(a),let keepB=axisCost(b),
                   let swapA=axisCost(c),let swapB=axisCost(d) {
                    if swapA+swapB<keepA+keepB {
                        chosen[i]=u
                        chosen[j]=v
                    }
                    continue
                }
                guard first==second else {continue}
                if c.pairedOnly {
                    // Separate genuine pivots from a first-return jump.
                    // Both original assignments must change torso length
                    // on measured endpoints, independent of facing.
                    guard !a.rejoined,!b.rejoined,
                          tracks[a.old].coast?.since==tracks[b.old].coast?.since,
                          min(lengthError(a),lengthError(b))>0.08 else {continue}
                }
                guard pairCost(c,d,against:a,b)<pairCost(a,b,against:c,d) else {continue}
                chosen[i]=u
                chosen[j]=v
            }
        }
        var matches=[Int:Track](),armTests=[ArmMatch]()
        for k in chosen {
            let edge=edges[k]
            var track=tracks[edge.old]
            let raw=observed[edge.new].cues
            // A reversed first observation can keep "correcting" later
            // clean frames. When a frontal face and both raw axes agree,
            // do not send a double reversal to the body solver. Keep
            // association history and arm corrections independent.
            func frontalReturn()->Bool {
                guard raw[0] != edge.cues[0],raw[3] != edge.cues[3],
                      let l=raw[0],let r=raw[1],let a=raw[3],let b=raw[4],
                      l.x-r.x>0.70*track.span,a.x-b.x>0.30*track.span,
                      let nose=raw[6],nose.y<min(l.y,r.y),
                      let left=observed[edge.new].joints["left_eye"],
                      let right=observed[edge.new].joints["right_eye"],
                      min(left.confidence,right.confidence)>0.5 else {return false}
                return (left.x-right.x)*pixels.x>0.10*track.span
            }
            if raw != edge.cues && !frontalReturn() {
                var fit=observed[edge.new].joints
                for (row,part) in [(0,"shoulder"),(3,"hip")] where raw[row] != edge.cues[row] {
                    let left="left_"+part,right="right_"+part
                    let a=fit[left]
                    fit[left]=fit[right]
                    fit[right]=a
                }
                observed[edge.new].aligned=fit
            }
            observed[edge.new].direct=edge.cues
            observed[edge.new].cues=edge.cues
            let dt=time-track.time
            // Re-delivering the same exposure can change detector order.
            // Do not replace the filtered offsets or spend the recovery
            // path twice. Distinct measurements still go through as usual.
            if dt==0 && track.direct==edge.cues {
                observed[edge.new].cues=track.cues
                matches[edge.new]=track
                continue
            }
            // Preserve a second path only when two simultaneous returns
            // compete for a detection. An unrelated bystander across the
            // frame must not enable a match to a newcomer after a stall.
            var path=track.coast
            track.coast=nil
            if edge.rejoined,let path {
                track.velocity=path.velocity
                // This match used both torsos to rescue a large jump.
                // Keep the independent prediction through the next sample
                // without renewing the original timestamp.
                if edge.pairedOnly {
                    track.coast=Coast(offset: -edge.residual,velocity:path.velocity,since:path.since)
                }
                observed[edge.new].recoveredAfter=time-path.since
            } else {
                if dt>Self.predictionHorizon*0.5,edge.count>=4,edge.shapeError<0.08 {
                    let ambiguous=chosen.contains { key in
                        let other=edges[key]
                        guard other.old != edge.old,tracks[other.old].time==track.time else {return false}
                        return edges.contains {
                            !$0.pairedOnly && (($0.old==edge.old && $0.new==other.new) ||
                                              ($0.old==other.old && $0.new==edge.new))
                        }
                    }
                    path=ambiguous ? Coast(offset:track.lag,velocity:track.velocity,since:track.time):nil
                } else if path?.valid(at:time,step:dt) != true {path=nil}
                if let path {
                    let offset=path.predicted(after:dt)-edge.motion
                    // Drop the alternative as soon as the paths agree.
                    if simd_length(offset)>0.36*track.span {
                        track.coast=Coast(offset:offset,velocity:path.velocity,since:path.since)
                    }
                }
            }
            let prior=track.arms
            track.arms=nil
            if competing && (edge.cues[0] != nil || edge.cues[1] != nil) {
                let joints=observed[edge.new].joints
                let points=Self.armKeys.compactMap { key -> P? in
                    guard let p=joints[key],(0.40...1).contains(p.confidence),
                          (0...1).contains(p.x),(0...1).contains(p.y) else {return nil}
                    return P(p.x,p.y)*pixels
                }
                if points.count==Self.armKeys.count {
                    var since=time
                    if let prior,dt>0,dt<=0.10 {
                        let expected=prior.points.map{$0+edge.motion}
                        // A missed swap must not turn clean recovery into
                        // a new swap. Rebuild trust after a gap or a jump.
                        if zip(expected,points).allSatisfy({simd_distance($0,$1)<=track.span*(0.08+3*dt)}) {
                            since=prior.since
                        }
                        // An ambiguous shoulder reversal needs a longer
                        // record, clear of any retained torso geometry.
                        let window=raw[0]==edge.cues[0] ? 0.40:Self.geometryAge
                        if prior.observed-prior.since>=window && time-prior.observed<=Self.retention {
                            armTests.append(ArmMatch(index:edge.new,history:prior,points:points,expected:expected,
                                                     cues:edge.cues,span:track.span,dt:dt))
                        }
                    }
                    if raw[0]==edge.cues[0] {
                        track.arms=ArmHistory(points:points,since:since,observed:time)
                    }
                }
            }
            if dt>0 {
                // Average only the relative offsets. Translate the old cue
                // pattern by this observation's common motion before blending.
                let smooth=exp(-dt/0.11)
                for k in track.cues.indices {
                    let prior=time-track.seen[k]<=Self.geometryAge ? track.cues[k]:nil
                    if let b=observed[edge.new].cues[k] {
                        if let a=prior {
                            // Use the same effective sample interval here.
                            // Otherwise the first return timestamps a stale
                            // smoothed offset as a fresh measurement.
                            let weight=track.reliability(k,at:time,floor:edge.shapeFloor)
                            let keep=weight<1 ? exp(-dt/(0.11*weight)):smooth
                            observed[edge.new].cues[k]=b+(a+edge.motion-b)*keep
                        }
                        // A proposed correction cannot renew its own evidence.
                        if raw[k]==edge.cues[k] {track.seen[k]=time}
                    } else if competing,k+1<track.cues.count,let a=prior {
                        // Preserve recently hidden torso offsets for association only.
                        // Never advance their timestamps or copy them into the output.
                        observed[edge.new].cues[k]=a+edge.motion
                    }
                }
                // Alpha-beta update on the shared translation only. Sparse
                // observations get a longer averaging time. Never filter the
                // actual landmarks that go to the body solver here.
                let decay=exp(-dt*edge.count/0.30)
                track.lag = -edge.residual*(decay*decay)
                let v=track.velocity+edge.residual*((1-decay)*(1-decay)/max(dt,0.015))
                track.velocity=v*min(1,6*track.span/max(1,simd_length(v)))
            }
            matches[edge.new]=track
        }
        if !armTests.isEmpty {Self.alignArms(armTests,&observed,&matches)}
        var order=Array(observed.indices)
        if let primary,let j=order.firstIndex(where:{matches[$0]?.id==primary}) {
            // Preserve priority order so a returning subject outside the
            // five-person budget cannot evict the best other candidate.
            order.insert(order.remove(at:j),at:0)
        }
        var active=[Track](),poses=[CrowdPose]()
        for j in order {
            if poses.count==5 {break}
            let new=observed[j],old=matches[j]
            if new.weak && old==nil {continue}
            let track=Track(id:old?.id ?? nextID,cues:new.cues,direct:new.direct,
                            seen:old?.seen ?? Array(repeating:time,count:new.cues.count),span:new.span,time:time,
                            supported:new.weak ? (old?.supported ?? time):time,
                            separated:new.separated ? time:old?.separated,
                            velocity:old?.velocity ?? .zero,lag:old?.lag ?? .zero,arms:old?.arms,coast:old?.coast)
            if old==nil {nextID+=1}
            active.append(track)
            poses.append(CrowdPose(id:track.id,joints:new.joints,aligned:new.aligned,
                                   recoveredAfter:new.recoveredAfter,partialMatch:new.weak))
        }
        // Missing tracks can reclaim an ID but never supply stale joints.
        for (i,old) in tracks.enumerated() where active.count<5 && !used.contains(i) {
            active.append(old)
        }
        tracks=active
        if !tracks.contains(where:{$0.id==primary}) {primary=poses.first?.id}
        return poses
    }
}

/// Image and landmarks always describe the very same unmirrored BGRA frame.
/// Times are monotonic seconds. The renderer mirrors both together.
struct PoseFrame {
    let pixelBuffer: CVPixelBuffer
    let time: Double
    let personCount: Int
    var joints: [String: Landmark]
    var mask: CVPixelBuffer? = nil
    var face: FaceFit? = nil
    var head: HeadBox? = nil
    var extremities = ExtremityPose()
    var spatial:SpatialPose?=nil
    var optics:CameraOptics?=nil
    var crowd:[CrowdPose]=[]
    var subjectID:Int?=nil
    var crowdMask:CVPixelBuffer?=nil
    // Multiple detections can yield no usable shoulders at all.
    var isGroup:Bool {personCount>1 || !crowd.isEmpty}

    var width: Int { CVPixelBufferGetWidth(pixelBuffer) }
    var height: Int { CVPixelBufferGetHeight(pixelBuffer) }

    /// AVCapture normally delivers an IOSurface. Some conversion paths give us
    /// CPU-only storage. Allocate a compatible surface only in that case, using
    /// Core Video allocation keys here rather than in AV video codec settings.
    static func cameraSurface(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA else { return nil }
        if CVPixelBufferGetIOSurface(source) != nil { return source }
        let w = CVPixelBufferGetWidth(source), h = CVPixelBufferGetHeight(source)
        let attributes: [String: Any] = [
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any]
        ]
        var destination: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, attributes as CFDictionary,
                                  &destination) == kCVReturnSuccess, let destination,
              CVPixelBufferLockBaseAddress(source, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(source, .readOnly) }
        guard CVPixelBufferLockBaseAddress(destination, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(destination, []) }
        guard let src = CVPixelBufferGetBaseAddress(source),
              let dst = CVPixelBufferGetBaseAddress(destination) else { return nil }
        let from = CVPixelBufferGetBytesPerRow(source), to = CVPixelBufferGetBytesPerRow(destination)
        for row in 0..<h {
            dst.advanced(by: row * to).copyMemory(from: src.advanced(by: row * from), byteCount: w * 4)
        }
        CVBufferPropagateAttachments(source, destination)
        return destination
    }
}

extension CameraOptics {
    /// macOS has no intrinsic-matrix delivery switch. Read only metadata
    /// carried by this exposure. Core Media stores a padded matrix_float3x3.
    static func attached(_ sample:CMSampleBuffer)->CameraOptics? {
        guard let buffer=CMSampleBufferGetImageBuffer(sample),
              let data=CMGetAttachment(sample,key:kCMSampleBufferAttachmentKey_CameraIntrinsicMatrix,
                                       attachmentModeOut:nil) as? Data,
              data.count==MemoryLayout<simd_float3x3>.size else {return nil}
        let k=data.withUnsafeBytes { $0.loadUnaligned(as:simd_float3x3.self) }
        guard k[0,1]==0,k[0,2]==0,k[1,0]==0,k[1,2]==0,k[2,2]==1 else {return nil}
        let size=SIMD2(Float(CVPixelBufferGetWidth(buffer)),Float(CVPixelBufferGetHeight(buffer)))
        return CameraOptics(focal:SIMD2(k[0,0],k[1,1]),center:SIMD2(k[2,0],k[2,1]),size:size)
    }
}

/// A wide shot costs small people much of Vision's effective resolution.
/// Inspect both halves with overlap, then associate *once* in full-frame
/// coordinates. Never combine limbs from different observations.
struct BodyDetail {
    typealias Chart = [String: Landmark]
    let center: SIMD2<Double>
    let span, strength: Double
    let complete: Bool

    init?(_ joints: Chart, size: CGSize) {
        func point(_ name: String) -> SIMD2<Double>? {
            guard let p = joints[name], p.confidence >= 0.25 else { return nil }
            return SIMD2(p.x * size.width, p.y * size.height)
        }
        let l = point("left_shoulder"), r = point("right_shoulder")
        guard let neck = point("neck") ?? l ?? r else { return nil }
        let upper = ((l ?? neck) + (r ?? neck)) * 0.5
        let a = point("left_hip"), b = point("right_hip")
        let root = point("root") ?? a ?? b ?? upper
        let lower = ((a ?? root) + (b ?? root)) * 0.5
        let length = simd_distance(upper, lower)
        center = upper
        // Use the same span proxy as CrowdTracker, including in profile.
        span = max(simd_distance(l ?? neck, r ?? neck), length * 0.64)
        strength = ["left_shoulder", "right_shoulder", "left_hip", "right_hip"]
            .map { joints[$0]?.confidence ?? 0 }.min() ?? 0
        complete = strength >= 0.40 && lower.y > upper.y && length >= 0.8 * span
            && span >= max(12, 0.03 * min(size.width, size.height))
    }

    static func needed(_ poses: [Chart], faces: Int, size: CGSize) -> Bool {
        guard size.width >= 1.4 * size.height else { return false }
        return poses.isEmpty || faces > poses.count || poses.contains {
            (Self($0, size:size)?.span ?? 0) < 0.10 * size.height
        }
    }

    static func merge(_ extra: [Chart], tile: CGRect, into poses: inout [Chart], size: CGSize) {
        next: for person in extra {
            guard let body = Self(person, size:size), body.complete else { continue }
            // Ignore a body truncated by an artificial edge. The adjoining
            // tile sees that same person with context on both sides.
            let clearance = tile.minX == 0 ? tile.maxX - body.center.x : body.center.x - tile.minX
            guard clearance >= 0.75 * body.span else { continue }
            var match: Int?
            for (i, original) in poses.enumerated() {
                guard let other = Self(original, size:size) else { continue }
                let radius = max(body.span, other.span)
                let distance = simd_distance(body.center, other.center)
                if distance > radius { continue }
                // One close match can be improved. Leave unresolved overlap
                // and well-resolved foreground subjects to the wider view.
                guard distance <= 0.45 * radius, match == nil else { continue next }
                if other.complete && (other.span >= 0.10 * size.height || other.strength > body.strength) {
                    continue next
                }
                match = i
            }
            if let match { poses[match] = person }
            else { poses.append(person) }
        }
    }
}

/// One instance per serial inference queue. The still-image test path uses this
/// same detector, without constructing or opening a camera.
final class PoseDetector {
    private var crowd=CrowdTracker()
    private var lastLift:Double?
    private var jaw=JawTracker()
    private let request = VNDetectHumanBodyPoseRequest()
    private let detailRequest = VNDetectHumanBodyPoseRequest()
    private var lastEmptySearch: Double?
    private let handDetector:HandDetector
    private let spatial:SpatialDetector
    private var extremities=ExtremityTracker()
    init(prewarm:Bool=false) {
        handDetector=HandDetector(prewarm:prewarm)
        spatial=SpatialDetector(prewarm:prewarm)
    }
    private static let names: [(String, VNHumanBodyPoseObservation.JointName)] = [
        ("nose", .nose), ("left_eye", .leftEye), ("right_eye", .rightEye),
        ("left_ear", .leftEar), ("right_ear", .rightEar), ("neck", .neck), ("root", .root),
        ("left_shoulder", .leftShoulder), ("right_shoulder", .rightShoulder),
        ("left_elbow", .leftElbow), ("right_elbow", .rightElbow),
        ("left_wrist", .leftWrist), ("right_wrist", .rightWrist),
        ("left_hip", .leftHip), ("right_hip", .rightHip),
        ("left_knee", .leftKnee), ("right_knee", .rightKnee),
        ("left_ankle", .leftAnkle), ("right_ankle", .rightAnkle)
    ]

    // Meter only a sparse sample of the camera's existing BGRA buffer.
    // Use the 20th and 98th percentiles so isolated bright lights don't
    // veto a dim group. Leave flat frames and well-lit scenes alone.
    // Only the detector sees the lift. Display and color sampling stay raw.
    static func inferenceImage(_ frame: CVPixelBuffer, wasDim:Bool=false) -> CIImage? {
        guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame) else { return nil }
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        let row = CVPixelBufferGetBytesPerRow(frame)
        let dx = max(1, w / 64), dy = max(1, h / 36)
        var counts = [Int](repeating: 0, count: 256)
        var n = 0
        for y in stride(from: dy/2, to: h, by: dy) {
            let p = base.advanced(by: y*row).assumingMemoryBound(to: UInt8.self)
            for x in stride(from: dx/2, to: w, by: dx) {
                let k = 4*x
                let luma = (Int(p[k])+2*Int(p[k+1])+Int(p[k+2]))/4
                counts[luma] += 1
                n += 1
            }
        }
        var top = 255, low = 0, bright = n/50, dark = n/5
        while top > 0 && bright >= counts[top] { bright -= counts[top]; top -= 1 }
        while low < 255 && dark >= counts[low] { dark -= counts[low]; low += 1 }
        // A few patches of lighter background can dominate the 98th
        // percentile. Meter the upper third as well, while limiting
        // the extra headroom to frames whose highlights are still dim.
        let margin = wasDim ? 1 : 0
        guard top < 72 + margin, top-low >= 9 - margin else {return nil}
        var upper = 255, remaining = n/3
        while upper > 0 && remaining >= counts[upper] { remaining -= counts[upper]; upper -= 1 }
        let level = max(upper, top/2)
        guard level < 36 + margin else { return nil }
        let boost = min(3.5, Double(max(1, 36 - level)) / 4.0)
        return CIImage(cvPixelBuffer: frame).applyingFilter("CIExposureAdjust", parameters:["inputEV":boost])
    }

    private static func landmarks(_ people:[VNHumanBodyPoseObservation], yScale:Double=1,
                                  offset:Double=0, scale:Double=1) -> [[String:Landmark]] {
        people.map { person -> [String:Landmark] in
            guard let points=try? person.recognizedPoints(.all) else {return [:]}
            var joints: [String: Landmark] = [:]
            for (name, key) in Self.names {
                if yScale > 1 {
                    switch key {
                    case .nose, .leftEye, .rightEye, .leftEar, .rightEar, .neck, .leftShoulder, .rightShoulder: break
                    default: continue
                    }
                }
                guard let p = points[key], p.confidence > 0,
                      (0...1).contains(p.location.x), (0...1).contains(p.location.y) else { continue }
                let y = (1 - Double(p.location.y)) * yScale
                guard y <= 1 else { continue }
                joints[name] = Landmark(x: offset + Double(p.location.x) * scale, y: y,
                                        confidence: Double(p.confidence))
            }
            return joints
        }
    }

    func detect(_ pixelBuffer: CVPixelBuffer, time: Double, optics:CameraOptics?=nil) throws -> PoseFrame {
        let wasDim = lastLift.map { time > $0 && time-$0 <= CrowdTracker.retention } ?? false
        let lifted = Self.inferenceImage(pixelBuffer, wasDim:wasDim)
        lastLift = lifted == nil ? nil:time
        let handler = lifted.map { VNImageRequestHandler(ciImage: $0, orientation: .up) }
            ?? VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        let size = CGSize(width:CVPixelBufferGetWidth(pixelBuffer),height:CVPixelBufferGetHeight(pixelBuffer))
        let surface = try SurfaceDetection.detect(handler, size:size, body:request, camera:pixelBuffer, jaw:&jaw, time:time)
        var people = request.results ?? []
        var yScale = 1.0
        // Tight, landscape desk framing can defeat the full-body detector even
        // when both shoulders are visible. Retry only an empty result, extending
        // the bottom edge for inference alone. Keep only head/shoulder points
        // that project back into the real frame, never joints in the padding.
        if people.isEmpty, CVPixelBufferGetWidth(pixelBuffer) > CVPixelBufferGetHeight(pixelBuffer) {
            let image = lifted ?? CIImage(cvPixelBuffer: pixelBuffer)
            let extra = floor(image.extent.height / 2)
            let bounds = CGRect(x: 0, y: 0, width: image.extent.width, height: image.extent.height + extra)
            let padded = image.transformed(by: .init(translationX: 0, y: extra))
                .clampedToExtent().cropped(to: bounds)
            let retry = VNImageRequestHandler(ciImage: padded, orientation: .up)
            if (try? retry.perform([request])) != nil {
                people = request.results ?? []
                yScale = bounds.height / image.extent.height
            }
        }
        var candidates = Self.landmarks(people, yScale:yScale)
        if BodyDetail.needed(candidates, faces:surface.count, size:size) {
            let empty = candidates.isEmpty && surface.count == 0
            // Back off only after an unsuccessful search of an empty frame.
            // Any face or pose restores full cadence immediately.
            if !empty || lastEmptySearch.map({ time <= $0 || time-$0 >= 0.15 }) ?? true {
                let source = lifted ?? CIImage(cvPixelBuffer:pixelBuffer)
                let width = ceil(size.width * 0.575)
                for x in [0, size.width - width] {
                    let tile = CGRect(x:x, y:0, width:width, height:size.height)
                    let image = source.cropped(to:tile).transformed(by:.init(translationX:-x, y:0))
                    let handler = VNImageRequestHandler(ciImage:image, orientation:.up)
                    guard (try? handler.perform([detailRequest])) != nil else { continue }
                    let extra = Self.landmarks(detailRequest.results ?? [], offset:x/size.width, scale:width/size.width)
                    BodyDetail.merge(extra, tile:tile, into:&candidates, size:size)
                }
                lastEmptySearch = empty && candidates.isEmpty ? time : nil
            }
        } else {
            lastEmptySearch = nil
        }
        let poses=crowd.update(candidates,width:Int(size.width),height:Int(size.height),time:time)
        if max(candidates.count,surface.count)>1 {
            // The full-image silhouette is useful for compositing but would
            // let one person's outline resize another person's skeleton.
            spatial.reset()
            extremities=ExtremityTracker()
            return PoseFrame(pixelBuffer:pixelBuffer,time:time,personCount:poses.isEmpty ? max(candidates.count,surface.count):1,
                             joints:poses.first?.joints ?? [:],optics:optics,crowd:poses,
                             subjectID:poses.first?.id,crowdMask:surface.mask)
        }
        var joints=candidates.first ?? [:]
        let pixels=SIMD2(Float(size.width),Float(size.height))
        let hands=handDetector.detect(handler,size:pixels)
        let ends=extremities.update(hands,joints:&joints,mask:surface.mask,size:pixels,time:time)
        if candidates.isEmpty {joints.removeAll()}
        let volume=spatial.update(pixelBuffer,joints:joints,people:candidates.count,time:time)
        return PoseFrame(pixelBuffer:pixelBuffer, time:time, personCount:candidates.count,
                         joints:joints,mask:surface.mask,face:surface.face,head:surface.head,extremities:ends,
                         spatial:volume,optics:optics ?? volume?.optics(at:time),subjectID:poses.first?.id)
    }
}

enum CameraState: Equatable {
    case off, authorizing, starting, live, denied, unavailable, interrupted, failed(String)
}

enum CameraSource: String {
    case mac, phone
    var deviceType: AVCaptureDevice.DeviceType {
        self == .phone ? .continuityCamera : .builtInWideAngleCamera
    }

    // A remote camera can take longer to wake and to resume delivering frames.
    func timeout(firstFrame: Bool) -> Double {
        switch self {
        case .mac: return firstFrame ? 10 : 3
        case .phone: return firstFrame ? 25 : 6
        }
    }
}

/// Public methods and callbacks run on main. Blocking AVFoundation calls run
/// serially, including teardown of an old session before the next one starts.
final class MirrorCamera {
    var onFrame: ((PoseFrame) -> Void)?
    var onState: ((CameraState) -> Void)?

    let source: CameraSource
    private let sessionQueue: DispatchQueue
    private var run: CaptureRun?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var watchdog: DispatchSourceTimer?
    private var lastDelivery: Double?

    init(source: CameraSource = .mac) {
        self.source = source
        sessionQueue = DispatchQueue(label: "mirror.capture.session." + source.rawValue, qos: .userInitiated)
    }

    func start() {
        dispatchPrecondition(condition: .onQueue(.main))
        guard run == nil else { return }
        let candidate = CaptureRun(owner: self, source: source, queue: sessionQueue)
        run = candidate
        observe(candidate)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            begin(candidate)
        case .notDetermined:
            onState?(.authorizing)
            guard run === candidate else { return }
            AVCaptureDevice.requestAccess(for: .video) { [weak self, weak candidate] granted in
                DispatchQueue.main.async {
                    guard let self, let candidate, self.run === candidate else { return }
                    if granted { self.begin(candidate) }
                    else { self.finish(candidate, .denied) }
                }
            }
        default:
            finish(candidate, .denied)
        }
    }

    func stop() {
        dispatchPrecondition(condition: .onQueue(.main))
        if let run { finish(run, .off) }
        else { onState?(.off) }
    }

    private func observe(_ candidate: CaptureRun) {
        func add(_ center: NotificationCenter, _ name: Notification.Name,
                 _ object: AnyObject?, _ state: CameraState) {
            let token = center.addObserver(forName: name, object: object, queue: .main) {
                [weak self, weak candidate] _ in
                guard let candidate else { return }
                self?.finish(candidate, state)
            }
            observers.append((center, token))
        }
        add(.default, AVCaptureSession.runtimeErrorNotification, candidate.session, .failed("Camera"))
        add(.default, AVCaptureSession.wasInterruptedNotification, candidate.session, .interrupted)
        let workspace = NSWorkspace.shared.notificationCenter
        add(workspace, NSWorkspace.willSleepNotification, nil, .interrupted)
        add(workspace, NSWorkspace.sessionDidResignActiveNotification, nil, .interrupted)
    }

    private func begin(_ candidate: CaptureRun) {
        onState?(.starting)
        guard run === candidate else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self, weak candidate] in
            guard let self, let candidate, self.run === candidate else { return }
            let age = ProcessInfo.processInfo.systemUptime - (self.lastDelivery ?? started)
            if age > self.source.timeout(firstFrame: self.lastDelivery == nil) {
                self.finish(candidate, .interrupted)
            }
        }
        watchdog = timer
        timer.resume()
        sessionQueue.async { candidate.startSession() }
    }

    fileprivate func receive(_ frame: PoseFrame, from candidate: CaptureRun) {
        guard run === candidate else { return }
        let first = lastDelivery == nil
        lastDelivery = ProcessInfo.processInfo.systemUptime
        if first { onState?(.live) }
        if run === candidate { onFrame?(frame) }
    }

    fileprivate func finish(_ candidate: CaptureRun, _ state: CameraState) {
        guard run === candidate else { return }
        tearDown()
        onState?(state)
    }

    private func tearDown() {
        guard let candidate = run else { return }
        run = nil
        candidate.cancel()
        watchdog?.cancel()
        watchdog = nil
        lastDelivery = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers.removeAll()
        sessionQueue.async { candidate.stopSession() }
    }

    deinit { tearDown() }
}

/// One per capture run, confined to its serial frame queue. Sample PTS is
/// expressed on the session clock. Convert both cameras to host uptime
/// before comparing observations, leaving the delivery watchdog independent.
struct CaptureTiming {
    private var previous = -Double.infinity
    private var lastPTS = -Double.infinity
    private var lastDelivery = -Double.infinity

    mutating func measurement(_ pts:CMTime, clock:CMClock?, delivery:Double) -> Double {
        var time=delivery
        if let clock,pts.isNumeric,pts.epoch==0 {
            let host=CMSyncConvertTime(pts,from:clock,to:CMClockGetHostTimeClock())
            let value=host.seconds
            // Reject unrelated epochs, future times and stale buffers
            // well before the 850 ms presentation timeout.
            if host.isNumeric,host.epoch==0,(0...0.35).contains(delivery-value) {
                if value>lastPTS {
                    // A fallback to receipt time can put us ahead of the
                    // next few exposures. Advance in delivery order until
                    // the exposure clock catches up instead of staying on
                    // receipt time for the remainder of this stream.
                    time=value>previous ? value : previous+max(0,delivery-lastDelivery)*0.25
                }
                lastPTS=value
            }
        }
        lastDelivery=delivery
        previous=max(previous.nextUp,min(delivery,time))
        return previous
    }
}

/// Each start has its own delegate, session and Vision request. Any late
/// permission, AVFoundation or frame callback carries its original run identity.
private final class CaptureRun: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()
    private weak var owner: MirrorCamera?
    private let source: CameraSource
    private let sessionQueue: DispatchQueue
    private var discovery: AVCaptureDevice.DiscoverySession?
    private var retries = 0
    private var disconnect: NSObjectProtocol?
    private let output = AVCaptureVideoDataOutput()
    private let frames: DispatchQueue
    private let detector = PoseDetector(prewarm:true)
    private let deliverySlot = DispatchSemaphore(value: 1)
    private let cancelLock = NSLock()
    private var cancelled = false
    private var visionFailures = 0 // frames queue only
    private var timing = CaptureTiming()

    init(owner: MirrorCamera, source: CameraSource, queue: DispatchQueue) {
        self.owner = owner
        self.source = source
        sessionQueue = queue
        frames = DispatchQueue(label: "mirror.capture.vision." + source.rawValue, qos: .userInitiated)
    }

    func cancel() { cancelLock.withLock { cancelled = true } }
    private var isCancelled: Bool { cancelLock.withLock { cancelled } }

    private func fail(_ state: CameraState) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.owner?.finish(self, state)
        }
    }

    func startSession() {
        guard !isCancelled else { return }
        if discovery == nil {
            discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [source.deviceType], mediaType: .video, position: .unspecified)
        }
        // Never let automatic device preference put the same camera in both roles.
        guard let device = discovery?.devices.first(where: {
            $0.isConnected && $0.deviceType == source.deviceType && $0.isContinuityCamera == (source == .phone)
        }) else {
            // Give a nearby iPhone time to advertise. Stopping this run cancels
            // discovery without blocking teardown or the other capture queue.
            if source == .phone && retries < 16 {
                retries += 1
                sessionQueue.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.startSession() }
                return
            }
            fail(.unavailable)
            return
        }
        discovery = nil
        disconnect = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil
        ) { [weak self] _ in self?.fail(.interrupted) }
        guard !isCancelled, let input = try? AVCaptureDeviceInput(device: device) else {
            fail(.failed("Camera"))
            return
        }
        guard configure(input) else {
            fail(.failed("Camera"))
            return
        }
        guard !isCancelled else { return }
        session.startRunning()
        if !session.isRunning { fail(.failed("Camera")) }
    }

    private func configure(_ input: AVCaptureDeviceInput) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        guard let connection = output.connection(with: .video) else { return false }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = false
        }
        output.setSampleBufferDelegate(self, queue: frames)
        return true
    }

    func stopSession() {
        if let disconnect { NotificationCenter.default.removeObserver(disconnect) }
        disconnect = nil
        discovery = nil
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        for input in session.inputs { session.removeInput(input) }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        autoreleasepool {
            // Never queue an unbounded stream of camera buffers behind a busy UI.
            guard !isCancelled, let source = CMSampleBufferGetImageBuffer(sampleBuffer),
                  deliverySlot.wait(timeout: .now()) == .success else { return }
            let time = timing.measurement(CMSampleBufferGetPresentationTimeStamp(sampleBuffer),
                                          clock:session.synchronizationClock,
                                          delivery:ProcessInfo.processInfo.systemUptime)
            guard let pixels = PoseFrame.cameraSurface(source) else {
                deliverySlot.signal()
                fail(.failed("Camera"))
                return
            }
            let frame: PoseFrame
            do {
                frame = try detector.detect(pixels, time: time, optics:CameraOptics.attached(sampleBuffer))
                visionFailures = 0
            } catch {
                visionFailures += 1
                if visionFailures >= 5 {
                    deliverySlot.signal()
                    fail(.failed("Vision"))
                    return
                }
                // A missed inference must clear the overlay immediately.
                frame = PoseFrame(pixelBuffer: pixels, time: time, personCount: 0, joints: [:])
            }
            DispatchQueue.main.async { [weak self, deliverySlot] in
                defer { deliverySlot.signal() }
                guard let self else { return }
                self.owner?.receive(frame, from: self)
            }
        }
    }
}


/// One Vision request per stream, always performed on the original unpadded
/// camera buffer. Only the model warm-up runs in parallel, on a synthetic blank.
private final class HandDetector {
    typealias Key = VNHumanHandPoseObservation.JointName
    static let keys: [Key] = [
        .wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip,
        .indexMCP, .indexPIP, .indexDIP, .indexTip,
        .middleMCP, .middlePIP, .middleDIP, .middleTip,
        .ringMCP, .ringPIP, .ringDIP, .ringTip,
        .littleMCP, .littlePIP, .littleDIP, .littleTip
    ]
    private let request = VNDetectHumanHandPoseRequest()
    private let warm: DispatchGroup
    private static let warmOnce:DispatchGroup = {
        let loadGroup=DispatchGroup()
        DispatchQueue.global(qos:.userInitiated).async(group:loadGroup) {
            let blank = CIImage(color:.black).cropped(to:CGRect(x:0,y:0,width:640,height:360))
            let load = VNDetectHumanHandPoseRequest()
            load.maximumHandCount = 2
            try? VNImageRequestHandler(ciImage:blank,orientation:.up).perform([load])
        }
        return loadGroup
    }()

    init(prewarm: Bool) {
        request.maximumHandCount = 2
        warm = prewarm ? Self.warmOnce:DispatchGroup()
    }

    func detect(_ handler:VNImageRequestHandler, size:SIMD2<Float>) -> [HandSample] {
        guard warm.wait(timeout:.now()) == .success,
              (try? handler.perform([request])) != nil else {return []}
        return (request.results ?? []).compactMap { hand in
            guard let joints = try? hand.recognizedPoints(.all) else {return nil}
            let points = Self.keys.map { key -> SIMD2<Float>? in
                guard let p = joints[key], p.confidence >= (key == .wrist ? 0.30:0.24),
                      (0...1).contains(p.location.x), (0...1).contains(p.location.y) else {return nil}
                return SIMD2(Float(p.location.x),1-Float(p.location.y))*size
            }
            let side:Int? = hand.chirality == .right ? 0 : hand.chirality == .left ? 1:nil
            return HandSample(points:points,side:side)
        }
    }
}

struct HandSample {
    let points:[SIMD2<Float>?]
    let side:Int?
    let base:SIMD2<Float>
    let palm:Float

    init?(points:[SIMD2<Float>?], side:Int?) {
        guard points.count == 21, let base=points[0],
              points.compactMap({$0}).count >= 8 else {return nil}
        let distances = [5,9,13,17].compactMap{points[$0]}.map{simd_distance($0,base)}.sorted()
        guard distances.count>=2 else {return nil}
        let palm = distances[distances.count/2]
        guard palm.isFinite, palm>=5, distances.last! < palm*2.1 else {return nil}
        self.points=points
        self.side=side
        self.base=base
        self.palm=palm
    }
}

/// Handedness is anatomical. Never order by screen x, which changes when
/// arms cross. Match both hands to both wrists jointly. An unmatched detection
/// is preferable to pulling a forearm across the frame.
struct ExtremityTracker {
    typealias P=SIMD2<Float>
    private struct Hold {
        let points:[P?] // relative to the current wrist
        let at:P
        let time:Double
        let palm:Float
        let seen:[Double]
        let velocity:P
        let suspect:Bool
    }
    private struct FootHold {
        let direction:P
        let time:Double
        let span:Float
        let toeLift:Float
        var pending:P?
    }
    // Carry occluded finger joints in a moving wrist frame. Fitting the
    // common MCP vectors cancels image translation, rotation and approach
    // before the jitter filter examines individual finger movements.
    private struct Transport {
        var c:Float=1, s:Float=0
        var valid=false
        init(_ old:Hold,_ hand:HandSample) {
            var dot:Float=0,cross:Float=0,norm:Float=0
            var pairs=[(P,P)]()
            for j in [5,9,13,17] {
                guard let a=old.points[j],let p=hand.points[j] else {continue}
                let b=p-hand.base
                pairs.append((a,b))
                norm+=simd_length_squared(a)
                dot+=simd_dot(a,b); cross+=a.x*b.y-a.y*b.x
            }
            guard pairs.count>=2,norm>1 else {return}
            c=dot/norm; s=cross/norm
            let k=hypot(c,s)
            guard (0.66...1.54).contains(k),c>0.50*k else {return}
            var error:Float=0
            for (a,b) in pairs {error+=simd_distance(apply(a),b)}
            valid=error<Float(pairs.count)*hand.palm*0.24
        }
        func apply(_ point:P)->P {P(c*point.x-s*point.y,s*point.x+c*point.y)}
    }
    private var lastHands:[Hold?] = [nil,nil]
    private var lastFeet:[FootHold?] = [nil,nil]
    private var lastSize=P.zero
    private var lastTime:Double = -.infinity

    mutating func update(_ hands:[HandSample], joints: inout [String:Landmark],
                         mask:CVPixelBuffer?, size:P, time:Double) -> ExtremityPose {
        if lastSize != size || time <= lastTime || time-lastTime > 0.45 {self=ExtremityTracker()}
        lastTime=time
        lastSize=size
        var result=ExtremityPose()
        func element(_ key:String)->P? {
            guard let p=joints[key],p.confidence>=0.22 else {return nil}
            return P(Float(p.x),Float(p.y))*size
        }
        let prefixes=["right_","left_"]
        let wrists=prefixes.map{ prefix -> P? in
            guard (joints[prefix+"wrist"]?.confidence ?? 0)>=0.33 else {return nil}
            return element(prefix+"wrist")
        }
        let elbows=prefixes.map{element($0+"elbow")}
        let ankles=prefixes.map{element($0+"ankle")}
        let shoulders=prefixes.map{element($0+"shoulder")}
        var span:Float=0
        if let r=shoulders[0],let l=shoulders[1] {span=simd_distance(l,r)}
        if let r=element("right_hip"),let l=element("left_hip"),
           let a=shoulders[0],let b=shoulders[1] {
            span=max(span,simd_distance((r+l)*0.5,(a+b)*0.5)*0.56)
        }
        for i in 0..<2 {
            if let ankle=ankles[i],let knee=element(prefixes[i]+"knee") {
                span=max(span,simd_distance(ankle,knee)*0.71)
            }
        }
        span=max(span,min(size.x,size.y)*0.075)
        func cost(_ hand:HandSample, _ i:Int) -> Float {
            let mismatch = hand.side != nil && hand.side != i
            let prior=lastHands[i]
            let hasPrior=(time-(prior?.time ?? -.infinity)) < 0.24
            let reach=max(span*0.21,hand.palm*0.98)
            var score:Float
            if let w=wrists[i] {
                let d=simd_distance(w,hand.base)/reach
                if d > 1.58 {return 100}
                score=d + (mismatch ? 0.57:0)
            } else if hasPrior,let prior {
                let d=simd_distance(hand.base,prior.at)/reach
                if d>1.6 || (mismatch && d>0.58) {return 100}
                score=0.38+d*0.5+(mismatch ? 0.42:0)
            } else {
                guard hand.side==i else {return 100}
                // A well-resolved close hand can enter without its elbow.
                // Avoid applying the same evidence to an already assigned wrist.
                if let other=wrists[1-i],simd_distance(other,hand.base)<0.48*reach {return 100}
                score=0.92
            }
            if let e=elbows[i],simd_distance(hand.base,e)>max(span*1.42,hand.palm*4.75) {return 100}
            if hasPrior,let prior {
                score += min(0.19,0.15*simd_distance(prior.at,hand.base)/reach)
            }
            return score
        }
        var choice=[-1,-1], best:Float=2.94
        for a in -1..<hands.count {
            for b in -1..<hands.count where a<0 || a != b {
                let score=(a<0 ? 1.47:cost(hands[a],0)) + (b<0 ? 1.47:cost(hands[b],1))
                if score < best {choice=[a,b];best=score}
            }
        }
        for i in 0..<2 {
            let key=prefixes[i]+"wrist"
            if choice[i]>=0 {
                let hand=hands[choice[i]]
                var points=hand.points
                let old=lastHands[i]
                let dt=time-(old?.time ?? -.infinity)
                let compatible=dt<0.20 && old.map{
                    simd_distance($0.at,hand.base)<1.68*hand.palm &&
                    (0.58...1.72).contains($0.palm/hand.palm)
                } == true
                let move=old.map{Transport($0,hand)}
                var seen=[Double](repeating:-.infinity,count:21)
                let suspect:Bool
                if let old,dt<0.105,!old.suspect {
                    let radius=max(old.palm,hand.palm)
                    let predicted=old.at+old.velocity*Float(dt)
                    let residual=simd_distance(hand.base,predicted)
                    let stableWrist=wrists[i].map{simd_distance($0,predicted)<old.palm*0.38} ?? false
                    // One frame may put the palm on its opposite side, or
                    // assign the near hand to a stationary far wrist. Wait
                    // for confirmation. Do not veto a sustained fast turn.
                    let reverse=compatible && (move?.c ?? 1)<0
                    let otherHand=stableWrist && residual>radius*0.89
                    let scaleJump=stableWrist && !(0.60...1.65).contains(old.palm/hand.palm)
                    suspect=reverse || otherHand || scaleJump
                } else {suspect=false}
                if suspect,let old {
                    let anchor=wrists[i] ?? old.at
                    lastHands[i]=Hold(points:old.points,at:anchor,time:old.time,palm:old.palm,
                                      seen:old.seen,velocity:.zero,suspect:true)
                    result.hands[i]=ExtremityPose.Hand(points:old.points.map{$0.map{$0+anchor}})
                    joints[key]=Landmark(x:Double(anchor.x/size.x),y:Double(anchor.y/size.y),confidence:0.63)
                } else {
                    for j in points.indices {
                        var prior:P?
                        if compatible,let old,let prev=old.points[j],time-old.seen[j]<0.17 {
                            prior=move?.valid==true ? move?.apply(prev):prev
                        }
                        if let p=points[j],simd_distance(p,hand.base)<hand.palm*3.10 {
                            var relative=p-hand.base
                            if let prior,let old {
                                let distance=simd_distance(relative,prior)/hand.palm
                                // A single distal keypoint cannot jump through
                                // the hand while the other joints stay put.
                                if j>1,j%4 != 1,distance>0.85,time-old.seen[j]<0.060,
                                   let a=points[j-1],simd_distance(a,relative)>hand.palm*0.72 {
                                    points[j]=prior; seen[j]=old.seen[j];continue
                                }
                                let tau=Double(0.055-0.048*min(1,distance/0.20))
                                relative=prior+(relative-prior)*Float(1-exp(-dt/tau))
                            }
                            points[j]=relative;seen[j]=time
                        } else if let prior,let old {
                            points[j]=prior;seen[j]=old.seen[j]
                        } else {points[j]=nil}
                    }
                    let anchor=hand.base + ((wrists[i] ?? hand.base)-hand.base)*0.12
                    var velocity=P.zero
                    if compatible,let old,dt>0.002 {
                        let measured=(anchor-old.at)/Float(dt)
                        let bounded=measured*min(1,6*hand.palm/max(1,simd_length(measured)))
                        velocity=old.velocity+(bounded-old.velocity)*Float(1-exp(-dt/0.036))
                    }
                    lastHands[i]=Hold(points:points,at:anchor,time:time,palm:hand.palm,seen:seen,
                                      velocity:velocity,suspect:false)
                    joints[key]=Landmark(x:Double(anchor.x/size.x),y:Double(anchor.y/size.y),confidence:0.85)
                    result.hands[i]=ExtremityPose.Hand(points:points.map{$0.map{$0+anchor}})
                }
            } else if let old=lastHands[i],time-old.time<0.21 {
                let dt=time-old.time
                let projected=old.at+old.velocity*Float(0.072*(1-exp(-dt/0.072)))
                if let anchor=wrists[i] ?? (dt<0.105 ? projected:nil),
                   simd_distance(anchor,old.at)<max(2.1*old.palm,span*0.58) {
                    let points=old.points.enumerated().map {j,p in
                        time-old.seen[j]<0.22 ? p.map{$0+anchor}:nil
                    }
                    if wrists[i]==nil {
                        joints[key]=Landmark(x:Double(anchor.x/size.x),y:Double(anchor.y/size.y),confidence:0.39)
                    }
                    result.hands[i]=ExtremityPose.Hand(points:points)
                }
            } else {lastHands[i]=nil}
            guard let ankle=ankles[i] else {continue}
            if let mask,let estimate=Self.foot(mask,ankle:ankle,other:ankles[1-i],size:size,span:span) {
                var next=estimate.direction, lift=estimate.toeLift
                var accept=true
                if var old=lastFeet[i],time-old.time<0.22 {
                    let dt=time-old.time
                    let before=old.direction*min(1.30,max(0.77,span/old.span))
                    let delta=simd_distance(before,next)/span
                    let reversal=simd_dot(before,next)<0 || delta>0.42
                    if dt<0.09,reversal,old.pending.map({simd_distance($0,next)>span*0.12}) ?? true {
                        // A merged matte, other leg or mat edge may win the
                        // longest ray on a single frame. Require a second vote.
                        old.pending=next
                        lastFeet[i]=old;accept=false
                    } else {
                        let gain=Float(1-exp(-dt/Double(0.087-0.061*min(1,delta/0.28))))
                        next=before+(next-before)*gain
                        lift=old.toeLift+(lift-old.toeLift)*Float(1-exp(-dt/0.059))
                    }
                }
                if accept {lastFeet[i]=FootHold(direction:next,time:time,span:span,toeLift:lift)}
            }
            if let last=lastFeet[i],time-last.time<0.32 {
                let distance=min(1.35,max(0.74,span/last.span))
                result.feet[i]=ExtremityPose.Foot(direction:last.direction*distance,toeLift:last.toeLift)
            }
        }
        return result
    }

    /// Estimate the farthest supported *patch* below the ankle. Average
    /// neighboring silhouette rays so one stray matte pixel cannot turn a foot.
    /// Rays pointing through the other ankle are discarded when the legs meet.
    private static func foot(_ buffer:CVPixelBuffer, ankle:P, other:P?, size:P, span:Float)->ExtremityPose.Foot? {
        guard CVPixelBufferGetPixelFormatType(buffer)==kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(buffer,.readOnly)==0 else {return nil}
        defer { CVPixelBufferUnlockBaseAddress(buffer,.readOnly) }
        guard let base=CVPixelBufferGetBaseAddress(buffer)?.assumingMemoryBound(to:UInt8.self) else {return nil}
        let w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer)
        let step=P(Float(w),Float(h))/size, stride=CVPixelBufferGetBytesPerRow(buffer)
        func inside(_ p:P) -> Bool {
            let q=p*step
            guard q.x>=0,q.y>=0,q.x<Float(w),q.y<Float(h) else {return false}
            return base[Int(q.y)*stride+Int(q.x)]>106
        }
        let seedOffsets:[P]=[.zero,P(0,0.05),P(-0.05,0.04),P(0.05,0.04),P(0,-0.03)]
        guard let shift=seedOffsets.first(where:{inside(ankle+$0*span)}) else {return nil}
        let start=ankle+shift*span
        var rays=[P]()
        for i in -21...21 {
            let a=Float(i)*0.076
            let unit=P(sin(a),cos(a))
            var reach:Float=0
            for j in 1...47 {
                let t=Float(j)*0.019
                let q=start+unit*(t*span)
                if let other,simd_distance(q,other)<t*span*0.80 {break}
                if !inside(q) {break}
                reach=t
            }
            if reach<0.89 && reach>0.12 {rays.append(start+unit*(reach*span)-ankle)}
        }
        guard rays.count>=4 else {return nil}
        let ranked=rays.sorted{simd_length_squared($0)>simd_length_squared($1)}
        let lead=ranked[0]
        let support=ranked.filter{simd_distance($0,lead)<0.22*span}.prefix(6)
        guard support.count>=3 else {return nil}
        let mean=support.reduce(.zero,+)/Float(support.count)
        guard simd_length(mean)>span*0.15 else {return nil}
        var direction=mean*0.92
        if abs(mean.x)<mean.y*0.85 {
            // A frontal shoe is foreshortened. Center its toe within the
            // narrow terminal cross-section, avoiding its farther corner.
            let center=ankle+direction
            if inside(center) {
                func side(_ s:Float)->Float {
                    var a:Float=0
                    for j in 1...24 {
                        let b=span*s*Float(j)*0.016
                        guard inside(center+P(b,0)) else {break}
                        a=b
                    }
                    return a
                }
                let l=side(-1),r=side(1)
                if r-l<span*0.54 {direction.x += (l+r)*0.42}
            }
        } else if simd_length(mean)<span*0.56,abs(mean.x)>span*0.18 {
            // A side-on foot has a curved instep. A ray from the ankle can
            // hit the instep before the toe. Continue along its terminal row.
            let s:Float=mean.x<0 ? -1:1
            let center=ankle+direction
            var extra:Float=0
            for j in 1...12 {
                let b=span*s*Float(j)*0.018
                guard inside(center+P(b,0)) else {break}
                extra=b
            }
            if abs(extra)<span*0.20 {direction.x += extra*0.68}
        }
        // A floor shadow or mat sometimes joins the lateral silhouette.
        // Limit lateral reach to a reference foot's anterior span.
        if abs(direction.x)>abs(direction.y),simd_length(direction)>span*0.55 {
            direction=simd_normalize(direction)*(span*0.55)
        }
        // Look for a flat supported toe pad at the end of a pitched,
        // side-on foot. Estimate one common extension, with no independent
        // toe motion claimed from a shoe. Heel-rise evidence: PMID 10199275.
        var lift:Float=0
        let forward=abs(direction.x)
        if forward>0.23*span,direction.y>0.48*forward {
            var heights=[Float]()
            for t:Float in [0.69,0.76,0.83,0.90,0.97] {
                let p=ankle+P(direction.x*t,direction.y)
                var ground:Float?
                for j in -10...15 {
                    let point=p+P(0,Float(j)*span*0.013)
                    if inside(point) {ground=point.y}
                    else if ground != nil {break}
                }
                if let ground,ground<size.y-2 {heights.append(ground)}
            }
            if heights.count>=4,let lo=heights.min(),let hi=heights.max(),hi-lo<0.050*span {
                let rise=atan2(direction.y,forward)-0.416
                let evidence=min(1,max(0,(0.050-(hi-lo)/span)/0.031))
                lift=min(0.65,max(0,rise))*evidence
            }
        }
        return ExtremityPose.Foot(direction:direction,toeLift:lift)
    }
}

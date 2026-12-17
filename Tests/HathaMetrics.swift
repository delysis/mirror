import Foundation
import simd

extension HathaChecks {
    struct Metrics {
        var frames=0,missing=0,detached=0,anchors=0,missingPairs=0
        var fit=false,linked=false,reference=false
        var scanFailure=""
        var relative=[Float](),absolute=[Float](),pixels=[Float](),anchorsMM=[Float]()
        var angles=[Float](),scales=[Float](),step=[Float](),second=[Float](),paired=[Float]()
        var previous=[P?](repeating:nil,count:24)
        var speed=[P?](repeating:nil,count:24)
        var worst:(mm:Float,frame:Int,key:String)=(0,0,"none")
        var csv="frame,time_s,pose,lens,range_mm,focal_px,joint,truth_x,truth_y,truth_z,world_x,world_y,world_z,error_mm,relative_mm,error_px,step_error_mm,ray_gap_mm,triangulated_mm,planted_step_mm,velocity_error_mm_s,failure_s,thorax_deg\n"

        private struct Peak {
            var value:Double=0
            var frame=0
            var joint="none",lens="none"
            mutating func observe(_ sample:Double,frame:Int,joint:String,lens:String) {
                precondition(sample.isFinite)
                guard self.frame==0 || sample>value else {return}
                self.value=sample; self.frame=frame
                self.joint=joint; self.lens=lens
            }
            // An empty value means there was no comparable pair of samples.
            func fields(zeroIfAbsent:Bool=false)->[String] {
                let number=frame>0 || zeroIfAbsent ? String(format:"%.4f",value):""
                return [number,String(frame),joint,lens]
            }
        }
        private var coveredFrames=0,correctFrames=0
        private var triangulated=[Float](),anchorGaps=[Float]()
        private var lastTime:Double=0
        private var lastTruth=[P]()
        private var lastWorld=[P?](repeating:nil,count:24)
        private var failures=[Double](repeating:0,count:24)
        private var planted=Peak(),velocity=Peak(),longest=Peak()
        // A steady pose lasts 450 ms. Even a perfect median can conceal
        // a lost hold. Count each view at every tick, including absent axes.
        private var axisMisses=[0,0]
        private var axisGap=[0.0,0.0]
        private var longestAxisGap=Peak()
        private var kneeHits=[Int](repeating:0,count:4)
        private var kneeGap=[Double](repeating:0,count:4)
        private var longestKneeGap=Peak(),worstKnee=Peak()

        func validateKnees(_ label:String) {
            precondition(frames>0 && kneeHits.allSatisfy{$0*10>=frames*9},
                         "Lost knee during crop in \(label): \(kneeHits) of \(frames)")
            precondition(longestKneeGap.value<2 && worstKnee.value<800,
                         "Knee reversal in \(label): \(longestKneeGap.fields()) \(worstKnee.fields())")
        }

        func validateBend(_ label:String) {
            precondition(frames>0 && axisMisses.allSatisfy{$0<=frames/20},
                         "Lost oblique orientation in \(label): \(axisMisses) of \(frames)")
            precondition(longestAxisGap.value<0.45-1e-5,
                         "Sustained thorax error in \(label): \(longestAxisGap.fields())")
        }

        mutating func measure(_ model:[P],_ pose:Pose,_ t:Double,_ a:Lens,_ main:Rig?,_ b:Lens,_ side:Rig?,record:Bool) {
            let pair=HathaGeometry.audit(a,main,b,side,truth:model)
            let chest=(model[0]+model[1])*0.5
            let up=simd_normalize(chest-(model[6]+model[7])*0.5)
            // Replay timestamps are elapsed seconds from the end of the scan.
            // A miss counts for its sample interval, including the first frame.
            let dt=t-lastTime
            precondition(dt.isFinite && dt>0)
            let before=absolute.count
            var hits=0
            frames+=1
            if let p=pair.center {anchors+=1;anchorsMM.append(simd_distance(p,chest))}
            if let gap=pair.gap {anchorGaps.append(gap)}
            // Triangulate each pair of rendered pixels once, independently
            // of the chest anchor and the atlas-to-millimetre assumption.
            for (j,point) in pair.triangulated.enumerated() {
                if let point {triangulated.append(simd_distance(point,model[j]))}
            }
            for (i,view) in [pair.mac,pair.phone].enumerated() {
                let rig=i==0 ? main:side
                let lens=i==0 ? a:b
                let label=i==0 ? "mac":"phone"
                let angle=view.axis.map{acos(clipped(simd_dot($0,up),-1,1))/rad}
                if let angle,angle<=32 {
                    axisGap[i]=0
                } else {
                    axisMisses[i]+=1
                    axisGap[i]+=dt
                    longestAxisGap.observe(axisGap[i],frame:frames,joint:"thorax",lens:label)
                }
                if let rig,let angle {
                    let scale=lens.focal/lens.local(chest).z
                    scales.append(abs(rig.scale/scale-1))
                    angles.append(angle)
                    for k in 0...1 {
                        let s:Float=k==0 ? -1:1
                        for (root,child,p) in [(28+k,10+k,Rig.glenohumeral[k]),(10+k,12+k,P(s*212,-69,1040)),
                                               (12+k,14+k,EndAtlas.wrist[k]),(130,16+k,P(s*87,-80,811)),
                                               (16+k,18+k,P(s*73,-82,374)),(18+k,20+k,EndAtlas.ankle[k])] {
                            let parent=rig.transforms[root],bone=rig.transforms[child]
                            if bone.active && (!parent.active ||
                                 simd_distance(parent.camera(p,rig.scale),bone.camera(p,rig.scale))>rig.scale*0.5) {
                                detached+=1
                            }
                        }
                    }
                }
                for j in 0..<12 {
                    let index=12*i+j
                    let local=view.relative[j].map{$0-(model[j]-chest)}
                    let world=view.world[j]
                    let error=world.map{simd_distance($0,model[j])}
                    let change=local.flatMap{p in previous[index].map{p-$0}}
                    if let local {
                        precondition(simd_length(local).isFinite)
                        relative.append(simd_length(local))
                    } else {missing+=1}
                    // Score knee depth failures separately per view and
                    // side. A missing knee must not end a failure streak.
                    if j==8 || j==9 {
                        let k=2*i+(j-8)
                        if let error {worstKnee.observe(Double(error),frame:frames,joint:names[j],lens:label)}
                        if let error,error<400 {
                            kneeHits[k]+=1
                            kneeGap[k]=0
                        } else {
                            kneeGap[k]+=dt
                            longestKneeGap.observe(kneeGap[k],frame:frames,joint:names[j],lens:label)
                        }
                    }
                    if let error {
                        absolute.append(error)
                        if error>worst.mm {worst=(error,frames,names[j])}
                    } else {missingPairs+=1}
                    if let error,error<100 {
                        hits+=1
                        failures[index]=0
                    } else {
                        failures[index]+=dt
                        longest.observe(failures[index],frame:frames,joint:names[j],lens:label)
                    }
                    // Include root motion. A missing reconstruction breaks
                    // adjacency, so its eventual return is never a one-tick jump.
                    var footStep:Float?,velocityError:Double?
                    if let world,let prior=lastWorld[index] {
                        let actual=world-prior,expected=model[j]-lastTruth[j]
                        let residual=Double(simd_length(actual-expected))/dt
                        velocityError=residual
                        velocity.observe(residual,frame:frames,joint:names[j],lens:label)
                        // A planted ankle is stationary in the oracle's world.
                        // Exclude moving feet and the translating platform.
                        if j>=10,simd_length(expected)<0.01 {
                            let distance=simd_length(actual)
                            footStep=distance
                            planted.observe(Double(distance),frame:frames,joint:names[j],lens:label)
                        }
                    }
                    lastWorld[index]=world
                    if let change {
                        step.append(simd_length(change))
                        if let prior=speed[index] {second.append(simd_distance(prior,change))}
                    }
                    previous[index]=local;speed[index]=change
                    if let e=view.pixels[j] {pixels.append(e)}
                    if i==0,let p=pair.mac.relative[j],let q=pair.phone.relative[j] {
                        paired.append(simd_distance(p,q))
                    }
                    if record {
                        func vec(_ p:P?)->String {p.map{"\($0.x),\($0.y),\($0.z)"} ?? ",,"}
                        func scalar(_ x:Float?)->String {x.map{String($0)} ?? ""}
                        let fields=[String(frames),String(t),pose.name,label,String(lens.range),
                                    String(lens.focal),names[j],vec(model[j]),vec(world),scalar(error),
                                    scalar(local.map{simd_length($0)}),scalar(view.pixels[j]),
                                    scalar(change.map{simd_length($0)}),scalar(pair.gap),
                                    scalar(pair.triangulated[j].map{simd_distance($0,model[j])}),
                                    scalar(footStep),velocityError.map{String($0)} ?? "",String(failures[index]),scalar(angle)]
                        csv+=fields.joined(separator:",")+"\n"
                    }
                }
            }
            if absolute.count-before==24 {coveredFrames+=1}
            if hits==24 {correctFrames+=1}
            lastTruth=model
            lastTime=t
        }

        // Fixed camera/subject controls. Adversarial trials are reported
        // separately so a poor combination cannot hide in a pooled score.
        func validate(_ path:Trial.Path) {
            let label=path.rawValue
            precondition(fit && linked && reference,"Incomplete paired calibration: \(label)")
            precondition(frames==1248 && anchors==frames,"Missing Hatha frames or anchors: \(label)")
            precondition(detached==0 && missing<frames,"Disconnected or missing bones: \(label)")
            let threshold:Float
            switch path {
            case .mid,.far: threshold=0.97
            case .near: threshold=0.90
            case .occlusion: threshold=0.96
            case .moving,.walk: threshold=0.95
            }
            precondition(Float(absolute.filter{$0<100}.count)>threshold*Float(24*frames),
                         "Absolute joint accuracy: \(label)")
            func check(_ values:[Float],_ limit:Float,_ name:String) {
                precondition(!values.isEmpty && values.filter{$0>limit}.count<=values.count/20,
                             "Hatha \(label) exceeded \(name) p95 limit \(limit)")
            }
            check(anchorsMM,55,"chest position (mm)")
            check(angles,12,"chest orientation (deg)")
            validateBend(label)
            check(scales,0.09,"scale ratio error")
            check(step,16,"step error (mm)")
            check(second,20,"second difference (mm)")
            check(pixels,path == .near ? 65:38,"reprojection (px)")
            check(paired,1,"paired disagreement (mm)")
            // A rare reversal can pass every percentile check. Bound
            // individual planted ankle steps and count whole poses too.
            let plantedLimit:Double
            switch path {
            case .mid,.far: plantedLimit=50
            case .occlusion: plantedLimit=110
            default: plantedLimit=200
            }
            if path != .walk {
                precondition(planted.frame>0 && planted.value<plantedLimit,
                             "Planted foot moved in \(label) frame \(planted.frame)")
            }
            precondition(velocity.value < 5500 && longest.value < 9,"Sudden or sustained error: \(label)")
            if path == .occlusion {
                precondition(coveredFrames*100>88*frames && worst.mm<330,
                             "Lost limb or excessive reach error during a tracking gap")
            }
            if path == .near || path == .moving {
                let limit:Float=path == .near ? 300:400
                precondition(worst.mm < limit,"Crop error in \(label) at frame \(worst.frame) for \(worst.key)")
            }
            let floor:Float=path == .near ? 0.48:(path == .walk ? 0.90:0.78)
            precondition(Float(correctFrames)>floor*Float(frames),"Full pose accuracy: \(label)")
        }

        // Missing bones count against both PCK denominators. A missing
        // second view means no absolute estimate, even for an intact arm.
        // Whole-frame scores require all 12 joints in both views. Paired
        // ray scores have 12 opportunities per frame, one per joint.
        static let header="course,frames,missing,unlocated,detached,anchors,relative_pck100,world_pck100,world_med_mm,world_p95_mm,anchor_p95_mm,px_p95,step_p95_mm,accel_p95_mm,thorax_p95_deg,scale_p95,pair_p95_mm,worst_mm,worst_frame,worst_joint"
            + ",frame_coverage,frame_pck100,planted_step_max_mm,planted_step_frame,planted_step_joint,planted_step_lens"
            + ",velocity_error_max_mm_s,velocity_error_frame,velocity_error_joint,velocity_error_lens"
            + ",longest_failure_s,failure_end_frame,failure_joint,failure_lens"
            + ",triangulated_coverage,triangulated_pck100,triangulated_p95_mm,anchor_gap_p95_mm"
            + ",mac_thorax_misses,phone_thorax_misses,thorax_failure_s,thorax_end_frame,thorax_lens"
            + ",knee_min_pck400,knee_max_mm,knee_max_frame,knee_max_joint,knee_max_lens"
            + ",knee_failure_s,knee_failure_end_frame,knee_failure_joint,knee_failure_lens"
        func row(_ label:String)->String {
            func quantile(_ v:[Float],_ q:Float=0.95)->Float {
                guard !v.isEmpty else {return .infinity}
                precondition(v.allSatisfy{$0.isFinite})
                return v.sorted()[Int(ceil(q*Float(v.count)))-1]
            }
            func pck(_ v:[Float])->Float {frames==0 ? 0:Float(v.filter{$0<100}.count)/Float(24*frames)}
            let values=[pck(relative),pck(absolute),quantile(absolute,0.5),quantile(absolute),
                        quantile(anchorsMM),quantile(pixels),quantile(step),quantile(second),
                        quantile(angles),quantile(scales),quantile(paired),worst.mm]
            let numbers=values.map{String(format:"%.4f",$0)}.joined(separator:",")
            let base="\(label),\(frames),\(missing),\(missingPairs),\(detached),\(anchors),\(numbers),\(worst.frame),\(worst.key)"
            func fraction(_ count:Int,_ perFrame:Int=1)->String {
                String(format:"%.4f",frames==0 ? 0:Double(count)/Double(perFrame*frames))
            }
            var fields=[base,fraction(coveredFrames),fraction(correctFrames)]
            fields+=planted.fields()
            fields+=velocity.fields()
            fields+=longest.fields(zeroIfAbsent:frames>0)
            fields+=[fraction(triangulated.count,12),fraction(triangulated.filter{$0<100}.count,12),
                     String(format:"%.4f",quantile(triangulated)),String(format:"%.4f",quantile(anchorGaps))]
            fields+=axisMisses.map{String($0)}
            let axis=longestAxisGap.fields(zeroIfAbsent:frames>0)
            fields+=[axis[0],axis[1],axis[3]]
            fields.append(fraction(kneeHits.min() ?? 0))
            fields+=worstKnee.fields()
            fields+=longestKneeGap.fields(zeroIfAbsent:frames>0)
            return fields.joined(separator:",")
        }
    }
}

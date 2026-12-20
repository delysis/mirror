import Foundation
import simd

// An independent camera-free multi-body association audit.
// Oracle identity and metric position stay outside the tested code.
private typealias P=SIMD2<Double>
private typealias V=SIMD3<Double>
private typealias J=[String:Landmark]
private struct Draw {
    var state:UInt64
    mutating func sample()->Double {
        state=state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state>>11)/Double(UInt64(1)<<53)
    }
    mutating func jitter()->Double { (sample()+sample()+sample()+sample()-2)*sqrt(3) }
}
private enum Course:String,CaseIterable {
    case clean, energy, grain, crop, same, holes, transit, blocked, turnback, blind
}
private struct Actor {
    let center:V
    let yaw,span,height:Double
}
private struct Trial {
    let count,seed,hz:Int
    let turning,hiddenFaces,swaps:Bool
    let course:Course
    let width,height:Int
    let f,cameraHeight,pitch,roll:Double
    var draw:Draw
    init(count:Int,seed:Int,hz:Int,course:Course,turning:Bool,hiddenFaces:Bool,swaps:Bool) {
        self.swaps=swaps
        self.hiddenFaces=hiddenFaces
        self.turning=turning
        self.count=count
        self.seed=seed
        self.hz=hz
        self.course=course
        self.draw=Draw(state:UInt64(111985+93*seed+68*count+hz))
        let dims=[(1280,720,815.0),(960,540,793.0),(1440,1080,1190.0)]
        (width,height,f)=dims[seed%3]
        cameraHeight=1.465+0.08*sin(Double(seed)*2.8)
        pitch=(turning ? 0.052:0.102)*cos(Double(seed)*4.29)
        roll=0.027*sin(Double(seed)*0.93)
    }
    func project(_ p:V)->P {
        // X right, Y above the ground, Z forward from the camera, meters.
        let y=cameraHeight-p.y
        let z=cos(pitch)*p.z+sin(pitch)*y
        let q=cos(pitch)*y-sin(pitch)*p.z
        return P(Double(width)/2+f*(cos(roll)*p.x-sin(roll)*q)/z,
                 Double(height)/2+f*(sin(roll)*p.x+cos(roll)*q)/z)
    }
    func subject(_ i:Int,_ t:Double)->Actor {
        // Parallel lanes give each actor a different depth. Rotate the lane
        // assignment by seed so the primary isn't necessarily in front.
        let phase=Double(seed)*1.38+Double(i)*2.717
        let lane=(i+seed)%count
        let s=Double(i)*2/Double(count-1)-1
        let d=course == .transit ? 0.40:0.12
        let z=(turning ? 2.54+0.423*Double(lane):2.44+0.48*Double(lane))
            + d*sin(2*t+Double(seed))+(turning ? 0.032:0.05)*sin(2*t+phase)
        let side=seed%2==0 ? 1.0 : -1.0
        let sync=course == .energy || course == .transit || course == .turnback
        let tau=t-2.05+(sync ? 0.24:0.023)*cos(phase)
        let u=min(1.0,max(-1.0,tau/1.65))
        let path=course == .turnback ? hypot(0.05,u):sin(.pi*0.5*u)
        let x=side*(turning ? 0.331:0.315)*s*path+0.008*sin(3*t+phase)
        let equal=course == .same
        let y=1.465+(equal ? 0.01:0.069)*sin(phase)+0.018*sin(8*t+phase)
        let a=equal ? (0.34+0.034*Double(lane)) : 0.405+0.052*cos(phase*1.67)
        let h=equal ? (0.45+0.041*Double(lane)) : 0.505+0.044*sin(phase)
        let yaw=(course == .energy ? 1.22:0.23)*sin(3*t+phase)
        return Actor(center:V(x*z,y,z),yaw:yaw,span:a,height:h)
    }
    mutating func observe(_ i:Int,_ people:[Actor],_ t:Double)->J? {
        let a=people[i]
        let c=project(a.center)
        let tick=t-2.05
        let gap=course == .holes || course == .transit
        // Gap durations are shorter than the tracker's 0.5 second lifetime.
        // The nearest subject stays visible in the depth-gated cases.
        var density=0.0
        for b in people where b.center.z<a.center.z {
            let radius=0.5*f*b.span/b.center.z
            let dist=simd_distance(c,project(b.center))
            density=max(density,1-dist/radius)
        }
        let phase=Double(seed)*2.37+Double(i)*1.53
        let crowded=course == .blocked || course == .blind
        let close=abs(tick)<0.43
        let sigma:Double
        switch course {
        case .clean:sigma=0
        case .grain,.crop:sigma=7.0
        case .same,.turnback,.blind:sigma=4.6
        default:sigma=3.2
        }
        // Correlate error within each figure, with additional independent noise.
        let shift=P(draw.jitter(),draw.jitter())*(sigma*0.35)
        var j=J()
        func set(_ key:String,_ x:Double,_ y:Double,_ z:Double) {
            let world=a.center+V(x*cos(a.yaw)+z*sin(a.yaw),y,z*cos(a.yaw)-x*sin(a.yaw))
            let point=project(world)+shift+P(draw.jitter(),draw.jitter())*sigma
            if point.x<0 || point.x>Double(width) || point.y<0 || point.y>Double(height) {return}
            j[key]=Landmark(x:point.x/Double(width),y:point.y/Double(height),confidence:0.92)
        }
        set("neck",0,0,0)
        set("root",0,-a.height,0)
        let head=turning ? 1.1*sin(t*6+phase):0
        set("nose",0.12*sin(head),0.147,-0.097*cos(head))
        for (s,prefix) in [(1.0,"left_"),(-1.0,"right_")] {
            set(prefix+"shoulder",s*a.span/2,0,0)
            set(prefix+"hip",s*a.span*0.32,-a.height,0)
            if !turning {
                set(prefix+"eye",s*0.032,0.183,-0.076)
                set(prefix+"elbow",s*a.span*0.57,-a.height*0.50,s*0.113*sin(6*t+phase))
                set(prefix+"wrist",s*a.span*0.64,-a.height*0.97,s*0.19*sin(6*t+phase))
                continue
            }
            set(prefix+"eye",s*0.032*cos(head)+0.075*sin(head),0.183,-0.076*cos(head)-0.032*s*sin(head))
            let theta=6*t+phase+s*0.42
            let raise=1.25+1.14*sin(theta)
            let fore=0.69+0.59*cos(0.7*theta)
            let upper=0.30+0.025*cos(phase)
            let ex=s*(a.span/2+upper*sin(raise)*cos(fore))
            let ey = -upper*cos(raise)
            let ez = -upper*sin(raise)*sin(fore)
            set(prefix+"elbow",ex,ey,ez)
            set(prefix+"wrist",ex,ey+0.23*sin(fore),ez-0.23*cos(fore))
            let phi=0.33*s*sin(6*t+phase)+0.08
            set(prefix+"knee",s*a.span*0.32+0.4*sin(phi),-a.height-0.4*cos(phi),0)
            if close {
                let coin=draw.sample()
                if coin<0.20 {j.removeValue(forKey:prefix+"elbow")}
                if coin<0.38 {j.removeValue(forKey:prefix+"eye")}
                if course == .blind {j.removeValue(forKey:prefix+"knee")}
            }
            if course == .crop {j.removeValue(forKey:prefix+"knee")}
        }
        if gap && i>0 && abs(tick-0.088*sin(phase))<0.048+0.088*abs(cos(phase)) {return nil}
        if crowded && density>0.47 && abs(tick)<0.125 {return nil}
        if crowded && density>0.08 && close {
            j.removeValue(forKey:"neck")
            j.removeValue(forKey:tick<0 ? "left_shoulder":"right_shoulder")
            if course == .blind {
                j.removeValue(forKey:"root")
                j.removeValue(forKey:tick<0 ? "right_hip":"left_hip")
            }
        }
        if course == .crop || (course == .blind && close && density<=0.08) {
            for k in ["root","left_hip","right_hip"] {j.removeValue(forKey:k)}
        }
        if course == .energy && close && abs(sin(8*t+phase))>0.7 {
            j.removeValue(forKey:"neck")
            j.removeValue(forKey:cos(12*t+phase)<0 ? "left_shoulder":"right_shoulder")
        }
        if hiddenFaces && i%2==1 && abs(tick)<0.49 {
            for key in ["nose","left_eye","right_eye"] {j.removeValue(forKey:key)}
        }
        // Exchange body-side labels without moving either person.
        if swaps && i==seed%count && abs(tick) < (0.5+Double(seed%4))/Double(hz) {
            for key in ["shoulder","hip","elbow","eye","wrist","knee"] {
                if (seed%3==0 && key=="hip") || (seed%3==1 && key=="shoulder") {continue}
                let a="left_"+key,b="right_"+key
                if let l=j[a],let r=j[b] { j[a]=r;j[b]=l }
            }
        }
        return j
    }
    mutating func run(_ score:inout Score,trace:Bool) {
        var tracker=CrowdTracker()
        var first=[Int:Int](),owner=[Int:Int](),last=[Int:(time:Int,id:Int?)](),runLength=[Int:Int]()
        let end=4*hz-1
        var damaged=false
        score.clips+=1
        for frame in 0...end {
            let jitter=hiddenFaces ? 0.3*sin(Double(frame)*1.449+Double(seed)):0
            let t=(Double(frame)+jitter)/Double(hz)
            let people=(0..<count).map{subject($0,t)}
            var group=[(Int,J)]()
            for i in people.indices {
                // Primary observed alone before all other people arrive.
                if frame<3 && i>0 {continue}
                if let j=observe(i,people,t) {group.append((i,j))}
                else {score.hidden+=1}
            }
            for j in group.indices.reversed() {
                let k=Int(draw.sample()*Double(j+1))
                group.swapAt(j,k)
            }
            let tracks=tracker.update(group.map{$0.1},width:width,height:height,time:t)
            precondition(Set(tracks.map(\.id)).count==tracks.count)
            var ids=[Int:Int]()
            var front:Int?
            for track in tracks {
                // Match after tracking without any hidden label or required
                // face point. Even one stale or modified joint must fail.
                let matches=group.filter { _,raw in
                    raw.count==track.joints.count && raw.allSatisfy { key,source in
                        guard let p=track.joints[key] else {return false}
                        return p.x==source.x && p.y==source.y && p.confidence==source.confidence
                    }
                }
                precondition(matches.count==1)
                let i=matches[0].0
                precondition(ids[i]==nil)
                if front==nil {front=i}
                if owner[track.id]==nil {owner[track.id]=i}
                if first[i]==nil {first[i]=track.id}
                ids[i]=track.id
            }
            for (i,_) in group {
                let id=ids[i]
                let transfer=id != nil && owner[id!] != i
                let fragment=id != nil && !transfer && first[i] != id
                let missed=id==nil
                let wrong=transfer || fragment || missed
                let priority=i==0 && front != 0
                let gap=last[i].map{frame>$0.time+1} ?? false
                let swapped=last[i].map{id != $0.id} ?? false
                let run=transfer ? (gap ? 1:(runLength[i] ?? 0)+1):0
                score.visible+=1
                if i==0 {score.primaryVisible+=1}
                if priority {score.priorityWrong+=1}
                if gap {
                    score.reappear+=1
                    if missed || swapped {score.wrongReturn+=1}
                }
                if swapped {score.switches+=1}
                if missed {score.missed+=1}
                if transfer {
                    score.transfers+=1
                    let distance=simd_distance(people[i].center,people[owner[id!]!].center)
                    score.worstMM=max(score.worstMM,Int(distance*1000))
                }
                if fragment {score.fragments+=1}
                if frame==end {
                    score.finalActors+=1
                    if wrong {score.finalWrong+=1}
                    if priority {score.finalPriority+=1}
                }
                if trace && (swapped || (frame==end && (priority || wrong || missed))) {
                    print("event,\(course.rawValue),\(count),\(seed),\(hz),\(frame),\(i),\(id ?? -1),\(first[i] ?? -1),\(owner[id ?? -1] ?? -1),\(front ?? -1)")
                }
                damaged=damaged || wrong
                score.maxRunMS=max(score.maxRunMS,1000*run/hz)
                runLength[i]=run
                last[i]=(frame,id)
            }
        }
        if damaged {score.damaged+=1}
    }
}
private struct Score {
    var clips=0,damaged=0,visible=0,hidden=0,transfers=0,fragments=0,missed=0
    var primaryVisible=0,priorityWrong=0,reappear=0,wrongReturn=0,switches=0
    var finalActors=0,finalWrong=0,finalPriority=0,maxRunMS=0,worstMM=0
    func row(_ mode:String,_ count:Int) {
        let values=[count,clips,damaged,visible,hidden,transfers+fragments+missed,transfers,fragments,missed,
                    primaryVisible,priorityWrong,reappear,wrongReturn,switches,finalActors,
                    finalWrong,finalPriority,maxRunMS,worstMM]
        print(mode+","+values.map(String.init).joined(separator:","))
    }
    mutating func add(_ b:Score) {
        clips+=b.clips;damaged+=b.damaged;visible+=b.visible;hidden+=b.hidden
        transfers+=b.transfers;fragments+=b.fragments;missed+=b.missed
        primaryVisible+=b.primaryVisible;priorityWrong+=b.priorityWrong;reappear+=b.reappear
        wrongReturn+=b.wrongReturn;switches+=b.switches;finalActors+=b.finalActors
        finalWrong+=b.finalWrong;finalPriority+=b.finalPriority
        maxRunMS=max(maxRunMS,b.maxRunMS);worstMM=max(worstMM,b.worstMM)
    }
}
// A weak detection can continue a recent track but cannot start one or renew itself.
func checkWeakCrowd() {
    var tracker=CrowdTracker()
    func person(_ x:Double)->[String:Landmark] {
        func p(_ dx:Double,_ y:Double)->Landmark {Landmark(x:x+dx,y:y,confidence:0.95)}
        return ["neck":p(0,0.3),"nose":p(0,0.2),"root":p(0,0.6),
                "left_shoulder":p(0.06,0.3),"right_shoulder":p(-0.06,0.3),
                "left_hip":p(0.03,0.6),"right_hip":p(-0.03,0.6)]
    }
    func ids(_ t:Double,_ people:[[String:Landmark]])->[Int] {
        tracker.update(people,width:1000,height:600,time:t)
            .sorted {$0.joints["neck"]!.x<$1.joints["neck"]!.x}.map(\.id)
    }
    let a=person(0.25),b=person(0.75)
    let torso=a.filter{!$0.key.hasSuffix("shoulder")}
    let crop=b.filter{$0.key=="neck" || $0.key=="nose" || $0.key=="left_shoulder"}
    let opposite=b.filter{$0.key=="neck" || $0.key=="nose" || $0.key=="right_shoulder"}
    precondition(ids(0,[torso,crop]).isEmpty)
    let pair=ids(0.1,[a,b])
    precondition(Set(pair).count==2)
    let entrant=person(0.33).filter{!$0.key.hasSuffix("shoulder")}
    precondition(ids(0.14,[entrant,b])==[pair[1]])
    precondition(ids(0.18,[crop,torso])==pair)
    precondition(ids(0.20,[torso,opposite])==pair)
    precondition(ids(0.22,[b,a])==pair)
    for i in 1...9 {
        let partial=ids(0.22+0.05*Double(i),[torso,i%2==0 ? opposite:crop])
        if i<=4 {precondition(partial==pair)}
        if i==9 {precondition(partial.isEmpty)}
    }
    precondition(ids(0.69,[a,b])==pair)
    let fresh=ids(1.4,[b,a])
    precondition(Set(fresh).count==2 && Set(fresh).isDisjoint(with:pair))

    // A proposal with no independent landmark must not start another
    // rig or steal an ID, even when the detector delivers it first.
    let partial=a.filter { $0.key != "root" && $0.key != "right_hip" }
    var splice=a
    splice["nose"]=b["nose"]
    var reciprocal=b
    reciprocal["nose"]=a["nose"]
    for reversed in [false,true] {
        tracker=CrowdTracker()
        let originals=ids(0,[a,b])
        let copies = [a,partial,splice]
        let rescored = copies.map { chart in
            chart.mapValues { Landmark(x:$0.x,y:$0.y,confidence:0.38) }
        }
        for (i,copy) in (copies + rescored).enumerated() {
            let frames=reversed ? [copy,b,a]:[a,b,copy]
            precondition(ids(Double(i+1)/60,frames)==originals,"Duplicate crowded out an original")
        }
        // A unique measurement must survive, even at the same center.
        var independent=splice
        independent["nose"]=Landmark(x:0.750001,y:0.2,confidence:0.95)
        precondition(Set(ids(0.14,[independent,b,a])).count==3)
    }
    func observations(_ frames:[[String:Landmark]])->[Double] {
        var subject=CrowdTracker()
        return subject.update(frames,width:1000,height:600,time:0).map { $0.joints["nose"]!.x }
    }
    let ambiguous=[a,b,splice,reciprocal]
    precondition(observations(ambiguous).count==4)
    precondition(observations(ambiguous)==observations(ambiguous.reversed()))
}

// Duplicate charts are reported in source pixels. Vary input order,
// resolution, coverage and the history before the same apparent overlap.
private func checkRepeatedProposals() {
    for h in [360,720,1440] {
        let w=h*16/9
        func person(_ x:Double,_ span:Double=64)->J {
            var result=J()
            func p(_ dx:Double,_ dy:Double)->Landmark {
                Landmark(x:(x+span*dx/320)/1280,y:(180+span*dy/320)/720,confidence:0.91)
            }
            for (side,s) in [("left_",1.0),("right_",-1.0)] {
                result[side+"shoulder"]=p(160*s,0)
                result[side+"eye"]=p(34*s,-175)
                result[side+"elbow"]=p(199*s,282)
                result[side+"wrist"]=p(188*s,552)
                result[side+"hip"]=p(88*s,503)
                result[side+"knee"]=p(88*s,924)
                result[side+"ankle"]=p(88*s,1347)
            }
            result["nose"]=p(0,-146)
            result["neck"]=p(0,0)
            result["root"]=p(0,503)
            return result
        }
        func offset(_ p:Landmark,_ x:Double)->Landmark {
            Landmark(x:p.x+x/1280,y:p.y,confidence:0.85)
        }
        let a=person(440),b=person(859)
        var echo=a.mapValues { offset($0,0.63) }
        echo["left_wrist"]=nil
        var blend=a
        for key in ["left_knee","right_knee","left_ankle","right_ankle"] {blend[key]=b[key]}
        blend=blend.mapValues { offset($0,0.35) }
        var wrist=a
        wrist["left_wrist"]=offset(a["left_wrist"]!,12)
        for reverse in [false,true] {
            var tracker=CrowdTracker()
            func update(_ n:Int,_ charts:[J])->[CrowdPose] {
                tracker.update(reverse ? charts.reversed():charts,width:w,height:h,time:Double(n)/25)
            }
            let originals=update(0,[a,b]).map(\.id)
            precondition(originals.count==2)
            for n in 1...12 {
                let poses=update(n,[a,b,echo,blend])
                precondition(poses.map(\.id)==originals && poses.allSatisfy { $0.joints==a || $0.joints==b })
            }
            // Neither crop contains the other. A missing eye in one and
            // a missing wrist in the other still describe a single pose.
            var partial=a
            partial["right_eye"]=nil
            tracker=CrowdTracker()
            let merged=update(0,[partial,echo])
            precondition(merged.count==1 && (merged[0].joints==partial || merged[0].joints==echo))
            // With neither shoulder pair intact, demand a tighter
            // match. These two crops differ by 1.4 px at 720p.
            var cropped=partial
            cropped["left_shoulder"]=nil
            var similar=cropped.mapValues {offset($0,1.4)}
            tracker=CrowdTracker()
            precondition(update(0,[cropped,similar]).count==2)
            similar=cropped.mapValues {offset($0,0.7)}
            tracker=CrowdTracker()
            precondition(update(0,[cropped,similar]).count==1)
            // Opposite shoulder fragments lack a common shoulder.
            var first=partial,second=echo
            first["left_shoulder"]=nil
            second["right_shoulder"]=nil
            tracker=CrowdTracker()
            precondition(update(0,[first,second]).count==2)
            // A swap of every side label is still a copy if all points
            // agree. Keep the higher-confidence chart unmodified.
            var swapped=a.mapValues {offset($0,0.32)}
            for part in ["shoulder","eye","elbow","wrist","hip","knee","ankle"] {
                let left="left_"+part,right="right_"+part
                let point=swapped[left]
                swapped[left]=swapped[right]
                swapped[right]=point
            }
            tracker=CrowdTracker()
            let folded=update(0,[a,swapped])
            precondition(folded.count==1 && folded[0].joints==a)
            // One bad wrist may legitimately signal a second person.
            // That observation alone cannot perpetuate an echo.
            tracker=CrowdTracker()
            precondition(update(0,[a,wrist]).count==2)
            for n in 1...20 {precondition(update(n,[a,echo]).count==1)}
            // Independent paths converge, then a redundant chart replaces
            // one person. A bystander and intermittent gaps must not renew it.
            tracker=CrowdTracker()
            for n in 0..<10 {precondition(update(n,[a,person(490-5*Double(n)),b]).count==3)}
            for n in 10..<48 {
                let poses=update(n,n>=15 && n%4==0 ? [a,b]:[a,echo,b])
                if n<15 {precondition(poses.count==3)}
                if n>24 {precondition(poses.count==2)}
            }
            // Two faulty crops at one center are not independent donors.
            tracker=CrowdTracker()
            var left=a.mapValues {offset($0,0.2)},right=a.mapValues {offset($0,-0.2)}
            left["left_eye"]=offset(a["left_eye"]!,24)
            right["right_eye"]=offset(a["right_eye"]!,-24)
            precondition(update(0,[left,right,a]).contains { $0.joints==a })
        }
        if h==720 {
            var tracker=CrowdTracker()
            var small=person(440,18.1)
            small["left_wrist"]=nil
            let hint=person(440,17.8)
            precondition(tracker.update([hint],width:w,height:h,time:0).isEmpty)
            let entry=tracker.update([hint,small],width:w,height:h,time:0.04)
            precondition(entry.count==1 && entry[0].joints==small)
            precondition(tracker.update([hint],width:w,height:h,time:0.08).first?.id==entry[0].id)
            precondition(tracker.update([hint],width:w,height:h,time:0.48).isEmpty)
        }
    }
}

// Two walkers vanish behind a nearer bystander for seven frames.
// Their projections meet, but the tracks are on different depth planes.
// Assign by submitted observation, independent of rank and detector order.
private func checkSharedGap() {
    func torso(_ x:Double,_ y:Double,_ w:Double,_ h:Double)->J {
        func p(_ dx:Double,_ dy:Double)->Landmark {
            Landmark(x:(x+dx)/1280,y:(y+dy)/720,confidence:0.95)
        }
        return ["neck":p(0,0),"root":p(0,h),"nose":p(0,-0.32*h),
                "left_shoulder":p(w/2,0),"right_shoulder":p(-w/2,0),
                "left_hip":p(w/4,h),"right_hip":p(-w/4,h)]
    }
    // Vary the last exposure independently. Both people stop while
    // hidden, where coasting would have put them on opposite sides.
    for speed in [7.0,14.0] {
        var tracker=CrowdTracker()
        var owners=[Int:Int]()
        for n in -12...9 {
            let k=Double(min(n,0))
            var row=[(0,torso(950,300,75,115))]
            if n<=0 || n>=5 {row.append((1,torso(600+speed*k,300,43,75)))}
            if n<0 || n>=5 {row.append((2,torso(644-speed*(k+1),307,42,59)))}
            if n%2==0 {row.reverse()}
            let out=tracker.update(row.map{$0.1},width:1280,height:720,time:1+Double(n)/20)
            precondition(out.count==row.count)
            for (actor,joints) in row {
                let id=out.first{$0.joints==joints}?.id
                if n == -12 {owners[actor]=id}
                precondition(id != nil && id==owners[actor],"Switched walkers after asynchronous stop")
            }
        }
    }
    // The one visible body can change at the overlap. Contrast that
    // handoff with the same angular size reached over several frames
    // by the original walker approaching or receding from the lens.
    for delta in [-0.07,0.07] {
        for continuous in [true,false] {
            var tracker=CrowdTracker()
            var owners=[Int:Int]()
            for n in -12...9 {
                let travel=Double(4*(min(n+5,0)+max(n+1,0)))
                let scale=continuous ? 1+delta*Double(min(4,max(0,n+4)))/4:1
                var row=[(0,torso(950,300,75,115))]
                if n<0 || n>=3 || continuous {
                    row.append((1,torso(550+travel,300,54*scale,86*scale)))
                }
                if n <= -5 || (!continuous && n>=0) {
                    row.append((2,torso(550-travel,300,54*(1+delta),86*(1+delta))))
                }
                if n%2==0 {row.reverse()}
                let out=tracker.update(row.map{$0.1},width:1280,height:720,time:1+Double(n)/20)
                precondition(out.count==row.count)
                for (actor,joints) in row {
                    let id=out.first{$0.joints==joints}?.id
                    if n == -12 {owners[actor]=id}
                    precondition(id != nil && id==owners[actor],"Confused depth change with handoff")
                }
            }
        }
    }
    // Two people approach behind a foreground obstruction. One
    // shoulder pair narrows before they vanish. The nearer torso
    // returns first, either braking or continuing through the gap.
    for stop in [true,false] {
        for reverse in [true,false] {
            var tracker=CrowdTracker()
            var owners=[Int]()
            for k in -8...8 {
                let u=stop && k>0 ? -max(0,k-4):k
                let v=stop && k>0 ? u-1:k
                let near=torso(600-7*Double(u),310,k==0 ? 23:44,k==0 ? 61:69)
                let far=torso(568+7*Double(v),294,36,56.88)
                var visible=[torso(900,330,59,85)]
                if k<=0 || k>=4 {visible.append(near)}
                if k<0 || k>=5 {visible.append(far)}
                let poses=tracker.update(reverse ? visible.reversed():visible,
                                         width:1280,height:720,time:Double(k+8)/20)
                let ids=visible.compactMap { body in poses.first { $0.joints==body }?.id }
                if k == -8 {owners=ids}
                precondition(owners.count==3 && ids==Array(owners.prefix(visible.count)),
                             "Transferred a returning walker to a different torso")
            }
        }
    }
    // Same screen position after a gap. A simultaneous change in
    // proportions can distinguish an arrival from a step or a fold.
    func chart(_ width:Double,_ hips:Double,_ length:Double,_ fold:Bool=false)->J {
        let y=fold ? 249.0:220.0
        var j=torso(450,y,width,length)
        j["nose"]=Landmark(x:(fold ? 446.0:450.0)/1280,y:(y-(fold ? 9:30))/720,confidence:0.94)
        for (name,side) in [("left_hip",1.0),("right_hip",-1.0)] {
            j[name]=Landmark(x:(450+side*hips/2)/1280,y:(y+length)/720,confidence:0.94)
        }
        return j
    }
    let start=chart(100,60,130),peer=torso(905,220,96,119)
    // A person folding towards the lens can foreshorten the torso
    // while bringing the face nearer. A different build can change
    // both widths in proportion without bringing the face nearer.
    var nearFold=chart(134,73,100)
    nearFold["nose"]=Landmark(x:450.0/1280,y:182.0/720,confidence:0.94)
    for (end,same) in [(nearFold,true),(chart(120,72,103),false),
                       (chart(117,81,102),false),(chart(135,70,102),false),
                       (chart(85,44,165),false),(chart(125,75,162),true),
                       (chart(135,70,102,true),true),(start,true)] {
        for gap in [true,false] {
            var tracker=CrowdTracker()
            var initial:Int?
            for i in 0...7 {
                if !gap && (3...5).contains(i) {continue}
                let people=i<3 ? [start,peer]:(i<6 ? [peer]:[end,peer])
                let poses=tracker.update(people,width:1280,height:720,time:Double(i)*0.06)
                if i==0 {initial=poses.first(where:{$0.joints==start})?.id}
                if i>=6 {
                    guard let initial,let current=poses.first(where:{$0.joints==end})?.id else {
                        preconditionFailure("Lost visible arrival")
                    }
                    precondition((current==initial)==(same || !gap),"Wrong identity on return")
                }
            }
        }
    }
    // A lateral label vanishes, then returns on the opposite side.
    // At high rates a stale offset can pass the first match and then
    // split the track one frame later as smoothing catches up.
    for rate in [40,53,60] {
        for mirror in [-1.0,1.0] {
            var tracker=CrowdTracker()
            var id:Int?
            for i in 0...20 {
                let side=(3..<16).contains(i) ? mirror:-mirror
                let sign:Double=i<16 ? 1:-1
                var partial=chart(sign*114,sign*78,105)
                partial["nose"]=nil
                for part in ["shoulder","hip"] {
                    partial[(side<0 ? "left_":"right_")+part]=nil
                }
                let time=Double(i)/Double(rate)
                let poses=tracker.update([peer,partial],width:1280,height:720,time:time)
                guard let now=poses.first(where:{$0.joints==partial})?.id else {
                    preconditionFailure("Lost half-visible torso")
                }
                if let id {precondition(now==id,"Returning landmarks split stationary track")}
                id=now
            }
        }
    }
    // Re-delivering an exposure with hidden shoulders must preserve
    // the same track when only the shoulders are visible next.
    let axis=start.filter { $0.key=="neck" || $0.key=="root" }
    let shoulders=start.filter { $0.key.hasSuffix("_shoulder") }
    for duplicate in [false,true] {
        var tracker=CrowdTracker()
        func check(_ j:J,_ t:Double,_ reverse:Bool=false)->Int {
            let poses=tracker.update(reverse ? [peer,j]:[j,peer],width:1280,height:720,time:t)
            guard poses.count==2,let id=poses.first(where:{$0.joints==j})?.id else {
                preconditionFailure("Lost torso on a repeated exposure")
            }
            return id
        }
        let id=check(start,0)
        precondition(check(axis,0.05)==id)
        if duplicate {precondition(check(axis,0.05,true)==id)}
        precondition(check(shoulders,0.10)==id,"Repeated exposure erased the shoulders")
    }
    // Two people at different depths overlap on screen. Only the
    // central landmarks survive at the closest approach. Exchanging
    // IDs here can leave both rigs on the wrong people for the rest
    // of the clip. Also check a real crossing and a mislabeled return.
    enum Crossing:CaseIterable {case brake,pass,interrupted}
    for crossing in Crossing.allCases {
        for rate in [13,21,33] {
            var tracker=CrowdTracker()
            var owners=[Int:Int]()
            for frame in -(rate/2)...(rate/2) {
                let t=Double(frame)/Double(rate)
                var people=[(0,peer)]
                if crossing != .interrupted || t < -0.15 || t >= 0.04 {
                    let travel=crossing == .brake ? 0.055-hypot(t,0.055):t
                    for sign in [-1,1] {
                        var joints=torso(535+Double(sign)*165*travel,300+Double(sign)*2,78,sign>0 ? 102:122)
                        joints["nose"]=nil
                        for part in ["shoulder","hip"] {
                            let side=(t<0 ? -sign:sign)>0 ? "left_":"right_"
                            if abs(t)<0.28 {joints[side+part]=nil}
                            if abs(t)<=0.025 {
                                joints["left_"+part]=nil
                                joints["right_"+part]=nil
                            } else if crossing == .interrupted && t>0 && t<0.20 {
                                let left=joints["left_"+part]
                                joints["left_"+part]=joints["right_"+part]
                                joints["right_"+part]=left
                            }
                        }
                        people.append((sign,joints))
                    }
                }
                if frame%2==0 {people.reverse()}
                let poses=tracker.update(people.map{$0.1},width:1280,height:720,time:1+t)
                precondition(poses.count==people.count)
                for (actor,body) in people {
                    guard let id=poses.first(where:{$0.joints==body})?.id else {
                        preconditionFailure("Missing actor in cropped crossing")
                    }
                    if let prior=owners[actor] {
                        precondition(prior==id,"Cropped \(crossing) swapped actor \(actor) at \(rate) Hz")
                    }
                    owners[actor]=id
                }
            }
        }
    }
    enum Path:CaseIterable {case coast,brake,reverse}
    for path in Path.allCases {
        var tracker=CrowdTracker()
        var ids=[Int:Int]()
        for i in -14...14 {
            let step=Double(i)
            let t:Double
            switch path {
            case .brake where step > -4: t = -pow(min(step-4,0),2)/16
            case .reverse: t = -abs(step)-3
            default: t = step
            }
            var people=[(0,torso(695+step*6,350,78,100))]
            if abs(i)>=4 {
                people.append((1,torso(702-t*13,318,74,92)))
                people.append((2,torso(682+t*11,325,62,80)))
            }
            if i%2==0 {people.reverse()}
            let output=tracker.update(people.map{$0.1},width:1280,height:720,time:1+step/18)
            precondition(output.count==people.count)
            for (tag,joints) in people {
                guard let id=output.first(where:{$0.joints["neck"]?.y==joints["neck"]?.y})?.id else {
                    preconditionFailure("Missing subject \(tag)")
                }
                if let previous=ids[tag] {
                    precondition(previous==id,"Shared gap \(path) swapped subject \(tag) at frame \(i)")
                } else {ids[tag]=id}
            }
        }
    }

    // During a crossing, the first one or two detections after a five-frame
    // gap can be coherent copies of an earlier position. The next clean
    // frame used to swap both IDs until the end of the clip.
    for delayed in 0...2 {
        var tracker=CrowdTracker()
        var ids=[Int:Int]()
        for i in -20...14 {
            let step=Double(i)
            var people=[(0,torso(258,278,134,175))]
            if abs(i)>=3 {
                let lag=(3..<(3+delayed)).contains(i) ? 0.60:0.0
                people.append((1,torso(650-step*10+lag*91,311,91,116)))
                people.append((2,torso(650+step*9-lag*79,304,79,100)))
            }
            if i%2==0 {people.reverse()}
            let out=tracker.update(people.map{$0.1},width:1280,height:720,time:1+step/27)
            precondition(out.count==people.count)
            for (tag,joints) in people {
                let neck=joints["neck"]!
                let match=out.first{$0.joints["neck"]?.x==neck.x && $0.joints["neck"]?.y==neck.y}!
                if let id=ids[tag] {
                    precondition(id==match.id,"Delayed return swapped subject \(tag) at frame \(i)")
                } else {ids[tag]=match.id}
            }
        }
    }

    // The same two walkers either continue or reverse while hidden.
    // In the third case the first detections return at displaced positions
    // with different landmarks missing on each body. The next measurement
    // is clean. Neither walker should carry the other's ID away.
    enum Return:CaseIterable {case pass,lunge,displaced}
    for path in Return.allCases {
        for (rate,speed,shift) in [(24.0,200.0,4.0),(42.0,180.0,0.0)] {
            var tracker=CrowdTracker()
            var owners=[Int:Int]()
            for i in -24...24 {
                let time=Double(i)/rate
                var people=[(0,torso(330,250,95,132))]
                if abs(time)>0.10 {
                    let motion=path == .lunge ? -hypot(time,0.065):time
                    var x=speed*motion-shift
                    let distorted=path == .displaced && i==Int(0.1*rate)+1
                    if distorted {x *= -0.28}
                    var a=torso(640+x,304,79,117)
                    var b=torso(640-x,308,74,104)
                    if distorted {
                        a["left_hip"]=nil
                        b["left_shoulder"]=nil
                        b["root"]=nil
                    }
                    people.append((1,a))
                    people.append((2,b))
                }
                if i%2==0 {people.reverse()}
                let out=tracker.update(people.map{$0.1},width:1280,height:720,time:2+time)
                precondition(out.count==people.count)
                for (tag,joints) in people {
                    let id=out.first{$0.joints["neck"]?.y==joints["neck"]?.y}!.id
                    if let previous=owners[tag] {
                        precondition(id==previous,"Hidden \(path) at \(rate) Hz swapped subject \(tag) at frame \(i)")
                    } else {owners[tag]=id}
                }
            }
        }
    }

    // A correlated detector rebound just after a shared occlusion
    // moves both people outside their normal step gates. Neither the
    // opposite ID nor a fresh ID is an acceptable one-frame substitute.
    for direction in [-1.0,1.0] {
        var tracker=CrowdTracker()
        var ids=[Int:Int]()
        for i in -24...24 {
            let t=Double(i)/16
            var people=[(0,torso(330,250,95,132))]
            if abs(t)>0.10 {
                let x=180*t+8
                let jump:Double=i==2 ? -56:i==3 ? 0.45*56:0
                people.append((1,torso(640+direction*(x+jump),304,83,124)))
                people.append((2,torso(640-direction*(x+jump*0.89),308,75,101)))
            }
            if i%2==0 {people.reverse()}
            let out=tracker.update(people.map{$0.1},width:1280,height:720,time:2+t)
            precondition(out.count==people.count)
            for (owner,joints) in people {
                let id=out.first{$0.joints["neck"]?.y==joints["neck"]?.y}!.id
                if let old=ids[owner] {precondition(old==id,"Rebound lost owner at frame \(i)")}
                ids[owner]=id
            }
        }
    }

    // The same approach can end in a pass or a turn hidden for 300 ms.
    // On a true pass even misleading nose heights must not decide it.
    for reverse in [false,true] {
        var tracker=CrowdTracker()
        var ids=[Int:Int]()
        for i in 0...29 where i<=15 || i>=21 {
            let back=reverse && i>=21
            let dx=Double(back ? 36+12*(i-21):36-12*(i-15))
            var people=[J]()
            for k in 0...1 {
                let x=640+(k==0 ? -dx:dx)
                let w=k==0 ? 94.0:88.0
                var j=torso(x,300,w,w*1.5)
                let higher=(k==0) != (!reverse && i>=21)
                j["nose"]=Landmark(x:x/1280,y:(higher ? 249.0:261.0)/720,confidence:0.95)
                people.append(j)
            }
            if i%2==0 {people.reverse()}
            let out=tracker.update(people,width:1280,height:720,time:Double(i)*0.05)
            precondition(out.count==2)
            for pose in out {
                let owner=pose.joints["root"]!.y>435.0/720 ? 0:1
                if let old=ids[owner] {precondition(old==pose.id,"Return lost owner at frame \(i)")}
                ids[owner]=pose.id
            }
        }
    }

    // A distant witness stalled with the stream. It never competed for
    // the same observation. A newcomer on the abandoned path gets a new ID.
    var tracker=CrowdTracker()
    var walker:Int?
    for i in -18...4 where abs(i)>=3 {
        let x=i==3 ? 686:650-12*Double(i)
        let out=tracker.update([torso(230,270,90,120),torso(x,320,80,100)],
                               width:1280,height:720,time:1+Double(i)/27)
        let id=out.first{$0.joints["neck"]?.x==x/1280}!.id
        if i==4 {precondition(id != walker,"Unrelated bystander authorized reassignment")}
        else if let walker {precondition(walker==id)}
        else {walker=id}
    }
}

@main enum Runner {
    static func main() {
        let trace=CommandLine.arguments.contains("--events")
        let hidden=CommandLine.arguments.contains("--hidden")
        let swaps=CommandLine.arguments.contains("--swaps")
        let turning=swaps || hidden || CommandLine.arguments.contains("--turns")
        let rates=hidden ? [14,24,39] : turning ? [16,27,35]:[13,23,47]
        let seeds=swaps ? 871...882 : hidden ? 191...202 : turning ? 101...112:37...48
        if CommandLine.arguments.contains("--check") {
            checkWeakCrowd()
            checkRepeatedProposals()
            checkSharedGap()
        }
        print("mode,count,clips,damaged,visible,hidden,wrong,transfers,fragments,missed,primaryVisible,priorityWrong,reappear,wrongReturn,switches,finalActors,finalWrong,finalPriority,longestTransferMS,maxSubjectDistanceMM")
        var total=Score(),bySize=[Int:Score]()
        for mode in Course.allCases {
            var group=Score()
            for n in 3...5 {
                var score=Score()
                for hz in rates {
                    for seed in seeds {
                        var trial=Trial(count:n,seed:seed,hz:hz,course:mode,turning:turning,hiddenFaces:hidden,swaps:swaps)
                        trial.run(&score,trace:trace)
                    }
                }
                score.row(mode.rawValue,n)
                group.add(score)
                bySize[n,default:Score()].add(score)
            }
            group.row(mode.rawValue,0)
            total.add(group)
        }
        for n in 3...5 {bySize[n]!.row("total",n)}
        total.row("total",0)
    }
}

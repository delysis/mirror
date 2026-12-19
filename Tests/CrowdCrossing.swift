import Foundation
import simd

// Project 3D upper bodies in meters onto a 1280 × 720 pinhole image. Only
// the unlabelled landmark maps go into the real association routine. We
// alternate input order and identify each returned map after the call by
// exact source coordinates. No identity tags are passed to the tracker.
private typealias V=SIMD3<Double>
private typealias J=[String:Landmark]
private struct RNG {
    var s:UInt64
    mutating func unit()->Double {
        s=s &* 6364136223846793005 &+ 1442695040888963407
        return Double(s>>11)/Double(UInt64(1)<<53)
    }
    mutating func jitter()->Double { (unit()+unit()+unit()+unit()-2)*1.732 }
}

private enum Course:String {
    case steady, clean, noise, look, disappear, sliver, partial, fast, turnback, seated, same, angle, crowd, crop
    case ninety, founder, extended, dual, behind, abrupt, profile, random, grain, low, slow, distractor
    static let basic:[Course]=[.steady,.clean,.noise,.look,.disappear,.sliver,.partial,.fast,
                               .turnback,.seated,.same,.angle,.crowd,.crop]
    static let harder:[Course]=[.ninety,.founder,.extended,.dual,.behind,.abrupt,.profile,
                                .random,.grain,.low,.slow,.crowd,.crop]
}

private struct Scene {
    let course:Course
    let hard:Bool
    let hz:Int
    let seed:Int
    var rng:RNG
    init(_ course:Course,_ hz:Int,_ seed:Int,hard:Bool) {
        self.hard=hard
        self.course=course
        self.hz=hz
        self.seed=seed
        self.rng=RNG(s:UInt64(seed*719+hz*149+1))
    }
    mutating func candidates(_ frame:Int)->[(Int,J)] {
        let t=Double(frame)/Double(hz)
        let phi=Double(seed)*1.913
        let phase=0.03*sin(phi)
        let u=t-1.8+phase
        let v=hard ? (course == .slow ? 0.40:1.16):(course == .fast ? 1.52:0.98)
        let speed=v*(1+0.07*sin(phi))
        let side=seed%2==0 ? 1.0 : -1.0
        let f=812+60*cos(phi)
        let theta=(course == .angle || course == .low) ? 0.14*side : 0
        var obs=[(Int,J)]()
        let n=course == .crowd ? 3:2
        for i in 0..<n {
            let s=i==0 ? side : -side
            let isA=i==0
            if !isA && frame<3 {continue}
            let anchor=i==2
            // Distinct people appear successively at separate positions.
            // Each spot remains empty for more than the 0.5s ID lifetime.
            let newcomer=Int(t/0.41)
            let crossed=s*min(1.2,max(-1.2,speed*u))
            let x:Double
            switch course {
            case .steady,.random: x=s*(0.68+0.09*sin(4*t))
            case .turnback,.abrupt: x=s*(0.13+min(0.95,hypot(u*speed,0.15)-0.15))
            case .seated,.profile: x=isA ? 0.12:crossed
            case .distractor: x=isA ? side*0.8 : -side*(0.14+0.68*Double(newcomer%3))
            default:x=anchor ? -0.47:crossed
            }
            let baseHeight=course == .crop ? 0.4 : (hard ? 0.10:0.16)
            let y=baseHeight + (isA ? 0 : ((course == .same || course == .behind) ? 0.03:0.018)*cos(phi)) + 0.017*sin(9*t+s)
            let depth:Double
            if anchor {depth=4.0}
            else {
                let swing=[Course.angle,.low,.steady,.random].contains(course) ? 0.43:0.09
                depth=(isA ? 2.35:2.94)+swing*sin(t*3+phi)
            }
            let center=V(x,-y,depth)
            var yaw=0.15*sin(2*t+s+phi)
            if course == .look {yaw+=s*1.08*exp(-u*u*10)}
            if course == .same {yaw=s*0.5}
            if course == .ninety {yaw+=s*1.4*exp(-u*u*10)}
            if course == .behind {yaw=s*0.42}
            if course == .profile && isA {yaw=1.14+0.13*cos(t)}
            if course == .random || course == .abrupt {yaw+=sin(4*t+s)*0.9}
            let a=isA ? 0.38 : ((course == .same || course == .behind) ? 0.475 : 0.43)
            let h=isA ? 0.49 : 0.545
            // Draw noise in the same joint order even when the point is later hidden.
            let walk=sin(t*6+phi+s)
            let sigma:Double
            switch course {
            case .clean: sigma=0
            case .grain: sigma=8
            case .slow: sigma=5.5
            case .noise,.fast,.steady: sigma=5
            default: sigma=hard ? 3.5:2.4
            }
            var j=J()
            func joint(_ label:String,_ x:Double,_ y:Double,_ z:Double) {
                let p=center+V(cos(yaw)*x+sin(yaw)*z,y,-sin(yaw)*x+cos(yaw)*z)
                let q=V(p.x,p.y*cos(theta)-p.z*sin(theta),p.y*sin(theta)+p.z*cos(theta))
                let px=640+f*q.x/q.z+sigma*rng.jitter()
                let py=360+f*q.y/q.z+sigma*rng.jitter()
                if px<0 || px>1280 || py<0 || py>720 {return}
                if (course == .crop || course == .grain) && y>0.33 {return}
                j[label]=Landmark(x:px/1280,y:py/720,confidence:0.92)
            }
            joint("neck",0,0,0)
            joint("root",0,h,0)
            joint("nose",0,-0.15,-0.092)
            for (b,prefix) in [(-1.0,"right_"),(1.0,"left_")] {
                joint(prefix+"shoulder",b*a/2,0,0)
                joint(prefix+"hip",b*a*0.32,h,0)
                joint(prefix+"elbow",b*a*0.57,h*0.48,b*walk*0.06)
                joint(prefix+"wrist",b*a*0.61,h*0.90,b*walk*0.11)
                joint(prefix+"knee",b*a*0.31,h+0.4,-b*walk*0.08)
                joint(prefix+"ankle",b*a*0.32,h+0.8,-b*walk*0.15)
                joint(prefix+"eye",b*0.035,-0.175,-0.078)
            }
            if course == .disappear && !isA && abs(u)<0.067 {continue}
            if course == .sliver && isA && abs(u)<0.067 {continue}
            if course == .extended && !isA && abs(u)<0.159 {continue}
            if course == .behind && isA && abs(u)<0.075 {continue}
            if course == .dual && abs(u)<0.078 {continue}
            if (course == .partial && !isA || course == .founder && isA) && abs(u)<0.25 {
                j.removeValue(forKey:s*u>0 ? "right_shoulder":"left_shoulder")
                j.removeValue(forKey:"neck")
            }
            if course == .crowd && i==1 && abs(u)<(hard ? 0.149:0.11) {continue}
            if course == .ninety || course == .low {
                if abs(u)<0.33 {j.removeValue(forKey:"neck")}
                if abs(u)<0.3 {j.removeValue(forKey:"right_shoulder")}
            }
            if course == .profile && isA { j.removeValue(forKey:"left_shoulder") }
            if course == .random || course == .abrupt {
                if rng.unit()<0.3 {j.removeValue(forKey:"neck")}
                if rng.unit()<0.5 {j.removeValue(forKey:rng.unit()<0.5 ? "left_shoulder":"right_shoulder")}
                if rng.unit()<0.5 {j.removeValue(forKey:"root")}
            }
            obs.append((course == .distractor && !isA ? newcomer+1:i,j))
        }
        if frame%2==0 {obs.reverse()}
        return obs
    }

    mutating func run(_ score:inout Score) {
        var tracker=CrowdTracker()
        var initial=[Int:Int](),owners=[Int:Int](),last=[Int:(frame:Int,id:Int?)]()
        var badRun=[Int:Int]()
        score.clips+=1
        for frame in 0..<(hz*4) {
            let obs=candidates(frame)
            let poses=tracker.update(obs.map{$0.1},width:1280,height:720,time:Double(frame)/Double(hz))
            precondition(Set(poses.map(\.id)).count==poses.count)
            var returned=[Int:Int]()
            var primary:Int?
            for p in poses {
                let nose=p.joints["nose"]!
                let actor=obs.first { item in
                    let input=item.1["nose"]!
                    return input.x==nose.x && input.y==nose.y
                }!.0
                precondition(returned[actor]==nil)
                if primary==nil {primary=actor}
                returned[actor]=p.id
                if initial[actor]==nil {initial[actor]=p.id}
                if owners[p.id]==nil {owners[p.id]=actor}
            }
            for (actor,_) in obs {
                score.visible+=1
                if actor==0 {
                    score.primaryVisible+=1
                    if primary != 0 {score.priorityWrong+=1}
                }
                let id=returned[actor]
                if let previous=last[actor],frame>previous.frame+1 {
                    badRun[actor]=0
                    score.returns+=1
                    if id==nil || id != previous.id {score.returnWrong+=1}
                }
                last[actor]=(frame,id)
                guard let id else {
                    score.missed+=1
                    badRun[actor]=0
                    continue
                }
                let transfer=owners[id] != actor
                if transfer {score.transferred+=1}
                else if initial[actor] != id {score.fragmented+=1}
                let count=transfer ? (badRun[actor] ?? 0)+1:0
                badRun[actor]=count
                score.maxTransferMS=max(score.maxTransferMS,count*1000/hz)
            }
        }
    }
}

// Each visible measurement counts once. A transfer uses somebody else's ID,
// whereas a fragment creates a new ID for the same body. Priority counts only
// times the original primary has a detection. Report absence separately.
private struct Score {
    var clips=0,visible=0,missed=0,transferred=0,fragmented=0
    var primaryVisible=0,priorityWrong=0,returns=0,returnWrong=0,maxTransferMS=0
    func report(_ suite:String,_ course:String) {
        let fields=[clips,visible,transferred+fragmented,missed,transferred,fragmented,
                    primaryVisible,priorityWrong,returns,returnWrong,maxTransferMS]
        print(([suite,course]+fields.map(String.init)).joined(separator:","))
    }
    mutating func add(_ s:Score) {
        clips+=s.clips
        visible+=s.visible
        transferred+=s.transferred
        missed+=s.missed
        fragmented+=s.fragmented
        primaryVisible+=s.primaryVisible
        priorityWrong+=s.priorityWrong
        returns+=s.returns
        returnWrong+=s.returnWrong
        maxTransferMS=max(maxTransferMS,s.maxTransferMS)
    }
}

@main enum CrowdCrossing {
    static func main() {
        print("suite,course,clips,visible,wrong,missed,transfer,fragment,primaryVisible,priorityWrong,returns,returnWrong,longestTransferMS")
        let extended=ProcessInfo.processInfo.environment["MIRROR_CROWD_EXTENDED"]=="1"
        var total=Score()
        for (name,courses) in [("basic",Course.basic),("hard",Course.harder),("separated",[.distractor])] {
            var group=Score()
            let hard=name != "basic"
            let rates=extended ? (hard ? [11,18,25,50]:[11,15,23,40]):(hard ? [10,17,28,48]:[12,20,30,60])
            let seeds=extended ? (hard ? 117...148:72...103):(hard ? 19...34:1...16)
            for c in courses {
                var score=Score()
                for rate in rates {
                    for seed in seeds {
                        var scene=Scene(c,rate,seed,hard:hard)
                        scene.run(&score)
                    }
                }
                score.report(name,c.rawValue)
                group.add(score)
            }
            group.report(name,"total")
            total.add(group)
        }
        total.report("all","total")
    }
}

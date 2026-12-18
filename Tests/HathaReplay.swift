import Foundation
import simd

extension HathaChecks {
    struct Trial {
        enum Path:String,CaseIterable {case mid,far,near,moving,occlusion,walk}
        let path:Path
        var build:Build = .standard
        var outfit:Outfit = .baseline
        var separation:Float=90
        var yaw:Float=0
        var pitch:V2 = .zero
        var focal=V2(repeating:Float(910))
        var phoneFPS:Float=20
        var macFPS:Float=20
        var noise:Float=0
        var selfOcclusion=false
        var calibrated=true
        var seed:UInt64=1
        var name:String=""
        enum Scan:String {case reference, field}
        var scan:Scan = .reference
        var reframing=false
        var lensBias:Float=0
        var phoneLead:Float=0.008
        var label:String {name.isEmpty ? path.rawValue:name}
        func lenses(_ frame:Float)->(Lens,Lens) {
            let ramp=min(1,frame/24),phase=frame*0.021
            var ranges=V2(repeating:Float(2600))
            switch path {
            case .near:ranges-=V2(1270,380)*ramp
            case .far:ranges+=V2(repeating:1550*ramp)
            case .moving:ranges+=V2(1350*sin(phase),810*sin(phase*0.67))
            default:break
            }
            func lens(_ i:Int)->Lens {
                let angle=(yaw+(i==0 ? 0:separation))*rad
                let tilt=pitch[i]*rad
                // Aim through the same height on the neutral subject.
                let down = -2600*tan(tilt)
                var camera=Lens(yaw:angle,range:ranges[i],pitch:tilt,
                                offset:P(0,down,0),outfit:outfit,build:build)
                camera.focal=focal[i]
                if reframing {
                    // Simulate a crop that zooms and translates over time.
                    // The subject and optical center of the lens stay fixed.
                    let zoom=0.32*ramp*(0.5-0.5*cos(phase*(i==0 ? 1:0.73)))
                    camera.focal*=1+zoom
                    camera.principal+=zoom*V2(410*sin(phase),203*cos(phase))
                }
                return camera
            }
            return (lens(0),lens(1))
        }

        func model(_ pose:Pose,_ frame:Float)->[P] {
            let body=mannequin(pose,build:build)
            guard path == .walk else {return body}
            // Relative translation at a fixed camera pair. Keep the room's
            // floor plane fixed. This is a moving platform, not a gait model.
            let travel=P(350*sin(frame*0.013),0,840*sin(frame*0.017))
            return body.map{$0+travel}
        }

        func observation(_ lens:Lens,_ body:[P],_ t:Double,_ pitch:Float,_ gap:Bool,
                         noiseState:inout UInt64)->PoseFrame {
            let raw=lens.frame(body,t,pitch,gap)
            let hidden=selfOcclusion ? HathaVisibility.hidden(lens,body):Set<String>()
            var points=raw.joints
            func jitter()->Double {
                noiseState=noiseState &* 6364136223846793005 &+ 1442695040888963407
                return Double(noise)*((Double(noiseState>>40)/16777216)*2-1)
            }
            // Draw for every joint in stable order, even across occlusion.
            for key in names {
                let dx=jitter()/1280,dy=jitter()/720
                if hidden.contains(key) {points[key]=nil;continue}
                guard let p=points[key] else {continue}
                let x=p.x+dx,y=p.y+dy
                points[key]=(0...1).contains(x) && (0...1).contains(y) ?
                    Landmark(x:x,y:y,confidence:p.confidence):nil
            }
            // The harder scan cannot fall back on a perfect head pose and
            // exact face rectangle computed by the test environment.
            let eyes=scan == .reference && points["right_eye"] != nil && points["left_eye"] != nil
            var result=PoseFrame(pixelBuffer:raw.pixelBuffer,time:t,personCount:1,joints:points,
                                 mask:raw.mask,face:eyes ? raw.face:nil,head:eyes ? raw.head:nil)
            if calibrated {
                result.optics=CameraOptics(focal:V2(repeating:lens.focal*(1+lensBias)),center:lens.principal,size:V2(1280,720))
            }
            return result
        }
    }

    static func enroll(_ trial:Trial,neutral:[P],mac:Session,phone:Session)->Double {
        let (a,b)=trial.lenses(0)
        // Calibrate on the actual dressed subject. A wide lens can require
        // a closer neutral scan. All transitions after that are scored.
        func reference(_ lens:Lens)->PoseFrame {
            let distance=clipped(lens.range,2.4*lens.focal,3.6*lens.focal)
            var view=Lens(yaw:lens.yaw,range:distance,pitch:lens.pitch,
                          offset:P(0,-distance*tan(lens.pitch),0),outfit:trial.outfit,build:trial.build)
            view.focal=lens.focal
            return view.frame(neutral,0,0,false)
        }
        let start:Double
        if trial.scan == .field {
            // No clean bootstrap. Both cameras remain where the trial
            // puts them. Feed noisy occluded observations at native cadence.
            start=4
            var tick=1,scanNoise=trial.seed ^ 0x91a7
            for i in 1...Int(start*Double(trial.macFPS)) {
                let now=Double(i)/Double(trial.macFPS)
                while Double(tick)/Double(trial.phoneFPS)-0.008<=now {
                    let t=Double(tick)/Double(trial.phoneFPS)-0.008
                    phone.accept(trial.observation(b,neutral,t,0,false,noiseState:&scanNoise))
                    tick+=1
                }
                mac.accept(trial.observation(a,neutral,now,0,false,noiseState:&scanNoise))
                if i==Int(trial.macFPS) {mac.calibrate()}
            }
        } else {
            start=3.25
            let front=reference(a),side=reference(b)
            for n in 0..<65 {
                let time=Double(n+1)/20
                func neutral(_ f:PoseFrame,_ delay:Double)->PoseFrame {
                    PoseFrame(pixelBuffer:f.pixelBuffer,time:time-delay,personCount:1,
                              joints:f.joints,mask:f.mask,face:f.face,head:f.head)
                }
                phone.accept(neutral(side,0.008))
                mac.accept(neutral(front,0))
                if n==15 {mac.calibrate()}
            }
        }
        return start
    }

    // Boot a real paired session and do a neutral scan. Exercise the solver
    // on one continuous trajectory, with no resets between the 39 holds.
    static func replay(_ trial:Trial,record:Bool,limbAudit:LimbAudit?=nil,holding:Holding?=nil)->Metrics {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live);phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.guides=true
        let poses=sequence(holding:holding)
        let start=enroll(trial,neutral:trial.model(poses[0],0),mac:mac,phone:phone)
        var metrics=Metrics(),noiseState=trial.seed,evidence=Evidence()
        metrics.fit=mac.calibrated
        metrics.linked=mac.guideReading?.linked==true
        metrics.reference=mac.stanceReading.relative
        guard metrics.fit else {
            metrics.scanFailure=mac.scanStatus?.quality.rawValue ?? "no-fit"
            print("Rejected neutral scan",trial.label,metrics.scanFailure)
            return metrics
        }
        func at(_ frame:Float)->Pose {
            let i=max(0,min(poses.count-1,Int(ceil(frame/32))-1))
            return poses[max(0,i-1)].blend(poses[i],clipped((frame-Float(i*32))/23,0,1))
        }
        // The phone and Mac expose at different instants. Score against
        // the physical scene at the *newest* exposure, including stale-view
        // lag. Never stamp two different timestamps on the same model.
        var sideTick=1
        let duration=Float(poses.count)*1.6
        let ticks=1...Int((duration*trial.macFPS).rounded())
        let audit=limbAudit ?? (record ? LimbAudit(window:ticks):nil)
        for n in ticks {
            let elapsed=Float(n)/trial.macFPS
            let frame=elapsed*20
            let pose=at(frame),body=trial.model(pose,frame)
            let (left,right)=trial.lenses(frame)
            func gap(_ f:Float)->Bool {
                let index=max(0,Int(ceil(f/32))-1)
                return trial.path == .occlusion && index%3==1 && (10...27).contains(Int(f)-index*32)
            }
            while Float(sideTick)/trial.phoneFPS-trial.phoneLead<=elapsed {
                let u=Float(sideTick)/trial.phoneFPS-trial.phoneLead
                let g=u*20,prior=at(g)
                let lenses=trial.lenses(g),sideBody=trial.model(prior,g)
                let side=trial.observation(lenses.1,sideBody,start+Double(u),
                                           prior.hinge,gap(g),noiseState:&noiseState)
                evidence.observe(side,lens:1)
                phone.accept(side)
                // The pair can change twice before the next display tick.
                // Include both states at a tie, in actual submission order.
                if let audit,audit.window.contains(n),n>audit.window.lowerBound || u==elapsed {
                    audit.observe(n,afterPhone:true,now:side.time,truth:sideBody,lenses:lenses,
                                 mac:mac.exposure,phone:phone.exposure(using:mac))
                }
                sideTick+=1
            }
            let now=start+Double(elapsed)
            let front=trial.observation(left,body,now,pose.hinge,gap(frame),noiseState:&noiseState)
            evidence.observe(front,lens:0)
            mac.accept(front)
            let main=mac.exposure,side=phone.exposure(using:mac)
            metrics.measure(body,pose,Double(elapsed),left,main,right,side,
                            evidence:evidence,now:now,record:record)
            if let audit,audit.window.contains(n) {
                audit.observe(n,afterPhone:false,now:now,truth:body,lenses:(left,right),mac:main,phone:side)
            }
        }
        audit?.checkCoverage(trial,sideTick:sideTick)
        if record {audit?.report(trial)}
        return metrics
    }

    static var controls:[Trial] {
        Trial.Path.allCases.map{Trial(path:$0,separation:$0 == .moving || $0 == .far ? -90:90)}
    }

    static func run(_ folder:URL) throws {
        checkBuilds()
        for arm in Holding.allCases {checkBuilds(holding:arm)}
        Wrist.checkOpposedHold()
        HathaGeometry.check()
        ViewAudit.check()
        LimbAudit.check()
        HathaVisibility.check()
        HathaDevices.check()
        let trials=controls
        var rows=[Metrics.header]
        for test in trials {
            let result=replay(test,record:true)
            let row=result.row(test.label)
            rows.append(row)
            print("Hatha",row)
            try result.csv.write(to:folder.appendingPathComponent("hatha-"+test.label+".csv"),atomically:true,encoding:.utf8)
            result.validate(test.path)
        }
        try (rows.joined(separator:"\n")+"\n").write(to:folder.appendingPathComponent("hatha.csv"),atomically:true,encoding:.utf8)
    }
}

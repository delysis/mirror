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
        enum LegProbe:CaseIterable {
            case lift,tuck,shortStep,partialStep
            var step:Float? {
                switch self {
                case .shortStep:return 325
                case .partialStep:return 680
                default:return nil
                }
            }
        }
        var legProbe:LegProbe?
        var riseFromLunge=false
        var slideLeftHand=false
        enum Salute {case ordinary,drift,sleeve,axial}
        var salute:Salute?
        enum WristSwap {case mac,phone}
        var wristSwap:WristSwap?
        var reachTowardMac=false
        var holdAfter:Float?
        var label:String {name.isEmpty ? path.rawValue:name}
        // Sample two independent clocks. Sleeve and axial reaches draw
        // independent landmark noise so that jitter which reorders two
        // exposures cannot switch their noise streams.
        func phoneTime(_ tick:Int)->Float {
            let n=Float(tick),t=n/phoneFPS-phoneLead
            if salute == .axial {return t+0.00163*sin(n*0.419+Float(seed%43))}
            guard salute == .sleeve else {return t}
            let b=Float(seed%97)
            return t+0.0018*sin(0.514*n+b)+0.00085*sin(0.037*n-b)
        }

        func lenses(_ frame:Float)->(Lens,Lens) {
            let ramp=min(1,frame/24),phase=frame*0.021
            var ranges=V2(repeating:Float(2600))
            switch path {
            case .near:ranges-=V2(1270,380)*ramp
            case .far:ranges+=V2(repeating:1550*ramp)
            case .moving where salute == .sleeve:ranges+=V2(235*sin(phase),271*sin(phase*0.67))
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

        // A four-second high reach. The arms move at different times,
        // with a 40 ms delay in the change of elbow flexion.
        private func sleeveRaise(_ t:Float)->[P] {
            var body=mannequin(Pose("Arc",874,0,0,7),build:build)
            let f=Float(seed%103)/103
            func smooth(_ v:Float,_ a:Float,_ b:Float)->Float {
                let x=clipped((v-a)/(b-a),0,1)
                return x*x*(3-2*x)
            }
            for i in 0...1 {
                let s:Float=i==0 ? -1:1
                let top=1.43+s*(0.04+0.09*f)+0.21*f
                let reach = -8+8*(f-0.5)+3*s
                let upper=(279+4*s+5*f)*build.proportions.arm
                let lower=(235+7*f-3*s)*build.proportions.arm
                func lift(_ u:Float)->Float {smooth(u,0.05,top)-smooth(u,top+0.61,3.91)}
                func axis(_ a:Float,_ b:Float)->P {
                    let z=a*rad,w=b*rad
                    return P(s*sin(w),-cos(z)*cos(w),-sin(z)*cos(w))
                }
                let swing=lift(t),prior=lift(t-0.04)
                let a=173+(reach-173)*swing
                body[i+2]=body[i]+axis(a,7-swing)*upper
                body[i+4]=body[i+2]+axis(a-(13-6*prior),(7-prior)*0.9)*lower
                precondition(abs(simd_distance(body[i],body[i+2])-upper)<0.01 &&
                             abs(simd_distance(body[i+2],body[i+4])-lower)<0.01)
            }
            return body
        }

        // Three reaches along the phone axis with shorter and shorter
        // turnarounds. The image of the hand barely moves in that view.
        private static func reachCycle(_ t:Float)->(Int,Float) {
            let k=max(0,min(2,Int(floor((t-1.3)/2.2))))
            return (k,t-(2.15+Float(k)*2.2))
        }

        private func axialReach(_ t:Float)->[P] {
            var body=mannequin(Pose("Standing",874,0,0,6),build:build)
            let i=separation>0 ? 0:1
            let y=(reachTowardMac ? yaw:yaw+separation)*rad
            let pitchAngle=(reachTowardMac ? pitch.x:pitch.y)*rad
            let along=P(-sin(y)*cos(pitchAngle),-sin(pitchAngle),-cos(y)*cos(pitchAngle))
            let down=P(-sin(y)*sin(pitchAngle),cos(pitchAngle),-cos(y)*sin(pitchAngle))
            func smooth(_ x:Float)->Float {
                let u=clipped(x,0,1)
                return u*u*(3-2*u)
            }
            let (k,local)=Self.reachCycle(t)
            let hold:Float=[0.18,0.026,0.002][k]
            let duration:Float=[0.59,0.43,0.33][k]
            let extensionProgress=1-smooth((abs(local)-hold)/duration)
            let rise=smooth((t-0.27)/0.89)
            let theta=(1-rise)*(Float.pi/2+pitchAngle)
            let u=along*cos(theta)+down*sin(theta)
            let v=down*cos(theta)-along*sin(theta)
            let total=(508+Float(seed%37))*build.proportions.arm
            let a=total*(0.533+0.001*Float(seed%19)),b=total-a
            let flex=(6+(113-112*extensionProgress)*rise)*rad
            let d=sqrt(a*a+b*b+2*a*b*cos(flex))
            let axial=(a*a+d*d-b*b)/(2*d)
            let h=sqrt(max(0,a*a-axial*axial))
            body[i+2]=body[i]+(axial*u+h*v)
            body[i+4]=body[i]+d*u
            precondition(abs(simd_distance(body[i],body[i+2])-a)<0.002)
            precondition(abs(simd_distance(body[i+2],body[i+4])-b)<0.002)
            if t>=1.3 { precondition(simd_length(simd_cross(body[i+4]-body[i],along))<0.003) }
            return body
        }

        func model(_ pose:Pose,_ frame:Float)->[P] {
            if salute == .axial {return axialReach(frame/20)}
            if salute == .sleeve {return sleeveRaise(frame/20)}
            var body=mannequin(pose,build:build)
            if slideLeftHand {
                // Move one support point at its original height. Solve
                // the two links before rendering either camera's mask
                // or landmarks, independently at each exposure time.
                let tick=frame*macFPS/20
                let t=clipped(min((tick-717)/46,(870-tick)/47),0,1)
                if t>0 {
                    let fade=t*t*(3-2*t),arm=build.proportions.arm
                    let shoulder=body[1],wrist=body[5]
                    let spread:Float=106,reach:Float=512*arm
                    let y=wrist.y-shoulder.y
                    let depth=sqrt(max(0,reach*reach-y*y-spread*spread))
                    let target=wrist+(P(spread,y,depth)-(wrist-shoulder))*fade
                    let (joint,contact)=limb(shoulder,target,280*arm,236*arm,-1)
                    let outward=simd_quatf(angle:52*rad*fade,axis:simd_normalize(contact-shoulder))
                    body[3]=shoulder+outward.act(joint-shoulder)
                    body[5]=contact
                    precondition(simd_distance(contact,target)<0.01 && abs(contact.y-wrist.y)<0.01)
                    precondition(abs(simd_distance(shoulder,body[3])-280*arm)<0.01)
                    precondition(abs(simd_distance(body[3],contact)-236*arm)<0.01)
                }
            }
            if let legProbe,legProbe.step==nil {
                // Rotate only the left shin around its knee. Use exposure
                // time so the held phone view does not anticipate the Mac.
                let tick=frame*macFPS/20
                let t=clipped(min((tick-1296)/32,(1376-tick)/29),0,1)
                if t>0 {
                    let angle:Float=legProbe == .lift ? 45:35
                    let bend=simd_quatf(angle:angle*rad*t*t*(3-2*t),axis:P(1,0,0))
                    body[11]=body[9]+bend.act(body[11]-body[9])
                    precondition(body[11].y <= -35 &&
                                 abs(simd_distance(body[9],body[11])-377*build.proportions.leg)<0.01)
                }
            }
            if salute != nil {
                // Continuous independent arm motion sampled at each camera exposure.
                // Free salutes become a high reach and a delayed short reach,
                // alternating by side. Preserve the hand contacts during floor work.
                let seconds=frame/20
                for i in 0...1 {
                    let sign:Float=i==0 ? -1:1
                    let g=build.proportions.arm
                    let start=body[i],wrist=body[i+4]
                    let initial=body[i+2]
                    let phase=seconds*1.2+sign*1.35
                    let drive=(1+sin(phase))*0.5
                    let x=clipped((pose.elevation[i]-8)/125,0,1)
                    let weight=x*x*(3-2*x)*(1-pose.reach.x)
                    var e=initial,w=wrist
                    if weight>0 {
                        let a=(pose.elevation[i]-weight*(12+71*drive))*rad
                        let l=g*(502-weight*(65+135*drive))
                        let spread=g*sign*(63+80*weight*(1-drive))
                        let lateral=simd_quatf(angle:pose.sideBend*rad,axis:P(0,0,1))
                        let target=start+lateral.act(P(spread,l*cos(a),-l*sin(a)))
                        (e,w)=limb(start,target,280*g,236*g,-1)
                        precondition(simd_distance(w,target)<0.01)
                    }
                    let swivel=(sign*(weight*(15+45*drive)+pose.reach.x*(24+18*sin(phase))))*rad
                    let joint=start+simd_quatf(angle:swivel,axis:simd_normalize(w-start)).act(e-start)
                    body[i+2]=joint
                    body[i+4]=w
                    precondition(abs(simd_distance(joint,w)-236*g)<0.01 &&
                                 abs(simd_distance(joint,start)-280*g)<0.01)
                    if pose.reach.x==1 {precondition(w==wrist)}
                    precondition(joint.y<0 && w.y<0)
                }
            }
            guard path == .walk else {return body}
            // Relative translation at a fixed camera pair. Keep the room's
            // floor plane fixed. This is a moving platform, not a gait model.
            let travel=P(350*sin(frame*0.013),0,840*sin(frame*0.017))
            return body.map{$0+travel}
        }

        func observation(_ lens:Lens,_ body:[P],_ t:Double,_ pitch:Float,_ gap:Bool,
                         noiseState:inout UInt64)->PoseFrame {
            let raw=lens.frame(body,t,pitch,gap)
            var hidden=selfOcclusion ? HathaVisibility.hidden(lens,body):Set<String>()
            if riseFromLunge,(1229.5..<1270.5).contains((t-4)*Double(macFPS)) {
                hidden.formUnion(["right_hip","left_hip"])
            }
            if legProbe == .tuck {
                // This field scan ends at 4 s. Simulate a detector losing
                // both legs, then inferring one hip and ankle in the Mac.
                // Keep the ordinary crop, noise and original silhouette.
                let tick=(t-4)*Double(macFPS)
                if (1260..<1354.5).contains(tick) {
                    hidden.formUnion(["left_knee","right_knee","left_ankle","right_ankle"])
                    if tick>=1327.5,abs(lens.yaw)<Float.pi/4 {
                        hidden.subtract(["left_hip","left_ankle"])
                    }
                }
            }
            if legProbe?.step != nil {
                // A short step back leaves the knee flexed. Keep ordinary
                // self-occlusion when the frontal detector recovers.
                let tick=(t-4)*Double(macFPS)
                if (1220..<1296.5).contains(tick) {
                    let mac=abs(lens.yaw)<Float.pi/4
                    if mac {hidden.insert("right_hip")}
                    let onset:Double=legProbe == .shortStep ? 1275:1269
                    if !mac || tick<onset-0.5 {hidden.formUnion(["right_knee","right_ankle"])}
                }
            }
            var points=raw.joints
            func jitter()->Double {
                noiseState=noiseState &* 6364136223846793005 &+ 1442695040888963407
                return Double(noise)*((Double(noiseState>>40)/16777216)*2-1)
            }
            // During a paired arm dropout swap just one detector's wrist
            // labels. Keep the pose and all other joint positions fixed.
            let axialLoss:Bool
            if wristSwap != nil,t>=5.3 {
                let (k,d)=Self.reachCycle(Float(t-4))
                let duration:Float=[0.23,0.64,1.16][k]
                axialLoss=(-0.68*duration..<0.32*duration).contains(d)
            } else {axialLoss=false}
            // Draw for every joint in stable order, even across occlusion.
            for key in names {
                var dx=jitter()/1280,dy=jitter()/720
                // Shift each phone arm coherently after enrollment. Hide and
                // crop using the same geometry and jitter draws as the control.
                if salute == .drift,t>4,abs(lens.yaw)>Float.pi/4,
                   key.hasSuffix("_wrist") || key.hasSuffix("_elbow") || key.hasSuffix("_shoulder") {
                    let phase=(t-4)*3.1+(key.hasPrefix("right") ? 0.3:2.7)
                    let amplitude=(1-cos((t-4)*1.8))*0.5
                    dx+=amplitude*17*sin(phase)/1280
                    dy+=amplitude*21*cos(phase)/720
                }
                if reachTowardMac,t>5.3 {
                    let arm=separation>0 ? "right_":"left_"
                    if key==arm+"elbow" || key==arm+"wrist" {hidden.remove(key)}
                }
                if axialLoss {
                    let profile=abs(lens.yaw)>Float.pi/4
                    let arm=separation>0 ? "right_elbow":"left_elbow"
                    if key.hasSuffix("_wrist") {hidden.remove(key)}
                    if key==arm {
                        if profile {hidden.remove(key)} else {hidden.insert(key)}
                    }
                    if profile,key.hasSuffix("_shoulder") {hidden.insert(key)}
                } else if salute == .axial,wristSwap==nil,t>5.3 {
                    let arm=separation>0 ? "right_":"left_"
                    if key==arm+"wrist" || key==arm+"elbow" {
                        // In-frame arm detections survive except for the
                        // frontal elbow during extension. The shoulders
                        // remain subject to ordinary geometric occlusion.
                        hidden.remove(key)
                        if abs(lens.yaw)<Float.pi/4 {
                            let (_,phase)=Self.reachCycle(Float(t-4))
                            if key==arm+"elbow",(-0.56..<0.61).contains(phase) {
                                points[key]=nil
                                continue
                            }
                            if key==arm+"wrist",abs(phase)<0.42 {
                                dx+=(separation>0 ? -1.0:1.0)/1280
                            }
                        }
                    }
                }
                if salute == .sleeve,t>4 {
                    // The phone loses the elbow while both wrist
                    // observations drift smoothly with a larger profile bias.
                    let u=t-4,profile=abs(lens.yaw)>Float.pi/4
                    if profile,key.hasSuffix("_elbow"),(0.99..<3.13).contains(u) {
                        points[key]=nil
                        continue
                    }
                    if key.hasSuffix("_wrist") {
                        let gain=min(1,max(0,min((u-0.68)*3,(3.41-u)*3)))
                        let phase=Double(seed%89)*0.07
                        let arm:Double=key.hasPrefix("left") ? -1:1
                        let drift=sin(4*u+phase+arm)
                        let scale=profile ? -arm*(23+6*drift) : -3.7*cos(3.2*u+phase)
                        dy+=gain*scale/720
                        dx+=gain*drift*(profile ? 5.2:1.67)/1280
                    }
                }
                if hidden.contains(key) {points[key]=nil;continue}
                guard let p=points[key] else {continue}
                let x=p.x+dx,y=p.y+dy
                points[key]=(0...1).contains(x) && (0...1).contains(y) ?
                    Landmark(x:x,y:y,confidence:p.confidence):nil
            }
            if let wristSwap,axialLoss,(wristSwap == .phone)==(abs(lens.yaw)>Float.pi/4) {
                let right=points["right_wrist"]
                points["right_wrist"]=points["left_wrist"]
                points["left_wrist"]=right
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

    static func enroll(_ trial:Trial,neutral:[P],mac:Session,phone:Session,
                       receive:(Session,PoseFrame)->Void = { $0.accept($1) })->Double {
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
                    receive(phone,trial.observation(b,neutral,t,0,false,noiseState:&scanNoise))
                    tick+=1
                }
                receive(mac,trial.observation(a,neutral,now,0,false,noiseState:&scanNoise))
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
                receive(phone,neutral(side,0.008))
                receive(mac,neutral(front,0))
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
        var poses=sequence(holding:holding)
        if trial.legProbe == .tuck {
            precondition(poses[27].name=="Low cobra" && poses[28].name=="Tabletop")
            poses[27]=poses[28]
        }
        if let step=trial.legProbe?.step {
            precondition(poses[26].name=="Plank" && poses[28].name=="Tabletop")
            poses[26].feet.x=step
            poses[27]=poses[28]
        }
        // Exercise the same per-stream subject association as the camera.
        // Losing one shoulder in a fold used to reset a solo paired fit.
        var detectors=[CrowdTracker(),CrowdTracker()]
        func receive(_ stream:Session,_ raw:PoseFrame) {
            var f=raw
            let poses=detectors[stream === mac ? 0:1].update([f.joints],width:f.width,height:f.height,time:f.time)
            f.subjectID=poses.first?.id
            stream.accept(f)
        }
        let start=enroll(trial,neutral:trial.model(poses[0],0),mac:mac,phone:phone,receive:receive)
        var metrics=Metrics(),noiseState=trial.seed,evidence=Evidence()
        metrics.fit=mac.calibrated
        metrics.linked=mac.guideReading?.linked==true
        metrics.reference=mac.stanceReading.relative
        guard metrics.fit else {
            metrics.scanFailure=mac.scanStatus?.quality.rawValue ?? "no-fit"
            print("Rejected neutral scan",trial.label,metrics.scanFailure)
            return metrics
        }
        if trial.riseFromLunge {
            precondition(start==4 && trial.macFPS==30 && poses[25].name=="Right lunge")
        }
        func at(_ frame:Float)->Pose {
            if trial.salute == .sleeve || trial.salute == .axial {return poses[0]}
            // Same enrollment, grounded feet, noise and camera path. At
            // the end of Right lunge, rise in 850 ms instead of folding.
            if trial.riseFromLunge,frame>=823 {
                let rise=Pose("Crescent lunge",590,450,0,5,feet:poses[25].feet)
                return poses[25].blend(rise,clipped((frame-823)/17,0,1))
            }
            let i=max(0,min(poses.count-1,Int(ceil(frame/32))-1))
            return poses[max(0,i-1)].blend(poses[i],clipped((frame-Float(i*32))/23,0,1))
        }
        // The phone and Mac expose at different instants. Score against
        // the physical scene at the *newest* exposure, including stale-view
        // lag. Never stamp two different timestamps on the same model.
        var sideTick=1
        let independent=trial.salute == .sleeve || trial.salute == .axial
        var sideNoise=trial.seed ^ (trial.salute == .axial ? 0x4f529a928:0x531EB03715BF)
        let duration=trial.salute == .axial ? 8:trial.salute == .sleeve ? 4:Float(poses.count)*1.6
        let ticks=1...Int((duration*trial.macFPS).rounded())
        let audit=limbAudit ?? (record ? LimbAudit(window:ticks):nil)
        // Freeze the mannequin and camera geometry together. The exposure
        // clocks, detector noise and sleeve occlusion keep advancing.
        func sceneFrame(_ seconds:Float)->Float {min(seconds,trial.holdAfter ?? seconds)*20}
        for n in ticks {
            let elapsed=Float(n)/trial.macFPS
            let frame=sceneFrame(elapsed)
            let pose=at(frame),body=trial.model(pose,frame)
            let (left,right)=trial.lenses(frame)
            func gap(_ f:Float)->Bool {
                let index=max(0,Int(ceil(f/32))-1)
                return trial.path == .occlusion && index%3==1 && (10...27).contains(Int(f)-index*32)
            }
            while trial.phoneTime(sideTick)<=elapsed {
                let u=trial.phoneTime(sideTick)
                let g=sceneFrame(u),prior=at(g)
                let lenses=trial.lenses(g),sideBody=trial.model(prior,g)
                if !independent {sideNoise=noiseState}
                let side=trial.observation(lenses.1,sideBody,start+Double(u),
                                           prior.hinge,gap(g),noiseState:&sideNoise)
                if !independent {noiseState=sideNoise}
                evidence.observe(side,lens:1)
                receive(phone,side)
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
            receive(mac,front)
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

    // The same loss of a knee and one ankle view can hide either a
    // nearly extended leg in Cobra or a tucked heel in Tabletop.
    static func checkBentReturn(_ trial:Trial) {
        precondition(trial.scan == .field && trial.macFPS==30)
        for probe in Trial.LegProbe.allCases {
            var t=trial
            t.legProbe=probe
            let result=replay(t,record:false)
            precondition(result.fit && result.linked && result.detached==0)
            if probe == .shortStep {
                result.validateWindow(1275...1296,["right_knee","right_ankle"],under:200,maxVelocityError:4000)
                continue
            }
            if probe == .partialStep {
                // When both shins look short, extending the bent knee
                // kept it wrong long after the first ambiguous sample.
                result.validateWindow(1285...1296,["right_knee","right_ankle"],under:420,maxVelocityError:1200)
                continue
            }
            result.validateWindow(1328...1354,["left_ankle"],under:350,maxVelocityError:3000)
            result.validateWindow(1328...1354,["left_knee"],under:500,maxVelocityError:2600)
        }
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

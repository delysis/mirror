import Foundation
import simd

extension HathaChecks {
    // Observe inputs before the session can synthesize, relabel or hold
    // a joint. An intact rig can still refer to an old displayed image.
    struct Evidence {
        enum Source:Int {case local,partner,hidden}
        private var seen=[Double](repeating:-.infinity,count:24)

        static func current(_ age:Double)->Bool {(-1e-6...0.100001).contains(age)}

        mutating func observe(_ f:PoseFrame,lens:Int) {
            guard f.personCount==1 else {return}
            for j in 0..<12 {
                guard let p=f.joints[names[j]],p.confidence>=0.25,
                      (0...1).contains(p.x),(0...1).contains(p.y) else {continue}
                let index=lens*12+j
                seen[index]=max(seen[index],f.time)
            }
        }

        func source(_ j:Int,lens:Int,now:Double)->Source {
            if Self.current(now-seen[lens*12+j]) {return .local}
            if Self.current(now-seen[(1-lens)*12+j]) {return .partner}
            return .hidden
        }
    }

    // Audit each rendered arm independently. Closest approach in normalized
    // thorax coordinates catches a crossing even with both ends outside.
    // This checks link centerlines against a proxy, not skin triangles.
    struct ViewAudit {
        let age:Double?
        let visible:Bool
        private(set) var contacts=Set<Int>()
        private(set) var crossings=0
        private(set) var insideSockets=0
        private(set) var entries=0

        static func closest(_ a:P,_ b:P)->Float {
            let d=b-a
            let t=clipped(-simd_dot(a,d)/max(1e-10,simd_length_squared(d)),0,1)
            return simd_length(a+d*t)
        }

        init(_ view:Exposure,now:Double) {
            age=view.frame.map{now-$0.time}
            visible=view.rig != nil && !view.idle && view.opacity>0 && age.map(Evidence.current)==true
            guard let rig=view.rig,rig.scale>0 else {return}
            let chest=rig.transforms[0],k=rig.scale
            guard chest.active else {return}
            let band=rig.bands[10]
            let center=chest.camera(P(0,-79-26*band.y,1174),k)
            let inverse=chest.orientation(k).inverse
            let axial=hypot(simd_length(chest.dz)/k,chest.depth.z)
            let radii=P(164*band.x,137*band.y,238*axial)
            precondition(radii.min()>1)
            for i in 0...1 {
                let elbow=P(i==0 ? -212:212,-69,1040)
                for (id,a,b,j) in [(10+i,Rig.glenohumeral[i],elbow,i),(12+i,elbow,EndAtlas.wrist[i],2+i)] {
                    let bone=rig.transforms[id]
                    guard bone.active else {continue}
                    func local(_ p:P)->P {inverse.act(bone.camera(p,k)-center)/k/radii}
                    let start=local(a)
                    let distance=Self.closest(start,local(b))
                    guard distance<0.999 else {continue}
                    contacts.insert(j);contacts.insert(j+2)
                    crossings+=1
                    // An over-wide fitted torso can enclose the socket.
                    // Count this even if the arm immediately moves out.
                    let radius=simd_length(start)
                    if j<2 && radius<0.999 {insideSockets+=1}
                    if j>=2 || distance<min(1,radius)-0.001 {entries+=1}
                }
            }
        }

        func hit(_ joint:Int,_ error:P?)->Bool {
            guard visible,let error,!contacts.contains(joint) else {return false}
            return simd_length(error)<100
        }

        static func check() {
            let input=PoseFrame(pixelBuffer:ScanChecks.base,time:1,personCount:1,
                                joints:["left_elbow":Landmark(x:0.4,y:0.6,confidence:1)])
            var evidence=Evidence()
            evidence.observe(input,lens:1)
            precondition(evidence.source(3,lens:1,now:1.1) == .local)
            precondition(evidence.source(3,lens:0,now:1.1) == .partner)
            precondition(evidence.source(3,lens:1,now:1.101) == .hidden)
            precondition(evidence.source(2,lens:1,now:1) == .hidden)
            var view=Exposure(frame:input,rig:Rig(scale:1),idle:false)
            let live=ViewAudit(view,now:1.02)
            precondition(live.hit(3,P(65,0,0)) && !live.hit(3,nil) && !live.hit(3,P(100,0,0)))
            precondition(!ViewAudit(view,now:1.11).hit(3,P(65,0,0)))
            view.opacity=0
            precondition(!ViewAudit(view,now:1.02).hit(3,.zero))
            precondition(closest(P(-2,0,0),P(2,0,0))==0 && closest(P(-2,-1.1,0),P(2,-1.1,0))>1)
            precondition(closest(P(-2,0,0),P(-1.1,0,0))>1)
            precondition(closest(P(0.95,0,0),P(2,0,0))==0.95)
        }
    }

    // Independent of the Mac-tick score. Track both views after every input
    // within the closed interval between the requested Mac timestamps.
    final class LimbAudit {
        let window:ClosedRange<Int>
        private var lastTime:Double?
        private var macCount=0,phoneCount=0
        private var links=[Link](repeating:Link(),count:8)
        private var axisError=[Peak(),Peak()],absentAxis=[0,0]
        private var anchors=[Anchor(),Anchor()]

        enum Region { case legs, arms }
        private let region:Region
        init(window:ClosedRange<Int>,region:Region = .legs) {
            self.window=window
            self.region=region
        }

        private struct Peak {
            var value:Float?
            var at=""
            mutating func observe(_ x:Float,_ update:String) {
                precondition(x.isFinite)
                if x>(value ?? -.infinity) {value=x;at=update}
            }
            var fields:[String] {[value.map{String($0)} ?? "",at]}
        }

        // A bad chest ray can move every reconstructed joint in both
        // views. Score each rendered origin before triangulation. Keep
        // the signed image residual so equal and opposite errors count.
        private struct Anchor {
            var missing=0,pairs=0,ties=0
            var pixels=Peak(),plane=Peak(),pixelStep=Peak(),step=Peak()
            var previous:(px:V2,mm:V2)?

            mutating func add(_ rendered:P?,truth:P,lens:Lens,dt:Double,at:String) {
                let depth=lens.local(truth).z
                guard let rendered,depth>=Lens.near else {missing+=1;previous=nil;return}
                let px=V2(rendered.x,rendered.y)-lens.project(truth)
                // Magnification at the known depth, not a depth estimate.
                let mm=px*(depth/lens.focal)
                pixels.observe(simd_length(px),at)
                plane.observe(simd_length(mm),at)
                if let previous {
                    pairs+=1
                    if dt==0 {ties+=1}
                    pixelStep.observe(simd_distance(px,previous.px),at)
                    step.observe(simd_distance(mm,previous.mm),at)
                }
                previous=(px,mm)
            }
        }

        private struct Link {
            var missing=0,over45=0,over90=0,unlocated=0,pairs=0,ties=0
            var missingTime=0.0,over45Time=0.0
            var angle=Peak(),step=Peak(),velocity=Peak()
            var position=Peak(),image=Peak(),unprojected=0
            var lastAngle:Float?,lastError:P?

            mutating func add(_ drawn:P?,_ expected:P,_ error:P?,dt:Double,at:String) {
                // Integrate the preceding sample until replaced. A transient
                // at a tied timestamp counts toward peaks but lasts no time.
                if let lastAngle {
                    if lastAngle>45 {over45Time+=dt}
                } else {missingTime+=dt}
                if let drawn,simd_length(drawn)>1 {
                    let dot=simd_dot(simd_normalize(drawn),simd_normalize(expected))
                    let degrees=acos(clipped(dot,-1,1))/rad
                    angle.observe(degrees,at)
                    if degrees>45 {over45+=1}
                    if dot<0 {over90+=1}
                    lastAngle=degrees
                } else {
                    missing+=1
                    lastAngle=nil
                }
                // Change of world position error at the link endpoint.
                // Break adjacency on loss. Never divide by zero on return.
                if error==nil {unlocated+=1}
                if let error,let lastError {
                    pairs+=1
                    let delta=simd_distance(error,lastError)
                    step.observe(delta,at)
                    if dt>0 {velocity.observe(delta/Float(dt),at)} else {ties+=1}
                }
                lastError=error
            }
        }

        func observe(_ frame:Int,afterPhone:Bool,now:Double,truth:[P],lenses:(Lens,Lens),
                     mac:Exposure,phone:Exposure) {
            let dt=now-(lastTime ?? now)
            precondition(dt>=0)
            lastTime=now
            if afterPhone {phoneCount+=1} else {macCount+=1}
            // p precedes m at the same Mac tick index, even at zero lead.
            let at=String(frame)+(afterPhone ? "p":"m")
            let pair=HathaGeometry.audit(lenses.0,mac.rig,lenses.1,phone.rig,truth:truth)
            let chest=(truth[0]+truth[1])*0.5
            let up=simd_normalize((truth[0]+truth[1])-(truth[6]+truth[7]))
            for (i,view) in [pair.mac,pair.phone].enumerated() {
                let live=ViewAudit(i==0 ? mac:phone,now:now).visible
                anchors[i].add(live ? view.origin:nil,truth:chest,lens:i==0 ? lenses.0:lenses.1,dt:dt,at:at)
                // The local thorax remains measurable without a paired
                // anchor. An unseen profile cannot vouch for the front.
                if live,let axis=view.axis {
                    axisError[i].observe(acos(clipped(simd_dot(axis,up),-1,1))/rad,at)
                } else {absentAxis[i]+=1}
                let first=region == .arms ? 2:8
                for j in first..<(first+4) {
                    // A displacement needs the other camera's chest ray.
                    // A direction needs only this view's active chain.
                    var drawn:P?
                    if live,let a=view.relative[j-2],let b=view.relative[j] {drawn=b-a}
                    let error=live ? view.world[j].map{$0-truth[j]}:nil
                    let index=4*i+j-first
                    if let error {links[index].position.observe(simd_length(error),at)}
                    if live,let pixel=view.pixels[j] {links[index].image.observe(pixel,at)}
                    else {links[index].unprojected+=1}
                    links[index].add(drawn,truth[j]-truth[j-2],error,dt:dt,at:at)
                }
            }
        }

        func checkCoverage(_ trial:Trial,sideTick:Int) {
            let start=Float(window.lowerBound)/trial.macFPS,end=Float(window.upperBound)/trial.macFPS
            let expected=(1..<sideTick).lazy.filter {
                (start...end).contains(trial.phoneTime($0))
            }.count
            precondition(macCount==window.count && phoneCount==expected,"Incomplete exposure audit in \(window)")
        }

        func validateAnchors(mac:(step:Float,plane:Float),phone:(step:Float,plane:Float)) {
            precondition(macCount==window.count && phoneCount>0)
            for (i,a) in anchors.enumerated() {
                let limit=i==0 ? mac:phone
                precondition(a.missing==0 && a.pairs==macCount+phoneCount-1,
                             "Incomplete chest anchor in \(window), lens \(i): \(a.missing) missing")
                precondition((a.step.value ?? .infinity)<limit.step && (a.plane.value ?? .infinity)<limit.plane,
                             "Chest anchor in \(window), lens \(i): step \(a.step.fields), position \(a.plane.fields) mm")
            }
        }

        func validateBend(profile:Bool) {
            precondition(macCount==window.count && phoneCount>0)
            for i in 0..<(profile ? 2:1) {
                // In the original fold the phone loses its torso for up
                // to 42 ticks. It must return during the scoring window.
                precondition(absentAxis[i]<=(i==0 ? 0:84))
                precondition((axisError[i].value ?? .infinity)<15,
                             "Wrong thorax in \(window), lens \(i): \(axisError[i].fields)")
            }
        }

        func validateHandoff() {
            precondition(absentAxis[0]==0 && absentAxis[1]<=83)
            for i in 0...1 {
                precondition((axisError[i].value ?? .infinity)<15,
                             "Lost forward bend in \(window), lens \(i): \(axisError[i].fields)")
                // Losing the profile is expected. Don't let a missing
                // leg in an otherwise live view disguise a reversal.
                for j in [0,1,2] {
                    precondition(links[4*i+j].missing<=absentAxis[i])
                }
                // The other knee can flip independently of the right shin.
                let leftThigh=links[4*i+1]
                precondition((leftThigh.angle.value ?? .infinity)<60,
                             "Opposite thigh reversed in \(window), lens \(i): \(leftThigh.angle.fields)")
            }
            validate(side:0,thighUnder:80,shinUnder:60,maxMissingThigh:83,maxMissingShin:83)
        }

        func validateArm(side:Int,maxWristStep:Float,maxForearmAngle:Float?=nil,
                         maxUpperAngle:Float?=nil,bounds:(position:Float,image:Float)?=nil,
                         maxWristVelocityError:Float?=nil) {
            precondition(region == .arms && (0...1).contains(side) && phoneCount>0)
            for i in 0...1 {
                let arm=links[4*i+side],forearm=links[4*i+side+2]
                for link in [arm,forearm] {
                    precondition(link.missing==0 && link.unlocated==0 && link.pairs==macCount+phoneCount-1,
                                 "Incomplete arm in \(window), lens \(i)")
                    if let bounds {
                        precondition(link.unprojected==0 && (link.position.value ?? .infinity)<bounds.position &&
                                     (link.image.value ?? .infinity)<bounds.image,
                                     "Arm outside bounds in \(window), lens \(i): \(link.position.fields) mm, \(link.image.fields) px")
                    }
                }
                if let maxUpperAngle {
                    precondition((arm.angle.value ?? .infinity)<maxUpperAngle,
                                 "Upper arm reversed in \(window), lens \(i): \(arm.angle.fields)")
                }
                if let maxForearmAngle {
                    precondition((forearm.angle.value ?? .infinity)<maxForearmAngle,
                                 "Forearm reversed in \(window), lens \(i): \(forearm.angle.fields)")
                }
                if let maxWristVelocityError {
                    precondition((forearm.velocity.value ?? .infinity)<maxWristVelocityError,
                                 "Wrist correction too fast in \(window), lens \(i) at \(forearm.velocity.at)")
                }
                precondition((forearm.step.value ?? .infinity)<maxWristStep,
                             "Wrist jump in \(window), lens \(i): \(forearm.step.fields) mm")
            }
        }

        func validate(side:Int,thighUnder:Float,shinUnder:Float,maxMissingThigh:Int=0,
                      maxMissingShin:Int=0,maxAnkleStep:Float?=nil) {
            precondition(region == .legs && macCount==window.count && (0...1).contains(side))
            for i in 0...1 {
                let thigh=links[4*i+side],shin=links[4*i+side+2]
                precondition(thigh.missing<=maxMissingThigh && (thigh.angle.value ?? .infinity)<thighUnder,
                             "Thigh in \(window), lens \(i): \(thigh.missing) missing, \(thigh.angle.fields)")
                precondition(shin.missing<=maxMissingShin && (shin.angle.value ?? .infinity)<shinUnder,
                             "Shin in \(window), lens \(i): \(shin.missing) missing, \(shin.angle.fields)")
                if let maxAnkleStep {
                    precondition(shin.unlocated<=maxMissingShin && (shin.step.value ?? .infinity)<maxAnkleStep,
                                 "Ankle in \(window), lens \(i): \(shin.unlocated) unlocated, \(shin.step.fields)")
                }
            }
        }

        func report(_ trial:Trial) {
            let label=region == .arms ? "HathaArm":"HathaLeg"
            let names=region == .arms ? ["upper","forearm"]:["thigh","shin"]
            print("\(label),course,lead_ms,from_frame,to_frame,mac_n,phone_n,lens,side,link,missing_n,missing_s,over45_n,over45_s,over90_n,angle_max_deg,angle_at,unlocated_n,pairs,tied_pairs,step_max_mm,step_at,velocity_max_mm_s,velocity_at,axis_missing_n,axis_max_deg,axis_at,position_max_mm,position_at,unprojected_n,image_max_px,image_at")
            let lead=trial.phoneLead*1000
            let ms=trial.salute == .sleeve ? String(lead):String(Int(lead.rounded()))
            let base=[label,trial.label,ms,
                      String(window.lowerBound),String(window.upperBound),String(macCount),String(phoneCount)]
            for (i,s) in links.enumerated() {
                var row=base+[i<4 ? "mac":"phone",i%2==0 ? "right":"left",names[i%4/2]]
                row+=[String(s.missing),String(s.missingTime),String(s.over45),String(s.over45Time),String(s.over90)]
                row+=s.angle.fields
                row+=[String(s.unlocated),String(s.pairs),String(s.ties)]
                row+=s.step.fields+s.velocity.fields
                row.append(String(absentAxis[i/4]))
                row+=axisError[i/4].fields+s.position.fields
                row.append(String(s.unprojected))
                print((row+s.image.fields).joined(separator:","))
            }
            print("HathaAnchor,course,lead_ms,from_frame,to_frame,mac_n,phone_n,lens,missing_n,pairs,tied_pairs,error_max_px,error_at,plane_max_mm,plane_at,step_max_px,pixel_step_at,step_max_mm,step_at")
            for (i,a) in anchors.enumerated() {
                var row=["HathaAnchor"]+base.dropFirst()+[i==0 ? "mac":"phone"]
                row+=[String(a.missing),String(a.pairs),String(a.ties)]
                row+=a.pixels.fields+a.plane.fields
                print((row+a.pixelStep.fields+a.step.fields).joined(separator:","))
            }
        }

        static func check() {
            let d=P(0,100,0)
            var link=Link()
            link.add(d,d,.zero,dt:0,at:"1m")
            link.add(-d,d,P(10,0,0),dt:0.25,at:"2p")
            link.add(nil,d,nil,dt:0.5,at:"2m")
            link.add(d,d,P(100,0,0),dt:0.25,at:"3p")
            link.add(d,d,P(140,0,0),dt:0,at:"3m")
            precondition(link.missing==1 && link.missingTime==0.25 && link.unlocated==1)
            precondition(link.over45==1 && link.over90==1 && link.over45Time==0.5)
            precondition(abs((link.angle.value ?? 0)-180)<0.001 && link.angle.at=="2p")
            precondition(link.pairs==2 && link.ties==1 && link.step.value==40 && link.step.at=="3m")
            precondition(link.velocity.value==40 && link.velocity.at=="2p")
            var anchor=Anchor(),lens=Lens(yaw:0,range:2000)
            lens.focal=1000
            let chest=P(0,-830,0)
            anchor.add(P(600,360,0),truth:chest,lens:lens,dt:0,at:"1p")
            anchor.add(P(680,360,0),truth:chest,lens:lens,dt:0,at:"1m")
            anchor.add(nil,truth:chest,lens:lens,dt:0.02,at:"2p")
            anchor.add(P(520,360,0),truth:chest,lens:lens,dt:0.01,at:"2m")
            precondition(anchor.missing==1 && anchor.pairs==1 && anchor.ties==1)
            precondition(anchor.pixelStep.value==80 && anchor.step.value==160 && anchor.step.at=="1m")
            precondition(anchor.pixels.value==120 && anchor.plane.value==240)
        }
    }
}

import Foundation
import simd

extension HathaChecks {
    /// Two fixed cameras, a planted subject and independent three-dimensional wrist targets.
    struct Wrist {
        let index:Int
        let gap:Bool
        var slot:Int {index/6}
        var sign:Float {index%2==0 ? -1:1}
        var variant:Int {index/2%3}

        var trial:Trial {
            var a=Trial(path:.mid)
            let seed=gap ? 17302607:9411821
            a.seed=UInt64(seed+101611*slot+59*(index%2))
            a.build=[Build.standard,.standard,.broad,.compact,.tall,.compact,.broad,.tall][slot]
            a.outfit=[Outfit.baseline,.loose,.fitted,.baseline,.fitted,.loose,.baseline,.loose][slot]
            a.separation=[90,79,95,72,106,92,74,84][slot]*sign
            a.yaw=[0,3,-5,6,-4,2,-2,-6][slot]*sign
            a.pitch=[V2.zero,V2(6,1),V2(-3,-5),V2(-2,6),V2(4,4),V2(1,-4),V2(-5,9),V2(3,-7)][slot]
            a.macFPS=30
            a.phoneFPS=[30,15,30,15,30,30,15,15][slot]
            a.phoneLead=[0.009,0.031,0.014,0.012,0.002,0.019,0.028,0.021][slot]
            if gap {a.phoneLead=[0.027,0.007,0.022,0.025,0.011,0.008,0.017,0.002][slot]}
            a.focal=[V2(910,924),V2(910,924),V2(640,853),V2(1109,924),V2(910,1155),V2(910,853),V2(640,924),V2(910,853)][slot]
            a.noise=[0,1.25,2,1.25,1.75,1,1.5,2][slot]
            a.scan = [0,4,6].contains(slot) ? .reference:.field
            a.selfOcclusion=slot != 0
            return a
        }
        // Local wrist offsets, millimetres. X positive toward the outside of that arm.
        // pose carries the torso pitch and the angle of its sideways lean.
        static let neutral=P(64,496,-27)
        static let ready=P(18,65,-214)
        static let outward=P(18,65,-508)
        static let rear=P(112,390,304)
        static let rest=P(116,461,112)
        static let high=P(-42,-331,-359)
        static let cross=P(-314,-12,-331)
        static let low=P(-48,418,-258)
        static let pull=P(142,195,-205)
        static let side=P(430,48,-208)
        static let upper=P(72,-46,-490)
        static let under=P(24,139,-463)
        static let stops:[(P,P,V2)] = [
            (neutral,neutral,.zero),(ready,ready,.zero),
            (outward,ready,.zero),(ready,outward,.zero),
            (outward,ready,.zero),(outward,outward,.zero),(ready,ready,.zero),
            (rest,ready,.zero),(rear,outward,.zero),(rest,ready,.zero),
            (ready,rest,.zero),(outward,rear,.zero),(ready,rest,.zero),
            (ready,ready,.zero),(high,ready,V2(-4,4)),(cross,pull,V2(6,6)),
            (pull,pull,.zero),(pull,cross,V2(6,-6)),(ready,high,V2(-4,-4)),(ready,ready,.zero),
            (side,side,V2(5,0)),(upper,under,V2(14,-9)),(under,upper,V2(14,9)),(pull,pull,V2(9,0)),
            (low,pull,V2(42,-8)),(pull,low,V2(42,8)),(ready,ready,V2(32,0)),
            (outward,outward,V2(32,0)),(ready,ready,V2(32,0)),(ready,ready,.zero),
            (neutral,neutral,.zero)]
        static let seconds:Float=1.2
        func state(_ time:Float)->(P,P,V2) {
            let t=time/Wrist.seconds
            let i=max(0,min(Int(t),Wrist.stops.count-1))
            let u=max(0,min((t-Float(i))/0.76,1)),w=u*u*u*(10-15*u+6*u*u)
            let a=Wrist.stops[max(0,i-1)],b=Wrist.stops[i]
            return (a.0+(b.0-a.0)*w,a.1+(b.1-a.1)*w,a.2+(b.2-a.2)*w)
        }
        func body(_ time:Float,_ build:Build)->[P] {
            let (r,l,rotation)=state(time)
            var p=mannequin(Pose("Reach",874,0,rotation.x,5,lean:rotation.y),build:build)
            let turn=simd_quatf(angle:rad*rotation.y,axis:P(0,0,1))*simd_quatf(angle:rad*rotation.x,axis:P(1,0,0))
            let a:Float=280,b:Float=236
            for s in 0...1 {
                let sign:Float = s==0 ? -1:1
                let d=(s==0 ? r:l)*P(sign,1,1)
                let z=simd_length(d)
                precondition(170 < z && z < a+b)
                let axis=d/z
                // Elbow prefers a slightly outward pole, below the hand for a horizontal reach.
                let seed=P(0.36*sign,-axis.z,axis.y)
                let pole=simd_normalize(seed-axis*simd_dot(seed,axis))
                let x=(a*a-b*b+z*z)/(2*z)
                let elbow=axis*x+pole*sqrt(a*a-x*x)
                p[s+2]=p[s]+turn.act(elbow*build.proportions.arm)
                p[s+4]=p[s]+turn.act(d*build.proportions.arm)
                precondition(abs(simd_distance(p[s+4],p[s+2])-b*build.proportions.arm)<0.001)
                precondition(abs(simd_distance(p[s],p[s+2])-a*build.proportions.arm)<0.001)
            }
            precondition(simd_distance(p[4],p[5]) > 100)
            return p
        }
        // Both feeds lose one arm. Alternate staggered and simultaneous returns.
        static let spans:[Float]=[0.246,0.267,0.285,0.303,0.340,0.400]
        // The scorer uses the start of the first possible return.
        // The other view can still be occluded up to 28 ms later.
        private func occlusion(_ time:Float)->(arm:Int,elapsed:Float,duration:Float) {
            let t=time/Wrist.seconds,i=Int(t)
            return ((i/2)%2,(t-Float(i))*Wrist.seconds-0.247,Wrist.spans[i%Wrist.spans.count])
        }
        func perturb(_ f:PoseFrame,_ time:Float,_ lens:Int)->PoseFrame {
            let t=time/Wrist.seconds,i=Int(t),u=t-Float(i)
            var j=f.joints
            if gap {
                let loss=occlusion(time)
                let offset:Float=i%3==0 || lens != i%2 ? 0:0.028
                if loss.elapsed>=0,loss.elapsed<loss.duration+offset {
                    j[names[2+loss.arm]]=nil
                    j[names[4+loss.arm]]=nil
                }
            } else if variant==1 && (0.15...0.72).contains(u) && lens==(i/3)%2 {
                // Both elbows drop only from a single feed. Wrist detections stay unmodified.
                j[names[2]]=nil;j[names[3]]=nil
            } else if variant==2 && (0.25...0.61).contains(u) && lens==(i/2)%2 {
                // Short wrist label errors and prolonged elbow uncertainty in the same feed.
                j[names[2+i%2]]=nil
                if (0.35...0.49).contains(u) {
                    let a=j[names[4]],b=j[names[5]]
                    j[names[4]]=b;j[names[5]]=a
                }
            }
            return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:j,mask:f.mask,face:f.face,head:f.head,optics:f.optics)
        }
        func run(_ file:URL) throws {
            let trial=self.trial
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live);phone.transition(.live)
            defer {mac.transition(.off)}
            mac.plate = .bones
            mac.guides=true
            let start=enroll(trial,neutral:body(0,trial.build),mac:mac,phone:phone)
            // A failed scan must not leave a previous successful trace
            // under the requested path.
            guard mac.calibrated else {
                try Data().write(to:file,options:.atomic)
                print("Rejected neutral scan",index,mac.scanStatus?.quality.rawValue ?? "no-fit")
                return
            }
            var state=trial.seed
            var tick=1
            var log="time,event,view,arm,input_age,input_wrist,input_elbow,live,contact,segment,return_ms,u,v,render_u,render_v,depth,render_depth"
            for prefix in ["truth","world","ray","joint","render_joint","shoulder","render_shoulder"] {
                for axis in ["x","y","z"] {log+=",\(prefix)_\(axis)"}
            }
            log+="\n"
            var active=[[Bool]](repeating:Array(repeating:false,count:6),count:2)
            var age=[Float](repeating:-99,count:2)
            func observe(_ t:Float,_ k:Int) {
                let p=body(t,trial.build)
                let lenses=trial.lenses(t*20)
                let lens=k==0 ? lenses.0:lenses.1
                let input=trial.observation(lens,p,start+Double(t),self.state(t).2.x,false,noiseState:&state)
                let obs=perturb(input,t,k)
                active[k]=names.prefix(6).map{obs.joints[$0] != nil}
                age[k]=t
                if k==0 {mac.accept(obs)} else {phone.accept(obs)}
                let front=mac.exposure,side=phone.exposure(using:mac)
                let segment=min(Wrist.stops.count-1,Int(t/Wrist.seconds))
                let loss=occlusion(t)
                let audit=HathaGeometry.audit(lenses.0,front.rig,lenses.1,side.rig,truth:p)
                for l in 0...1 {
                    let screen=ViewAudit(l==0 ? front:side,now:obs.time)
                    let v=l==0 ? audit.mac:audit.phone
                    let camera=l==0 ? lenses.0:lenses.1
                    for s in 0...1 {
                        let j=s+4,q=p[j]
                        let nil3=P(repeating:Float.nan)
                        let world=v.world[j] ?? nil3
                        let ray=audit.triangulated[j] ?? nil3
                        let xy=camera.project(q)
                        let out=v.camera[j] ?? nil3
                        let z=camera.local(q).z
                        let rz=camera.local(world).z
                        let elbow=v.world[j-2] ?? nil3
                        let shoulder=v.world[s] ?? nil3
                        var fields:[Float]=[t,Float(k),Float(l),Float(s),t-age[l],active[l][j] ? 1:0,active[l][j-2] ? 1:0]
                        fields += [screen.visible ? 1:0,screen.contacts.contains(j) ? 1:0]
                        let ms=gap && loss.arm==s && loss.elapsed>=0 ? (loss.elapsed-loss.duration)*1000 : Float.nan
                        fields += [Float(segment),ms,xy.x,xy.y,out.x,out.y,z,rz]
                        for pt in [q,world,ray,p[j-2],elbow,p[s],shoulder] { fields += [pt.x,pt.y,pt.z] }
                        log+=fields.map{String($0)}.joined(separator:",")+"\n"
                    }
                }
            }
            let duration=Wrist.seconds*Float(Wrist.stops.count)
            for frame in 1...Int(duration*trial.macFPS) {
                let t=Float(frame)/trial.macFPS
                while Float(tick)/trial.phoneFPS-trial.phoneLead <= t {
                    observe(Float(tick)/trial.phoneFPS-trial.phoneLead,1);tick+=1
                }
                observe(t,0)
            }
            try log.write(to:file,atomically:true,encoding:.utf8)
            print("Accepted",index,mac.guideReading?.linked==true)
        }
    }
}

extension HathaChecks.Wrist {
    // The far elbow and wrist vanish from one camera while the arms
    // hold opposite depths. The nearer arm is no evidence of a crossing.
    static func checkOpposedHold() {
        for far in 0...1 {
            let trial = Self(index:far,gap:false).trial
            let mac = Session()
            mac.togglePhone()
            let phone = mac.phone!
            mac.transition(.live); phone.transition(.live)
            defer { mac.transition(.off) }
            mac.plate = .bones
            mac.guides = true
            func body(_ time:Float) -> [CameraPoint] {
                var pose = HathaChecks.Pose("Stride",874,0,0,0)
                let angle = 30 * clipped((time - 1)/0.6,0,1)
                pose.elevation = V2(repeating:angle)
                pose.elevation[far] = -angle
                return HathaChecks.mannequin(pose,build:trial.build)
            }
            let start = HathaChecks.enroll(trial,neutral:body(0),mac:mac,phone:phone)
            precondition(mac.calibrated && mac.guideReading?.linked==true)
            var seed = trial.seed, peak:Float = 0
            let lenses = trial.lenses(0)
            for frame in 1...72 {
                for k in [1,0] {
                    let t = Float(frame)/30 - (k==1 ? trial.phoneLead:0)
                    let p = body(t)
                    var f = trial.observation(k==0 ? lenses.0:lenses.1,p,start+Double(t),0,false,noiseState:&seed)
                    if k==1 && (1.66...2.14).contains(t) {
                        var j = f.joints
                        j[HathaChecks.names[2+far]] = nil
                        j[HathaChecks.names[4+far]] = nil
                        f = PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:j,
                                      mask:f.mask,face:f.face,head:f.head,optics:f.optics)
                    }
                    (k==0 ? mac:phone).accept(f)
                    guard t>=1.65 else {continue}
                    let pair = HathaGeometry.audit(lenses.0,mac.exposure.rig,lenses.1,phone.exposure(using:mac).rig,truth:p)
                    for view in [pair.mac,pair.phone] {
                        for j in [2+far,4+far] {
                            guard let point = view.world[j] else {preconditionFailure("Lost the far arm")}
                            peak = max(peak,simd_distance(point,p[j]))
                        }
                    }
                }
            }
            print("Opposed hold",far,peak)
            precondition(peak<80,"Inferred a depth reversal on hand dropout")
        }
    }
}

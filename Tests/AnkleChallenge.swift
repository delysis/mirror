import Foundation
import simd

extension HathaChecks {
    /// One ankle returns in front while only the other leg is visible
    /// in profile. Test both directions of the depth ambiguity.
    static func ankles(_ file:URL,split:Bool=false) throws {
        var log="setup,pose,angle_deg,ms,event,view,side,ankle_mm,knee_mm,depth_error_mm,height_mm,depth_from_hip_mm\n"
        // The noisy walk uses the enrollment and lens parameters of the
        // tall, narrow-angle field trial. Keep its noise stream independent
        // of the selected Hatha matrix and the user's environment.
        let seed:UInt64=765559918536251893
        let setups:[(String,Trial)]=[
            ("field",Trial(path:.walk,build:.tall,separation:71,yaw:-7,pitch:V2(-2,-7),
                focal:V2(640/tan(Float.pi/6),1280*24/36),phoneFPS:15,macFPS:30,noise:1.75,
                selfOcclusion:true,seed:seed,scan:.field)),
            ("ideal",Trial(path:.mid,separation:90,focal:V2(910,853),phoneFPS:15,macFPS:30,seed:seed)),
            ("mirror",Trial(path:.mid,separation:-90,focal:V2(910,853),phoneFPS:15,macFPS:30,seed:seed)),
            ("oblique",Trial(path:.mid,build:.compact,separation:107,yaw:3,pitch:V2(3,-4),
                focal:V2(910,925),phoneFPS:30,macFPS:30,noise:1.75,seed:seed))]
        for (setup,trial) in setups {
            for pose in AnkleMotion.allCases where pose.split==split {
                for angle in pose.angles {
                    try ankleTrial(setup,trial,pose,angle,&log)
                }
            }
        }
        try log.write(to:file,atomically:true,encoding:.utf8)
    }

    private enum AnkleMotion:String,CaseIterable {
        case cobra, plank, lunge, tuck, lift, pigeon, raisedPigeon, sweep, kick
        var angles:[Int] {
            switch self {
            case .cobra:return [0,20,45,75,105,130]
            case .plank:return [0,35,75,110]
            case .lunge:return [0,20,45]
            case .tuck:return [0,20]
            case .lift:return [15,30]
            case .pigeon,.raisedPigeon:return [0]
            case .sweep:return [-15,0,15,25]
            case .kick:return [15,30,45]
            }
        }
        var crossed:Bool {self == .pigeon || self == .raisedPigeon || self == .sweep}
        var split:Bool {self == .sweep || self == .kick}
    }

    private static func ankleTrial(_ setup:String,_ scan:Trial,_ motion:AnkleMotion,
                                   _ angle:Int,_ log:inout String) throws {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live);phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.guides=true
        let poses=sequence(),plank=poses[10],neutral=poses[0]
        let start=enroll(scan,neutral:scan.model(neutral,0),mac:mac,phone:phone)
        precondition(mac.calibrated,"Ankle challenge scan failed for \(setup)")
        var trial=scan,seed=scan.seed
        // Impose a repeatable loss after enrollment. Keep the actual
        // silhouette, native cadence and noisy observations in both feeds.
        trial.selfOcclusion=false
        let i=trial.separation>0 ? 1:0
        var final=motion == .cobra ? poses[11]:plank
        if motion == .sweep {
            final=Pose("Sweep",360,259,75,0,feet:V2(repeating:1012),place:V2(1,-207))
        } else if motion.crossed {
            final=Pose("Pigeon",210,225,55,0,feet:V2(repeating:1012),place:V2(1,-207))
        } else if motion == .lunge || motion == .tuck {
            final=poses[9]
            final.feet=V2(repeating:1012)
            final.feet[i]=motion == .tuck ? 260:0
        }
        let leg=trial.build.proportions.leg,a=437*leg,b=377*leg
        func target(_ t:Float)->(Pose,[P]) {
            let duration:Float=motion == .sweep ? 2.1:(motion.crossed ? 1.6:0.85)
            let phase=clipped((t-2.2)/duration,0,1)
            let pose=t<2.2 ? neutral.blend(plank,clipped(t/2.2,0,1)):plank.blend(final,phase)
            var p=trial.model(pose,t*20)
            let hip=p[6+i]
            if motion.crossed && phase>0 {
                // Swing the knee outwards. At rest the ankle lies
                // underneath the torso, in front of the hip in depth.
                let f=phase*phase*(3-2*phase),sign:Float=i==1 ? 1:-1
                // During the split return the heel is still sweeping forward.
                // Measure its final azimuth inward from straight ahead.
                let theta=Float(angle)*rad
                let end=motion == .sweep ? P(-295*sign*sin(theta),120,-295*cos(theta))*leg :
                    P(-100*sign,motion == .pigeon ? 145:80,-305)*leg
                let v=(p[10+i]-hip)*(1-f)+end*f+P(sign*300,motion == .sweep ? 200*f:0,0)*sin(.pi*f)*leg
                let d=simd_length(v),u=v/d
                let outward=P(sign,0,0)
                let swing=min(1,5*phase)
                let pole=P(0,u.z,-u.y)*(1-swing)+outward*swing
                let along=(a*a-b*b+d*d)/(2*d)
                p[8+i]=hip+u*along+simd_normalize(pole-u*simd_dot(pole,u))*sqrt(a*a-along*along)
                p[10+i]=hip+v
            } else if angle>0 && t>3.1 {
                // Rotate the entire leg for a lift, only the shin for
                // flexion. The kick continues through stereo return.
                let f=motion == .kick ? clipped((t-3.3)/1.3,0,1):clipped((t-3.1)/0.8,0,1)
                let turn=simd_quatf(angle:Float(angle)*rad*f*f*(3-2*f),axis:P(1,0,0))
                let whole=motion == .lift || motion == .kick
                let pivot=whole ? hip:p[8+i]
                if whole {p[8+i]=hip+turn.act(p[8+i]-hip)}
                p[10+i]=pivot+turn.act(p[10+i]-pivot)
            }
            precondition(abs(simd_distance(hip,p[8+i])-a)<0.01 && abs(simd_distance(p[8+i],p[10+i])-b)<0.01)
            precondition(p[8+i].y <= -56*leg+0.01 && p[10+i].y <= -65*leg+0.01)
            return (pose,p)
        }

        func observe(_ t:Float,_ side:Bool) {
            let (pose,p)=target(t),lenses=trial.lenses(t*20)
            let raw=trial.observation(side ? lenses.1:lenses.0,p,start+Double(t),pose.hinge,false,noiseState:&seed)
            var j=raw.joints
            if t >= (motion.crossed ? 2.2:2.4) && t<4.4 {
                // For moving returns, restore the phone knee at its
                // first exposure at least 200 ms after the Mac ankle.
                let knee=motion.split && side && t>=4.2
                if !knee {j[names[8+i]]=nil}
                precondition((j[names[8+i]] != nil)==knee)
                if side {j[names[6+i]]=nil}
                if side || t<4 {j[names[10+i]]=nil}
                if !side {j[names[9-i]]=nil;j[names[11-i]]=nil}
                precondition((j[names[10+i]] != nil) == (!side && t>=4))
                if t>=4 {precondition((j[names[9-i]] != nil)==side && (j[names[11-i]] != nil)==side)}
            }
            if motion.split && t>=4.4 {
                precondition(j[names[8+i]] != nil && j[names[10+i]] != nil)
            }
            let frame=PoseFrame(pixelBuffer:raw.pixelBuffer,time:raw.time,personCount:1,joints:j,
                                mask:raw.mask,face:raw.face,head:raw.head,optics:raw.optics)
            if side {phone.accept(frame)} else {mac.accept(frame)}
            guard t>=4 else {return}
            let audit=HathaGeometry.audit(lenses.0,mac.exposure.rig,lenses.1,phone.exposure(using:mac).rig,truth:p)
            for (label,view) in [("mac",audit.mac),("phone",audit.phone)] {
                let foot=p[10+i],ankle=view.world[10+i],knee=view.world[8+i]
                let data:[Float?]=[ankle.map{simd_distance($0,foot)},knee.map{simd_distance($0,p[8+i])},
                                   ankle.map{$0.z-foot.z},-foot.y,foot.z-p[6+i].z]
                let fields=[setup,motion.rawValue,String(angle),String((t-4)*1000),side ? "phone":"mac",label,i==1 ? "left":"right"]
                log+=(fields+data.map{$0.map{String($0)} ?? ""}).joined(separator:",")+"\n"
            }
        }
        var next=1
        for n in 1...141 {
            let now=Float(n)/trial.macFPS
            while Float(next)/trial.phoneFPS-trial.phoneLead<=now {
                observe(Float(next)/trial.phoneFPS-trial.phoneLead,true)
                next+=1
            }
            observe(now,false)
        }
    }
}

import Foundation
import simd

extension RenderChecks {
    // Project the same translating torsos through one pinhole camera. An
    // independent fixture checks identity. Here even the right ID can have
    // a missing, stale or incorrectly scaled rig by the time it is drawn.
    static func checkCrowdPlacement() {
        for (count,missing,crop) in [(2,1,false),(2,2,false),(2,1,true),(3,0,false)] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var tracker=CrowdTracker(),peak:Float=0,scale:Float=0
            for i in 0..<61 {
                let time=Double(i)/30,u=time-1
                var observations=[[String:Landmark]](),truth=[Double:SIMD3<Float>]()
                for k in 0..<count {
                    let z=2.25+0.75*Double(k)
                    let x=k==2 ? 0.58:(k==0 ? 1.0:-1.0)*0.95*tanh(1.35*u)
                    let y = -0.21+0.045*Double(k)
                    let yaw=k==1 && count==3 ? 1.42*exp(-3.5*u*u):0
                    var joints=[String:Landmark]()
                    func joint(_ name:String,_ a:Double,_ b:Double,_ c:Double=0) {
                        let f=860/(z+a*sin(yaw)+c*cos(yaw))
                        let px=640+(x+a*cos(yaw)-c*sin(yaw))*f
                        joints[name]=Landmark(x:px/1280,y:(360+(y+b)*f)/720,confidence:0.94)
                    }
                    joint("neck",0,0)
                    joint("root",0,0.503)
                    joint("nose",0,-0.18,-0.095)
                    for s:Double in [-1,1] {
                        let p=s<0 ? "right_":"left_"
                        joint(p+"ear",s*0.074,-0.186)
                        joint(p+"eye",s*0.033,-0.205,-0.067)
                        joint(p+"shoulder",s*0.16,0)
                        joint(p+"hip",s*0.087,0.503)
                        joint(p+"knee",s*0.08,0.93)
                    }
                    if k==1 && (27..<33).contains(i) {
                        if missing>=1 {joints["left_shoulder"]=nil}
                        if missing==2 {joints["right_shoulder"]=nil}
                        if crop {
                            for key in ["root","left_hip","right_hip","left_knee","right_knee"] {joints[key]=nil}
                        }
                    }
                    // Join the returned observation back to its oracle only
                    // after tracking. Never provide the reference identity.
                    truth[joints["nose"]!.y]=SIMD3<Float>(Float(640+x*860/z),Float(360+y*860/z),Float(860/z))
                    observations.append(joints)
                }
                if i%2==0 {observations.reverse()}
                let people=tracker.update(observations,width:1280,height:720,time:time)
                precondition(truth.count==count && people.count==count)
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,
                    joints:people[0].joints,crowd:people,subjectID:people[0].id))
                let view=session.exposure
                let rigs=[view.rig].compactMap{$0}+view.others
                precondition(rigs.count==count,"Lost visible body at \(i)")
                for (person,rig) in zip(people,rigs) {
                    let target=truth[person.joints["nose"]!.y]!
                    let center=rig.pixel(rig.transforms[0],0,1315)
                    peak=max(peak,simd_distance(center,V2(target.x,target.y)))
                    scale=max(scale,abs(1000*rig.scale/target.z-1))
                }
            }
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:2.04,personCount:0,joints:[:]))
            precondition(session.exposure.others.isEmpty)
            print("Crowd placement",count,"hidden shoulders",missing,"crop",crop,"peak px",peak,"scale",scale)
            precondition(peak<20 && scale<0.20)
        }
    }
}

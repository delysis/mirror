import Foundation
import simd

extension RenderChecks {
    // Project the same translating torsos through one pinhole camera. An
    // independent fixture checks identity. Here even the right ID can have
    // a missing, stale or incorrectly scaled rig by the time it is drawn.
    static func checkCrowdPlacement() {
        checkCrowdEntry()
        checkTurnAfterGap()
        let cases:[(Int,Int,Bool,Int?)]=[
            (2,1,false,nil),(2,2,false,nil),(2,1,true,nil),(3,0,false,nil),
            (2,0,false,0),(2,0,false,1)
        ]
        for (count,missing,crop,reversed) in cases {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var tracker=CrowdTracker(),peak:Float=0,scale:Float=0
            for i in 0..<61 {
                let time=Double(i)/30,u=time-1
                var observations=[[String:Landmark]](),truth=[Double:SIMD3<Float>]()
                var flippedNose:Double?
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
                    if k==reversed && (28...31).contains(i) {
                        flippedNose=joints["nose"]!.y
                        for part in ["hip","shoulder"] {
                            let left="left_"+part,right="right_"+part
                            let a=joints[left]
                            joints[left]=joints[right]
                            joints[right]=a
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
                    let nose=person.joints["nose"]!.y
                    let target=truth[nose]!
                    precondition((person.aligned != nil)==(nose==flippedNose))
                    if let fit=person.aligned {
                        precondition(fit.count==person.joints.count)
                        for (key,point) in person.joints {
                            let other=["left_shoulder":"right_shoulder","right_shoulder":"left_shoulder",
                                       "left_hip":"right_hip","right_hip":"left_hip"][key] ?? key
                            let used=fit[other]!
                            precondition(used.x==point.x && used.y==point.y && used.confidence==point.confidence)
                        }
                    }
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

    // A new person can arrive with reversed shoulders and an almost
    // edge-on hip estimate. Do not turn good input into opposing axes.
    private static func checkCrowdEntry() {
        var tracker=CrowdTracker()
        func body(_ x:Double,_ width:Double,_ hips:Double)->[String:Landmark] {
            var result=[String:Landmark]()
            for s:Double in [-1,1] {
                let key=s<0 ? "right_":"left_"
                result[key+"shoulder"]=Landmark(x:(x+s*width/2)/1280,y:0.4,confidence:0.93)
                result[key+"hip"]=Landmark(x:(x+s*hips/2)/1280,y:0.52,confidence:0.93)
            }
            return result
        }
        let neighbor=body(820,60,30)
        for i in 0..<6 {
            let target=i<2 ? body(440,-40,-5):body(440,50,26)
            let people=tracker.update([target,neighbor],width:1280,height:720,time:Double(i)/30)
            precondition(people.count==2 && people.allSatisfy{$0.aligned==nil})
        }
    }

    // A genuine turn can look like a side swap if the camera misses
    // profile. Preserve the ID without reversing the returning pose.
    private static func checkTurnAfterGap() {
        for sign:Double in [-1,1] {
            var tracker=CrowdTracker(),id:Int?
            for i in -30...30 {
                let t=Double(i)/30
                func torso(_ x:Double,_ yaw:Double)->[String:Landmark] {
                    var j=[String:Landmark]()
                    func joint(_ name:String,_ a:Double,_ y:Double) {
                        let f=960/(3-a*sin(yaw))
                        j[name]=Landmark(x:(640+f*(x+a*cos(yaw)))/1280,
                                         y:(320+f*y)/720,confidence:0.98)
                    }
                    joint("neck",0,0)
                    joint("root",0,0.52)
                    for side:Double in [-1,1] {
                        let key=side<0 ? "right_":"left_"
                        joint(key+"shoulder",side*0.205,0)
                        joint(key+"hip",side*0.13,0.52)
                    }
                    return j
                }
                let yaw=sign*Double.pi*min(1,max(0,0.5+t))
                var bodies=[torso(1.25,0)]
                if abs(t)>=0.15 {bodies.append(torso(0,yaw))}
                let people=tracker.update(bodies,width:1280,height:720,time:t+2)
                if bodies.count==2 {
                    let person=people.first{$0.joints["neck"]!.x==0.5}!
                    if id==nil {id=person.id}
                    precondition(person.id==id && person.aligned==nil)
                }
            }
        }
    }
}

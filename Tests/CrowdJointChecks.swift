import Foundation
import simd

extension RenderChecks {
    // The extremities are already fit in delivered pixels. A valid change
    // to chest optics must not throw them off their measured positions.
    static func checkCrowdReach() {
        let size=V2(1280,720),center=size*0.5
        let lens=CameraOptics(focal:V2(repeating:725),center:center,size:size)!
        let session=Session()
        session.transition(.live)
        session.plate = .bones
        defer {session.transition(.off)}
        var tracker=CrowdTracker()
        var head:Float=0,pelvis:Float=0,elbow:Float=0,wrist:Float=0
        for i in 0..<24 {
            let t=Double(i)/24
            var bodies=[[String:Landmark]]()
            for side:Float in [-1,1] {
                let z=2450+115*side
                var joints=[String:Landmark]()
                func add(_ key:String,_ x:Float,_ y:Float,_ depth:Float=0) {
                    let p=(center+lens.focal*V2(0.51*z*side+x,y-180)/(z+depth))/size
                    joints[key]=Landmark(x:Double(p.x),y:Double(p.y),confidence:0.95)
                }
                add("neck",0,0)
                add("root",0,503)
                add("nose",0,-173,-104)
                for s:Float in [-1,1] {
                    let p=s<0 ? "right_":"left_"
                    let a=0.6+0.45*sin(Float(t)*4+s),b=a+0.47
                    add(p+"ear",s*75,-188)
                    add(p+"eye",s*30.42,-203,-71)
                    add(p+"hip",s*87,503)
                    add(p+"shoulder",s*160,0)
                    let y=280*cos(a),d = -280*sin(a)
                    add(p+"elbow",s*160,y,d)
                    add(p+"wrist",s*160,y+236*cos(b),d-236*sin(b))
                }
                bodies.append(joints)
            }
            let people=tracker.update(bodies,width:1280,height:720,time:t)
            precondition(people.count==2)
            session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:people[0].joints,
                                     optics:lens,crowd:people,subjectID:people[0].id))
            let view=session.exposure
            let rigs=[view.rig].compactMap{$0}+view.others
            precondition(rigs.count==2)
            for (person,rig) in zip(people,rigs) {
                func truth(_ name:String)->V2 {
                    let p=person.joints[name]!
                    return V2(Float(p.x),Float(p.y))*size
                }
                func error(_ bone:Int,_ point:CameraPoint,_ target:V2)->Float {
                    precondition(rig.transforms[bone].active)
                    return simd_distance(rig.pixel(rig.transforms[bone],point.x,point.z,y:point.y),target)
                }
                head=max(head,error(1,CameraPoint(-0.66,-161.16,1517.74),(truth("left_eye")+truth("right_eye"))*0.5))
                pelvis=max(pelvis,error(130,CameraPoint(0,-80,811),truth("root")))
                for k in 0...1 {
                    let p=k==0 ? "right_":"left_"
                    elbow=max(elbow,error(10+k,CameraPoint(k==0 ? -212:212,-69,1040),truth(p+"elbow")))
                    wrist=max(wrist,error(12+k,EndAtlas.wrist[k],truth(p+"wrist")))
                }
            }
        }
        print("Off-axis group peak px, eyes",head,"pelvis",pelvis,"elbow",elbow,"wrist",wrist)
        precondition(max(head,pelvis,elbow,wrist)<6)
    }
}

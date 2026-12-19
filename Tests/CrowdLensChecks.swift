import Foundation
import simd

extension RenderChecks {
    // At opposite edges of a pinhole image, equal yaw can shrink, reverse
    // or widen the apparent shoulders. A point in front of the sternum
    // catches the false frontal solutions that still hit both shoulders.
    static func checkCrowdLens() {
        let size=V2(1280,720),pp=V2(654,355),focal=V2(816,816)
        let optics=CameraOptics(focal:focal,center:pp,size:size)!
        var raw:Float=0,sight:Float=0,recovered:Float=0,scaleError:Float=0
        var miss:Float=0,front:Float=0,control:Float=0,excess:Float=0
        func distance(_ a:Float,_ b:Float)->Float {
            abs(atan2(sin(a-b),cos(a-b)))*180/Float.pi
        }
        for degrees:Float in [-78,0,78] {
            let session=Session()
            session.transition(.live)
            session.plate = .bones
            defer {session.transition(.off)}
            var detector=CrowdTracker()
            for i in 0..<27 {
                let t=Double(i)/30
                var detections=[[String:Landmark]]()
                var truth=[Double:(Float,Float,V2,V2,V2,V2)]()
                for sign:Float in [-1,1] {
                    let z=2600+sign*130
                    let x=sign*0.54*z
                    let yaw:Float=degrees==0 ? 0:sign*(degrees+2*sin(Float(t)*4))*Float.pi/180
                    func project(_ h:Float,_ v:Float,_ d:Float=0)->V2 {
                        pp+focal*V2(x+h*cos(yaw)-d*sin(yaw),v-180)/(z+h*sin(yaw)+d*cos(yaw))
                    }
                    var joints=[String:Landmark]()
                    func mark(_ key:String,_ p:V2) {
                        joints[key]=Landmark(x:Double(p.x/size.x),y:Double(p.y/size.y),confidence:0.95)
                    }
                    mark("neck",project(0,0))
                    mark("root",project(0,503))
                    mark("nose",project(0,-185,-100))
                    for side:Float in [-1,1] {
                        let p=side<0 ? "right_":"left_"
                        mark(p+"ear",project(side*75,-187))
                        mark(p+"eye",project(side*32,-202,-68))
                        mark(p+"shoulder",project(side*160,0))
                        mark(p+"hip",project(side*93,503))
                        mark(p+"knee",project(side*95,922))
                    }
                    truth[joints["neck"]!.x]=(yaw,focal.x/z,project(-160,0),project(160,0),project(0,0,-115),project(0,0))
                    detections.append(joints)
                }
                if i%2==0 {detections.reverse()}
                let people=detector.update(detections,width:1280,height:720,time:t)
                precondition(people.count==2)
                session.accept(PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:people[0].joints,
                                         optics:optics,crowd:people,subjectID:people[0].id))
                let view=session.exposure
                let rigs=[view.rig].compactMap{$0}+view.others
                precondition(rigs.count==2)
                if i<9 {continue}
                for (person,rig) in zip(people,rigs) {
                    let (yaw,scale,a,b,c,origin)=truth[person.joints["neck"]!.x]!
                    let chest=rig.transforms[0]
                    let actual=atan2(-chest.depth.x*rig.scale,chest.dx.x)
                    scaleError=max(scaleError,abs(rig.scale/scale-1))
                    miss=max(miss,simd_distance(rig.pixel(chest,-160,1315),a),simd_distance(rig.pixel(chest,160,1315),b))
                    let error=simd_distance(rig.pixel(chest,0,1315,y:-192),c)
                    if degrees==0 {
                        // Orthographic overlays leave the projected 115mm
                        // anterior offset uncorrected. Bound the miss by
                        // that exact pinhole displacement plus one pixel.
                        control=max(control,error)
                        excess=max(excess,error-simd_distance(c,origin))
                        continue
                    }
                    front=max(front,error)
                    raw=max(raw,distance(actual,yaw))
                    // Angle to the moving line of sight, distinct from
                    // camera yaw. Use the known center for the reference.
                    let bearing=atan((origin.x-pp.x)/focal.x)
                    sight=max(sight,distance(actual,yaw+bearing))
                    // Diagnostic only: invert the first-order pinhole
                    // width h = cos(theta) - r sin(theta). Use only the
                    // estimated origin, axis and orientation sign here.
                    let r=(rig.pixel(chest,0,1315).x-pp.x)/focal.x
                    let h=chest.dx.x/rig.scale
                    let estimate=copysign(acos(clipped(h/hypot(1,r),-1,1)),actual)-atan(r)
                    recovered=max(recovered,distance(estimate,yaw))
                }
            }
        }
        print("Off-axis profile peak degrees, raw",raw,"sightline",sight,"inverted",recovered)
        print("Crowd peak scale",scaleError,"shoulder px",miss,"anterior px",front,"front control px",control,"excess px",excess)
        precondition(raw<40 && sight<12 && recovered<8 && scaleError<0.15 && miss<17 && front<15 && excess<1)
    }
}

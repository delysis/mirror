import Foundation
import simd

// A hand reaches toward the Mac while the phone looks across the arm.
// Reconstruct both projections in shoulder-centred atlas units before
// checking the independent optical corrections sent to Metal.
func checkPairedReach() {
    typealias P=CameraPoint
    let chest=P(0,-77,1315),center=V2(640,306)
    var worst:Float=0,near:Float=10,side:Float=0
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1
        let name=i==0 ? "right_":"left_"
        let elbow=P(sign*212,-69,1040),wrist=EndAtlas.wrist[i]
        let extended=P(sign*118,-16,-465),bent=P(sign*189,87,-259)
        let fan=EndAtlas.hand[i]
        let finger=simd_normalize(fan[2][1]-wrist)
        let across=fan[1][1]-fan[4][1]
        let lateral=simd_normalize(across-finger*simd_dot(across,finger))
        func observe(_ angle:Float,_ k:Float,_ distance:Float,_ tick:Int,_ visible:Bool)->(Rig,PoseFrame) {
            let q=simd_quatf(angle:-angle,axis:P(0,1,0))
            func project(_ p:P)->V2 {
                let v=q.act(p)
                return center+V2(v.x,v.y)*(k*distance/(distance+v.z))
            }
            var joints=[String:Landmark]()
            func mark(_ key:String,_ p:P) {
                let v=project(p)
                joints[key]=Landmark(x:Double(v.x)/1280,y:Double(v.y)/720,confidence:0.98)
            }
            mark("right_shoulder",P(-160,0,0));mark("left_shoulder",P(160,0,0))
            mark("right_hip",P(-87,504,0));mark("left_hip",P(87,504,0))
            mark(name+"elbow",bent);mark(name+"wrist",extended)
            var ends=ExtremityPose()
            if visible {
                // Rotate the palm 45° so both lenses can see the knuckles.
                var points:[V2?]=[project(extended)]
                for digit in fan {
                    for joint in digit.suffix(4) {
                        let w=simd_dot(joint-wrist,lateral)/sqrt(2)
                        let h=simd_dot(joint-wrist,finger)
                        points.append(project(extended+P(-sign*w,-h,w)))
                    }
                }
                ends.hands[i] = .init(points:points)
            }
            let frame=PoseFrame(pixelBuffer:ScanChecks.base,time:Double(tick)/30,personCount:1,
                                joints:joints,extremities:ends)
            let map=PoseMap(frameSize:V2(1280,720),joints:joints,extremities:ends)
            let projection=Projection(origin:center,right:V2(k,0),down:V2(0,k))
            return (Rig(projection,map:map,trim:Trim(),plate:.bones,yaw:angle),frame)
        }
        for offset:Float in [-.pi/2,.pi/2] {
            var previous:SharedBody?
            for tick in 0...5 {
                let visible=tick != 5
                let (a,front)=observe(0,0.78,1200,tick,visible)
                let (b,other)=observe(offset,0.43,2400,tick,true)
                guard let model=SharedBody(a,b,front:front,other:other,frontBody:true,sideBody:true,
                                           offset:offset,head:nil,plate:.bones,shape:nil,headFactor:1,
                                           trim:Trim(),previous:previous) else {fatalError("Reach lost shared body")}
                previous=model
                let m=model.view(phone:false),p=model.view(phone:true)
                precondition(m.scale==a.scale && p.scale==b.scale)
                func canonical(_ r:Rig,_ angle:Float,_ id:Int,_ point:P)->P {
                    let bone=r.transforms[id+i]
                    precondition(bone.active)
                    let relative=bone.camera(point,r.scale)-r.transforms[0].camera(chest,r.scale)
                    return simd_quatf(angle:angle,axis:P(0,1,0)).act(relative/r.scale)
                }
                for (group,ref) in [(10,elbow),(12,wrist)] {
                    let position=canonical(m,0,group,ref)
                    for (rig,yaw) in [(m,Float.zero),(p,offset)] {
                        for id in [group,group+2] {
                            let gap=simd_distance(position,canonical(rig,yaw,id,ref))
                            precondition(gap<0.02,"Projected cameras disagree at joint \(id+i)")
                            worst=max(worst,gap)
                        }
                    }
                    if group==12 {precondition(position.z < -370 && sign*position.x>0,"Lost forward reach")}
                }
                let mac=m.reach[i],phone=p.reach[i]
                for v in [mac,phone] {
                    for gain in [v.x,v.y,v.z] {precondition((0.5...3.5).contains(gain),"Invalid reach multiplier")}
                }
                if tick==4 {
                    near=min(near,mac.z);side=max(side,phone.z)
                    precondition(mac.z>1.4 && mac.x>1 && mac.y>mac.x,"Near palm lost its optical scale")
                    precondition(abs(phone.z-1)<0.20 && abs(phone.y-1)<0.20,"Mac magnified the profile")
                    for (rig,frame) in [(m,front),(p,other)] {
                        let palm=rig.transforms[14+i],knuckle=fan[2][1]
                        let base=palm.point(wrist.x,wrist.z,y:wrist.y)
                        let end=palm.point(knuckle.x,knuckle.z,y:knuckle.y)
                        let points=frame.extremities.hands[i]!.points
                        let measured=simd_distance(points[0]!,points[9]!)
                        let pixels=simd_distance(base,end)*rig.reach[i].z
                        precondition(abs(pixels/measured-1)<0.16,"Palm lost or doubled magnification")
                    }
                }
            }
        }
    }
    print("PASS paired reach • peak anchor gap",worst,"Mac minimum",near,"phone maximum",side)
}

import Foundation
import simd

// A known, continuously moving rig independent of the fitting code.
// Compile with -D PRIOR against v3 for a paired measurement of the old fit.
@main enum ChainChecks {
    typealias P=SIMD3<Float>
    static var count=0
    static func check(_ good:Bool,_ message:String) {
        precondition(good,message)
        count+=1
    }
    #if !PRIOR
    // Move the lumbar contour posteriorly without changing either anchor.
    // Test both camera sides, symmetric clothing and a merged forearm.
    static func profileBack() {
        let size=V2(640,800), origin=V2(320,140)
        let q=Projection(origin:origin,right:V2(1,0),down:V2(0,1))
        for sign:Float in [-1,1] {
            func solve(_ shift:Float?,padding:Float=0,arm:Bool=false,angle:Float=1.55)->Rig {
                let yaw=sign*angle
                var map=PoseMap(frameSize:size,joints:[:])
                map.trunk=Trunk(center:origin+V2(0,504),chestRoll:0,chestYaw:yaw,pitch:0,
                                hipRoll:0,hipYaw:yaw,hipScale:1,waist:0,spineLength:504,
                                depth:[],support:1)
                if arm {
                    map.joints["left_elbow"]=Landmark(x:Double((320-148*sign)/640),y:0.30,confidence:0.9)
                    map.joints["left_wrist"]=Landmark(x:Double((320-104*sign)/640),y:0.64,confidence:0.9)
                }
                guard let shift else {return Rig(q,map:map,trim:Trim(),plate:.back,yaw:yaw)}
                var bytes=[UInt8](repeating:0,count:640*800)
                for y in 100..<700 {
                    let dy=Float(y-390)
                    let rear=92-0.18*dy+shift+padding
                    let front=138-0.10*dy-shift+padding
                    let a=Int(320-sign*rear),b=Int(320+sign*front)
                    for x in min(a,b)...max(a,b) {bytes[y*640+x]=255}
                }
                return bytes.withUnsafeBufferPointer { pixels in
                    let mask=Silhouette(data:pixels.baseAddress!,width:640,height:800,row:640,scale:V2(1,1))
                    return Rig(q,map:map,trim:Trim(),plate:.back,yaw:yaw,mask:mask)
                }
            }
            func at(_ rig:Rig,_ i:Int)->P {rig.transforms[105+i].camera(Rig.discs[i],1)}
            let base=solve(nil),fit=solve(40)
            let posterior=(at(base,20).x-at(fit,20).x)*sign
            print("Profile",sign,"lumbar correction at 320 px span",posterior)
            check((10...30).contains(posterior),"profile lumbar correction direction or magnitude")
            for i in [7,24] {check(simd_distance(at(base,i),at(fit,i))<0.006,"back contour displaced anchor")}
            for i in 7...24 {
                let next=fit.transforms[i==24 ? 130:106+i].camera(Rig.discs[i],1)
                check(simd_distance(at(fit,i),next)<0.006,"back constraint split a disc")
            }
            for other in [solve(0),solve(0,padding:22),solve(40,arm:true)] {
                check(simd_distance(at(other,20),at(base,20))<1,"clothing or arm pulled lumbar spine")
            }
            check(simd_distance(at(solve(nil,angle:0),20),at(solve(40,angle:0),20))<0.01,
                  "profile correction leaked into frontal view")
        }
    }

    // Counter-rotated pelvis held still. Simulate a 10 Hz estimate arriving
    // three video frames late, then two periods with only 2D information.
    static func intermittentDepth() {
        let size=V2(1280,960), origin=V2(621,216), pelvis=origin+V2(11,378)
        let projection=Projection(origin:origin,right:V2(0.75,0),down:(pelvis-origin)/504)
        for side:Float in [-1,1] {
            let yaw=0.50*side, twist = -0.69*side
            let hips=V2(87*0.75*cos(twist),0)
            var motion=Motion()
            var sample:SpatialPose?
            var peak:Float=0, jump:Float=0, prior:Float?
            for frame in 0..<100 {
                let now=Double(frame)/30
                let missing=(24...36).contains(frame) || (69...72).contains(frame)
                if frame%3==0 && !missing {
                    sample=SpatialPose(shoulders:origin,hips:pelvis,spine:(origin+pelvis)/2,
                                       torsoYaw:yaw,pelvisYaw:twist,pitch:0,roll:0,pelvisRoll:0,
                                       span:240,length:378,quality:0.78,time:now-0.10)
                }
                var marks=[String:Landmark]()
                for (name,point) in [("left_hip",pelvis+hips),("right_hip",pelvis-hips)] {
                    if frame>=69 && frame<=72 && name=="right_hip" {continue}
                    marks[name]=Landmark(x:Double(point.x/size.x),y:Double(point.y/size.y),confidence:0.96)
                }
                let map=PoseMap(frameSize:size,joints:marks)
                let state=motion.update(map,projection,yaw:yaw,time:now,mask:nil,shape:nil,
                                        spatial:missing ? nil:sample,raw:marks)
                if let prior {jump=max(jump,abs(prior-state.hipYaw))}
                prior=state.hipYaw
                peak=max(peak,abs(twist-state.hipYaw))
            }
            print("Delayed and interrupted depth, peak yaw error",peak*180/Float.pi,
                  "peak change per frame",jump*180/Float.pi)
            check(peak<0.23 && jump<0.095,"Transient loss of depth reversed a stationary twist")
        }
    }
    #endif
    enum Input { case planar, ideal, delayed }
    static func main() throws {
        try replay(.planar)
        #if !PRIOR
        try replay(.ideal)
        try replay(.delayed)
        intermittentDepth()
        profileBack()
        print("PASS",count,"connected spine and pelvis checks")
        #endif
    }
    static func replay(_ mode:Input) throws {
        let json=try Data(contentsOf:URL(fileURLWithPath:"Resources/parts.json"))
        struct Record:Decodable {let pivot,tip:[Float]}
        let parts=try JSONDecoder().decode([Record].self,from:json)
        let points=[P(parts[106].tip)]+(106...129).map{P(parts[$0].pivot)}
        var separation=[Float](), hipError=[Float](), twistError=[Float]()
        var changes=[Float](), lastCenter:V2?
        var worstAttachment:Float=0, worstLongitudinal:Float=0
        let size=V2(1344,1344)
        let width:Float=241,k=width/320
        #if !PRIOR
        var motion=Motion()
        var samples=[SpatialPose]()
        #endif
        for frame in 0..<240 {
            let time=Float(frame)/30,angle=time*1.59
            let pitch=0.37*sin(angle*0.51)
            let yaw=0.43*sin(angle*0.77)
            let pelvisYaw = -0.75*sin(angle*0.77)
            let slope=0.24*sin(angle*0.97)
            let roll=0.18*cos(angle)
            let origin=V2(658+32*sin(time*0.5),279+9*cos(time*1.3))
            let center=origin+V2(48*cos(angle*0.85),504*k*cos(pitch))
            let across=V2(cos(slope),sin(slope))
            let pair=across*(174*k*cos(pelvisYaw))
            let left=center+pair*0.5, right=center-pair*0.5
            var marks=[String:Landmark]()
            func mark(_ name:String,_ point:V2) {
                marks[name]=Landmark(x:Double(point.x/size.x),y:Double(point.y/size.y),confidence:0.96)
            }
            if !(58...61).contains(frame) && !(140...143).contains(frame) {mark("left_hip",left)}
            if !(140...143).contains(frame) {mark("right_hip",right)}
            for i in 0...1 {
                let name=i==0 ? "right_":"left_",side:Float=i==0 ? -1:1
                let h=i==0 ? right:left
                let knee=h+V2(6*side,308-170*max(0,sin(angle+side)))
                mark(name+"knee",knee)
                mark(name+"ankle",knee+V2(-22*side,278))
            }
            let p=Projection(origin:origin,right:k*V2(cos(roll),sin(roll)),down:(center-origin)/504)
            let eyes=origin+V2(34*sin(angle*1.32),-201*k)
            let face=FaceFit(leftEye:eyes+V2(29*k,0),rightEye:eyes-V2(29*k,0),chin:eyes+V2(0,96*k),yaw:0.48*sin(angle),pitch:0)
            var m=PoseMap(frameSize:size,joints:marks,face:face)
            #if !PRIOR
            let bend=V2(19*sin(time*1.22),0)
            let volume=SpatialPose(shoulders:origin,hips:center,spine:(origin+center)/2+bend,
                                   torsoYaw:yaw,pelvisYaw:pelvisYaw,pitch:pitch,roll:roll,pelvisRoll:slope,
                                   span:width,length:k*504,quality:0.90,time:Double(time))
            let gap=(140...143).contains(frame)
            var sample:SpatialPose?
            switch mode {
            case .planar: break
            case .ideal: sample=volume
            case .delayed:
                // A 10 Hz source, 100–167 ms old, with deterministic noise
                // and two outages. The camera still supplies current 2D hips.
                samples.append(volume)
                if frame>=3 && !(40...49).contains(frame) && !(133...143).contains(frame) {
                    let n=(frame/3-1)*3
                    var s=samples[n]
                    let phase=Float(n)*0.23
                    s.pelvisYaw += sin(phase)*0.095
                    s.torsoYaw += cos(phase*1.4)*0.081
                    s.pitch += sin(phase*0.8)*0.055
                    s.pelvisRoll += cos(phase*0.9)*0.070
                    s.quality=0.72
                    sample=s
                }
            }
            m.trunk=motion.update(m,p,yaw:yaw,time:Double(time),mask:nil,shape:nil,
                                  spatial:gap ? nil:sample,raw:marks)
            #endif
            let rig=Rig(p,map:m,trim:Trim(),plate:.whole,yaw:yaw)
            let b=rig.transforms
            func xy(_ id:Int,_ point:P)->V2 {b[id].point(point.x,point.z,y:point.y)}
            let pelvis=xy(130,P(0,-80,811))
            if let lastCenter {changes.append(simd_distance(pelvis,lastCenter))}
            lastCenter=pelvis
            for i in 0...24 {
                let high=i==0 ? 1:105+i
                let low=i==24 ? 130:106+i
                separation.append(simd_distance(xy(high,points[i]),xy(low,points[i])))
                #if !PRIOR
                let d=simd_distance(b[high].camera(points[i],k),b[low].camera(points[i],k))
                check(d<0.006,"Disconnected disc or atlas interface")
                if i>0 {
                    let distance=simd_distance(b[high].camera(points[i-1],k),b[high].camera(points[i],k))
                    let expected=k*simd_distance(points[i-1],points[i])
                    if i>7 {worstLongitudinal=max(worstLongitudinal,abs(distance/expected-1))}
                }
                #endif
            }
            for i in 0...1 {
                let h=P(parts[16+i].pivot),knee=P(parts[16+i].tip)
                hipError.append(simd_distance(xy(130,h),i==0 ? right:left))
                worstAttachment=max(worstAttachment,simd_distance(xy(130,h),xy(16+i,h)))
                worstAttachment=max(worstAttachment,simd_distance(xy(16+i,knee),xy(18+i,knee)))
                #if !PRIOR
                check(simd_distance(b[130].camera(h,k),b[16+i].camera(h,k))<0.004,"Femoral head")
                check(simd_distance(b[16+i].camera(knee,k),b[18+i].camera(knee,k))<0.004,"Knee")
                #endif
            }
            let estimate=atan2(-b[130].depth.x,simd_length(b[130].dx)/k)
            twistError.append(abs(estimate-pelvisYaw)*180 / .pi)
        }
        func mean(_ values:[Float])->Float {values.reduce(0,+)/Float(values.count)}
        print(mode,"240-frame replay, 241px shoulder span. Joint gap peak",separation.max()!,
              "hip error mean",mean(hipError),"yaw error degrees mean",mean(twistError),
              "maximum frame motion",changes.max()!,"lower-limb gap",worstAttachment,
              "maximum thoracolumbar segment scale change",worstLongitudinal)
        #if !PRIOR
        check(mean(hipError)<6.5,"hip target accuracy")
        if mode != .planar {check(mean(twistError)<13,"counter-rotation error")}
        check(changes.max()!<16,"pelvis continuity")
        check(worstLongitudinal<0.27,"excessive spinal stretch")
        check(worstAttachment<0.005,"leg attachment")
        #endif
    }
}

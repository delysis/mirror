import Foundation
import simd

// Hold a deep forward hinge while the front view can see just the face.
// The profile shoulder-to-hip vector measures forward bend, not lateral roll.
func checkHinge() {
    checkObliqueHinge()
    checkBentAbduction()
    checkProjectedHipSpan()
    checkCroppedKnee()
    checkHingeBranch(87,scenario:.handoff)
    checkHingeBranch(87,scenario:.lagging)
    for halfWidth:Float in [78.3,87,95.7] {
        checkHingeBranch(halfWidth)
    }
    print("PASS hinge recovery at three hip widths, holds, biased hips and both camera sides")
    for sign:Float in [-1,1] {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.guides=true
        let front=ScanChecks.fixture(yaw:0,shoulders:142),span:Float=105
        let side=ScanChecks.fixture(yaw:sign * .pi/2,shoulders:span)
        let pivot=V2(640,153+1.5*span)
        var tick=0
        func step(_ pitch:Float=0,missing:Bool=false,corrupt:Bool=false) {
            tick+=1
            let t=Double(tick)/30
            let theta=sign*pitch
            var joints=side.joints
            if missing || pitch != 0 {
                joints.removeAll()
                for name in ["right_shoulder","left_shoulder","left_hip","right_hip"] {
                    let j=side.joints[name]!
                    let d=V2(Float(j.x)*1280,Float(j.y)*720)-pivot
                    var point=pivot+d*cos(theta)+perpendicular(d)*sin(theta)
                    // Fabricate a broad, displaced shoulder line along the
                    // spine while the other detector sees only the eyes.
                    if corrupt && name.hasSuffix("shoulder") {
                        point+=span*V2(name.hasPrefix("left") ? 0.36:-0.36,0.48)
                    }
                    joints[name]=Landmark(x:Double(point.x)/1280,y:Double(point.y)/720,confidence:0.96)
                }
            }
            phone.accept(PoseFrame(pixelBuffer:side.pixelBuffer,time:t-0.01,personCount:1,joints:joints,
                                   mask:missing ? nil:side.mask,face:missing ? nil:side.face,head:missing ? nil:side.head))
            mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,
                        joints:missing ? front.joints.filter{$0.key.hasSuffix("eye")}:front.joints,
                        mask:front.mask,face:front.face,head:front.head))
        }
        for _ in 0..<18 {step()}
        mac.calibrate()
        for _ in 0..<55 {step()}
        precondition(mac.calibrated && mac.stanceReading.relative)
        let target:Float=62 * .pi/180
        var sideways:Float=0,deep:Float=0,held=0
        for n in 1...95 {
            let angle=target*max(0,min(1,Float(min(n,81-n))/25))
            step(angle,missing:n<=80)
            if mac.guideReading?.holding==true {held+=1}
            guard let profile=phone.exposure(using:mac).rig else {fatalError("Lost profile")}
            let q=profile.transforms[0].orientation(profile.scale)
            let axis=simd_quatf(angle:sign * .pi/2,axis:CameraPoint(0,1,0)).act(q.act(CameraPoint(0,0,1)))
            sideways=max(sideways,abs(axis.x))
            if n==53 {deep=atan2(-axis.z,-axis.y)}
            if n==95 {precondition(-axis.y>0.99,"Stuck after profile hinge")}
        }
        print("Profile hinge",sign,"holding frames",held,"max lateral",sideways,"pitch",deep)
        precondition(held>=30 && sideways<0.05 && abs(deep-target)<0.06,
                     "Profile bend became front roll when the front body went missing")
        var twist:Float=0,bend:Float=0
        for n in 1...95 {
            let angle=target*max(0,min(1,Float(min(n,81-n))/25))
            step(angle,missing:n<=80,corrupt:(35...50).contains(n))
            guard let profile=phone.exposure(using:mac).rig else {fatalError("Lost profile during conflict")}
            let undo=simd_quatf(angle:sign * .pi/2,axis:CameraPoint(0,1,0))
            let q=undo*profile.transforms[0].orientation(profile.scale)
            let axis=q.act(CameraPoint(0,0,1))
            if (32...55).contains(n) {
                twist=max(twist,acos(clipped(q.act(CameraPoint(1,0,0)).x,-1,1)))
                bend=max(bend,abs(atan2(-axis.z,-axis.y)-target))
            }
            if n==95 {precondition(-axis.y>0.99,"Stuck after bad shoulders")}
        }
        print("Conflicting profile",sign,"twist and bend error degrees",twist*180/Float.pi,bend*180/Float.pi)
        precondition(twist<0.25 && bend<0.25,"A bad profile line twisted the chest")
    }
}

private enum HingeScenario {case ambiguous,handoff,lagging}

// In the off-centre case, a deep bend and upright stance project to
// identical hip midpoints. The handoff cases have no prior paired hip
// span. The Mac first sees the hips after the side view loses them.
private func checkHingeBranch(_ halfWidth:Float,scenario:HingeScenario = .ambiguous) {
    let ambiguous=scenario == .ambiguous,lagging=scenario == .lagging
    let focal:Float=ambiguous ? 500:900,scale=focal/2600
    // On a shorter build a 25% stale overestimate of scale would
    // admit only deep bends even after the subject stands upright.
    let length:Float=lagging ? 0.92*504:504
    let frontScale=lagging ? 0.80*scale:scale
    let slope:Float=ambiguous ? 0.45:0
    let angle:Float=ambiguous ? 2*atan(slope):(lagging ? 0.82:1.35)
    let center=V2(640,360),size=V2(1280,720)
    let top=center-V2(0,focal*slope+length*frontScale)
    let optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
    for sign:Float in [-1,1] {
        let offset=sign*Float.pi/2
        func camera(_ phone:Bool)->Rig {
            let p=Projection(origin:phone ? center:top,right:V2(scale,0),down:V2(0,scale))
            return Rig(p,map:nil,trim:Trim(),plate:.bones,yaw:phone ? offset:0,monocular:false)
        }
        let main=camera(false),side=camera(true)
        // Keep the clean controls and a 10% narrow reading after straightening.
        // Each biased Mac exposure spans three phone ticks. A single weak or
        // missing hip just before that burst must not erase the clean history.
        enum Gap {case none,weak,missing}
        let cases:[(held:Bool,bias:Float,burst:Float,gap:Gap)]=ambiguous ? [
            (true,1,1,.none),(false,1,1,.none),(false,0.9,1,.none),
            (true,1,0.86,.none),(false,0.9,1.06,.none),
            (true,1,0.86,.missing),(false,0.9,1.06,.weak)
        ]:[(!lagging,1,1,.none)]
        for (held,bias,burst,gap) in cases {
            var previous:SharedBody?
            var worst:Float=0
            for tick in 0...89 {
                // Lose both feeds briefly during the return, then retain
                // frontal hips while the profile is cropped for two seconds.
                if scenario != .handoff && (21...28).contains(tick) {continue}
                let paired=tick<=20
                let pitch:Float=paired || held ? angle:0
                func frame(_ phone:Bool)->PoseFrame {
                    let repeated=paired && !phone && burst != 1 && tick>=15
                    let time=Double(repeated ? tick-tick%3:tick)/30
                    let gain=repeated ? burst:(paired ? 1:bias)
                    var joints=[String:Landmark]()
                    for s:Float in [-1,1] {
                        let key=s<0 ? "right_":"left_"
                        func mark(_ name:String,_ x:Float,_ y:Float,_ z:Float) {
                            let p=phone ? V2(-sign*z,y):V2(x,y)
                            let d=phone ? sign*x:z
                            let origin=phone ? center:top
                            let k=phone ? scale:frontScale
                            let pixel=center+(origin-center+p*k)/(1+d*k/focal)
                            let uv=pixel/size
                            let affected = !phone && tick==14 && s<0 && name=="hip"
                            if affected && gap == .missing {return}
                            let confidence:Double=affected && gap == .weak ? 0.42:0.96
                            joints[key+name]=Landmark(x:Double(uv.x),y:Double(uv.y),confidence:confidence)
                        }
                        mark("shoulder",s*160,0,0)
                        // Leave a single blind exposure at the handoff.
                        let hips=phone ? paired:(ambiguous || tick>21)
                        if hips {
                            mark("hip",s*halfWidth*gain,length*cos(pitch),length*sin(pitch))
                        }
                    }
                    return PoseFrame(pixelBuffer:ScanChecks.base,time:time,personCount:1,joints:joints,optics:optics)
                }
                guard let body=SharedBody(main,side,front:frame(false),other:frame(true),
                    macSource:.measured,phoneSource:paired ? .measured:.held,offset:offset,head:nil,plate:.bones,
                    shape:nil,headFactor:1,trim:Trim(),previous:previous) else {fatalError("Lost hinge")}
                previous=body
                let rig=body.view(phone:false)
                let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(0,0,1))
                let error=abs(atan2(-axis.z,-axis.y)-pitch)
                if tick==20 {precondition(error<0.04,"Profile did not seed the forward bend")}
                if tick>=59 {worst=max(worst,error)}
            }
            let limit:Float=ambiguous ? 10*Float.pi/180:0.06
            precondition(worst<limit,"Lost held bend or remained bent after straightening")
        }
    }
}

// Project two shoulders and just the near hip through a pinhole lens.
// The profile is far off axis, and a lagging fit at 58% scale makes its
// apparent shoulder span and torso length both exceed the old limits.
private func checkObliqueHinge() {
    let center=V2(640,360),size=center*2,focal:Float=900,range:Float=2600
    let pitch:Float = .pi/3, k=focal/range
    enum Input:CaseIterable {case measured,bridged,late,stale,unscaled,weak,rolled,reversed,across,upright}
    for sign:Float in [-1,1] {
        let offset=sign*Float.pi/2
        let top=center-V2(sign*0.4*focal,0)
        func camera(_ phone:Bool)->Rig {
            let scale=phone ? 0.58*k:k
            let p=Projection(origin:phone ? top:center,right:V2(scale,0),down:V2(0,scale))
            return Rig(p,map:nil,trim:Trim(),plate:.bones,yaw:phone ? offset:0,monocular:false)
        }
        for input in Input.allCases {
            func frame(_ phone:Bool)->PoseFrame {
                var joints=[String:Landmark]()
                for s:Float in [-1,1] {
                    let key=s<0 ? "right_":"left_"
                    let x=s*160
                    var p=phone ? center+(top-center)/(1+sign*x/range):center+V2(x*k,0)
                    if !phone && input == .rolled {p.y+=0.4*x*k}
                    if !phone && input == .reversed {p.x=center.x-x*k}
                    if phone && input == .across {p.x+=x*k}
                    let c:Double=phone && input == .weak ? 0.42:0.96
                    joints[key+"shoulder"]=Landmark(x:Double(p.x/size.x),y:Double(p.y/size.y),confidence:c)
                    if !phone && input == .upright {
                        let hip=(center+V2(s*87,504)*k)/size
                        joints[key+"hip"]=Landmark(x:Double(hip.x),y:Double(hip.y),confidence:0.96)
                    }
                    if phone && s == -sign {
                        let d=V2(-sign*sin(pitch),cos(pitch))*504*k
                        let hip=(center+((top-center)+d)/(1+sign*s*87/range))/size
                        joints[key+"hip"]=Landmark(x:Double(hip.x),y:Double(hip.y),confidence:0.96)
                    }
                }
                var optics=CameraOptics(focal:V2(repeating:focal),center:center,size:size)!
                if phone && input == .stale {optics.inferredAt=0}
                return PoseFrame(pixelBuffer:ScanChecks.base,time:phone && input == .late ? 0.8:1,
                                 personCount:1,joints:joints,optics:input == .unscaled ? nil:optics)
            }
            guard let body=SharedBody(camera(false),camera(true),front:frame(false),other:frame(true),
                macSource:.measured,phoneSource:input == .measured ? .measured:.held,offset:offset,head:nil,plate:.bones,
                shape:nil,headFactor:1,trim:Trim(),previous:nil) else {fatalError("Lost frontal rig")}
            let rig=body.view(phone:false)
            let axis=rig.transforms[0].orientation(rig.scale).act(CameraPoint(0,0,1))
            let expected:Float=input == .measured || input == .bridged ? pitch:0
            precondition(abs(atan2(-axis.z,-axis.y)-expected)<0.09,
                         "Unexpected oblique pitch \(input) \(sign) \(axis)")
        }
    }
}

// Stay bent, raise the far foot sideways twice, then turn the pelvis
// with both feet planted and shoulders fixed. On the second excursion
// only the frontal detector sees the moving knee and ankle.
func checkBentAbduction() {
    typealias H=HathaChecks
    let neutral=H.sequence()[0],bent=H.Pose("Bent",730,155,78,8)
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1
        let front=H.Lens(yaw:0,range:2600),side=H.Lens(yaw:sign * .pi/2,range:2600)
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        var lateral=V2.zero,twist:Float=0
        for tick in -65...162 {
            let pose=neutral.blend(bent,clipped(Float(tick)/25,0,1))
            var model=H.mannequin(pose)
            let t=max(0,tick-30),phase=min(t/44,2)
            let wave=0.5-0.5*cos(Float(t%44) * .pi/22)
            let yaw:Float=phase==2 ? sign*24*wave:0
            let pelvis=(model[6]+model[7])*0.5
            let turn=simd_quatf(angle:yaw*H.rad,axis:H.P(0,1,0))
            for j in 0...1 {
                model[6+j]=pelvis+turn.act(model[6+j]-pelvis)
                var foot=model[10+j]
                if j==i && phase<2 {foot+=H.P(sign*240,-60,0)*wave}
                (model[8+j],model[10+j])=H.limb(model[6+j],foot,437,377,1)
                precondition(simd_distance(foot,model[10+j])<0.01)
            }
            func observe(_ lens:H.Lens)->PoseFrame {
                let f=lens.frame(model,Double(tick+66)/20,pose.hinge,false)
                var joints=f.joints
                if phase==1 && lens.yaw != 0 {
                    joints[H.names[8+i]]=nil
                    joints[H.names[10+i]]=nil
                }
                let optics=CameraOptics(focal:V2(repeating:lens.focal),center:lens.principal,size:V2(1280,720))
                return PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:joints,
                                 mask:f.mask,face:f.face,head:f.head,optics:optics)
            }
            phone.accept(observe(side))
            mac.accept(observe(front))
            if tick == -50 {mac.calibrate()}
            guard tick>=30 else {continue}
            precondition(mac.calibrated)
            let pair=HathaGeometry.audit(front,mac.exposure.rig,side,phone.exposure(using:mac).rig,truth:model)
            for view in [pair.mac,pair.phone] {
                let p=view.relative
                guard let a=p[10+i],let b=p[11-i],let r=p[6],let l=p[7] else {fatalError("Lost bent leg")}
                // The chest stays at x=0. Score both the outward and return paths.
                lateral=simd_max(lateral,V2(abs(a.x-model[10+i].x),abs(b.x-model[11-i].x)))
                let aligned=simd_dot(simd_normalize(l-r),simd_normalize(model[7]-model[6]))
                twist=max(twist,acos(clipped(aligned,-1,1))/H.rad)
            }
        }
        print("Bent abduction",i,"moving and planted ankle x error mm",lateral,"hip axis error deg",twist)
        precondition(lateral.max()<24 && twist<12,"Lost measured sideways motion or pelvic turn")
    }
}

// A nominal-length horizontal side chord can be a bad observation.
// The upright front view vetoes it, but a real fold shortens the span.
private func checkProjectedHipSpan() {
    let widths=V2(320,320),ratio:Float=1.575,focal:Float=910
    let optics=CameraOptics(focal:V2(repeating:focal),center:V2(640,360),size:V2(1280,720))!
    func axes(_ delta:V2,_ width:Float)->BodyAxes {
        var points=[String:Landmark]()
        for side:Float in [-1,1] {
            let key=side<0 ? "right_":"left_"
            let shoulder=V2(640+0.5*side*width,360-0.5*delta.y)
            let hip=V2(640+0.27*side*width,360+0.5*delta.y)+V2(delta.x,0)
            for (part,p) in [("shoulder",shoulder),("hip",hip)] {
                points[key+part]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.96)
            }
        }
        return BodyAxes(PoseFrame(pixelBuffer:ScanChecks.base,time:1,personCount:1,joints:points,optics:optics))
    }
    let length=ratio*widths.x
    for sign:Float in [-1,1] {
        let side=axes(V2(-sign*length,0),0)
        func spans(_ height:Float)->V2 {
            axes(V2(0,height),widths.x).hipSpans(widths,profile:side,offset:sign * .pi/2,ratio:ratio)
        }
        precondition(spans(length)==widths)
        precondition(simd_distance(spans(0),V2(widths.x*focal/(focal+length),widths.y))<0.01)
    }
}

// A held frontal torso puts the local ankle above its hip while the
// actual Mac rays still put it below. The phone sees only the trunk.
// The Mac constrains direction. With both knee detections gone, it
// cannot distinguish the existing right angle from a straight leg.
private func checkCroppedKnee() {
    typealias P=CameraPoint
    let center=V2(640,360),focal=V2(repeating:900),size=center*2
    let optics=CameraOptics(focal:focal,center:center,size:size)!
    let lens=PairedProjection.Lens(anchor:center,principal:center,focal:focal,scale:0.36)
    for i in 0...1 {
        let sign:Float=i==0 ? -1:1, name=i==0 ? "right_":"left_"
        let hip=P(87*sign,-80,811),knee=P(73*sign,-82,374),ankle=EndAtlas.ankle[i]
        let q=Bone.rotation(0,0,0),h=P(87*sign,110,490)
        let k=h+P(0,simd_distance(hip,knee),0),f=k+P(0,0,simd_distance(knee,ankle))
        var base=Rig(scale:1)
        base.transforms[0]=Bone.basis(Bone.rotation(0,0,-1.35),P(repeating:1),
            pivot:P(0,-77,1315),target:.zero,scale:1)
        base.transforms[130]=Bone.basis(q,P(repeating:1),pivot:hip,target:h,scale:1)
        var prior=base,held=base
        prior.transforms[16+i]=Bone.link(hip,knee,h,k,basis:q,width:1,scale:1)
        prior.transforms[18+i]=Bone.link(knee,ankle,k,f,basis:q,width:1,scale:1)
        held.transforms[18+i]=Bone.basis(q,P(repeating:1),pivot:ankle,target:h-P(0,140,0),scale:1)
        func mark(_ p:P)->Landmark {
            let d=p-h
            let pixel=center+focal*(V2(sign*500,0)+V2(d.x,d.y))/(2500+d.z)
            return Landmark(x:Double(pixel.x/size.x),y:Double(pixel.y/size.y),confidence:0.96)
        }
        // Swing through 18 degrees and back at constant flexion. Simply
        // freezing the leg would miss the ankle by over 170 mm.
        for tick in 1...20 {
            let angle = -Float.pi*Float(min(tick,20-tick))/100
            let swing=simd_quatf(angle:angle,axis:P(1,0,0))
            let joint=h+swing.act(k-h),foot=h+swing.act(f-h)
            let t=Double(tick)/30
            let mac=PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,
                joints:[name+"hip":mark(h),name+"ankle":mark(foot)],optics:optics)
            let phone=PoseFrame(pixelBuffer:ScanChecks.base,time:t,personCount:1,joints:[:],optics:optics)
            var next=base
            next.mergeLimbs(held,base,offset:sign * .pi/2,front:mac,side:phone,
                             previous:prior,dt:1.0/30,single:(true,lens))
            let thigh=next.transforms[16+i],shin=next.transforms[18+i]
            precondition(thigh.active && shin.active)
            let a=thigh.camera(knee,1),b=shin.camera(ankle,1)
            precondition(simd_distance(a,shin.camera(knee,1))<0.01 &&
                         simd_distance(a,joint)<1 && simd_distance(b,foot)<1,
                         "An observed ankle direction erased hidden knee flexion")
            prior=next
        }
    }
}

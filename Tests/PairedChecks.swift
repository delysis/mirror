import CoreVideo
import Foundation
import simd

/// Exercise the two real session filters without permission checks, camera
/// startup, saved preferences, or synthetic "already tracked" projections.
enum PairedChecks {
    // A quarter turn exchanges the roles of the two cameras. Inject only
    // image observations, then read the signed lateral axes used by Metal.
    private static func rotations(_ sign:Float,placement:Int=90,cropped:Bool=false) {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        mac.stance=true
        let rad=Float.pi/180
        let macSpan:Float=142,phoneSpan:Float=92
        // Reuse a view's synthetic matte when only the pelvis turns.
        var cache=[Int:PoseFrame]()
        var occludePhone:Bool?
        var upperOnly=false,emptyFront=false
        func frame(_ degrees:Int,_ hips:Int,phone:Bool,time:Double)->PoseFrame {
            let key=degrees+(phone ? 200:0)
            let offset=phone ? placement:0
            let span=phone ? phoneSpan:macSpan
            if cache[key]==nil {
                let yaw=sign*Float(degrees-offset)*rad
                cache[key]=ScanChecks.fixture(yaw:yaw,shoulders:span)
            }
            let f=cache[key]!
            var joints=f.joints
            if hips != degrees {
                let yaw=sign*Float(hips-offset)*rad
                let dx=Double(0.27*span*cos(yaw))/Double(f.width)
                for name in ["hip","knee","ankle"] {
                    for side in ["right_","left_"] {
                        let old=joints[side+name]!
                        joints[side+name]=Landmark(x:0.5+(side=="right_" ? -dx:dx),
                                                   y:old.y,confidence:old.confidence)
                    }
                }
            }
            if emptyFront && !phone {
                return PoseFrame(pixelBuffer:f.pixelBuffer,time:time,personCount:0,joints:[:])
            }
            if upperOnly && !phone {
                // The nose identifies the person, but only the shoulder pair
                // gives a width. No hip, root, leg, face fit or silhouette.
                let upper=joints.filter{$0.key.hasSuffix("_shoulder") || $0.key=="nose"}
                return PoseFrame(pixelBuffer:f.pixelBuffer,time:time,personCount:1,joints:upper)
            }
            if occludePhone==phone {
                joints.removeValue(forKey:"left_shoulder")
                joints.removeValue(forKey:"right_hip")
            }
            return PoseFrame(pixelBuffer:f.pixelBuffer,time:time,personCount:1,joints:joints,
                             mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
        }
        var tick=0,previous=(0,0)
        var maximum:Float=0
        var prior=[Int:(yaw:Float,width:Float)]()
        func step(_ chest:Int,_ hips:Int,check:Bool=true,settled:Bool=false) {
            let t=Double(tick)/30
            phone.accept(frame(previous.0,previous.1,phone:true,time:t-1.0/30))
            mac.accept(frame(chest,hips,phone:false,time:t))
            defer {tick+=1;previous=(chest,hips)}
            guard check else {return}
            let label="placement \(placement)°, turn \(sign), frame \(tick), chest \(chest)°, hips \(hips)°"
            precondition(mac.stanceReading.paired,"Lost paired evidence: "+label)
            func verify(_ rig:Rig?,_ span:Float,_ offset:Int,_ a:Int,_ b:Int) {
                let view=offset==0 ? "Mac":"iPhone"
                guard let rig else {fatalError("Missing \(view) rig: "+label)}
                precondition((0.78...1.22).contains(rig.scale*320/span),"\(view) scale: "+label)
                for (index,deg) in [(0,a),(130,b)] {
                    let bone=rig.transforms[index]
                    // Positive camera yaw takes anatomical +x away from
                    // the lens. depth uses the opposite sign to camera z.
                    let x=bone.dx.x,z = -bone.depth.x*rig.scale
                    let size=hypot(x,z)*320/span
                    let expected=sign*Float(deg-offset)
                    let actual=atan2(z,x)/rad
                    let detail="\(view) group \(index), wanted \(expected)°, got \(actual)°, size \(size): "+label
                    precondition(bone.active && (0.70...1.30).contains(size),detail)
                    precondition(abs(expected)<10 || expected*actual>0,detail)
                    let error=abs(actual-expected)
                    precondition(error<(settled ? 8:15),detail)
                    let key=offset*1000+index
                    if let last=prior[key] {
                        precondition(abs(last.yaw-actual)<8 && abs(last.width-size)<0.12,detail)
                    }
                    prior[key]=(actual,size)
                    maximum=max(maximum,error)
                }
            }
            verify(mac.exposure.rig,macSpan,0,chest,hips)
            verify(phone.exposure(using:mac).rig,phoneSpan,placement,previous.0,previous.1)
        }
        for _ in 0..<18 {step(0,0,check:false)}
        mac.calibrate()
        for _ in 0..<55 {step(0,0,check:false)}
        precondition(mac.calibrated && mac.stanceReading.relative)
        if cropped {
            var passed=true
            for cold in [false,true] {
                // Unfreezing clears motion history, retaining the scan and
                // camera separation. The first new front frame has no hips.
                if cold {mac.freeze();mac.freeze()}
                upperOnly=true
                var scale=V2.zero,chestError=V2.zero,hipError=V2.zero
                var rest=V2.zero,settled=V2.zero
                func sample(_ chest:Int,_ hips:Int,hold:Bool=false) {
                    let delayed=previous
                    step(chest,hips,check:false)
                    precondition(mac.stanceReading.paired)
                    func measure(_ rig:Rig?,_ i:Int,_ span:Float,_ chest:Int,_ hips:Int) {
                        guard let rig else {fatalError("Missing cropped rig")}
                        let offset=i==0 ? 0:placement
                        func error(_ index:Int,_ degrees:Int)->Float {
                            let bone=rig.transforms[index]
                            precondition(bone.active)
                            let yaw=atan2(-bone.depth.x*rig.scale,bone.dx.x)/rad
                            return abs(yaw-sign*Float(degrees-offset))
                        }
                        let k=rig.scale*320/span
                        if rest[i]==0 {rest[i]=k}
                        scale[i]=max(scale[i],abs(k/rest[i]-1))
                        let a=error(0,chest),b=error(130,hips)
                        chestError[i]=max(chestError[i],a)
                        hipError[i]=max(hipError[i],b)
                        if hold {settled[i]=max(settled[i],max(a,b))}
                    }
                    measure(mac.exposure.rig,0,macSpan,chest,hips)
                    measure(phone.exposure(using:mac).rig,1,phoneSpan,delayed.0,delayed.1)
                }
                for _ in 0..<12 {sample(0,0)}
                for angle in 1...42 {sample(angle,0)}
                for n in 0..<14 {sample(42,0,hold:n>=10)}
                // Now the phone alone observes a small turn of the pelvis.
                for hip in 1...14 {sample(42,hip)}
                for n in 0..<14 {sample(42,14,hold:n>=10)}
                print("Cropped Mac • sign",sign,"cold",cold,"Mac/iPhone drift",scale,
                      "max chest error",chestError,"hip error",hipError,"settled",settled)
                for i in 0...1 {
                    if scale[i]>0.10 || chestError[i]>12 || hipError[i]>12 || settled[i]>7 {passed=false}
                }
                upperOnly=false
                for _ in 0..<22 {step(0,0,check:false)}
            }
            precondition(passed,"Cropped paired turn lost scale or independent hip rotation")
            // Once the Mac goes blank, a live phone profile alone should
            // continue to turn the pelvis under stationary shoulders.
            mac.guides=true
            emptyFront=true
            for _ in 0..<24 {step(0,0,check:false)}
            func profile(_ hip:Int,held:Bool=false) {
                let expected=sign*Float(previous.1-placement)
                step(0,hip,check:false)
                precondition(mac.status=="Searching" && mac.activeFit==nil)
                guard let rig=phone.exposure(using:mac).rig,let guide=phone.guideReading,
                      !guide.linked,let hipYaw=guide.hips else {
                    fatalError("Missing independent phone pelvis or guide at \(expected)°")
                }
                func yaw(_ index:Int)->Float {
                    let bone=rig.transforms[index]
                    precondition(bone.active)
                    return atan2(-bone.depth.x*rig.scale,bone.dx.x)/rad
                }
                let pelvis=yaw(130),chest=yaw(0)
                precondition(rig.transforms[130].dz.y < -0.8*rig.scale,
                             "Phone-only pelvis lost its upright atlas basis")
                let error=max(abs(pelvis-expected),abs(hipYaw/rad-expected))
                precondition(abs(chest+sign*Float(placement))<8 && error<(held ? 7:14),
                             "Phone only: expected \(expected)°, got rig \(pelvis)°, guide \(hipYaw/rad)°, chest \(chest)°")
            }
            for hip in 0...20 {profile(hip)}
            for n in 0..<16 {profile(20,held:n>=12)}
            for hip in (-20...19).reversed() {profile(hip)}
            for n in 0..<16 {profile(-20,held:n>=12)}
            print("PASS independent phone profile • sign",sign)
            return
        }
        func hold(_ chest:Int,_ hips:Int) {
            for n in 0..<14 {step(chest,hips,settled:n>=10)}
        }
        for angle in 0...45 {step(angle,angle)}
        hold(45,45)
        // Hold the chest at the crossover while the pelvis twists each way.
        for hip in 46...69 {step(45,hip)}
        hold(45,69)
        for hip in (21...68).reversed() {step(45,hip)}
        hold(45,21)
        for hip in 22...45 {step(45,hip)}
        for angle in 46...90 {step(angle,angle)}
        hold(90,90)
        for angle in (0...89).reversed() {step(angle,angle)}
        hold(0,0)
        // Turn away through the phone's profile into a rear three-quarter
        // view. Lose opposite landmarks on one sensor for four frames.
        let gap=(-47)...(-44)
        for angle in (-60 ... -1).reversed() {
            occludePhone=gap.contains(angle) ? false:nil
            step(angle,angle)
        }
        hold(-60,-60)
        for angle in -59...0 {
            occludePhone=gap.contains(angle) ? true:nil
            step(angle,angle)
        }
        hold(0,0)
        print("PASS paired turns and independent hip twist • placement",placement,"sign",sign,"max error in degrees",maximum)
    }

    // A lateral hip lift changes the distance from shoulders to hip center
    // without changing camera distance. Rotate about one fixed socket.
    static func rollChecks() {
        let rad=Float.pi/180
        var passed=true
        for sign:Float in [-1,1] {
            let mac=Session()
            mac.togglePhone()
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            mac.stance=true
            mac.guides=true
            mac.plate = .bones
            let front=ScanChecks.fixture(yaw:0,shoulders:142)
            let side=ScanChecks.fixture(yaw:sign * .pi/2,shoulders:92)
            var tick=0
            func step(_ degrees:Float,_ missing:Bool=false) {
                let t=Double(tick)/30
                tick+=1
                let angle=degrees*rad
                func pose(_ f:PoseFrame,_ width:Float,_ profile:Bool)->PoseFrame {
                    var joints=f.joints
                    // Profile overlap can nearly erase vertical disparity
                    // while preserving the midpoint. Once the front loses
                    // a hip, supply a clean profile to exercise the fallback.
                    let gain:Float=profile && !missing ? 0.15:1
                    for direction:Float in [-1,1] {
                        let name=direction>0 ? "left_hip":"right_hip"
                        let j=joints[name]!
                        let dy=0.27*width*sin(angle)*(sign+direction*gain)
                        let dx:Float=profile ? 0:0.27*width*(cos(angle)-1)*(sign+direction)
                        joints[name]=Landmark(x:j.x+Double(dx)/Double(f.width),
                                              y:j.y+Double(dy)/Double(f.height),confidence:j.confidence)
                        if missing && !profile && direction==sign {joints[name]=nil}
                    }
                    return PoseFrame(pixelBuffer:f.pixelBuffer,time:profile ? t-0.018:t,
                                     personCount:1,joints:joints,mask:f.mask,face:f.face,head:f.head)
                }
                phone.accept(pose(side,92,true))
                mac.accept(pose(front,142,false))
            }
            for _ in 0..<18 {step(0)}
            mac.calibrate()
            for _ in 0..<55 {step(0)}
            precondition(mac.calibrated && mac.stanceReading.relative)
            let rest=V2(mac.exposure.rig!.scale,phone.exposure(using:mac).rig!.scale)
            for missing in [false,true] {
                var drift=V2.zero
                for target:Float in [14,-14] {
                    func sample(_ degrees:Float)->V2 {
                        step(degrees,missing)
                        precondition(mac.guideReading?.linked==true && phone.guideReading?.linked==true)
                        func roll(_ rig:Rig,_ i:Int)->Float {
                            let pelvis=rig.transforms[130]
                            precondition(pelvis.active)
                            let l=pelvis.camera(CameraPoint(87,-80,811),rig.scale)
                            let r=pelvis.camera(CameraPoint(-87,-80,811),rig.scale)
                            let d=l-r
                            drift[i]=max(drift[i],abs(rig.scale/rest[i]-1))
                            return atan2(d.y,hypot(d.x,d.z))/rad
                        }
                        return V2(roll(mac.exposure.rig!,0),roll(phone.exposure(using:mac).rig!,1))
                    }
                    for i in 1...21 {_=sample(target*Float(i)/21)}
                    for _ in 0..<15 {_=sample(target)}
                    let rendered=sample(target)
                    let level=mac.stanceReading.level.map{$0/rad}
                    print("Socket roll • side",sign,"missing",missing,"target",target,
                          "rendered",rendered,"Level",level as Any,"scale drift",drift)
                    if abs((level ?? 90)-target)>3 {passed=false}
                    for i in 0...1 {
                        if abs(rendered[i]-target)>4 || drift[i]>0.03 {passed=false}
                    }
                    for i in (0..<21).reversed() {_=sample(target*Float(i)/21)}
                    for _ in 0..<12 {_=sample(0)}
                }
            }
        }
        precondition(passed,"Hip lift lost socket roll, Level or constant scale")
    }

    // A collapsed detector box and a real walk toward the Mac should have
    // very different consequences even with high-confidence joint labels.
    static func scaleChecks() {
        let mac=Session()
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}
        mac.plate = .bones
        let front=ScanChecks.fixture(yaw:0,shoulders:142)
        let profile=ScanChecks.fixture(yaw:.pi/2,shoulders:92)
        var tick=0
        func feed(_ a:PoseFrame,_ b:PoseFrame) {
            func now(_ f:PoseFrame,_ delay:Double)->PoseFrame {
                PoseFrame(pixelBuffer:f.pixelBuffer,time:Double(tick)/30-delay,personCount:1,
                          joints:f.joints,mask:f.mask,face:f.face,head:f.head)
            }
            phone.accept(now(b,0.02))
            mac.accept(now(a,0))
            tick+=1
        }
        for _ in 0..<18 {feed(front,profile)}
        mac.calibrate()
        for _ in 0..<55 {feed(front,profile)}
        precondition(mac.calibrated && mac.stanceReading.relative)
        func dimensions(_ rig:Rig)->V2 {
            let shoulder=rig.transforms[0].point(0,1315,y:-77)
            let hip=rig.transforms[130].point(0,811,y:-80)
            return V2(rig.scale,simd_distance(hip,shoulder))
        }
        let rest=dimensions(mac.exposure.rig!)
        let other=dimensions(phone.exposure(using:mac).rig!)
        var worst=V2.zero,sideDrift=V2.zero
        func measure(_ a:PoseFrame,_ b:PoseFrame)->V2 {
            feed(a,b)
            guard let main=mac.exposure.rig,let side=phone.exposure(using:mac).rig else {
                fatalError("Scale change erased a rig")
            }
            sideDrift=simd_max(sideDrift,simd_abs(dimensions(side)/other-1))
            return dimensions(main)/rest
        }
        // Only the two shoulder and two hip observations shrink for 600 ms.
        // Neither the face, silhouette, other joints nor profile has moved.
        var joints=front.joints
        let left=joints["left_shoulder"]!,right=joints["right_shoulder"]!
        let x=(left.x+right.x)/2,y=(left.y+right.y)/2
        for key in ["left_shoulder","right_shoulder","left_hip","right_hip"] {
            let j=joints[key]!
            joints[key]=Landmark(x:x+(j.x-x)*0.48,y:y+(j.y-y)*0.48,confidence:j.confidence)
        }
        let bad=PoseFrame(pixelBuffer:front.pixelBuffer,time:0,personCount:1,joints:joints,
                          mask:front.mask,face:front.face,head:front.head)
        var recovered=V2.zero
        for i in 0..<38 {
            recovered=measure(i<18 ? bad:front,profile)
            worst=simd_max(worst,simd_abs(recovered-1))
        }
        // The side camera sees translation at fixed depth. Shift its whole
        // silhouette as well as landmarks, head and face by 4 px per frame.
        func translated(_ dx:Int)->PoseFrame {
            let src=profile.mask!,dst=ScanChecks.buffer(640,360,kCVPixelFormatType_OneComponent8)
            precondition(CVPixelBufferLockBaseAddress(src,.readOnly)==0)
            precondition(CVPixelBufferLockBaseAddress(dst,[])==0)
            let n=dx/2
            for row in 0..<360 {
                let input=CVPixelBufferGetBaseAddress(src)!+row*CVPixelBufferGetBytesPerRow(src)
                let output=CVPixelBufferGetBaseAddress(dst)!+row*CVPixelBufferGetBytesPerRow(dst)
                memset(output,0,n)
                memcpy(output+n,input,640-n)
            }
            CVPixelBufferUnlockBaseAddress(dst,[])
            CVPixelBufferUnlockBaseAddress(src,.readOnly)
            let delta=V2(Float(dx),0)
            let head=profile.head.map{HeadBox(center:$0.center+delta,size:$0.size,yaw:$0.yaw,pitch:$0.pitch)}
            let shifted=profile.joints.mapValues{
                Landmark(x:$0.x+Double(dx)/Double(profile.width),y:$0.y,confidence:$0.confidence)
            }
            return PoseFrame(pixelBuffer:profile.pixelBuffer,time:0,personCount:1,joints:shifted,
                             mask:dst,face:profile.face?.moved(by:delta),head:head)
        }
        var approach=V2.zero,final=V2.zero
        for i in 1...30 {
            let zoom:Float=1/(1-0.2*Float(i)/30)
            final=measure(ScanChecks.fixture(yaw:0,shoulders:142*zoom),translated(4*i))
            approach=simd_max(approach,simd_abs(final/zoom-1))
        }
        let position=phone.exposure(using:mac).rig!.transforms[0].point(0,1315,y:-77)
        print("Paired scale and projected trunk • transient error",worst,"recovered",recovered,
              "approach error",approach,"final",final,"phone drift",sideDrift,"phone x",position.x)
        for i in 0...1 {
            precondition(worst[i]<0.15 && abs(recovered[i]-1)<0.06,"Mac shrank with detector")
            precondition(approach[i]<0.10 && abs(final[i]-1.25)<0.07,"Mac ignored approach")
            precondition(sideDrift[i]<0.06,"Side view inherited Mac scale")
        }
        precondition(abs(position.x-760)<15,"Phone missed lateral travel")
    }

    // The practice clock keeps advancing even when both cameras repeat
    // their last image. Only fresh poses can establish stillness.
    private static func domeAlignment(paired:Bool) {
        enum Feed {case upright,repeated,empty}
        let mac=Session()
        mac.voice=false
        if paired {mac.togglePhone()} // before .live, so no capture is started
        let phone=mac.phone
        mac.transition(.live)
        phone?.transition(.live)
        defer {mac.finish();mac.transition(.off)}
        let front=ScanChecks.fixture(yaw:0,shoulders:142)
        let side=ScanChecks.fixture(yaw:-Float.pi/2,shoulders:92)
        func submit(_ time:Double,_ feed:Feed) {
            func stamp(_ f:PoseFrame,_ t:Double)->PoseFrame {
                if feed == .empty {return PoseFrame(pixelBuffer:f.pixelBuffer,time:t,personCount:0,joints:[:])}
                return PoseFrame(pixelBuffer:f.pixelBuffer,time:t,personCount:1,joints:f.joints,
                                 mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
            }
            phone?.accept(stamp(side,time-0.008))
            mac.accept(stamp(front,time))
        }
        let setup=ProcessInfo.processInfo.systemUptime
        for n in -72...0 {
            submit(setup+Double(n)/30,.upright)
            if paired && n == -55 {mac.calibrate()}
        }
        if paired {precondition(mac.calibrated && mac.stanceReading.paired,"Dome setup lost paired fit")}
        mac.begin(.opening)
        let start=ProcessInfo.processInfo.systemUptime
        var tick=0,frame=0,lastTime=setup
        func drive(_ feed:Feed,seconds:Int)->Float {
            var gain:Float=0
            for _ in 0..<(seconds*12) {
                tick+=1
                while frame<tick*30/12 {
                    frame+=1
                    if feed != .repeated {lastTime=start+Double(frame)/30}
                    submit(lastTime,feed)
                }
                mac.practiceTick(start+Double(tick)/12)
                gain=mac.exposure.illumination.alignment
                precondition((0...1).contains(gain))
                if let phone {
                    precondition(phone.exposure(using:mac).illumination.alignment==gain,
                                 "Dome response diverged between paired views")
                }
            }
            return gain
        }
        let upright=drive(.upright,seconds:3)
        if paired {precondition(mac.stanceReading.paired && phone?.exposure(using:mac).rig != nil)}
        let stale=drive(.repeated,seconds:2)
        let resumed=drive(.upright,seconds:3)
        mac.freeze()
        let frozen=drive(.upright,seconds:2)
        mac.freeze()
        let live=drive(.upright,seconds:3)
        let empty=drive(.empty,seconds:2)
        print("Dome alignment • paired",paired,"live",upright,resumed,live,"stale/frozen/empty",stale,frozen,empty)
        precondition(mac.practice?.cue.stage == .widen && min(upright,resumed,live)>0.65,
                     "A steady live pose failed to open the Dome")
        precondition(max(stale,frozen,empty)<0.2,"A held or missing pose sustained the Dome")
    }

    static func run() {
        domeAlignment(paired:false)
        domeAlignment(paired:true)
        scaleChecks()
        rollChecks()
        rotations(-1,cropped:true)
        rotations(1,cropped:true)
        rotations(-1)
        rotations(1)
        rotations(-1,placement:75)
        rotations(1,placement:75)
        for sign:Float in [-1,1] {
            let mac=Session()
            mac.togglePhone()  // only before entering the simulated live state
            let phone=mac.phone!
            mac.transition(.live)
            phone.transition(.live)
            defer {mac.transition(.off)}
            let front=ScanChecks.fixture(yaw:0,waist:0.88,shoulders:142)
            let span:Float=92
            let profile=ScanChecks.fixture(yaw:sign * .pi/2,depth:0.59,shoulders:span)
            var tick=0
            func step(_ count:Int,side:PoseFrame?,macFrame:PoseFrame?=nil) {
                for _ in 0..<count {
                    let time=Double(tick)/30
                    func frame(_ f:PoseFrame,_ t:Double)->PoseFrame {
                        PoseFrame(pixelBuffer:f.pixelBuffer,time:t,personCount:f.personCount,
                                  joints:f.joints,mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
                    }
                    // New phone image on every other Mac frame, with wireless delay.
                    if tick%2==0,let side {phone.accept(frame(side,time-0.04))}
                    mac.accept(frame(macFrame ?? front,time))
                    tick+=1
                }
            }
            mac.guides=true
            mac.plate = .bones
            step(18,side:profile)
            precondition(phone.activeFit != nil && mac.activeFit != nil)
            mac.calibrate()
            step(12,side:profile)
            precondition(mac.pairedScan && mac.scanStatus?.count==6 && mac.guideReading?.scale != nil)
            var missing=profile
            missing.mask=nil
            step(4,side:missing)
            precondition(mac.scanStatus?.count==6,"A carried matte cannot enter a scan")
            step(16,side:nil)
            precondition(mac.scanStatus?.count==0 && !mac.calibrated)
            step(54,side:profile)
            guard let shape=mac.shape else {fatalError("Session scan did not complete: \(String(describing:mac.scanStatus))")}
            precondition(mac.progress==nil && !mac.calibrationFailed)
            precondition(shape.sideViews>=11 && shape.sideViews==shape.frontViews)
            precondition(abs(shape.bands[17].z-0.88)<0.07 && abs(shape.bands[17].w-0.59)<0.07)
            precondition(phone.shape?.bands==shape.bands)
            precondition(abs((phone.shape?.hipSpan ?? 0)-0.54)<0.06,"Paired scan lost hip spacing")
            precondition(mac.stanceReading.paired && mac.stanceReading.relative)
            precondition(mac.exposure.rig != nil && phone.exposure(using:mac).rig != nil)
            // No visible belt and no front hip detections. The phone still
            // observes both hips moving forward while its shoulders stay put.
            let rest=phone.exposure(using:mac).rig!.transforms
            var hips=profile.joints
            var upper=front.joints
            for key in ["left_hip","right_hip"] {
                upper.removeValue(forKey:key)
                let j=hips[key]!
                hips[key]=Landmark(x:j.x+Double(sign*span*0.15)/Double(profile.width),
                                   y:j.y,confidence:j.confidence)
            }
            func observed(_ f:PoseFrame,_ joints:[String:Landmark])->PoseFrame {
                PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:1,joints:joints,
                          mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
            }
            step(20,side:observed(profile,hips),macFrame:observed(front,upper)) // 10 phone frames
            guard let moved=phone.exposure(using:mac).rig?.transforms else {
                fatalError("Front hip dropout erased the phone model")
            }
            let chest=rest[0].point(0,1315),now=moved[0].point(0,1315)
            let from=rest[130].point(0,811,y:-80)-chest
            let to=moved[130].point(0,811,y:-80)-now
            precondition(simd_distance(chest,now)<span*0.10,"Phone chest followed pelvis")
            precondition(abs((to.x-from.x)*sign/span-0.15)<0.075,"Phone lost forward pelvic travel")
            precondition(mac.stanceReading.level==nil,"Front hips were absent")
            precondition((mac.stanceReading.shift ?? 0)>0.065,"Missing Mac hips suppressed phone shift")
            step(10,side:nil)
            precondition(!mac.stanceReading.paired && mac.stanceReading.lean==nil && mac.stanceReading.shift==nil)
            step(4,side:profile)
            precondition(mac.stanceReading.relative,"Fresh observations recover paired stance")
            // The Mac sees only shoulders while the phone sees a deep hinge.
            // Rotate each phone observation about the hip, keeping its length.
            let pivot=V2(640,153+1.50*span)
            for frame in 1...44 {
                let angle=sign*min(1,Float(frame)/26)*(70*Float.pi/180)
                var bent=[String:Landmark]()
                for name in ["right_shoulder","left_shoulder","left_hip","right_hip"] {
                    let j=profile.joints[name]!
                    let delta=V2(Float(j.x)*1280,Float(j.y)*720)-pivot
                    let pos=pivot+delta*cos(angle)+perpendicular(delta)*sin(angle)
                    bent[name]=Landmark(x:Double(pos.x)/1280,y:Double(pos.y)/720,confidence:0.96)
                }
                let bentSide=PoseFrame(pixelBuffer:profile.pixelBuffer,time:0,personCount:1,joints:bent)
                step(1,side:bentSide,macFrame:observed(front,upper))
            }
            let rig=mac.exposure.rig!
            let origin=rig.transforms[0].point(0,1315,y:-77)
            let hip=rig.transforms[130].point(0,811,y:-80)
            let length=(shape.torsoLength ?? 1.5)*320*rig.scale
            precondition((mac.stanceReading.lean ?? 0)>1.14,"Deep profile lean was lost")
            precondition(abs((hip.y-origin.y)/length-cos(70*Float.pi/180))<0.10,
                         "Lost front hip left an upright spine during the paired bend")
            let thorax=rig.transforms[0].point(0,1100,y:-77)
            precondition((thorax.y-origin.y)/(215*rig.scale)<0.46,"Frontal chest stayed upright")
            step(38,side:profile)
            precondition(abs(mac.stanceReading.lean ?? 1)<0.07,"Stuck after bend")
            mac.calibrate()
            step(10,side:profile)
            phone.transition(.interrupted)
            step(46,side:nil)
            precondition(mac.state == .live && mac.activeFit != nil && !mac.stanceReading.paired)
            precondition(mac.shape?.bands==shape.bands && mac.pairedScan && mac.scanStatus?.count==0)
            mac.calibrate()
            precondition(mac.progress==nil && mac.shape?.bands==shape.bands)
        }
        print("PASS paired sessions • bilateral profiles, forward hip travel, clock skew, stale matte, dropout, recovery and preserved scan")
    }
}

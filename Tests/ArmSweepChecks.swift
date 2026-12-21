import CoreVideo
import Foundation
import simd

// Move one articulated arm while the shoulder girdle, ribs and skull stay
// fixed in 3D. Rasterize its silhouette even where a hand hides a landmark.
func checkArmSweep() {
    typealias P=SIMD3<Float>
    let size=V2(1280,720)
    let camera=ScanChecks.buffer(1280,720,kCVPixelFormatType_32BGRA)
    precondition(CVPixelBufferLockBaseAddress(camera,[])==0)
    memset(CVPixelBufferGetBaseAddress(camera)!,0,CVPixelBufferGetBytesPerRow(camera)*720)
    CVPixelBufferUnlockBaseAddress(camera,[])
    let rest=(P(0.21,1,0),P(0.1,1,0))
    let temple=("temple",P(0.33,0.26,-0.90),P(-0.72,-0.71,0.1))
    let path:[(String,P,P)]=[
        ("alongside",rest.0,rest.1),("behind",P(0.18,0.9,0.45),P(-0.68,0.68,0.13)),
        ("around",P(1,0.32,0.21),P(0.72,0.0,-0.68)),
        ("forward",P(0.18,0.1,-1),P(-0.39,-0.08,-1)),
        ("across",P(-0.10,0.37,-0.67),P(-1,-0.12,0.15)),
        temple,
        ("above",P(0.25,-1,-0.09),P(-0.24,-1,0.05)),
        ("wide",P(1,-0.10,-0.09),P(1,-0.15,0.05)),("lower",rest.0,rest.1)]
    func frame(_ arm:Int,_ upper:P,_ lower:P,_ zoom:Float,_ tick:Int,_ hideFace:Bool,
               _ side:Bool=false,_ lift:Float=0,neckFollows:Bool=false)->PoseFrame {
        // Millimetres in a shoulder-centred frame. Moving toward the Mac
        // changes scale there, and translates the body across the phone.
        let origin=V2(640,side ? 204:355)
        let z=1000/zoom
        func view(_ p:P)->P {side ? P(1000-z-p.z,p.y,p.x):p}
        func k(_ p:P)->Float {810/((side ? 1920:z)+view(p).z)}
        func project(_ p:P)->V2 {
            let q=view(p)
            return origin+V2(q.x,q.y)*k(p)
        }
        var joints=[String:Landmark](),ends=ExtremityPose()
        func mark(_ key:String,_ p:P,_ confidence:Double=0.98) {
            let v=project(p)/size
            if (0...1).contains(v.x),(0...1).contains(v.y) {
                joints[key]=Landmark(x:Double(v.x),y:Double(v.y),confidence:confidence)
            }
        }
        let mask=ScanChecks.buffer(320,180,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
        let bytes=CVPixelBufferGetBaseAddress(mask)!,stride=CVPixelBufferGetBytesPerRow(mask)
        memset(bytes,0,stride*180)
        func row(_ y:Int,_ x:Float,_ half:Float) {
            let left=max(0,Int(x-half)),right=min(320,Int(x+half))
            if right>left {memset(bytes+stride*y+left,255,right-left)}
        }
        func segment(_ a:P,_ b:P,_ r:Float) {
            for j in 0...30 {
                let p=a+(b-a)*(Float(j)/30),q=project(p)/4,radius=r*k(p)/4
                let lo=max(0,Int(q.y-radius)),hi=min(179,Int(q.y+radius))
                if hi<lo {continue}
                for i in lo...hi {
                    let y=Float(i)+0.5-q.y
                    row(i,q.x,sqrt(max(0,radius*radius-y*y)))
                }
            }
        }
        let eye=P(0,-202,-76),line=P(30.42,0,0)
        let face=FaceFit(leftEye:project(eye+line),rightEye:project(eye-line),
                         chin:project(eye+P(0,96,0)),yaw:side ? .pi/2:0,pitch:0)
        let box=HeadBox(center:project(eye+P(0,37,0)),size:V2(repeating:152*k(eye)),yaw:side ? .pi/2:0,pitch:0)
        for j in 0..<180 {
            let y=(Float(j*4+2)-origin.y)/k(.zero)
            let width:Float
            switch y {
            case ..<(-327): width=0
            case ..<(-98): width=side ? 109:88
            case ..<(-54): width=54
            default: width=side ? 110:(y<49 ? 192:164)
            }
            row(j,project(.zero).x/4,width*k(.zero)/4)
        }
        // A detector may place its virtual neck at the shoulder midpoint.
        let shift=P(0,-46*lift,-27*lift)
        mark("neck",neckFollows ? shift:.zero)
        mark("nose",eye+P(0,32,-31))
        for i in 0...1 {
            let sign:Float=i==0 ? -1:1,key=i==0 ? "right_":"left_"
            let raised=arm==2 || arm==i
            let flip=P(sign,1,1),shoulder=P((160-40*lift)*sign,0,0)+shift
            let elbow=shoulder+flip*simd_normalize(raised ? upper:rest.0)*282
            let direction=flip*simd_normalize(raised ? lower:rest.1)
            let wrist=elbow+direction*253
            mark(key+"eye",eye+line*sign)
            let obscured=view(wrist).z<view(shoulder).z && simd_distance(project(wrist),project(shoulder))<40*k(wrist)
            mark(key+"shoulder",shoulder,obscured ? 0.39:0.98)
            mark(key+"hip",P(sign*87,504,0))
            segment(shoulder,elbow,48)
            segment(elbow,wrist,36)
            func hidden(_ p:P)->Bool {
                view(p).z>90 && abs(view(p).x-view(.zero).x)<(side ? 110:164)
            }
            if lift<0.8 && !hidden(elbow) {mark(key+"elbow",elbow)}
            if hidden(wrist) {continue}
            mark(key+"wrist",wrist)
            let forward=simd_normalize(direction+P(0,-0.60,0))
            let across=simd_normalize(simd_cross(forward,P(0,0,sign)))
            segment(wrist,wrist+forward*112,39)
            var points:[V2?]=[project(wrist)]
            for d in 0...4 {
                var tip=wrist
                for j in 1...4 {
                    tip=wrist+forward*Float(60+j*28)+across*Float(20*(d-2))
                    let q=project(tip)
                    points.append(q.x>0 && q.x<size.x && q.y>0 && q.y<size.y ? q:nil)
                }
                segment(wrist+forward*75,tip,10)
            }
            if joints[key+"wrist"] != nil {ends.hands[i] = .init(points:points)}
        }
        CVPixelBufferUnlockBaseAddress(mask,[])
        return PoseFrame(pixelBuffer:camera,time:Double(tick)/30-(side ? 0.012:0),personCount:1,joints:joints,
                         mask:mask,face:hideFace ? nil:face,head:hideFace ? nil:box,extremities:ends,subjectID:1)
    }
    var failures=[String]()
    for (arm,paired) in [(0,false),(1,false),(0,true),(1,true)] {
        let mac=Session()
        if paired {mac.togglePhone()}
        mac.transition(.live)
        mac.phone?.transition(.live)
        mac.guides=true
        mac.plate = .bones
        defer {mac.transition(.off)}
        var tick=0
        func step(_ upper:P,_ lower:P,_ zoom:Float=1,_ hidden:Bool=false) {
            tick+=1
            mac.phone?.accept(frame(arm,upper,lower,zoom,tick,false,true))
            mac.accept(frame(arm,upper,lower,zoom,tick,hidden))
        }
        // Measure the projected rib and skull axes separately from the
        // global scale. In profile the fore-aft axes are the visible ones.
        func measure()->[V4] {
            precondition(!paired || mac.guideReading?.linked==true,"Arm occlusion broke the camera pair")
            return [mac,mac.phone].compactMap{$0}.map { sensor in
                guard let rig=sensor.exposure(using:mac).rig else {fatalError("Lost rig during arm sweep")}
                let chest=rig.transforms[0],skull=rig.transforms[1]
                precondition(chest.active && skull.active,"Lost chest or skull")
                return V4(rig.scale,simd_length(sensor.isPhone ? chest.dy:chest.dx),
                          simd_length(sensor.isPhone ? skull.dy:skull.dx),simd_length(skull.dz))
            }
        }
        if paired {
            for i in 0..<80 {
                if i==15 {mac.calibrate()}
                step(rest.0,rest.1,0.78)
            }
            precondition(mac.calibrated,"Arm sweep calibration")
            for i in 0..<56 {step(rest.0,rest.1,0.78+0.22*Float(min(i,32))/32)}
        } else {for _ in 0..<30 {step(rest.0,rest.1)}}
        let base=measure()
        var worst=V4.zero
        for (prev,next) in zip(path,path.dropFirst()) {
            var drift=V4.zero
            for i in 1...22 {
                let u=Float(min(i,14))/14
                let a=prev.1+(next.1-prev.1)*u,b=prev.2+(next.2-prev.2)*u
                // Lose the face detector for nine frames at the temple.
                // The body detector still reports both eyes.
                step(a,b,1,next.0==temple.0 && i>=14)
                for (sample,resting) in zip(measure(),base) {
                    drift=simd_max(drift,simd_abs(sample/resting-1))
                }
            }
            if drift.max()>0.03 {failures.append("arm \(arm) paired \(paired) \(next.0) drift \(drift)")}
            worst=simd_max(worst,drift)
        }
        for i in 1...38 {step(temple.1,temple.2,1+Float(min(i,26))/130)}
        let near=measure()
        // The eyes start 76 mm nearer than the chest. Their apparent size
        // grows slightly faster as the entire subject approaches the lens.
        let eyeZoom:Float=(1000-76)/(1000/1.2-76)
        let approach=near[0]/base[0]
        precondition(simd_abs(approach-V4(1.2,1.2,eyeZoom,eyeZoom)).max()<0.035,"Lost approach")
        if paired {precondition(simd_abs(near[1]/base[1]-1).max()<0.03,"Zoom transferred between cameras")}
        for i in 1...44 {step(temple.1,temple.2,1.2-Float(min(i,26))/130)}
        for (sample,resting) in zip(measure(),base) {
            precondition(simd_abs(sample/resting-1).max()<0.03,"Size did not recover")
        }
        print("Arm sweep",arm,"paired",paired,"peak scale, ribs, skull width/height",worst,"approach",approach)
    }
    // In a two-arm lift the acromia move up, forward and inward. Repeat
    // with visible then cropped hips. Elbows disappear above the shoulders.
    for start:Float in [0.78,1] {
        let mac=Session()
        mac.togglePhone()
        mac.transition(.live)
        mac.phone!.transition(.live)
        mac.guides=true
        mac.plate = .bones
        defer {mac.transition(.off)}
        var tick=0
        func step(_ up:Float=0,_ zoom:Float=0.78)->V4 {
            tick+=1
            let a=Float.pi*up
            let upper=P(sin(a)+0.15,cos(a),-0.12)
            let lower=P(sin(a+0.19),cos(a+0.19),-0.08)
            let lift=max(0,up-0.35)/0.65
            let hideFace=start<1 && up>0.7
            mac.phone!.accept(frame(2,upper,lower,zoom,tick,hideFace,true,lift,neckFollows:start==1))
            mac.accept(frame(2,upper,lower,zoom,tick,hideFace,false,lift,neckFollows:start==1))
            guard let front=mac.exposure.rig,let side=mac.phone!.exposure(using:mac).rig else {fatalError("lost rig")}
            return V4(front.scale,simd_length(front.transforms[0].dx),simd_length(front.transforms[1].dz),side.scale)
        }
        for i in 0..<80 {
            if i==15 {mac.calibrate()}
            _=step()
        }
        precondition(mac.calibrated)
        var origin=V4.zero
        for i in 0..<56 {origin=step(0,0.78+(start-0.78)*Float(min(i,32))/32)}
        var worst=V4.zero,close=V4.zero,back=V4.zero
        for i in 1...72 {
            let top=step(min(1,Float(i)/40),start)/origin
            worst=simd_max(worst,simd_abs(top-1))
        }
        for i in 1...52 {close=step(1,start*(1+0.20*min(1,Float(i)/36)))/origin}
        for i in 1...52 {back=step(1,start*(1.20-0.2*min(1,Float(i)/36)))/origin}
        for i in 1...52 {_=step(max(0,1-Float(i)/36),start)}
        let rest=step(0,start)/origin
        print("Both arms at",start,"scale, ribs, skull height, side. peak",worst,"close",close,"back",back)
        precondition(worst.max()<0.03,"Elevation changed body size")
        precondition(abs(close.y-1.20)<0.035 && abs(close.w-1)<0.03,"Lost approach with arms overhead")
        precondition(simd_abs(back-1).max()<0.03 && simd_abs(rest-1).max()<0.03,"Lost return with arms overhead")
    }
    precondition(failures.isEmpty,failures.joined(separator:"\n"))
}

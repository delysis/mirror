import CoreImage
import Foundation
import simd

/// Replaying the same landmarks under PRIOR also measures the v4 shoulder
/// model. Decode atlas joint centers independently of the production code.
@main enum GirdleChecks {
    typealias P=SIMD3<Float>
    static var count=0
    static func check(_ ok:Bool,_ label:String) {
        precondition(ok,label)
        count+=1
    }
    static let size=V2(2000,1600)
    static let center=V2(1000,703)
    static let projection=Projection(origin:center,right:V2(1,0),down:V2(0,1))
    static func mark(_ q:V2) -> Landmark {
        Landmark(x:Double(q.x/size.x),y:Double(q.y/size.y),confidence:0.99)
    }
    static func movement() throws {
        struct Record:Decodable {let pivot,tip:[Float]}
        let atlas=try Data(contentsOf:URL(fileURLWithPath:"Resources/parts.json"))
        let parts=try JSONDecoder().decode([Record].self,from:atlas)
        var peak3:Float=0,peak2:Float=0,worstLength:Float=0
        var motion=Motion()
        var previous=[P?](repeating:nil,count:2),step:Float=0
        for index in 0..<180 {
            let phase=Float(index)/179*2*Float.pi
            let yaw=0.84*sin(phase*1.5),roll=0.14*cos(phase)
            let base=Projection(origin:center,right:V2(cos(roll),sin(roll)),down:V2(0,1))
            var joints=[String:Landmark]()
            for i in 0..<2 {
                let sign:Float=i==0 ? -1:1
                let side=i==0 ? "right_":"left_"
                let theta=0.19+1.28*(1-cos(phase+sign*0.52))
                let shoulder=center+base.right*(sign*162*cos(yaw))
                let elbow=shoulder+V2(sign*sin(theta)*cos(yaw),cos(theta))*280
                let wrist=elbow+V2(sign*sin(theta+0.43)*cos(yaw),cos(theta+0.43))*235
                joints[side+"shoulder"]=mark(shoulder)
                joints[side+"elbow"]=mark(elbow)
                joints[side+"wrist"]=mark(wrist)
            }
            let eyes=center+V2(59*sin(phase),-205)
            let face=FaceFit(leftEye:eyes+V2(29,0),rightEye:eyes-V2(29,0),chin:eyes+V2(0,112),
                             yaw:1.10*sin(phase),pitch:0.27*cos(phase),gape:21+21*cos(phase))
            var map=PoseMap(frameSize:size,joints:joints,face:face)
            map.trunk=motion.update(map,base,yaw:yaw,time:Double(index)/30,mask:nil,shape:nil,spatial:nil,raw:joints)
            let rig=Rig(base,map:map,trim:Trim(),plate:.whole,yaw:yaw)
            let b=rig.transforms
            for i in 0..<2 {
                for (a,child) in [(0,26+i),(26+i,28+i),(28+i,10+i),(10+i,12+i)] {
                    let pivot=P(parts[child].pivot)
                    let u=b[a].camera(pivot,1),v=b[child].camera(pivot,1)
                    let d=simd_distance(u,v)
                    peak3=max(peak3,d);peak2=max(peak2,hypot(u.x-v.x,u.y-v.y))
                    #if !PRIOR
                    check(b[child].active && d<0.005,"separated shoulder or elbow")
                    #endif
                }
                let sc=P(parts[26+i].pivot),ac=P(parts[26+i].tip)
                let length=simd_distance(b[26+i].camera(sc,1),b[26+i].camera(ac,1))
                worstLength=max(worstLength,abs(length/simd_distance(sc,ac)-1))
                let blade=b[28+i].camera(P(i==0 ? -83:83,-15,1204),1)
                if let prior=previous[i] {step=max(step,simd_distance(blade,prior))}
                previous[i]=blade
                #if !PRIOR
                let key=i==0 ? "right_":"left_"
                for (id,part) in [(10,"elbow"),(12,"wrist")] {
                    let v=b[id+i].camera(P(parts[id+i].tip),1)
                    check(simd_distance(V2(v.x,v.y),map.joint(key+part)!)<0.005,"observation drift")
                }
                #endif
            }
        }
        print("180-frame reach and turn. Peak joint gap in 3D",peak3,"projected",peak2,
              "relative clavicle length change",worstLength,"peak scapular step",step)
        #if !PRIOR
        check(worstLength<0.0002 && step<32,"unsteady blade")
        #endif
    }
    #if !PRIOR
    static func independence() {
        var rest=PoseMap(frameSize:size,joints:[:])
        for sign:Float in [-1,1] {
            let side=sign>0 ? "left_":"right_"
            rest.joints[side+"shoulder"]=mark(center+V2(sign*162,0))
            rest.joints[side+"elbow"]=mark(center+V2(sign*212,275))
            rest.joints[side+"wrist"]=mark(center+V2(sign*252,505))
        }
        let base=Rig(projection,map:rest,trim:Trim(),plate:.whole)
        let wide=Rig(projection,map:rest,trim:Trim(),plate:.whole,scapula:12)
        let narrow=Rig(projection,map:rest,trim:Trim(),plate:.whole,scapula:-10)
        for i in 0...1 {
            let sign:Float=i==0 ? -1:1
            func medial(_ rig:Rig)->Float {sign*(rig.transforms[28+i].point(sign*72,1240,y:-13).x-center.x)}
            print("Blade medial edge, narrow/default/wide",medial(narrow),medial(base),medial(wide))
            check(medial(narrow)<72 && medial(base)>74 && medial(base)<84 && medial(wide)>medial(base)+7,"scapula calibration")
            var up=rest
            let side=i==0 ? "right_":"left_"
            up.joints[side+"elbow"]=mark(center+V2(sign*410,-125))
            let raised=Rig(projection,map:up,trim:Trim(),plate:.whole)
            check(medial(raised)>medial(base)+18,"scapular upward rotation")
        }
        for frame in 0...80 {
            let t=Float(frame)/80*2*Float.pi
            let mouth=22+21*cos(t),yaw=sin(t)*1.1,eyes=center+V2(sin(t)*71,-213+cos(t)*12)
            let offset=V2(30*cos(yaw),0)
            var m=rest
            m.face=FaceFit(leftEye:eyes+offset,rightEye:eyes-offset,chin:eyes+V2(0,100+mouth*0.80),
                           yaw:yaw,pitch:-0.22*sin(t),gape:mouth)
            let rig=Rig(projection,map:m,trim:Trim(),plate:.whole)
            for i in 26...29 {
                let p=P(67,-49,1257)
                check(simd_distance(rig.transforms[i].camera(p,1),base.transforms[i].camera(p,1))<0.001,"jaw drove shoulder")
            }
        }
        var spatial=SpatialPose(shoulders:center,hips:center+V2(0,504),spine:center+V2(0,252),
                                torsoYaw:0,pelvisYaw:0,pitch:0,roll:0,pelvisRoll:0,
                                span:320,length:504,quality:0.93,time:1)
        spatial.armDepth=[0.83,-0.83,-0.83,0.83]
        for sign:Float in [-1,1] {
            let side=sign>0 ? "left_":"right_"
            rest.joints[side+"elbow"]=mark(center+V2(sign*216,145))
            rest.joints[side+"wrist"]=mark(center+V2(sign*231,274))
        }
        var motion=Motion()
        rest.trunk=motion.update(rest,projection,yaw:0,time:1,mask:nil,shape:nil,spatial:spatial,raw:rest.joints)
        let b=Rig(projection,map:rest,trim:Trim(),plate:.whole).transforms
        for i in 0...1 {
            let sign:Float=i==0 ? -1:1
            let e=P(sign*212,-69,1040),w=P(sign*252,-116,810)
            let elbow=b[10+i].camera(e,1),wrist=b[12+i].camera(w,1)
            let shoulder=b[10+i].camera(Rig.glenohumeral[i],1)
            check((elbow.z-shoulder.z)*sign>170 && (elbow.z-wrist.z)*sign>140,"arm depth sign")
        }
        for i in 1...5 {
            let hold=motion.update(rest,projection,yaw:0,time:1+Double(i)/30,mask:nil,shape:nil,spatial:nil,raw:rest.joints)
            check(hold.arm[1].upper < -0.60 && hold.arm[0].lower < -0.60,"brief depth loss reversed an arm")
        }
        var shifted=rest
        shifted.joints["left_elbow"]=mark(center+V2(377,135))
        let moved=motion.update(shifted,projection,yaw:0,time:1.20,mask:nil,shape:nil,spatial:nil,raw:shifted.joints)
        check(moved.arm[1].upperDepth==nil && moved.arm[0].upperDepth != nil,"motion must release only the moving arm")
        let ended=motion.update(rest,projection,yaw:0,time:1.42,mask:nil,shape:nil,spatial:nil,raw:rest.joints)
        check(ended.arm[0].upperDepth==nil && ended.arm[0].lowerDepth==nil,"stale arm depth")
    }
    // Reproduce the cropped Mac view. Fingers meet a shoulder and become
    // the top of its mask. Open lips also engage TurnTracker's sleeve check.
    static func fingerOverlap(_ sign:Float) {
        var reg=Registration(),fit=PersonalFit(),turn=TurnTracker(),motion=Motion(),stability=Stability()
        func buffer(_ type:OSType)->CVPixelBuffer {
            var pixel:CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil,1000,600,type,nil,&pixel)==0)
            return pixel!
        }
        let camera=buffer(kCVPixelFormatType_32BGRA),matte=buffer(kCVPixelFormatType_OneComponent8)
        let size=V2(1000,600),center=V2(500,364)
        let i=sign<0 ? 0:1,side=sign<0 ? "right_":"left_"
        var tick=0
        func step(_ tip:Int,lift:Int=0)->V2 {
            tick+=1
            var joints=[String:Landmark]()
            func mark(_ name:String,_ p:V2) {
                let q=(center+p)/size
                joints[name]=Landmark(x:Double(q.x),y:Double(q.y),confidence:0.98)
            }
            mark("neck",V2(0,-Float(lift)/2))
            mark("left_shoulder",V2(150,i==1 ? -Float(lift):0))
            mark("right_shoulder",V2(-150,i==0 ? -Float(lift):0))
            let eyes=center-V2(0,190)
            let face=FaceFit(leftEye:eyes+V2(29,0),rightEye:eyes-V2(29,0),chin:eyes+V2(0,96),
                             yaw:0,pitch:0,gape:tick>82 ? 10:0)
            var hand=[V2?](repeating:nil,count:21)
            let wrist=V2(sign*Float(tip+146),-18)
            hand[0]=center+wrist
            mark(side+"wrist",wrist)
            mark(side+"elbow",V2(sign*295,187))
            for d in 1...4 {
                for j in 0...3 {
                    hand[d*4+1+j]=center+V2(sign*Float(tip+(3-j)*22),Float(-72+(d-1)*15))
                }
            }
            CVPixelBufferLockBaseAddress(matte,[])
            let row=CVPixelBufferGetBytesPerRow(matte)
            let bytes=CVPixelBufferGetBaseAddress(matte)!.assumingMemoryBound(to:UInt8.self)
            memset(bytes,0,row*600)
            for y in (313-lift)..<600 {
                memset(bytes+y*row+(i==0 ? 297:500),255,204)
                if y>=313 {memset(bytes+y*row+297,255,407)}
            }
            let left=i==0 ? 500-tip-146:500+tip
            for y in 284..<345 {memset(bytes+y*row+left,255,146)}
            CVPixelBufferUnlockBaseAddress(matte,[])
            var f=PoseFrame(pixelBuffer:camera,time:Double(tick)/30,personCount:1,joints:joints,mask:matte,face:face)
            f.extremities.hands[i] = .init(points:hand)
            let r=reg.update(joints:joints,people:1,width:f.width,height:f.height,time:f.time)!
            let q=fit.update(f,fit:r)!
            let t=turn.update(f,refined:q,partial:r.partial,aspect:nil,eyes:nil)!
            let pose=stability.update(f,fit:t,shape:nil,side:false)!
            stability.accept(pose,at:f.time)
            var map=PoseMap(frameSize:size,joints:pose.joints,face:face,extremities:f.extremities)
            map.trunk=Silhouette.read(matte,size:size) {
                motion.update(map,pose.projection,yaw:pose.yaw,time:f.time,mask:$0,shape:nil,spatial:nil,raw:joints)
            }
            return Rig(pose.projection,map:map,trim:Trim(),plate:.bones).guides[i]
        }
        for _ in 0..<25 {_=step(233)}
        let rest=step(233)
        var peak:Float=0,raised:Float=0
        for t in 0..<90 {peak=max(peak,simd_distance(rest,step(max(80,233-8*t))))}
        for _ in 0..<25 {raised=rest.y-step(80,lift:32).y}
        print("Finger overlap",sign,"peak socket drift",peak,"shrug",raised)
        check(peak<2 && abs(raised-32)<4,"Hand moved the shoulder or blocked a real shrug")
    }
    static func vision(_ folder:String) throws {
        let detector=SpatialDetector(),context=CIContext()
        let directory=URL(fileURLWithPath:folder,isDirectory:true)
        var accepted=0
        for name in ["male_full_height_hands","pose"] {
            let base=CIImage(contentsOf:directory.appendingPathComponent(name+".jpg"))!
            for image in [base,base.oriented(.upMirrored)] {
                var pixels:CVPixelBuffer?
                let attrs=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
                CVPixelBufferCreate(nil,Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA,attrs,&pixels)
                context.render(image,to:pixels!)
                let f=try PoseDetector().detect(pixels!,time:1)
                let p=detector.measure(pixels!,joints:f.joints,people:1,time:1)!
                let depths=p.armDepth.compactMap{$0}
                print(name,"3D arm depth",depths)
                accepted+=depths.count
                check(depths.allSatisfy{$0.isFinite && abs($0)<=1},"invalid depth")
                var without=f.joints
                without["right_wrist"]=nil
                let partial=detector.measure(pixels!,joints:without,people:1,time:1)!
                check(partial.armDepth[2]==nil,"hidden wrist")
            }
        }
        check(accepted>=8,"depth coverage")
    }
    #endif
    static func main() throws {
        try movement()
        #if !PRIOR
        independence()
        for sign:Float in [-1,1] {fingerOverlap(sign)}
        if CommandLine.arguments.count>1 {try vision(CommandLine.arguments[1])}
        print("PASS",count,"shoulder, clavicle, blade, elbow and wrist checks")
        #endif
    }
}

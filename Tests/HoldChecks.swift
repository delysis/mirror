import Foundation
import simd
import CoreImage
import CoreVideo

// Camera-space replays. A missing shoulder is absent, never synthesized in the
// input joint dictionary. The truth for each frame is known before fitting.
@main enum HoldChecks {
    static var count=0
    static func check(_ pass:Bool,_ note:String) {
        guard pass else {fatalError(note)}
        count+=1
    }
    static func make(_ w:Int,_ h:Int,_ type:OSType)->CVPixelBuffer {
        var pixel:CVPixelBuffer?
        let options=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,w,h,type,options,&pixel)==0)
        return pixel!
    }
    static let base=make(1000,600,kCVPixelFormatType_32BGRA)
    static let span:Float=300
    static func sample(_ index:Int,_ center:V2,_ headShift:V2 = .zero,
                       shoulder:Int=0,mask:Bool=true,head:Bool=true,face:Bool=true,
                       yaw:Float=0,gape:Float=0,slope:Float=0,arms:Bool=false,
                       measured:Bool=false)->PoseFrame {
        let u=unit(V2(1,slope)),v=perpendicular(u)
        let headCenter=center+V2(0,-0.61)*span+headShift
        let box=HeadBox(center:headCenter,size:V2(repeating:150+gape),yaw:yaw,pitch:0)
        let eyes=headCenter-V2(0,23),gap=V2(30*cos(yaw),0)
        var features=FaceFit(leftEye:eyes+gap,rightEye:eyes-gap,chin:headCenter+V2(0,68+gape),yaw:yaw,pitch:0,gape:gape)
        features.anchors=FaceAnchors(root:eyes,nose:eyes+V2(0,30),upperLip:eyes+V2(0,48),
            lowerLip:eyes+V2(0,53+gape),leftTemple:eyes+V2(61,0),rightTemple:eyes-V2(61,0))
        var j=[String:Landmark]()
        func point(_ name:String,_ p:V2) {
            j[name]=Landmark(x:Double(p.x)/1000,y:Double(p.y)/600,confidence:0.95)
        }
        for side in [-1,1] where shoulder==0 || shoulder==side {
            point(side>0 ? "left_shoulder":"right_shoulder",center+u*Float(side)*span*0.5)
        }
        if measured {point("neck",center)}
        var matte:CVPixelBuffer?
        if mask {
            let b=make(250,150,kCVPixelFormatType_OneComponent8)
            CVPixelBufferLockBaseAddress(b,[])
            defer {CVPixelBufferUnlockBaseAddress(b,[])}
            let row=CVPixelBufferGetBytesPerRow(b)
            let ptr=CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt8.self)
            for y in 0..<150 {
                for x in 0..<250 {
                    let p=V2(Float(x*4+2),Float(y*4+2))
                    let a=simd_dot(p-center,u)/span
                    let d=simd_dot(p-center,v)/span
                    let body=abs(a)<0.685 && d > -0.17 && d<1.62
                    let arm=arms && abs(a)<1.1 && d > -0.08 && d<0.095
                    let hair=abs(p.x-headCenter.x)<68 && abs(p.y-headCenter.y)<112
                    let neck=abs(a)<0.147 && d > -0.40 && d < 0.03
                    ptr[y*row+x]=(body || neck || hair || arm) ? 255:0
                }
            }
            matte=b
        }
        return PoseFrame(pixelBuffer:base,time:Double(index)/30,personCount:j.isEmpty ? 0:1,joints:j,
                         mask:matte,face:head && face ? features:nil,head:head ? box:nil)
    }
    struct Replay {
        var turn=TurnTracker()
        var reg=Registration()
        var fit=PersonalFit()
        mutating func update(_ f:PoseFrame,drop:Bool=false)->TrackingFit? {
            let r=reg.update(joints:f.joints,people:f.personCount,width:f.width,height:f.height,time:f.time)
            let q=fit.update(f,fit:r)
            return turn.update(f,refined:drop ? nil:q,partial:r?.partial ?? true,aspect:nil,eyes:nil)
        }
    }
    static func testMotion(_ side:Int) {
        var p=Replay()
        let start=V2(504,379)
        for i in 0...8 {_=p.update(sample(i,start))}
        var worst:Float=0, worstYaw:Float=0
        for i in 9...60 {
            let dt=Float(i-8)
            let c=start+V2(1.28*dt,-0.83*dt)
            let nod=sin(dt*0.14)
            let h=V2(22*nod,53*nod)
            let f=sample(i,c,h,shoulder:side,yaw:nod*0.74,gape:36*abs(nod),slope:0.095*sin(dt*0.062))
            guard let s=p.update(f) else {fatalError("dropped a well-supported single shoulder")}
            check(!s.bridging && s.opacity>0.995,"single supported shoulder was stale")
            let error=simd_distance(s.projection.origin,c)
            worst=max(worst,error)
            worstYaw=max(worstYaw,abs(s.yaw))
            check(abs(simd_length(s.projection.right)*320-span)<9,"a moving face changed trunk size")
        }
        print("one shoulder",side,"maximum center error",worst,"yaw",worstYaw)
        check(worst<11,"single shoulder tracking")
        check(worstYaw<0.075,"head dragged torso")
    }
    static func testGaps() {
        let c=V2(500,380)
        var p=Replay()
        let first=p.update(sample(0,c))!
        let second=p.update(sample(1,c,V2(21,-13),face:false))!
        let anchor=first.face!.anchors!.nose+V2(21,-13)
        check(simd_distance(second.face!.anchors!.nose,anchor)<0.01,"dense landmarks moved with chest")
        let rotated=p.update(sample(2,c,face:false,yaw:0.93))!
        check(rotated.face==nil && rotated.head!.yaw>0.90,"stale frontal features during fast profile")
        let open=p.update(sample(3,c,gape:38))!
        check((open.face?.gape ?? 0)>34,"jaw response")
        var worst:Float=0
        for i in 4...22 {
            let h=V2(0,48*sin(0.19*Float(i)))
            let x=p.update(sample(i,c,h,shoulder:2,gape:38))!
            worst=max(worst,simd_distance(x.projection.origin,first.projection.origin))
        }
        print("mask-supported nod with no shoulder points, maximum center drift",worst)
        check(worst<7,"face moved the chest through an independent nod")
        var last:TrackingFit?
        for i in 23...45 {
            last=p.update(sample(i,c,shoulder:2,mask:false))
        }
        check(last==nil,"face alone kept obsolete torso alive")
        for i in 46...59 {
            let x=p.update(sample(i,c),drop:true)
            check(x?.bridging==false,"ignored a valid independent shoulder pair")
        }
        for i in 60...75 {
            let x=p.update(sample(i,c,arms:true,measured:true))
            check(x?.bridging==false && abs(x!.yaw)<0.08,"outstretched arms triggered profile")
        }
        for i in 76...98 {last=p.update(sample(i,c,shoulder:1,mask:false,head:false))}
        check(last==nil,"a single shoulder kept obsolete torso alive")
        check(p.update(sample(99,c))?.opacity==1,"fresh recovery")
        let multiple=PoseFrame(pixelBuffer:base,time:4,personCount:2,joints:[:])
        check(p.update(multiple)==nil,"identity boundary")
        check(p.update(sample(121,c,shoulder:1))==nil,"no warm pose on identity change")
    }
    static func transition() {
        var tracker=TurnTracker()
        let c=V2(500,355), a=V2(span/320,0)
        let p=Projection(origin:c,right:a,down:V2(-0.29,0.98))
        var last=p
        for i in 0...15 {
            let f=sample(i,c)
            let partial=i>=5
            let q=partial ? Projection(origin:c,right:a,down:perpendicular(a)):p
            let r=RefinedFit(projection:q,joints:f.joints,yaw:0)
            let b=tracker.update(f,refined:r,partial:partial,aspect:nil,eyes:nil)!.projection
            check(simd_distance(last.down,b.down)<0.034,"trunk straightened abruptly as hips left the frame")
            if i==10 {check(b.down.x < -0.18,"lean lost on entering crop")}
            last=b
        }
    }
    static func profile() {
        let ratio:Float=1.62, top=V2(480,165)
        let mask=make(250,150,kCVPixelFormatType_OneComponent8)
        CVPixelBufferLockBaseAddress(mask,[])
        let ptr=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
        for y in 0..<150 {
            for x in 0..<250 {
                let half=y<27 ? 12:y<36 ? 7:17
                ptr[y*CVPixelBufferGetBytesPerRow(mask)+x]=abs(x-120)<half && y>1 ? 255:0
            }
        }
        CVPixelBufferUnlockBaseAddress(mask,[])
        func frame(_ i:Int,_ side:Float,span:Float=180,pair:Bool=false,eye:Float?=nil)->PoseFrame {
            var j=[String:Landmark]()
            func put(_ key:String,_ p:V2) {
                j[key]=Landmark(x:Double(p.x)/1000,y:Double(p.y)/600,confidence:0.9)
            }
            for s:Float in [-1,1] where s==side || pair {
                let name=s>0 ? "right_":"left_"
                let offset=V2(pair ? -s*3:0,0)
                put(name+"shoulder",top+offset)
                put(name+"hip",top+offset+V2(0,span*ratio))
            }
            let head=eye.map{HeadBox(center:top-V2(0,0.59*span),size:V2(0.42,0.52)*span,yaw:$0,pitch:0)}
            return PoseFrame(pixelBuffer:base,time:Double(i)/30,personCount:1,joints:j,mask:mask,head:head)
        }
        for side:Float in [-1,1] {
            // A profile only 30 pixels wide can continue below the
            // acquisition floor while its own torso is still measured.
            var small=ProfileTracker()
            func distant(_ f:PoseFrame,group:Bool=true)->TrackingFit? {
                small.update(f,tracked:nil,torsoRatio:ratio,group:group)
            }
            check(distant(frame(0,side,span:30,pair:true,eye:side))==nil,"tiny profile acquired")
            check(distant(frame(1,side,span:38,pair:true,eye:side)) != nil,"profile acquisition")
            for i in 2...10 {
                let follow=distant(frame(i,side,span:30,pair:true,eye: -side))
                check(follow != nil && !follow!.bridging && follow!.yaw*side>1,"lost distant profile")
            }
            check(distant(frame(11,side,span:30,pair:true),group:false)==nil,"tiny solo")
            check(distant(frame(12,side,span:30))==nil,"unsupported distant profile")
            check(distant(frame(13,side,span:24,pair:true))==nil,"unresolved profile")
            check(distant(frame(16,side,span:30,pair:true,eye:side))==nil,"stale profile")
            var p=ProfileTracker()
            func update(_ f:PoseFrame)->TrackingFit? {p.update(f,tracked:nil,torsoRatio:ratio)}
            let first=update(frame(0,side))!
            check(abs(first.yaw-side*Float.pi/2)<0.01,"single side polarity")
            check(simd_distance(first.projection.at(0,812),top+V2(0,180*ratio))<0.01,"hip registration")
            for i in 1...20 {
                let x=update(frame(i,side,pair:true,eye: -side*1.25))!
                check(abs(x.yaw-first.yaw)<0.01,"head turn reversed camera side")
                check(abs(simd_length(x.projection.right)*320-180)<0.01,"overlap shrank torso")
            }
            for (i,part) in ["hip","shoulder"].enumerated() {
                let f=frame(21+i,side,eye:side)
                let j=f.joints.filter{!$0.key.hasSuffix(part)}
                let crop=PoseFrame(pixelBuffer:base,time:f.time,personCount:1,joints:j,mask:mask,head:f.head)
                let x=update(crop)!
                check(x.partial && !x.bridging && simd_distance(x.projection.origin,top)<6,"profile crop "+part)
            }
            var last:TrackingFit?
            for i in 23...36 {
                let f=frame(i,side,span:220,eye:side)
                let j=f.joints.filter{!$0.key.hasSuffix("hip")}
                last=update(PoseFrame(pixelBuffer:base,time:f.time,personCount:1,joints:j,mask:mask,head:f.head))
            }
            check(abs(simd_length(last!.projection.right)*320-220)<2,"cropped profile froze distance")
            for i in 37...49 {last=update(frame(i,side,span:165,pair:true))}
            check(abs(simd_length(last!.projection.right)*320-165)<2,"side distance recovery")
            check(update(PoseFrame(pixelBuffer:base,time:1.7,personCount:2,joints:[:]))==nil,"profile multi")
            check(update(frame(52,side,pair:true))==nil,"profile polarity crossed identity boundary")
            check(update(frame(53,side,pair:true,eye:side)) != nil,"signed head cue at overlap")
            var bend=ProfileTracker()
            _=bend.update(frame(0,side),tracked:nil,torsoRatio:ratio)
            for i in 1...16 {
                let angle=Float(i)*0.082
                let v=V2(-side*sin(angle),cos(angle))
                var j=frame(i,side).joints
                let end=top+v*180*ratio
                j[side>0 ? "right_hip":"left_hip"]=Landmark(x:Double(end.x/1000),y:Double(end.y/600),confidence:0.94)
                let bent=PoseFrame(pixelBuffer:base,time:Double(i)/30,personCount:1,joints:j)
                let solved=bend.update(bent,tracked:nil,torsoRatio:ratio)
                check(solved != nil && abs(simd_length(solved!.projection.right)*320-180)<1,"lean collapsed side pose")
            }
            // A real hip hinge moves the shoulders, often hiding one
            // endpoint briefly while the phone still sees the chest.
            let down=V2(-side*sin(1.22),cos(1.22)),across = -perpendicular(down)
            let pivot=top+V2(0,180*ratio),shoulder=pivot-down*180*ratio
            let silhouette=make(250,150,kCVPixelFormatType_OneComponent8)
            CVPixelBufferLockBaseAddress(silhouette,[])
            let bytes=CVPixelBufferGetBaseAddress(silhouette)!.assumingMemoryBound(to:UInt8.self)
            for y in 0..<150 {
                for x in 0..<250 {
                    let d=V2(Float(x*4+2),Float(y*4+2))-shoulder
                    let body=abs(simd_dot(d,across))<64 && (-24...320).contains(simd_dot(d,down))
                    bytes[y*CVPixelBufferGetBytesPerRow(silhouette)+x]=body ? 255:0
                }
            }
            CVPixelBufferUnlockBaseAddress(silhouette,[])
            var hinge=ProfileTracker()
            func testHinge(_ i:Int,_ hidden:String="",pair:Bool=false)->TrackingFit? {
                var j=frame(i,side,pair:pair).joints
                for key in Array(j.keys) where key.hasSuffix("shoulder") {
                    j[key]=Landmark(x:Double(shoulder.x/1000),y:Double(shoulder.y/600),confidence:0.94)
                }
                if !hidden.isEmpty {j=j.filter{!$0.key.hasSuffix(hidden)}}
                let f=PoseFrame(pixelBuffer:base,time:Double(i)/30,personCount:1,joints:j,mask:silhouette)
                return hinge.update(f,tracked:nil,torsoRatio:ratio)
            }
            _=hinge.update(frame(0,side),tracked:nil,torsoRatio:ratio)
            check(testHinge(3,pair:true) != nil,"fixed hip lost camera polarity")
            for i in 4...8 {_=testHinge(i)}
            for (i,missing) in ["hip","shoulder"].enumerated() {
                let held=testHinge(i+9,missing)
                check(held?.bridging==true && held?.partial==true,"deep one-anchor gap "+missing)
            }
            check(testHinge(19,"hip")==nil,"deep bridge renewed itself")
            check(testHinge(35,pair:true)==nil,"ambiguous deep restart without polarity")
            let resumed=testHinge(36)
            check(resumed?.bridging==false && (resumed?.yaw ?? 0)*side>1.2,"deep restart requires no upright detour")
            check(update(PoseFrame(pixelBuffer:base,time:1.8,personCount:0,joints:[:],mask:mask))==nil,
                  "unidentified mask kept an obsolete profile")
        }
    }
    static func publicCrop(_ folder:String) throws {
        let url=URL(fileURLWithPath:folder,isDirectory:true).appendingPathComponent("laptop720b.jpg")
        let image=CIImage(contentsOf:url)!
        let b=make(Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA)
        CIContext().render(image,to:b)
        let f=try PoseDetector().detect(b,time:0)
        for side in ["left_","right_"] {
            var p=Replay()
            let start=p.update(f)!
            var joints=f.joints
            joints[side+"shoulder"]=nil
            joints["neck"]=nil
            var end=start
            for i in 1...28 {
                let s=PoseFrame(pixelBuffer:b,time:Double(i)/30,personCount:1,joints:joints,mask:f.mask,face:f.face,head:f.head)
                guard let update=p.update(s) else {fatalError("lost laptop crop")}
                end=update
            }
            let drift=simd_distance(end.projection.origin,start.projection.origin)
            print(side,"laptop center drift",drift,"axis",end.projection.right)
            check(!end.bridging && drift<19,"laptop center lost")
            check(end.joints[side+"elbow_extended"] != nil,"cropped sleeve disappeared")
        }
    }
    static func main() throws {
        testMotion(-1);testMotion(1);testGaps();transition();profile()
        if CommandLine.arguments.count>1 {try publicCrop(CommandLine.arguments[1])}
        print("PASS",count,"shoulder recovery and face continuity checks")
    }
}

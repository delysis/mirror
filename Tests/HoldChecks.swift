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
        testMotion(-1);testMotion(1);testGaps();transition()
        if CommandLine.arguments.count>1 {try publicCrop(CommandLine.arguments[1])}
        print("PASS",count,"shoulder recovery and face continuity checks")
    }
}

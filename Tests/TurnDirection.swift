import CoreImage
import CoreVideo
import Foundation
import simd

// Synthetic projection, occlusion and garment motion use unmirrored camera x.
// Optionally pass the directory of public MediaPipe fixtures to check Vision.
// This target never opens a camera.
@main enum TurnDirection {
    static var count=0
    static func check(_ ok:Bool, _ reason:String) {
        guard ok else {fatalError(reason)}
        count += 1
    }
    static func buffer(_ width:Int,_ height:Int) -> CVPixelBuffer {
        var result:CVPixelBuffer?
        let options = [kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,options,&result)==0)
        return result!
    }
    static let size=V2(800,600)
    static let span:Float=200
    struct Replay {
        var tracker=TurnTracker()
        var index=0
        let camera=buffer(800,600)
        var shirt=false
        mutating func step(_ angle:Float,_ head:Float?, near:Float=0, missingEar:Float=0,
                           translate:Float=0) -> TrackingFit {
            let center=V2(400+translate,185), c=cos(angle)
            if index==0 || shirt {
                CVPixelBufferLockBaseAddress(camera,[])
                let bytes=CVPixelBufferGetBaseAddress(camera)!.assumingMemoryBound(to:UInt8.self)
                let stride=CVPixelBufferGetBytesPerRow(camera)
                memset(bytes,80,600*stride)
                // A narrow asymmetric seam, 0.205 spans anterior to the
                // shoulder line. The person also translates laterally.
                if shirt {
                    let x=center.x+span*0.205*sin(angle)
                    for k in -50...50 {
                        let u=Float(k)/(span*c)
                        let luma:Int = abs(u)<0.018 ? 230 : (0.052...0.089).contains(u) ? 150:80
                        if luma==80 {continue}
                        for y in 190...275 {
                            let i=y*stride+(Int(x.rounded())+k)*4
                            bytes[i]=UInt8(luma); bytes[i+1]=UInt8(luma); bytes[i+2]=UInt8(luma)
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(camera,[])
            }
            var joints=[String:Landmark]()
            func mark(_ name:String,_ x:Float,_ y:Float,_ strength:Double=0.96) {
                let pos=(center+V2(x,y)*span)/size
                joints[name]=Landmark(x:Double(pos.x),y:Double(pos.y),confidence:strength)
            }
            let a=head ?? 0
            for side:Float in [-1,1] {
                let prefix=side>0 ? "left_":"right_"
                let confidence = near*side>0 ? 0.37:0.95
                mark(prefix+"shoulder",side*c*0.5,0,confidence)
                mark(prefix+"elbow",side*c*0.62,0.73,confidence)
                mark(prefix+"hip",side*c*0.29,1.5,confidence)
                mark(prefix+"eye",side*cos(a)*0.098+0.18*sin(a),-0.63)
                if side != missingEar {mark(prefix+"ear",side*0.19*cos(a),-0.56)}
            }
            mark("nose",0.28*sin(a),-0.50)
            let eyes=center+span*V2(0.18*sin(a),-0.63)
            let face=head.map {angle in
                FaceFit(leftEye:eyes+V2(0.098*span*cos(angle),0),rightEye:eyes-V2(0.098*span*cos(angle),0),
                        chin:eyes+V2(0,0.31*span),yaw:angle,pitch:0)
            }
            let box=head.map {HeadBox(center:eyes+V2(0,21),size:V2(98,98),yaw:$0,pitch:0)}
            let f=PoseFrame(pixelBuffer:camera,time:Double(index)/30,personCount:1,joints:joints,face:face,head:box)
            index+=1
            let q=Projection(origin:center,right:V2(c*span/320,0),down:V2(0,1.5*span/503))
            let refined=RefinedFit(projection:q,joints:joints,yaw:0)
            return tracker.update(f,refined:refined,partial:false,aspect:nil,eyes:nil)!
        }
    }
    static func geometry(_ q:Projection, face:FaceFit?, box:HeadBox?, frameSize:V2,
                         sign:Float, torso:Float) {
        let m=PoseMap(frameSize:frameSize,joints:[:],face:face,head:box)
        let rig=Rig(q,map:m,trim:Trim(),plate:.whole,yaw:torso)
        let chest=rig.transforms[0], skull=rig.transforms[1]
        let front=chest.point(0,1190,y:-160), rear=chest.point(0,1190,y:0)
        let nose=skull.point(0,1518,y:-190), occiput=skull.point(0,1518,y:-30)
        check((front.x-rear.x)*sign>1,"sternum projection")
        check((nose.x-occiput.x)*sign>1,"skull projection")
        check(-320*chest.depth.x*sign>0,"right shoulder approaches on positive yaw")
        let reflectedNose=frameSize.x-nose.x, reflectedRear=frameSize.x-occiput.x
        check((reflectedNose-reflectedRear)*sign < -1,"one presentation mirror reverses both")
    }
    static func replay(_ sign:Float) {
        var p=Replay()
        // An earlier glance in the opposite direction or a missing ear must
        // never set the sign of a subsequent turn with the face straight.
        for _ in 0..<16 {check(abs(p.step(0,-sign).yaw)<0.01,"independent head")}
        for _ in 0..<8 {check(abs(p.step(0.74*sign,-sign).yaw)<0.01,"preexisting glance is not a body cue")}
        for _ in 0..<12 {check(abs(p.step(0,nil,missingEar:-sign).yaw)<0.01,"ear dropout")}
        for _ in 0..<18 {check(abs(p.step(0.84*sign,nil,missingEar:-sign).yaw)<0.01,"ambiguous sign")}
        var fit=p.step(0.93*sign,0,near:sign)
        for _ in 0..<20 {fit=p.step(0.93*sign,0,near:sign)}
        check(fit.yaw*sign>0.81,"near side after contrary glance")
        for _ in 0..<30 {check(p.step(0.93*sign,-sign).yaw*sign>0.80,"independent head counter-rotation")}
        for _ in 0..<2 {check(p.step(0.93*sign,-sign,near:-sign).yaw*sign>0.80,"brief joint swap")}
        for _ in 0..<8 {fit=p.step(0.93*sign,sign,near:sign)}
        geometry(fit.projection,face:fit.face,box:fit.head,frameSize:size,sign:sign,torso:fit.yaw)
        // Even one square frame must release the previous excursion's sign,
        // irrespective of how much the displayed angle still lags the turn.
        _=p.step(0,nil)
        for _ in 0..<28 {fit=p.step(-1.04*sign,-sign)}
        check(fit.yaw*sign < -0.91,"fast reversal through front")
        // A late, persistent near-side observation must be able to correct a
        // wrong early inference without a compulsory return to neutral.
        for _ in 0..<32 {fit=p.step(1.05*sign,sign,near:sign)}
        check(fit.yaw*sign>0.95,"repair initial direction")
        var printed=Replay(shirt:true)
        for _ in 0..<6 {_=printed.step(0,-sign)}
        var wrong:Float=0
        for i in 0..<42 {
            let angle=sign*min(1,Float(i)*0.045)
            fit=printed.step(angle,-sign,translate:-sign*Float(i)*1.5)
            wrong=min(wrong,fit.yaw*sign)
        }
        print("shirt motion",sign,"worst opposite angle",wrong,"settled",fit.yaw)
        check(wrong > -0.08 && fit.yaw*sign>0.89,"chest motion outranks opposing face")
        var plain=Replay()
        for _ in 0..<12 {_=plain.step(0,nil)}
        for _ in 0..<20 {fit=plain.step(1.06*sign,0.93*sign)}
        for _ in 0..<24 {fit=plain.step(1.06*sign,-0.9*sign)}
        check(fit.yaw*sign>0.95,"stationary torso ignores new head sign")
        check((fit.face?.yaw ?? 0)*sign < -0.8,"head remains independent")
    }
    static func waistReplay(_ sign:Float) {
        var motion=Motion()
        let pixels=buffer(800,600)
        var worst:Float=0,settled:Float=0
        for frame in 0..<64 {
            let t=Double(frame)/30
            let angle=sign*clipped((Float(frame)-10)*0.029,0,0.81)
            let center=V2(470-sign*Float(frame)*2.5,447)
            let pair=span*(87/320)*cos(angle)
            let x=center.x+span*0.214*sin(angle)
            CVPixelBufferLockBaseAddress(pixels,[])
            let stride=CVPixelBufferGetBytesPerRow(pixels)
            let bytes=CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to:UInt8.self)
            memset(bytes,60,stride*600)
            for k in -45...45 {
                let u=Float(k)/(span*cos(angle))
                let c:UInt8=abs(u)<0.018 ? 230:(0.052...0.089).contains(u) ? 150:60
                for y in 385...445 {
                    let i=y*stride+(Int(x.rounded())+k)*4
                    bytes[i]=c;bytes[i+1]=c;bytes[i+2]=c
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels,[])
            var marks=[String:Landmark]()
            for (name,dx) in [("left_hip",pair),("right_hip",-pair)] {
                marks[name]=Landmark(x:Double((center.x+dx)/size.x),y:Double(center.y/size.y),confidence:0.95)
            }
            let map=PoseMap(frameSize:size,joints:marks)
            let video=PoseFrame(pixelBuffer:pixels,time:t,personCount:1,joints:marks)
            let p=Projection(origin:center-V2(0,315),right:V2(0.625,0),down:V2(0,0.625))
            let state=motion.update(map,p,yaw: -angle*0.64,time:t,mask:nil,shape:nil,
                                    spatial:nil,raw:marks,source:video)
            worst=min(worst,state.hipYaw*sign)
            settled=state.hipYaw*sign
            if frame<10 {check(abs(state.hipYaw)<0.01,"translation changes hip angle")}
        }
        print("Waist turn without depth",sign,"worst opposite angle",worst,"settled",settled)
        check(worst > -0.13 && settled>0.68,"waist seam overrules counter-rotated shoulders")
    }
    static func vision(_ path:String) throws {
        let folder=URL(fileURLWithPath:path,isDirectory:true)
        let image=CIImage(contentsOf:folder.appendingPathComponent("pose.jpg"))!
        let context=CIContext()
        for sign:Float in [-1,1] {
            let img=sign<0 ? image:image.oriented(.upMirrored)
            let pixels=buffer(Int(img.extent.width),Int(img.extent.height))
            context.render(img,to:pixels)
            let f=try PoseDetector().detect(pixels,time:0)
            guard let box=f.head, let nose=f.joints["nose"],
                  let ear=f.joints[sign<0 ? "left_ear":"right_ear"] else {fatalError("profile landmarks")}
            let measured=Float(nose.x-ear.x)*Float(f.width)
            print("Vision",sign,"nose minus near ear, px",measured,"box radians",box.yaw,"face",f.face?.yaw as Any)
            check(measured*sign>8,"measured nose-to-ear direction")
            check(box.yaw*sign>0.5,"Vision yaw follows camera pixels")
            if let face=f.face {check(face.yaw==box.yaw,"dense and rectangle signs agree")}
            let scale=box.size.y/151
            let q=Projection(origin:box.center+V2(0,scale*180),right:V2(scale,0),down:V2(0,scale))
            geometry(q,face:f.face,box:box,frameSize:V2(Float(f.width),Float(f.height)),sign:sign,torso:box.yaw)
        }
    }
    static func main() throws {
        waistReplay(-1);waistReplay(1)
        for sign:Float in [-1,1] {replay(sign)}
        if CommandLine.arguments.count>1 {try vision(CommandLine.arguments[1])}
        print("PASS",count,"turn-direction checks")
    }
}

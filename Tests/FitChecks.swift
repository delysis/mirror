import CoreImage
import CoreVideo
import Foundation
import simd

// All fixtures are generated geometry or the optional public MediaPipe stills.
// No camera or camera permission is needed for this executable.
@main enum FitChecks {
    static var count=0
    static func test(_ ok:Bool,_ label:String) {
        if !ok {fatalError(label)}
        count += 1
    }
    static func buffer(_ width:Int,_ height:Int,_ pixel:OSType)->CVPixelBuffer {
        var p:CVPixelBuffer?
        let attr=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,width,height,pixel,attr,&p)==0)
        return p!
    }
    static let camera=buffer(1280,720,kCVPixelFormatType_32BGRA)
    static func sample(_ t:Double, span:Float=250, yaw:Float=0, headAngle:Float?=nil,
                       hips:Bool=true, body:Bool=true, face:Bool=true, mask:Bool=true,
                       single:Bool=false, people:Int=1, move:Float=0, gape:Float=0) -> PoseFrame {
        let a=headAngle ?? yaw, c=cos(yaw)
        var joints=[String:Landmark]()
        let center=V2(640+move,235)
        func pt(_ name:String,_ x:Float,_ y:Float) {
            let p=center+V2(x,y)*span
            joints[name]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.91)
        }
        if body {
            pt("nose",0.28*sin(a),-0.52)
            for side:Float in [-1,1] {
                if single && side*yaw>0 {continue}
                let suffix=side>0 ? "left_":"right_"
                pt(suffix+"shoulder",side*0.5*c,0)
                if hips {pt(suffix+"hip",side*0.27*c,1.47)}
                pt(suffix+"eye",0.19*sin(a)+side*0.10*cos(a),-0.63)
                if abs(a)<0.5 || a*side<0 {pt(suffix+"ear",0.20*side*cos(a),-0.56)}
                pt(suffix+"elbow",side*0.67*c,0.72)
                pt(suffix+"wrist",side*0.6*c,1.24)
            }
        }
        let features=center+span*V2(0.15*sin(a),-0.57)
        let head=HeadBox(center:features,size:V2(repeating:span*0.5),yaw:a,pitch:0)
        var marks=FaceFit(leftEye:features+V2(0.1*cos(a),-0.08)*span,
                          rightEye:features+V2(-0.1*cos(a),-0.08)*span,
                          chin:features+V2(0,0.21)*span,yaw:a,pitch:0)
        marks.gape=gape
        var matte:CVPixelBuffer?
        if mask {
            let m=buffer(320,180,kCVPixelFormatType_OneComponent8)
            CVPixelBufferLockBaseAddress(m,[])
            defer {CVPixelBufferUnlockBaseAddress(m,[])}
            let row=CVPixelBufferGetBytesPerRow(m)
            let raw=CVPixelBufferGetBaseAddress(m)!.assumingMemoryBound(to:UInt8.self)
            let outer:Float=0.69*sqrt(0.29+0.71*c*c)
            for i in 0..<180 {
                let y=(Float(i*4+2)-center.y)/span
                for j in 0..<320 {
                    let x=(Float(j*4+2)-center.x)/span
                    let chest=abs(x)<outer && y > -0.17 && y < 1.65
                    let head=abs(x)<0.225 && y > -0.92 && y < -0.1
                    raw[i*row+j] = chest || head ? 255:0
                }
            }
            matte=m
        }
        return PoseFrame(pixelBuffer:camera,time:t,personCount:people,joints:joints,
                         mask:matte,face:face ? marks:nil,head:face ? head:nil)
    }
    struct Pipeline {
        var registration=Registration()
        var personal=PersonalFit()
        var turn=TurnTracker()
        mutating func update(_ f:PoseFrame) -> TrackingFit? {
            let r=registration.update(joints:f.joints,people:f.personCount,width:f.width,height:f.height,time:f.time)
            let refined=personal.update(f,fit:r)
            return turn.update(f,refined:refined,partial:r?.partial ?? true,
                               aspect:personal.referenceAspect,eyes:personal.referenceEyes)
        }
    }
    static func main() throws {
        var p=Pipeline()
        p.personal.beginCalibration()
        for i in 0..<35 {
            let f=sample(Double(i)/30,span:i==11 ? 208:250)
            _=p.update(f)
        }
        test(p.personal.calibrated && p.personal.progress==nil,"calibration")
        test((0.6...0.75).contains(p.personal.referenceAspect ?? 0),"learned torso")
        test((0.17...0.23).contains(p.personal.referenceEyes ?? 0),"learned face scale")
        let save=p.personal.saved
        test((save?.count ?? 999)<250,"scalar profile")
        var copy=PersonalFit(saved:save)
        test(copy.calibrated && copy.saved==save,"portable profile")
        copy.resetTracking()
        test(copy.calibrated,"restart")
        copy.clearCalibration()
        test(!copy.calibrated && copy.saved==nil,"clear")
        test(!PersonalFit(saved:Data("{}".utf8)).calibrated,"invalid profile rejected")
        p.personal.beginCalibration()
        _=p.update(sample(1.3,body:false,face:false,mask:false,people:0))
        _=p.update(sample(5.8,body:false,face:false,mask:false,people:0))
        test(p.personal.failed && p.personal.progress==nil && p.personal.saved==save,"failed recalibration keeps profile")
        p.personal.beginCalibration()
        p.personal.cancelCalibration()
        test(!p.personal.failed && p.personal.progress==nil,"cancel")
        for partial in [false,true] {
            for sign:Float in [-1,1] {
                var pipe=Pipeline()
                var observed=[Float](), widths=[Float]()
                for i in 0..<70 {
                    let rad=min(1.48,max(0,Float(i-5)*0.043))*sign
                    let f=sample(Double(i)/30,yaw:rad,hips:!partial,single:i>37)
                    guard let out=pipe.update(f) else {fatalError("dropped at turn \(i)")}
                    observed.append(out.yaw)
                    widths.append(simd_length(out.projection.right)*320)
                }
                print("profile",partial,sign,"degrees",observed.last!*180/Float.pi,"span",widths.min()!,widths.max()!)
                test(observed.last!*sign>1.19,"signed profile")
                test(observed.allSatisfy{$0*sign > -0.05},"no yaw inversion")
                test(widths.max()!<282 && widths.min()!>220,"scale on turn")
                var last:TrackingFit?
                for i in 70..<100 {
                    last=pipe.update(sample(Double(i)/30,yaw:1.48*sign,body:false,face:false,people:0,move:Float(i-70)*1.4))
                }
                test(last != nil && last!.bridging && last!.yaw*sign>1.06,"mask-only profile")
                test(last!.projection.origin.x>660,"mask follows body")
                for i in 100..<165 {
                    let rad=max(0,1.48-Float(i-100)*0.045)*sign
                    last=pipe.update(sample(Double(i)/30,yaw:rad,hips:!partial))
                }
                test(abs(last?.yaw ?? 8)<0.055,"reacquisition")
                test(abs(simd_length(last!.projection.right)*320-250)<19,"no drift")
                test(pipe.update(sample(5.6,people:2))==nil,"multiple")
                test(pipe.update(sample(5.7,body:false,face:false,people:0))==nil,"no identity leakage")
            }
        }
        for hips in [false,true] {
            var pipe=Pipeline()
            for i in 0..<48 {
                let scale=max(148,250-Float(i)*3)
                let fit=pipe.update(sample(Double(i)/30,span:scale,hips:hips))!
                test(abs(fit.yaw)<0.125,"step back is not a turn")
                test(abs(simd_length(fit.projection.right)*320-scale)<17,"follow size")
            }
            for i in 48..<75 {
                let fit=pipe.update(sample(Double(i)/30,span:148,headAngle:1.19,hips:hips))!
                test(abs(fit.yaw)<0.12,"isolated head turn")
            }
            let open=pipe.update(sample(2.5,span:148,hips:hips,gape:31))!
            test((open.face?.gape ?? 0)>16,"jaw response")
            let lost=pipe.update(sample(2.69,body:false,face:false,mask:false,people:0))
            test(lost != nil && (0.1...0.95).contains(lost!.opacity),"fade")
            test(pipe.update(sample(3,body:false,face:false,mask:false,people:0)) == nil,"clear on loss")
        }
        // Slow turns expose cumulative zoom errors that a rapid sweep misses.
        for lost in [false,true] {
            var slow = Pipeline()
            var final:TrackingFit?
            var low:Float=999, high:Float=0
            for i in 0..<180 {
                let a=min(1.49,max(0,Float(i-10)*0.012))
                var f=sample(Double(i)/30,yaw:a,hips:false,body:!lost || i<100,
                             face:!lost || i<52,people:lost && i>=100 ? 0:1)
                if let h=f.head {
                    f.head=HeadBox(center:h.center,size:h.size*(1-0.33*sin(a)),yaw:h.yaw,pitch:h.pitch)
                }
                final=slow.update(f)
                guard let pose=final else {fatalError("slow turn loss")}
                let width=simd_length(pose.projection.right)*320
                low=min(low,width); high=max(high,width)
            }
            test(low>222 && high<277,"stable scale through face loss or shrinking box")
            test((final?.yaw ?? 0)>1.33,"slow profile")
        }
        if CommandLine.arguments.count>1 {
            let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
            let ctx=CIContext()
            for name in ["male_full_height_hands","laptop720b","pose"] {
                let image=CIImage(contentsOf:folder.appendingPathComponent(name+".jpg"))!
                let b=buffer(Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA)
                ctx.render(image,to:b)
                let f=try PoseDetector().detect(b,time:0)
                var pipe=Pipeline()
                let v=pipe.update(f)
                test(v != nil,"Vision test \(name)")
                let list=v!.joints.keys.filter{$0.contains("elbow") || $0.hasSuffix("knee")}.sorted()
                print(name,"pose",v!.projection.origin,"width",simd_length(v!.projection.right)*320,list)
                if name == "laptop720b" {
                    for side in ["left_","right_"] {
                        let ext = v!.joints[side+"elbow_extended"]
                        test((ext?.y ?? 0)>1.02 && v!.joints[side+"elbow"] == nil,"cropped shaft")
                    }
                } else {
                    test(!list.contains(where:{$0.hasSuffix("_extended")}),"no synthetic in-frame ends")
                }
                if name != "pose" {
                    pipe.personal.beginCalibration()
                    for i in 1...32 {
                        _=pipe.update(PoseFrame(pixelBuffer:b,time:Double(i)/30,personCount:f.personCount,joints:f.joints,mask:f.mask,face:f.face,head:f.head))
                    }
                    test(pipe.personal.calibrated,"calibration public image")
                    if name == "laptop720b" {
                        for i in 33...40 {
                            let jitter=Double(i%3-1)*0.002
                            var joints=f.joints.mapValues { Landmark(x:$0.x+jitter,y:$0.y,confidence:$0.confidence) }
                            // Two blank masks and a false bottom-edge elbow.
                            if i==38 {joints["left_elbow"]=Landmark(x:0.68,y:0.99,confidence:0.84)}
                            let frame=PoseFrame(pixelBuffer:b,time:Double(i)/30,personCount:1,joints:joints,
                                                mask:i==35 || i==36 ? nil:f.mask,face:f.face,head:f.head)
                            let fit=pipe.update(frame)!
                            for side in ["left_","right_"] {
                                test((fit.joints[side+"elbow_extended"]?.y ?? 0)>1.02 && fit.joints[side+"elbow"] == nil,
                                     "cropped arm continuity")
                            }
                        }
                    }
                }
            }
        }
        print("PASS", count, "fit checks")
    }
}

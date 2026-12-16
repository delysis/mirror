import CoreImage
import Foundation
import simd

/// Synthetic silhouettes have known, independently controllable widths and
/// thicknesses. The optional final two tests exercise public image fixtures.
@main enum ScanChecks {
    static var count=0
    static func check(_ ok:Bool,_ label:String) {
        precondition(ok,label)
        count += 1
    }
    static func buffer(_ w:Int,_ h:Int,_ format:OSType)->CVPixelBuffer {
        var b:CVPixelBuffer?
        let a=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
        precondition(CVPixelBufferCreate(nil,w,h,format,a,&b)==kCVReturnSuccess)
        return b!
    }
    static let base=buffer(1280,720,kCVPixelFormatType_32BGRA)
    static func fixture(yaw:Float,waist:Float=0.82,depth:Float=0.62,shoulders:Float=128) -> PoseFrame {
        let span=shoulders, o=V2(640,153)
        let c=cos(yaw),s=sin(yaw)
        func apparent(_ w:Float,_ d:Float)->Float {sqrt((w*c)*(w*c)+(d*s)*(d*s))}
        let mask=buffer(640,360,kCVPixelFormatType_OneComponent8)
        precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
        let row=CVPixelBufferGetBytesPerRow(mask)
        let bytes=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
        for i in 0..<360 {
            let y=(Float(i*2+1)-o.y)/span
            let w:Float
            switch y {
            case -0.96 ..< -0.35: w=apparent(0.49,0.64)
            case -0.35 ..< -0.17:w=apparent(0.34,0.41)
            case -0.17 ..< 0.18:w=apparent(1.38,0.73)
            case 0.18 ..< 0.69:w=apparent(1.04,0.72)
            case 0.69 ..< 1.21:w=apparent(waist,depth)
            case 1.21 ..< 1.7:w=apparent(1.03,0.68)
            default:w=0
            }
            for j in 0..<640 {
                let x=abs((Float(j*2+1)-o.x)/span)
                let arm=(0.09...1.48).contains(y) && abs(yaw)<0.38 && abs(x-(0.59+0.37*min(y,0.78)))<0.123
                let leg=(1.62...4.12).contains(y) && abs(x-0.27*abs(c))<(y<2.75 ? 0.18:0.14)
                bytes[i*row+j]=(x<w*0.5 || arm || leg) ? 255:0
            }
        }
        CVPixelBufferUnlockBaseAddress(mask,[])
        var joints=[String:Landmark]()
        func point(_ id:String,_ x:Float,_ y:Float) {
            let p=o+V2(x,y)*span
            joints[id]=Landmark(x:Double(p.x)/1280,y:Double(p.y)/720,confidence:0.94)
        }
        point("nose",0.24*s,-0.56)
        for sign:Float in [-1,1] {
            let side=sign == 1 ? "left_":"right_"
            point(side+"shoulder",0.5*c*sign,0)
            point(side+"hip",0.27*c*sign,1.50)
            point(side+"eye",0.15*s+0.095*sign*c,-0.64)
            point(side+"elbow",0.885*sign*c,0.78)
            point(side+"wrist",0.885*sign*c,1.43)
            point(side+"knee",0.27*sign*c,2.83)
            point(side+"ankle",0.27*sign*c,3.98)
        }
        let center=o+V2(0.15*s,-0.64)*span
        let head=HeadBox(center:center+V2(0,span*0.1),size:V2(repeating:span*0.5),yaw:yaw,pitch:0)
        let face=FaceFit(leftEye:center+V2(span*0.095*c,0),rightEye:center-V2(span*0.095*c,0),
                         chin:center+V2(0,0.295*span),yaw:yaw,pitch:0)
        var extras=ExtremityPose()
        var hand=[V2?](repeating:nil,count:21)
        let wrist=o+V2(-0.885,1.43)*span
        hand[0]=wrist
        hand[5]=wrist+V2(-0.091,0.24)*span
        hand[9]=wrist+V2(0,0.27)*span
        hand[12]=wrist+V2(0,0.54)*span
        hand[17]=wrist+V2(0.091,0.24)*span
        extras.hands[0]=ExtremityPose.Hand(points:hand)
        extras.feet[0]=ExtremityPose.Foot(direction:V2(0.53*s,0.16)*span)
        return PoseFrame(pixelBuffer:base,time:0,personCount:1,joints:joints,mask:mask,face:face,head:head,extremities:extras)
    }
    struct Run {
        var body=PersonalFit(), registration=Registration(), turn=TurnTracker()
        var n=0
        mutating func step(_ f:PoseFrame,frames:Int) {
            for _ in 0..<frames {
                n+=1
                let frame=PoseFrame(pixelBuffer:f.pixelBuffer,time:Double(n)/30,personCount:f.personCount,joints:f.joints,
                                    mask:f.mask,face:f.face,head:f.head,extremities:f.extremities)
                let fit=registration.update(joints:f.joints,people:f.personCount,width:f.width,height:f.height,time:frame.time)
                let refined=body.update(frame,fit:fit)
                let t=turn.update(frame,refined:refined,partial:fit?.partial ?? true,aspect:body.referenceAspect,eyes:body.referenceEyes)
                body.scanFrame(frame,tracked:t)
            }
        }
    }
    static func sweep(_ sign:Float,_ waist:Float,_ depth:Float) -> ScanShape {
        let front=fixture(yaw:0,waist:waist,depth:depth)
        var run=Run()
        run.body.beginScan()
        run.step(front,frames:50)
        print("front",String(describing:run.body.scanStatus))
        check(run.body.scanStatus?.stage == .side,"side prompt")
        run.step(front,frames:45)
        check(run.body.scanStatus?.quality == .turn && run.body.shape==nil,"same view cannot supply depth")
        for i in 1...13 {run.step(fixture(yaw:Float(i)*0.111*sign,waist:waist,depth:depth),frames:2)}
        let side=fixture(yaw:1.46*sign,waist:waist,depth:depth)
        run.step(side,frames:65)
        print("side",String(describing:run.body.scanStatus))
        check(run.body.scanStatus?.stage == .returning,"return prompt")
        run.step(front,frames:70)
        check(run.body.scanStatus==nil && run.body.calibrated && !run.body.failed,"finished")
        let shape=run.body.shape!
        print("shape",shape.frontViews,shape.sideViews,shape.headWidth ?? 0,shape.neckWidth ?? 0,
              shape.chestWidth ?? 0,shape.waistWidth ?? 0,shape.hipWidth ?? 0,shape.torsoLength ?? 0,shape.bands[17],shape.limbs[0])
        check(shape.frontViews>=18 && shape.sideViews>=9,"independent sample counts")
        check(abs((shape.waistWidth ?? 0)-waist)<0.08,"frontal waist")
        check(abs(shape.bands[17].w-depth)<0.10,"sagittal waist")
        check(abs((shape.torsoLength ?? 0)-1.50)<0.10,"torso length")
        check(abs((shape.neckWidth ?? 0)-0.34)<0.07,"neck width")
        check(abs((shape.headHeight ?? 0)-0.615)<0.10,"head height")
        check(abs((shape.headDepth ?? 0)-0.64)<0.10,"head depth")
        check(shape.limbs[0].y>0.69 && shape.limbs[0].z>0.17,"humeral length and width")
        check(shape.limbs[6].y>1.04 && shape.limbs[6].z>0.23,"femoral length and width")
        check(shape.limbs[4].y>0.45 && shape.limbs[4].z>0.16,"observed hand")
        check(shape.limbs[10].y>0.45,"observed foot")
        check(shape.limbs[5]==V4(1,0,0,1) && shape.limbs[11]==V4(1,0,0,1),"missing hand and foot neutral")
        let saved=run.body.saved!
        check(saved.count<7000 && !String(decoding:saved,as:UTF8.self).contains("origin"),"only dimensionless values")
        let copy=PersonalFit(saved:saved)
        check(copy.saved==saved && copy.shape?.bands==shape.bands,"reload")
        run.body.beginScan()
        run.step(front,frames:45)
        run.body.cancelCalibration()
        check(run.body.saved==saved,"cancel preserves prior scan")
        run.body.beginScan()
        run.step(front,frames:46)
        run.step(PoseFrame(pixelBuffer:base,time:0,personCount:0,joints:[:]),frames:70)
        check(run.body.scanStatus?.stage == .front && run.body.scanStatus?.count==0,"empty room resets unfinished scan")
        run.body.beginScan()
        run.step(front,frames:46)
        run.step(PoseFrame(pixelBuffer:base,time:0,personCount:2,joints:[:]),frames:1)
        check(run.body.scanStatus?.quality == .single && run.body.scanStatus?.stage == .front,"multiple people reset")
        run.body.scanFrame(PoseFrame(pixelBuffer:base,time:150,personCount:0,joints:[:]),tracked:nil)
        check(run.body.failed && run.body.saved==saved,"timeout preserves prior scan")
        run.body.clearCalibration()
        check(run.body.saved==nil && !run.body.calibrated,"erase")
        return shape
    }
    static func main() throws {
        let a=sweep(1,0.81,0.58),b=sweep(-1,1.08,0.79)
        check(b.bands[17].x>a.bands[17].x+0.06,"different fitted waist widths")
        check(b.bands[17].y>a.bands[17].y+0.06,"different fitted side depths")
        var run=Run()
        run.body.beginScan(frontOnly:true)
        run.step(fixture(yaw:0),frames:50)
        check(run.body.shape?.sideViews==0,"front only")
        check(run.body.shape!.bands.allSatisfy{$0.w==0 && $0.y==1},"no fabricated depth")
        if CommandLine.arguments.count>1 {
            let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
            for photo in ["male_full_height_hands","laptop720b"] {
                let image=CIImage(contentsOf:folder.appendingPathComponent(photo+".jpg"))!
                let b=buffer(Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA)
                CIContext().render(image,to:b)
                let f=try PoseDetector().detect(b,time:0)
                var pipe=Run()
                pipe.body.beginScan(frontOnly:true)
                pipe.step(f,frames:55)
                print(photo,"front views",pipe.body.shape?.frontViews ?? 0,
                      "bands",pipe.body.shape?.bands.filter{$0.z>0}.count ?? 0,String(describing:pipe.body.scanStatus))
                check(pipe.body.shape != nil,"public still")
                if photo=="laptop720b" {
                    let s=pipe.body.shape!
                    check(s.hipWidth == nil && s.torsoLength == nil && s.waistWidth == nil,"hidden structures remain missing")
                }
            }
        }
        print("PASS",count,"scan checks")
    }
}

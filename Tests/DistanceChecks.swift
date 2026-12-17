import CoreImage
import CoreVideo
import Foundation
import simd

// Camera-space replay. The shoulder targets are fixed in body coordinates.
// Corrupt detections on one side, move the head and change distance separately.
@main enum DistanceChecks {
    static let size=V2(1280,800)
    static var checks=0
    static func check(_ condition:Bool,_ reason:String) {
        #if !PRIOR
        precondition(condition,reason)
        #endif
        checks+=1
    }
    static func buffer(_ w:Int,_ h:Int,_ type:OSType)->CVPixelBuffer {
        var b:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,w,h,type,nil,&b)==kCVReturnSuccess)
        return b!
    }
    static let camera=buffer(1280,800,kCVPixelFormatType_32BGRA)
    static let matte=buffer(320,200,kCVPixelFormatType_OneComponent8)
    static func frame(_ index:Int,center:V2,span:Float,turn:Float,gape:Float,
                      slip:Float=0,single:Bool=false,body:Float=0,hips:Bool=false,
                      faceVisible:Bool=true,mask:Bool=true,headGain:Float=1)->PoseFrame {
        var joints=[String:Landmark]()
        func place(_ name:String,_ v:V2,_ conf:Double=0.95) {
            let p=v/size
            joints[name]=Landmark(x:Double(p.x),y:Double(p.y),confidence:conf)
        }
        place("neck",center)
        let faceCenter=center+span*V2(0.16*sin(turn),-0.62)
        let eyes=faceCenter-span*V2(0,0.045)
        let headSpan=span*headGain
        let dx=headSpan*V2(0.095*cos(turn),0)
        for side:Float in [-1,1] {
            let name=side>0 ? "left_":"right_"
            let q=side*slip>0 ? abs(slip):0
            if !(single && side*turn>0) {
                let obs=V2(side*(0.5*cos(body)-0.168*q),0.106*q)
                place(name+"shoulder",center+span*obs,q>0 ? 0.47:0.96)
            }
            if hips {place(name+"hip",center+span*V2(side*0.28*cos(body),1.49))}
            place(name+"eye",eyes+side*dx)
        }
        place("nose",eyes+span*V2(sin(turn)*0.112,0.094))
        let box=HeadBox(center:faceCenter+span*V2(0,gape/700),
                        size:V2(repeating:headSpan*(0.50+gape/420-0.064*abs(sin(turn)))),yaw:turn,pitch:0)
        var face=FaceFit(leftEye:eyes+dx,rightEye:eyes-dx,
                         chin:eyes+headSpan*V2(0.035*sin(turn),0.315+gape/370),yaw:turn,pitch:0,gape:gape)
        let upper=eyes+headSpan*V2(0.08*sin(turn),0.19)
        face.anchors=FaceAnchors(root:eyes,nose:eyes+span*V2(0.11*sin(turn),0.093),upperLip:upper,
             lowerLip:upper+span*V2(0,gape/320),leftTemple:eyes+span*V2(0.20,0),rightTemple:eyes-span*V2(0.20,0))
        if mask {
            CVPixelBufferLockBaseAddress(matte,[])
            defer {CVPixelBufferUnlockBaseAddress(matte,[])}
            let row=CVPixelBufferGetBytesPerRow(matte)
            let data=CVPixelBufferGetBaseAddress(matte)!.assumingMemoryBound(to:UInt8.self)
            let half=0.6775*sqrt(0.29+0.71*cos(body)*cos(body))
            memset(data,0,row*200)
            func rectangle(_ o:V2,_ w:Float,_ a:Float,_ b:Float) {
                let l=max(0,Int(((o.x-w*span)/4).rounded())),r=min(320,Int(((o.x+w*span)/4).rounded()))
                let t=max(0,Int(((o.y+a*span)/4).rounded())),u=min(200,Int(((o.y+b*span)/4).rounded()))
                guard r>l,u>t else {return}
                for y in t..<u {memset(data+y*row+l,255,r-l)}
            }
            rectangle(center,half,-0.17,1.75)
            rectangle(center,0.148,-0.52,0)
            rectangle(faceCenter,0.224,-0.282,0.25+gape/360)
        }
        return PoseFrame(pixelBuffer:camera,time:Double(index)/30,personCount:1,joints:joints,
                         mask:mask ? matte:nil,face:faceVisible ? face:nil,head:faceVisible ? box:nil)
    }

    struct Pipeline {
        var registration=Registration()
        var personal=PersonalFit()
        var turns=TurnTracker()
        mutating func run(_ f:PoseFrame)->TrackingFit {
            let r=registration.update(joints:f.joints,people:f.personCount,width:f.width,height:f.height,time:f.time)
            let q=personal.update(f,fit:r)
            guard let hit=turns.update(f,refined:q,partial:r?.partial ?? true,
                                       aspect:personal.referenceAspect,eyes:personal.referenceEyes)
            else {fatalError("Dropped tracked subject at t=\(f.time)")}
            return hit
        }
    }
    // Measure the drift after returning to the *same* public photograph.
    // Detect a fresh set of landmarks at each magnification. No device input.
    static func photo(_ path:String) throws {
        let detector=PoseDetector(),context=CIContext()
        for name in ["laptop720b","male_full_height_hands"] {
            let url=URL(fileURLWithPath:path,isDirectory:true).appendingPathComponent(name+".jpg")
            let image=CIImage(contentsOf:url)!
            let rect=image.extent,background=CIImage(color:.gray).cropped(to:rect)
            let mid=CGPoint(x:rect.midX,y:rect.midY)
            var pipeline=Pipeline(),index=0
            var initial:Float=0,after:Float=0,initialCenter=V2.zero,afterCenter=V2.zero
            for zoom:CGFloat in [1,0.83,0.70,0.91,1.06,1] {
                let scale=CGAffineTransform(translationX:mid.x,y:mid.y)
                    .scaledBy(x:zoom,y:zoom).translatedBy(x:-mid.x,y:-mid.y)
                let photo=image.transformed(by:scale).composited(over:background).cropped(to:rect)
                let b=buffer(Int(rect.width),Int(rect.height),kCVPixelFormatType_32BGRA)
                context.render(photo,to:b)
                let frame=try detector.detect(b,time:Double(index)/30)
                for _ in 0..<36 {
                    let f=PoseFrame(pixelBuffer:b,time:Double(index)/30,personCount:frame.personCount,
                        joints:frame.joints,mask:frame.mask,face:frame.face,head:frame.head)
                    let pose=pipeline.run(f)
                    after=simd_length(pose.projection.right)*320
                    afterCenter=pose.projection.origin
                    index+=1
                }
                if initial==0 {initial=after;initialCenter=afterCenter}
                print("Vision zoom",name,zoom,"projected scale",after/initial)
            }
            let drift=abs(after/initial-1)
            let error=simd_distance(initialCenter,afterCenter)/initial
            print(name,"round-trip scale drift %",100*drift,"center drift %",100*error)
            check(drift<0.05 && error<0.04,"Public camera crop did not return to the same pose")
        }
    }
    static func main() throws {
        let center=V2(636,458),near:Float=380
        var calibration=Pipeline()
        calibration.personal.beginCalibration()
        for i in 0...42 {_=calibration.run(frame(i,center:center,span:near,turn:0,gape:0))}
        guard let saved=calibration.personal.saved else {fatalError("No neutral reference")}
        // Lean into a laptop. The top of the head leaves the image and
        // the face is much closer than the two still-visible shoulders.
        for mask in [true,false] {
            var p=Pipeline()
            p.personal=PersonalFit(saved:saved)
            var worst:Float=0,after:Float=0
            for i in 0..<220 {
                let bend=clipped(Float(i-20)/18,0,1)-clipped(Float(i-158)/18,0,1)
                let shoulders=near*(1+0.06*bend)
                let f=frame(i,center:V2(636,350),span:shoulders,turn:0,gape:0,
                            faceVisible:!(92...100).contains(i),mask:mask,headGain:1+0.67*bend)
                let pose=p.run(f)
                let error=abs(simd_length(pose.projection.right)*320/shoulders-1)
                worst=max(worst,error)
                if i>=195 {after=max(after,error)}
            }
            print("Forward bend, mask",mask,"worst %",100*worst,"returned %",100*after)
            check(worst<0.08 && after<0.025,"A closer face resized the shoulder girdle")
        }
        for direction:Float in [-1,1] {
            var p=Pipeline()
            p.personal=PersonalFit(saved:saved)
            var peak:Float=0,drift:Float=0,angle:Float=0
            for i in 0...130 {
                let a=direction*max(0,sin(Float(i-15)*0.037))
                let c=center+V2(14*sin(Float(i)*0.045),0)
                let f=frame(i,center:c,span:near,turn:1.05*a,gape:36*abs(a),slip:a,
                            single:(53...62).contains(i))
                let hit=p.run(f)
                let x=320*hit.projection.right*cos(hit.yaw)
                angle=max(angle,abs(hit.yaw))
                drift=max(drift,simd_distance(c,hit.projection.origin))
                for sign:Float in [-1,1] {
                    let expected=c+V2(sign*near*0.5,0)
                    peak=max(peak,simd_distance(expected,hit.projection.origin+x*(sign*0.5)))
                }
            }
            print("Head turn + mouth + shoulder slip",direction,"max endpoint",peak,"max midpoint",drift,
                  "max torso turn degrees",angle*180/Float.pi)
            check(peak<20 && drift<12 && angle<0.13,"Independent face movement displaced shoulders")
            check(saved==p.personal.saved,"Transient motion changed saved profile")
        }
        for mode in 0...3 {
            var p=Pipeline()
            p.personal=PersonalFit(saved:saved)
            var far:Float=0,back:Float=0,angle:Float=0,worst:Float=0
            for i in 0...195 {
                let fraction=clipped(Float(i-18)/44,0,1)-clipped(Float(i-104)/48,0,1)
                let span=near-228*fraction
                let turn:Float=i<12 ? 0:0.91
                let f=frame(i,center:center,span:span,turn:turn,gape:turn*36,
                            single:mode==1 && (32...119).contains(i),
                            hips:mode==2 && span<200,mask:mode != 3)
                let out=p.run(f)
                let delta=abs(simd_length(out.projection.right)*320/span-1)*100
                if (86...102).contains(i) {far=max(far,delta)}
                if i>177 {back=max(back,delta)}
                worst=max(worst,delta)
                angle=max(angle,abs(out.yaw)*180/Float.pi)
            }
            print("380 → 152 → 380 mode",mode,"error % at far",far,"back",back,
                  "in motion",worst,"max torso angle",angle)
            check(far<4 && back<4 && worst<13,"Did not recover scale")
            check(angle<9,"Receding head became a chest turn")
            check(saved==p.personal.saved,"Scale tracking overwrote scan")
        }
        // Cross the starting distance, approach more closely, then return
        // to the original seat. A "largest observed span" cache sticks here.
        for hidden in [false,true] {
            var p=Pipeline()
            p.personal=PersonalFit(saved:saved)
            var worst:Float=0,remaining:Float=0
            for i in 0...249 {
                func ramp(_ first:Int,_ length:Int)->Float {clipped(Float(i-first)/Float(length),0,1)}
                let width=near-222*ramp(16,40)+348*ramp(72,65)-126*ramp(157,30)
                let a:Float=i<10 ? 0:-0.84
                let scan=frame(i,center:center,span:width,turn:a,gape:27*abs(a),
                               single:hidden && (163...234).contains(i))
                let pose=p.run(scan)
                let err=abs(simd_length(pose.projection.right)*320/width-1)*100
                worst=max(worst,err)
                if i>=215 {remaining=max(remaining,err)}
            }
            print("Near overshoot, single shoulder",hidden,"worst %",worst,"after returning %",remaining)
            check(worst<14 && remaining<3,"Cached maximum width outlived a distance change")
        }
        if CommandLine.arguments.count>1 {try photo(CommandLine.arguments[1])}
        print("PASS",checks,"simultaneous movement and scale checks")
    }
}

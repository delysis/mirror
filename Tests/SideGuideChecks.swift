import CoreVideo
import Foundation
import simd

/// Exercise Session and the two pelvis axes drawn in Exposure.checks. A rigid
/// translation of a waistband must not change its angle relative to neutral.
func checkSideGuide() {
    var failures=[String]()
    for degrees in [-90,-70,70,90] {
        let rad=Float.pi/180, yaw=Float(degrees)*rad
        let sign:Float=degrees<0 ? -1:1
        let span:Float=116
        let front=ScanChecks.fixture(yaw:0,shoulders:138)
        let side=ScanChecks.fixture(yaw:yaw,shoulders:span)
        let mac=Session()
        mac.plate = .bones
        mac.guides=true
        mac.stance=true
        mac.togglePhone()
        let phone=mac.phone!
        mac.transition(.live)
        phone.transition(.live)
        defer {mac.transition(.off)}

        // Work in raw, unmirrored image coordinates. A forward rock lowers
        // the anterior end. Off profile its horizontal projection shortens.
        func projected(_ angle:Float)->Float {
            atan2(sin(angle),cos(angle)*abs(sin(yaw)))
        }
        let hipY=Float(side.joints["left_hip"]!.y)*Float(side.height)
        func sample(_ shift:Float,_ angle:Float)->PoseFrame {
            let pixels=ScanChecks.buffer(side.width,side.height,kCVPixelFormatType_32BGRA)
            let dx=shift*span*sign, center=Float(side.width)*0.5+dx
            let slope=sign*tan(projected(0.062+angle))
            precondition(CVPixelBufferLockBaseAddress(pixels,[])==0)
            let stride=CVPixelBufferGetBytesPerRow(pixels)
            let ptr=CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to:UInt8.self)
            memset(ptr,0,stride*side.height)
            let radius=Int(span*0.34)
            for x in Int(center)-radius...Int(center)+radius {
                let seam=hipY-span*0.233+slope*(Float(x)-center)
                for y in Int(hipY-span*0.65)...Int(hipY+span*0.25) {
                    let b=ptr+y*stride+4*x
                    let luma:UInt8=Float(y)>seam ? 156:53
                    b[0]=luma;b[1]=luma;b[2]=luma;b[3]=255
                }
            }
            CVPixelBufferUnlockBaseAddress(pixels,[])

            // Move the hip section of the matte with the joints while
            // preserving its local contour. Only the cloth seam tilts.
            let source=side.mask!
            let w=CVPixelBufferGetWidth(source),h=CVPixelBufferGetHeight(source)
            let mask=ScanChecks.buffer(w,h,kCVPixelFormatType_OneComponent8)
            precondition(CVPixelBufferLockBaseAddress(source,.readOnly)==0)
            precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
            let src=CVPixelBufferGetBaseAddress(source)!
            let dst=CVPixelBufferGetBaseAddress(mask)!
            for y in 0..<h {
                let level=abs(Float(2*y+1)-hipY)/span
                let x=Int((0.5*dx*clipped((1.25-level)/0.69,0,1)).rounded())
                let row=dst+y*CVPixelBufferGetBytesPerRow(mask)
                memset(row,0,w)
                memcpy(row+max(x,0),src+y*CVPixelBufferGetBytesPerRow(source)+max(-x,0),w-abs(x))
            }
            CVPixelBufferUnlockBaseAddress(mask,[])
            CVPixelBufferUnlockBaseAddress(source,.readOnly)
            var joints=side.joints
            for key in ["left_hip","right_hip"] {
                let old=joints[key]!
                joints[key]=Landmark(x:old.x+Double(dx)/Double(side.width),y:old.y,confidence:old.confidence)
            }
            return PoseFrame(pixelBuffer:pixels,time:0,personCount:1,joints:joints,mask:mask,
                             face:side.face,head:side.head,extremities:side.extremities)
        }
        var tick=0
        func hold(_ f:PoseFrame,_ count:Int,blank:Bool=false) {
            for _ in 0..<count {
                tick+=1
                let t=Double(tick)/30
                phone.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:t-0.016,personCount:1,joints:f.joints,
                                       mask:f.mask,face:f.face,head:f.head,extremities:f.extremities))
                if blank {
                    mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:0,joints:[:]))
                } else {
                    mac.accept(PoseFrame(pixelBuffer:front.pixelBuffer,time:t,personCount:1,joints:front.joints,
                                         mask:front.mask,face:front.face,head:front.head,extremities:front.extremities))
                }
            }
        }
        let neutral=sample(0,0)
        hold(neutral,18)
        mac.calibrate()
        hold(neutral,55)
        precondition(mac.calibrated && mac.stanceReading.relative,"Side calibration failed at \(degrees)°")

        func measure()->(x:Float,angle:Float,chest:V2) {
            let exposure=phone.exposure(using:mac)
            guard let rig=exposure.rig else {fatalError("Lost phone rig at \(degrees)°")}
            let strokes=exposure.checks(rig)
            let kinds=stride(from:1,to:strokes.count,by:2).map{strokes[$0].x}
            precondition(kinds.contains(3) && kinds.contains(4),"Missing reference or live pelvic axis")
            let hip=rig.transforms[130]
            let axis=hip.point(0,848,y:-154)-hip.point(0,848,y:1)
            let center=(hip.point(-87,811,y:-80)+hip.point(87,811,y:-80))*0.5
            precondition(hip.active && simd_length(axis)>span*0.28,"Collapsed pelvic guide")
            return (center.x,atan2(axis.y,axis.x*sign),rig.transforms[0].point(0,1315,y:-77))
        }
        let start=measure()
        func check(_ shift:Float,_ tilt:Float,blank:Bool=false) {
            hold(sample(shift,tilt),20,blank:blank)
            let m=measure()
            let dx=(m.x-start.x)*sign/span
            let travel=phone.exposure(using:mac).profileTravel ?? .infinity
            precondition(abs(travel*sign/span-shift)<0.045,"Travel guide does not follow the hip shift")
            let error=abs(m.angle-projected(tilt))
            let drift=simd_distance(m.chest,start.chest)/span
            if abs(dx-shift)>0.042 || error>0.046 || drift>0.05 || (blank && mac.activeFit != nil) {
                failures.append("\(degrees)° blank=\(blank), wanted x=\(shift) tilt=\(tilt/rad)°, got x=\(dx) guide=\(m.angle/rad)° chest drift=\(drift)")
            }
        }
        check(0,0)
        check(0.18,0)
        check(-0.18,0)
        check(0,0.20)
        check(0,-0.18)
        check(0,0)
        check(-0.16,0.19,blank:true)
        check(0.16,-0.18,blank:true)
        check(0,0,blank:true)
        check(0,0)
    }
    precondition(failures.isEmpty,failures.joined(separator:"\n"))
    print("PASS side guide • translation, rock and neutral across ±70° and ±90°, Mac loss and recovery")
}

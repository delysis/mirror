import Foundation
import CoreVideo
import simd

@main enum ContourChecks {
    // Synthetic lateral mask. No RGB texture or waistband is present.
    static func buffer(_ width:Int,_ height:Int,_ type:OSType)->CVPixelBuffer {
        var b:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,width,height,type,nil,&b)==kCVReturnSuccess)
        return b!
    }
    static let rgb=buffer(640,720,kCVPixelFormatType_32BGRA)
    struct Replay {
        let sign:Float
        var tracker=HipContour()
        var time=1.0

        mutating func feed(_ tilt:Float=0,reference:Bool=false,span:Float=122,
                           shift:V2 = .zero,lean:Float=0,sway:Float=0,anchor:String="left_hip",
                           missing:Bool=false,people:Int=1,dt:Double=0.06,reps:Int=8)->Float? {
            let mask=buffer(160,180,kCVPixelFormatType_OneComponent8)
            let hip=V2(320,317)+shift, angle=tilt+sway
            let c=cos(angle),s=sin(angle)
            precondition(CVPixelBufferLockBaseAddress(mask,[])==0)
            let row=CVPixelBufferGetBytesPerRow(mask)
            let b=CVPixelBufferGetBaseAddress(mask)!.assumingMemoryBound(to:UInt8.self)
            for j in 0..<180 {
                for i in 0..<160 {
                    // Rotate the posterior silhouette about the hip. Vary
                    // the opposite outline independently to simulate an arm.
                    let x=(hip.x-Float(i*4+2))*sign/span
                    let y=(Float(j*4+2)-hip.y)/span
                    let v=x*s+y*c,u=x*c-y*s
                    let width:Float=0.31+0.095*exp(-pow((v-0.04)/0.34,2))
                    let edge=width+lean*min(v+0.22,0)
                    b[j*row+i]=u<=edge && x > -0.5-0.24*sin(9*y+12*tilt) ? 255:0
                }
            }
            CVPixelBufferUnlockBaseAddress(mask,[])
            let shoulders=hip+V2(sign*sin(lean+sway),-cos(lean+sway))*span*1.55
            let ankle=hip+V2(-sign*sin(sway),cos(sway))*span*2.4
            func point(_ p:V2)->Landmark {Landmark(x:Double(p.x)/640,y:Double(p.y)/720,confidence:0.95)}
            var joints=["left_shoulder":point(shoulders),"left_ankle":point(ankle)]
            if !anchor.isEmpty {joints[anchor]=point(hip)}
            let q=Projection(origin:shoulders,right:V2(span/320,0),down:(hip-shoulders)/504)
            let fit=TrackingFit(projection:q,joints:joints,yaw:sign*1.5,partial:false,
                                bridging:false,opacity:1,face:nil,head:nil)
            var result:Float?
            for _ in 0..<reps {
                time+=dt
                let f=PoseFrame(pixelBuffer:ContourChecks.rgb,time:time,personCount:people,joints:joints,mask:missing ? nil:mask)
                result=tracker.update(f,fit,reference:reference)
            }
            return result
        }
    }

    static func main() {
        for side:Float in [-1,1] {
            var r=Replay(sign:side)
            precondition(r.feed()==nil && r.feed(reference:true)==nil)
            func check(_ x:Float?,_ goal:Float,_ label:String,_ tolerance:Float=0.065) {
                guard let x,abs(x-goal)<tolerance else {fatalError("\(label) wanted \(goal), got \(String(describing:x))")}
            }
            check(r.feed(shift:V2(-47,21)),0,"translation")
            check(r.feed(span:93,shift:V2(35,42)),0,"zoom")
            check(r.feed(lean:0.28),0,"independent trunk bend")
            check(r.feed(sway:0.13),0,"whole body sway")
            check(r.feed(0.18,anchor:"root"),0.18,"anterior")
            check(r.feed(-0.19,span:145,anchor:""),-0.19,"posterior")
            check(r.feed(0.12,shift:V2(8,-9)),0.12,"one hip")
            precondition(r.feed(missing:true)==nil)
            precondition(r.feed(dt:0)==nil)
            precondition(r.feed(people:2)==nil && r.feed()==nil)
        }
        print("PASS hip contours • two profiles, tilt, translation, scale, lean, sway and missing data")
    }
}

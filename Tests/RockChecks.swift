import CoreVideo
import Foundation
import simd

@main enum RockChecks {
    // A cloth seam with a nonzero resting angle, expressed in raw camera pixels.
    private struct Replay {
        var rock=PelvicRock()
        var t=0.0
        let side:Float
        init(_ side:Float) {self.side=side}

        mutating func step(_ radians:Float,reference:Bool=false,shift:V2 = .zero,span:Float=142,
                           shoulder:Float=0,contrast:Int=68,people:Int=1,bridging:Bool=false,
                           yaw:Float=1.48,absent:Bool=false,occluded:Bool=false,dt:Double=0.05)->Float? {
            t+=dt
            let w=400,h=400,center=V2(200,286)+shift
            var buffer:CVPixelBuffer?
            precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&buffer)==0)
            let b=buffer!
            precondition(CVPixelBufferLockBaseAddress(b,[])==0)
            let stride=CVPixelBufferGetBytesPerRow(b)
            let bytes=CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to:UInt8.self)
            let slope=side*tan(0.073+radians)
            for x in 0..<w {
                let level=center.y-0.233*span+slope*(Float(x)-center.x)
                for y in 0..<h {
                    let show=(!occluded || Float(x)<center.x) && Float(y)>level
                    let lum=UInt8(50+(show ? contrast:0)+(x*3+y*7)%5)
                    let ptr=y*stride+x*4
                    bytes[ptr]=lum;bytes[ptr+1]=lum;bytes[ptr+2]=lum;bytes[ptr+3]=255
                }
            }
            CVPixelBufferUnlockBaseAddress(b,[])
            let p=Projection(origin:center+V2(shoulder,-1.5)*span,
                             right:V2(span/320,0),down:V2(0,span/320))
            var joints=[String:Landmark]()
            if !absent {
                joints["left_hip"]=Landmark(x:Double(center.x)/Double(w),y:Double(center.y)/Double(h),
                                              confidence:0.98)
            }
            let f=PoseFrame(pixelBuffer:b,time:t,personCount:people,joints:joints)
            let fit=TrackingFit(projection:p,joints:joints,yaw:side*yaw,partial:true,bridging:bridging,
                                opacity:1,face:nil,head:nil)
            return rock.update(f,fit,reference:reference)
        }
    }

    static func main() {
        for side:Float in [-1,1] {
            var p=Replay(side)
            precondition(p.step(0)==nil)
            for _ in 0..<7 {precondition(p.step(0,reference:true)==nil)}
            // Pure translation, changing scale and torso lean alone must remain at rest.
            for i in 0..<6 {
                let now=p.step(0,shift:V2(Float(i*7),Float(i-2)*3),span:Float(100+i*12),shoulder:0.24)
                precondition(abs(now ?? 1)<0.02)
            }
            for target:Float in [0.20,-0.16,0.39] {
                var result:Float?
                for _ in 0..<12 {result=p.step(target,contrast:47)}
                let expected=min(target,0.35)
                guard let result,abs(result-expected)<0.024 else {fatalError("angle \(target), got \(String(describing:result))")}
            }
            precondition(p.step(0,contrast:0)==nil)
            precondition(p.step(0,bridging:true)==nil)
            precondition(p.step(0,yaw:0.2)==nil)
            precondition(p.step(0,yaw:-1.48)==nil)
            precondition(p.step(0,absent:true)==nil)
            precondition(p.step(0,occluded:true)==nil)
            precondition(p.step(0,dt:0)==nil)
            precondition(p.step(0,people:2)==nil && p.step(0)==nil)
            for _ in 0..<7 {precondition(p.step(0,reference:true)==nil)}
            precondition(p.step(0,dt:1.7)==nil)
            for _ in 0..<7 {precondition(p.step(0,reference:true,contrast:4)==nil)}
            precondition(p.step(0)==nil)
        }
        print("PASS relative waistband motion • both profiles, direction, scale, lean, translation, gaps and exclusions")
    }
}

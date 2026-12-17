import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

func checkSensorImages() {
    let w=160,h=96
    let mask=Data((0..<(40*24)).map{UInt8(truncatingIfNeeded:$0)})
    func sample(_ jpeg:Data=Data(),width:Int=160,matte:Data?=nil,people:Int=1)->SensorFrame {
        SensorFrame(role:.left,width:width,height:h,fx:134,fy:134,cx:80,cy:48,personCount:people,
                    joints:["nose":SensorJoint(x:0.2,y:0.4,confidence:0.92,meters:1.2)],
                    jpeg:jpeg,mask:matte ?? Data(),maskWidth:matte==nil ? 0:40,maskHeight:matte==nil ? 0:24)
    }
    func roundtrip(_ frame:SensorFrame)->PoseFrame {
        guard let bytes=frame.encoded(),let decoded=SensorFrame.decode(bytes),
              let pose=decoded.pose(time:1.25) else {fatalError("Sensor image roundtrip")}
        precondition(pose.width==w && pose.height==h && pose.time==1.25)
        precondition(CVPixelBufferGetPixelFormatType(pose.pixelBuffer)==kCVPixelFormatType_32BGRA)
        precondition(CVPixelBufferGetIOSurface(pose.pixelBuffer) != nil)
        return pose
    }
    func pixel(_ b:CVPixelBuffer,_ x:Int,_ y:Int)->SIMD4<UInt8> {
        precondition(CVPixelBufferLockBaseAddress(b,.readOnly)==0)
        defer {CVPixelBufferUnlockBaseAddress(b,.readOnly)}
        let p=CVPixelBufferGetBaseAddress(b)!+y*CVPixelBufferGetBytesPerRow(b)+x*4
        return p.load(as:SIMD4<UInt8>.self)
    }
    let dark=roundtrip(sample(matte:mask))
    let nose=dark.joints["nose"]!
    precondition(abs(nose.x-0.2)<1e-5 && abs(nose.y-0.4)<1e-5 && abs(nose.confidence-0.92)<1e-5)
    let tint=pixel(dark.pixelBuffer,0,0)
    precondition(tint.x>tint.z && tint.y>tint.z && tint.x<64 && tint.w==255)
    let matte=dark.mask!
    precondition(CVPixelBufferGetPixelFormatType(matte)==kCVPixelFormatType_OneComponent8)
    precondition(CVPixelBufferGetWidth(matte)==40 && CVPixelBufferGetHeight(matte)==24)
    precondition(CVPixelBufferGetIOSurface(matte) != nil && CVPixelBufferLockBaseAddress(matte,.readOnly)==0)
    let p=CVPixelBufferGetBaseAddress(matte)!.assumingMemoryBound(to:UInt8.self)
    for i in mask.indices {
        precondition(p[(i/40)*CVPixelBufferGetBytesPerRow(matte)+i%40]==mask[i])
    }
    CVPixelBufferUnlockBaseAddress(matte,.readOnly)

    // A red upper-left quadrant on blue catches flips and swapped channels.
    let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w*4,
                      space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setFillColor(red:0,green:0,blue:1,alpha:1)
    ctx.fill(CGRect(x:0,y:0,width:w,height:h))
    ctx.setFillColor(red:1,green:0,blue:0,alpha:1)
    ctx.fill(CGRect(x:0,y:h/2,width:w/2,height:h/2))
    let bytes=NSMutableData()
    let out=CGImageDestinationCreateWithData(bytes,"public.jpeg" as CFString,1,nil)!
    CGImageDestinationAddImage(out,ctx.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(out))
    let video=roundtrip(sample(bytes as Data))
    precondition(video.mask==nil && pixel(video.pixelBuffer,16,16).z>200)
    precondition(pixel(video.pixelBuffer,16,80).x>200 && pixel(video.pixelBuffer,144,16).x>200)
    precondition(pixel(dark.pixelBuffer,16,16)==tint)
    let crowd=roundtrip(sample(people:2))
    precondition(crowd.personCount==2 && crowd.joints.isEmpty && pixel(crowd.pixelBuffer,16,16)==tint)
    precondition(sample(bytes as Data,width:w+8).pose(time:1)==nil)
    precondition(sample(Data([0xff,0xd8,1,2,3])).pose(time:1)==nil)
    precondition(sample(matte:mask.dropLast()).pose(time:1)==nil)
    precondition(sample(width:96,matte:mask).pose(time:1)==nil)
    precondition(sample().pose(time:.nan)==nil)
    print("PASS sensor images • measurements, dark surface, packed matte, JPEG orientation and dimensions")
}

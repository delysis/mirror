import CoreGraphics
import CoreVideo
import Foundation
import ImageIO

extension SensorFrame {
    // Vision has already processed this exposure on the phone. Keep the
    // unmirrored pixels, mask and coordinates in the same image space.
    func pose(time:Double)->PoseFrame? {
        guard time.isFinite,(80...1920).contains(width),(80...1920).contains(height),
              (0...100).contains(personCount) else {return nil}
        var matte:CVPixelBuffer?
        if !mask.isEmpty {
            guard (9...512).contains(maskWidth),(9...512).contains(maskHeight),
                  mask.count==maskWidth*maskHeight,
                  abs(maskWidth*height-maskHeight*width)<=max(width,height) else {return nil}
            matte=Self.surface(maskWidth,maskHeight,kCVPixelFormatType_OneComponent8) { target,pitch in
                mask.withUnsafeBytes { bytes in
                    guard let src=bytes.baseAddress else {return false}
                    for row in 0..<maskHeight {
                        (target+row*pitch).copyMemory(from:src+row*maskWidth,byteCount:maskWidth)
                    }
                    return true
                }
            }
            guard matte != nil else {return nil}
        } else if maskWidth != 0 || maskHeight != 0 {return nil}
        guard let pixels=jpeg.isEmpty ? backdrop():image() else {return nil}
        let landmarks=personCount==1 ? joints.mapValues {
            Landmark(x:Double($0.x),y:Double($0.y),confidence:Double($0.confidence))
        }:[:]
        // The phone has already scaled ARKit's intrinsics to this exact
        // landscape raster. Video and the measurement-only backdrop match.
        let optics=CameraOptics(focal:SIMD2(fx,fy),center:SIMD2(cx,cy),size:SIMD2(Float(width),Float(height)))
        return PoseFrame(pixelBuffer:pixels,time:time,personCount:personCount,joints:landmarks,mask:matte,
                         optics:optics)
    }

    private static func surface(_ w:Int,_ h:Int,_ format:OSType,
                                fill:(UnsafeMutableRawPointer,Int)->Bool)->CVPixelBuffer? {
        let attrs:[String:Any]=[kCVPixelBufferMetalCompatibilityKey as String:true,
                               kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]]
        var buffer:CVPixelBuffer?
        guard CVPixelBufferCreate(nil,w,h,format,attrs as CFDictionary,&buffer)==kCVReturnSuccess,
              let buffer,CVPixelBufferLockBaseAddress(buffer,[])==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(buffer,[])}
        guard let base=CVPixelBufferGetBaseAddress(buffer),
              fill(base,CVPixelBufferGetBytesPerRow(buffer)) else {return nil}
        return buffer
    }

    // Only constant, read-only backgrounds are shared. Never cache camera
    // images or write a new exposure into a surface still held by Metal.
    private static let backgrounds:NSCache<NSString,CVPixelBuffer> = {
        let cache=NSCache<NSString,CVPixelBuffer>()
        cache.countLimit=2
        return cache
    }()

    private func backdrop()->CVPixelBuffer? {
        let key="\(width)x\(height)" as NSString
        if let cached=Self.backgrounds.object(forKey:key) {return cached}
        guard let pixels=Self.surface(width,height,kCVPixelFormatType_32BGRA,fill:{ base,pitch in
            var color:UInt32=0xff091b1e
            memset_pattern4(base,&color,pitch*height)
            return true
        }) else {return nil}
        Self.backgrounds.setObject(pixels,forKey:key)
        return pixels
    }

    private func image()->CVPixelBuffer? {
        let options=[kCGImageSourceShouldCache:false] as CFDictionary
        guard jpeg.count<=950_000,jpeg.starts(with:[0xff,0xd8]),
              let src=CGImageSourceCreateWithData(jpeg as CFData,options),
              CGImageSourceGetType(src) as String? == "public.jpeg",
              CGImageSourceGetCount(src)==1,CGImageSourceGetStatus(src) == .statusComplete,
              let info=CGImageSourceCopyPropertiesAtIndex(src,0,options) as? [CFString:Any],
              info[kCGImagePropertyPixelWidth] as? Int==width,
              info[kCGImagePropertyPixelHeight] as? Int==height,
              (info[kCGImagePropertyOrientation] as? Int ?? 1)==1,
              let image=CGImageSourceCreateImageAtIndex(src,0,options),
              image.width==width,image.height==height else {return nil}
        return Self.surface(width,height,kCVPixelFormatType_32BGRA) { base,pitch in
            let flags=CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            guard let ctx=CGContext(data:base,width:width,height:height,bitsPerComponent:8,
                                    bytesPerRow:pitch,space:CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo:flags) else {return false}
            ctx.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
            return true
        }
    }
}

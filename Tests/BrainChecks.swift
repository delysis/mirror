import AppKit
import Metal
import ImageIO

// Synthetic Head views rendered through the production atlas and Metal passes.
#if !MIRROR_COMBINED
@main
#endif
enum BrainChecks {
    static func main() throws {
        let resources=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        // The combined checker can read from a signed app. Write only to
        // its test output directory, leaving the bundle seal intact.
        #if MIRROR_COMBINED
        let out=URL(fileURLWithPath:CommandLine.arguments[3],isDirectory:true)
        #else
        let out=resources
        #endif
        let renderer=try Renderer(resources:resources)
        let w=840,h=960
        var buffer:CVPixelBuffer?
        precondition(CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&buffer)==0)
        let surface=buffer!
        CVPixelBufferLockBaseAddress(surface,[])
        memset(CVPixelBufferGetBaseAddress(surface)!,20,CVPixelBufferGetBytesPerRow(surface)*h)
        CVPixelBufferUnlockBaseAddress(surface,[])
        let frame=PoseFrame(pixelBuffer:surface,time:0,personCount:1,joints:[:])
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        d.storageMode = .shared
        d.usage=[.renderTarget,.shaderRead]
        let texture=renderer.device.makeTexture(descriptor:d)!
        func draw(_ e:Exposure,_ name:String?) throws -> [UInt32] {
            try renderer.render(e,to:texture,wait:true)
            var pixels=[UInt32](repeating:0,count:w*h)
            pixels.withUnsafeMutableBytes {
                texture.getBytes($0.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
            }
            if let name {
                let data=pixels.withUnsafeBytes{Data($0)}
                let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                                  space:CGColorSpace(name:CGColorSpace.sRGB)!,
                                  bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                                  provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
                let dest=CGImageDestinationCreateWithURL(out.appendingPathComponent(name+".png") as CFURL,"public.png" as CFString,1,nil)!
                CGImageDestinationAddImage(dest,image,nil)
                precondition(CGImageDestinationFinalize(dest))
            }
            return pixels
        }
        let p=Projection(origin:V2(420,870),right:V2(2,0),down:V2(0,2))
        let shots:[(String,Float,Float)]=[("front",0,1),("profile",.pi/2,1),("turn",-0.75,0.78)]
        for (name,yaw,trim) in shots {
            var rig=Rig(p,map:nil,trim:Trim(),plate:.head,idle:true,yaw:yaw)
            // Include the shared crown compression from a cropped head.
            for i in [1,166,167,168,169,170,171] {rig.transforms[i].side.z=trim}
            var e=Exposure(frame:frame,rig:rig,plate:.head,look:.cast,idle:false)
            let view=try draw(e,name)
            e.spectrum=false
            let plain=try draw(e,name+"-plain")
            e.rig!.transforms[166].ink.w=0
            let bare=try draw(e,nil)
            e.spectrum=true
            let vault=try draw(e,name+"-vault")
            // Isolate the cortex by differencing against exactly the same
            // pose with group 166 hidden. The cast background is uniform.
            var cortex=0,stained=0,untinted=0,colored=0
            var skullTop=h,brainTop=h
            for i in 0..<(w*h/2) {
                if vault[i] != vault[0] {skullTop=min(skullTop,i/w)}
                if view[i] != vault[i] {
                    cortex+=1
                    brainTop=min(brainTop,i/w)
                }
                if bare[i] != vault[i] {stained+=1}
                if plain[i] != bare[i] {untinted+=1}
                if view[i] != plain[i] {colored+=1}
            }
            print(name,"cortex pixels",cortex,"natural",untinted,"stained bone",stained,"vault gap",brainTop-skullTop)
            precondition(min(cortex,untinted)>50000,"Lost the visible brain")
            precondition(colored>50000 && stained==0,"Crown color must stay on the brain")
            precondition((6...42).contains(brainTop-skullTop),"Cortex no longer sits within the crown")
        }
    }
}

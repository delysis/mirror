import SwiftUI
import AppKit
import Metal
import Vision

/// Exercise the real bars with SwiftUI's offline ImageRenderer.
/// AppKit-hosted Metal views do not implement SwiftUI's static rendering pass.
/// Supply the actual offscreen Metal result in their place for this test.
@main enum LayoutChecks {
    static var canvas:String=""
    private static func checkGuides(_ buffer:CVPixelBuffer) {
        let s=Session()
        s.guides=true
        precondition(s.guideReading==nil)
        s.transition(.live)
        var t=0.0
        func frame(_ span:Double,_ count:Int) {
            let joints=["right_shoulder":Landmark(x:0.5-span/2,y:0.54,confidence:0.96),
                        "left_shoulder":Landmark(x:0.5+span/2,y:0.54,confidence:0.96),
                        "nose":Landmark(x:0.5,y:0.27,confidence:0.96)]
            for _ in 0..<count {
                t+=1.0/30
                s.accept(PoseFrame(pixelBuffer:buffer,time:t,personCount:1,joints:joints))
            }
        }
        frame(0.30,4)
        precondition(s.guideReading?.scale==nil)
        frame(0.30,16)
        precondition(abs((s.guideReading?.scale ?? 0)-1)<0.01)
        precondition(s.guideReading?.hips==nil && s.guideReading?.head==nil)
        frame(0.36,24)
        let closer=s.guideReading?.scale
        precondition((closer ?? 0)>1.10)
        s.calibrate()
        precondition(s.progress != nil && s.guideReading?.scale==closer && s.exposure.guides)
        s.calibrate()
        precondition(s.progress==nil && s.guideReading?.scale==closer)
        s.freeze()
        frame(0.30,1)
        precondition(s.guideReading?.scale==closer)
        s.freeze()
        frame(0.30,20)
        precondition(abs((s.guideReading?.scale ?? 0)-1)<0.01)
        s.reset()
        precondition(s.guideReading?.scale==nil)
        frame(0.30,20)
        s.pin()
        precondition(s.guideReading==nil)
        s.pin()
        s.guides=false
        precondition(s.guideReading==nil)
        s.guides=true
        precondition(s.guideReading?.scale==nil)
        s.transition(.off)
        precondition(s.guideReading==nil)
        print("PASS guide baseline, movement, freeze and reset")
    }
    @MainActor static func main() throws {
        _=NSApplication.shared
        // Render a dummy pairing payload at the size used in the popover.
        // Never capture or write out a real session key.
        let text="mirror1:192.168.100.230:65535:"+Data(repeating:123,count:32).base64EncodedString()
        let qr=SensorPanel.qr(text)!
        let code=Image(decorative:qr,scale:1).interpolation(.none).resizable().scaledToFit()
            .padding(21).background(Color.white).frame(width:246,height:246)
        let scan=VNDetectBarcodesRequest()
        scan.symbologies=[.qr]
        let bitmap=ImageRenderer(content:code).cgImage!
        try VNImageRequestHandler(cgImage:bitmap).perform([scan])
        precondition(scan.results?.first?.payloadStringValue==text)
        print("PASS pairing QR round trip at display size")
        let out=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let renderer=try Renderer(resources:out)
        let s=Session()
        let tests=[(1040,530,"small"),(1180,788,"default"),(1280,844,"live"),(1040,530,"fit"),(1040,530,"pair"),(1100,760,"scan"),(1210,800,"practice"),(1040,600,"guide"),(1240,830,"prayer")]
        for (w,h,tag) in tests {
            let guided=["practice","guide","prayer"].contains(tag)
            let height=h-(guided ? 143:124)
            if guided {
                s.transition(.off)
                s.voice=false
                s.begin(tag=="prayer" ? .prayer:tag=="practice" ? .opening:.release)
                s.play()
            }
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:height,mipmapped:false)
            d.storageMode = .shared
            d.usage = [.renderTarget,.shaderRead]
            let img=renderer.device.makeTexture(descriptor:d)!
            if tag=="live" || tag=="fit" {
                let path=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true).appendingPathComponent("laptop720b.jpg")
                let image=CIImage(contentsOf:path)!
                var surface:CVPixelBuffer?
                let attr=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any]] as CFDictionary
                precondition(CVPixelBufferCreate(nil,1280,720,kCVPixelFormatType_32BGRA,attr,&surface)==0)
                CIContext().render(image,to:surface!)
                s.transition(.live)
                let f=try PoseDetector().detect(surface!,time:ProcessInfo.processInfo.systemUptime)
                if tag=="fit" {
                    checkGuides(surface!)
                    s.guides=true
                    s.plate = .bones
                    for i in 0..<24 {
                        s.accept(PoseFrame(pixelBuffer:surface!,time:f.time+Double(i)/30,personCount:f.personCount,
                            joints:f.joints,mask:f.mask,face:f.face,head:f.head))
                    }
                } else {
                    s.accept(f)
                    s.plate = .radiant
                }
            }
            if tag=="pair" {
                // No capture start. Feed each stream its own frame via the test seam.
                let f=s.exposure.frame!
                s.transition(.off)
                s.togglePhone()
                s.stance=true
                let phone=s.phone!
                s.transition(.live)
                phone.transition(.live)
                s.accept(f)
                let other=PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.03,personCount:0,joints:[:])
                phone.accept(other)
                precondition(s.hasFrame && phone.hasFrame && phone.activeFit==nil && s.activeFit != nil)
                precondition(phone.exposure(using:s).frame?.time != s.exposure.frame?.time)
                s.plate = .back
                precondition(phone.plate == .back && phone.guides)
                s.freeze()
                precondition(s.held && phone.held)
                s.freeze()
                precondition(!s.held && !phone.held)
                phone.transition(.interrupted)
                precondition(!phone.hasFrame && s.hasFrame)
                phone.transition(.live)
                phone.accept(f)
                print("PASS independent feeds, joined display, freeze and interruption")
            }
            if tag=="scan" {
                s.stance=false
                let phone=s.phone!
                s.togglePhone()
                precondition(phone.state == .off && !phone.hasFrame && s.hasFrame)
                s.plate = .radiant
                s.calibrate()
            }
            try renderer.render(s.exposure,to:img,wait:true)
            var pixels=[UInt32](repeating:0,count:w*height)
            pixels.withUnsafeMutableBytes { img.getBytes($0.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,height),mipmapLevel:0) }
            let data=pixels.withUnsafeBytes{Data($0)}
            let image=CGImage(width:w,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                             space:CGColorSpace(name:CGColorSpace.sRGB)!,
                             bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                             provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            let raw=out.appendingPathComponent("back-"+tag+".png")
            let dest=CGImageDestinationCreateWithURL(raw as CFURL,"public.png" as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image,nil)
            precondition(CGImageDestinationFinalize(dest))
            canvas=raw.path
            let preview=MirrorInterface(renderer:renderer,s:s).frame(width:CGFloat(w),height:CGFloat(h)).environment(\.colorScheme,.dark)
            let snapshot=ImageRenderer(content:preview)
            let bitmap=NSBitmapImageRep(cgImage:snapshot.cgImage!)
            print("Layout",tag,bitmap.pixelsWide,bitmap.pixelsHigh)
            try bitmap.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("layout-"+tag+".png"))
        }
    }
}

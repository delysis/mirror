import SwiftUI
import AppKit
import Metal
import Vision

/// Exercise the real bars with SwiftUI's offline ImageRenderer.
/// AppKit-hosted Metal views do not implement SwiftUI's static rendering pass.
/// Supply the actual offscreen Metal result in their place for this test.
@main enum LayoutChecks {
    static var canvas:String=""
    /// SwiftUI ImageRenderer cannot draw an MTKView. Use the same orbit,
    /// layer and pane size as the real surface, including the opposite view.
    @MainActor static func atlas(_ renderer:Renderer,_ exposure:Exposure,in size:CGSize)->NSImage {
        let cg=try! render(renderer,exposure,max(1,Int(size.width)),max(1,Int(size.height)))
        return NSImage(cgImage:cg,size:size)
    }
    private static func render(_ renderer:Renderer,_ exposure:Exposure,_ w:Int,_ height:Int)throws->CGImage {
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:height,mipmapped:false)
        d.storageMode = .shared
        d.usage = [.renderTarget,.shaderRead]
        let img=renderer.device.makeTexture(descriptor:d)!
        try renderer.render(exposure,to:img,wait:true)
        var pixels=[UInt32](repeating:0,count:w*height)
        pixels.withUnsafeMutableBytes { img.getBytes($0.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,height),mipmapLevel:0) }
        let data=pixels.withUnsafeBytes{Data($0)}
        return CGImage(width:w,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,
                         space:CGColorSpace(name:CGColorSpace.sRGB)!,
                         bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                         provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
    }
    @MainActor private static func checkSweep(_ out:URL) throws {
        let s=Session()
        var guide=SweepGuide()
        func snapshot(_ name:String,_ stage:String,_ failure:String?=nil) throws {
            let panel=SweepPanel(s:s,guide:guide,stage:stage,failure:failure)
                .padding(12).background(Color.black).environment(\.colorScheme,.dark)
            let bitmap=NSBitmapImageRep(cgImage:ImageRenderer(content:panel).cgImage!)
            precondition(bitmap.pixelsWide<720 && bitmap.pixelsHigh<115)
            try bitmap.representation(using:.png,properties:[:])!
                .write(to:out.appendingPathComponent("layout-sweep-"+name+".png"))
        }
        func update(_ t:Double,_ bins:[Double],_ degrees:Float,_ issue:String?=nil)->SweepCue? {
            guide.update(time:t,coverage:bins,yaw:degrees * .pi/180,fault:issue,busy:false)
        }
        let empty=Array(repeating:0.0,count:7),full=Array(repeating:1.0,count:7)
        precondition(update(0,empty,0)==nil)
        precondition(update(1.1,empty,0) == .face)
        guide=SweepGuide()
        precondition(update(0,[0,0,0,0.25,0,0,0],0)==nil)
        precondition(update(0.2,[0,0,0,1,0,0,0],0) == .left)
        _=update(1,[0,0,0,1,1,0.5,0],29)
        precondition(guide.atTarget && guide.direction=="Left" && SweepGuide.mirroredTargets[1]==guide.target)
        try snapshot("hold","Turn")
        let reverse:[Double]=[0,0,0,1,1,1,1]
        precondition(update(2,reverse,45) == .right)
        precondition(guide.direction=="Right" && SweepGuide.mirroredTargets[4]==guide.target)
        _=update(2.1,reverse,45,"Shoulders")
        precondition(guide.issue==nil)
        _=update(2.7,reverse,45,"Shoulders")
        precondition(guide.issue=="Shoulders")
        try snapshot("issue","Reverse")
        try snapshot("failure","Retry","Alignment")
        precondition(update(4,full,-45) == .center)
        precondition(guide.issue==nil && guide.direction=="Center")
        try snapshot("verify","Return")
        try snapshot("fitted","Fitted")
        print("PASS mirrored Sweep targets, stalled prompt, debounced issue and result panels")
    }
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
        try checkSweep(out)
        let renderer=try Renderer(resources:out)
        try StudyChecks.check(renderer,resources:out,out:out)
        let s=Session()
        let tests=[(1040,530,"small"),(1180,788,"default"),(1040,530,"pelvis"),(1280,844,"live"),(1040,530,"fit"),(1040,530,"pair"),(1100,760,"scan"),(1210,800,"practice"),(1040,600,"guide"),(1240,830,"prayer")]
        for (w,h,tag) in tests {
            let guided=["practice","guide","prayer"].contains(tag)
            let height=h-Int(MirrorInterface.chromeHeight)-(guided ? 17:0)
            if guided {
                s.transition(.off)
                s.voice=false
                s.begin(tag=="prayer" ? .prayer:tag=="practice" ? .opening:.release)
                if tag=="practice" {
                    // Pause on the fully open Dome, past the initial axial light.
                    let start=ProcessInfo.processInfo.systemUptime
                    for n in 1...108 {s.practiceTick(start+Double(n)/12)}
                    precondition(s.exposure.illumination.lens==1)
                }
                s.play()
            }
            if tag=="pelvis" {s.plate = .pelvis}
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
            let image=try render(renderer,s.exposure,w,height)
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

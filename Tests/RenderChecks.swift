import CoreImage
import AppKit
import Metal
import simd
import ImageIO

/// Offline integration harness. The inputs are public stills. Does not start a camera.
@main struct RenderChecks {
    static func main() throws {
        Articulation.check()
        PracticeChecks.check()
        let args=CommandLine.arguments
        let resources=URL(fileURLWithPath:args[1],isDirectory:true)
        let fixtures=URL(fileURLWithPath:args[2],isDirectory:true)
        let out=URL(fileURLWithPath:args[3],isDirectory:true)
        let r=try Renderer(resources:resources)
        let ctx=CIContext(options:[.cacheIntermediates:false])
        let detector=PoseDetector()
        func pose(_ file:String, crop:Int=0) throws -> PoseFrame {
            var image=CIImage(contentsOf:fixtures.appendingPathComponent(file+".jpg"))!
            if crop>0 {
                let top=image.extent.height-CGFloat(crop)
                image=image.cropped(to:CGRect(x:0,y:top,width:image.extent.width,height:CGFloat(crop)))
                    .transformed(by:.init(translationX:0,y:-top))
            }
            var b:CVPixelBuffer?
            let attr:[String:Any]=[kCVPixelBufferIOSurfacePropertiesKey as String:[:] as [String:Any],kCVPixelBufferMetalCompatibilityKey as String:true]
            precondition(CVPixelBufferCreate(nil,Int(image.extent.width),Int(image.extent.height),kCVPixelFormatType_32BGRA,attr as CFDictionary,&b)==0)
            ctx.render(image,to:b!)
            return try detector.detect(b!,time:ProcessInfo.processInfo.systemUptime)
        }
        @discardableResult func save(_ name:String,_ e:Exposure,_ width:Int,_ height:Int) throws -> [UInt32] {
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
            d.storageMode = .shared
            d.usage = [.renderTarget,.shaderRead]
            let img=r.device.makeTexture(descriptor:d)!
            try r.render(e,to:img,wait:true)
            var pixels=[UInt32](repeating:0,count:width*height)
            pixels.withUnsafeMutableBytes { img.getBytes($0.baseAddress!,bytesPerRow:width*4,from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0) }
            let data=pixels.withUnsafeBytes{Data($0)}
            let cs=CGColorSpace(name:CGColorSpace.sRGB)!
            let image=CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:width*4,space:cs,
                              bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
                              provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
            let dest=CGImageDestinationCreateWithURL(out.appendingPathComponent(name+".png") as CFURL,"public.png" as CFString,1,nil)!
            CGImageDestinationAddImage(dest,image,nil)
            precondition(CGImageDestinationFinalize(dest))
            return pixels
        }
        let s=Session()
        for p in Plate.allCases {
            s.plate=p
            try save(p.rawValue,s.exposure,780,850)
        }
        do {
            var e=Exposure(plate:.radiant)
            var shots=[[UInt32]]()
            for aim in Bearing.allCases {
                e.illumination=Illumination(aim,yaw:0.76,pitch:0.38)
                shots.append(try save("light-"+aim.rawValue,e,660,810))
            }
            func delta(_ i:Int,_ j:Int)->Int {zip(shots[i],shots[j]).filter{$0 != $1}.count}
            precondition(delta(1,3)>2400 && delta(2,4)>2400 && delta(0,6)>2400)
            var p=Practice(.opening)
            p.jump(p.index+1)
            p.advance(15,speaking:false)
            e.illumination=p.light(depth:0.82)
            try save("surround",e,860,1060)
            e.plate = .breath
            e.excursion = -0.75
            let a=try save("exhale",e,710,750)
            e.excursion=0.75
            let b=try save("inhale",e,710,750)
            precondition(zip(a,b).filter{$0 != $1}.count>1500)
            print("PASS rendered light steering and moving thorax")
        }
        let spatial=SpatialDetector()
        var t=0
        for (file,crop,name,plate,w,h) in [("male_full_height_hands",0,"standing",Plate.whole,840,1240),
                                           ("male_full_height_hands",560,"chest",.torso,1050,900),
                                           ("laptop720b",0,"desk",.heart,1280,720),
                                           ("pose",0,"lunge",.bones,1280,860),
                                           ("portrait",0,"portrait",.whole,820,1024)] {
            let f=try pose(file,crop:crop)
            s.transition(.live)
            s.accept(f)
            s.plate=plate

            print(name,f.width,f.height,f.joints.count,s.status)
            precondition(s.activeFit != nil)
            let a=try save(name,s.exposure,w,h)
            if name=="lunge" || name=="standing" {
                var replay=f
                replay.spatial=spatial.measure(f.pixelBuffer,joints:f.joints,people:1,time:f.time)
                precondition(replay.spatial != nil)
                let volume=Session()
                volume.transition(.live)
                volume.plate = .bones
                volume.accept(replay)
                try save(name+"-spatial",volume.exposure,w,h)
                volume.guides=true
                try save(name+"-spatial-guides",volume.exposure,w,h)
                volume.guides=false
                print(name,"spatial",replay.spatial!.torsoYaw,replay.spatial!.pelvisYaw,replay.spatial!.pitch)
                volume.plate = .radiant
                try save(name+"-light",volume.exposure,w,h)
                volume.stop()
            }
            if name=="lunge" {try save("Lunge-Bones",s.exposure,1600,1067)}
            s.plate = .radiant
            let lit=try save(name+"-Radiance",s.exposure,w,h)
            s.power=0
            let dark=try save(name+"-unlit",s.exposure,w,h)
            precondition(zip(lit,dark).filter{$0 != $1}.count>500)
            s.power=1
            if name=="lunge" {
                try save("Lunge-Fit",s.exposure,1600,1067)
                Articulation.lunge(s.exposure.rig!)
            }
            if name=="portrait" {
                let close=Session()
                close.transition(.live);close.plate = .head
                close.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time,personCount:0,joints:[:],mask:f.mask,face:f.face,head:f.head))
                precondition(close.exposure.rig?.transforms[1].active==true)
                precondition(close.exposure.rig?.transforms[0].ink.w==0)
                try save("face-only",close.exposure,820,1024)
                close.stop()
            }
            do {
                s.plate = .head
                try save(name+"-Head",s.exposure,w,h)
            }
            s.plate=plate

            for look in Look.allCases {
                s.look=look
                try save(name+"-"+look.label,s.exposure,w,h)
            }
            s.look = .glass
            // The wearer’s left shoulder has larger camera x and always
            // appears on the left of the mirrored image.
            let marks=s.exposure.rig!.guides
            precondition(marks[1].x>marks[0].x)
            if name=="chest" || name=="lunge" {
                s.plate = .back
                try save(name+"-blades",s.exposure,w,h)
                s.guides=true
                try save(name+"-palpation",s.exposure,w,h)
                s.guides=false;s.plate=plate
            }
            if name=="desk" || name=="chest" || name=="portrait" {
                s.plate = .whole
                try save(name+"-Whole",s.exposure,w,h)
                if name=="desk" {
                    try Articulation.desk(s.exposure.rig!,resources)
                    // A second with shoulders visible should produce a reusable
                    // profile. Exercise this on an isolated, in-memory session.
                    let trial=Session()
                    trial.transition(.live);trial.accept(f);trial.calibrate(frontOnly:true)
                    for i in 1...52 {
                        trial.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+Double(i)/30,
                            personCount:f.personCount,joints:f.joints,mask:f.mask,face:f.face,head:f.head))
                    }
                    precondition(trial.calibrated)
                    try Articulation.desk(trial.exposure.rig!,resources)
                    trial.forget()
                    precondition(!trial.calibrated)
                    trial.stop()
                }
                s.plate=plate
            }
            s.guides=true
            try save(name+"-guides",s.exposure,w,h)
            s.guides=false
            s.visible=false
            let plain=try save(name+"-plain",s.exposure,w,h)
            if name=="desk" {
                // Compare the displayed camera pixels with their true source
                // reflected horizontally. No user-facing switch can disable this.
                let buffer=f.pixelBuffer
                CVPixelBufferLockBaseAddress(buffer,.readOnly)
                let source=CVPixelBufferGetBaseAddress(buffer)!
                var errors=0
                for y in stride(from:0,to:h,by:11) {
                    for x in stride(from:0,to:w,by:13) {
                        let original=source.loadUnaligned(fromByteOffset:y*CVPixelBufferGetBytesPerRow(buffer)+4*(w-1-x),as:UInt32.self)
                        if plain[y*w+x]&0xffffff != original&0xffffff {errors+=1}
                    }
                }
                CVPixelBufferUnlockBaseAddress(buffer,.readOnly)
                print("Mirror mismatch count",errors)
                precondition(errors<3)
            }
            // Compare against the same shell and lighting without any anatomy.
            var control=s.exposure
            control.rig=nil;control.opacity=0.95
            let shell=try save(name+"-shell",control,w,h)
            let affected=zip(shell,a).filter{$0 != $1}.count
            print("Tissue pixels",affected)
            precondition(affected>1000)
            s.visible=true
            s.magnify()
            precondition(s.focus != nil)
            try save(name+"-zoom",s.exposure,w,h)
            // Test mirrored drag, compensation for letterboxing and shoulder pinning.

            let viewport=V2(Float(w),Float(h)),src=V2(Float(f.width),Float(f.height))
            let size=CGSize(width:w,height:h)
            let layout=Framing(view:viewport,source:src,focus:s.focus)
            let start=CGPoint(x:w/2,y:h/2)
            let before=s.exposure.rig!.guides[2]
            s.drag(start:start,translation:CGSize(width:20,height:10),in:size)
            s.endDrag()
            let moved=s.exposure.rig!.guides[2]
            precondition(simd_distance((moved-before)*layout.k,V2(-20,10))<0.01)
            s.reset()
            s.pin()
            precondition(s.fixed != nil)
            let markers=s.exposure.rig!.guides
            let plainLayout=Framing(view:viewport,source:src,focus:nil)
            let ring=markers[1]*plainLayout.k+plainLayout.offset
            s.drag(start:CGPoint(x:CGFloat(Float(w)-ring.x),y:CGFloat(ring.y)),translation:CGSize(width:6,height:11),in:size)
            s.endDrag()
            let after=s.exposure.rig!.guides
            precondition(simd_distance(after[0],markers[0])<0.01)
            precondition(simd_distance((after[1]-markers[1])*plainLayout.k,V2(-6,11))<0.01)
            s.reset()
            precondition(s.fixed==nil && s.focus==nil && s.trim==Trim())
            s.freeze()
            let blank=PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.1,personCount:0,joints:[:])
            s.accept(blank)
            precondition(s.held && s.activeFit != nil)
            s.freeze()
            s.accept(blank)
            // The display is allowed to bridge a missing pose, then releases it.
            s.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.65,personCount:0,joints:[:]))
            precondition(s.exposure.rig==nil)
            s.pin()
            precondition(s.fixed != nil && s.exposure.rig != nil)
            s.accept(PoseFrame(pixelBuffer:f.pixelBuffer,time:f.time+0.70,personCount:2,joints:[:]))
            precondition(s.fixed==nil && s.exposure.rig==nil && !s.canPin)
            s.expire(at:f.time+1.7)
            precondition(!s.hasFrame)
            s.stop()
            precondition(!s.hasFrame && s.state == .off)
            t+=1
        }
        print("Passed all 10 plates and",t,"camera fixtures")
    }
}

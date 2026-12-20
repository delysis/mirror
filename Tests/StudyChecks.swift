import AppKit
import Metal
import simd

enum StudyChecks {
    /// Draw real indexed geometry into a readable target. A successful buffer
    /// submission alone would also pass for an empty or fully clipped mesh.
    private static func image(_ scene: StudyScene, _ target: StudyTarget, _ orbit: StudyOrbit,
                              pixels: Int) throws -> (CGImage, Int) {
        let gpu = scene.queue.device
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,
                width:pixels,height:pixels,mipmapped:false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let texture = gpu.makeTexture(descriptor:desc)!
        desc.pixelFormat = .depth32Float
        desc.storageMode = .private
        let depth = gpu.makeTexture(descriptor:desc)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.028,0.063,0.081,1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        let command = scene.queue.makeCommandBuffer()!
        let enc = command.makeRenderCommandEncoder(descriptor:pass)!
        scene.draw(enc,target:target,pose:orbit,width:Float(pixels),height:Float(pixels))
        enc.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating:0,count:pixels*pixels*4)
        bytes.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!,bytesPerRow:4*pixels,
                             from:MTLRegionMake2D(0,0,pixels,pixels),mipmapLevel:0)
        }
        var lit = 0
        for i in stride(from:0,to:bytes.count,by:4) {
            if Int(bytes[i+2]) > Int(bytes[i])+28 { lit += 1 }
        }
        let image = CGImage(width:pixels,height:pixels,bitsPerComponent:8,bitsPerPixel:32,
            bytesPerRow:pixels*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
            provider:CGDataProvider(data:Data(bytes) as CFData)!,decode:nil,shouldInterpolate:false,
            intent:.defaultIntent)!
        return (image,lit)
    }

    @MainActor static func check(_ renderer: Renderer, resources: URL, out: URL) throws {
        let scene = try StudyScene(renderer,resources:resources)
        let targets = scene.targets
        let originals = targets.filter { $0.kind != "Joint" }
        let spans = originals.flatMap(\.ranges).sorted { $0.lowerBound < $1.lowerBound }
        precondition(originals.count == 1035 && spans.count == originals.count)
        precondition(spans.first?.lowerBound == 0 && spans.last?.upperBound == renderer.studyGeometry.1.length/4)
        precondition(zip(spans,spans.dropFirst()).allSatisfy { $0.upperBound == $1.lowerBound })
        precondition(Set(targets.map(\.name)).count == targets.count)
        precondition(targets.prefix(24).flatMap(\.cues).count == 72)
        precondition(targets.first { $0.name == "Diaphragm" }?.initial.pitch == -Float.pi/2)
        precondition(targets.first { $0.name == "Left scapula" }?.initial.yaw == Float.pi)
        precondition(targets.allSatisfy { $0.cues.count == 3 })
        let angles = [StudyOrbit(),StudyOrbit(yaw:.pi/2),StudyOrbit(yaw:.pi),StudyOrbit(pitch:.pi/2),
                      StudyOrbit(yaw: -.pi/2),StudyOrbit(pitch: -.pi/2)]
        var failures = [String]()
        let rangeSet = Set(spans)
        for t in targets {
            if t.kind == "Joint" { precondition(t.ranges.count >= 2 && Set(t.ranges).isSubset(of:rangeSet)) }
            var hit = 0
            for var pose in angles {
                pose.isolated = true
                let n = try autoreleasepool { try image(scene,t,pose,pixels:112).1 }
                hit += n > 3 ? 1 : 0
            }
            if hit < angles.count { failures.append(t.id) }
        }
        print("Study",targets.count,"targets,",targets.count*angles.count,"views, incomplete angles",failures)
        guard failures.isEmpty else { throw MirrorError("Empty study targets: "+failures.joined(separator:", ")) }
        let ids = ["FJ3360","J19","FJ3131","FMA49001","FJ3176","JtmL"]
        let panel = 236
        let canvas = CGContext(data:nil,width:panel*4,height:panel*ids.count,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (row,id) in ids.enumerated() {
            let t = targets.first { $0.id == id }!
            for (col,pose) in angles.prefix(4).enumerated() {
                let (img,n) = try image(scene,t,pose,pixels:panel)
                precondition(n>20)
                canvas.draw(img,in:CGRect(x:panel*col,y:panel*(ids.count-row-1),width:panel,height:panel))
            }
        }
        let bitmap = NSBitmapImageRep(cgImage:canvas.makeImage()!)
        try bitmap.representation(using:.png,properties:[:])!.write(to:out.appendingPathComponent("study.png"))
    }
}

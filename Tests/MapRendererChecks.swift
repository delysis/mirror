import AppKit
import MetalKit

enum MapRendererChecks {
    private static func frame(_ scene: StudyScene, _ pose: MapPose, _ colors: [SIMD3<Float>],
                              _ size: CGSize, highlight: Int? = nil) throws -> (MTLTexture, MTLTexture) {
        let gpu = scene.queue.device
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,
                    width:max(1,Int(size.width)),height:max(1,Int(size.height)),mipmapped:false)
        desc.usage = .renderTarget
        desc.storageMode = .shared
        let rgb = gpu.makeTexture(descriptor:desc)!
        desc.pixelFormat = .depth32Float
        desc.storageMode = .private
        let depth = gpu.makeTexture(descriptor:desc)!
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = rgb
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0.028,0.063,0.081,1)
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        let command = scene.queue.makeCommandBuffer()!
        guard let ids = scene.map.draw(command,pass:pass,pose:pose,colors:colors,highlight:highlight)
        else { throw MirrorError("Map rendering failed.") }
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        return (rgb,ids)
    }

    static func preview(_ scene: StudyScene, _ pose: MapPose, _ colors: [SIMD3<Float>], _ size: CGSize) -> CGImage {
        let (rgb,_) = try! frame(scene,pose,colors,size)
        let w = rgb.width, h = rgb.height
        var bytes = Data(count:w*h*4)
        bytes.withUnsafeMutableBytes {
            rgb.getBytes($0.baseAddress!,bytesPerRow:w*4,from:MTLRegionMake2D(0,0,w,h),mipmapLevel:0)
        }
        return CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,
            bytesPerRow:w*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
            provider:CGDataProvider(data:bytes as CFData)!,decode:nil,shouldInterpolate:false,
            intent:.defaultIntent)!
    }

    static func check(_ scene: StudyScene) throws {
        let targets = scene.targets
        let pixels = CGSize(width:720,height:1440)
        let logical = CGSize(width:360,height:720)
        let names = Dictionary(uniqueKeysWithValues:targets.indices.map { (targets[$0].name,$0) })
        let patella = names["Left patella"]!
        var colors = Array(repeating:SIMD3<Float>(0.1,0.65,0.2),count:targets.count)
        colors[patella] = SIMD3(0.9,0.15,0.1)
        func pick(_ ids: MTLTexture, _ x: CGFloat, _ y: CGFloat) -> String? {
            MapRenderer.pick(ids,at:CGPoint(x:x,y:y),in:logical).map { targets[$0].name }
        }
        func read(_ rgb: MTLTexture, _ x: Int, _ y: Int) -> SIMD4<UInt8> {
            var p = SIMD4<UInt8>()
            rgb.getBytes(&p,bytesPerRow:4,from:MTLRegionMake2D(x,y,1,1),mipmapLevel:0)
            return p
        }
        func visible(_ ids: MTLTexture) -> Set<Int> {
            var field = [UInt16](repeating:0,count:ids.width*ids.height)
            ids.getBytes(&field,bytesPerRow:2*ids.width,from:MTLRegionMake2D(0,0,ids.width,ids.height),mipmapLevel:0)
            return Set(Set(field).subtracting([0]).map { Int($0)-1 })
        }

        // Independently sampled 2x screen points in the atlas. The patella
        // covers the femur. From behind the patella is hidden but left stays left.
        let (front,ids) = try frame(scene,MapPose(),colors,pixels)
        precondition(pick(ids,148.5,511) == "Left patella" && pick(ids,211,511) == "Right patella")
        precondition(pick(ids,0,0) == nil && pick(ids,360,720) == nil && pick(ids,-1,10) == nil)
        precondition(MapRenderer.pick(ids,at:.zero,in:.zero) == nil)
        let left = read(front,297,1022), right = read(front,422,1022)
        precondition(left.z > left.y && right.y > right.z)
        let (spot,spotIDs) = try frame(scene,MapPose(),colors,pixels,highlight:patella)
        precondition(read(spot,297,1022) != left && read(spot,422,1022) == right)
        precondition(pick(spotIDs,148.5,511) == "Left patella")
        let femur = names["Left femur"]!
        colors[femur] = colors[patella]
        let (back,rear) = try frame(scene,MapPose(yaw:.pi),colors,pixels)
        precondition(pick(rear,148.5,511) == "Left femur" && pick(rear,211,511) == "Right femur")
        let tint = read(back,297,1022), other = read(back,422,1022)
        precondition(tint.z > tint.y && other.y > other.z)
        var pose = MapPose()
        pose.move(CGSize(width:45,height:-90),in:logical,panning:true,back:true)
        pose.magnify(2)
        precondition(pose.pan == SIMD2(0.25,-0.5))
        let turned = pose.facing(back:true)
        precondition(turned.pan == pose.pan && turned.orientation == .back)
        let enlarged = try frame(scene,turned,colors,pixels).1
        precondition(pick(enlarged,207.5,482) == "Left femur")
        let knees = try frame(scene,MapPose(yaw:.pi,layer:.joints),colors,pixels).1
        precondition(pick(knees,148.5,511) == "Left knee" && pick(knees,211,511) == "Right knee")
        let peeled = try frame(scene,MapPose(hidden:[patella]),colors,pixels).1
        precondition(pick(peeled,148.5,511) == "Left femur" && pick(ids,148.5,511) == "Left patella")
        let zoomed = try frame(scene,MapPose(zoom:2,pan:SIMD2(0.25,-0.5)),colors,pixels).1
        precondition(pick(zoomed,207.5,482) == "Left patella")
        let joints = try frame(scene,MapPose(layer:.joints),colors,pixels).1
        precondition(pick(joints,148.5,511) == "Left knee" && pick(joints,211,511) == "Right knee")
        precondition(visible(joints) == Set(targets.indices.filter { targets[$0].kind == "Joint" }))
        let muted = try frame(scene,MapPose(layer:.joints,hidden:[names["Left knee"]!]),colors,pixels).1
        precondition(pick(muted,148.5,511) == nil && pick(muted,211,511) == "Right knee")
        precondition(pick(ids,150,190) == "Left fourth rib")
        let all = try frame(scene,MapPose(layer:.all),colors,pixels).1
        precondition(pick(all,150,190) == "Sternocostal part of left pectoralis major")

        // Check every structure, including small buried ones. First walk the
        // visible IDs, then peel other surfaces and magnify the remainder.
        for layer in [MapLayer.bones,.muscles,.organs,.tissues] {
            let members = Set(targets.indices.filter { layer.contains(targets[$0]) })
            var seen = Set<Int>()
            for yaw in [Float(0),.pi] {
                let texture = try frame(scene,MapPose(yaw:yaw,layer:layer),colors,pixels).1
                seen.formUnion(visible(texture))
            }
            precondition(seen.isSubset(of:members))
            for i in members.subtracting(seen) {
                let f = targets[i].focus
                let z = min(28,760/f.w)
                let pan = SIMD2(f.x,f.z-775)*(0.96*z/1800)
                let pose = MapPose(zoom:z,pan:pan,layer:layer,hidden:Array(members.subtracting([i])))
                let hits = try autoreleasepool {
                    try visible(frame(scene,pose,colors,CGSize(width:192,height:192)).1)
                }
                precondition(hits == [i],"Map could not expose "+targets[i].name)
            }
        }
        print("PASS map depth, rotation, zoom, peeling, highlight, Retina picks and all \(targets.count) IDs")
    }
}

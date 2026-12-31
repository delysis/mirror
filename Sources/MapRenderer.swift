import MetalKit

/// Geometry and ID are attachments in the same depth-tested pass. Each frame
/// owns its ID texture so a later orbit cannot change a completed frame's picks.
final class MapRenderer {
    private let vertices, indices, joints: MTLBuffer
    private let pipeline: MTLRenderPipelineState
    private let depth: MTLDepthStencilState
    private let targets: [StudyTarget]
    private let neighborhoods: [Range<Int>:Int]

    /// Joint entries reuse subsets of bone triangles. Keep the adjacency list
    /// per range so two reports on opposite ends of one bone stay distinct.
    private struct Joint {
        let focus: SIMD4<Float>
        let id: UInt32
    }

    init(_ renderer: Renderer, resources: URL, targets: [StudyTarget]) throws {
        guard targets.count <= Int(UInt16.max) else { throw MirrorError("Too many map entries.") }
        self.targets = targets
        (vertices,indices,_) = renderer.studyGeometry
        let gpu = renderer.device
        let library = try gpu.makeLibrary(URL:resources.appendingPathComponent("Mirror.metallib"))
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name:"mapProject")
        descriptor.fragmentFunction = library.makeFunction(name:"mapLight")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.colorAttachments[1].pixelFormat = .r16Uint
        descriptor.depthAttachmentPixelFormat = .depth32Float
        pipeline = try gpu.makeRenderPipelineState(descriptor:descriptor)
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .less
        test.isDepthWriteEnabled = true

        var links = [Range<Int>:[Joint]]()
        for (index,t) in targets.enumerated() where t.kind == "Joint" {
            for range in t.ranges {
                links[range,default:[]].append(Joint(focus:t.focus,id:UInt32(index+1)))
            }
        }
        let end = Joint(focus:.zero,id:0)
        var table = [end], offsets = [Range<Int>:Int]()
        for (range,entries) in links {
            offsets[range] = table.count
            table += entries
            table.append(end)
        }
        guard let adjacency = gpu.makeBuffer(bytes:table,length:table.count*MemoryLayout<Joint>.stride),
              let state = gpu.makeDepthStencilState(descriptor:test) else {
            throw MirrorError("Cannot open the body map.")
        }
        depth = state
        joints = adjacency
        neighborhoods = offsets
    }

    func draw(_ command: MTLCommandBuffer, pass: MTLRenderPassDescriptor, pose: MapPose,
              colors: [SIMD3<Float>], highlight: Int?) -> MTLTexture? {
        guard let surface = pass.colorAttachments[0].texture, colors.count == targets.count else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r16Uint,width:surface.width,
                                                           height:surface.height,mipmapped:false)
        desc.storageMode = .shared
        desc.usage = .renderTarget
        guard let ids = command.device.makeTexture(descriptor:desc) else { return nil }
        let attachment = pass.colorAttachments[1]!
        attachment.texture = ids
        attachment.loadAction = .clear
        attachment.clearColor = MTLClearColorMake(0,0,0,0)
        attachment.storeAction = .store

        // Slot zero is background, also used for the faint joint context.
        var palette = [SIMD4<Float>(0.16,0.24,0.28,0)]
        palette.reserveCapacity(colors.count + 1)
        for rgb in colors { palette.append(SIMD4(rgb,0)) }
        if let i = highlight, targets.indices.contains(i) { palette[i+1].w = 1 }
        for i in pose.hidden where targets.indices.contains(i) { palette[i+1].w = -1 }
        guard let paints = command.device.makeBuffer(bytes:palette,length:palette.count*MemoryLayout<SIMD4<Float>>.stride),
              let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(vertices,offset:0,index:0)
        encoder.setFragmentBuffer(paints,offset:0,index:0)
        encoder.setFragmentBuffer(joints,offset:0,index:1)

        let w = Float(surface.width), h = Float(surface.height)
        let scale = min(h*0.96,w*1.92)*pose.zoom/1800
        let pan = pose.pan * min(w,h)
        let right = SIMD3<Float>(cos(pose.yaw),sin(pose.yaw),0)
        let up = SIMD3<Float>(-right.y*sin(pose.pitch),right.x*sin(pose.pitch),cos(pose.pitch))
        let jointMode = pose.layer == .joints
        var camera = (SIMD4(pose.orientation.sign*right,0), SIMD4(up,0), SIMD4(simd_cross(up,right),jointMode ? Float(1):0),
                      SIMD4(2*scale/w,2*scale/h,2*pan.x/w,-2*pan.y/h))
        let length = MemoryLayout.size(ofValue:camera)
        encoder.setVertexBytes(&camera,length:length,index:1)

        func paint(_ range: Range<Int>, _ slot: Int) {
            encoder.drawIndexedPrimitives(type:.triangle,indexCount:range.count,indexType:.uint32,
                    indexBuffer:indices,indexBufferOffset:range.lowerBound*4,instanceCount:1,
                    baseVertex:0,baseInstance:slot)
        }
        if jointMode {
            for t in targets where t.kind == "Bone" {
                for range in t.ranges { paint(range,0) }
            }
            for (range,offset) in neighborhoods { paint(range,offset) }
        } else {
            for (i,t) in targets.enumerated() where pose.layer.contains(t) && palette[i+1].w >= 0 {
                for range in t.ranges { paint(range,i+1) }
            }
        }
        encoder.endEncoding()
        return ids
    }

    /// Read one texel from the last completed frame. SwiftUI and Metal both
    /// count from the top left. Logical points need not be drawable pixels.
    static func pick(_ ids: MTLTexture, at point: CGPoint, in size: CGSize) -> Int? {
        guard ids.pixelFormat == .r16Uint, size.width.isFinite, size.height.isFinite,
              point.x >= 0, point.y >= 0, point.x < size.width, point.y < size.height else { return nil }
        let x = min(ids.width-1,Int(point.x/size.width*CGFloat(ids.width)))
        let y = min(ids.height-1,Int(point.y/size.height*CGFloat(ids.height)))
        var id: UInt16 = 0
        ids.getBytes(&id,bytesPerRow:2,from:MTLRegionMake2D(x,y,1,1),mipmapLevel:0)
        return id == 0 ? nil : Int(id)-1
    }
}

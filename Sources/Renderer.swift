import AppKit
import MetalKit
import SwiftUI

/// A single pixel transform for the GPU, camera image and pointer gestures.
/// Close-ups share the same crop for light, surfaces, guides and input.
struct Framing {
    let k:Float
    let offset:V2
    init(view:V2, source:V2, focus:V2?, portrait:Float?=nil, paired:Bool=false, centerX:Float?=nil,
         headroom:Float=0) {
        let height=view.y-(focus==nil ? headroom:0)
        let fit=min(view.x/source.x,height/source.y)
        guard let focus else {
            // Fill a tall split pane with the sensor's full vertical field.
            // Keep a dead zone in the middle so the crop stays still at rest.
            let scale=paired ? min(height/source.y,fit*2.1):fit
            k=scale
            var off=(view-source*scale)*0.5
            off.y=max(off.y,headroom)
            if paired,off.x<0,let centerX {
                let shift=(centerX-source.x*0.5)*scale
                let dead=view.x*0.12
                off.x -= clipped(shift-clipped(shift,-dead,dead),off.x,-off.x)
            }
            offset=off
            return
        }
        k=portrait.map{max(fit,min(view.y/($0*1.48),view.x/($0*1.15)))} ?? fit*1.90
        var off=view*0.5-focus*k
        let room=view-source*k
        for i in 0...1 {
            off[i]=room[i]>=0 ? room[i]*0.5:clipped(off[i],room[i],0)
        }
        offset=off
    }
}

enum Look:Int,CaseIterable {
    case glass=0, room, cast
    var label:String {switch self {case .glass:"Glass";case .room:"Room";case .cast:"Cast"}}
    var symbol:String {switch self {case .glass:"circle.lefthalf.filled";case .room:"person.and.background.dotted";case .cast:"person.fill"}}
}
/// Reflect only a frontal view. The anatomical left side then stays on the
/// viewer's left in both opposing views. Depth and the body basis never flip.
enum ViewFacing: String {
    case mirror = "Mirror", back = "Back", side = "Side", above = "Above", below = "Below"

    init(yaw: Float, pitch: Float = 0) {
        if abs(cos(pitch)) < 0.00001 {
            self = pitch > 0 ? .above : .below
        } else {
            let front = cos(yaw)
            self = front > 0.00001 ? .mirror : front < -0.00001 ? .back : .side
        }
    }

    var mirrored: Bool { self == .mirror }
    var sign: Float { mirrored ? -1 : 1 }

    // A side camera can hover around 90° for an entire session. Switch to
    // direct slightly before profile, then require a clear turn to come back.
    mutating func follow(yaw: Float) {
        guard yaw.isFinite else { return }
        let front = cos(yaw)
        if front > (mirrored ? 0.07 : 0.25) { self = .mirror }
        else if front < (self == .back ? -0.07 : -0.25) { self = .back }
        else { self = .side }
    }
}

struct Exposure {
    var frame: PoseFrame?
    var rig: Rig?
    var plate: Plate = .torso
    var look:Look = .glass
    var guides = false
    var idle = true
    var opacity: Float = 0.92
    var light: Float = 0.83
    var density: Float = 2
    var focus: V2?

    var spectrum=true
    var power:Float=1
    var scanning=false
    var pinned=false
    var illumination=Illumination()
    var excursion:Float=0
    var paired=false
    var profileTravel:Float?
    var showLevel=false
    var showRock=false
    var others:[Rig]=[]
    var pelvicLayer:PelvicLayer = .whole
    // Camera-independent view controls. Offsets are fractions of this pane.
    var atlasYaw:Float = 0
    var atlasPitch:Float = 0
    var atlasZoom:Float = 1
    var atlasCenter:Float = 0
    var atlasHorizontal:Float = 0
    var atlasTopInset:Float = 0 // fraction beneath overlaid controls
    var liveFacing:ViewFacing = .mirror
    var facing:ViewFacing {
        idle && frame == nil ? ViewFacing(yaw:atlasYaw,pitch:atlasPitch) : liveFacing
    }

    /// Each even row is a pair of endpoints in unmirrored camera pixels.
    /// Odd rows distinguish linked spine segments from measured residuals.
    func checks(_ rig:Rig) -> [V4] {
        var strokes=[V4]()
        let b=rig.transforms
        func line(_ a:V2,_ z:V2,_ kind:Float) {
            strokes.append(V4(a.x,a.y,z.x,z.y));strokes.append(V4(kind,0,0,0))
        }
        func fit(_ obs:V2?,_ at:V2) {if let obs {line(obs,at,1)}}
        let last=plate == .head ? 7:24
        for i in (plate == .pelvis ? 19:0)..<last where b[106+i].active {
            let joint=Rig.discs[i],next=Rig.discs[i+1],m=b[106+i]
            line(rig.pixel(m,joint.x,joint.z,y:joint.y),rig.pixel(m,next.x,next.z,y:next.y),0)
        }
        if let f=frame {
            if plate != .pelvis,let face=f.face,b[1].active,plate.showsLimbs || plate == .head {
                fit(face.leftEye,rig.pixel(b[1],29.76,1517.74,y:-161.16))
                fit(face.rightEye,rig.pixel(b[1],-31.08,1517.74,y:-161.16))
                fit(face.anchors?.nose,rig.pixel(b[1],-0.66,1487.74,y:-200.16))
                fit(face.anchors?.upperLip,rig.pixel(b[1],-0.66,1456.74,y:-188.16))
                fit(face.chin,rig.pixel(b[25],-0.66,1415.74,y:-177.16))
            }
            if plate != .head {
                let map=PoseMap(frameSize:V2(Float(f.width),Float(f.height)),joints:f.joints)
                if plate.showsLimbs,b[130].active {
                    // Two projected axes make translation and rock legible
                    // even when both hip sockets coincide in profile.
                    let hip=b[130]
                    if paired || showLevel {
                        line(rig.pixel(hip,-87,811,y:-80),rig.pixel(hip,87,811,y:-80),0)
                    }
                    let from=rig.pixel(hip,0,848,y:-154),to=rig.pixel(hip,0,848,y:1)
                    if let travel=profileTravel,simd_length(from-to)>rig.scale*105 {
                        // Dashed neutral axis follows the shoulder frame,
                        // while the solid line belongs to the actual pelvis.
                        let center=rig.pixel(hip,0,811,y:-80)
                        let neutral=center-V2(travel,37*rig.scale)
                        let half=V2(0.5*simd_length(from-to),0)
                        line(neutral-half,neutral+half,3)
                        let tick=V2(0,25*rig.scale)
                        line(neutral-tick,neutral+tick,3)
                        line(from,to,4)
                    } else if showRock {
                        let mid=(from+to)*0.5,half=V2(simd_distance(from,to)*0.5,0)
                        line(mid-half,mid+half,3)
                        line(from,to,4)
                    } else if paired {line(from,to,0)}
                }
                for i in 0...1 {
                    let name=i==0 ? "right_":"left_"
                    let side:Float=i==0 ? -1:1
                    if plate != .pelvis {fit(map.joint(name+"shoulder"),rig.guides[i])}
                    if plate == .back {
                        let collar=b[26+i],blade=b[28+i]
                        let sc=Rig.sternoclavicular[i],ac=Rig.acromioclavicular[i]
                        line(rig.pixel(collar,sc.x,sc.z,y:sc.y),rig.pixel(collar,ac.x,ac.z,y:ac.y),0)
                        // Medial and inferior extrema measured on each mesh.
                        let medial=i==0 ? rig.pixel(blade,-57.0625,1298,y:-10.9375):rig.pixel(blade,57.0625,1300.0625,y:-11.4375)
                        let tip=rig.pixel(blade,i==0 ? -94.4375:94.625,1183.9375,y:-5.25)
                        line(medial,medial,2);line(tip,tip,2)
                    }
                    fit(map.joint(name+"hip"),rig.pixel(b[130],87*side,811,y:-80))
                    if plate == .pelvis {continue}
                    if b[16+i].active {fit(map.joint(name+"knee"),rig.pixel(b[16+i],73*side,374,y:-82))}
                    if b[18+i].active {fit(map.joint(name+"ankle"),rig.pixel(b[18+i],74*side,-3,y:-74))}
                }
            }
        }
        return strokes
    }

    // Reserve the same space throughout Camera Tech. Don't zoom when the
    // aperture opens or chase a moving crown with the camera crop.
    private func headroom(_ size:V2)->Float {
        guard plate == .radiant,illumination.cameraTech else {return 0}
        return min(size.y*0.18,size.x*0.5/tan(CrownLens.halfAngle)+size.y*0.01)
    }

    func framing(_ size:V2,_ src:V2) -> Framing {
        // Keep every participant in the image, even in the split view.
        if !others.isEmpty || frame?.crowd.isEmpty==false {
            return Framing(view:size,source:src,focus:nil,headroom:scanning ? 0:headroom(size))
        }
        // Do not zoom into a pelvis extrapolated from shoulders alone.
        if !scanning,plate == .pelvis,let rig,let frame,rig.transforms[130].active {
            let map=PoseMap(frameSize:src,joints:frame.joints)
            if map.joint("left_hip") != nil || map.joint("right_hip") != nil {
                let center=rig.transforms[130].camera(CameraPoint(0,-77,pelvicLayer.center),rig.scale)
                let span=pelvicLayer.height*rig.scale*rig.lensGain(center.z)
                return Framing(view:size,source:src,focus:rig.projected(center),portrait:max(36,span*0.81))
            }
        }
        if !scanning,plate == .head,let rig,rig.transforms[1].active {
            // Include the depth component, so nodding cannot shrink the
            // inferred skull and make the close-up zoom in on an open jaw.
            let head=rig.transforms[1],dz=head.depth.z*rig.scale
            let center=head.camera(CameraPoint(0,-97,1510),rig.scale)
            let length=sqrt(simd_length_squared(head.dz)+dz*dz)*rig.lensGain(center.z)
            return Framing(view:size,source:src,focus:rig.projected(center),
                           portrait:max(12,length*215))
        }
        return Framing(view:size,source:src,focus:scanning ? nil:focus,paired:paired,
                       centerX:rig.map{$0.pixel($0.transforms[0],0,1315).x},
                       headroom:frame != nil && !scanning ? headroom(size):0)
    }

    func setup(_ size: V2) -> (Rig?, V2) {
        if let f=frame {
            var model=rig
            if plate == .pelvis && pelvicLayer != .whole {model?.materials(.pelvis,pelvicLayer:pelvicLayer)}
            return (model,V2(Float(f.width),Float(f.height)))
        }
        if !idle {return (nil,size)}
        let height:Float,width:Float,center:Float
        switch plate {
        case .pelvis: (height,width,center)=(pelvicLayer.height,pelvicLayer.height,pelvicLayer.center)
        case .back: (height,width,center)=(1010,490,1176)
        case .head: (height,width,center)=(332,260,1501)
        case .heart: (height,width,center)=(489,490,1209)
        case .whole,.muscle,.radiant,.bones: (height,width,center)=(1850,810,774)
        case .torso,.breath,.viscera: (height,width,center)=(810,490,1090)
        }
        // The scene fills the window. At reset keep the crown clear of the
        // controls and fit the soles, including in a short, wide split pane.
        // The 1850-unit view already leaves about 3% above the scalp.
        let room:Float = height == 1850 ? 0.028 : 0
        let inset=size.y*max(0,atlasTopInset-room)
        var k=min((size.y-inset)/height,size.x/width)*atlasZoom
        var origin=size*(V2(0.5,0.5)+V2(facing.sign*atlasHorizontal,atlasCenter)) + V2(0,inset/2-(1315-center)*k)
        if plate == .radiant && illumination.cameraTech {
            // Frame the camera-free score once, with room for both outer
            // rays. Keep the feet anchored, even on very wide displays.
            let floor=center-height/2
            let room=headroom(size)
            let fit=(size.y-room)/(CrownLens.summit.z-floor)
            if fit<k {
                k=fit
                origin.y=size.y-(1315-floor)*k
            }
        }
        let p=Projection(origin:origin,right:V2(k,0),down:V2(0,k))
        // Use one rigid frame, including depth and normals, for every surface
        // in the atlas. Tilt around the selected area's center, not the feet.
        let pivot=p.at(0,center)
        let basis=atlasPitch == 0 ? Bone.trunk(p,yaw:atlasYaw) :
            Bone.basis(Bone.rotation(0,atlasYaw,atlasPitch),CameraPoint(repeating:k),
                       pivot:CameraPoint(0,-77,center),target:CameraPoint(pivot.x,pivot.y,0),scale:k)
        var atlas=Rig(scale:k)
        atlas.transforms=Array(repeating:basis,count:Rig.count)
        atlas.guides=[basis.point(-160,1315),basis.point(160,1315),basis.point(0,1315),basis.point(0,812)]
        atlas.materials(plate,pelvicLayer:pelvicLayer)
        return (atlas,size)
    }
}

struct MirrorError: LocalizedError {
    let errorDescription: String?
    init(_ message:String) {errorDescription=message}
}
private struct Uniforms {
    var dims, fit, controls, shoulders, midline: V4
    var modes,leftArm,rightArm,lamp: V4
    var beam,field,practice,axis:V4
    var leftReach,rightReach,perspective,coverReach:V4
    var verticalLens,aperture:V2
    var dome,pillar,sheet,palms:V4
    var actor:SIMD4<UInt32>
}

private struct Atlas {
    let vertices,indices:MTLBuffer
    let parts,backParts:[[Range<Int>]]
    private struct Part:Decodable {
        let id:Int
        let back:[Range<Int>]?
    }
    init(_ gpu:MTLDevice,_ url:URL) throws {
        let data=try Data(contentsOf:url,options:.mappedIfSafe)
        let invalid=MirrorError("Invalid anatomical mesh.")
        guard data.count>=8, MemoryLayout<Bone>.stride==80 else {throw invalid}
        let result=try data.withUnsafeBytes { (raw:UnsafeRawBufferPointer) -> (MTLBuffer,MTLBuffer,[Range<Int>]) in
            let nv=Int(raw.loadUnaligned(as:UInt32.self))
            let ni=Int(raw.loadUnaligned(fromByteOffset:4,as:UInt32.self))
            let offset=8+16*nv
            guard nv>0,ni>0,ni%3==0,offset+ni*4==raw.count,let ptr=raw.baseAddress else {throw invalid}
            var starts=[Int]()
            for i in 0..<ni {
                let index=Int(raw.loadUnaligned(fromByteOffset:offset+i*4,as:UInt32.self))
                guard index<nv else {throw invalid}
                let id=Int(raw.loadUnaligned(fromByteOffset:8+16*index+6,as:UInt16.self))
                if id==starts.count && i%3==0 && id<Rig.count {starts.append(i)}
                guard id==starts.count-1 else {throw invalid}
            }
            guard starts.count==Rig.count,
                  let v=gpu.makeBuffer(bytes:ptr.advanced(by:8),length:nv*16,options:.storageModeShared),
                  let ix=gpu.makeBuffer(bytes:ptr.advanced(by:offset),length:ni*4,options:.storageModeShared)
            else {throw invalid}
            starts.append(ni)
            return (v,ix,(0..<Rig.count).map{starts[$0]..<starts[$0+1]})
        }
        vertices=result.0;indices=result.1
        parts=result.2.map{[$0]}
        let table=try Data(contentsOf:url.deletingLastPathComponent().appendingPathComponent("parts.json"))
        let metadata=try JSONDecoder().decode([Part].self,from:table)
        guard metadata.count==Rig.count else {throw invalid}
        var back=parts
        for id in [135,136,143,144,145,146,147,148] {
            let group=result.2[id]
            guard metadata[id].id==id,let ranges=metadata[id].back,!ranges.isEmpty else {throw invalid}
            back[id]=try ranges.map { r in
                guard !r.isEmpty,r.lowerBound>=0,r.upperBound<=group.count,
                      r.lowerBound%3==0,r.count%3==0 else {throw invalid}
                return (group.lowerBound+r.lowerBound)..<(group.lowerBound+r.upperBound)
            }
        }
        backParts=back
    }
}

final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let plot, compose, guideInk: MTLRenderPipelineState
    private let reduce:MTLComputePipelineState
    private var emission:MTLTexture?
    private static let passes:[[Int]] = [
        [0,1]+Array(10...21)+Array(24...130),
        [3,5,6,7,8]+Array(160...166), [4,22],
        [9]+Array(131...159)+Array(167...171), [2,23]]
    // The front and back of the scalp overlap in a frontal mirror. Reuse
    // the two empty organ passes for the far muscles and pearl sheet, so
    // either belly can show through the other without extra render targets.
    private static let backPasses:[[Int]] = [
        passes[0], [172], [174], passes[3]+[173], []
    ]
    private let depthState: MTLDepthStencilState
    private let mesh:Atlas
    // Study reads the same immutable position and index buffers as the live rig.
    var studyGeometry:(MTLBuffer,MTLBuffer,[Range<Int>]) {
        let ids=[0,1]+Array(10...21)+Array(24...130)
        return (mesh.vertices,mesh.indices,ids.flatMap{mesh.parts[$0]})
    }
    private let empty: MTLTexture
    private var cache: CVMetalTextureCache!
    private var layers=[MTLTexture]()
    private var depth:MTLTexture?
    private let slots=DispatchSemaphore(value:3)
    init(resources:URL) throws {
        guard let gpu=MTLCreateSystemDefaultDevice(),let commands=gpu.makeCommandQueue()
        else {throw MirrorError("Metal is unavailable.")}
        device=gpu;queue=commands
        let lib=try gpu.makeLibrary(URL:resources.appendingPathComponent("Mirror.metallib"))
        func pipeline(_ vs:String,_ fs:String,_ surface:Bool) throws -> MTLRenderPipelineState {
            let p=MTLRenderPipelineDescriptor()
            p.vertexFunction=lib.makeFunction(name:vs)
            p.fragmentFunction=lib.makeFunction(name:fs)
            p.colorAttachments[0].pixelFormat=surface ? .rgba16Float:.bgra8Unorm
            if surface {p.depthAttachmentPixelFormat = .depth32Float}
            if vs=="checkVertex",let c=p.colorAttachments[0] {
                c.isBlendingEnabled=true
                c.sourceRGBBlendFactor = .sourceAlpha
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try gpu.makeRenderPipelineState(descriptor:p)
        }
        guideInk=try pipeline("checkVertex","checkInk",false)
        plot=try pipeline("project","storeSurface",true)
        compose=try pipeline("canvas","composite",false)
        guard let bloom=lib.makeFunction(name:"heartLight") else {throw MirrorError("Light kernel missing.")}
        reduce=try gpu.makeComputePipelineState(function:bloom)
        let z=MTLDepthStencilDescriptor()
        z.depthCompareFunction = .less
        z.isDepthWriteEnabled=true
        guard let state=gpu.makeDepthStencilState(descriptor:z) else {throw MirrorError("Depth buffer unavailable.")}
        depthState=state
        mesh=try Atlas(gpu,resources.appendingPathComponent("mesh.bin"))
        let stub=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:1,height:1,mipmapped:false)
        guard let blank=gpu.makeTexture(descriptor:stub) else {throw MirrorError("GPU allocation failed.")}
        empty=blank
        guard CVMetalTextureCacheCreate(nil,nil,gpu,nil,&cache)==kCVReturnSuccess else {throw MirrorError("Camera texture cache failed.")}
    }
    private func resize(_ width:Int,_ height:Int) throws {
        guard depth?.width != width || depth?.height != height else {return}
        let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba16Float,width:width,height:height,mipmapped:false)
        d.storageMode = .private
        d.usage=[.renderTarget,.shaderRead]
        let targets=Self.passes.compactMap{ _ in device.makeTexture(descriptor:d)}
        d.pixelFormat = .depth32Float
        d.storageMode = .memoryless
        d.usage = [.renderTarget]
        let small=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r16Float,width:(width+3)/4,height:(height+3)/4,mipmapped:true)
        small.storageMode = .private
        small.usage=[.shaderRead,.shaderWrite]
        guard targets.count==Self.passes.count,let bloom=device.makeTexture(descriptor:small),let z=device.makeTexture(descriptor:d) else {throw MirrorError("Insufficient GPU memory.")}
        depth=z;layers=targets;emission=bloom
    }
    func render(_ e:Exposure,to target:MTLTexture,present:CAMetalDrawable?=nil,wait:Bool=false) throws {
        if !wait && slots.wait(timeout:.now()) != .success {return}
        var submitted=false
        defer {if !submitted && !wait {slots.signal()}}
        try resize(target.width,target.height)
        guard let cb=queue.makeCommandBuffer() else {throw MirrorError("No render target.")}
        var references=[CVMetalTexture]()
        func texture(_ buffer:CVPixelBuffer?,_ format:MTLPixelFormat) throws -> MTLTexture {
            guard let buffer else {return empty}
            var ref:CVMetalTexture?
            let status=CVMetalTextureCacheCreateTextureFromImage(nil,cache,buffer,nil,format,
                CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer),0,&ref)
            if status==kCVReturnSuccess,let ref,let t=CVMetalTextureGetTexture(ref) {
                references.append(ref)
                return t
            }
            // Some Vision backends return a mask without an IOSurface.
            let w=CVPixelBufferGetWidth(buffer),h=CVPixelBufferGetHeight(buffer)
            let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:format,width:w,height:h,mipmapped:false)
            d.storageMode = .shared
            guard let t=device.makeTexture(descriptor:d),CVPixelBufferLockBaseAddress(buffer,.readOnly)==0
                else {throw MirrorError("Camera texture unavailable.")}
            defer {CVPixelBufferUnlockBaseAddress(buffer,.readOnly)}
            guard let ptr=CVPixelBufferGetBaseAddress(buffer) else {throw MirrorError("Camera texture unavailable.")}
            t.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:ptr,bytesPerRow:CVPixelBufferGetBytesPerRow(buffer))
            return t
        }
        let photo=try texture(e.frame?.pixelBuffer,.bgra8Unorm)
        let mask=try texture(e.frame?.crowdMask ?? e.frame?.mask,.r8Unorm)
        let size=V2(Float(target.width),Float(target.height))
        let (rig,src)=e.setup(size)
        let layout=e.framing(size,src)
        // The composite can encounter any participant in any of its five
        // layers. Keep the whole frame's transforms alive in one buffer.
        var rigs=[rig]
        if e.frame != nil {
            for var guest in e.others.prefix(4) {
                if e.plate == .pelvis && e.pelvicLayer != .whole {guest.materials(.pelvis,pelvicLayer:e.pelvicLayer)}
                rigs.append(guest)
            }
        }
        let bones=rigs.flatMap { $0?.transforms ?? Array(repeating:Bone(),count:Rig.count) }
        guard let emission,let constants=bones.withUnsafeBytes({device.makeBuffer(bytes:$0.baseAddress!,length:$0.count,options:.storageModeShared)}) else {throw MirrorError("Pose buffer unavailable.")}
        let light=e.illumination
        let radiant=e.plate == .radiant && !e.scanning
        let slice=radiant ? light.sheet:nil
        func uniforms(_ index:Int,_ rig:Rig?)->Uniforms {
            let bones=rig?.transforms ?? []
            var lamp=rig.map{light.position($0,layout)} ?? V4.zero
            let power:Float=radiant && rig?.transforms[2].active==true && slice==nil ? e.power*light.strength:0
            lamp.w=power
            var crown=layout.offset+layout.k*(rig?.pixel(bones[1],0,1632,y:-86) ?? .zero)
            var root=layout.offset+layout.k*(rig?.pixel(bones[130],0,746,y:-82) ?? .zero)
            if light.usesPillar {
                crown.x=lamp.x
                root.x=lamp.x
            }
            func cover(_ i:Int)->V2 {
                guard let rig else {return .one}
                let residual=V2(rig.reach[i].x,rig.reach[i].y)
                guard rig.perspective.w>0 else {return residual}
                // The arm matte still needs the projected endpoint radii.
                // Calibrated vertices themselves take the lens only once.
                let bone=bones[12+i]
                let elbow=bone.camera(CameraPoint(i==0 ? -212:212,-69,1040),rig.scale)
                let wrist=bone.camera(EndAtlas.wrist[i],rig.scale)
                return residual*V2(rig.lensGain(elbow.z),rig.lensGain(wrist.z))
            }
            let left=cover(0),right=cover(1)
            let ray=rig.map{light.direction($0)} ?? V4.zero
            let lens=CrownLens(rig,layout,light)
            var u=Uniforms(dims:V4(size.x,size.y,src.x,src.y),fit:V4(layout.offset.x,layout.offset.y,layout.k,slice != nil ? -1:radiant ? light.pulse:0),
                           controls:V4(e.opacity,e.light,0,e.density),shoulders:.zero,midline:.zero,
                           modes:V4(Float(e.look.rawValue),rig?.scale ?? 1,e.spectrum && e.plate != .bones && !(e.plate == .pelvis && e.pelvicLayer == .bones) ? 1:0,e.plate == .radiant ? 1:0),
                           leftArm:rig?.arms[0] ?? .zero,rightArm:rig?.arms[1] ?? .zero,
                           lamp:lamp,beam:ray,
                           field:V4(light.opposite,light.lens,light.surround,CrownLens.halfAngle),
                           practice:V4(Float(light.region.rawValue),light.accent,e.excursion,e.plate == .back ? 1:0),
                           axis:V4(crown.x,crown.y,root.x,root.y),
                           leftReach:rig?.reach[0] ?? .one,rightReach:rig?.reach[1] ?? .one,
                           perspective:rig?.perspective ?? .zero,coverReach:V4(left.x,left.y,right.x,right.y),
                           verticalLens:rig?.verticalLens ?? V2(0,1),
                           aperture:V2(lens.radius,lens.visibility),
                           dome:V4(lens.center.x,lens.center.y,lens.vault.x,lens.vault.y),
                           pillar:lens.impact(lamp,light.alignment),
                           sheet:rig.flatMap{slice?.equation(in:$0)} ?? .zero,
                           palms:radiant && light.band ? palmBand(rig,layout,paired:e.paired):.zero,
                           actor:SIMD4(UInt32(index),UInt32(rigs.count),UInt32(Rig.count),e.facing.mirrored ? 1:0))
            if index==0,slice==nil,e.pinned,let markers=rig?.guides,markers.count==4 {
                u.controls.z=1
                u.shoulders=V4(markers[0].x,markers[0].y,markers[1].x,markers[1].y)
                u.midline=V4(markers[2].x,markers[2].y,markers[3].x,markers[3].y)
            }
            return u
        }
        var views=rigs.enumerated().map {uniforms($0.offset,$0.element)}
        func encoder(_ dest:MTLTexture,_ clear:Bool) throws -> MTLRenderCommandEncoder {
            let pass=MTLRenderPassDescriptor()
            let c=pass.colorAttachments[0]!
            c.texture=dest
            c.loadAction=clear ? .clear:.dontCare
            c.clearColor=MTLClearColorMake(0,0,0,0)
            c.storeAction = .store
            if clear {
                pass.depthAttachment.texture=depth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.clearDepth=1
                pass.depthAttachment.storeAction = .dontCare
            }
            guard let encoder=cb.makeRenderCommandEncoder(descriptor:pass) else {throw MirrorError("Could not encode the frame.")}
            return encoder
        }
        let passes=e.plate == .back ? Self.backPasses:Self.passes
        let parts=e.plate == .back ? mesh.backParts:mesh.parts
        for (i,groups) in passes.enumerated() {
            let a=try encoder(layers[i],true)
            if e.opacity>0 {
                a.setRenderPipelineState(plot)
                a.setDepthStencilState(depthState)
                a.setVertexBuffer(mesh.vertices,offset:0,index:0)
                for (index,person) in rigs.enumerated() {
                    guard let person else {continue}
                    a.setVertexBuffer(constants,offset:index*Rig.count*MemoryLayout<Bone>.stride,index:1)
                    person.bands.withUnsafeBytes{a.setVertexBytes($0.baseAddress!,length:$0.count,index:3)}
                    a.setVertexBytes(&views[index],length:MemoryLayout<Uniforms>.stride,index:2)
                    for group in groups where person.transforms[group].active && person.transforms[group].ink.w>0 {
                        for range in parts[group] {
                            a.drawIndexedPrimitives(type:.triangle,indexCount:range.count,indexType:.uint32,
                                                    indexBuffer:mesh.indices,indexBufferOffset:range.lowerBound*4)
                        }
                    }
                }
            }
            a.endEncoding()
        }
        if e.opacity>0,views.contains(where:{$0.lamp.w>0}) {
            guard let c=cb.makeComputeCommandEncoder() else {throw MirrorError("Light pass unavailable.")}
            c.setComputePipelineState(reduce)
            c.setTexture(layers[4],index:0)
            c.setTexture(emission,index:1)
            c.dispatchThreads(MTLSize(width:emission.width,height:emission.height,depth:1),
                              threadsPerThreadgroup:MTLSize(width:8,height:8,depth:1))
            c.endEncoding()
            guard let blit=cb.makeBlitCommandEncoder() else {throw MirrorError("Scattering pass unavailable.")}
            blit.generateMipmaps(for:emission)
            blit.endEncoding()
        }
        let b=try encoder(target,false)
        b.setRenderPipelineState(compose)
        b.setFragmentTexture(photo,index:0)
        for i in layers.indices {b.setFragmentTexture(layers[i],index:1+i)}
        b.setFragmentTexture(mask,index:6)
        b.setFragmentTexture(emission,index:7)
        views.withUnsafeBytes{b.setFragmentBytes($0.baseAddress!,length:$0.count,index:0)}
        b.setFragmentBuffer(constants,offset:0,index:1)
        b.drawPrimitives(type:.triangle,vertexStart:0,vertexCount:3)
        if slice==nil,e.guides,!e.pinned,let rig {
            let lines=e.checks(rig)
            if !lines.isEmpty {
                b.setRenderPipelineState(guideInk)
                b.setVertexBytes(&views[0],length:MemoryLayout<Uniforms>.stride,index:0)
                lines.withUnsafeBytes { b.setVertexBytes($0.baseAddress!,length:$0.count,index:1) }
                b.drawPrimitives(type:.triangleStrip,vertexStart:0,vertexCount:4,instanceCount:lines.count/2)
            }
        }
        b.endEncoding()
        if let present {cb.present(present)}
        cb.addCompletedHandler { [slots,references,frame=e.frame] _ in
            withExtendedLifetime((references,frame)) {}
            if !wait {slots.signal()}
        }
        submitted=true
        cb.commit()
        if wait {
            cb.waitUntilCompleted()
            if let error=cb.error {throw error}
        }
    }
}

struct MirrorSurface: NSViewRepresentable {
    let renderer:Renderer
    let exposure:Exposure
    let onFailure:(String)->Void
    final class Driver:NSObject, MTKViewDelegate {
        var snapshot: MirrorSurface
        var failed=false
        init(_ s:MirrorSurface) {snapshot=s}
        func mtkView(_ view:MTKView, drawableSizeWillChange size:CGSize) {view.needsDisplay=true}
        func draw(in view:MTKView) {
            guard let drawable=view.currentDrawable else {return}
            var e=snapshot.exposure
            e.density=Float(view.window?.backingScaleFactor ?? 2)
            do {
                try snapshot.renderer.render(e,to:drawable.texture,present:drawable)
                failed=false
            } catch {
                if !failed {
                    failed=true
                    let callback=snapshot.onFailure
                    DispatchQueue.main.async { callback(error.localizedDescription) }
                }
            }
        }
    }
    func makeCoordinator()->Driver {Driver(self)}
    func makeNSView(context: Context)->MTKView {
        let v=MTKView(frame:.zero,device:renderer.device)
        v.isPaused=true
        v.enableSetNeedsDisplay=true
        v.autoResizeDrawable=true
        v.colorPixelFormat = .bgra8Unorm
        v.delegate=context.coordinator
        return v
    }
    func updateNSView(_ v:MTKView,context:Context) {
        context.coordinator.snapshot=self
        v.needsDisplay=true
    }
}

/// Evaluate proximity before projection. A hand in front of the chest and
/// one behind it can appear to touch in a single view.
func palmBand(_ rig:Rig?,_ layout:Framing,paired:Bool)->V4 {
    guard let rig,rig.scale>0 else {return .zero}
    var points=[CameraPoint](),tips=[V2]()
    for i in 0...1 {
        let palm=rig.transforms[14+i]
        guard palm.active,paired ? rig.handAge[i]<0.20:rig.reach[i].w>0 else {return .zero}
        let p=(EndAtlas.wrist[i]+EndAtlas.hand[i][2][1])*0.5
        var center=palm.camera(p,rig.scale)
        points.append(center)
        let wrist=palm.camera(EndAtlas.wrist[i],rig.scale)
        let zoom=rig.reach[i].z
        center.x=wrist.x+zoom*(center.x-wrist.x)
        center.y=wrist.y+zoom*(center.y-wrist.y)
        tips.append(layout.offset+layout.k*rig.projected(center))
    }
    let span=simd_distance(points[0],points[1])/rig.scale
    guard (8...320).contains(span) else {return .zero}
    return V4(tips[0].x,tips[0].y,tips[1].x,tips[1].y)
}

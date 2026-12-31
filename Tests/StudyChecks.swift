import AppKit
import SwiftUI
import Metal
import simd

enum StudyChecks {
    /// Draw real indexed geometry into a readable target. A successful buffer
    /// submission alone would also pass for an empty or fully clipped mesh.
    private static func image(_ scene: StudyScene, _ target: StudyTarget, _ orbit: StudyOrbit,
                              pixels: Int, height: Int? = nil) throws -> (CGImage, Int) {
        let h = height ?? pixels
        let gpu = scene.queue.device
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,
                width:pixels,height:h,mipmapped:false)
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
        scene.draw(enc,target:target,pose:orbit,width:Float(pixels),height:Float(h))
        enc.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        if let error = command.error { throw error }
        var bytes = [UInt8](repeating:0,count:pixels*h*4)
        bytes.withUnsafeMutableBytes {
            texture.getBytes($0.baseAddress!,bytesPerRow:4*pixels,
                             from:MTLRegionMake2D(0,0,pixels,h),mipmapLevel:0)
        }
        var lit = 0
        for i in stride(from:0,to:bytes.count,by:4) {
            if Int(bytes[i+2]) > Int(bytes[i])+28 { lit += 1 }
        }
        let image = CGImage(width:pixels,height:h,bitsPerComponent:8,bitsPerPixel:32,
            bytesPerRow:pixels*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,
            bitmapInfo:[.byteOrder32Little,CGBitmapInfo(rawValue:CGImageAlphaInfo.premultipliedFirst.rawValue)],
            provider:CGDataProvider(data:Data(bytes) as CFData)!,decode:nil,shouldInterpolate:false,
            intent:.defaultIntent)!
        return (image,lit)
    }

    static func preview(_ scene: StudyScene, _ t: StudyTarget, _ pose: StudyOrbit, _ size: CGSize) -> CGImage {
        try! image(scene,t,pose,pixels:max(1,Int(size.width)),height:max(1,Int(size.height))).0
    }

    private static func checkJournal(_ path: StudyPath, _ out: URL) throws -> StudyJournal {
        let route = path.guided
        precondition(route.count == 56 && Set(route.map(\.id)).count == 56)
        precondition(Set(route.compactMap(\.stage)).count == 12)
        precondition(route.flatMap(\.cues).count == 168 && route.allSatisfy { $0.cues.allSatisfy { $0.count <= 145 } })
        precondition(path.pelvis.count == 38 && Set(path.pelvis.map(\.id)) == Set(path.atlas.filter { $0.region == "Pelvis" }.map(\.id)))
        precondition(path.pelvis.prefix(11).map(\.id) == route[12...22].map(\.id))
        precondition(route[19].initial.pitch == -Float.pi/2)
        precondition(route[54].key != route[54].id && route[55].key != route[55].id)
        let dir = out.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let file = dir.appendingPathComponent("Inhabit.json")
        let store = StudyStore(file:file)
        var log = try store.load()
        precondition(log == StudyJournal())
        let id = route[12].key
        log.bookmark = .init(id:id,cue:2)
        try store.save(log)
        log = try store.load()
        precondition(log.visits.isEmpty && path.resume(log.bookmark) == (12,2))
        precondition(path.resume(.init(id:"obsolete",cue:1)) == (0,0))
        precondition(path.resume(.init(id:id,cue:9)) == (0,0))
        let noon = Calendar.current.date(from:DateComponents(year:2026,month:3,day:7,hour:12))!
        let next = Calendar.current.date(byAdding:.day,value:1,to:noon)!
        var midnight = StudyJournal()
        let late = Calendar.current.date(bySettingHour:23,minute:59,second:0,of:noon)!
        midnight.record(.steady,at:id,time:late)
        midnight.record(.steady,at:id,time:late.addingTimeInterval(120))
        precondition(!midnight.stable(id))
        log.record(.steady,at:id,time:noon)
        log.record(.steady,at:id,time:noon.addingTimeInterval(100))
        precondition(!log.stable(id) && log.last(route[13].key) == nil)
        log.record(.steady,at:id,time:next)
        precondition(log.stable(id))
        log.record(.quiet,at:id,time:next)
        log.record(.steady,at:id,time:next)
        precondition(!log.stable(id))
        log.undo(at:id)
        try store.save(log)
        let read = try store.load()
        precondition(read == log && read.last(id)?.feeling == .quiet && !read.stable(id))
        log.undo(at:id)
        precondition(log.stable(id))
        log.record(.fleeting,at:route[13].key,time:next)
        log.record(.present,at:route[8].key,time:noon)
        log.record(.steady,at:route[55].key,time:next)
        log.record(.quiet,at:path.pelvis.last!.key,time:next)
        precondition(StudyFilter.revisit.rows(path:path,mode:.pelvis,journal:log).map(\.key) == [route[13].key,path.pelvis.last!.key])
        precondition(StudyFilter.stable.rows(path:path,mode:.guided,journal:log).map(\.key) == [id])
        precondition(StudyFilter.history.rows(path:path,mode:.guided,journal:log).count == 5)
        log.forget(id)
        precondition(log.last(id) == nil && log.visits.count == 4)
        try store.save(StudyJournal())
        precondition(!FileManager.default.fileExists(atPath:file.path))
        let broken = Data("bad journal".utf8)
        try broken.write(to:file)
        do { _ = try store.load(); preconditionFailure("Accepted corrupt journal") }
        catch is DecodingError {}
        let original = try Data(contentsOf:file)
        precondition(original == broken)
        print("PASS 56 guided stops, 38 pelvic targets, route resume, local history, stability, revisit, undo and deletion")
        for i in 0...11 {
            log.record(StudyJournal.Feeling.allCases[i%4],at:route[i].key,time:noon)
        }
        log.record(.steady,at:route[3].key,time:next)
        return log
    }

    private static func checkConsistency(_ scene: StudyScene) {
        var journal = StudyJournal()
        let targets = scene.targets
        let index = targets.firstIndex { $0.name == "Left femur" }!
        let right = targets.firstIndex { $0.name == "Right femur" }!
        let calendar = Calendar.current
        let start = calendar.date(from:DateComponents(year:2026,month:3,day:7,hour:12))!
        func day(_ n: Int) -> Date { calendar.date(byAdding:.day,value:n,to:start)! }
        var state = MapSettings()
        state.pose.zoom = 3
        state.pose.pan = SIMD2(0.1,0.5)
        let pose = state.pose
        state.peeling = true
        precondition(state.pick(index,from:scene.path) == nil && state.pose.hidden == [index])
        precondition(!state.peeling && state.pick(index,from:scene.path) == nil)
        state.pose.hidden.removeAll()
        precondition(state.pick(-1,from:scene.path) == nil && state.pick(targets.count,from:scene.path) == nil)
        let t = state.pick(index,from:scene.path)!
        precondition(t.key == targets[index].id && state.pose == pose)
        func score() -> PracticeConsistency { PracticeConsistency(journal.visits[t.key] ?? []) }
        precondition(score().band == .unmarked)
        journal.record(.steady,at:t.key,time:day(0))
        journal.record(.quiet,at:t.key,time:day(0).addingTimeInterval(2))
        precondition(score().band == .once && score().present == 0)
        journal.record(.fleeting,at:t.key,time:day(1))
        precondition(score().band == .seldom && score().days == 2)
        journal.record(.present,at:t.key,time:day(4))
        precondition(score().band == .mixed && score().present == 1)
        for i in 5...10 { journal.record(.steady,at:t.key,time:day(i)) }
        precondition(score().band == .often && score().days == 7 && score().present == 7)
        journal.undo(at:t.key)
        precondition(score().present == 6 && score().days == 7)
        let whole = scene.path.guided.last!
        journal.record(.steady,at:whole.key,time:day(10))
        let map = MapReports(targets:targets,journal:journal)
        precondition(map.colors[index] == PracticeConsistency.Band.often.rgb)
        precondition(map.marked == [.bones:1,.all:1] && map.scores[right].days == 0)
        precondition(!map.unmarked.contains(index) && map.unmarked.count == targets.count-1)
        state.select(.joints)
        precondition(state.lastPick == nil && state.pick(index,from:scene.path) == nil)
        journal.forget(t.key)
        precondition(MapReports(targets:targets,journal:journal).marked.isEmpty)
        print("PASS per-day consistency, seven-practice-day window, independent sides, Whole and reversible map picks")
    }

    @MainActor private static func mapImages(_ renderer: Renderer, _ scene: StudyScene,
                                               _ out: URL, _ store: StudyStore) throws {
        var log = StudyJournal()
        let day = Date(timeIntervalSinceReferenceDate:777600000)
        let sample = [["FJ1467","FJ1513","FJ1521","FJ3279","J17"],
                      ["FJ1433","FMA13359","FJ3231","FJ3232","J20"],
                      ["FJ1464M","FJ1418M","FJ1418","FJ3178","FJ3200","J19"],
                      ["FJ1433M","FJ1520","FMA13378","FMA13377","FJ3168","FJ3237","J16"]]
        for (n,group) in sample.enumerated() {
            for id in group {
                precondition(scene.targets.contains { $0.id == id })
                for i in 0..<(n == 0 ? 1:3) {
                    log.record([0,0,1,3][n] > i ? .present:.quiet,at:id,time:day.addingTimeInterval(Double(i)*86400))
                }
            }
        }
        let glute = scene.targets.firstIndex { $0.name == "Left gluteus maximus" }!
        for (w,h,name,layer) in [(1024,790,"muscles",MapLayer.muscles),(695,465,"small",.bones),
                                  (390,760,"phone",.joints),(320,568,"narrow",.bones),
                                  (812,340,"landscape",.muscles),(940,675,"focus",.muscles)] {
            var state = MapSettings()
            state.pose.layer = layer
            if name == "muscles" { state.lastPick = glute }
            var detail = name == "focus" ? scene.path.practice(for:scene.targets[glute]) : nil
            detail?.initial = StudyOrbit(yaw:.pi)
            let view = StudyView(renderer:renderer,preview:scene,store:store,journal:log,mode:.guided,index:5,
                                 map:detail == nil,settings:state,focus:detail)
                .frame(width:CGFloat(w),height:CGFloat(h)).environment(\.colorScheme,.dark)
            let image = ImageRenderer(content:view)
            image.scale = 2
            let bitmap = NSBitmapImageRep(cgImage:image.cgImage!)
            precondition(bitmap.pixelsWide == 2*w && bitmap.pixelsHigh == 2*h)
            try bitmap.representation(using:.png,properties:[:])!
                .write(to:out.appendingPathComponent("body-map-"+name+".png"))
        }
    }

    @MainActor private static func checkPractice(_ renderer: Renderer, _ scene: StudyScene, _ out: URL) throws {
        let dir = out.appendingPathComponent(UUID().uuidString,isDirectory:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let scratch = StudyStore(file:dir.appendingPathComponent("Preview.json"))
        let log = try checkJournal(scene.path,out)
        checkConsistency(scene)
        try mapImages(renderer,scene,out,scratch)
        for (w,h,name,i,mode) in [(900,625,"map",12,StudyMode.guided),(695,465,"small",19,.guided),
                                 (390,760,"phone",41,.guided),(895,580,"pelvis",22,.pelvis)] {
            let view = StudyView(renderer:renderer,preview:scene,store:scratch,journal:log,mode:mode,index:i)
                .frame(width:CGFloat(w),height:CGFloat(h)).environment(\.colorScheme,.dark)
            let bitmap = NSBitmapImageRep(cgImage:ImageRenderer(content:view).cgImage!)
            precondition(bitmap.pixelsWide == w && bitmap.pixelsHigh == h)
            try bitmap.representation(using:.png,properties:[:])!
                .write(to:out.appendingPathComponent("practice-"+name+".png"))
        }
    }

    @MainActor static func check(_ renderer: Renderer, resources: URL, out: URL) throws {
        let scene = try StudyScene(renderer,resources:resources)
        StructurePracticeChecks.check(scene.path)
        try MapRendererChecks.check(scene)
        try checkPractice(renderer,scene,out)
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

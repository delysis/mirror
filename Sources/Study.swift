import AVFoundation
import MetalKit
import SwiftUI

/// A target can refer to one surface or a set of articulating bones.
struct StudyTarget: Identifiable {
    let id, region, kind, name: String
    let ranges: [Range<Int>]
    let focus: SIMD4<Float>
    let cues: [String]
    var initial: StudyOrbit
    var stage: String? = nil
    // The last two cues use a hand and foot to point to the entire body.
    // Keep them distinct from reports about the thumb and toe themselves.
    var key: String { stage == "Whole" ? "whole-" + id : id }
    var title: String { stage == "Whole" ? "Whole body · " + name : name }
    static let tourCount = 24

    static func read(_ url: URL, indexCount: Int) throws -> [Self] {
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        let bad = MirrorError("Invalid study catalog.")
        guard lines.first == "id\tregion\tkind\tname\tranges\tx\ty\tz\tradius\tlocate\tinhabit\tintegrate\tview",
              lines.count > tourCount else { throw bad }
        var seen: Set<String> = []
        return try lines.dropFirst().map { row in
            let a = row.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard a.count == 13, a.allSatisfy({ !$0.isEmpty }), seen.insert(a[0]).inserted,
                  let angle = StudyOrbit.angles.first(where:{ $0.0 == a[12] }),
                  let x = Float(a[5]), let y = Float(a[6]), let z = Float(a[7]), let r = Float(a[8]),
                  [x,y,z,r].allSatisfy({ $0.isFinite }), r > 0 else { throw bad }
            let ranges: [Range<Int>] = try a[4].split(separator: ",", omittingEmptySubsequences: false).map { pair in
                let v = pair.split(separator: ":", omittingEmptySubsequences: false)
                guard v.count == 2, let start = Int(v[0]), let count = Int(v[1]),
                      start >= 0, start <= indexCount, count > 0, count <= indexCount - start,
                      start % 3 == 0, count % 3 == 0 else { throw bad }
                return start..<(start + count)
            }
            guard !ranges.isEmpty else { throw bad }
            return Self(id:a[0], region:a[1], kind:a[2], name:a[3], ranges:ranges,
                        focus:SIMD4(x,y,z,r), cues:Array(a[9...11]),
                        initial:StudyOrbit(yaw:angle.1,pitch:angle.2))
        }
    }
}

struct StudyOrbit {
    static let angles: [(String,Float,Float)] = [
        ("Front",0,0), ("Left",.pi/2,0), ("Back",.pi,0), ("Right",-.pi/2,0),
        ("Above",0,.pi/2), ("Below",0,-.pi/2)
    ]

    var yaw: Float = 0
    var pitch: Float = 0
    var zoom: Float = 1
    var isolated = false
    var overview = false
    var pan = CGSize.zero
    var orientation: ViewFacing { ViewFacing(yaw:yaw,pitch:pitch) }

    func moved(_ drag: CGSize, in size: CGSize, panning: Bool, zoom factor: Float = 1) -> Self {
        var result = self
        if panning {
            result.pan.width += drag.width / size.width
            result.pan.height += drag.height / size.height
        } else {
            result.yaw -= orientation.sign * 0.008 * Float(drag.width)
            result.pitch = min(.pi/2,max(-.pi/2,pitch + 0.008 * Float(drag.height)))
        }
        result.zoom = min(3.5,max(0.25,zoom*factor))
        return result
    }
}

enum StudyEntry: String, Identifiable {
    case practice, map
    var id: String { rawValue }
}

enum StudyMode: String, CaseIterable {
    case guided = "Realization++", tour = "Tour", pelvis = "Pelvis", library = "Atlas"
}

/// Resolve all references at load time, using exactly the geometry shown by
/// the atlas. The extended practice has its own order, words and viewpoints.
struct StudyPath {
    let guided, tour, pelvis, atlas: [StudyTarget]

    init(_ targets: [StudyTarget], route: URL) throws {
        atlas = targets
        tour = Array(targets.prefix(StudyTarget.tourCount))
        let lookup = Dictionary(uniqueKeysWithValues:targets.map { ($0.id,$0) })
        let lines = try String(contentsOf:route, encoding:.utf8).split(separator:"\n")
        let bad = MirrorError("Invalid practice route.")
        guard lines.first == "id\tstage\tlocate\tinhabit\tintegrate\tview", lines.count > 1 else { throw bad }
        var seen = Set<String>()
        let stops: [StudyTarget] = try lines.dropFirst().map { row in
            let fields = row.split(separator:"\t", omittingEmptySubsequences:false).map(String.init)
            guard fields.count == 6, fields.allSatisfy({ !$0.isEmpty }),
                  let t = lookup[fields[0]], seen.insert(t.id).inserted,
                  let angle = StudyOrbit.angles.first(where:{ $0.0 == fields[5] }) else { throw bad }
            return StudyTarget(id:t.id,region:t.region,kind:t.kind,name:t.name,ranges:t.ranges,
                               focus:t.focus,cues:Array(fields[2...4]),
                               initial:StudyOrbit(yaw:angle.1,pitch:angle.2),stage:fields[1])
        }
        guided = stops
        let hips = stops.filter { $0.stage == "Pelvis" }
        let featured = Set(hips.map(\.id))
        pelvis = hips + targets.filter { $0.region == "Pelvis" && !featured.contains($0.id) }
        guard !pelvis.isEmpty else { throw bad }
    }

    subscript(_ mode: StudyMode) -> [StudyTarget] {
        switch mode {
        case .guided: guided
        case .tour: tour
        case .pelvis: pelvis
        case .library: atlas
        }
    }

    func resume(_ bookmark: StudyJournal.Bookmark?) -> (Int, Int) {
        guard let bookmark, (0...2).contains(bookmark.cue),
              let index = guided.firstIndex(where:{ $0.id == bookmark.id }) else { return (0,0) }
        return (index,bookmark.cue)
    }
}

final class StudyScene {
    let path: StudyPath
    let map: MapRenderer
    let targets: [StudyTarget]
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    private let vertices, indices: MTLBuffer
    private let skeleton: [Range<Int>]

    init(_ renderer: Renderer, resources: URL) throws {
        let gpu = renderer.device
        let (v,i,s) = renderer.studyGeometry
        vertices = v
        indices = i
        skeleton = s
        targets = try StudyTarget.read(resources.appendingPathComponent("Focus.tsv"), indexCount:i.length/4)
        map = try MapRenderer(renderer,resources:resources,targets:targets)
        path = try StudyPath(targets,route:resources.appendingPathComponent("Inhabit.tsv"))
        let library = try gpu.makeLibrary(URL: resources.appendingPathComponent("Mirror.metallib"))
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name:"studyProject")
        descriptor.fragmentFunction = library.makeFunction(name:"studyLight")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        descriptor.depthAttachmentPixelFormat = .depth32Float
        pipeline = try gpu.makeRenderPipelineState(descriptor:descriptor)
        let test = MTLDepthStencilDescriptor()
        test.depthCompareFunction = .less
        test.isDepthWriteEnabled = true
        guard let commandQueue = gpu.makeCommandQueue(), let depthState = gpu.makeDepthStencilState(descriptor:test)
        else { throw MirrorError("Cannot open anatomy study.") }
        queue = commandQueue
        depth = depthState
    }

    func draw(_ encoder: MTLRenderCommandEncoder, target: StudyTarget, pose: StudyOrbit,
              width: Float, height: Float) {
        guard min(width,height) > 0 else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depth)
        encoder.setVertexBuffer(vertices, offset:0, index:0)
        let size = pose.overview ? min(height * 0.94, width * 1.88) : min(width,height) * 0.91 * pose.zoom
        let focus = pose.overview ? SIMD4<Float>(0,-90,775,900) : target.focus
        let angles = SIMD4<Float>(pose.yaw, pose.pitch, pose.orientation.sign*size/width, size/height)
        func paint(_ ranges: [Range<Int>], highlighted: Bool) {
            var params = (focus, angles, SIMD4<Float>(highlighted ? 1 : 0,
                target.kind == "Joint" && !pose.overview ? 1 : 0, pose.overview ? 1 : 0, max(3,2/pose.zoom)),
                SIMD2<Float>(2*Float(pose.pan.width),-2*Float(pose.pan.height)))
            let length = MemoryLayout.size(ofValue:params)
            encoder.setVertexBytes(&params, length:length, index:1)
            encoder.setFragmentBytes(&params, length:length, index:1)
            for r in ranges {
                encoder.drawIndexedPrimitives(type:.triangle, indexCount:r.count, indexType:.uint32,
                                              indexBuffer:indices, indexBufferOffset:4*r.lowerBound)
            }
        }
        if !pose.isolated || pose.overview { paint(skeleton, highlighted:false) }
        // In the locator, a ring marks joint centers. Highlighting the entire
        // femur for a knee would imply an imprecise location at this scale.
        if !pose.overview || target.kind != "Joint" { paint(target.ranges, highlighted:true) }
    }
}

#if MIRROR_LAYOUT_TEST
// ImageRenderer cannot host an MTKView. The layout test draws the same mesh
// offscreen, at the size proposed by SwiftUI.
struct StudySurface: View {
    let scene: StudyScene
    let target: StudyTarget
    let orbit: StudyOrbit
    var body: some View {
        GeometryReader { g in
            Image(decorative:StudyChecks.preview(scene,target,orbit,g.size),scale:1).resizable()
        }
    }
}
#else
#if os(macOS)
typealias StudyRepresentable = NSViewRepresentable
#else
typealias StudyRepresentable = UIViewRepresentable
#endif

struct StudySurface: StudyRepresentable {
    let scene: StudyScene
    let target: StudyTarget
    let orbit: StudyOrbit
    final class Driver: NSObject, MTKViewDelegate {
        var state: StudySurface
        init(_ state: StudySurface) { self.state = state }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            guard let pass = view.currentRenderPassDescriptor, let surface = view.currentDrawable,
                  let command = state.scene.queue.makeCommandBuffer(),
                  let encoder = command.makeRenderCommandEncoder(descriptor:pass) else { return }
            state.scene.draw(encoder, target:state.target, pose:state.orbit,
                             width:Float(surface.texture.width), height:Float(surface.texture.height))
            encoder.endEncoding()
            command.present(surface)
            command.commit()
        }
    }
    func makeCoordinator() -> Driver { Driver(self) }
    func create(_ context: Context) -> MTKView {
        let view = MTKView(frame:.zero, device:scene.queue.device)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .depth32Float
        view.clearColor = MTLClearColorMake(0.028,0.063,0.081,1)
        view.delegate = context.coordinator
        return view
    }
    #if os(macOS)
    func makeNSView(context:Context) -> MTKView { create(context) }
    func updateNSView(_ view:MTKView,context:Context) {
        context.coordinator.state = self
        view.needsDisplay = true
    }
    #else
    func makeUIView(context:Context) -> MTKView { create(context) }
    func updateUIView(_ view:MTKView,context:Context) {
        context.coordinator.state = self
        view.setNeedsDisplay()
    }
    #endif
}

#endif

let studyInk = Color(red:0.028,green:0.063,blue:0.081)
let studyCream = Color(red:0.968,green:0.946,blue:0.867)
let studyMint = Color(red:0.434,green:0.865,blue:0.797)
let studyGold = Color(red:1,green:0.79,blue:0.394)

/// The rim belongs to the viewport. It never intercepts a touch or a pick.
extension View {
    func viewFrame(_ facing: ViewFacing, miniature: Bool = false, trailing: Bool = false, top: CGFloat = 0) -> some View {
        overlay(alignment:trailing ? .topTrailing:.topLeading) {
            ZStack(alignment:trailing ? .topTrailing:.topLeading) {
                if facing.mirrored {
                    let rim = RoundedRectangle(cornerRadius:miniature ? 8:16,style:.continuous)
                    rim.strokeBorder(LinearGradient(colors:[studyMint,studyMint.opacity(0.42),
                        studyMint.opacity(0.28),studyMint.opacity(0.7)],
                        startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:miniature ? 1:1.5)
                        .padding(miniature ? 2:5)
                }
                if !miniature {
                    HStack(spacing:6) {
                        if facing.mirrored {
                            RoundedRectangle(cornerRadius:3).strokeBorder(lineWidth:1.3)
                                .frame(width:11,height:15)
                                .overlay {
                                    Path { p in
                                        p.move(to:CGPoint(x:3,y:8)); p.addLine(to:CGPoint(x:7,y:4))
                                        p.move(to:CGPoint(x:4,y:11)); p.addLine(to:CGPoint(x:8,y:7))
                                    }.stroke(style:StrokeStyle(lineWidth:1.1,lineCap:.round))
                                }
                        }
                        Text(facing.rawValue).font(.system(size:12,weight:.semibold))
                    }
                    .foregroundStyle(facing.mirrored ? studyMint:studyCream)
                    .padding(.horizontal,10).frame(height:26)
                    .background(studyInk.opacity(0.88),in:Capsule())
                    .overlay { Capsule().strokeBorder((facing.mirrored ? studyMint:studyCream).opacity(0.24)) }
                    .padding(13).padding(.top,top)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
        .accessibilityValue(facing.rawValue)
    }
}

struct GlassHeader: View {
    var body: some View {
        LinearGradient(colors:[studyInk.opacity(0.74),studyInk.opacity(0.46),studyInk.opacity(0.18)],
                       startPoint:.top,endPoint:.bottom)
            .allowsHitTesting(false)
    }
}

struct DragMode: View {
    @Binding var panning: Bool
    var compact = false
    private func choice(_ pan: Bool) -> some View {
        let active = pan == panning
        let label = pan ? "Pan":"Spin"
        return Button { panning = pan } label: {
            HStack(spacing:4) {
                if !compact { Image(systemName:pan ? "arrow.up.and.down.and.arrow.left.and.right":"rotate.3d") }
                Text(label)
            }
            .font(.system(size:12,weight:.semibold))
            .foregroundStyle(active ? studyMint:studyCream.opacity(0.85))
            .frame(minWidth:compact ? 40:60,minHeight:compact ? 34:28)
            .background(active ? studyMint.opacity(0.16):.clear,in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected:[])
        .help(pan ? "Drag to move the view" : "Drag to rotate the body")
        #if MIRROR_MAP_TEST
        .background(MapControlProbe(label))
        #endif
    }
    var body: some View {
        HStack(spacing:2) { choice(false); choice(true) }.fixedSize()
            .padding(2).background(studyInk,in:RoundedRectangle(cornerRadius:9))
            .overlay { RoundedRectangle(cornerRadius:9).strokeBorder(studyMint.opacity(0.2)) }
    }
}

struct StudyButton: View {
    let symbol, title: String
    let selected: Bool
    let action: () -> Void
    init(_ symbol: String, _ title: String, selected: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol; self.title = title; self.selected = selected; self.action = action
    }
    var body: some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:16,weight:.medium))
                .foregroundStyle(selected ? studyGold : studyMint)
                .frame(minWidth:30,idealWidth:44,maxWidth:44).frame(height:44).contentShape(Rectangle())
                .background(selected ? studyGold.opacity(0.11) : .clear, in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
        #if MIRROR_MAP_TEST
        .background(MapControlProbe(title))
        #endif
    }
}

private struct StudyLibrary: View {
    let targets: [StudyTarget]
    let selected: String
    let journal: StudyJournal
    let select: (Int,Bool) -> Void
    @State private var search = ""
    @State private var region = ""
    @State private var kind = ""
    private var results: [Int] {
        let words = search.lowercased().split(separator:" ")
        return targets.indices.filter { i in
            let t = targets[i]
            guard (region.isEmpty || t.region == region) && (kind.isEmpty || t.kind == kind) else { return false }
            let key = "\(t.name) \(t.region) \(t.kind) \(t.id)".lowercased()
            return words.allSatisfy { key.contains($0) }
        }.sorted { targets[$0].name.localizedStandardCompare(targets[$1].name) == .orderedAscending }
    }
    var body: some View {
        VStack(spacing:10) {
            HStack {
                Image(systemName:"magnifyingglass")
                TextField("Search",text:$search).textFieldStyle(.plain)
                if !search.isEmpty {
                    StudyButton("xmark.circle.fill","Clear") { search = "" }
                }
            }.frame(height:44)
            HStack {
                Picker("Region",selection:$region) {
                    Text("Region").tag("")
                    ForEach(Set(targets.map(\.region)).sorted(),id:\.self) { Text($0).tag($0) }
                }
                Picker("Kind",selection:$kind) {
                    Text("Kind").tag("")
                    ForEach(Set(targets.map(\.kind)).sorted(),id:\.self) { Text($0).tag($0) }
                }
            }.labelsHidden().pickerStyle(.menu)
            Divider()
            let rows = results
            ScrollView {
                LazyVStack(alignment:.leading,spacing:1) {
                    ForEach(rows,id:\.self) { i in
                        let t = targets[i]
                        Button { select(i,false) } label: {
                            HStack {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(t.name).foregroundStyle(studyCream)
                                    Text("\(t.region)  ·  \(t.kind)").font(.caption).foregroundStyle(studyMint)
                                }
                                Spacer()
                                if journal.last(t.key) != nil { StudyMark(journal:journal,id:t.key) }
                                if selected == t.id { Image(systemName:"checkmark").foregroundStyle(studyGold) }
                            }.padding(.vertical,7).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Button { select(0,true) } label: { Label("Tour",systemImage:"point.topleft.down.to.point.bottomright.curvepath") }
                Spacer()
                Text("\(rows.count)").monospacedDigit().foregroundStyle(studyMint)
            }
        }.padding().background(studyInk).tint(studyMint).preferredColorScheme(.dark)
    }
}

/// The guide is entirely independent of capture, segmentation, and live pose.
struct StudyView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let renderer: Renderer
    var startInPelvis = false
    var startOnMap = false
    @State private var scene: StudyScene?
    @State private var failure: String?
    @State private var targetIndex = 0
    @State private var routeStep = 0
    @State private var focusStep = 0
    @State private var focus: StudyTarget?
    @State private var mapping = false
    @State private var settings = MapSettings()
    private var step: Int {
        get { focus == nil ? routeStep : focusStep }
        nonmutating set {
            if focus == nil { routeStep = newValue } else { focusStep = newValue }
        }
    }
    @State private var mode = StudyMode.guided
    @State private var library = false
    @State private var history = false
    @State private var choosing = false
    @State private var showInventory: Bool?
    @State private var journal = StudyJournal()
    @State private var store: StudyStore?
    @State private var unavailable = false
    @State private var playing = false
    @State private var voice = false
    @State private var reader = AVSpeechSynthesizer()
    @State private var orbit = StudyOrbit()
    @State private var panning = false
    @GestureState private var drag = CGSize.zero
    @GestureState private var magnify: CGFloat = 1
    private let stages = ["Locate","Inhabit","Integrate"]
    private let angles = StudyOrbit.angles

    private var position: String {
        if mapping { return "map" }
        if let focus { return "spot-\(focus.id)-\(focusStep)" }
        return "\(mode.rawValue)-\(targetIndex)-\(routeStep)"
    }

    private func openMap() {
        pause()
        if focus == nil, let scene {
            let site = scene.path[mode][targetIndex]
            if let i = scene.targets.firstIndex(where:{ $0.key == site.key }) {
                settings.locate(i,in:scene.targets)
            }
        }
        mapping = true
    }

    private func study(_ target: StudyTarget) {
        pause()
        library = false
        focus = target
        focusStep = 0
        orbit = target.initial
        mapping = false
    }

    private func resumeRoute(_ scene: StudyScene) {
        pause()
        mapping = false
        focus = nil
        orbit = scene.path[mode][targetIndex].initial
    }

    private func pause() {
        playing = false
        reader.stopSpeaking(at:.immediate)
    }

    private func go(_ to: StudyMode, _ index: Int, _ cue: Int = 0) {
        guard let scene, scene.path[to].indices.contains(index) else { return }
        pause()
        library = false
        mode = to
        targetIndex = index
        step = cue
        orbit = scene.path[to][index].initial
    }

    private func advance(_ delta: Int) {
        guard let stops = scene?.path[mode] else { return }
        if focus != nil {
            let next = focusStep + delta
            guard (0...2).contains(next) else { pause(); return }
            focusStep = next
            return
        }
        let next = targetIndex * 3 + step + delta
        guard (0..<(stops.count * 3)).contains(next) else { pause(); return }
        if targetIndex != next/3 { orbit = stops[next/3].initial }
        targetIndex = next/3
        step = next%3
    }

    private func speak() {
        reader.stopSpeaking(at:.immediate)
        guard voice, !mapping, !library, !choosing, !history, let target = focus ?? scene?.path[mode][targetIndex] else { return }
        let prefix = step == 0 ? target.name + ". " : ""
        let line = AVSpeechUtterance(string:prefix+target.cues[step])
        line.voice = AVSpeechSynthesisVoice(language:"en-US")
        line.rate = 0.44
        reader.speak(line)
    }

    private func update(_ edit: (inout StudyJournal) -> Void) {
        var updated = journal
        edit(&updated)
        guard updated != journal else { return }
        do {
            guard let store else { throw MirrorError("History unavailable.") }
            try store.save(updated)
            journal = updated
        } catch {
            pause()
            store = nil
            unavailable = true
        }
    }

    private func load() {
        guard scene == nil else { return }
        do {
            guard let dir = Bundle.main.resourceURL else { throw MirrorError("Study resources unavailable.") }
            let loaded = try StudyScene(renderer,resources:dir)
            do {
                let local = try StudyStore.local()
                journal = try local.load()
                store = local
            } catch {
                // Never replace unreadable data with an empty journal.
                unavailable = true
            }
            let (index,cue) = loaded.path.resume(journal.bookmark)
            if startInPelvis { mode = .pelvis }
            else { targetIndex = index; step = cue }
            orbit = loaded.path[mode][targetIndex].initial
            if startOnMap {
                let latest = loaded.targets.indices.compactMap { i -> (Int,Date)? in
                    guard let report = journal.last(loaded.targets[i].key) else { return nil }
                    return (i,report.time)
                }.max { $0.1 < $1.1 }
                if let latest { settings.locate(latest.0,in:loaded.targets) }
                mapping = true
            }
            scene = loaded
        } catch { failure = error.localizedDescription }
    }

    var body: some View {
        Group {
            if let scene {
                if mapping {
                    BodyMap(scene:scene,reports:MapReports(targets:scene.targets,journal:journal),
                            settings:$settings,practice:study,search:{ library = true },
                            resume:{ resumeRoute(scene) },close:{ dismiss() })
                        .popover(isPresented:$library) {
                            catalog(scene,selected:focus?.id ?? scene.path[mode][targetIndex].id,fromMap:true)
                        }
                } else {
                    content(scene,focus ?? scene.path[mode][targetIndex])
                }
            } else if let failure {
                VStack {
                    Text(failure)
                    StudyButton("xmark","Close") { dismiss() }
                }
            } else { ProgressView() }
        }
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(studyInk.ignoresSafeArea()).foregroundStyle(studyCream)
        .preferredColorScheme(.dark).tint(studyMint)
        .onAppear { load() }
        .onDisappear { pause() }
        .onChange(of:phase) { _,state in if state != .active { pause() } }
        .onChange(of:"\(mode.rawValue)-\(targetIndex)-\(routeStep)") { _,_ in
            if mode == .guided, let site = scene?.path.guided[targetIndex], store != nil {
                update { $0.bookmark = .init(id:site.id,cue:routeStep) }
            }
        }
        .onChange(of:position) { _,_ in speak() }
        .onChange(of:voice) { _,_ in speak() }
        .alert("History unavailable",isPresented:$unavailable) {
            Button("OK") {}
        } message: { Text("Your previous entries are unchanged. You can continue without recording.") }
        .task(id:playing ? position : "") {
            guard playing else { return }
            do {
                try await Task.sleep(for:.seconds(step == 0 ? 12 : 18))
                while reader.isSpeaking { try await Task.sleep(for:.milliseconds(250)) }
                try Task.checkCancellation()
                advance(1)
            } catch { return }
        }
        #if os(macOS)
        .onExitCommand {
            if focus != nil && !mapping { openMap() } else { dismiss() }
        }
        #endif
    }

    private func catalog(_ scene: StudyScene, selected: String, fromMap: Bool) -> some View {
        StudyLibrary(targets:scene.targets,selected:selected,journal:journal) { i,tour in
            if fromMap && !tour {
                let target = scene.targets[i]
                settings.locate(i,in:scene.targets)
                study(scene.path.practice(for:target))
            } else {
                mapping = false
                focus = nil
                showInventory = nil
                go(tour ? .tour : .library,i)
            }
        }
        #if os(macOS)
            .frame(width:348,height:410)
        #else
            .frame(idealWidth:340,idealHeight:515)
            .presentationDetents([.medium,.large])
        #endif
    }

    private func header(_ scene: StudyScene, _ t: StudyTarget, wide: Bool, mapped: Bool, narrow: Bool) -> some View {
        HStack(spacing:0) {
            if focus != nil {
                StudyButton("chevron.backward","Return to body map",action:openMap)
                    .keyboardShortcut("m",modifiers:[])
                Text("Realization++").font(.subheadline.weight(.medium)).lineLimit(1)
                    .minimumScaleFactor(0.64).foregroundStyle(studyGold)
                Spacer(minLength:1)
                StudyButton("book.closed","Resume practice") { resumeRoute(scene) }
            } else {
                StudyButton("magnifyingglass","Anatomy library") {
                    pause()
                    library = true
                }.popover(isPresented:$library) { catalog(scene,selected:t.id,fromMap:false) }
                Button {
                    pause()
                    choosing = true
                } label: {
                    HStack(spacing:5) {
                        Text(mode.rawValue).lineLimit(1).minimumScaleFactor(0.68)
                        Image(systemName:"chevron.down").font(.caption2)
                    }.font(.subheadline.weight(.medium)).frame(minHeight:38)
                        .padding(.horizontal,narrow ? 0:6).foregroundStyle(studyGold)
                }.buttonStyle(.plain).accessibilityLabel("Practice, \(mode.rawValue)")
                .popover(isPresented:$choosing) {
                    VStack(alignment:.leading,spacing:2) {
                        ForEach(StudyMode.allCases,id:\.self) { choice in
                            Button {
                                choosing = false
                                if !wide { showInventory = false }
                                let (i,cue) = scene.path.resume(journal.bookmark)
                                if choice == .guided { go(.guided,i,cue) }
                                else { go(choice,0) }
                            } label: {
                                HStack {
                                    Text(choice.rawValue)
                                    Spacer()
                                    if mode == choice { Image(systemName:"checkmark").foregroundStyle(studyMint) }
                                }.frame(height:40).contentShape(Rectangle())
                            }
                        }
                        Divider()
                        Button {
                            choosing = false
                            go(mode,0)
                            if !wide { showInventory = false }
                        } label: {
                            Label("Restart",systemImage:"arrow.counterclockwise").frame(height:40)
                        }
                    }.buttonStyle(.plain).frame(width:176).padding(.horizontal,18).padding(.vertical,8)
                        .foregroundStyle(studyCream).background(studyInk).preferredColorScheme(.dark)
                        .presentationCompactAdaptation(.popover)
                }
                if !narrow {
                    Text("\(targetIndex+1) / \(scene.path[mode].count)").font(.caption.monospacedDigit())
                        .foregroundStyle(studyCream.opacity(0.78)).padding(.leading,9)
                }
                Spacer(minLength:1)
                StudyButton("map","Body map",action:openMap).keyboardShortcut("m",modifiers:[])
                StudyButton("list.bullet","Practice inventory",selected:mapped) {
                    if !mapped { pause() }
                    showInventory = !mapped
                }
            }
            StudyButton("square.3.layers.3d","Isolate structure",selected:orbit.isolated) { orbit.isolated.toggle() }
            StudyButton(voice ? "speaker.wave.2.fill":"speaker.slash","Narration",selected:voice) { voice.toggle() }
            StudyButton("xmark","Close") { dismiss() }
        }.padding(.horizontal,narrow ? 2 : 12)
    }

    private func content(_ scene: StudyScene, _ t: StudyTarget) -> some View {
        GeometryReader { proxy in
            let wide = proxy.size.width >= 840 && proxy.size.height >= 500
            let mapped = focus == nil && (showInventory ?? wide)
            let narrow = proxy.size.width < 600
            let compact = proxy.size.height < 570 || proxy.size.width - (mapped && wide ? 265 : 0) < 620
            VStack(spacing:0) {
                header(scene,t,wide:wide,mapped:mapped,narrow:narrow)
                Divider()
                HStack(spacing:0) {
                    if mapped {
                        StudyInventory(scene:scene, mode:mode, selected:t, journal:journal) { choice,index in
                            if !wide { showInventory = false }
                            go(choice,index)
                        }.frame(width:wide ? 265 : nil)
                        if wide { Divider() }
                    }
                    if !mapped || wide {
                        if proxy.size.height < 435 {
                            stage(scene,t,compact:true)
                            prompt(t,compact:true).frame(width:proxy.size.width * 0.48)
                        } else {
                            VStack(spacing:0) {
                                stage(scene,t,compact:compact)
                                Divider()
                                prompt(t,compact:compact)
                            }
                        }
                    }
                }
            }
        }
    }

    private func stage(_ scene: StudyScene,_ t: StudyTarget,compact: Bool) -> some View {
        VStack(spacing:0) {
            Text("\(t.stage ?? t.region)   /   \(t.kind)".uppercased()).font(.caption.monospaced()).tracking(2)
                .foregroundStyle(studyMint).padding(.top,compact ? 6:16)
            Text(t.name).font(.system(size:compact ? 20:29,weight:.medium,design:.serif))
                .multilineTextAlignment(.center).lineLimit(compact ? 3 : 2).minimumScaleFactor(0.7)
                .padding(.horizontal,10).padding(.vertical,3)
            GeometryReader { g in
                let locator = min(g.size.height*0.72, g.size.width * (compact ? 0.35 : 0.37))
                let side = max(0,locator*0.25)
                let phaseZoom: Float = [0.76,1.0,0.46][step]
                let canvas = CGSize(width:max(1,g.size.width-side*2),height:max(1,g.size.height))
                let live = orbit.moved(drag,in:canvas,panning:panning,zoom:phaseZoom*Float(magnify))
                let rear = live.orientation == .back
                let overview = StudyOrbit(yaw:rear ? .pi : 0,overview:true)
                ZStack(alignment:.leading) {
                    StudySurface(scene:scene,target:t,orbit:live)
                        .frame(width:max(1,g.size.width-side*2),height:max(1,g.size.height))
                        .viewFrame(live.orientation)
                        .padding(.leading,side*2)
                        .accessibilityLabel("\(t.name), magnified")
                    StudySurface(scene:scene,target:t,orbit:overview)
                        .frame(width:side*2,height:locator)
                        .overlay {
                            Circle().stroke(studyGold,lineWidth:1.8).frame(width:14,height:14)
                                .offset(x:-CGFloat(t.focus.x)*locator*0.47/900,
                                        y:CGFloat(775-t.focus.z)*locator*0.47/900)
                        }.viewFrame(overview.orientation, miniature:true)
                        .accessibilityLabel(rear ? "Location on the body, back view" : "Location on the body, mirrored front view")
                    if t.kind == "Joint" {
                        Image(systemName:"scope").font(.system(size:26,weight:.light)).foregroundStyle(studyMint)
                            .position(x:g.size.width/2+side+live.pan.width*canvas.width,
                                      y:g.size.height/2+live.pan.height*canvas.height).accessibilityHidden(true)
                    }
                }.frame(width:g.size.width,height:g.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { v,d,_ in d = v.translation }.onEnded { v in
                    orbit = orbit.moved(v.translation,in:canvas,panning:panning)
                })
                .simultaneousGesture(MagnifyGesture().updating($magnify) { v,z,_ in z = v.magnification }
                    .onEnded { v in orbit.zoom = max(0.35,min(3.5,orbit.zoom*Float(v.magnification))) })
                .onTapGesture(count:2) { orbit = t.initial }
            }
            HStack(spacing:0) {
                DragMode(panning:$panning,compact:compact)
                StudyButton("minus.magnifyingglass","Zoom out") { orbit.zoom = max(0.35,orbit.zoom/1.3) }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:0) {
                        ForEach(angles.indices,id:\.self) { i in
                            let active = abs((orbit.yaw-angles[i].1).remainder(dividingBy:2 * .pi))<0.01 && abs(orbit.pitch-angles[i].2)<0.01
                            Button(angles[i].0) { switchAngle(i) }
                                .buttonStyle(.plain).font(.subheadline.weight(.medium))
                                .padding(.horizontal,compact ? 6:12).frame(height:38)
                                .foregroundStyle(active ? studyMint:studyCream)
                                .background(active ? studyMint.opacity(0.14):.clear,in:Capsule())
                        }
                    }.fixedSize()
                    Menu {
                        ForEach(angles.indices,id:\.self) { i in
                            Button(angles[i].0) { switchAngle(i) }
                        }
                    } label: {
                        Label(angles.first { abs((orbit.yaw-$0.1).remainder(dividingBy:2 * .pi))<0.01 && abs(orbit.pitch-$0.2)<0.01 }?.0 ?? "Orbit",
                              systemImage:"rotate.3d").frame(minHeight:40)
                    }.fixedSize()
                }
                StudyButton("plus.magnifyingglass","Zoom in") { orbit.zoom = min(3.5,orbit.zoom*1.3) }
            }.padding(.bottom,compact ? 2:9)
        }
    }

    private func switchAngle(_ index: Int) {
        orbit.yaw = angles[index].1
        orbit.pitch = angles[index].2
        orbit.pan = .zero
        orbit.zoom = 1
    }
    private func prompt(_ t: StudyTarget,compact: Bool) -> some View {
        let atEnd = step == 2 && (focus != nil || targetIndex+1 == scene?.path[mode].count)
        return VStack(spacing:compact ? 1 : 5) {
            HStack(spacing:14) {
                ForEach(stages.indices,id:\.self) { i in
                    Button(stages[i]) { step = i }.buttonStyle(.plain)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(i==step ? studyGold:studyCream.opacity(0.68))
                        .padding(.vertical,6)
                        .overlay(alignment:.bottom) {
                            Rectangle().fill(i==step ? studyGold:.clear).frame(height:2)
                        }
                }
            }
            Text(t.cues[step])
                .font(.system(size:compact ? 18:22,design:.serif)).lineSpacing(3)
                .minimumScaleFactor(0.75).multilineTextAlignment(.center)
                .frame(maxWidth:710,minHeight:compact ? 68:76)
                .padding(.horizontal,compact ? 13:24)
            StudyCheckIn(target:t,journal:journal,compact:compact,writable:store != nil,record:{ feeling in
                pause()
                update { $0.record(feeling,at:t.key) }
            },history:{
                pause()
                history = true
            })
            .popover(isPresented:$history) {
                StudyHistory(target:t,journal:journal,writable:store != nil,undo:{ update { $0.undo(at:t.key) } },
                             forget:{ update { $0.forget(t.key) } },erase:{ update { $0 = StudyJournal() } })
                #if os(macOS)
                    .frame(width:365,height:414)
                #else
                    .frame(idealWidth:360,idealHeight:520)
                    .presentationDetents([.medium,.large])
                #endif
            }
            HStack(spacing:26) {
                StudyButton("backward.end.fill","Previous cue") { advance(-1) }
                    .keyboardShortcut(.leftArrow,modifiers:[]).disabled((focus != nil || targetIndex == 0) && step == 0)
                StudyButton(playing ? "pause.fill":atEnd ? "arrow.counterclockwise":"play.fill",
                            playing ? "Pause":"Play",selected:true) {
                    if atEnd && !playing {
                        if focus != nil { focusStep = 0 } else { go(mode,0) }
                    }
                    playing.toggle()
                    if playing { speak() } else { reader.stopSpeaking(at:.immediate) }
                }.keyboardShortcut(.space,modifiers:[])
                StudyButton("forward.end.fill","Next cue") { advance(1) }
                    .keyboardShortcut(.rightArrow,modifiers:[]).disabled(atEnd)
            }
        }.padding(.vertical,compact ? 2:8).frame(maxWidth:.infinity)
            .background(studyCream.opacity(0.035))
    }
}

#if MIRROR_LAYOUT_TEST || MIRROR_MAP_TEST
extension StudyView {
    init(renderer:Renderer,preview:StudyScene,store:StudyStore,journal:StudyJournal,mode:StudyMode,index:Int,
         map:Bool = false, settings:MapSettings = MapSettings(), focus:StudyTarget? = nil) {
        self.renderer = renderer
        _scene = State(initialValue:preview)
        _mode = State(initialValue:mode)
        _targetIndex = State(initialValue:index)
        _journal = State(initialValue:journal)
        _store = State(initialValue:store)
        _mapping = State(initialValue:map)
        _settings = State(initialValue:settings)
        _focus = State(initialValue:focus)
        _orbit = State(initialValue:focus?.initial ?? preview.path[mode][index].initial)
    }
}
#endif

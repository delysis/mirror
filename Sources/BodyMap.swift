import SwiftUI
import MetalKit

enum MapLayer: String, CaseIterable {
    case bones = "Bones", muscles = "Muscles", joints = "Joints"
    case organs = "Organs", tissues = "Tissues", all = "All"

    func contains(_ t: StudyTarget) -> Bool {
        switch self {
        case .all: t.kind != "Joint"
        case .bones: t.kind == "Bone"
        case .muscles: t.kind == "Muscle"
        case .joints: t.kind == "Joint"
        case .organs: t.kind == "Organ"
        case .tissues: t.kind == "Tissue"
        }
    }
}

struct MapPose: Equatable {
    var yaw: Float = 0
    var pitch: Float = 0
    var zoom: Float = 1
    var pan = SIMD2<Float>.zero
    var layer = MapLayer.bones
    var hidden: [Int] = []

    var orientation: ViewFacing { ViewFacing(yaw:yaw,pitch:pitch) }

    func facing(back: Bool) -> Self {
        var pose = self
        if back { pose.yaw += .pi }
        return pose
    }

    mutating func magnify(_ factor: Float, around offset: SIMD2<Float> = .zero) {
        let next = min(28,max(0.8,zoom * factor))
        pan = offset + (pan - offset) * (next / zoom)
        zoom = next
    }

    mutating func move(_ delta: CGSize, in size: CGSize, panning: Bool, back: Bool) {
        let shift = SIMD2<Float>(Float(delta.width),Float(delta.height))
        if panning {
            pan += shift / Float(max(1,min(size.width,size.height)))
        } else {
            yaw = (yaw - facing(back:back).orientation.sign * 0.008 * shift.x).truncatingRemainder(dividingBy:2 * .pi)
            pitch = min(.pi/2,max(-.pi/2,pitch + 0.008 * shift.y))
        }
    }
}

/// Built on entering the map. Changing the angle, hovering and drawing
/// don't reread the journal or recompute daily summaries.
struct MapReports {
    let scores: [PracticeConsistency]
    let colors: [SIMD3<Float>]
    let marked: [MapLayer:Int]
    let unmarked: [Int]

    init(targets: [StudyTarget], journal: StudyJournal) {
        let values = targets.map { PracticeConsistency(journal.visits[$0.key] ?? []) }
        scores = values
        colors = values.map { $0.band.rgb }
        unmarked = values.indices.filter { values[$0].days == 0 }
        var totals: [MapLayer:Int] = [:]
        for i in targets.indices where values[i].days > 0 {
            for layer in MapLayer.allCases where layer.contains(targets[i]) {
                totals[layer,default:0] += 1
            }
        }
        marked = totals
    }
}

extension PracticeConsistency.Band {
    var tint: Color { Color(red:Double(rgb.x),green:Double(rgb.y),blue:Double(rgb.z)) }
}

/// Keep the ID attachment paired with the exact viewport that produced it.
/// Never block continuous hover, and never test a tap against stale geometry.
final class MapFrame {
    var ids: MTLTexture?
    var command: MTLCommandBuffer?
    var pose: MapPose?
    var size = CGSize.zero

    func pick(_ point: CGPoint, pose expected: MapPose, size bounds: CGSize, wait: Bool) -> Int? {
        // SwiftUI and MTKView round logical sizes independently, especially
        // on 3x displays. Reject resizes larger than one drawable pixel.
        guard pose == expected, let ids, let command,
              abs(size.width-bounds.width) <= size.width / CGFloat(ids.width),
              abs(size.height-bounds.height) <= size.height / CGFloat(ids.height) else { return nil }
        if wait && command.status != .completed { command.waitUntilCompleted() }
        guard command.status == .completed else { return nil }
        return MapRenderer.pick(ids,at:point,in:bounds)
    }
}

#if MIRROR_LAYOUT_TEST
struct MapSurface: View {
    let scene: StudyScene
    let pose: MapPose
    let colors: [SIMD3<Float>]
    let highlight: Int?
    let frame: MapFrame
    var body: some View {
        GeometryReader { g in
            let pixels = CGSize(width:g.size.width*2,height:g.size.height*2)
            Image(decorative:MapRendererChecks.preview(scene,pose,colors,pixels),scale:2).resizable()
        }
    }
}
#else
struct MapSurface: StudyRepresentable {
    let scene: StudyScene
    let pose: MapPose
    let colors: [SIMD3<Float>]
    let highlight: Int?
    let frame: MapFrame

    final class Driver: NSObject, MTKViewDelegate {
        var state: MapSurface
        init(_ state: MapSurface) { self.state = state }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            state.frame.pose = nil
        }
        func draw(in view: MTKView) {
            let frame = state.frame
            frame.pose = nil
            guard let pass = view.currentRenderPassDescriptor, let surface = view.currentDrawable,
                  let command = state.scene.queue.makeCommandBuffer(),
                  let ids = state.scene.map.draw(command,pass:pass,pose:state.pose,
                                                  colors:state.colors,highlight:state.highlight) else { return }
            command.present(surface)
            command.commit()
            frame.size = view.bounds.size
            frame.command = command
            frame.ids = ids
            frame.pose = state.pose
        }
    }
    func makeCoordinator() -> Driver { Driver(self) }
    func create(_ context: Context) -> MTKView {
        let view = MTKView(frame:.zero,device:scene.queue.device)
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

/// Shared by the front and reverse views. Leaving to study a structure
/// preserves the camera and any peeled layers until the sheet closes.
struct MapSettings {
    var pose = MapPose()
    var split: Bool?
    var panning = false
    var peeling = false
    var recorded = false
    var lastPick: Int?

    mutating func select(_ layer: MapLayer) {
        pose.layer = layer
        pose.hidden = []
        lastPick = nil
        peeling = false
        recorded = false
    }

    mutating func locate(_ index: Int, in targets: [StudyTarget]) {
        reset()
        select(MapLayer.allCases.first { $0.contains(targets[index]) } ?? .all)
        lastPick = index
    }

    mutating func reset() {
        pose = MapPose(layer:pose.layer)
        recorded = false
        peeling = false
        panning = false
        lastPick = nil
    }

    mutating func pick(_ index: Int, from path: StudyPath) -> StudyTarget? {
        guard path.atlas.indices.contains(index), pose.layer.contains(path.atlas[index]),
              !pose.hidden.contains(index) else { return nil }
        if peeling {
            pose.hidden.append(index)
            lastPick = nil
            peeling = false
            return nil
        }
        lastPick = index
        return path.practice(for:path.atlas[index])
    }
}

private struct MapPane: View {
    let scene: StudyScene
    let pose: MapPose
    let colors: [SIMD3<Float>]
    let back: Bool
    @Binding var hover: Int?
    let choose: (Int) -> Void
    @State private var hit = MapFrame()

    var body: some View {
        GeometryReader { g in
            MapSurface(scene:scene,pose:pose,colors:colors,highlight:hover,frame:hit)
                .frame(width:g.size.width,height:g.size.height)
                .viewFrame(pose.orientation)
                .contentShape(Rectangle())
                .onTapGesture { point in
                    if let index = hit.pick(point,pose:pose,size:g.size,wait:true) {
                        choose(index)
                    }
                }
                #if os(macOS)
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        if hit.command?.status == .completed {
                            hover = hit.pick(location,pose:pose,size:g.size,wait:false)
                        }
                    case .ended: hover = nil
                    }
                }
                #endif
                .accessibilityLabel(back ? "Opposite anatomy view" : "Anatomy view")
                .accessibilityHint("Drag to turn. Select a surface for its prompts, or use the anatomy library to search by name.")
        }
    }
}

struct BodyMap: View {
    let scene: StudyScene
    let reports: MapReports
    @Binding var settings: MapSettings
    let practice: (StudyTarget) -> Void
    let search, resume, close: () -> Void
    @State private var hover: Int?
    @GestureState private var drag = CGSize.zero
    @GestureState private var draggingBack = false
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var anchor = UnitPoint.center

    private func offset(_ point: UnitPoint, _ size: CGSize) -> SIMD2<Float> {
        let origin = SIMD2<Float>(Float((point.x-0.5)*size.width),Float((point.y-0.5)*size.height))
        return origin / Float(max(1,min(size.width,size.height)))
    }

    private var layerCount: Int { reports.marked[settings.pose.layer] ?? 0 }
    private var filtering: Bool { settings.recorded && layerCount > 0 }
    private func pane(back: Bool) -> some View {
        GeometryReader { g in
            let size = g.size
            let pose = livePose(back:back,size:size)
            MapPane(scene:scene,pose:pose,colors:reports.colors,back:back,hover:$hover) { index in
                hover = nil
                if var target = settings.pick(index,from:scene.path) {
                    // Keep the angle of the surface that was actually picked.
                    // Only the local visit changes, never the guided route.
                    target.initial = StudyOrbit(yaw:pose.yaw,pitch:pose.pitch)
                    practice(target)
                }
            }
            .simultaneousGesture(DragGesture(minimumDistance:6)
                .updating($drag) { v,d,_ in d = v.translation }
                .updating($draggingBack) { _,value,_ in value = back }
                .onChanged { _ in hover = nil }
                .onEnded { v in
                    settings.pose.move(v.translation,in:size,panning:settings.panning,back:back)
                })
            .simultaneousGesture(MagnifyGesture()
                .updating($magnification) { v,z,_ in z = v.magnification }
                .updating($anchor) { v,p,_ in p = v.startAnchor }
                .onChanged { _ in hover = nil }
                .onEnded { v in
                    settings.pose.magnify(Float(v.magnification),around:offset(v.startAnchor,size))
                })
        }
    }

    private func livePose(back: Bool, size: CGSize) -> MapPose {
        var pose = settings.pose
        pose.move(drag,in:size,panning:settings.panning,back:draggingBack)
        pose.magnify(Float(magnification),around:offset(anchor,size))
        if filtering { pose.hidden += reports.unmarked }
        return pose.facing(back:back)
    }

    private func layers(compact: Bool) -> some View {
        HStack(spacing:compact ? 0 : 3) {
            ForEach(MapLayer.allCases,id:\.self) { layer in
                let active = settings.pose.layer == layer
                let count = reports.marked[layer] ?? 0
                Button {
                    hover = nil
                    settings.select(layer)
                } label: {
                    HStack(spacing:5) {
                        Text(layer.rawValue).font(compact ? .caption.weight(.medium):.subheadline.weight(.medium))
                            .lineLimit(1).minimumScaleFactor(0.78)
                        if !compact && count > 0 {
                            Text("\(count)").font(.caption2.monospacedDigit()).foregroundStyle(studyGold)
                        }
                    }.padding(.horizontal,compact ? 2:9)
                    .frame(maxWidth:compact ? .infinity:nil,minHeight:32)
                    .foregroundStyle(active ? studyMint:studyCream)
                    .background(active ? studyMint.opacity(0.14):.clear,in:RoundedRectangle(cornerRadius:9))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected:[])
                    #if MIRROR_MAP_TEST
                    .background(MapControlProbe(layer.rawValue))
                    #endif
                    .overlay(alignment:.bottom) {
                        if compact && count > 0 {
                            Circle().fill(studyGold).frame(width:4,height:4).padding(.bottom,2)
                        }
                    }
                    .accessibilityValue("\(count) marked")
                    .help("\(layer.rawValue) · \(count) marked")
            }
        }
    }

    private func key(compact: Bool) -> some View {
        HStack(spacing:compact ? 8:15) {
            ForEach(PracticeConsistency.Band.allCases,id:\.self) { band in
                HStack(spacing:4) {
                    Circle().fill(band.tint).frame(width:9,height:9)
                    Text(band.rawValue).font(compact ? .caption2:.caption).lineLimit(1).minimumScaleFactor(0.75)
                }.accessibilityElement(children:.ignore).help(band.meaning + " · Last check-in on up to seven practice days")
                    .accessibilityLabel(band.meaning)
            }
        }.foregroundStyle(studyCream.opacity(0.9))
    }

    private func tools(split: Bool, wide: Bool) -> some View {
        HStack(spacing:0) {
            StudyButton("minus.magnifyingglass","Zoom out") { settings.pose.magnify(1/1.4) }
            StudyButton("plus.magnifyingglass","Zoom in") { settings.pose.magnify(1.4) }
            DragMode(panning:$settings.panning,compact:!wide)
            StudyButton("arrow.triangle.2.circlepath","Turn around") {
                settings.pose = settings.pose.facing(back:true)
            }
            if wide {
                StudyButton("rectangle.split.2x1","Opposite views",selected:split) { settings.split = !split }
            }
            StudyButton("eye.slash","Hide the next surface you select",selected:settings.peeling) { settings.peeling.toggle() }
            if !settings.pose.hidden.isEmpty {
                StudyButton("arrow.uturn.backward","Restore last hidden surface") {
                    _ = settings.pose.hidden.popLast()
                    settings.peeling = false
                }
            }
            StudyButton("arrow.counterclockwise","Reset view and reveal hidden anatomy") { settings.reset() }
        }
    }

    private var readout: some View {
        HStack(spacing:8) {
            if settings.peeling && hover == nil {
                Label("Hide",systemImage:"eye.slash").foregroundStyle(studyGold)
            } else if let i = hover ?? settings.lastPick {
                let score = reports.scores[i]
                Text(scene.targets[i].name).font(.system(.headline,design:.serif))
                    .lineLimit(1).minimumScaleFactor(0.68)
                Text(score.days == 0 ? score.band.rawValue : "\(score.present)/\(score.days)")
                    .font(.caption.monospacedDigit()).foregroundStyle(score.band.tint)
                    .accessibilityLabel(score.description).help(score.description)
            } else {
                Text("\(layerCount) / \(scene.targets.filter(settings.pose.layer.contains).count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(studyMint)
                    .help("Marked structures in this layer")
            }
        }
    }

    var body: some View {
        GeometryReader { g in
            let compact = g.size.width < 780
            let wide = g.size.width >= 600
            let split = wide && (settings.split ?? true)
            VStack(spacing:0) {
                HStack(spacing:0) {
                    StudyButton("book.closed","Resume practice",action:resume)
                        .keyboardShortcut("m",modifiers:[])
                    Text("Map").font(.system(.title2,design:.serif).weight(.medium))
                    Spacer(minLength:2)
                    if !compact { layers(compact:false); Spacer(minLength:2) }
                    StudyButton("checkmark.circle","Show marked structures only",selected:filtering) {
                        settings.recorded = !filtering
                        settings.lastPick = nil
                        settings.pose.hidden = []
                        settings.peeling = false
                    }.disabled(layerCount == 0)
                    StudyButton("magnifyingglass","Anatomy library",action:search)
                    StudyButton("xmark","Close",action:close)
                }.padding(.horizontal,compact ? 4:12)
                if compact { layers(compact:true).padding(.horizontal,6).padding(.bottom,4) }
                Divider()
                HStack(spacing:0) {
                    pane(back:false)
                    if split { Divider(); pane(back:true) }
                }
                readout.frame(height:24).padding(.horizontal,12)
                Divider()
                if g.size.width >= 830 {
                    HStack {
                        key(compact:false)
                        Spacer()
                        tools(split:split,wide:wide)
                    }.padding(.horizontal,15)
                } else {
                    VStack(spacing:0) {
                        tools(split:split,wide:wide)
                        key(compact:!wide).padding(.bottom,7)
                    }
                }
            }
        }
    }
}

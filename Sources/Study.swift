import AVFoundation
import MetalKit
import SwiftUI

/// A target can refer to one surface or a set of articulating bones.
struct StudyTarget: Identifiable {
    let id, region, kind, name: String
    let ranges: [Range<Int>]
    let focus: SIMD4<Float>
    let cues: [String]
    let initial: StudyOrbit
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
}

final class StudyScene {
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
        let angles = SIMD4<Float>(pose.yaw, pose.pitch, size/width, size/height)
        func paint(_ ranges: [Range<Int>], highlighted: Bool) {
            var params = (focus, angles, SIMD4<Float>(highlighted ? 1 : 0,
                target.kind == "Joint" && !pose.overview ? 1 : 0, pose.overview ? 1 : 0, max(3,2/pose.zoom)))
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

#if os(macOS)
private typealias StudyRepresentable = NSViewRepresentable
#else
private typealias StudyRepresentable = UIViewRepresentable
#endif

private struct StudySurface: StudyRepresentable {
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

private let studyInk = Color(red:0.028,green:0.063,blue:0.081)
private let studyCream = Color(red:0.968,green:0.946,blue:0.867)
private let studyMint = Color(red:0.434,green:0.865,blue:0.797)
private let studyGold = Color(red:1,green:0.79,blue:0.394)

private struct StudyButton: View {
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
                .frame(width:44,height:44).contentShape(Rectangle())
                .background(selected ? studyGold.opacity(0.11) : .clear, in:RoundedRectangle(cornerRadius:12))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
}

private struct StudyLibrary: View {
    let targets: [StudyTarget]
    let selected: String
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
    @State private var scene: StudyScene?
    @State private var failure: String?
    @State private var targetIndex = 0
    @State private var step = 0
    @State private var tour = true
    @State private var library = false
    @State private var playing = false
    @State private var voice = false
    @State private var reader = AVSpeechSynthesizer()
    @State private var orbit = StudyOrbit()
    @GestureState private var drag = CGSize.zero
    @GestureState private var magnify: CGFloat = 1
    private let stages = ["Locate","Inhabit","Integrate"]
    private let angles = StudyOrbit.angles

    private func reset() {
        if let scene { orbit = scene.targets[targetIndex].initial }
        step = 0
    }
    private func go(_ index: Int, _ guided: Bool) {
        playing = false
        library = false
        tour = guided
        targetIndex = index
        reset()
    }
    private func advance(_ delta: Int) {
        guard let scene else { return }
        let count = tour ? StudyTarget.tourCount : scene.targets.count
        let next = (targetIndex * 3) + step + delta
        if next < 0 { return }
        if next >= count * 3 {
            playing = false
            reader.stopSpeaking(at:.immediate)
            return
        }
        if targetIndex != next/3 { orbit = scene.targets[next/3].initial }
        targetIndex = next/3
        step = next%3
    }

    private func speak() {
        reader.stopSpeaking(at:.immediate)
        guard voice, !library, let target = scene?.targets[targetIndex] else { return }
        let prefix = step == 0 ? target.name + ". " : ""
        let line = AVSpeechUtterance(string:prefix+target.cues[step])
        line.voice = AVSpeechSynthesisVoice(language:"en-US")
        line.rate = 0.44
        reader.speak(line)
    }

    var body: some View {
        Group {
            if let scene {
                content(scene, scene.targets[targetIndex])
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
        .onAppear {
            do {
                guard let dir = Bundle.main.resourceURL else { throw MirrorError("Study resources unavailable.") }
                if scene == nil {
                    let loaded = try StudyScene(renderer, resources:dir)
                    orbit = loaded.targets[targetIndex].initial
                    scene = loaded
                }
            } catch { failure = error.localizedDescription }
        }
        .onDisappear { playing = false; reader.stopSpeaking(at:.immediate) }
        .onChange(of:phase) { _,state in
            if state != .active { playing = false; reader.stopSpeaking(at:.immediate) }
        }
        .onChange(of:targetIndex*3+step) { _,_ in speak() }
        .onChange(of:voice) { _,_ in speak() }
        .task(id:playing ? targetIndex*3+step : -1) {
            guard playing else { return }
            do {
                try await Task.sleep(for:.seconds(step == 0 ? 12 : 18))
                while reader.isSpeaking { try await Task.sleep(for:.milliseconds(250)) }
                try Task.checkCancellation()
                advance(1)
            } catch { return }
        }
        #if os(macOS)
        .onExitCommand { dismiss() }
        #endif
    }

    private func content(_ scene: StudyScene, _ t: StudyTarget) -> some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 680
            let short = proxy.size.height < 440
            VStack(spacing:0) {
                HStack(spacing:2) {
                    StudyButton("list.bullet","Anatomy library") {
                        playing = false
                        reader.stopSpeaking(at:.immediate)
                        library = true
                    }.popover(isPresented:$library) {
                        StudyLibrary(targets:scene.targets,selected:t.id,select:go)
                        #if os(macOS)
                            .frame(width:348,height:410)
                        #else
                            .frame(idealWidth:340,idealHeight:515)
                            .presentationDetents([.medium,.large])
                        #endif
                    }
                    Button {
                        go(0,true)
                    } label: {
                        HStack(spacing:6) {
                            Text("Tour")
                            if tour { Text("\(targetIndex+1) / 24").monospacedDigit() }
                        }.font(.subheadline.weight(.medium)).foregroundStyle(tour ? studyGold:studyMint)
                            .padding(.horizontal,8).frame(height:38)
                    }.buttonStyle(.plain).accessibilityLabel("Restart tour")
                    Spacer(minLength:0)
                    StudyButton("square.3.layers.3d","Isolate structure",selected:orbit.isolated) { orbit.isolated.toggle() }
                    StudyButton(voice ? "speaker.wave.2.fill":"speaker.slash","Narration",selected:voice) { voice.toggle() }
                    StudyButton("xmark","Close") { dismiss() }
                }.padding(.horizontal,narrow ? 3 : 12)
                Divider()
                if short {
                    HStack(spacing:0) {
                        stage(scene,t,compact:true)
                        prompt(t,compact:true).frame(width:proxy.size.width * 0.44)
                    }
                } else {
                    stage(scene,t,compact:narrow)
                    Divider()
                    prompt(t,compact:narrow)
                }
            }
        }
    }

    private func stage(_ scene: StudyScene,_ t: StudyTarget,compact: Bool) -> some View {
        VStack(spacing:0) {
            Text("\(t.region)   /   \(t.kind)".uppercased()).font(.caption.monospaced()).tracking(2)
                .foregroundStyle(studyMint).padding(.top,compact ? 6:16)
            Text(t.name).font(.system(size:compact ? 20:29,weight:.medium,design:.serif))
                .multilineTextAlignment(.center).lineLimit(compact ? 3 : 2).minimumScaleFactor(0.7)
                .padding(.horizontal,10).padding(.vertical,3)
            GeometryReader { g in
                let locator = min(g.size.height*0.72, g.size.width * (compact ? 0.35 : 0.37))
                let side = max(0,locator*0.25)
                let delta = Float(0.008)
                let phaseZoom: Float = [0.76,1.0,0.46][step]
                let live = StudyOrbit(yaw:orbit.yaw+delta*Float(drag.width),
                        pitch:min(1.56,max(-1.56,orbit.pitch+delta*Float(drag.height))),
                        zoom:min(3.5,max(0.25,phaseZoom*orbit.zoom*Float(magnify))),isolated:orbit.isolated)
                ZStack(alignment:.leading) {
                    StudySurface(scene:scene,target:t,orbit:live)
                        .frame(width:max(1,g.size.width-side*2),height:max(1,g.size.height))
                        .padding(.leading,side*2)
                        .accessibilityLabel("\(t.name), magnified")
                    StudySurface(scene:scene,target:t,orbit:StudyOrbit(overview:true))
                        .frame(width:side*2,height:locator)
                        .overlay {
                            Circle().stroke(studyGold,lineWidth:1.8).frame(width:14,height:14)
                                .offset(x:-CGFloat(t.focus.x)*locator*0.47/900,
                                        y:CGFloat(775-t.focus.z)*locator*0.47/900)
                        }.accessibilityLabel("Location on the body, front view")
                    if t.kind == "Joint" {
                        Image(systemName:"scope").font(.system(size:26,weight:.light)).foregroundStyle(studyMint)
                            .position(x:g.size.width/2+side,y:g.size.height/2).accessibilityHidden(true)
                    }
                }.frame(width:g.size.width,height:g.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture().updating($drag) { v,d,_ in d = v.translation }.onEnded { v in
                    orbit.yaw += delta*Float(v.translation.width)
                    orbit.pitch = max(-1.56,min(1.56,orbit.pitch+delta*Float(v.translation.height)))
                })
                .simultaneousGesture(MagnifyGesture().updating($magnify) { v,z,_ in z = v.magnification }
                    .onEnded { v in orbit.zoom = max(0.35,min(3.5,orbit.zoom*Float(v.magnification))) })
                .onTapGesture(count:2) { orbit = t.initial }
            }
            HStack(spacing:0) {
                StudyButton("minus.magnifyingglass","Zoom out") { orbit.zoom = max(0.35,orbit.zoom/1.3) }
                ViewThatFits(in:.horizontal) {
                    HStack(spacing:0) {
                        ForEach(angles.indices,id:\.self) { i in
                            let active = abs(orbit.yaw-angles[i].1)<0.01 && abs(orbit.pitch-angles[i].2)<0.01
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
                        Label(angles.first { abs(orbit.yaw-$0.1)<0.01 && abs(orbit.pitch-$0.2)<0.01 }?.0 ?? "Orbit",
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
        orbit.zoom = 1
    }
    private func prompt(_ t: StudyTarget,compact: Bool) -> some View {
        let atEnd = step == 2 && targetIndex+1 == (tour ? StudyTarget.tourCount : scene?.targets.count)
        return VStack(spacing:6) {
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
                .frame(maxWidth:710,minHeight:compact ? 88:68)
                .padding(.horizontal,compact ? 13:24)
            HStack(spacing:26) {
                StudyButton("backward.end.fill","Previous cue") { advance(-1) }
                    .keyboardShortcut(.leftArrow,modifiers:[]).disabled(targetIndex == 0 && step == 0)
                StudyButton(playing ? "pause.fill":atEnd ? "arrow.counterclockwise":"play.fill",
                            playing ? "Pause":"Play",selected:true) {
                    if atEnd && !playing { go(0,tour) }
                    playing.toggle()
                    if playing { speak() } else { reader.stopSpeaking(at:.immediate) }
                }.keyboardShortcut(.space,modifiers:[])
                StudyButton("forward.end.fill","Next cue") { advance(1) }
                    .keyboardShortcut(.rightArrow,modifiers:[]).disabled(atEnd)
            }
        }.padding(.vertical,compact ? 6:12).frame(maxWidth:.infinity)
            .background(studyCream.opacity(0.035))
    }
}

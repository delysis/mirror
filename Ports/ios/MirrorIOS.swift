import SwiftUI
import MetalKit
import UIKit

@main
struct MirrorIOS: App {
    var body: some Scene {
        WindowGroup { MirrorRoot().preferredColorScheme(.dark) }
    }
}

private let ink = Color(red:0.039, green:0.071, blue:0.085)
private let ivory = Color(red:0.96, green:0.94, blue:0.86)
private let mint = Color(red:0.42, green:0.88, blue:0.81)
private let amber = Color(red:1, green:0.78, blue:0.37)

// The five floating-point layers and the depth attachment scale with pixel
// area. Cap their total footprint on Retina displays. UIKit still lays out
// type and controls at full resolution.
private final class Surface: MTKView {
    override func layoutSubviews() {
        super.layoutSubviews()
        let side = max(bounds.width, bounds.height)
        guard side > 0 else { return }
        let scale = min(traitCollection.displayScale, 1440 / side)
        let size = CGSize(width: max(1,(bounds.width * scale).rounded()),
                          height: max(1,(bounds.height * scale).rounded()))
        if size != drawableSize { drawableSize = size; setNeedsDisplay() }
    }
}

private struct MetalMirror: UIViewRepresentable {
    let renderer: Renderer
    let snapshot: Exposure
    let failure: (String) -> Void

    final class Driver: NSObject, MTKViewDelegate {
        var parent: MetalMirror
        var failed = false
        init(_ parent: MetalMirror) { self.parent = parent }
        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
        func draw(in view: MTKView) {
            guard let drawable = view.currentDrawable, view.bounds.width > 0 else { return }
            var exposure = parent.snapshot
            exposure.density = Float(view.drawableSize.width / view.bounds.width)
            do {
                try parent.renderer.render(exposure, to:drawable.texture, present:drawable)
                failed = false
            } catch {
                if !failed {
                    failed = true
                    let callback = parent.failure
                    DispatchQueue.main.async { callback(error.localizedDescription) }
                }
            }
        }
    }

    func makeCoordinator() -> Driver { Driver(self) }
    func makeUIView(context: Context) -> Surface {
        let view = Surface(frame:.zero, device:renderer.device)
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.autoResizeDrawable = false
        view.colorPixelFormat = .bgra8Unorm
        view.delegate = context.coordinator
        view.isOpaque = true
        return view
    }
    func updateUIView(_ view: Surface, context: Context) {
        context.coordinator.parent = self
        view.setNeedsDisplay()
    }
}

private func tool(_ name: String, _ symbol: String, active: Bool = false,
                  color: Color = mint, _ action: @escaping () -> Void) -> some View {
    Button(action:action) {
        Image(systemName:symbol)
            .frame(width:44, height:44)
            .foregroundStyle(active ? color : ivory)
            .background(active ? color.opacity(0.14) : .clear, in:RoundedRectangle(cornerRadius:14))
            .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(name)
    .help(name)
}

private struct MirrorRoot: View {
    @StateObject private var s = Session(preferences:.standard)
    @Environment(\.scenePhase) private var phase
    @State private var renderer: Renderer?
    @State private var settings = false
    @State private var studyEntry: StudyEntry?
    @State private var pelvicLayer = PelvicLayer.whole
    @State private var pitch: Float = 0
    @State private var yaw: Float = 0
    @State private var zoom: Float = 1
    @State private var offset = SIMD2<Float>.zero
    @State private var panning = false
    @GestureState private var delta = CGSize.zero
    @GestureState private var magnification: CGFloat = 1
    @State private var renderError: String?
    @State private var loading = false

    private let barHeight: CGFloat = 52

    var body: some View {
        VStack(spacing:0) {
            if s.plate == .pelvis {
                Picker("Pelvis",selection:$pelvicLayer) {
                    ForEach(PelvicLayer.allCases,id:\.self) { layer in Text(layer.rawValue).tag(layer) }
                }.pickerStyle(.segmented).padding(.horizontal,8).padding(.top,barHeight+5)
                    .onChange(of:pelvicLayer) { before,after in
                        if before.height != after.height { resetAtlas() }
                    }
            }
            GeometryReader { proxy in
                ZStack(alignment:.bottom) {
                    Color.black
                    let top = s.plate == .pelvis ? 0 : barHeight
                    if let renderer {
                        let view = exposure(proxy.size)
                        MetalMirror(renderer:renderer, snapshot:view) {
                            renderError = $0
                            s.stop()
                        }
                        .viewFrame(view.facing,top:top)
                        .contentShape(Rectangle())
                        .gesture(pan(proxy.size))
                        .simultaneousGesture(pinch)
                        .onTapGesture(count:2) { resetView() }
                        .accessibilityLabel(s.plate.detailed)
                        .accessibilityHint(s.running ? "Drag to adjust placement. Double tap to reset." :
                            "Choose Spin or Pan, then drag. Pinch to zoom. Double tap to reset.")
                        .overlay(alignment:.topTrailing) {
                            if view.idle && s.practice == nil {
                                DragMode(panning:$panning,compact:true).padding(10).padding(.top,top)
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)
                    }
                    readout.padding(8).allowsHitTesting(false)
                }
            }
            if let p = s.practice {
                practice(p)
            } else {
                Divider()
                controls.padding(.horizontal,8).padding(.vertical,5)
            }
        }
        .overlay(alignment:.top) {
            bar.padding(.horizontal,8).frame(height:barHeight)
                .shadow(color:.black.opacity(0.6),radius:2,y:1)
                .background { GlassHeader() }
        }
        .foregroundStyle(ivory)
        .tint(mint)
        .background(ink.ignoresSafeArea())
        .fullScreenCover(item:$studyEntry) { entry in
            if let renderer { StudyView(renderer:renderer,startInPelvis:s.plate == .pelvis,startOnMap:entry == .map) }
        }
        .sheet(isPresented:$settings) { Preferences(s:s) }
        .onAppear { load() }
        .onChange(of:s.plate) { _,_ in resetAtlas() }
        .onChange(of:phase) { _,state in
            if state == .background {
                if let practice = s.practice, !practice.paused { s.play() }
                s.stop()
            }
        }
        .alert("Renderer",isPresented:Binding(get:{renderError != nil},set:{if !$0 { renderError = nil }})) {
            Button("Retry") { renderer = nil; load() }
        } message: { Text(renderError ?? "") }
    }

    private func load() {
        guard renderer == nil, !loading else { return }
        loading = true
        let resources = Bundle.main.bundleURL
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try Renderer(resources:resources) }
            DispatchQueue.main.async {
                loading = false
                switch result {
                case .success(let instance): renderer = instance
                case .failure(let error): renderError = error.localizedDescription
                }
            }
        }
    }

    private func resetAtlas() {
        zoom = 1
        offset = .zero
        panning = false
        yaw = s.plate == .back ? .pi : 0
        pitch = s.plate == .pelvis && pelvicLayer == .floor ? -.pi/2 : 0
    }
    private func resetView() {
        if s.hasFrame { s.reset() }
        else { resetAtlas() }
    }
    private func dragged(_ delta: CGSize, in size: CGSize) -> (Float,SIMD2<Float>) {
        let x = Float(delta.width / max(1,size.width))
        let y = Float(delta.height / max(1,size.height))
        if panning {
            let bound = Float(0.48)*zoom
            return (yaw,SIMD2(bounded(offset.x+x,-bound,bound),bounded(offset.y+y,-bound,bound)))
        }
        let next = yaw + ViewFacing(yaw:yaw,pitch:pitch).sign * x * .pi
        return (next.truncatingRemainder(dividingBy:2 * .pi),offset)
    }
    private func exposure(_ size: CGSize) -> Exposure {
        var value = s.exposure
        value.pelvicLayer = pelvicLayer
        if value.idle && s.practice == nil {
            value.atlasTopInset = s.plate == .pelvis ? 0 : Float(barHeight/max(barHeight,size.height))
            value.atlasPitch = pitch
            let (azimuth,pan) = dragged(delta,in:size)
            value.atlasYaw = azimuth
            value.atlasZoom = bounded(zoom * Float(magnification),0.65,3.5)
            value.atlasHorizontal = pan.x * value.atlasZoom / zoom
            value.atlasCenter = pan.y * value.atlasZoom / zoom
        }
        return value
    }
    private func pan(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance:4)
            .updating($delta) { value,offset,_ in if !s.running {offset = value.translation} }
            .onChanged { value in
                if s.running { s.drag(start:value.startLocation,translation:value.translation,in:size) }
            }.onEnded { value in
                if !s.running {
                    (yaw,offset) = dragged(value.translation,in:size)
                }
                s.endDrag()
            }
    }
    private var pinch: some Gesture {
        MagnifyGesture().updating($magnification) { value,factor,_ in
            if !s.running {factor = value.magnification}
        }.onEnded { value in
            if !s.running {
                let next = bounded(zoom * Float(value.magnification),0.65,3.5)
                offset *= next/zoom
                zoom = next
            }
        }
    }
    private var bar: some View {
        HStack(spacing:0) {
            Text(s.status).lineLimit(1).minimumScaleFactor(0.68)
                .font(.caption.weight(.semibold)).foregroundStyle(s.state == .live ? mint : ivory)
                .padding(.leading,5)
            Spacer(minLength:2)
            if s.running {
                tool(s.held ? "Resume" : "Freeze", s.held ? "play.fill" : "pause.fill", active:s.held) {
                    s.freeze()
                }.disabled(!s.hasFrame)
                tool(s.progress == nil ? "Body scan" : "Cancel", s.progress == nil ? "viewfinder" : "xmark",
                     active:s.progress != nil || s.calibrated) { s.calibrate() }
                    .disabled(!s.hasFrame || s.held || s.fixed != nil || s.practice != nil)
            }
            if !s.running && s.practice == nil {
                tool("Map","map") {
                    studyEntry = .map
                }.disabled(renderer == nil)
            }
            tool("Study","book.closed") {
                if let practice = s.practice, !practice.paused { s.play() }
                if s.running { s.stop() }
                studyEntry = .practice
            }.disabled(renderer == nil)
            Menu {
                ForEach(Chapter.allCases,id:\.self) { chapter in
                    Button(chapter.rawValue,systemImage:chapter.symbol) {
                        resetAtlas()
                        s.begin(chapter)
                    }
                }
            } label: {
                Image(systemName:"sparkles").foregroundStyle(amber).frame(width:44,height:44)
            }.accessibilityLabel("Practice")
            tool("Settings","slider.horizontal.3") { settings = true }
            tool(s.running ? "Stop" : "Camera", s.running ? "stop.fill" : "video.fill",active:true,
                 color:s.running ? .orange : mint) {
                if s.state == .denied, let url = URL(string:UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                } else { s.startOrStop() }
            }.disabled(renderer == nil)
        }
    }

    private var controls: some View {
        HStack(spacing:4) {
            Menu {
                ForEach(Plate.allCases) { plate in
                    Button { s.visible = true; s.plate = plate } label: {
                        if s.plate == plate { Label(plate.rawValue,systemImage:"checkmark") }
                        else { Text(plate.rawValue) }
                    }
                }
            } label: {
                HStack(spacing:5) {
                    Text(s.plate.rawValue).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName:"chevron.down").font(.caption.bold())
                }
                .padding(.horizontal,12).frame(height:44)
                .background(mint.opacity(0.12),in:Capsule())
            }.accessibilityLabel("Anatomy").accessibilityValue(s.plate.rawValue)
            tool(s.visible ? "Hide" : "Show",s.visible ? "eye" : "eye.slash") { s.visible.toggle() }
            Slider(value:$s.opacity, in:0...1,onEditingChanged:{if $0 {s.visible=true}})
                .accessibilityLabel("Opacity").frame(maxWidth:360)
            tool("Guides","scope",active:s.guides) { s.guides.toggle() }
            if s.running {
                tool("Magnify",s.focus == nil ? "plus.magnifyingglass" : "minus.magnifyingglass",
                     active:s.focus != nil) { s.magnify() }.disabled(!s.hasFrame)
            } else {
                Menu {
                    ForEach(StudyOrbit.angles.indices,id:\.self) { i in
                        let (name,azimuth,elevation) = StudyOrbit.angles[i]
                        Button(name) {
                            yaw = -azimuth
                            pitch = elevation
                            offset = .zero
                        }
                    }
                } label: {
                    Image(systemName:"rotate.3d").frame(width:40,height:44)
                }.accessibilityLabel("Viewing angle")
                tool("Reset","arrow.counterclockwise") { resetAtlas() }
            }
        }.frame(maxWidth:.infinity)
    }

    private func angle(_ value: Float?) -> String {
        value.map { String(format:"%.0f°",$0 * 180 / .pi) } ?? "–"
    }
    @ViewBuilder private var readout: some View {
        if let status = s.scanStatus {
            HStack {
                Text(status.stage.rawValue.capitalized)
                ProgressView(value:status.stageProgress).frame(maxWidth:120)
                Text(status.quality.rawValue.capitalized)
            }
            .font(.caption.bold()).padding(10).background(ink.opacity(0.86),in:Capsule())
        } else if s.practice == nil && (s.guideReading != nil || (s.stance && s.hasFrame) || s.pulseValues.bpm != nil) {
            VStack(spacing:4) {
                if let guide = s.guideReading {
                    HStack {
                        Text("Head \(angle(guide.head))")
                        Text("Chest \(angle(guide.chest))")
                        Text("Hips \(angle(guide.hips))")
                    }
                }
                if s.stance && s.hasFrame {
                    let stance = s.stanceReading
                    HStack { Text("Level \(angle(stance.level))"); Text("Rock \(angle(stance.rock))") }
                }
                if let bpm = s.pulseValues.bpm { Text("\(Int(bpm.rounded())) bpm") }
            }
            .font(.caption.monospacedDigit().bold()).foregroundStyle(mint)
            .background { RoundedRectangle(cornerRadius:10).fill(ink.opacity(0.8)).padding(-5) }
        }
    }
    private func practice(_ p: Practice) -> some View {
        VStack(spacing:4) {
            ProgressView(value:p.progress).tint(amber)
            if s.captions {
                Text(p.complete ? "Complete" : p.cue.text)
                    .font(.system(.body,design:.serif)).multilineTextAlignment(.center)
                    .lineLimit(3).minimumScaleFactor(0.75).padding(.horizontal,10)
            }
            if p.cue.stage.isSlice && !p.complete {
                Slider(value:Binding(get:{p.fraction},set:{s.positionPlane($0)}),in:0...1)
                    .padding(.horizontal,20).accessibilityLabel("Plane")
            }
            HStack {
                tool("Narration",s.voice ? "speaker.wave.2" : "speaker.slash",active:s.voice) { s.voice.toggle() }
                tool("Previous","backward.end.fill") { s.move(-1) }.disabled(p.index == 0)
                tool(p.paused ? "Play" : "Pause",p.paused ? "play.fill" : "pause.fill",active:true) { s.play() }
                tool("Next","forward.end.fill") { s.move(1) }.disabled(p.complete)
                tool("Close","xmark") { s.finish() }
            }
        }
    }
}

private struct Preferences: View {
    @ObservedObject var s: Session
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Look",selection:$s.look) {
                        ForEach(Look.allCases,id:\.self) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                    Toggle("Color",isOn:$s.spectrum)
                    dial("Light",$s.light,0...1)
                    Toggle("Captions",isOn:$s.captions).disabled(!s.voice)
                    Toggle("Narration",isOn:$s.voice)
                }
                Section("Radiance") {
                    dial("Glow",$s.power,0...2.3)
                    dial("Depth",$s.depth,0...1)
                    Picker("Aim",selection:$s.bearing) {
                        ForEach(Bearing.allCases,id:\.self) { Label($0.rawValue,systemImage:$0.symbol).tag($0) }
                    }.disabled(s.practice != nil)
                    if s.bearing == .free {
                        dial("Pan",$s.pan,-180...180)
                        dial("Tilt",$s.pitch,-90...90)
                    }
                }.onChange(of:s.bearing) { _,_ in s.plate = .radiant; s.visible = true }
                Section("Pulse") {
                    Picker("Source",selection:Binding(get:{s.pulseSource},set:{s.selectPulse($0)})) {
                        ForEach([PulseSource.off,.video,.sensor],id:\.self) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                    if s.pulseSource == .sensor { SensorChoices(sensor:s.heartSensor) }
                    if let bpm = s.pulseValues.bpm { LabeledContent("BPM",value:String(Int(bpm.rounded()))) }
                    if let rr = s.pulseValues.rmssd { LabeledContent("RMSSD",value:"\(Int(rr.rounded())) ms") }
                }
                Section("Fit") {
                    Toggle("Stance",isOn:$s.stance)
                    dial("Scale",$s.sizeFactor,0.78...1.32)
                    dial("Head",$s.headFactor,0.8...1.23)
                    dial("Scapula",$s.scapula,-15...20)
                    if s.hasFrame {
                        Button(s.fixed == nil ? "Pin" : "Unpin") { s.pin();dismiss() }
                            .disabled(!s.canPin || s.practice != nil)
                        Button("Seated") { s.calibrate(frontOnly:true);dismiss() }
                            .disabled(s.held || s.fixed != nil || s.practice != nil)
                    }
                    Button("Reset") { s.reset() }
                    if s.calibrated { Button("Forget",role:.destructive) { confirm = true } }
                }
                NavigationLink("Credits") {
                    ScrollView {
                        ForEach(["Anatomy","Voice"],id:\.self) { file in
                            if let url = Bundle.main.url(forResource:file,withExtension:"txt"),
                               let text = try? String(contentsOf:url,encoding:.utf8) {
                                Text(text).font(.callout).textSelection(.enabled).padding()
                            }
                        }
                    }.navigationTitle("Credits")
                }
            }
            .navigationTitle("Mirror").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
            .confirmationDialog("Forget the saved scan?",isPresented:$confirm) {
                Button("Forget",role:.destructive) { s.forget() }
            }
        }
    }
    private func dial(_ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(name).frame(width:78,alignment:.leading)
            Slider(value:value,in:range).accessibilityLabel(name)
        }
    }
}

private struct SensorChoices: View {
    @ObservedObject var sensor: HeartSensor
    var body: some View {
        LabeledContent("Bluetooth",value:String(describing:sensor.state).capitalized)
        ForEach(sensor.devices) { device in
            Button { sensor.select(device.id) } label: {
                HStack {
                    Text(device.name)
                    Spacer()
                    if device.id == sensor.selected { Image(systemName:"checkmark") }
                }
            }
        }
    }
}

private func bounded(_ value: Float, _ lower: Float, _ upper: Float) -> Float {
    min(upper, max(lower, value))
}

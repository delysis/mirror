import AVFoundation
import SwiftUI

@main
struct MirrorSensor: App {
    var body: some Scene { WindowGroup { SensorView() } }
}

@MainActor
private final class SensorModel: ObservableObject {
    @Published var role: SensorRole = .left
    @Published var video = false
    @Published private(set) var orientation: UIInterfaceOrientation = .unknown
    @Published private(set) var link = "Offline"
    @Published private(set) var status: String?
    @Published private(set) var preview: AVCaptureSession?
    @Published private(set) var scanning = false
    @Published private(set) var streaming = false
    private var sender: SensorSender?
    private var capture: SensorCapture?
    private var scanner: Scanner?
    private var idleDisabled = false

    func orient(_ value: UIInterfaceOrientation) {
        guard value != .unknown, orientation != value else { return }
        orientation = value
        if value.isLandscape { capture?.updateOrientation(value) }
        else if streaming { stopStream() }
    }

    func scan() {
        guard sender == nil, !scanning, !streaming else { return }
        status = nil
        link = "Offline"
        let reader = Scanner()
        scanner = reader
        scanning = true
        reader.start { [weak self] event in
            guard let self else { return }
            switch event {
            case .ready(let session): self.preview = session
            case .code(let code):
                self.cancelScan()
                self.connect(code)
            case .denied, .failed:
                self.cancelScan()
                if case .denied = event { self.status = "Denied" }
                else { self.status = "Failed" }
            }
        }
    }

    func cancelScan() {
        scanner?.stop()
        scanner = nil
        preview = nil
        scanning = false
    }

    private func connect(_ code: String) {
        let peer = SensorSender()
        sender = peer
        peer.onStatus = { [weak self, weak peer] value in
            guard let self, let peer, self.sender === peer else { return }
            self.link = value
            if value == "Offline" || value == "Failed" {
                self.stopStream()
                self.sender = nil
                self.status = nil
                self.video = false
            }
        }
        peer.connect(code)
    }

    func stream() {
        guard let sender, link == "Linked", !scanning, !streaming, orientation.isLandscape else { return }
        let sensor = SensorCapture()
        capture = sensor
        sensor.onStatus = { [weak self, weak sensor] value in
            guard let self, let sensor, self.capture === sensor else { return }
            if value == "Denied" || value == "Failed" || value == "Stopped" { self.stopStream() }
            // The capture engine calls a non-depth device "Video" even when
            // it is sending only measurements and a low-resolution mask.
            if value != "Stopped" { self.status = value == "Video" ? "Streaming" : value }
        }
        sensor.onFrame = { [weak sender] bytes, time in sender?.send(bytes, at: time) }
        streaming = true
        status = "Starting"
        idleDisabled = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        sensor.updateOrientation(orientation)
        sensor.start(role: role, video: video)
    }

    func stopStream() {
        guard let sensor = capture else { return }
        capture = nil
        streaming = false
        status = nil
        sensor.stop()
        UIApplication.shared.isIdleTimerDisabled = idleDisabled
    }

    func disconnect() {
        cancelScan()
        stopStream()
        let peer = sender
        sender = nil
        peer?.stop()
        link = "Offline"
        status = nil
        video = false
    }
}

// Read the actual preview window. A flipped landscape phone has the same
// size, so a geometry-based portrait/landscape check alone is insufficient.
private struct OrientationReader: UIViewControllerRepresentable {
    var onChange: (UIInterfaceOrientation) -> Void

    final class Observer: UIViewController {
        var onChange: ((UIInterfaceOrientation) -> Void)?
        func read() {
            if let scene = view.window?.windowScene {
                onChange?(scene.effectiveGeometry.interfaceOrientation)
            }
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            read()
        }
        override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
            super.viewWillTransition(to: size, with: coordinator)
            coordinator.animate(alongsideTransition: nil) { [weak self] _ in self?.read() }
        }
    }

    func makeUIViewController(context: Context) -> Observer {
        let controller = Observer()
        controller.view.backgroundColor = .clear
        controller.onChange = onChange
        return controller
    }
    func updateUIViewController(_ controller: Observer, context: Context) {}
}

private let mint = Color(red: 0.43, green: 0.89, blue: 0.82)
private let coral = Color(red: 1, green: 0.49, blue: 0.37)
private let bone = Color(red: 0.97, green: 0.94, blue: 0.85)
private let ink = Color(red: 0.03, green: 0.07, blue: 0.09)

private struct SensorView: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @StateObject private var model = SensorModel()

    var body: some View {
        GeometryReader { space in
            let wide = space.size.width > space.size.height
            ZStack {
                ink.ignoresSafeArea()
                if model.scanning {
                    if let session = model.preview {
                        ScannerPreview(session: session, orientation: model.orientation)
                            .ignoresSafeArea()
                    } else { ProgressView().tint(mint) }
                    Image(systemName: "viewfinder")
                        .resizable().scaledToFit().fontWeight(.ultraLight)
                        .foregroundStyle(mint).padding(50)
                        .accessibilityHidden(true)
                    VStack {
                        Spacer()
                        action("Cancel", "xmark", color: bone, perform: model.cancelScan)
                            .frame(maxWidth: 220)
                    }
                    .padding(.bottom, 12)
                } else {
                    VStack(spacing: 12) {
                        header
                        let layout = wide ? AnyLayout(HStackLayout(spacing: 30)) : AnyLayout(VStackLayout(spacing: 18))
                        layout {
                            guide
                            controls.frame(maxWidth: wide ? 330 : 390)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, 24).padding(.vertical, 14)
                }
            }
        }
        .background(OrientationReader(onChange: model.orient))
        .preferredColorScheme(.dark)
        .onChange(of: phase) { _, value in
            if value == .background { model.disconnect() }
            if value == .active, model.status == "Denied",
               AVCaptureDevice.authorizationStatus(for: .video) == .authorized { model.disconnect() }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Mirror").font(.system(.title, design: .serif, weight: .bold))
            Spacer(minLength: 6)
            Circle().fill(model.link == "Linked" ? mint : bone.opacity(0.5)).frame(width: 7, height: 7)
            Text(model.status ?? model.link)
                .font(.system(.subheadline, design: .monospaced, weight: .medium))
                .lineLimit(1).minimumScaleFactor(0.7)
            if model.link == "Linked" || model.link == "Connecting" {
                Button(action: model.disconnect) {
                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                }.accessibilityLabel("Disconnect from Mac")
            }
        }
        .foregroundStyle(bone).frame(minHeight: 44)
    }

    private var guide: some View {
        GeometryReader { proxy in
            let d = min(proxy.size.width, proxy.size.height, 330)
            let x: CGFloat = model.role == .left ? -1 : model.role == .right ? 1 : 0
            ZStack {
                Circle().fill(RadialGradient(colors: [mint.opacity(0.13), .clear], center: .center,
                                              startRadius: 0, endRadius: d * 0.5))
                Circle().stroke(mint.opacity(0.12)).padding(d * 0.09)
                Circle().stroke(mint.opacity(0.37), style: StrokeStyle(lineWidth: 1.5, dash: [2, 7]))
                    .padding(d * 0.18)
                Image(systemName: "figure.stand")
                    .font(.system(size: d * 0.31, weight: .light))
                    .foregroundStyle(bone)
                Image(systemName: "desktopcomputer")
                    .font(.system(size: d * 0.095)).foregroundStyle(bone.opacity(0.75))
                    .padding(5).background(ink).offset(y: -d * 0.41)
                Image(systemName: model.streaming ? "wave.3.right" : "iphone.landscape")
                    .font(.system(size: d * 0.092, weight: .medium))
                    .foregroundStyle(ink).frame(width: d * 0.18, height: d * 0.18)
                    .background(mint, in: Circle())
                    .shadow(color: mint.opacity(model.streaming ? 0.7 : 0.15), radius: d * 0.05)
                    .offset(x: x * d * 0.41, y: x == 0 ? d * 0.41 : 0)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityHidden(true)
    }

    private var controls: some View {
        VStack(spacing: 22) {
            HStack(spacing: 14) {
                Picker("Camera position", selection: $model.role) {
                    ForEach(SensorRole.allCases, id: \.self) { role in
                        Text(role.rawValue.capitalized).tag(role)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityHint("Where the phone sits as you face your Mac")
                Toggle(isOn: $model.video) {
                    Image(systemName: model.video ? "video.fill" : "video.slash")
                        .frame(width: 32, height: 32)
                }
                .toggleStyle(.button).tint(mint)
                .help("Share camera video with the paired Mac")
                .accessibilityLabel("Share camera video")
                .accessibilityHint("Body measurements and a silhouette stream even with video off")
            }
            .disabled(model.streaming)
            if model.status == "Denied" {
                action("Settings", "gearshape", color: bone) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
            } else if model.streaming {
                action("Stop", "stop.fill", color: coral, perform: model.stopStream)
            } else if model.link == "Linked" {
                if model.orientation.isLandscape {
                    action("Stream", "dot.radiowaves.left.and.right", color: mint, perform: model.stream)
                        .accessibilityHint(model.video ? "Send measurements, silhouette and video to the paired Mac" :
                                                "Send measurements and silhouette to the paired Mac")
                } else {
                    Label("Rotate", systemImage: "rotate.right")
                        .font(.headline).foregroundStyle(mint).frame(height: 54)
                        .accessibilityLabel("Rotate iPhone to landscape to enable streaming")
                }
            } else if model.link == "Connecting" {
                ProgressView().tint(mint).frame(height: 54)
            } else {
                action("Scan", "qrcode.viewfinder", color: mint, perform: model.scan)
                    .accessibilityHint("Scan the pairing code on your Mac")
            }
        }
        .padding(.bottom, 12)
    }

    private func action(_ name: String, _ icon: String, color: Color,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(name, systemImage: icon).font(.headline)
                .foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 54)
                .background(color, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

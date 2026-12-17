import AVFoundation
import SwiftUI

/// Only the scan button constructs this session. It has no video data output.
final class Scanner: NSObject, AVCaptureMetadataOutputObjectsDelegate {
    enum Event {
        case ready(AVCaptureSession)
        case code(String)
        case denied, failed
    }

    private let session = AVCaptureSession()
    private static let queue = DispatchQueue(label: "mirror.qr", qos: .userInitiated)
    private var result: ((Event) -> Void)?
    private var errorObserver: NSObjectProtocol?

    func start(_ result: @escaping (Event) -> Void) {
        self.result = result
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.result != nil else { return }
                    if granted { self.configure() }
                    else { self.result?(.denied) }
                }
            }
        default:
            result(.denied)
        }
    }

    private func configure() {
        errorObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main
        ) { [weak self] _ in self?.result?(.failed) }
        Self.queue.async { [self] in
            let output = AVCaptureMetadataOutput()
            guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
                finishSetup(false)
                return
            }
            session.addInput(input)
            guard session.canAddOutput(output) else { finishSetup(false); return }
            session.addOutput(output)
            guard output.availableMetadataObjectTypes.contains(.qr) else { finishSetup(false); return }
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            session.startRunning()
            finishSetup(session.isRunning)
        }
    }

    private func finishSetup(_ success: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            result?(success ? .ready(session) : .failed)
        }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        for case let item as AVMetadataMachineReadableCodeObject in objects {
            guard let code = item.stringValue, code.hasPrefix("mirror1:") else { continue }
            result?(.code(code))
            return
        }
    }

    func stop() {
        result = nil
        if let observer = errorObserver { NotificationCenter.default.removeObserver(observer) }
        errorObserver = nil
        Self.queue.async { [session] in
            if session.isRunning { session.stopRunning() }
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
        }
    }
}

struct ScannerPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let orientation: UIInterfaceOrientation

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var camera: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.camera.videoGravity = .resizeAspectFill
        view.camera.session = session
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {
        guard let connection = view.camera.connection else { return }
        let angle: CGFloat
        switch orientation {
        case .landscapeRight: angle = 0
        case .landscapeLeft: angle = 180
        case .portraitUpsideDown: angle = 270
        default: angle = 90
        }
        if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
    }

    static func dismantleUIView(_ view: Preview, coordinator: ()) {
        view.camera.session = nil
    }
}

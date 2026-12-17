import Accelerate
import ARKit
import AVFoundation
import CoreImage
import UIKit
import Vision

/// Lifecycle and status callbacks run on main. A serial timer samples only the
/// newest AR frame, so a slow inference or send can never build a frame queue.
final class SensorCapture: NSObject, ARSessionDelegate {
    var onFrame: ((Data, Double) -> Void)?
    var onStatus: ((String) -> Void)?

    private let queue = DispatchQueue(label: "mirror.sensor", qos: .userInitiated)
    private let lock = NSLock()
    private var orientation: CGImagePropertyOrientation = .up
    private var generation = 0
    private var camera: ARSession?
    private var timer: DispatchSourceTimer?
    private var mode = "Video"

    func updateOrientation(_ value: UIInterfaceOrientation) {
        guard value == .landscapeLeft || value == .landscapeRight else { return }
        lock.withLock { orientation = value == .landscapeLeft ? .down : .up }
    }

    func start(role: SensorRole, video: Bool = false) {
        close()
        guard ARWorldTrackingConfiguration.isSupported else { onStatus?("Failed"); return }
        let id = generation
        onStatus?("Starting")
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run(role, video, id)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    if allowed { self.run(role, video, id) } else { self.onStatus?("Denied") }
                }
            }
        default: onStatus?("Denied")
        }
    }

    private func run(_ role: SensorRole, _ video: Bool, _ id: Int) {
        let config = ARWorldTrackingConfiguration()
        config.isLightEstimationEnabled = false
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        mode = config.frameSemantics.contains(.sceneDepth) ? "LiDAR" : "Video"
        let session = ARSession()
        camera = session
        session.delegate = self
        session.run(config)
        let processor = SensorProcessor()
        let source = DispatchSource.makeTimerSource(queue: queue)
        timer = source
        var last = -Double.infinity
        let send = onFrame
        source.setEventHandler { [weak self, weak session] in
            guard let self, let frame = session?.currentFrame, frame.timestamp > last else { return }
            last = frame.timestamp
            let turn = self.lock.withLock { self.orientation }
            autoreleasepool {
                guard let data = processor.encode(frame, role: role, video: video, orientation: turn),
                      self.lock.withLock({ self.generation == id && self.orientation == turn }) else { return }
                // Timestamp the exposure in the phone's monotonic clock domain,
                // before the variable latency of Vision and compression.
                send?(data, frame.timestamp)
            }
        }
        source.schedule(deadline: .now(), repeating: 1.0/15, leeway: .milliseconds(2))
        source.resume()
        onStatus?(mode)
    }

    func stop() {
        close()
        onStatus?("Stopped")
    }

    private func close() {
        lock.withLock { generation += 1 }
        timer?.cancel()
        timer = nil
        camera?.delegate = nil
        camera?.pause()
        camera = nil
    }

    deinit { close() }

    func session(_ session: ARSession, didFailWithError error: Error) {
        guard session === camera else { return }
        close()
        onStatus?("Failed")
    }

    func sessionWasInterrupted(_ session: ARSession) {
        if session === camera { onStatus?("Interrupted") }
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        if session === camera { onStatus?(mode) }
    }
}

private final class SensorProcessor {
    private let body = VNDetectHumanBodyPoseRequest()
    private let matte: VNGeneratePersonSegmentationRequest = {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .fast
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        return request
    }()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private static let names: [(String, VNHumanBodyPoseObservation.JointName)] = [
        ("nose", .nose), ("left_eye", .leftEye), ("right_eye", .rightEye),
        ("left_ear", .leftEar), ("right_ear", .rightEar), ("neck", .neck), ("root", .root),
        ("left_shoulder", .leftShoulder), ("right_shoulder", .rightShoulder),
        ("left_elbow", .leftElbow), ("right_elbow", .rightElbow),
        ("left_wrist", .leftWrist), ("right_wrist", .rightWrist),
        ("left_hip", .leftHip), ("right_hip", .rightHip),
        ("left_knee", .leftKnee), ("right_knee", .rightKnee),
        ("left_ankle", .leftAnkle), ("right_ankle", .rightAnkle)
    ]

    func encode(_ frame: ARFrame, role: SensorRole, video: Bool,
                orientation: CGImagePropertyOrientation) -> Data? {
        let raw = CIImage(cvPixelBuffer: frame.capturedImage)
        let factor = min(1, 960 / max(raw.extent.width, raw.extent.height))
        let w = Int((raw.extent.width * factor).rounded())
        let h = Int((raw.extent.height * factor).rounded())
        let sx = CGFloat(w)/raw.extent.width, sy = CGFloat(h)/raw.extent.height
        // Apply landscape rotation once, without mirroring or aspect-fill.
        // Vision and optional JPEG now see the exact same raster.
        let image = raw.oriented(orientation).transformed(by: .init(scaleX: sx, y: sy))
            .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        let handler = VNImageRequestHandler(ciImage: image, orientation: .up, options: [.ciContext: context])
        do { try handler.perform([body, matte]) } catch { return nil }
        let people = body.results ?? []
        var joints = [String: SensorJoint]()
        if people.count == 1, let points = try? people[0].recognizedPoints(.all) {
            for (name, key) in Self.names {
                guard let p = points[key], p.confidence > 0,
                      (0...1).contains(p.location.x), (0...1).contains(p.location.y) else { continue }
                joints[name] = SensorJoint(x: Float(p.location.x), y: 1-Float(p.location.y),
                                           confidence: p.confidence, meters: nil)
            }
            if let depth = frame.sceneDepth {
                Self.addDepth(depth, flipped: orientation == .down, to: &joints)
            }
        }
        let mask = Self.pack(matte.results?.first?.pixelBuffer, width: 256,
                             height: Int((256 * Double(h) / Double(w)).rounded()))
        var jpeg = Data()
        if video {
            let quality = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
            guard let bytes = context.jpegRepresentation(of: image, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                         options: [quality: 0.69]) else { return nil }
            jpeg = bytes
        }
        let k = frame.camera.intrinsics
        // ARKit indexes the top left pixel center as (0,0).
        func principal(_ c: Float, _ scale: CGFloat, _ size: Int) -> Float {
            let p = (c+0.5)*Float(scale)-0.5
            return orientation == .down ? Float(size-1)-p : p
        }
        return SensorFrame(role: role, width: w, height: h,
                           fx: k[0,0]*Float(sx), fy: k[1,1]*Float(sy),
                           cx: principal(k[2,0], sx, w), cy: principal(k[2,1], sy, h),
                           personCount: people.count, joints: joints, jpeg: jpeg,
                           mask: mask.0, maskWidth: mask.1, maskHeight: mask.2).encoded()
    }

    private static func pack(_ buffer: CVPixelBuffer?, width: Int, height: Int) -> (Data, Int, Int) {
        guard let buffer, CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return (Data(),0,0) }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let src = CVPixelBufferGetBaseAddress(buffer) else { return (Data(),0,0) }
        var input = vImage_Buffer(data: src, height: vImagePixelCount(CVPixelBufferGetHeight(buffer)),
                                  width: vImagePixelCount(CVPixelBufferGetWidth(buffer)),
                                  rowBytes: CVPixelBufferGetBytesPerRow(buffer))
        var data = Data(count: width*height)
        let result = data.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
            var output = vImage_Buffer(data: p.baseAddress, height: vImagePixelCount(height),
                                       width: vImagePixelCount(width), rowBytes: width)
            return vImageScale_Planar8(&input, &output, nil, vImage_Flags(kvImageNoFlags))
        }
        guard result == kvImageNoError, data.contains(where: { $0 > 64 }) else { return (Data(),0,0) }
        return (data,width,height)
    }

    private static func addDepth(_ depth: ARDepthData, flipped: Bool, to joints: inout [String: SensorJoint]) {
        let map = depth.depthMap
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard let quality = depth.confidenceMap,
              CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_DepthFloat32,
              CVPixelBufferGetPixelFormatType(quality) == kCVPixelFormatType_OneComponent8,
              CVPixelBufferGetWidth(quality) == w, CVPixelBufferGetHeight(quality) == h,
              CVPixelBufferLockBaseAddress(map, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        guard CVPixelBufferLockBaseAddress(quality, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(quality, .readOnly) }
        guard let values = CVPixelBufferGetBaseAddress(map)?.assumingMemoryBound(to: Float.self),
              let scores = CVPixelBufferGetBaseAddress(quality)?.assumingMemoryBound(to: UInt8.self) else { return }
        let stride = CVPixelBufferGetBytesPerRow(map)/MemoryLayout<Float>.stride
        let row = CVPixelBufferGetBytesPerRow(quality)
        func sample(_ x: Float, _ y: Float) -> Float? {
            let u = min(w-1, Int((flipped ? 1-x:x)*Float(w)))
            let v = min(h-1, Int((flipped ? 1-y:y)*Float(h)))
            var patch = [Float]()
            for j in max(0,v-2)...min(h-1,v+2) {
                for i in max(0,u-2)...min(w-1,u+2) {
                    let z = values[j*stride+i]
                    if scores[j*row+i] >= ARConfidenceLevel.medium.rawValue, (0.18...6).contains(z) {
                        patch.append(z)
                    }
                }
            }
            guard patch.count >= 9 else { return nil }
            patch.sort()
            let median = patch[patch.count/2]
            // Reject mixed foreground/background samples at silhouettes.
            let agree = patch.filter { abs($0-median) < max(0.055, median*0.035) }.count
            return agree*5 >= patch.count*3 ? median : nil
        }
        func center(_ part: String, fallback: String) -> SensorJoint? {
            guard let a = joints["left_"+part], let b = joints["right_"+part],
                  min(a.confidence,b.confidence) >= 0.3 else { return joints[fallback] }
            return SensorJoint(x: (a.x+b.x)/2, y: (a.y+b.y)/2,
                               confidence: min(a.confidence,b.confidence), meters: nil)
        }
        if let hip = center("hip", fallback: "root") {
            joints["pelvis"] = hip
            if let top = center("shoulder", fallback: "neck") {
                joints["chest"] = SensorJoint(x: top.x*0.82+hip.x*0.18, y: top.y*0.82+hip.y*0.18,
                                              confidence: min(top.confidence,hip.confidence), meters: nil)
            }
        }
        for (key, p) in joints where p.confidence >= 0.30 {
            if let z = sample(p.x,p.y) {
                joints[key] = SensorJoint(x: p.x, y: p.y, confidence: p.confidence, meters: z)
            }
        }
    }
}

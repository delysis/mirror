import CoreVideo
import Foundation

/// Exercise the production BGRA sampler as well as the rate estimator. No
/// camera, biometric input, saved video, or third-party samples are used.
func checkVideoPulse() {
    let width = 147, height = 107 // Non-power-of-two width exercises row padding.
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
    precondition(status == kCVReturnSuccess)
    let pixels = buffer!
    let face = FaceFit(leftEye: .init(96, 32), rightEye: .init(48, 32),
                       chin: .init(72, 100), yaw: 0, pitch: 0)
    var estimator = VideoPulse()
    var seed: UInt32 = 37
    func noise() -> Double {
        seed = seed &* 1664525 &+ 1013904223
        return Double(seed >> 8) / 16777216 - 0.5
    }
    enum Scene {
        case pulse, noise, clipped, lamp, disagreement, opposite, blink, shake, stopped
    }
    // Dither each channel independently. This is an artificial color wave,
    // not a recorded pulse or a claim of performance on any population.
    func draw(_ t: Double, _ bpm: Double, _ scene: Scene, _ light: Double) {
        let result = CVPixelBufferLockBaseAddress(pixels, [])
        precondition(result == kCVReturnSuccess)
        defer { CVPixelBufferUnlockBaseAddress(pixels, []) }
        let bytes = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to: UInt8.self)
        let row = CVPixelBufferGetBytesPerRow(pixels)
        for side in 0..<2 {
            let rate = scene == .disagreement && side == 1 ? bpm + 24 : bpm
            let beat = sin(t * rate * .pi / 30) * (scene == .opposite && side == 1 ? -1.0 : 1.0)
            let active = scene != .noise && scene != .lamp && !(scene == .stopped && t > 10)
            let base = light * (1 + 0.007 * sin(t * 1.7) + (scene == .lamp ? 0.04 * beat : 0))
            let wave = active ? beat : 0
            let r = 174 * base * (1 - wave * 0.001)
            let g = 119 * base * (1 - wave * 0.005)
            let b = 94 * base * (1 - wave * 0.002)
            for y in 26..<63 {
                for x in (33 + 48 * side)..<(65 + 48 * side) {
                    let i = y * row + x * 4
                    let white = scene == .clipped || (scene == .blink && y <= 39 && Int(t * 3) % 5 == 1)
                    bytes[i] = white ? 255 : UInt8(b + 3 * noise())
                    bytes[i+1] = white ? 255 : UInt8(g + 3 * noise())
                    bytes[i+2] = white ? 255 : UInt8(r + 3 * noise())
                    bytes[i+3] = 255
                }
            }
        }
    }

    @discardableResult
    func run(_ scene: Scene, bpm: Double = 76, fps: Int = 20, light: Double = 1,
             seconds: Int = 11) -> VideoPulse.Reading? {
        estimator.reset()
        var final: VideoPulse.Reading?, seen = 0
        for i in 0...(fps * seconds) {
            if fps >= 15 && i % 19 == 12 { continue }
            let t = (Double(i) + 0.14 * noise()) / Double(fps)
            draw(t, bpm, scene, light)
            let pose = scene == .shake && i % 3 == 1 ? face.moved(by: .init(7,0)) : face
            final = estimator.update(pixels, face: pose, time: 5_000 + t)
            if let reading = final {
                precondition(t >= 8 && fps >= 10, "Rate without sufficient observations")
                precondition(scene == .pulse || scene == .blink || scene == .stopped,
                             "False lock in \(scene)")
                precondition(abs(reading.bpm - bpm) <= 2, "Expected \(bpm), got \(reading.bpm)")
                precondition((0.24...1).contains(reading.confidence))
                seen += 1
            }
        }
        if fps >= 10 && (scene == .pulse || scene == .blink || scene == .stopped) {
            precondition(seen >= fps, "Too little coverage for \(scene) at \(bpm)")
        }
        return final
    }
    run(.noise)
    run(.lamp)
    run(.clipped)
    run(.disagreement)
    run(.opposite)
    run(.shake)
    run(.pulse, fps: 7)
    let stopped = run(.stopped, seconds: 14)
    precondition(stopped == nil)
    run(.blink, bpm: 63, fps: 15, light: 0.45)
    run(.pulse, bpm: 48, fps: 12)
    run(.pulse, bpm: 128.5, fps: 30, light: 1.32)
    let reading = run(.pulse)!
    let t = reading.time
    let glow = (0...75).map { reading.intensity(at: t + Double($0) / 100) }
    precondition(glow.max()! - glow.min()! > 0.2)
    precondition([t - 1, t + 1, Double.nan, .infinity].allSatisfy { reading.intensity(at: $0) == 0 })
    let invalid = face.moved(by: .init(.nan, 0))
    let broken = estimator.update(pixels, face: invalid, time: 5011.1)
    precondition(broken == nil)
    for _ in 0..<220 {
        let duplicate = estimator.update(pixels, face: face, time: 5012)
        precondition(duplicate == nil)
    }
    run(.pulse)
    let gap = estimator.update(pixels, face: face, time: 5012)
    precondition(gap == nil)
    run(.pulse)
    let lost = estimator.update(pixels, face: nil, time: 5011.1)
    let reacquired = estimator.update(pixels, face: face, time: 5011.2)
    precondition(lost == nil && reacquired == nil)
    print("Video pulse checks passed (synthetic BGRA)")
}

#if VIDEO_PULSE_CHECKS
@main enum VideoPulseChecks {
    static func main() { checkVideoPulse() }
}
#endif

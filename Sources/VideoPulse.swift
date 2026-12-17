import CoreVideo
import Foundation
import simd

/// Experimental, opt-in face pulse *rate*. A cadence for a subtle light,
/// never an observed beat, beat interval, or source of HRV.
struct VideoPulse {
    struct Reading {
        let bpm, confidence, time: Double
        fileprivate let phase: Double

        /// Evaluate on the same monotonic clock as the capture timestamp.
        func intensity(at now: Double) -> Float {
            let age = now - time
            guard age >= 0, age < 1 else { return 0 }
            let wave = 0.5 + 0.5 * cos(phase + age * bpm * .pi / 30)
            let freshness = min(1, (1 - age) / 0.45)
            return Float(confidence * freshness * wave * wave * wave)
        }
    }

    private typealias RGB = SIMD3<Double>
    private typealias Point = SIMD2<Float>
    private struct Sample {
        let time: Double
        let a, b: RGB
        let left, right: Point
    }

    private var samples: [Sample] = []
    private var lastAnalysis: Double?
    private var candidate, current: Reading?
    private static let seconds = 8.0
    private static let cadence = 20
    private static let count = Int(seconds) * cadence

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
        lastAnalysis = nil
        candidate = nil
        current = nil
    }

    /// Pass the unsmoothed face from this BGRA frame, nil on ambiguity.
    /// No pixel buffer or landmark set survives the call.
    mutating func update(_ pixels: CVPixelBuffer, face: FaceFit?, time: Double) -> Reading? {
        guard time.isFinite, let face, abs(face.yaw) < 0.45, abs(face.pitch) < 0.42,
              let sample = Self.measure(pixels, face, time) else {
            reset()
            return nil
        }
        let span = simd_distance(sample.left, sample.right)
        if let prev = samples.last {
            let dt = time - prev.time
            if dt == 0 { return current }
            let drift = max(simd_distance(prev.left, sample.left), simd_distance(prev.right, sample.right))
            let light = max(abs(sample.a / prev.a - 1).max(), abs(sample.b / prev.b - 1).max())
            if dt < 0 || dt > 0.22 || drift > 0.09 * span || light > 0.09 {
                reset()
            } else if dt < 1.0 / 65 {
                return current
            }
        }
        samples.append(sample)
        // Retain one extra point for interpolation at the window boundary.
        while samples.count > 1 && samples[1].time <= time - Self.seconds { samples.removeFirst() }
        guard let first = samples.first, time - first.time >= Self.seconds,
              samples.count >= 1 + 10 * Int(Self.seconds) else { return nil }
        if let lastAnalysis, time - lastAnalysis < 0.40 { return current }
        lastAnalysis = time
        let steady = samples.allSatisfy {
            max(simd_distance($0.left, sample.left), simd_distance($0.right, sample.right)) < 0.28 * span
        }
        guard steady, let estimate = estimate(at: time) else {
            candidate = nil
            current = nil
            return nil
        }
        // Require agreement on successive windows before starting or relocking.
        defer { candidate = estimate }
        guard let previous = candidate, time - previous.time < 0.70,
              abs(previous.bpm - estimate.bpm) <= 5 else {
            current = nil
            return nil
        }
        let old = current ?? previous
        let predicted = old.phase + old.bpm * (time - old.time) * .pi / 30
        let delta = estimate.phase - predicted
        let smoothed = predicted + 0.4 * atan2(sin(delta), cos(delta))
        current = Reading(bpm: 0.5 * (old.bpm + estimate.bpm),
                          confidence: estimate.confidence, time: time,
                          phase: smoothed.remainder(dividingBy: 2 * .pi))
        return current
    }

    /// Sample separately below each eye, following the eye line through roll.
    /// Clipping and exposure gates use no fixed skin-hue ranges.
    private static func measure(_ pixels: CVPixelBuffer, _ face: FaceFit, _ time: Double) -> Sample? {
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let axis = face.leftEye - face.rightEye
        let span = simd_length(axis)
        guard span >= 32, span <= Float(width), axis.x > span * 0.85,
              [face.leftEye, face.rightEye].allSatisfy({
                  $0.x >= 0 && $0.x < Float(width) && $0.y >= 0 && $0.y < Float(height)
              }),
              CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(pixels, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let row = CVPixelBufferGetBytesPerRow(pixels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let xRadius = Int(0.18 * span), yRadius = Int(0.13 * span)
        let step = max(1, Int(span / 96))
        func mean(under eye: Point) -> RGB? {
            let p = eye + 0.41 * Point(-axis.y, axis.x)
            let x = Int(p.x), y = Int(p.y)
            guard x >= xRadius, y >= yRadius, x+xRadius < width, y+yRadius < height else { return nil }
            var sum = SIMD3<Int32>.zero
            var count = 0, total = 0
            for v in stride(from: y-yRadius, through: y+yRadius, by: step) {
                for u in stride(from: x-xRadius, through: x+xRadius, by: step) {
                    total += 1
                    let i = v * row + u * 4
                    let b = bytes[i], g = bytes[i+1], r = bytes[i+2]
                    guard min(r, g, b) > 4, max(r, g, b) < 251 else { continue }
                    sum &+= SIMD3(Int32(r), Int32(g), Int32(b))
                    count += 1
                }
            }
            guard count >= 72, count * 4 >= total * 3 else { return nil }
            let rgb = RGB(sum) / Double(count)
            return rgb.y >= 18 ? rgb : nil
        }
        guard let a = mean(under: face.leftEye), let b = mean(under: face.rightEye) else { return nil }
        return Sample(time: time, a: a, b: b, left: face.leftEye, right: face.rightEye)
    }

    private func estimate(at time: Double) -> Reading? {
        // Camera and Vision cadence vary. Interpolate by capture time, never by
        // frame index, and only across gaps already checked by update().
        var a: [RGB] = [], b: [RGB] = []
        var i = 1
        for k in 0..<Self.count {
            let t = time - Double(Self.count - 1 - k) / Double(Self.cadence)
            while i < samples.count - 1 && samples[i].time < t { i += 1 }
            let lo = samples[i-1], hi = samples[i]
            let f = (t - lo.time) / (hi.time - lo.time)
            a.append(lo.a + f * (hi.a - lo.a))
            b.append(lo.b + f * (hi.b - lo.b))
        }
        guard let left = Self.peak(a), let right = Self.peak(b),
              abs(left.bpm - right.bpm) <= 4 else { return nil }
        // Compare phases at window center so that a small rate disagreement
        // doesn't masquerade as a phase shift accumulated across the window.
        let bpm = (left.bpm + right.bpm) / 2
        let delta = left.phase - right.phase
        guard cos(delta) > 0.60 else { return nil }
        let center = right.phase + atan2(sin(delta), cos(delta)) / 2
        let age = Double(Self.count - 1) / (2 * Double(Self.cadence))
        return Reading(bpm: bpm, confidence: min(left.confidence, right.confidence),
                       time: time, phase: center + age * bpm * .pi / 30)
    }

    /// Adapted from Wang et al., POS (2017), Algorithm 1. Local temporal
    /// normalization followed by two chrominance projections and overlap-add.
    private static func pos(_ data: [RGB]) -> [Double] {
        let length = 32  // 1.6 seconds at 20 Hz
        var signal = [Double](repeating: 0, count: count)
        var weights = signal
        for start in stride(from: 0, through: count - length, by: 4) {
            let range = start..<(start + length)
            let mean = data[range].reduce(RGB.zero, +) / Double(length)
            var power = SIMD2<Double>.zero
            var axes: [SIMD2<Double>] = []
            for i in range {
                let x = data[i] / mean
                let v = SIMD2(x.y - x.z, x.y + x.z - 2 * x.x)
                power += v * v
                axes.append(v)
            }
            // Bound the gain when the second projection is nearly flat.
            let gain = min(4, sqrt(power.x / max(1e-12, power.y)))
            for (i, v) in zip(range, axes) {
                signal[i] -= v.x + gain * v.y
                weights[i] += 1
            }
        }
        return zip(signal, weights).map(/)
    }

    private struct Peak {
        let bpm, confidence, phase: Double
    }

    private static func peak(_ data: [RGB]) -> Peak? {
        let signal = pos(data)
        let energy = signal.reduce(0) { $0 + $1 * $1 }
        let rms = sqrt(energy / Double(count))
        guard rms > 0.00035, rms < 0.035 else { return nil }
        let mid = Double(count - 1) / 2
        // Short, oversampled DFT. Recur the phasor instead of evaluating
        // trigonometric functions for every sample of every frequency.
        func coefficient(_ bpm: Int, _ values: [Double], from start: Int = 0) -> SIMD2<Double> {
            let angle = Double(bpm) * .pi / (30 * Double(cadence))
            let step = SIMD2(cos(angle), -sin(angle))
            let offset = (mid - Double(start)) * angle
            var v = SIMD2(cos(offset), sin(offset)), sum = SIMD2<Double>.zero
            for sample in values[start...] {
                sum += sample * v
                v = v.x * step + v.y * SIMD2(-step.y, step.x)
            }
            return sum
        }
        // Search outside the accepted band too. Reject a sidelobe of a
        // stronger out-of-band signal instead of pinning to a boundary.
        let spectrum = (32...190).map { bpm in (bpm, simd_length_squared(coefficient(bpm, signal))) }
        guard let best = spectrum.max(by: { $0.1 < $1.1 }), (45...165).contains(best.0) else { return nil }
        let fraction = 2 * best.1 / (Double(count) * energy)
        let rival = spectrum.filter { abs($0.0 - best.0) > 10 }.map { $0.1 }.max() ?? 0
        guard fraction >= 0.24, best.1 > 2.5 * rival else { return nil }
        let phasor = coefficient(best.0, signal)
        let recent = coefficient(best.0, signal, from: count - 2 * cadence)
        // Demand energy at this frequency in the last two seconds as well.
        guard simd_dot(recent, phasor) > 0.085 * best.1 else { return nil }
        // Large brightness oscillations at the candidate frequency make a
        // screen reflection or auto-exposure loop more likely.
        let brightness = data.map { $0.sum() }
        let mean = brightness.reduce(0, +) / Double(count)
        let ambient = coefficient(best.0, brightness.map { $0 / mean - 1 })
        guard simd_length_squared(ambient) < 4 * best.1 else { return nil }
        return Peak(bpm: Double(best.0), confidence: min(1, fraction),
                    phase: atan2(phasor.y, phasor.x))
    }
}

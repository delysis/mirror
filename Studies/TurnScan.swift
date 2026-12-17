// Run with swift Studies/TurnScan.swift. Synthetic geometry only.
// Each synchronized camera observes one horizontal elliptical torso section
// under weak perspective. A separate vertical baseline supplies pixels per
// shoulder span. A noisy yaw cue supplies direction. No pitch, roll or delay.
import Foundation

let rad = Double.pi / 180
struct Model {
    let width, depth, angle: Double  // shoulder spans, shoulder spans, signed degrees

    func extent(_ yaw: Double, phone: Bool) -> Double {
        let a = (yaw + (phone ? angle : 0)) * rad
        return hypot(width * cos(a), depth * sin(a))
    }
}

struct Sample {
    let yaw: Double
    let phone: Bool
    let extent: Double
}

func capture(_ truth: Model, moving: Bool) -> [Sample] {
    var seed: UInt64 = 42
    func noise() -> Double {
        seed = seed &* 6364136223846793005 &+ 1
        return Double(seed >> 32) / Double(UInt32.max) * 2 - 1
    }
    var samples = [Sample]()
    for i in 0...80 {
        let yaw = moving ? Double(i - 40) * 1.75 : 0
        let observed = yaw + noise() * (moving ? 2 : 0) // neutral faces the Mac
        for phone in [false, true] {
            let scale = (phone ? 147.0 : 286.0) * (1 + 0.15 * sin(0.08 * Double(i) + (phone ? 1 : 0)))
            let baseline = scale * (1 + 0.01 * noise())
            var pixels = scale * truth.extent(yaw, phone: phone) + 1.5 * noise()
            if (i + (phone ? 8 : 0)) % 17 == 0 { pixels *= 1.30 } // arm in outline
            samples.append(Sample(yaw: observed, phone: phone, extent: pixels / baseline))
        }
    }
    return samples
}

// Given the camera separation, squared extent is linear in squared width
// and depth. Reweight the residuals for Huber loss to limit occlusion bias.
func fit(_ samples: [Sample], angle: Double) -> (model: Model, loss: Double) {
    let rows = samples.map { s -> (Double, Double, Double) in
        let c = cos((s.yaw + (s.phone ? angle : 0)) * rad)
        return (c * c, 1 - c * c, s.extent * s.extent)
    }
    let delta = 0.04
    var x = 1.0, y = 1.0
    for step in 0..<8 {
        var aa = 0.0, ab = 0.0, bb = 0.0, az = 0.0, bz = 0.0
        for (a, b, z) in rows {
            let r = abs(a * x + b * y - z)
            let w = step == 0 || r <= delta ? 1 : delta / r
            aa += w * a * a
            ab += w * a * b
            bb += w * b * b
            az += w * a * z
            bz += w * b * z
        }
        let det = aa * bb - ab * ab
        precondition(det > 1e-8)
        x = (az * bb - bz * ab) / det
        y = (bz * aa - az * ab) / det
    }
    precondition(x > 0 && y > 0)
    var loss = 0.0
    for (a, b, z) in rows {
        let r = abs(a * x + b * y - z)
        loss += r <= delta ? r * r / 2 : delta * (r - delta / 2)
    }
    return (Model(width: sqrt(x), depth: sqrt(y), angle: angle), loss)
}

// Compare predicted extent to noiseless geometry at 28 unseen poses.
// True yaw at evaluation isolates the camera and shape errors.
func heldOut(_ estimate: Model, _ truth: Model) -> Double {
    var error = 0.0
    for i in 0..<28 {
        let yaw = Double(i) * 5 - 67.4
        for phone in [false, true] {
            error += abs(estimate.extent(yaw, phone: phone) / truth.extent(yaw, phone: phone) - 1)
        }
    }
    return 100 * error / 56
}

print("Synthetic paired views • 81 training pairs each • 28 held-out pairs")
for separation in [65.0, 80.0, -65.0, -80.0] {
    let sign = separation > 0 ? 1.0 : -1.0
    let truth = Model(width: 1.10, depth: 0.66, angle: separation)
    let still = capture(truth, moving: false)
    let turn = capture(truth, moving: true)
    // A perfectly square setup and an oblique setup fit the same neutral
    // pairs equally well by changing depth. Taking more such pairs cannot
    // separate those two unknowns. Compare the default square assumption.
    let square = fit(still, angle: sign * 90)
    let oblique = fit(still, angle: sign * 65)
    precondition(abs(square.loss - oblique.loss) < 1e-9)
    let best = (200...400).map { fit(turn, angle: sign * Double($0) / 4) }
        .min { $0.loss < $1.loss }!.model
    let before = heldOut(square.model, truth), after = heldOut(best, truth)
    print(String(format: "%+.0f° • neutral equal-loss depths %.3f / %.3f • turn %+.2f° W %.3f D %.3f • held-out mean absolute width error %.2f%% → %.2f%%",
                 separation, square.model.depth, oblique.model.depth,
                 best.angle, best.width, best.depth, before, after))
    precondition(abs(best.angle - separation) < 2 && abs(best.depth / truth.depth - 1) < 0.02)
    precondition(after < before && after < 1)
}

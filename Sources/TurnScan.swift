import Foundation
import simd

/// Optional upright sweep after a paired neutral scan. Estimates one camera
/// separation and one torso envelope from both streams. Only normalized
/// measurements enter the sweep, never frames, masks or the live fitted rig.
struct TurnScan {
    private let shape: ScanShape
    private let offset: Float
    private static let rows = 8...24
    private static let minimum = 4
    private var bins = Array(repeating: [Pair](), count: 7)
    private var start: Double?
    private var lastMac = -Double.infinity, lastPhone = -Double.infinity
    private var returned: (start: Double, last: Double, count: Int)?
    private var done = false
    private(set) var failed = false

    init(shape: ScanShape, offset: Float) {
        self.shape = shape
        self.offset = offset
        failed = !shape.valid || !(1...2.2).contains(shape.torsoLength ?? 0)
            || !(0.98...2.16).contains(abs(offset))
    }

    private var left: Bool { bins[0...2].allSatisfy { $0.count >= Self.minimum } }
    private var right: Bool { bins[4...6].allSatisfy { $0.count >= Self.minimum } }
    var stage: String {
        if left && right { return "Return" }
        return left || right ? "Reverse" : "Turn"
    }
    var progress: Double {
        if done { return 1 }
        let count = bins.reduce(0) { $0 + min(Self.minimum, $1.count) }
        return Double(count) / Double(8 * Self.minimum)
    }

    private struct View {
        let x: Float
        let widths: [Float]

        init?(_ frame: PoseFrame, ratio: Float, hips: Float?) {
            let size = V2(Float(frame.width), Float(frame.height))
            func point(_ key: String) -> V2? {
                guard let p = frame.joints[key], p.confidence >= 0.30,
                      (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
                return V2(Float(p.x), Float(p.y)) * size
            }
            guard let l = point("left_shoulder"), let r = point("right_shoulder"),
                  let a = point("left_hip"), let b = point("right_hip") else { return nil }
            let center = (l + r) / 2
            let trunk = (a + b) / 2 - center
            let span = simd_length(trunk) / ratio
            guard span >= 64, trunk.y > 0.95 * simd_length(trunk) else { return nil }
            let down = unit(trunk), across = -perpendicular(down)
            let baseline = simd_dot(l - r, across) / span
            guard abs(baseline) < 1.32, abs(simd_dot(l - r, down)) < 0.22 * span else { return nil }
            // Body turns only. A shoulder twist relative to the pelvis
            // means different rows no longer share the same yaw.
            if let hips, abs(simd_dot(a - b, across) / (span * hips) - baseline) > 0.31 { return nil }
            x = baseline
            widths = Silhouette.read(frame.mask, size: size) { mask in
                guard let mask else { return [] }
                var bands = [Float](repeating: 0, count: 33)
                for i in TurnScan.rows {
                    let p = center + trunk * (Float(i * 25 - 105) / 503)
                    guard let u = mask.edge(from: p, along: -across * span, limit: 1.05),
                          let v = mask.edge(from: p, along: across * span, limit: 1.05),
                          abs(u - v) < 0.48, (0.27...1.48).contains(u + v) else { continue }
                    bands[i] = u + v
                }
                return bands
            }
            guard widths.filter({ $0 > 0 }).count >= 6 else { return nil }
        }
    }

    private struct Pair {
        let mac, phone: View
        // Signed projections of a rotating baseline: x and x cos φ − z sin φ.
        func axis(_ angle: Float) -> V2 {
            V2(mac.x, (mac.x * cos(angle) - phone.x) / sin(angle))
        }
    }

    mutating func observe(_ mac: PoseFrame, _ phone: PoseFrame) -> (shape: ScanShape, offset: Float)? {
        guard !failed, !done, let ratio = shape.torsoLength else { return nil }
        let t = mac.time
        if start == nil, t.isFinite { start = t }
        guard t.isFinite, t - (start ?? t) <= 30, mac.personCount <= 1, phone.personCount <= 1 else {
            failed = true
            bins = Array(repeating: [], count: 7)
            return nil
        }
        guard mac.personCount == 1, phone.personCount == 1, abs(t - phone.time) <= 0.10,
              t - lastMac >= 0.045, phone.time > lastPhone else { return nil }
        lastMac = t
        lastPhone = phone.time
        guard let a = View(mac, ratio: ratio, hips: shape.hipSpan),
              let b = View(phone, ratio: ratio, hips: shape.hipSpan) else { return nil }
        let pair = Pair(mac: a, phone: b)
        let axis = pair.axis(offset)
        let yaw = atan2(axis.y, axis.x)
        guard (0.70...1.30).contains(simd_length(axis)), abs(yaw) < 1.33 else { return nil }
        // Balance angular coverage. Extra time standing still cannot
        // outweigh a sparse turn, or complete the sweep on its own.
        let zone = abs(yaw) < 0.21 ? 0 : abs(yaw) < 0.41 ? 1 : abs(yaw) < 0.61 ? 2 : 3
        let bin = 3 + (yaw >= 0 ? zone : -zone)
        if bins[bin].count < 16 { bins[bin].append(pair) }
        guard left, right, abs(yaw) < 0.26 else { returned = nil; return nil }
        if let rest = returned, t - rest.last < 0.30 {
            returned = (rest.start, t, rest.count + 1)
        } else { returned = (t, t, 1) }
        guard bins[3].count >= Self.minimum, let rest = returned,
              rest.count >= 4, t - rest.start >= 0.32 else { return nil }
        let result = solve()
        failed = result == nil
        done = !failed
        bins = Array(repeating: [], count: 7)
        return result
    }

    // At the correct camera separation, the recovered shoulder baseline
    // has constant length throughout a turn. Use its median as the reference
    // to tolerate a shared bias in shoulder detection or the torso ratio.
    private func separation(_ train: [Pair], _ test: [Pair]) -> Float? {
        func error(_ angle: Float, _ frames: [Pair]) -> Float {
            let radii = frames.map { simd_length($0.axis(angle)) }.sorted()
            let center = radii[radii.count / 2]
            return radii.reduce(0) { $0 + min(0.12, abs($1 / center - 1)) } / Float(radii.count)
        }
        var best = offset, loss = error(offset, train)
        for i in -30...30 {
            let angle = offset + Float(i) * (.pi / 360)
            guard (1.0...2.14).contains(abs(angle)) else { continue }
            let candidate = error(angle, train)
            if candidate < loss { best = angle; loss = candidate }
        }
        let before = error(offset, test), after = error(best, test)
        if after < 0.075, after + 0.003 < 0.90 * before { return best }
        return before < 0.075 ? offset : nil
    }

    private struct Cut {
        let widths, weight: V2
        init(_ pair: Pair, _ index: Int, _ angle: Float) {
            widths = V2(pair.mac.widths[index], pair.phone.widths[index])
            let v = unit(pair.axis(angle))
            let x = V2(v.x, v.x * cos(angle) - v.y * sin(angle))
            weight = x * x
        }
        func residual(_ squared: V2) -> V2 {
            weight * squared.x + (1 - weight) * squared.y - widths * widths
        }
    }

    // An upright ellipse has squared extent W² cos² θ + D² sin² θ.
    // Robust least squares limits the influence of a merged sleeve or hand.
    private func fit(_ cuts: [Cut], _ prior: V2) -> V2? {
        var squared = prior * prior
        for _ in 0..<5 {
            var aa: Float = 0, ab: Float = 0, bb: Float = 0, ay: Float = 0, by: Float = 0
            for cut in cuts {
                let residual = simd_abs(cut.residual(squared))
                for j in 0...1 {
                    let a = cut.weight[j], b = 1 - a
                    let y = cut.widths[j] * cut.widths[j]
                    let w = 0.05 / max(0.05, residual[j])
                    aa += w*a*a; ab += w*a*b; bb += w*b*b
                    ay += w*a*y; by += w*b*y
                }
            }
            let det = aa*bb - ab*ab
            guard det > 0.12 * aa * bb, det > 1 else { return nil }
            squared = V2(ay*bb - by*ab, by*aa - ay*ab) / det
            guard squared.x > 0, squared.y > 0 else { return nil }
        }
        let result = V2(sqrt(squared.x), sqrt(squared.y))
        guard simd_reduce_max(simd_abs(result / prior - 1)) < 0.23 else { return nil }
        return result
    }

    private func solve() -> (ScanShape, Float)? {
        var train = [Pair](), test = [Pair]()
        for bin in bins {
            for (i, pair) in bin.enumerated() {
                if i % 4 == 2 { test.append(pair) } else { train.append(pair) }
            }
        }
        guard let angle = separation(train, test) else { return nil }
        var bands = shape.bands
        var supported = 0
        var before: Float = 0, after: Float = 0
        for i in Self.rows {
            let old = V2(bands[i].z, bands[i].w)
            guard old.x > 0, old.y > 0 else { continue }
            func cuts(_ frames: [Pair], _ separation: Float) -> [Cut] {
                frames.compactMap { pair in
                    let cut = Cut(pair, i, separation)
                    return min(cut.widths.x, cut.widths.y) > 0 ? cut : nil
                }
            }
            let held = cuts(test, angle)
            guard held.count >= 5 else { continue }
            func error(_ held: [Cut], _ dimensions: V2) -> Float {
                let squared = dimensions * dimensions
                return held.reduce(Float.zero) { sum, cut in
                    let e = simd_abs(cut.residual(squared))
                    return sum + min(e.x, 0.24) + min(e.y, 0.24)
                } / Float(2 * held.count)
            }
            let baseline = error(held, old)
            before += angle == offset ? baseline : error(cuts(test, offset), old)
            after += baseline
            let training = cuts(train, angle)
            guard training.count >= 15, let next = fit(training, old) else { continue }
            let loss = error(held, next)
            guard loss < 0.10 else { continue }
            supported += 1
            guard loss + 0.002 < baseline else { continue }
            after += loss - baseline
            let change = next / old - 1
            bands[i].x = clipped(bands[i].x * (1 + 0.57 * change.x), 0.82, 1.23)
            bands[i].y = clipped(bands[i].y * (1 + 0.62 * change.y), 0.80, 1.25)
            bands[i].z = next.x
            bands[i].w = next.y
        }
        // A better shoulder baseline must also agree with the silhouette.
        guard supported >= 6, after <= before else { return nil }
        func breadth(_ range: ClosedRange<Int>, _ prior: Float?) -> Float? {
            guard range.contains(where: { bands[$0].z != shape.bands[$0].z }) else { return prior }
            let values = range.map { bands[$0].z }.filter { $0 > 0 }.sorted()
            let n = values.count
            return (values[(n - 1)/2] + values[n/2]) / 2
        }
        let result = ScanShape(bands: bands, limbs: shape.limbs, frontViews: shape.frontViews,
            sideViews: shape.sideViews, headWidth: shape.headWidth, headHeight: shape.headHeight,
            headDepth: shape.headDepth, neckWidth: shape.neckWidth, shoulderWidth: shape.shoulderWidth,
            chestWidth: breadth(8...12, shape.chestWidth), waistWidth: breadth(15...19, shape.waistWidth),
            hipWidth: breadth(22...26, shape.hipWidth), torsoLength: shape.torsoLength, hipSpan: shape.hipSpan)
        return result.valid ? (result, angle) : nil
    }
}

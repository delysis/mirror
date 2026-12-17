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
    private var bridged = Array(repeating: 0, count: 7)
    private var measured: (time: Double, mac: V2, phone: V2)?
    private var start: Double?
    private var lastMac = -Double.infinity, lastPhone = -Double.infinity
    private var returned: (start: Double, last: Double, count: Int)?
    private var done = false
    private(set) var failed = false
    private(set) var coverage = Array(repeating: 0.0, count: 7)
    private(set) var yaw: Float?
    private(set) var issue: String?
    private var rejected = [String: Int]()
    private var accepted = 0

    init(shape: ScanShape, offset: Float) {
        self.shape = shape
        self.offset = offset
        if !shape.valid || !(1...2.2).contains(shape.torsoLength ?? 0) { issue = "Geometry" }
        else if !(0.98...2.16).contains(abs(offset)) { issue = "Alignment" }
        failed = issue != nil
    }

    private var left: Bool { coverage[0...2].allSatisfy { $0 == 1 } }
    private var right: Bool { coverage[4...6].allSatisfy { $0 == 1 } }
    var stage: String {
        if left && right { return "Return" }
        return left || right ? "Reverse" : "Turn"
    }
    var progress: Double {
        if done { return 1 }
        return coverage.reduce(0, +) / 8
    }

    private mutating func reject(_ reason: String, final: Bool = false) {
        issue = reason
        if final {
            failed = true
            bins.removeAll()
        } else {
            rejected[reason, default: 0] += 1
        }
    }

    private enum Fault: String, Error {
        case shoulders = "Shoulders", hips = "Hips", distance = "Distance", upright = "Upright"
        case twist = "Twist", outline = "Outline"
    }

    private struct View {
        let x: Float
        let widths: [Float]
        let shaft: V2
        let partial: Bool

        init(_ frame: PoseFrame, ratio: Float, hips: Float?, previous: V2?) throws(Fault) {
            let size = V2(Float(frame.width), Float(frame.height))
            func point(_ key: String) -> V2? {
                guard let p = frame.joints[key], p.confidence >= 0.30,
                      (0...1).contains(p.x), (0...1).contains(p.y) else { return nil }
                return V2(Float(p.x), Float(p.y)) * size
            }
            guard let l = point("left_shoulder"), let r = point("right_shoulder") else { throw .shoulders }
            let center = (l + r) / 2
            let a = point("left_hip"), b = point("right_hip")
            let trunk: V2
            if let a, let b {
                trunk = (a + b) / 2 - center
            } else {
                // In profile the two hip joints can overlap. Under the
                // upright turn assumption their signed separation is the
                // projected shoulder line times the scanned spacing ratio.
                let key = a == nil ? "right_hip" : "left_hip"
                guard let hip = a ?? b, (frame.joints[key]?.confidence ?? 0) >= 0.45,
                      let hips, let previous else { throw .hips }
                let prior = previous * size
                let span = simd_length(prior) / ratio
                trunk = hip - center - (l - r) * (a == nil ? -0.5 : 0.5) * hips
                guard simd_length(l - r) < 0.40 * span,
                      simd_distance(prior, trunk) < 0.10 * span else { throw .hips }
            }
            shaft = trunk / size
            partial = a == nil || b == nil
            let span = simd_length(trunk) / ratio
            guard span >= 64 else { throw .distance }
            guard trunk.y > 0.95 * simd_length(trunk) else { throw .upright }
            let down = unit(trunk), across = -perpendicular(down)
            let baseline = simd_dot(l - r, across) / span
            guard abs(baseline) < 1.32, abs(simd_dot(l - r, down)) < 0.22 * span else { throw .shoulders }
            // Body turns only. A shoulder twist relative to the pelvis
            // means different rows no longer share the same yaw.
            if let a, let b, let hips, abs(simd_dot(a - b, across) / (span * hips) - baseline) > 0.31 { throw .twist }
            x = baseline
            widths = Silhouette.read(frame.mask, size: size) { mask in
                guard let mask else { return [] }
                if a == nil || b == nil {
                    let pelvis = center + trunk
                    guard mask.inside(pelvis + down * (0.10 * span)) == true,
                          mask.edge(from: pelvis, along: across * span, limit: 0.85) != nil,
                          mask.edge(from: pelvis, along: -across * span, limit: 0.85) != nil else { return [] }
                }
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
            guard widths.filter({ $0 > 0 }).count >= 6 else { throw .outline }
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
        if mac.personCount > 1 || phone.personCount > 1 { reject("Multiple", final: true); return nil }
        if t.isFinite, t - (start ?? t) > 30 {
            var reason = accepted == 0 ? "Timeout" : left && right ? "Return" : "Coverage"
            if let top = rejected.max(by: { $0.value < $1.value }), top.value >= max(4, accepted / 2) {
                reason = top.key
            }
            reject(reason, final: true)
            return nil
        }
        guard abs(t - phone.time) <= 0.10 else { reject("Timing"); return nil }
        // The faster camera can deliver multiple callbacks for one pair.
        // Keep the last actual observation rather than flashing an error.
        guard t - lastMac >= 0.045, phone.time > lastPhone else { return nil }
        lastMac = t
        lastPhone = phone.time
        guard mac.personCount == 1, phone.personCount == 1 else { measured = nil; reject("Frame"); return nil }
        let pair: Pair
        do {
            let prior = measured.flatMap { t - $0.time < 0.4 ? $0 : nil }
            let a = try View(mac, ratio: ratio, hips: shape.hipSpan, previous: prior?.mac)
            let b = try View(phone, ratio: ratio, hips: shape.hipSpan, previous: prior?.phone)
            if a.partial || b.partial {
                let other = a.partial ? b : a
                guard !other.partial, abs(other.x) > 0.62 else { reject("Hips"); return nil }
            }
            pair = Pair(mac: a, phone: b)
        } catch {
            reject(error.rawValue)
            return nil
        }
        let axis = pair.axis(offset)
        let yaw = atan2(axis.y, axis.x)
        guard (0.70...1.30).contains(simd_length(axis)) else { reject("Alignment"); return nil }
        guard abs(yaw) < 1.33 else { reject("Turn"); return nil }
        self.yaw = yaw
        issue = nil
        accepted += 1
        // Balance angular coverage. Extra time standing still cannot
        // outweigh a sparse turn, or complete the sweep on its own.
        let zone = abs(yaw) < 0.21 ? 0 : abs(yaw) < 0.41 ? 1 : abs(yaw) < 0.61 ? 2 : 3
        let bin = 3 + (yaw >= 0 ? zone : -zone)
        // Both shoulder lines support angular coverage. A bridged hip
        // cannot refresh its own reference or enter the camera/shape fit.
        // Each angle still needs a measured training and validation pair.
        if pair.mac.partial || pair.phone.partial {
            bridged[bin] = min(Self.minimum / 2, bridged[bin] + 1)
        } else {
            measured = (t, pair.mac.shaft, pair.phone.shaft)
            if bins[bin].count < 16 { bins[bin].append(pair) }
        }
        coverage[bin] = min(1, Double(bins[bin].count + bridged[bin]) / Double(Self.minimum))
        guard left, right, abs(yaw) < 0.26 else { returned = nil; return nil }
        if let rest = returned, t - rest.last < 0.30 {
            returned = (rest.start, t, rest.count + 1)
        } else { returned = (t, t, 1) }
        guard coverage[3] == 1, !pair.mac.partial, !pair.phone.partial, let rest = returned,
              rest.count >= 4, t - rest.start >= 0.32 else { return nil }
        var reason = "Alignment"
        guard let result = solve(reason: &reason) else {
            reject(reason, final: true)
            return nil
        }
        done = true
        bins.removeAll()
        return result
    }

    // At the correct camera separation, the recovered shoulder baseline
    // has constant length throughout a turn. Use its median as the reference
    // to tolerate a shared bias in shoulder detection or the torso ratio.
    private func separations(_ train: [Pair], _ test: [Pair]) -> [Float] {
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
        var options = [Float]()
        if after < 0.075, after + 0.003 < 0.90 * before { options.append(best) }
        if before < 0.075 { options.append(offset) }
        return options
    }

    private struct Cut {
        let width, weight: Float
        func residual(_ squared: V2) -> Float {
            weight * squared.x + (1 - weight) * squared.y - width * width
        }
    }

    // Use both baselines for heading. Each visible contour is an independent
    // measurement at that heading. A hidden flank in one camera must not
    // erase the other camera's section from training or validation.
    private func cuts(_ frames: [Pair], _ index: Int, _ angle: Float) -> [Cut] {
        var samples = [Cut]()
        for pair in frames {
            let v = unit(pair.axis(angle))
            let x = v.x * cos(angle) - v.y * sin(angle)
            let a = pair.mac.widths[index], b = pair.phone.widths[index]
            if a > 0 { samples.append(Cut(width: a, weight: v.x * v.x)) }
            if b > 0 { samples.append(Cut(width: b, weight: x * x)) }
        }
        return samples
    }

    // An upright ellipse has squared extent W² cos² θ + D² sin² θ.
    // Robust least squares limits the influence of a merged sleeve or hand.
    private func fit(_ cuts: [Cut], _ prior: V2) -> V2? {
        var squared = prior * prior
        for iteration in 0..<6 {
            var aa: Float = 0, ab: Float = 0, bb: Float = 0, ay: Float = 0, by: Float = 0
            for cut in cuts {
                let residual = abs(cut.residual(squared))
                let a = cut.weight, b = 1 - a
                let y = cut.width * cut.width
                // Begin with Huber weights so a biased prior can recover.
                // Reduce the influence of persistent sleeve outliers after
                // the ellipse has had a chance to move away from the prior.
                let h = 0.07 / max(0.07, residual)
                let w = iteration < 3 ? h : h * h
                aa += w*a*a; ab += w*a*b; bb += w*b*b
                ay += w*a*y; by += w*b*y
            }
            let det = aa*bb - ab*ab
            guard det > 0.12 * aa * bb, det > 1 else { return nil }
            squared = V2(ay*bb - by*ab, by*aa - ay*ab) / det
            guard squared.x > 0, squared.y > 0 else { return nil }
        }
        let inliers = cuts.filter { abs($0.residual(squared)) < 0.13 }
        guard inliers.count >= max(12, (cuts.count * 3) / 5) else { return nil }
        let result = V2(sqrt(squared.x), sqrt(squared.y))
        guard simd_reduce_max(simd_abs(result / prior - 1)) < 0.23 else { return nil }
        return result
    }

    private func solve(reason: inout String) -> (ScanShape, Float)? {
        var train = [Pair](), test = [Pair]()
        for (index, bin) in bins.enumerated() {
            guard bin.count >= 2 else { reason = "Coverage"; return nil }
            let held = index % min(4, bin.count)
            for (i, pair) in bin.enumerated() {
                if i % 4 == held { test.append(pair) } else { train.append(pair) }
            }
        }
        // A new offset must improve the baseline and agree with the held
        // outlines. Try the original geometry again if it still validates.
        for angle in separations(train, test) {
            if let result = envelope(train, test, angle, reason: &reason) {
                return (result, angle)
            }
        }
        return nil
    }

    private func envelope(_ train: [Pair], _ test: [Pair], _ angle: Float, reason: inout String) -> ScanShape? {
        var bands = shape.bands
        var observed = 0, supported = 0
        var before: Float = 0, after: Float = 0
        for i in Self.rows {
            let old = V2(bands[i].z, bands[i].w)
            guard old.x > 0, old.y > 0 else { continue }
            let held = cuts(test, i, angle)
            guard held.count >= 5 else { continue }
            func error(_ held: [Cut], _ dimensions: V2) -> Float {
                let squared = dimensions * dimensions
                return held.reduce(Float.zero) { sum, cut in
                    sum + min(abs(cut.residual(squared)), 0.24)
                } / Float(held.count)
            }
            let baseline = error(held, old)
            before += angle == offset ? baseline : error(cuts(test, i, offset), old)
            after += baseline
            let training = cuts(train, i, angle)
            guard training.count >= 15 else { continue }
            observed += 1
            guard let next = fit(training, old) else { continue }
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
        guard observed >= 6 else { reason = "Coverage"; return nil }
        reason = "Geometry"
        guard supported >= 6, after <= before + 0.00001 else { return nil }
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
        return result.valid ? result : nil
    }
}

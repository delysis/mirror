import CoreGraphics
import Foundation
import simd

/// Image-space basis for a frontal reference atlas. The input buffer is unmirrored,
/// x increases to camera-right (the wearer's left), and y increases toward the floor.
/// Mirroring belongs to the composited view, never the pose or the atlas alone.
struct TorsoFit {
    let origin: CGPoint
    let horizontal: CGPoint
    let down: CGPoint
    /// Only the shoulders constrain this frame. Vertical scale is an estimate.
    let partial: Bool

    func project(x: Double, z: Double) -> CGPoint {
        CGPoint(x: origin.x + x * horizontal.x + (1315 - z) * down.x,
                y: origin.y + x * horizontal.y + (1315 - z) * down.y)
    }
}

/// One tracker per video stream. No frame retention or extrapolation across a lost subject.
struct Registration {
    static let minimumSpan = 26.0
    private typealias V = SIMD2<Double>
    private struct Sample {
        let time: Double
        let width: Int
        let height: Int
        var center: V
        var across: V            // Full right-to-left shoulder vector in image pixels.
        var torso: V             // Hip midpoint in a shoulder-relative coordinate system.
        var partial: Bool
    }

    private var last: Sample?

    mutating func reset() { last = nil }

    mutating func update(joints: [String: Landmark], people: Int, width: Int, height: Int,
                         time: Double, group: Bool = false, recentGroup: Bool = false) -> TorsoFit? {
        guard people == 1, width > 0, height > 0, time.isFinite,
              var s = Self.measure(joints: joints, width: width, height: height, time: time, group: group)
                ?? (recentGroup && !group ? Self.measure(joints: joints, width: width, height: height,
                                                         time: time, group: true) : nil)
        else {
            reset()
            return nil
        }

        if let p = last, p.width == width, p.height == height {
            let dt = time - p.time
            guard dt > 0 else { return nil }
            let span = simd_length(p.across)
            let shift = simd_length(s.center - p.center) / span
            let stretch = simd_length(s.across - p.across) / span
            if dt < 0.35, shift < 0.48, stretch < 0.42 {
                // Dampen small landmark jitter while keeping quick, deliberate movement
                // close to the matching camera frame. Gains are independent of frame rate.
                let move = min(1, shift / 0.045)
                let turn = min(1, stretch / 0.075)
                let a = 1 - exp(-dt / (0.067 - 0.056 * move))
                let b = 1 - exp(-dt / (0.085 - 0.070 * turn))
                s.center = p.center + a * (s.center - p.center)
                s.across = p.across + b * (s.across - p.across)
                // When the desk hides the hips, gradually relax the last measured
                // proportions towards the shoulder-only prior, not a stale screen position.
                let tau = s.partial ? 0.85 : (p.partial ? 0.24 : 0.12)
                s.torso = p.torso + (1 - exp(-dt / tau)) * (s.torso - p.torso)
            }
        }
        last = s
        let normal = V(-s.across.y, s.across.x)
        let horizontal = s.across / 320.0
        let down = (s.torso.x * s.across + s.torso.y * normal) / 503.0
        return TorsoFit(origin: CGPoint(x: s.center.x, y: s.center.y),
                        horizontal: CGPoint(x: horizontal.x, y: horizontal.y),
                        down: CGPoint(x: down.x, y: down.y), partial: s.partial)
    }

    private static func measure(joints: [String: Landmark], width: Int, height: Int,
                                time: Double, group: Bool) -> Sample? {
        // Bounds and confidence gates below are engineering heuristics, not probabilities.
        func pixel(_ name: String, minimum: Double = 0.25) -> V? {
            guard let j = joints[name], (minimum...1).contains(j.confidence),
                  (0...1).contains(j.x), (0...1).contains(j.y) else { return nil }
            return V(j.x * Double(width), j.y * Double(height))
        }
        guard let right = pixel("right_shoulder"), let left = pixel("left_shoulder") else { return nil }
        let center = (left + right) * 0.5
        var across = left - right
        let measured = simd_length(across)
        let shortSide = Double(min(width, height))
        // A distant group member can have a well-resolved torso even
        // when the shoulders alone are too small for a partial fit.
        let small = measured < max(Self.minimumSpan, 0.06 * shortSide)
        guard across.x > 0.64 * measured else { return nil }
        let u = across / measured, v = V(-u.y, u.x)
        let groupFloor = 0.04 * shortSide
        // Preserve a resolved torso when perspective narrows just the
        // shoulders. Below both limits a group entry needs the same
        // corroboration as the last person left in the room.
        let rHip = pixel("right_hip", minimum: 0.4)
        let lHip = pixel("left_hip", minimum: 0.4)
        let needsBody: Bool
        if measured < Self.minimumSpan || (small && !group) {
            needsBody = true
        } else if measured < groupFloor, let rHip, let lHip {
            let depth = simd_dot((lHip + rHip) * 0.5 - center, v)
            needsBody = min(depth, 2.03 * measured) * (320 / 503.0) < groupFloor
        } else {
            needsBody = false
        }
        var wideStance = false
        var supportedStance = false
        if needsBody {
            // The longer shoulder-to-hip axis estimates scale. Require
            // independent limb geometry even for a single detection.
            guard let r = rHip, let l = lHip else { return nil }
            let trunk = (l + r) * 0.5 - center
            let length = simd_dot(trunk, v)
            let scale = length * (320 / 503.0)
            guard scale >= max(18, 0.025 * shortSide),
                  (0.55...1.2).contains(measured / scale) else { return nil }
            func upright(_ segment: V) -> Bool {
                (0.45...1.25).contains(simd_length(segment) / length) &&
                simd_dot(segment, v) > 0.25 * length
            }
            // Average the two baselines so an error of a pixel on one
            // shoulder doesn't turn into a spurious lean. A neighbor's
            // lower body can have internally consistent legs, too.
            let hips = l - r
            guard simd_dot(hips, u) > 0 else { return nil }
            let transverse = simd_normalize(across + hips)
            let centered = abs(simd_dot(trunk, transverse)) < 0.12 * scale
            // When both thighs point at the lens, the knees look too close
            // to the hips. Only trust that shortening if the hip baseline
            // is independently repeated at both the knees and the feet.
            func parallelLegs() -> Bool {
                guard centered else { return false }
                for part in ["_knee", "_ankle"] {
                    guard let a = pixel("left" + part, minimum: 0.4),
                          let b = pixel("right" + part, minimum: 0.4),
                          simd_distance(a - b, hips) < 0.10 * length else { return false }
                }
                return true
            }
            let sides = [("left", l, "right_elbow", right), ("right", r, "left_elbow", left)]
            var completeLegs = 0
            var diagonal = false
            for (side, hip, elbowKey, shoulder) in sides {
                let ankle = pixel(side + "_ankle", minimum: 0.4)
                guard let knee = pixel(side + "_knee", minimum: 0.4) else {
                    if let ankle, !upright((ankle - hip) * 0.5) { return nil }
                    continue
                }
                let thigh = knee - hip
                if !upright(thigh) {
                    let reach = simd_length(thigh) / length
                    let drop = simd_dot(thigh, v) / length
                    let parallel = (0.20...1.15).contains(reach) && drop > 0.10 && parallelLegs()
                    if !parallel {
                        // A lunge can have one nearly horizontal thigh. Require
                        // an outward bend with the foot under the knee.
                        let outward = simd_dot(thigh, u) * (side == "left" ? 1 : -1)
                        guard !wideStance, let ankle, (0.45...1.25).contains(reach),
                              outward > 0.40 * length, drop >= 0,
                              abs(simd_dot(ankle - knee, u)) < 0.40 * length else { return nil }
                        wideStance = true
                    }
                }
                if let ankle {
                    guard upright(ankle - knee) else { return nil }
                    completeLegs += 1
                }
                // A rail or a table may hide the feet. Require a knee and
                // the opposite upper arm as well as the face checks below.
                if let elbow = pixel(elbowKey, minimum: 0.4),
                   (0.25...0.95).contains(simd_distance(elbow, shoulder) / length) {
                    diagonal = true
                }
            }
            // A profile can also move both eyes to the side. Only override
            // the frontal face check if the pelvis still presents at least
            // 80% of the atlas hip width. Otherwise defer to profile tracking.
            let frontalHips = simd_dot(hips, u) >= 0.8 * (176 / 320.0) * scale
            supportedStance = completeLegs == 2 && centered && frontalHips
            // At the very back of a group, an elbow and a knee can
            // belong to neighbors. Require two complete legs under
            // the same centered torso before accepting that scale.
            if scale < max(Self.minimumSpan, groupFloor), !supportedStance { return nil }
            if completeLegs < 2 {
                let offset = simd_dot(trunk, u)
                guard diagonal, abs(offset) < 0.35 * scale else { return nil }
            }
            across = u * scale
        }
        let span = simd_length(across)
        func local(_ delta: V) -> V {
            V(simd_dot(delta, u), simd_dot(delta, v)) / span
        }

        // A shoulder line can collapse in profile. Compare its scale with independent
        // visible landmarks. Looking to one side alone should not turn off the mirror.
        let nose = pixel("nose", minimum: 0.4)
        if let nose {
            let face = local(nose - center)
            if abs(face.x) > 0.85 || face.y > 0.24 || face.y < -1.14 { return nil }
        }
        if let a = pixel("left_eye", minimum: 0.4), let b = pixel("right_eye", minimum: 0.4),
           simd_distance(a, b) > 0.39 * span { return nil }

        // Atlas anchors: shoulder centers (±160, 1315) mm, hip centers (±88, 812) mm.
        // Use the hip midpoint for length and lateral lean. Do not pull the ribcage
        // wider when the knees, clothing, or a chair alter the apparent pelvic width.
        var torso = V(0, 503.0 / 320.0)
        var partial = true
        if let r = pixel("right_hip", minimum: 0.30), let l = pixel("left_hip", minimum: 0.30) {
            let hips = local(l - r)
            let delta = local((l + r) * 0.5 - center)
            guard delta.y > 0, delta.y < 2.55, hips.x > 0.10 else { return nil }
            if (0.23...1.08).contains(hips.x), abs(hips.y) < 0.46,
               (0.73...2.25).contains(delta.y), abs(delta.x) < 0.68 * delta.y {
                // Preserve a genuine tilt. Bound residual skew and foreshortening so a
                // single poor hip localization cannot fold or flatten the projected chest.
                let extent = min(2.03, max(1.01, delta.y))
                let shear = min(0.42, max(-0.42, delta.x / delta.y))
                torso = V(shear * extent, extent)
                partial = false
            }
        }
        if small {
            guard !needsBody || !partial, let nose, pixel("left_shoulder", minimum: 0.4) != nil,
                  pixel("right_shoulder", minimum: 0.4) != nil else { return nil }
            if !partial {
                // The shoulder-to-hip axis can still resolve the torso
                // when a slight turn narrows the shoulder baseline.
                guard lHip != nil, rHip != nil,
                      supportedStance || max(span, span * torso.y * (320 / 503.0)) >= groupFloor else { return nil }
            } else {
                // Only use an upper-body observation when the lower edge could
                // actually cut off the pelvis. A disputed hip is not a crop.
                guard span >= groupFloor, center.y + 2.03 * across.x >= Double(height),
                      ["left_hip", "right_hip", "root", "left_knee", "right_knee"].allSatisfy({
                          pixel($0) == nil
                      }) else { return nil }
            }
            // Require independent facial geometry for crops and foreshortened
            // shoulders. Vision's neck can be just the shoulder midpoint.
            if needsBody || partial || span < groupFloor {
                guard let l = pixel("left_eye", minimum: 0.4),
                      let r = pixel("right_eye", minimum: 0.4) else { return nil }
                let eyes = local(l - r)
                let mid = (l + r) * 0.5
                let offset = local(nose - mid)
                let gaze = local(mid - center).x
                let forward = eyes.x * span > 0.08 * measured && abs(gaze) < 0.25
                if wideStance || !forward {
                    // The eyes narrow and move laterally on a genuine head turn.
                    // Check that the ear behind the gaze is still near the neck.
                    func supportsFace(_ name: String, side: Double) -> Bool {
                        guard side * gaze <= eyes.x * 0.5, forward || side * offset.x <= 0,
                              let ear = pixel(name, minimum: 0.4) else { return false }
                        let baseline = local(ear - nose)
                        return (0.20...0.56).contains(side * baseline.x) && abs(baseline.y) < 0.25 &&
                               abs(local((ear + nose) * 0.5 - center).x) < 0.20
                    }
                    guard supportedStance, eyes.x * span > 0.04 * measured,
                          supportsFace("left_ear", side: 1) || supportsFace("right_ear", side: -1) else { return nil }
                }
                guard abs(eyes.y) < eyes.x,
                      local(nose - center).y < -0.20,
                      abs(offset.x) < eyes.x, (0...0.30).contains(offset.y) else { return nil }
            }
        }
        if partial, nose == nil, span < shortSide * 0.21 {
            // In low light the nose and one hip can drop below threshold.
            // Require a coherent face, a pelvic center and the surviving
            // hip on its own side. Never retry two disputed hip markers.
            guard group, let a = pixel("left_eye", minimum: 0.5),
                  let b = pixel("right_eye", minimum: 0.5),
                  let root = pixel("root", minimum: 0.35) else { return nil }
            let eyes = local(a - b)
            let face = local((a + b) * 0.5 - center)
            let hips = local(root - center)
            let l = pixel("left_hip", minimum: 0.30), r = pixel("right_hip", minimum: 0.30)
            guard (l == nil) != (r == nil), let hip = l ?? r,
                  (0.10...0.27).contains(eyes.x), abs(eyes.y) < eyes.x * 0.5,
                  abs(face.x) < 0.20, (-0.85 ... -0.24).contains(face.y),
                  abs(hips.x) < 0.32, (0.85...2.05).contains(hips.y) else { return nil }
            if let n = pixel("nose", minimum: 0.21) {
                let delta = local(n - (a + b) * 0.5)
                guard abs(delta.x) < eyes.x, (-0.04...0.28).contains(delta.y) else { return nil }
            }
            let offset = local(hip - root)
            guard (0.09...0.46).contains(l != nil ? offset.x : -offset.x), abs(offset.y) < 0.18 else { return nil }
            if let neck = pixel("neck") {
                guard simd_distance(neck, center) < 0.18 * span else { return nil }
            } else if pixel("left_shoulder", minimum: 0.4) == nil || pixel("right_shoulder", minimum: 0.4) == nil {
                return nil
            }
        }
        return Sample(time: time, width: width, height: height, center: center, across: across,
                      torso: torso, partial: partial)
    }
}

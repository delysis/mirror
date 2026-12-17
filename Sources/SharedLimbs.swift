import simd

/// Both inputs are in the same chest-centred Mac coordinates, in atlas
/// units. Only the screen components of each original observation are
/// measured. The unseen component is a prior when just one camera sees it.
private struct LimbViews {
    let a, b: Rig
    let front, side: PoseFrame
    let c, s: Float

    func confidence(_ key: String) -> V2 {
        func read(_ f: PoseFrame) -> Float {
            guard let j = f.joints[key], j.confidence >= 0.25,
                  (0...1).contains(j.x), (0...1).contains(j.y) else { return 0 }
            return min(1, Float(j.confidence))
        }
        return V2(read(front), read(side))
    }

    func basis(_ id: Int, _ confidence: V2) -> simd_quatf {
        let first = a.transforms[id], second = b.transforms[id]
        guard first.active else { return second.orientation(1) }
        guard second.active else { return first.orientation(1) }
        let total = confidence.x + confidence.y
        let fraction = total > 0 ? confidence.y / total : 0.5
        return simd_slerp(first.orientation(1), second.orientation(1), fraction)
    }

    func point(_ id: Int, _ pivot: CameraPoint, _ confidence: V2) -> CameraPoint? {
        let first = a.transforms[id], second = b.transforms[id]
        guard first.active || second.active else { return nil }
        let p = first.camera(pivot, 1), q = second.camera(pivot, 1)
        guard first.active else { return q }
        guard second.active else { return p }
        if confidence.x == 0 || confidence.y == 0 || abs(s) < 0.45 {
            return confidence.y > confidence.x ? q : p
        }
        // u = X cos(phi) - Z sin(phi). Project the second rig back onto
        // its measured horizontal axis to cancel its monocular depth guess.
        let u = c * q.x - s * q.z
        let z = (c * p.x - u) / s
        let y = simd_dot(confidence, V2(p.y, q.y)) / (confidence.x + confidence.y)
        return CameraPoint(p.x, y, z)
    }

    // Select one internally consistent finger or toe chain. Blending the
    // matrices separately would shorten the knuckles when a palm turns.
    func distal(_ i: Int, hand: Bool, quality: V2) -> Rig? {
        let id = (hand ? 14 : 20) + i
        guard a.transforms[id].active || b.transforms[id].active else { return nil }
        guard a.transforms[id].active else { return b }
        guard b.transforms[id].active else { return a }
        func evidence(_ f: PoseFrame) -> Float {
            if hand { return Float(f.extremities.hands[i]?.points.compactMap { $0 }.count ?? 0) }
            return f.extremities.feet[i] == nil ? 0 : 2
        }
        return evidence(front) + quality.x >= evidence(side) + quality.y ? a : b
    }
}

extension Rig {
    mutating func mergeLimbs(_ a: Rig, _ b: Rig, offset: Float, front: PoseFrame, side: PoseFrame) {
        let views = LimbViews(a: a, b: b, front: front, side: side, c: cos(offset), s: sin(offset))
        if guides.count < 4 {
            guides = [.zero, .zero, transforms[0].point(0, 1315),
                      transforms[130].point(0, 811, y: -80)]
        }
        for i in 0...1 {
            let name = i == 0 ? "right_" : "left_"
            let sign: Float = i == 0 ? -1 : 1
            let sc = Self.sternoclavicular[i], ac = Self.acromioclavicular[i], gh = Self.glenohumeral[i]
            let start = transforms[0].camera(sc, 1)
            let strength = views.confidence(name + "shoulder")
            let collar = views.basis(26 + i, strength)
            let blade = views.basis(28 + i, strength)
            let socket = blade.act(gh - ac)
            let rest = collar.act(ac - sc)
            let request = views.point(28 + i, gh, strength).map { $0 - socket - start } ?? rest
            // Keep the collar attached at the sternum and the scapula rigid
            // between AC and GH, even when the two shoulders overlap.
            let length = simd_length(rest)
            let reliable = simd_dot(request, rest) > 0.32 * length * length
            let tip = start + (reliable ? simd_normalize(request) * length : rest)
            let shoulder = tip + socket
            transforms[26 + i] = Bone.link(sc, ac, start, tip, basis: collar, width: 1, scale: 1)
            transforms[28 + i] = Bone.basis(blade, CameraPoint(repeating: 1), pivot: ac, target: tip, scale: 1)
            guides[i] = V2(shoulder.x, shoulder.y)
            mergeChain(views, i, name, hand: true, start: shoulder, root: gh,
                       mid: CameraPoint(sign * 212, -69, 1040), end: EndAtlas.wrist[i])
            let hip = CameraPoint(sign * 87, -80, 811)
            mergeChain(views, i, name, hand: false, start: transforms[130].camera(hip, 1),
                       root: hip, mid: CameraPoint(sign * 73, -82, 374), end: EndAtlas.ankle[i])
        }
    }

    private mutating func mergeChain(_ views: LimbViews, _ i: Int, _ name: String, hand: Bool,
                                     start: CameraPoint, root: CameraPoint, mid: CameraPoint, end: CameraPoint) {
        let upper = (hand ? 10 : 16) + i, lower = upper + 2
        let joint = views.confidence(name + (hand ? "elbow" : "knee"))
        let distal = views.confidence(name + (hand ? "wrist" : "ankle"))
        let upperSize = limbs[upper - 10], lowerSize = limbs[lower - 10]
        let a = simd_distance(root, mid) * upperSize.w
        let b = simd_distance(mid, end) * lowerSize.w
        let tip = views.point(lower, end, distal)
        var anchor: CameraPoint?
        transforms[upper] = Bone()
        transforms[lower] = Bone()
        if let measured = views.point(upper, mid, joint), simd_distance(measured, start) > 1 {
            var bend = start + simd_normalize(measured - start) * a
            if let tip, simd_distance(tip, bend) > 1 {
                // Project both residuals onto the two fixed-length spheres.
                // Trust the elbow/knee directly rather than inferring a bend
                // plane from a nearly straight wrist or ankle vector.
                let weight = clipped((distal.x + distal.y) / max(0.2, joint.x + joint.y), 0.2, 1.5)
                for _ in 0..<4 {
                    guard simd_distance(tip, bend) > 1 else { break }
                    let suggested = tip + simd_normalize(bend - tip) * b
                    let d = measured - start + weight * (suggested - start)
                    guard simd_length(d) > 1 else { break }
                    bend = start + simd_normalize(d) * a
                }
                if simd_distance(tip, bend) > 1 {
                    let last = bend + simd_normalize(tip - bend) * b
                    transforms[lower] = Bone.link(mid, end, bend, last, basis: views.basis(lower, distal),
                                                  width: lowerSize.x, scale: 1)
                    anchor = last
                }
            }
            transforms[upper] = Bone.link(root, mid, start, bend, basis: views.basis(upper, joint),
                                          width: upperSize.x, scale: 1)
        }

        let base = (hand ? 30 : 68) + 19 * i
        guard let source = views.distal(i, hand: hand, quality: distal) else {
            transforms[upper + 4] = Bone()
            for j in base..<(base + 19) { transforms[j] = Bone() }
            return
        }
        let donor = source.transforms[upper + 4]
        let size = CameraPoint(repeating: limbs[upper - 6].w)
        let palm = Bone.basis(donor.orientation(1), size, pivot: end,
                              target: anchor ?? donor.camera(end, 1), scale: 1)
        transforms[upper + 4] = palm
        var index = base
        for digit in 0..<5 {
            var parent = palm
            for j in 0..<(digit == 0 ? 3 : 4) {
                let child = source.transforms[index]
                if child.active && (hand || j > 0) {
                    let pivot = hand ? EndAtlas.hand[i][digit][j] : EndAtlas.mtp[i][digit]
                    parent = Bone.basis(child.orientation(1), size, pivot: pivot,
                                        target: parent.camera(pivot, 1), scale: 1)
                }
                transforms[index] = parent
                index += 1
            }
        }
    }
}

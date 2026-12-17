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

    // The near hand can cover its elbow in one view and leave the frame
    // in the other. Intersect the palm's viewing ray with the sphere
    // around the fused elbow. Apparent hand size helps select near vs far.
    func wrist(_ i: Int, quality: V2, elbow: CameraPoint, length: Float) -> CameraPoint? {
        guard quality.min() == 0, quality.max() >= 0.35 else { return nil }
        let phone = quality.y > quality.x
        let rig = phone ? b : a, frame = phone ? side : front
        guard rig.transforms[14+i].active,
              let points = frame.extremities.hands[i]?.points, points.count == 21, points[0] != nil,
              [5,9,13,17].filter({points[$0] != nil}).count >= 3 else { return nil }
        let ray = phone ? CameraPoint(s,0,c) : CameraPoint(0,0,1)
        let target = rig.transforms[14+i].camera(EndAtlas.wrist[i],1)
        let delta = target - elbow
        let projected = delta - simd_dot(delta,ray)*ray
        let radius = simd_length_squared(projected)
        guard radius <= length*length else { return nil }
        let h = sqrt(max(0,length*length-radius))
        let near = rig.reach[i].y > 1.14 || simd_dot(delta,ray) < 0
        return elbow + projected + (near ? -h : h)*ray
    }
}

private struct LimbMotion {
    let prior: Rig
    let dt: Float

    // Transport the previous joint in its moving parent's frame. A whole
    // body turn should consume none of a joint's angular travel allowance.
    func rotation(_ id: Int, parent: Int, in rig: Rig, rate: Float, hold: Bool,
                  axis: CameraPoint? = nil) -> simd_quatf {
        // Bone.link can stretch just its long axis to match a scan.
        // Recover that exact direction before constraining the swing.
        func frame(_ b: Bone) -> simd_quatf {
            let q = b.orientation(1)
            guard b.active, let axis else { return q }
            let d = simd_normalize(b.camera(axis, 1) - b.camera(.zero, 1))
            return simd_quatf(from: q.act(simd_normalize(axis)), to: d) * q
        }
        let current = frame(rig.transforms[id])
        guard prior.transforms[id].active, prior.transforms[parent].active else { return current }
        let transfer = rig.transforms[parent].orientation(1) * prior.transforms[parent].orientation(1).inverse
        let expected = transfer * frame(prior.transforms[id])
        if hold || dt == 0 { return expected }
        let angle = 2 * acos(min(1, abs(simd_dot(current.vector, expected.vector))))
        let travel = rate * min(dt, 0.067)
        guard angle > travel else { return current }
        // Treat a near reversal in one frame as weaker evidence than a
        // slightly over-limit reach. Sustained observations still catch up.
        let weight = clipped(travel * 2 / angle, 0.25, 1)
        return simd_slerp(expected, current, travel * weight / angle)
    }

    // Compare both sides before fitting segment lengths. A mislabeled
    // elbow projected back onto its own sphere can look like a real reach.
    func exchanged(_ views: LimbViews, _ id: Int, _ points: [CameraPoint], _ name: String,
                   parent: Int, pivot: CameraPoint, in rig: Rig) -> Bool {
        let old = prior.transforms[parent], now = rig.transforms[parent]
        guard old.active, now.active else { return false }
        let transfer = now.orientation(1) * old.orientation(1).inverse
        let origin = now.camera(pivot, 1)
        let previous = old.camera(pivot, 1)
        var own: Float = 0, opposite: Float = 0
        for i in 0...1 {
            let confidence = views.confidence((i == 0 ? "right_" : "left_") + name)
            guard confidence != .zero, prior.transforms[id+i].active,
                  let measured = views.point(id+i, points[i], confidence) else { return false }
            func error(_ j: Int) -> Float {
                let last = prior.transforms[id+j].camera(points[j], 1)
                return simd_distance_squared(origin + transfer.act(last - previous), measured)
            }
            own += error(i)
            opposite += error(1-i)
        }
        let margin = 50 + dt * 950
        return opposite < 0.22 * own && own > 2 * margin * margin
    }
}

extension Rig {
    mutating func mergeLimbs(_ a: Rig, _ b: Rig, offset: Float, front: PoseFrame, side: PoseFrame,
                             previous: Rig? = nil, dt: Float = 0) {
        let views = LimbViews(a: a, b: b, front: front, side: side, c: cos(offset), s: sin(offset))
        // An asynchronous camera update can leave the pair's latest time
        // unchanged. Do not give a repeated timestamp a fresh motion budget.
        let motion = previous.flatMap { dt >= 0 && dt <= 0.25 ? LimbMotion(prior: $0, dt: dt) : nil }
        let chest = CameraPoint(0, -77, 1315), pelvis = CameraPoint(0, -80, 811)
        let elbows = [CameraPoint(-212, -69, 1040), CameraPoint(212, -69, 1040)]
        let knees = [CameraPoint(-73, -82, 374), CameraPoint(73, -82, 374)]
        let swappedShoulders = motion?.exchanged(views, 28, Self.glenohumeral, "shoulder", parent: 0, pivot: chest, in: self) == true
        let swappedArms = motion?.exchanged(views, 10, elbows, "elbow", parent: 0, pivot: chest, in: self) == true ||
            motion?.exchanged(views, 12, EndAtlas.wrist, "wrist", parent: 0, pivot: chest, in: self) == true
        let swappedLegs = motion?.exchanged(views, 16, knees, "knee", parent: 130, pivot: pelvis, in: self) == true ||
            motion?.exchanged(views, 18, EndAtlas.ankle, "ankle", parent: 130, pivot: pelvis, in: self) == true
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
            var tip = start + (reliable ? simd_normalize(request) * length : rest)
            transforms[26 + i] = Bone.link(sc, ac, start, tip, basis: collar, width: 1, scale: 1)
            transforms[28 + i] = Bone.basis(blade, CameraPoint(repeating: 1), pivot: ac, target: tip, scale: 1)
            if let motion {
                let hold = strength == .zero || swappedShoulders
                let clavicle = motion.rotation(26+i, parent: 0, in: self, rate: 3.6, hold: hold)
                transforms[26+i] = Bone.basis(clavicle, CameraPoint(repeating: 1), pivot: sc, target: start, scale: 1)
                tip = transforms[26+i].camera(ac, 1)
                let scapula = motion.rotation(28+i, parent: 26+i, in: self, rate: 5.5, hold: hold)
                transforms[28+i] = Bone.basis(scapula, CameraPoint(repeating: 1), pivot: ac, target: tip, scale: 1)
            }
            let shoulder = transforms[28+i].camera(gh, 1)
            guides[i] = V2(shoulder.x, shoulder.y)
            mergeChain(views, i, name, hand: true, start: shoulder, root: gh,
                       mid: elbows[i], end: EndAtlas.wrist[i], motion: motion, swapped: swappedArms)
            let hip = CameraPoint(sign * 87, -80, 811)
            mergeChain(views, i, name, hand: false, start: transforms[130].camera(hip, 1),
                       root: hip, mid: knees[i], end: EndAtlas.ankle[i], motion: motion, swapped: swappedLegs)
        }
    }

    private mutating func mergeChain(_ views: LimbViews, _ i: Int, _ name: String, hand: Bool,
                                     start: CameraPoint, root: CameraPoint, mid: CameraPoint, end: CameraPoint,
                                     motion: LimbMotion?, swapped: Bool) {
        let upper = (hand ? 10 : 16) + i, lower = upper + 2
        let joint = views.confidence(name + (hand ? "elbow" : "knee"))
        let distal = views.confidence(name + (hand ? "wrist" : "ankle"))
        let upperSize = limbs[upper - 10], lowerSize = limbs[lower - 10]
        let a = simd_distance(root, mid) * upperSize.w
        let b = simd_distance(mid, end) * lowerSize.w
        var tip = views.point(lower, end, distal)
        var anchor: CameraPoint?
        transforms[upper] = Bone()
        transforms[lower] = Bone()
        if var measured = views.point(upper, mid, joint), simd_distance(measured, start) > 1 {
            // The remaining camera has no measurement along its optical
            // axis. Carry that component of the elbow in the moving upper
            // body frame instead of accepting a new monocular depth guess.
            if hand, joint.min() == 0, joint.max() > 0, let motion,
               motion.prior.transforms[upper].active {
                let last = motion.prior.transforms[upper]
                let transfer = transforms[0].orientation(1) * motion.prior.transforms[0].orientation(1).inverse
                let expected = start + transfer.act(last.camera(mid,1)-last.camera(root,1))
                let ray = joint.x == 0 ? CameraPoint(views.s,0,views.c) : CameraPoint(0,0,1)
                let corrected = measured + simd_dot(expected-measured,ray)*ray
                if simd_distance(corrected,start) > 1 { measured = corrected }
            }
            var bend = start + simd_normalize(measured - start) * a
            if hand, let wrist = views.wrist(i, quality: distal, elbow: bend, length: b) {
                tip = wrist
            }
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
                    let source = views.a.transforms[lower].active || views.b.transforms[lower].active
                        ? views.basis(lower, distal) : views.basis(upper, joint)
                    transforms[lower] = Bone.link(mid, end, bend, last, basis: source,
                                                  width: lowerSize.x, scale: 1)
                    anchor = last
                }
            }
            transforms[upper] = Bone.link(root, mid, start, bend, basis: views.basis(upper, joint),
                                          width: upperSize.x, scale: 1)
        }

        // Rebuild from proximal to distal. Constraining the projected
        // endpoints independently would open gaps at elbows and wrists.
        func bridge(_ id: Int, missing: Bool, pocket: Bool = false) -> Bool {
            limbGaps[id-10] = 0
            guard let motion, missing || swapped, motion.prior.transforms[id].active else { return false }
            let age = motion.prior.limbGaps[id-10] + motion.dt
            limbGaps[id-10] = age
            return age < 0.25 || pocket
        }
        // A tracked wrist alone produces a full rest hand in either local
        // rig. Never let those inferred fingers renew their own observation.
        var observed = views.distal(i, hand: hand, quality: distal)
        var pocket = false
        if hand {
            func resolved(_ frame: PoseFrame, _ rig: Rig) -> Bool {
                guard rig.transforms[14+i].active, let p = frame.extremities.hands[i]?.points,
                      p.count == 21, p[0] != nil else { return false }
                var rays = 0
                for j in stride(from: 5, through: 17, by: 4) where p[j] != nil && p[j+1] != nil && p[j+2] != nil {
                    rays += 1
                }
                return rays >= 3
            }
            let front = resolved(views.front, views.a), side = resolved(views.side, views.b)
            if !swapped && (front || side) {
                if front != side { observed = front ? views.a : views.b }
                handAge[i] = 0
            } else if let motion, !swapped, joint != .zero, transforms[upper].active,
                      views.confidence(name+"hip") != .zero || views.confidence("root") != .zero,
                      motion.prior.handAge[i] + motion.dt < 0.55,
                      motion.prior.wristAtHip(i) {
                handAge[i] = motion.prior.handAge[i] + motion.dt
                pocket = true
            } else {
                handAge[i] = .infinity
            }
        }
        if let motion {
            let axes = [mid - root, end - mid]
            for j in 0...1 {
                let id = upper + 2*j
                let parent = j == 0 ? (hand ? 28+i : 130) : upper
                let missing = !transforms[id].active || (j == 0 ? joint : distal) == .zero
                let hold = bridge(id, missing: missing, pocket: pocket && id == lower)
                guard transforms[parent].active, hold || !missing else {
                    transforms[id] = Bone()
                    continue
                }
                let rate: Float = hand ? (j == 0 ? 10 : 13) : (j == 0 ? 7.5 : 10)
                let q = motion.rotation(id, parent: parent, in: self, rate: rate, hold: hold, axis: axes[j])
                let pivot = j == 0 ? root : mid
                let base = transforms[parent].camera(pivot, 1)
                let size = limbs[id-10]
                transforms[id] = Bone.link(pivot, pivot + axes[j], base, base + q.act(axes[j]) * size.w,
                                           basis: q, width: size.x, scale: 1)
            }
            anchor = transforms[lower].active ? transforms[lower].camera(end, 1) : nil
        }

        let base = (hand ? 30 : 68) + 19 * i
        // Preserve articulation relative to the moving forearm. A raised
        // elbow or a wrist leaving the hip ends the extra grace immediately.
        if pocket && !wristAtHip(i) {
            handAge[i] = .infinity
            pocket = false
            if limbGaps[lower-10] >= 0.25 { transforms[lower] = Bone(); anchor = nil }
        }
        let hold = bridge(upper + 4, missing: observed == nil || pocket, pocket: pocket) && anchor != nil
        guard let source = hold ? motion?.prior : observed else {
            transforms[upper + 4] = Bone()
            for j in base..<(base + 19) { transforms[j] = Bone() }
            return
        }
        let donor = source.transforms[upper + 4]
        let size = CameraPoint(repeating: limbs[upper - 6].w)
        transforms[upper + 4] = donor
        let q = anchor == nil ? nil : motion?.rotation(upper + 4, parent: lower, in: self, rate: 14, hold: hold)
        let palm = Bone.basis(q ?? donor.orientation(1), size, pivot: end,
                              target: anchor ?? donor.camera(end, 1), scale: 1)
        transforms[upper + 4] = palm
        var index = base
        for digit in 0..<5 {
            var parent = palm
            for j in 0..<(digit == 0 ? 3 : 4) {
                let child = source.transforms[index]
                if child.active && (hand || j > 0) {
                    let pivot = hand ? EndAtlas.hand[i][digit][j] : EndAtlas.mtp[i][digit]
                    transforms[index] = child
                    let parentID = j == 0 ? upper + 4 : index - 1
                    let rotation = motion?.rotation(index, parent: parentID, in: self, rate: 19, hold: hold)
                    parent = Bone.basis(rotation ?? child.orientation(1), size, pivot: pivot,
                                        target: parent.camera(pivot, 1), scale: 1)
                }
                transforms[index] = parent
                index += 1
            }
        }
    }

    // Compare in the turning pelvis frame, independent of lens scale.
    // Both front and back pockets are close to the same-side hip socket.
    private func wristAtHip(_ i: Int) -> Bool {
        let pelvis = transforms[130], forearm = transforms[12+i]
        guard pelvis.active, forearm.active else { return false }
        let side:Float = i == 0 ? -1 : 1
        let hip = pelvis.camera(CameraPoint(side*87,-80,811),1)
        let d = pelvis.orientation(1).inverse.act(forearm.camera(EndAtlas.wrist[i],1)-hip)
        return (-95...175).contains(side*d.x) && abs(d.y)<205 && abs(d.z)<175
    }
}

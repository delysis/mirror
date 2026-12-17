import simd

/// One jaw observation in atlas millimetres, one skull rotation projected
/// into each camera. Session supplies a time-aligned pair of unmirrored faces.
/// A camera can be missing its own face or its shoulders independently.
struct PairedHead {
    let gape: Float
    private let rotation: simd_quatf?

    func projected(_ offset:Float) -> Self {
        let view=simd_quatf(angle:-offset,axis:CameraPoint(0,1,0))
        return Self(gape:gape,rotation:rotation.map{view * $0})
    }

    private struct Observation {
        let gape, score: Float
        let rotation: simd_quatf

        init?(_ face: FaceFit?) {
            guard let face, face.gape.isFinite, face.pitch.isFinite,
                  face.yaw.isFinite, face.chin.x.isFinite, face.chin.y.isFinite else { return nil }
            let line = face.leftEye - face.rightEye
            let span = simd_length(line)
            guard span.isFinite, span > 5, line.x > 0 else { return nil }
            // At profile the jaw tracker can return zero for an invisible
            // far eye. An observed frontal clench is equally authoritative
            // as an opening. Neither lip separation nor gape sets quality.
            let facing = cos(clipped(face.yaw, -1.50, 1.50))
            let resolution = min(1, span / 42)
            let confidence: Float = face.anchors == nil ? 0.84 : 1
            score = facing * facing * (0.45 + 0.55 * resolution) * confidence
                * (abs(face.pitch) >= 0.58 ? 0.15 : 1)
            gape = clipped(face.gape, 0, 45)

            // Match CranialFit's pitch about the anatomical eye line before
            // yaw and sensor roll. The atlas superior axis is camera-up.
            let pitch = clipped(face.pitch, -0.62, 0.62)
            let roll = atan2(line.y, line.x)
            rotation = simd_quatf(angle: roll, axis: CameraPoint(0, 0, 1))
                * simd_quatf(angle: -face.yaw, axis: CameraPoint(0, 1, 0))
                * simd_quatf(angle: .pi/2 + pitch, axis: CameraPoint(1, 0, 0))
        }
    }

    static func solve(_ mac: FaceFit?, _ phone: FaceFit?, offset: Float?) -> Self? {
        let a = Observation(mac), b = Observation(phone)
        guard let best = [a, b].compactMap({ $0 }).max(by: { $0.score < $1.score }) else { return nil }
        let jawOnly = Self(gape: best.gape, rotation: nil)
        guard let offset, offset.isFinite, (0.80...2.34).contains(abs(offset)),
              best.score > 0.09 else { return jawOnly }

        let camera = simd_quatf(angle: -offset, axis: CameraPoint(0, 1, 0))
        var shared = best.rotation
        if let b, b.score > (a?.score ?? 0) { shared = camera.inverse * b.rotation }
        if let a, let b, min(a.score, b.score) >= 0.15 * best.score {
            let other = camera.inverse * b.rotation
            // A left/right reversal or two unrelated frontal poses cannot
            // provide a single orientation. Keep the local anchors in charge.
            guard abs(simd_dot(a.rotation.vector, other.vector)) > cos(Float(0.36)) else { return jawOnly }
            shared = simd_slerp(a.rotation, other, b.score / (a.score + b.score))
        }
        return Self(gape: best.gape, rotation: shared)
    }

    /// Transfer the orientation, never pixel coordinates or distance. Keep
    /// each view's optical center and fitted axis lengths. Without an eye
    /// anchor, rotate about the skull/atlas joint to preserve the neck.
    func orient(_ skull: Bone, scale: Float, map: PoseMap) -> Bone {
        guard let rotation, skull.active, scale > 0.01 else { return skull }
        let anchored = map.face != nil || map.head != nil || map.envelope != nil
            || (map.joint("left_eye") != nil && map.joint("right_eye") != nil)
        let pivot = anchored ? CameraPoint(-0.66, -161.16, 1517.74) : Rig.discs[0]
        let size = CameraPoint(hypot(simd_length(skull.dx), scale * skull.depth.x),
                               hypot(simd_length(skull.dy), scale * skull.depth.y),
                               hypot(simd_length(skull.dz), scale * skull.depth.z))
        guard size.min() > 0.01, size.max().isFinite else { return skull }
        var result = Bone.basis(rotation, size, pivot: pivot, target: skull.camera(pivot, scale), scale: scale)
        result.side.z = skull.side.z
        return result
    }
}

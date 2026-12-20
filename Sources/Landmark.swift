import Foundation
import simd

/// Apple Vision joint in the original, unmirrored input. Stored in top-left
/// normalized coordinates, so x increases to the right and y increases down.
struct Landmark: Equatable {
    let x, y, confidence: Double
}

/// Pinhole calibration in the same unmirrored source pixels as PoseFrame.
/// A missing or implausible matrix leaves the ordinary camera fit intact.
struct CameraOptics: Equatable {
    let focal, center, size: SIMD2<Float>
    // A registered Vision projection can arrive on a later video frame.
    // Never renew its lifetime when it is registered again.
    var inferredAt: Double?
    init?(focal:SIMD2<Float>, center:SIMD2<Float>, size:SIMD2<Float>) {
        guard size.x.isFinite, size.y.isFinite, min(size.x,size.y)>0 else { return nil }
        let span=max(size.x,size.y)
        let range=(0.19*span)...(4.2*span)
        guard range.contains(focal.x), range.contains(focal.y),
              (0.8...1.25).contains(focal.x/focal.y),
              (0...size.x).contains(center.x), (0...size.y).contains(center.y),
              simd_distance(center, size*0.5)<span*0.35 else { return nil }
        self.focal=focal
        self.center=center
        self.size=size
    }
}

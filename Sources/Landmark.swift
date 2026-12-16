import Foundation

/// Apple Vision joint in the original, unmirrored input. Stored in top-left
/// normalized coordinates, so x increases to the right and y increases down.
struct Landmark {
    let x, y, confidence: Double
}

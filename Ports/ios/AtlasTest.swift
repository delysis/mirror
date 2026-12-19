import Foundation
import simd

/// Validate camera-free rig coordinates, independently of drawable resolution.
@main
enum AtlasTest {
    static func main() {
        let session = Session()
        precondition(!session.running && session.state == .off && session.pulseSource == .off)
        session.voice = false
        let frames = [V2(320,440),V2(390,660),V2(770,230),V2(768,920),V2(1150,740)]
        var count = 0
        for plate in Plate.allCases {
            session.plate = plate
            for size in frames {
                var snapshot = session.exposure
                precondition(snapshot.idle && snapshot.plate == plate && snapshot.frame == nil)
                let initial = snapshot.setup(size).0!
                let center = initial.transforms[0].point(0,1315)
                for angle:Float in [0,.pi/2,.pi,-.pi/2] {
                    for factor:Float in [0.65,1,3.5] {
                        snapshot.atlasYaw = angle
                        snapshot.atlasZoom = factor
                        snapshot.atlasCenter = 0.125
                        let (model,canvas) = snapshot.setup(size)
                        let rig = model!
                        precondition(canvas == size && rig.transforms.count == 175)
                        precondition(abs(rig.scale - factor * initial.scale) < 0.001)
                        precondition(rig.transforms.contains { $0.ink.w > 0 })
                        let origin = size * 0.5 + (center - size * 0.5) * factor + V2(0,0.125*size.y)
                        let shoulder = origin + V2(160 * cos(angle) * rig.scale,0)
                        for bone in rig.transforms {
                            precondition(simd_distance(bone.point(0,1315),origin) < 0.01)
                            precondition(simd_distance(bone.point(160,1315),shoulder) < 0.01)
                            precondition(abs(bone.depth.x + sin(angle)) < 0.001)
                        }
                        count += 1
                    }
                }
            }
        }
        for chapter in Chapter.allCases {
            session.begin(chapter)
            precondition(session.practice?.cue.chapter == chapter && session.plate == .radiant)
            precondition(!session.running && session.exposure.frame == nil)
            session.play()
            precondition(session.practice?.paused == true)
            session.finish()
            precondition(session.practice == nil)
        }
        print("PASS • \(count) atlas projections • \(Chapter.allCases.count) practice chapters • capture off")
    }
}

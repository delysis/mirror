// swiftc -swift-version 5 Sources/{Landmark,Registration}.swift Tests/RegistrationChecks.swift -o Tests/.registration-checks
// Tests/.registration-checks [full=standing.json partial=portrait.json hidden=blank.json ...]
import Foundation

@main
enum RegistrationChecks {
    struct VisionFrame: Decodable {
        struct Joint: Decodable { let x, y, confidence: Double }
        let width, height, personCount: Int
        let joints: [String: Joint]

        var status: String {
            var tracker = Registration()
            let marks = joints.mapValues { Landmark(x: $0.x, y: $0.y, confidence: $0.confidence) }
            guard let fit = tracker.update(joints: marks, people: personCount,
                                           width: width, height: height, time: 1) else { return "hidden" }
            return fit.partial ? "partial" : "full"
        }
    }
    struct Frame {
        var width = 1200
        var height = 880
        var center = CGPoint(x: 590, y: 235)
        var scale = 0.93
        var angle = 0.0
        var hips = true
        var length = 503.0

        func point(_ x: Double, _ descent: Double) -> CGPoint {
            CGPoint(x: center.x + scale * (x * cos(angle) - descent * sin(angle)),
                    y: center.y + scale * (x * sin(angle) + descent * cos(angle)))
        }
        func mark(_ x: Double, _ descent: Double, _ confidence: Double = 0.91) -> Landmark {
            let p = point(x, descent)
            return Landmark(x: p.x / Double(width), y: p.y / Double(height), confidence: confidence)
        }
        var landmarks: [String: Landmark] {
            var j = ["left_shoulder": mark(160, 0), "right_shoulder": mark(-160, 0),
                     "nose": mark(0, -146), "left_eye": mark(34, -175), "right_eye": mark(-34, -175)]
            if hips {
                j["left_hip"] = mark(88, length)
                j["right_hip"] = mark(-88, length)
            }
            return j
        }
        func feed(_ tracker: inout Registration, time: Double = 1.0, people: Int = 1, group: Bool = false,
                  edits: (inout [String: Landmark]) -> Void = { _ in }) -> TorsoFit? {
            var j = landmarks
            edits(&j)
            return tracker.update(joints: j, people: people, width: width, height: height, time: time, group: group)
        }
    }

    static func close(_ p: CGPoint, _ q: CGPoint, tolerance: Double = 1e-8) -> Bool {
        hypot(p.x - q.x, p.y - q.y) <= tolerance
    }
    static func main() throws {
        var tracker = Registration()
        let standard = Frame()
        var total = 0
        func expect(_ success: Bool, _ label: String) {
            if !success { fatalError("Failed: " + label) }
            total += 1
        }

        // Individual observations in a group can be farther from the
        // lens. Here, a mid-frame torso must have all four anchors.
        for h in [480, 720, 1080] {
            let span = max(27, 0.05 * Double(h))
            let small = Frame(height: h, scale: span / 320)
            expect(small.feed(&tracker) == nil, "Solo scale gate")
            expect(small.feed(&tracker, group: true)?.partial == false, "Distant group member")
            expect(small.feed(&tracker, people: 2, group: true) == nil, "Unseparated people")
            for key in ["left_shoulder","right_shoulder","left_hip","right_hip","nose"] {
                expect(small.feed(&tracker, group: true) { $0[key] = nil } == nil, "Missing distant anchor")
                expect(small.feed(&tracker, group: true) { marks in
                    let p=marks[key]!
                    marks[key]=Landmark(x:p.x, y:p.y, confidence:0.39)
                } == nil, "Weak distant anchor")
            }
            let tiny = Frame(height: h, scale: max(25, 0.039 * Double(h)) / 320)
            expect(tiny.feed(&tracker, group: true) == nil, "Unresolved group member")
            expect(small.feed(&tracker, group: true) { $0["left_hip"] = small.mark(88, -300) } == nil, "Inconsistent torso")
        }
        // A distant person should not blink out on the way closer when
        // the shoulders clear the absolute limit before the relative one.
        for h in [360, 480, 720, 1080] {
            let limit = max(18, 0.025 * Double(h))
            for group in [false, true] {
                func distant(_ span: Double, _ edit: (inout [String: Landmark]) -> Void = { _ in }) -> TorsoFit? {
                    let f = Frame(height: h, center: CGPoint(x: 620, y: 112), scale: span / 320)
                    tracker.reset()
                    return f.feed(&tracker, group: group) { j in
                        for (side, x) in [("left", 88.0), ("right", -88.0)] {
                            j[side + "_knee"] = f.mark(x, 924)
                            j[side + "_ankle"] = f.mark(x, 1347)
                            j[side + "_elbow"] = f.mark(2 * x, 260)
                        }
                        edit(&j)
                    }
                }
                for span in stride(from: limit + 0.5, through: max(30, Double(h) * 0.045), by: 1) {
                    expect(distant(span)?.partial == false, "A hole in the distant approach")
                }
                expect(distant(limit - 0.5) == nil, "Too small to resolve")
                for key in ["right_ankle", "left_knee", "left_eye", "nose", "right_hip"] {
                    expect(distant(limit + 1) { $0[key] = nil } == nil, "Weak distant support")
                }
                expect(distant(limit + 1) { j in
                    for name in ["hip", "knee", "ankle"] {
                        for side in ["left_", "right_"] {
                            let v = j[side + name]!
                            j[side + name] = Landmark(x: v.x + 0.006, y: v.y, confidence: v.confidence)
                        }
                    }
                } == nil, "Borrowed waist and legs")
            }
        }
        // Low light can weaken the nose and one hip at the same time.
        // Exercise both sides, including the weak shoulders from the
        // distant entrance replay. Reject conflicting or borrowed points.
        for side in [-1.0, 1.0] {
            for weak in [true, false] {
                let frame = Frame(width: 1280, height: 720, center: CGPoint(x: 455, y: 292), scale: 1)
                let key = side > 0 ? "left_hip" : "right_hip"
                func dim(_ edits: (inout [String: Landmark]) -> Void = { _ in }, group: Bool = true) -> TorsoFit? {
                    tracker.reset()
                    return frame.feed(&tracker, group: group) { j in
                        j = ["left_shoulder": frame.mark(45, 2, weak ? 0.27 : 0.72),
                             "right_shoulder": frame.mark(-42, 0, weak ? 0.30 : 0.86),
                             "left_eye": frame.mark(5, -38, 0.60), "right_eye": frame.mark(-10, -45, 0.66),
                             "nose": frame.mark(-4, -36, 0.26), "neck": frame.mark(0, -3, 0.43),
                             "root": frame.mark(5, 102, weak ? 0.38 : 0.78),
                             key: frame.mark(5 + side * 27, 105, 0.69)]
                        edits(&j)
                    }
                }
                expect(dim()?.partial == true, "Dim group observation")
                expect(dim({ $0["nose"] = nil })?.partial == true, "Missing nose")
                expect(dim(group: false) == nil, "Keep solo gate")
                for name in [key, "root", "left_eye", "right_eye"] {
                    expect(dim({ $0[name] = nil }) == nil, "Missing support " + name)
                }
                expect((dim({ $0["neck"] = nil }) != nil) == !weak, "Uncorroborated weak shoulders")
                expect(dim({ $0[key] = frame.mark(5 - side * 27, 105) }) == nil, "Wrong hip")
                expect(dim({ $0["neck"] = frame.mark(32, 1) }) == nil, "Borrowed neck")
                expect(dim({ $0["nose"] = frame.mark(2, 47, 0.28) }) == nil, "Contradictory nose")
                expect(dim({ $0["root"] = frame.mark(51, 102) }) == nil, "Borrowed waist")
            }
        }

        // At very low light only one distant person may survive. Neither
        // the current person count nor the shoulder width alone can tell
        // whether Vision has resolved their full body.
        for (span, length) in [(18.4, 45.4), (24.8, 53.6)] {
            let f = Frame(height: 720, scale: 1.0)
            func standing(_ edits: (inout [String: Landmark]) -> Void = { _ in }, group: Bool = false) -> TorsoFit? {
                tracker.reset()
                return f.feed(&tracker, group: group) { j in
                    j["nose"] = f.mark(0, -18)
                    for (side, sign) in [("left", 1.0), ("right", -1.0)] {
                        j[side + "_eye"] = f.mark(sign * 1.2, -20)
                        j[side + "_shoulder"] = f.mark(sign * span * 0.5, 0)
                        j[side + "_hip"] = f.mark(sign * 5, length)
                        j[side + "_knee"] = f.mark(sign * 5, 1.8 * length)
                        j[side + "_ankle"] = f.mark(sign * 5, 2.6 * length)
                    }
                    edits(&j)
                }
            }
            for group in [false, true] {
                let fit = standing(group: group)
                expect(fit?.partial == false, "Resolved small full body")
                expect(fit.map { close($0.project(x: 0, z: 812), f.point(0, length)) } == true, "Distant hip axis")
                for name in ["left_knee","right_knee","left_ankle","right_ankle","nose","left_eye","right_eye","left_hip","right_hip"] {
                    expect(standing({ $0[name] = nil }, group: group) == nil, "Incomplete distant body")
                }
                // The only detected person in a dim group can have both
                // ankles and one knee hidden. Test each diagonal separately.
                for (near, far, side) in [("left", "right", 1.0), ("right", "left", -1.0)] {
                    // At the back of a group, a bent knee and a turned head
                    // each dropped a well-supported body, even in isolation.
                    let size = length * 320 / 503
                    func lunge(bend: Bool = true, turn: Bool = true,
                               _ change: (inout [String: Landmark]) -> Void = { _ in }) -> TorsoFit? {
                        standing({ j in
                            j["left_hip"] = f.mark(0.27 * size, length)
                            j["right_hip"] = f.mark(-0.27 * size, length)
                            let x = 0.27 * size + 0.72 * length
                            if bend {
                                j[near + "_knee"] = f.mark(side * x, 1.16 * length)
                                j[near + "_ankle"] = f.mark(side * x, 2.02 * length)
                                j[far + "_knee"] = f.mark(-side * x, 1.55 * length)
                                j[far + "_ankle"] = f.mark(-side * (x + 0.65 * length), 2.05 * length)
                            }
                            if turn {
                                j[near + "_eye"] = f.mark(side * 0.31 * size, -0.55 * size)
                                j[far + "_eye"] = f.mark(side * 0.25 * size, -0.55 * size)
                                j["nose"] = f.mark(side * 0.32 * size, -0.45 * size)
                            }
                            j[far + "_ear"] = f.mark(-side * (turn ? 0.10 : 0.24) * size, -0.52 * size)
                            change(&j)
                        }, group: group)
                    }
                    expect(lunge()?.partial == false, "Distant lunge with a head turn")
                    expect(lunge(turn: false)?.partial == false, "Supported outward bend")
                    expect(lunge(bend: false)?.partial == false, "Supported head turn")
                    expect(lunge(bend: false) { j in
                        j["left_hip"] = f.mark(0.19 * size, length)
                        j["right_hip"] = f.mark(-0.19 * size, length)
                    } == nil, "Oblique torso must reach the profile tracker")
                    expect(lunge { $0[far + "_ear"] = nil } == nil, "Unsupported eye displacement")
                    expect(lunge { $0[far + "_ear"] = f.mark(side * size, -18) } == nil, "Reversed ear")
                    expect(lunge { $0[near + "_ankle"] = nil } == nil, "Bent thigh without its foot")
                    expect(lunge { $0[far + "_ankle"] = nil } == nil, "No supporting leg")
                    expect(lunge { $0[near + "_ankle"] = f.mark(0, length * 1.8) } == nil, "Crossed shin")
                    expect(lunge { $0[near + "_ankle"] = f.mark(side * length, length * 1.2) } == nil, "Flat shin")
                    expect(lunge { $0[far + "_knee"] = f.mark(-side * length, 1.1 * length) } == nil, "Two flat thighs")
                    expect(lunge { $0[near + "_eye"] = $0[far + "_eye"] } == nil, "Collapsed eyes")
                    expect(lunge { $0["nose"] = f.mark(side * 0.25 * size, -0.45 * size) } == nil, "Nose opposes gaze")
                    func obstructed(_ change: (inout [String: Landmark]) -> Void = { _ in }) -> TorsoFit? {
                        standing({ j in
                            j["left_ankle"] = nil
                            j["right_ankle"] = nil
                            j[near + "_knee"] = nil
                            j[near + "_elbow"] = f.mark(side * span, length * 0.5)
                            change(&j)
                        }, group: group)
                    }
                    expect(obstructed()?.partial == false, "Lost distant diagonal")
                    expect(obstructed { $0[near + "_elbow"] = f.mark(side * span, length * 2) } == nil, "Borrowed elbow")
                    expect(obstructed { $0[far + "_knee"] = f.mark(0, length) } == nil, "Collapsed thigh")
                    expect(obstructed { $0[near + "_ankle"] = f.mark(0, -length) } == nil, "Borrowed foot")
                    expect(obstructed { $0["left_eye"] = nil } == nil, "Face missing")
                    expect(obstructed { $0["nose"] = f.mark(span, -18) } == nil, "Other face")
                    expect(obstructed { $0[near + "_knee"] = f.mark(0, length * 3) } == nil, "Contradictory knee")
                    expect(obstructed { $0[far + "_elbow"] = $0.removeValue(forKey: near + "_elbow") } == nil, "Same side")
                }
                // Foreshortening in a chair preserves the left/right baseline.
                func chair(_ change: (inout [String: Landmark]) -> Void = { _ in }) -> TorsoFit? {
                    standing({ j in
                        for (side, x) in [("left", 5.0), ("right", -5.0)] {
                            j[side + "_knee"] = f.mark(x, 1.32 * length)
                            j[side + "_ankle"] = f.mark(x, 2.12 * length)
                        }
                        change(&j)
                    }, group: group)
                }
                expect(chair()?.partial == false, "Supported short thighs")
                expect(chair { $0["right_ankle"] = nil } == nil, "Unsupported seated foot")
                expect(chair { $0["right_knee"] = f.mark(8, length * 1.32) } == nil, "Swapped seated knee")
                expect(chair { $0["right_ankle"] = f.mark(7, length * 2.12) } == nil, "Swapped seated foot")
                expect(chair { j in
                    for (side, x) in [("left", 5.0), ("right", -5.0)] {
                        let shifted = x + 0.21 * length
                        j[side + "_hip"] = f.mark(shifted, length)
                        j[side + "_knee"] = f.mark(shifted, 1.32 * length)
                        j[side + "_ankle"] = f.mark(shifted, 2.12 * length)
                    }
                } == nil, "Another person's seated lower body")
                for y in [-10.0, length + 4, length * 4] {
                    expect(standing({ $0["left_knee"] = f.mark(5, y) }, group: group) == nil, "Conflicting leg")
                }
                expect(standing({ $0["right_shoulder"] = f.mark(0, 0) }, group: group) == nil, "Collapsed shoulders")
                expect(standing({ $0["right_hip"] = f.mark(6, length) }, group: group) == nil, "Reversed hips")
            }
        }

        // In a 720p group, two small faces were tracked all the way to
        // the lower edge. Both rigs vanished as the hips went off-screen.
        for span in [33.0, 42.0] {
            let crop = Frame(height: 720, center: CGPoint(x: 645, y: 666), scale: span / 320, hips: false)
            expect(crop.feed(&tracker, group: true)?.partial == true, "Distant bottom crop")
            expect(crop.feed(&tracker) == nil, "Solo bottom crop")
            for key in ["left_eye", "right_eye", "nose", "right_shoulder", "left_shoulder"] {
                expect(crop.feed(&tracker, group: true) { $0[key] = nil } == nil, "Unconfirmed crop")
            }
            for key in ["left_hip", "right_hip", "root", "right_knee", "left_knee"] {
                expect(crop.feed(&tracker, group: true) { $0[key] = crop.mark(0, 200) } == nil, "Conflicting crop")
            }
            expect(crop.feed(&tracker, group: true) { j in
                j["left_eye"] = crop.mark(130, -175)
                j["right_eye"] = crop.mark(62, -175)
                j["nose"] = crop.mark(96, -146)
            } == nil, "Neighbor's face")
            expect(crop.feed(&tracker, group: true) { j in
                let left = j["left_eye"]
                j["left_eye"] = j["right_eye"]
                j["right_eye"] = left
            } == nil, "Reversed eyes")
        }
        let narrow = Frame(height: 720, scale: 27.0 / 320, length: 580)
        expect(narrow.feed(&tracker, group: true)?.partial == false, "Resolved vertical axis")
        expect(narrow.feed(&tracker, group: true) { $0["left_eye"] = nil } == nil, "Unconfirmed vertical axis")
        expect(narrow.feed(&tracker) == nil, "Narrow solo")
        for angle in [-0.44, 0.0, 0.24, 0.40] {
            for scale in [0.49, 0.94] {
                tracker.reset()
                let f = Frame(scale: scale, angle: angle)
                let fit = f.feed(&tracker)!
                expect(!fit.partial, "Four anchors")
                expect(close(fit.origin, f.center), "Shoulder center")
                expect(close(fit.project(x: -160, z: 1315), f.point(-160, 0)), "Right shoulder")
                expect(close(fit.project(x: 160, z: 1315), f.point(160, 0)), "Left shoulder")
                expect(close(fit.project(x: 0, z: 812), f.point(0, 503)), "Hip midpoint")
                expect(close(fit.project(x: 24, z: 1231), f.point(24, 84)), "Heart inside chest")
            }
        }
        tracker.reset()
        let lean = standard.feed(&tracker) { j in
            j["left_hip"] = standard.mark(88 + 90, 471)
            j["right_hip"] = standard.mark(-88 + 90, 471)
        }!
        expect(close(lean.project(x: 0, z: 812), standard.point(90, 471)), "Lateral lean")
        expect(close(lean.project(x: 0, z: 1063.5), standard.point(45, 235.5)), "Interpolated centerline")
        tracker.reset()
        let cropped = Frame(height: 480, hips: false)
        let desk = cropped.feed(&tracker)!
        expect(desk.partial, "Desk fallback")
        expect(close(desk.project(x: -80, z: 1200), cropped.point(-80, 115)), "Desk prior")
        expect(cropped.feed(&tracker, time: 1.1) { $0.removeValue(forKey: "nose") } != nil, "Head cropped")
        expect(standard.feed(&tracker, time: 1.2) { $0.removeValue(forKey: "right_hip") }?.partial == true, "Unilateral hip")
        expect(standard.feed(&tracker, time: 1.3) { $0["left_hip"] = standard.mark(88, 503, 0.04) }?.partial == true, "Hip confidence")
        expect(standard.feed(&tracker, time: 1.4, people: 0) == nil, "Empty scene")
        expect(standard.feed(&tracker, people: 2) == nil, "Second person")
        expect(standard.feed(&tracker) { $0.removeValue(forKey: "left_shoulder") } == nil, "Shoulder missing")
        expect(standard.feed(&tracker) { $0["right_shoulder"] = standard.mark(-160, 0, 0.06) } == nil, "Shoulder confidence")
        expect(standard.feed(&tracker) { $0["left_shoulder"] = Landmark(x: .nan, y: 0.5, confidence: 1) } == nil, "NaN")
        expect(standard.feed(&tracker) { $0["right_shoulder"] = Landmark(x: 1.2, y: 0.5, confidence: 1) } == nil, "Out of bounds")
        expect(standard.feed(&tracker) { $0["left_shoulder"] = standard.mark(-185, 0) } == nil, "Reversed")
        expect(standard.feed(&tracker) { $0["left_shoulder"] = standard.mark(-155, 0) } == nil, "Collapsed line")
        expect(standard.feed(&tracker) { j in
            j["left_shoulder"] = standard.mark(58, 0); j["right_shoulder"] = standard.mark(-58, 0)
        } == nil, "Profile")
        expect(standard.feed(&tracker) { j in
            j["left_hip"] = standard.mark(-88, 503); j["right_hip"] = standard.mark(88, 503)
        } == nil, "Crossed hips")
        expect(standard.feed(&tracker, time: .infinity) == nil, "Invalid timestamp")
        _ = standard.feed(&tracker)
        expect(standard.feed(&tracker, time: 0.9) == nil, "Old frame")
        expect(standard.feed(&tracker, time: 1) == nil, "Duplicate frame")
        let changed = Frame(center: CGPoint(x: 595, y: 235))
        let filtered = changed.feed(&tracker, time: 1.03)!
        expect(filtered.origin.x > 590 && filtered.origin.x < 594, "Low-speed jitter smoothing")
        let quick = Frame(center: CGPoint(x: 650, y: 235))
        expect(close(quick.feed(&tracker, time: 1.07)!.origin, quick.center, tolerance: 2), "Fast response")
        expect(close(standard.feed(&tracker, time: 2)!.origin, standard.center), "Gap resets")
        _ = standard.feed(&tracker, time: 2.01, people: 0)
        expect(close(changed.feed(&tracker, time: 2.02)!.origin, changed.center), "Loss resets")
        let different = Frame(width: 1160, center: CGPoint(x: 589, y: 235))
        expect(close(different.feed(&tracker, time: 2.03)!.origin, different.center), "Resolution change")
        tracker.reset()
        let short = Frame(length: 410)
        let chest = Frame(hips: false)
        let a = short.feed(&tracker)!.project(x: 0, z: 1150)
        let b = chest.feed(&tracker, time: 1.03)!.project(x: 0, z: 1150)
        expect(close(a, b, tolerance: 1.5), "Cropped hips do not pop")
        let c = short.feed(&tracker, time: 1.06)!.project(x: 0, z: 1150)
        expect(close(a, c, tolerance: 1.5), "Hips return smoothly")
        for argument in CommandLine.arguments.dropFirst() {
            let pair = argument.split(separator: "=", maxSplits: 1)
            guard pair.count == 2 else { fatalError("Expected status=fixture.json") }
            let url = URL(fileURLWithPath: String(pair[1]))
            let frame = try JSONDecoder().decode(VisionFrame.self, from: Data(contentsOf: url))
            let status = frame.status
            expect(status == pair[0], "\(url.lastPathComponent) gave \(status), expected \(pair[0])")
        }
        print("PASS · \(total) registration checks")
    }
}

import Foundation

extension StudyPath {
    /// A map visit is local, even at the two landmarks used to enter Whole.
    func practice(for target: StudyTarget) -> StudyTarget {
        if let stop = guided.first(where: { $0.key == target.key }) { return stop }
        if let stop = tour.first(where: { $0.key == target.key }) { return stop }
        return StructurePractice(target).stop
    }
}

/// The atlas supplies the exact surface. Locate names a landmark on that
/// model. Inhabit and Integrate invite a sense of the surrounding volume,
/// including for small or deep parts that can't be picked out by feel.
private struct StructurePractice {
    let target: StudyTarget
    let label, part, side: String

    init(_ target: StudyTarget) {
        self.target = target
        label = (target.name.prefix(1).lowercased() + target.name.dropFirst())
            .replacingOccurrences(of:" of left ", with:" of the left ")
            .replacingOccurrences(of:" of right ", with:" of the right ")
        // Both "left femur" and "long head of left biceps femoris" occur.
        side = label.contains("left ") ? "left " : label.contains("right ") ? "right " : ""
        part = side.isEmpty ? label : label.replacingOccurrences(of: side, with: "")
    }

    private var profile: StudyOrbit { StudyOrbit(yaw: side == "right " ? -.pi/2 : .pi/2) }
    private var back: StudyOrbit { StudyOrbit(yaw: .pi) }
    private var below: StudyOrbit { StudyOrbit(pitch: -.pi/2) }

    private func visit(_ locate: String, _ inhabit: String, _ integrate: String,
                       from view: StudyOrbit? = nil) -> StudyTarget {
        StudyTarget(id:target.id, region:target.region, kind:target.kind, name:target.name,
                    ranges:target.ranges, focus:target.focus, cues:[locate,inhabit,integrate],
                    initial:view ?? target.initial, stage:target.stage)
    }

    var stop: StudyTarget {
        switch target.region {
        case "Hands", "Feet": return extremity
        case "Legs": return leg
        case "Pelvis": return pelvis
        case "Back", "Neck": return spine
        case "Shoulders", "Arms": return arm
        case "Abdomen", "Chest": return trunk
        case "Head", "Mouth": return head
        default: return target
        }
    }

    private var extremity: StudyTarget {
        let hand = target.region == "Hands"
        let area = hand ? "hand" : "foot"
        let base = hand ? "palm" : "sole"
        if let split = label.range(of:"phalanx of the ") {
            let digit = label[split.upperBound...]
            if part.hasPrefix("distal") {
                return visit("Find the little bone between the nail and the pad of your \(digit).",
                             "Settle just inside the pad. Can you sense the depth from there to the nail?",
                             "Let the whole \(side)\(area) come into view. What remains of that small place at the tip?")
            }
            let segment = part.hasPrefix("middle") ? "middle segment between the two small joints" : "first segment just beyond the base"
            return visit("Follow your \(digit) out from the \(base). Find the \(segment).",
                         "Let this part of your \(digit) rest. Sense a little space between its two sides.",
                         "Include the tip and the \(base) at once. Can you stay in the space along the way?")
        }
        if let split = label.range(of:" · ") {
            let digit = label[..<split.lowerBound]
            let joint = label[split.upperBound...]
            return visit("Trace your \(digit) from the \(base) out to the \(joint). Look where the two bones meet.",
                         "Let the joint be still. Sense a little way into the \(digit) on either side of that meeting.",
                         "Include the rest of the \(side)\(area). Can you let your eyes wander and still be here?")
        }
        if part.contains("metacarpal") || part.contains("metatarsal") {
            let digit = switch part.split(separator:" ").first {
            case "first": hand ? "thumb" : "big toe"
            case "second": hand ? "index finger" : "second toe"
            case "third": hand ? "middle finger" : "third toe"
            case "fourth": hand ? "ring finger" : "fourth toe"
            default: hand ? "little finger" : "little toe"
            }
            return visit("Follow your \(side)\(digit) back to the long bone inside the \(area). Trace it toward the \(hand ? "wrist" : "heel").",
                         "Come inside the \(base) along that line. How far can you settle in from the surface?",
                         "Keep the length from the \(digit) in reach as you let the \(base) widen to both edges.")
        }
        if hand && target.kind == "Bone" {
            let row = switch part {
            case "trapezium", "trapezoid", "scaphoid": "on the thumb side"
            case "pisiform", "hamate", "triquetral": "on the little finger side"
            default: "near the middle"
            }
            return visit("Look across the small bones of the wrist. Find the \(label) \(row).",
                         "Settle in at that edge of the palm, where the hand meets the forearm. How much depth do you sense?",
                         "Include both wrists, the palms and the weight of your arms.")
        }
        if hand {
            let place = part.contains("pollicis") ? "the base of the thumb" :
                        part.contains("minimi") ? "the little finger edge" : "the spaces between the long bones"
            return visit("Find the \(label). Look where the fibers run near \(place).",
                         "Let your \(side)hand be heavy. From inside the palm, notice what you can feel near \(place).",
                         "Let the fingertips join the palm. Do you lose this spot when you include the other hand?",
                         from:part.contains("dorsal") ? back : nil)
        }
        if target.kind == "Bone" {
            let place = switch part {
            case "talus": "above the heel, between the two sides of the ankle"
            case "cuboid bone": "on the little toe side, just ahead of the heel"
            case "navicular bone of the foot": "on the big toe side of the arch"
            default: "in the row of small wedges across the instep"
            }
            return visit("Find the \(label) \(place).",
                         "Come into your \(side)foot from above. Where does the inside of the foot begin to feel familiar?",
                         "Sense down through the arch to the space below it. Include both heels and all the toes.")
        }
        let top = part.hasPrefix("extensor")
        let place = part.contains("hallucis") ? "the big toe" : part.contains("minimi") ? "the little toe" : "the smaller toes"
        return visit("Trace back from \(place) along the \(top ? "top of the foot" : "sole"). Find the \(label).",
                     "What is it like inside the foot here with the toes at rest? Let the contact underneath be easy.",
                     "Include \(place), the heel and the ankle. Sense the other foot as you look around.", from:top ? nil : below)
    }

    private var leg: StudyTarget {
        if target.kind == "Bone" {
            let place = switch part {
            case "femur": "from the socket in the pelvis to the knee"
            case "patella": "in front of the knee, above the shin"
            case "tibia": "from the broad top of the shin to the inner ankle"
            default: "on the outside of the lower leg, down to the outer ankle"
            }
            return visit("Look at the \(label) \(place).",
                         "Sense the front of this part of your \(side)leg. Where can you settle a little deeper toward the bone?",
                         "Allow the knee, hip and ankle to come together in one sense of the leg.")
        }
        if part.contains("gastrocnemius") || ["plantaris", "popliteus", "tibialis posterior"].contains(part) || part.hasPrefix("flexor") {
            return visit("Start behind the knee. Find the \(label) and follow its length in the calf.",
                         "Rest inside the back of the \(side)leg. How far toward the shin does that sense of rest extend?",
                         "Keep the calf in reach as you feel down to the heel and up into the thigh.", from:back)
        }
        if part.hasPrefix("extensor") || part.hasPrefix("fibularis") || part == "tibialis anterior" {
            return visit("Find the \(label) alongside the shin. Follow its path toward the ankle.",
                         "Let the foot rest. Can you be right inside the strip of space beside your \(side)shin?",
                         "Include the top of the foot and the back of the calf. Feel how broad the lower leg is.")
        }
        if part.hasPrefix("semi") || part.contains("biceps femoris") {
            let edge = part.hasPrefix("semi") ? "inner" : "outer"
            return visit("Follow the \(label) down the back of the thigh toward the \(edge) side of the knee.",
                         "Sense the underside of the \(side)thigh. Come into the leg a little way from that surface.",
                         "Include the sitting bone and the back of the knee at the same time.", from:back)
        }
        if part.hasPrefix("adductor") || ["pectineus", "gracilis"].contains(part) {
            return visit("Look just below the pelvis. Follow the \(label) along the inside of the thigh.",
                         "Let your attention settle inside the \(side)thigh near the inner seam. Give it time.",
                         "Include the other thigh. Can you feel both legs and the space between them?")
        }
        let course = switch part {
        case "tensor fasciae latae": "at the outer edge of the upper thigh, just below the rim of the hip"
        case "sartorius": "on a diagonal from the outside of the hip toward the inside of the knee"
        case "vastus medialis": "above the kneecap on the inner side of the thigh"
        case "vastus lateralis": "along the outside of the thigh toward the kneecap"
        default: "along the front of the thigh toward the kneecap"
        }
        return visit("Find the \(label) \(course).",
                     "Let your \(side)thigh have weight. Can you settle inside the space between the hip crease and the kneecap?",
                     "Notice the length and width of both thighs while you feel the support beneath you.")
    }

    private var pelvis: StudyTarget {
        if part.hasSuffix("coccygeus") || part == "puborectalis" {
            return visit("Look into the base of the pelvis from below. Find the \(label) inside the ring of bone.",
                         "If comfortable, rest just inside the \(side)sitting bone. A quiet sense of the area is enough.",
                         "Feel both feet and the support beneath you. How much of the pelvic bowl is still present?", from:below)
        }
        if part.hasPrefix("gluteus") {
            return visit("Find the \(label) between the back of the pelvis and the outside of the thigh.",
                         "Come inside the curve of the \(side)hip. Where is it easiest to let the weight of this side settle?",
                         "Include both sides of the seat and the low back as you take in the room behind you.", from:profile)
        }
        if part == "iliacus" || part == "psoas major" {
            let start = part == "iliacus" ? "the inner surface of the hip bone" : "beside the lower spine"
            return visit("Trace the \(label) from \(start) down toward the front of the hip.",
                         "Rest inside the \(side)hip crease. Notice the depth between the lower belly and the back of the pelvis.",
                         "Include both legs and let the breath move in your belly in its own time.")
        }
        if target.kind == "Muscle" {
            return visit("Find the \(label) deep near the hip socket. Follow it toward the top of the thigh bone.",
                         "Rest a little way inside the \(side)hip. Is there a place where you feel the thigh join the trunk?",
                         "Keep that meeting place in reach as you include both sockets and the whole seat.", from:back)
        }
        return target
    }

    private var spine: StudyTarget {
        let neck = target.region == "Neck"
        if target.kind != "Muscle" {
            let locate: String
            if target.kind == "Bone" {
                locate = "Find the \(label). Follow the curve of the spine a little way above and below that level."
            } else {
                locate = target.cues[0]
            }
            if neck {
                return visit(locate, "With the head resting as it is, notice the depth from the back of the neck to the throat at this height.",
                             "Can you stay in the neck as you include the space between the ears and the tops of both shoulders?")
            }
            let waist = part.contains("lumbar") || part.hasPrefix("l")
            return visit(locate,
                         waist ? "Rest inside the back of your waist. Can you sense the space forward from here into the belly?" :
                                 "Come into your back here. Feel out to both sides, in the direction the ribs curve.",
                         waist ? "Let the waist and the whole pelvic bowl be present through one easy breath." :
                                 "Include the front of the chest at the same height. How much of the space between stays present?")
        }
        if neck {
            if part.contains("hyoid") || part == "sternothyroid" {
                return visit("Find the \(label) near the throat. Look where it runs in relation to the small hyoid bone under the jaw.",
                             "Sense the \(side)side of the throat. What do you notice in the quiet before speaking?",
                             "Let the inside of the mouth and the upper chest be here too.", from:profile)
            }
            if part.contains("scalenus") || part == "sternocleidomastoid" {
                return visit("Find the \(label) on the side of the neck. Trace it toward the top of the chest.",
                             "Rest inside the \(side)side of the neck, between the ear and the collarbone.",
                             "Feel the breadth of the shoulders as you listen to sounds on both sides.", from:profile)
            }
            return visit("Find the \(label) beside the upper spine. Look toward the underside of the skull.",
                         "Let your attention settle inside the \(side)side of the neck. Where do you sense the weight of your head?",
                         "Include the base of the head and the space down through the neck to the upper back.", from:profile)
        }
        if part.contains("trapezius") || part.hasPrefix("rhomboid") || part == "levator scapulae" {
            return visit("Find the \(label). Look where it approaches the \(side)shoulder blade.",
                         "Let the arm rest. Can you settle in from the surface of your back toward the blade?",
                         "Sense both blades at once and include the front of the chest.")
        }
        if part == "latissimus dorsi" {
            return visit("Trace the \(label) from the back of the armpit out across the back of the ribs.",
                         "Sense the \(side)side of your back from the arm down to the waist. Which part feels easiest to inhabit?",
                         "Stay in that patch as you let the other side come into awareness.")
        }
        return visit("Look along the \(side)side of the spine. Find the two ends of the \(label).",
                     "Settle just to the \(side)of center. How far up or down your back does that sense of being here extend?",
                     "Include the two sides of the spine as you feel the movement of breath in the back ribs.")
    }

    private var arm: StudyTarget {
        if target.region == "Shoulders" {
            if part.contains("clavicular joint") || part == "clavicle" {
                let place = part.hasPrefix("acromio") ? "at the shoulder end of the collarbone" :
                            part.hasPrefix("sterno") ? "where the collarbone meets the breastbone" : "across the top of the chest"
                return visit("Find the \(label) \(place).",
                             "Rest in the space under your \(side)collarbone. Where do you first sense the movement of breath?",
                             "Feel across the tops of both lungs as you include the weight of your arms.")
            }
            if part.contains("deltoid") {
                return visit("Trace the \(label) over the cap of the shoulder toward the upper arm.",
                             "Come inside the roundness of your \(side)shoulder. Let the arm hang or rest on its support.",
                             "Can you feel both shoulders and the space across the back of your neck?")
            }
            return visit("Find the \(label). Look along the shoulder blade toward the arm socket.",
                         "Come into the space between your \(side)arm and the spine. Let the back of the chest have width.",
                         "Include the arm all the way down to the hand. Where can you still feel the shoulder?", from:back)
        }
        if part == "humerus" || part.contains("brachii") || part.hasSuffix("brachialis") {
            let rear = part.contains("triceps")
            return visit("Follow the \(label) along the \(rear ? "back of the " : "")upper arm, between the shoulder and elbow.",
                         "Let your \(side)arm be heavy. Notice the space between the skin and the middle of the upper arm.",
                         "Keep the elbow and shoulder in reach as the whole side of the chest comes into awareness.", from:rear ? back : nil)
        }
        let rear = part.hasPrefix("extensor") || part == "anconeus"
        let place = switch part {
        case "ulna": "along the little finger side of the forearm"
        case "radius": "along the thumb side of the forearm"
        case "anconeus": "beside the point of the elbow"
        case "pronator quadratus": "across the forearm just above the wrist"
        default: rear ? "on the back of the forearm" : "between the elbow and wrist"
        }
        return visit("Find the \(label) \(place). Compare its position with the two edges of the wrist.",
                     "Rest inside the \(side)forearm. Can you let the hand be quiet while you feel the depth here?",
                     "Include the bend of the elbow and the palm. Notice what stays as you look up.", from:rear ? back : nil)
    }

    private var trunk: StudyTarget {
        if target.region == "Abdomen" && target.kind == "Muscle" {
            let place = part == "external oblique" ? "the side of the waist" : "the front of the belly"
            return visit("Trace the \(label) along \(place) between the ribs and pelvis.",
                         "Settle into the \(side)side of your belly. Let a breath come and go in its own time.",
                         "Include the back of your waist and both hip sockets. What remains present as you breathe?")
        }
        if part.hasSuffix(" rib") {
            return visit("Trace the \(label) from the spine around the side to its other end. Look at the spaces beside it.",
                         "From inside the \(side)side of the chest, notice how much or how little moves with a breath.",
                         "Include the other side at this height. Can you stay in both as you see the room?", from:profile)
        }
        if target.kind == "Bone" {
            let place = part == "manubrium" ? "top of the breastbone, between the collarbones" : "lower tip of the breastbone"
            return visit("Find the \(label) at the \(place).",
                         "Let attention settle behind this small part of the breastbone. Is the center of the chest easy to stay in?",
                         "Let the ribs on both sides and the back of the chest come into awareness.")
        }
        if part.contains("pectoralis") {
            return visit("Trace the \(label) across the front of the chest toward the shoulder.",
                         "Let the arm rest. Sense the depth under your \(side)collarbone, toward the ribs.",
                         "Feel the breadth of the chest all the way to both arms. Let the breath move on its own.")
        }
        return target
    }

    private var head: StudyTarget {
        if target.region == "Mouth" {
            if part == "mandible" || part.contains("masseter") || part.contains("pterygoid") || target.kind == "Joint" {
                return visit("Find the \(label). Look along the lower jaw toward its hinge in front of the ear.",
                             "Let the weight of your jaw settle. Can you feel the \(side)hinge area from just inside your face?",
                             "Include both hinges, the chin and the space inside the mouth.", from:profile)
            }
            if target.kind == "Muscle" {
                let name = part.hasPrefix("digastric") ? "\(part.hasSuffix("anterior") ? "front" : "back") part of the \(side)digastric" : label
                return visit("Look up under the jaw. Find the \(name) near the floor of the mouth.",
                             "Settle into the space beneath the tongue. Feel the jaw on either side of it.",
                             "Include the throat and lips. What remains present here as you listen to a sound?", from:below)
            }
            return target
        }
        switch part {
        case "stapes", "incus", "malleus":
            return visit("Look deep inside the \(side)ear. Find the \(part) among the tiny bones of the middle ear.",
                         "Let the picture fade. Can you listen from inside this ear, even if all you feel is the area around it?",
                         "Include the other ear and the space between them. Let a sound come to you.", from:profile)
        case "parietal bone", "occipitalis", "aponeurosis of epicranius":
            return visit("Find the \(label) on the curve of the head. Look toward the crown.",
                         "Rest inside the curve of your head here. Let the space down to the level of the ears fill in.",
                         "Can you include the whole volume of the head and still feel the soles of the feet?", from:back)
        case "nasalis", "procerus", "vomer", "ethmoid", "nasal bone", "inferior nasal concha":
            return visit("Place the \(label) in relation to the bridge of the nose and the space behind it.",
                         "Settle just inside the nose. Where do you first notice a hint of air passing?",
                         "Let the eyes and cheeks be here too. Does this quiet place stay with you through a breath?")
        case "sphenoid bone", "temporalis":
            return visit("Find the \(label) in relation to the temples. Compare its front and back edges.",
                         "Sense inward from the \(side)temple. What do you notice as your jaw comes to rest?",
                         "Include the space all the way between the ears as you look at the image again.", from:profile)
        default: break
        }
        if part.contains("oculi") || ["lacrimal bone", "frontalis", "corrugator supercilii"].contains(part) {
            return visit("Find the \(label). Notice how close it lies to the brow or the rim of the eye socket.",
                         "Rest inside the space around your \(side)eye. How far toward the forehead does that softness reach?",
                         "Include both eyes. Can you see something across the room and still be here?")
        }
        if target.kind == "Muscle" || target.kind == "Bone" {
            let place = part == "mentalis" || part == "depressor anguli oris" ? "the lower lip and chin" :
                        part == "palatine bone" || part == "maxilla" ? "the roof of the mouth" : "the curve of the cheek"
            return visit("Find the \(label) near \(place). Trace its edges on the \(side)side.",
                         "Let your expression rest. What can you feel from inside your face near \(place)?",
                         "Include both cheeks and the space inside the mouth. Notice what stays as you look around.")
        }
        return target
    }
}

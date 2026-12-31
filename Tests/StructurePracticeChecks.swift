import Foundation

enum StructurePracticeChecks {
    static func check(_ path: StudyPath) {
        var locations = Set<String>()
        for target in path.atlas {
            let stop = path.practice(for:target)
            precondition(stop.id == target.id && stop.key == target.id && stop.title == target.name)
            precondition(stop.focus == target.focus && stop.ranges == target.ranges)
            precondition(stop.cues.count == 3 && stop.cues.allSatisfy { !$0.isEmpty && $0.count <= 145 })
            if let authored = path.guided.first(where:{ $0.key == target.key }) ?? path.tour.first(where:{ $0.key == target.key }) {
                precondition(stop.cues == authored.cues)
                precondition(stop.initial.pitch == authored.initial.pitch && stop.initial.yaw == authored.initial.yaw)
            }
            guard ["Bone","Muscle","Joint"].contains(stop.kind) else { continue }
            let locate = stop.cues[0].lowercased()
            precondition(locations.insert(locate).inserted, "Ambiguous landmark for \(stop.name)")
            for side in ["left","right"] where stop.name.lowercased().contains(side + " ") {
                precondition(locate.contains(side), "Missing side for \(stop.name)")
            }
        }
        for whole in path.guided where whole.stage == "Whole" {
            let part = path.practice(for:path.atlas.first { $0.id == whole.id }!)
            precondition(part.key != whole.key && part.cues != whole.cues)
            precondition(path.practice(for:whole).key == whole.key)
        }
    }
}

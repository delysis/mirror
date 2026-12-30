import Foundation

/// All observations are explicit. Neither camera tracking nor cue playback
/// can create a check-in. The route bookmark is independent of observations.
struct StudyJournal: Codable, Equatable {
    enum Feeling: String, Codable, CaseIterable {
        case quiet = "Quiet", fleeting = "Fleeting", present = "Present", steady = "Steady"

        var meaning: String {
            switch self {
            case .quiet: "I can't quite feel myself here yet."
            case .fleeting: "I can settle here for a moment, then I lose it."
            case .present: "I can stay here while I give it my attention."
            case .steady: "I still feel here as I take in the rest of my body and the room."
            }
        }
    }

    struct Visit: Codable, Equatable {
        let time: Date
        let feeling: Feeling
    }

    struct Bookmark: Codable, Equatable {
        let id: String
        let cue: Int
    }

    var bookmark: Bookmark?
    private(set) var visits: [String: [Visit]] = [:]

    func last(_ id: String) -> Visit? { visits[id]?.last }

    /// Require a continuous run of Steady reports across at least two
    /// local days. Multiple taps in a sitting never establish stability.
    func stable(_ id: String, calendar: Calendar = .current) -> Bool {
        guard let history = visits[id], let latest = history.last, latest.feeling == .steady else { return false }
        for visit in history.reversed().dropFirst() {
            if visit.feeling != .steady { break }
            if latest.time.timeIntervalSince(visit.time) >= 6 * 3600,
               !calendar.isDate(visit.time, inSameDayAs:latest.time) { return true }
        }
        return false
    }

    mutating func record(_ feeling: Feeling, at id: String, time: Date = .now) {
        visits[id, default: []].append(Visit(time:time,feeling:feeling))
    }

    mutating func undo(at id: String) {
        _ = visits[id]?.popLast()
        if visits[id]?.isEmpty == true { forget(id) }
    }

    mutating func forget(_ id: String) { visits[id] = nil }
}

struct StudyStore {
    let file: URL

    static func local() throws -> Self {
        let support = try FileManager.default.url(for:.applicationSupportDirectory, in:.userDomainMask,
                                                  appropriateFor:nil, create:true)
        let identifier = Bundle.main.bundleIdentifier ?? "org.unlatching.transparencymirror21"
        return Self(file:support.appendingPathComponent(identifier, isDirectory:true)
            .appendingPathComponent("Practice", isDirectory:true).appendingPathComponent("Inhabit.json"))
    }

    func load() throws -> StudyJournal {
        do {
            return try JSONDecoder().decode(StudyJournal.self, from:Data(contentsOf:file))
        } catch CocoaError.fileReadNoSuchFile {
            return StudyJournal()
        }
    }

    func save(_ journal: StudyJournal) throws {
        let manager = FileManager.default
        if journal == StudyJournal() {
            if manager.fileExists(atPath:file.path) { try manager.removeItem(at:file) }
            return
        }
        var folder = file.deletingLastPathComponent()
        try manager.createDirectory(at:folder, withIntermediateDirectories:true,
                                    attributes:[.posixPermissions:0o700])
        var policy = URLResourceValues()
        policy.isExcludedFromBackup = true
        try folder.setResourceValues(policy)
        let payload = try JSONEncoder().encode(journal)
        #if os(iOS)
        try payload.write(to:file, options:[.atomic, .completeFileProtection])
        #else
        try payload.write(to:file, options:.atomic)
        #endif
    }
}

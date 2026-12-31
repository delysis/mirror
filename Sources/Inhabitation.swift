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

/// Count at most one response per practice day. Skipped days have no
/// effect, and changing an answer in the same sitting replaces its vote.
struct PracticeConsistency: Equatable {
    enum Band: String, CaseIterable {
        case unmarked = "Unmarked", once = "Once", seldom = "Seldom", mixed = "Mixed", often = "Often"

        // Display RGB shared by the key and the Metal surface shader.
        var rgb: SIMD3<Float> {
            switch self {
            case .unmarked: SIMD3(0.43,0.54,0.60)
            case .once: SIMD3(0.32,0.67,1)
            case .seldom: SIMD3(0.82,0.54,0.97)
            case .mixed: SIMD3(1,0.73,0.28)
            case .often: SIMD3(0.27,0.94,0.77)
            }
        }

        var meaning: String {
            switch self {
            case .unmarked: "No check-ins"
            case .once: "One practice day"
            case .seldom: "Present or Steady on fewer than one third of days"
            case .mixed: "Present or Steady on one third to two thirds of days"
            case .often: "Present or Steady on more than two thirds of days"
            }
        }
    }

    let present, days: Int
    var band: Band {
        if days == 0 { return .unmarked }
        if days == 1 { return .once }
        if 3 * present < days { return .seldom }
        if 3 * present > 2 * days { return .often }
        return .mixed
    }
    var description: String {
        days == 0 ? band.rawValue : "\(band.rawValue) · Present or Steady on \(present) of \(days) practice days"
    }

    init(_ reports: [StudyJournal.Visit], calendar: Calendar = .current) {
        var dates = Set<Date>()
        var count = 0
        for report in reports.reversed() {
            guard dates.insert(calendar.startOfDay(for:report.time)).inserted else { continue }
            if report.feeling == .steady || report.feeling == .present { count += 1 }
            if dates.count == 7 { break }
        }
        present = count
        days = dates.count
    }
}

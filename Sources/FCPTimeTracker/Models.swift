import Foundation

/// What Final Cut Pro is working on: a library, an event inside it and,
/// when known, a project inside that event.
struct FCPContext: Hashable, Codable {
    var library: String
    var event: String
    /// nil means work in the event itself (organizing, logging, browsing clips).
    var project: String?

    static let eventWorkLabel = "Event work (no project)"
    /// Placeholder older versions logged when the project wasn't detected yet.
    /// No longer written; Store.removeUnknownEvent() cleans up old rows.
    static let legacyUnknown = FCPContext(library: "Unknown library", event: "Unknown event", project: nil)

    var displayProject: String { project ?? Self.eventWorkLabel }
    var eventKey: EventKey { EventKey(library: library, event: event) }
}

struct EventKey: Hashable, Codable, Identifiable {
    var library: String
    var event: String
    var id: String { library + "\u{1F}" + event }
}

struct Session: Identifiable, Hashable {
    var id: Int64
    var start: Date
    var end: Date
    var context: FCPContext
    var manual: Bool = false
    /// Set on every piece of a work session once any of it is edited by hand,
    /// so the session stays together even if edits open up longer breaks.
    var workID: Int64? = nil
    /// This piece's time or event/project was changed by hand.
    var edited: Bool = false
    /// What kind of work this was (TaskKind raw value); nil before task
    /// detection existed and for time added by hand.
    var task: String? = nil
    var taskLabel: String { task ?? TaskKind.unknownLabel }
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

enum Fmt {
    /// "2:05" style hours and minutes.
    static func hm(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }


    static let currency: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        return f
    }()

    /// "1:37" → 5820 seconds; also accepts plain minutes ("45"). nil if invalid.
    static func parseHM(_ text: String) -> Double? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1, let m = Int(parts[0]), m >= 0 { return Double(m * 60) }
        guard parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, (0..<60).contains(m) else { return nil }
        return Double(h * 3600 + m * 60)
    }

    static func money(_ value: Double) -> String {
        currency.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    static let isoDay: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static let hmsClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    /// "09:05" for CSV session start/end.
    static let hmClock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()
}

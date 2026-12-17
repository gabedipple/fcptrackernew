import Foundation

/// What Final Cut Pro is working on: a library, an event inside it and,
/// when known, a project inside that event.
struct FCPContext: Hashable, Codable {
    var library: String
    var event: String
    /// nil means work in the event itself (organizing, logging, browsing clips).
    var project: String?

    static let eventWorkLabel = "Event work (no project)"
    static let unknown = FCPContext(library: "Unknown library", event: "Unknown event", project: nil)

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
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

enum Fmt {
    /// "2:05" style hours and minutes.
    static func hm(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    static func decimalHours(_ seconds: Double) -> String {
        String(format: "%.2f", seconds / 3600)
    }

    static let currency: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        return f
    }()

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

    static let isoTime: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()
}

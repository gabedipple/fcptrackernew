import Foundation

enum RangePreset: String, CaseIterable, Identifiable {
    case today = "Today"
    case thisWeek = "This Week"
    case lastWeek = "Last Week"
    case thisMonth = "This Month"
    case lastMonth = "Last Month"
    case thisYear = "This Year"
    case custom = "Custom"

    var id: String { rawValue }

    func interval(customStart: Date, customEnd: Date, now: Date = Date()) -> DateInterval {
        let cal = Calendar.current
        switch self {
        case .today: return cal.dateInterval(of: .day, for: now)!
        case .thisWeek: return cal.dateInterval(of: .weekOfYear, for: now)!
        case .lastWeek: return cal.dateInterval(of: .weekOfYear, for: cal.date(byAdding: .weekOfYear, value: -1, to: now)!)!
        case .thisMonth: return cal.dateInterval(of: .month, for: now)!
        case .lastMonth: return cal.dateInterval(of: .month, for: cal.date(byAdding: .month, value: -1, to: now)!)!
        case .thisYear: return cal.dateInterval(of: .year, for: now)!
        case .custom:
            let start = cal.startOfDay(for: min(customStart, customEnd))
            let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(customStart, customEnd)))!
            return DateInterval(start: start, end: end)
        }
    }
}

struct ReportNode: Identifiable {
    let id: String
    let name: String
    let detail: String?
    var library: String = ""
    let seconds: Double
    let rate: Double
    var amount: Double { seconds / 3600 * rate }
    var children: [ReportNode]?
}

struct ChartPoint: Identifiable {
    let id = UUID()
    let bucket: Date
    let client: String
    let hours: Double
}

/// Totals for a date range, grouped client → event → project.
struct Report {
    let interval: DateInterval
    let sessions: [Session]          // clipped to the interval
    let tree: [ReportNode]
    let chart: [ChartPoint]
    let chartUnit: Calendar.Component
    let totalSeconds: Double
    let totalAmount: Double
    let clientMap: [EventKey: String]

    init(store: Store, interval: DateInterval) {
        self.interval = interval
        let map = store.clientMap()
        let rates = store.rates()
        clientMap = map
        let cal = Calendar.current

        var clipped: [Session] = []
        for var s in store.sessions(from: interval.start, to: interval.end) {
            s.start = max(s.start, interval.start)
            s.end = min(s.end, interval.end)
            if s.end > s.start { clipped.append(s) }
        }
        sessions = clipped

        let unit: Calendar.Component = interval.duration > 62 * 86400 ? .month : .day
        chartUnit = unit

        // client -> event key -> project -> seconds
        var grouped: [String: [EventKey: [String: Double]]] = [:]
        var buckets: [String: [Date: Double]] = [:]
        for s in clipped {
            let client = store.clientName(for: s.context.eventKey, map: map)
            grouped[client, default: [:]][s.context.eventKey, default: [:]][s.context.displayProject, default: 0] += s.duration

            // Split across day/month boundaries for the chart.
            var cursor = s.start
            while cursor < s.end {
                let bucket = cal.dateInterval(of: unit, for: cursor)!
                let next = min(bucket.end, s.end)
                buckets[client, default: [:]][bucket.start, default: 0] += next.timeIntervalSince(cursor)
                cursor = next
            }
        }

        let libraryCount = Set(clipped.map { $0.context.library }).count
        tree = grouped.map { client, events -> ReportNode in
            let rate = rates[client] ?? 0
            let eventNodes = events.map { key, projects -> ReportNode in
                let projectNodes = projects.map { name, secs in
                    ReportNode(id: "\(client)/\(key.id)/\(name)", name: name, detail: nil, seconds: secs, rate: rate, children: nil)
                }.sorted { $0.seconds > $1.seconds }
                return ReportNode(id: "\(client)/\(key.id)", name: key.event,
                                  detail: libraryCount > 1 ? key.library : nil, library: key.library,
                                  seconds: projectNodes.reduce(0) { $0 + $1.seconds }, rate: rate, children: projectNodes)
            }.sorted { $0.seconds > $1.seconds }
            return ReportNode(id: client, name: client, detail: rate > 0 ? "\(Fmt.money(rate))/h" : nil,
                              seconds: eventNodes.reduce(0) { $0 + $1.seconds }, rate: rate, children: eventNodes)
        }.sorted { $0.seconds > $1.seconds }

        chart = buckets.flatMap { client, days in
            days.map { ChartPoint(bucket: $0.key, client: client, hours: $0.value / 3600) }
        }.sorted { $0.bucket < $1.bucket }

        totalSeconds = tree.reduce(0) { $0 + $1.seconds }
        totalAmount = tree.reduce(0) { $0 + $1.amount }
    }

    // MARK: - CSV

    private static func csv(_ fields: [String]) -> String {
        fields.map { f in
            f.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" })
                ? "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
                : f
        }.joined(separator: ",")
    }

    var summaryCSV: String {
        var lines = [Self.csv(["Client", "Event", "Library", "Project", "Hours", "Rate", "Amount"])]
        for client in tree {
            for event in client.children ?? [] {
                let library = event.library
                for project in event.children ?? [] {
                    lines.append(Self.csv([client.name, event.name, library, project.name,
                                           Fmt.decimalHours(project.seconds),
                                           String(format: "%.2f", project.rate),
                                           String(format: "%.2f", project.amount)]))
                }
            }
        }
        lines.append(Self.csv(["Total", "", "", "", Fmt.decimalHours(totalSeconds), "", String(format: "%.2f", totalAmount)]))
        return lines.joined(separator: "\n") + "\n"
    }

    func sessionsCSV(store: Store) -> String {
        var lines = [Self.csv(["Date", "Start", "End", "Hours", "Client", "Library", "Event", "Project", "Manual"])]
        for s in sessions {
            lines.append(Self.csv([
                Fmt.isoDay.string(from: s.start), Fmt.isoTime.string(from: s.start), Fmt.isoTime.string(from: s.end),
                Fmt.decimalHours(s.duration), store.clientName(for: s.context.eventKey, map: clientMap),
                s.context.library, s.context.event, s.context.displayProject, s.manual ? "yes" : "",
            ]))
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

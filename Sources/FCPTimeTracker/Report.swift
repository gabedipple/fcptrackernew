import Foundation

enum RangePreset: String, CaseIterable, Identifiable {
    case today = "Today"
    case thisWeek = "This Week"
    case lastWeek = "Last Week"
    case thisMonth = "This Month"
    case lastMonth = "Last Month"
    case thisYear = "This Year"
    case allTime = "All Time"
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
        case .allTime:
            // The chart starts at the first tracked day (see Report).
            return DateInterval(start: Date(timeIntervalSince1970: 0), end: cal.dateInterval(of: .day, for: now)!.end)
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
    var isTask = false
    var isProject = false
    var isEvent = false
}

/// One event's share of one chart column (a day, or a month for long ranges).
struct ChartPoint: Identifiable {
    let id = UUID()
    let column: String
    let event: String
    let hours: Double
}

/// A stretch of Final Cut work: tracked pieces with breaks no longer than
/// the "combine" gap in Settings. Time added by hand is its own session.
struct WorkSession: Identifiable {
    let pieces: [Session]
    var id: Int64 { pieces[0].id }
    var start: Date { pieces.map(\.start).min()! }
    var end: Date { pieces.map(\.end).max()! }
    var seconds: Double { pieces.reduce(0) { $0 + $1.duration } }
    var manual: Bool { pieces.allSatisfy(\.manual) }
    var edited: Bool { pieces.contains(where: \.edited) }
    var tree: [WorkNode] { WorkNode.tree(pieces) }

    /// Groups sessions (any order) into work sessions, newest first.
    static func group(_ sessions: [Session], maxGap: TimeInterval) -> [WorkSession] {
        var out: [WorkSession] = []
        var current: [Session] = []
        var currentEnd = Date.distantPast
        for s in sessions.filter({ !$0.manual }).sorted(by: { $0.start < $1.start }) {
            let tiedToCurrent = s.workID != nil && current.contains { $0.workID == s.workID }
            if !current.isEmpty, !tiedToCurrent, s.start.timeIntervalSince(currentEnd) > maxGap {
                out.append(WorkSession(pieces: current))
                current = []
            }
            current.append(s)
            currentEnd = max(currentEnd, s.end)
        }
        if !current.isEmpty { out.append(WorkSession(pieces: current)) }
        out += sessions.filter(\.manual).map { WorkSession(pieces: [$0]) }
        return out.sorted { $0.start > $1.start }
    }
}

/// Event › project totals inside a work session.
struct WorkNode: Identifiable {
    let id: String
    let name: String
    let seconds: Double
    let pieces: [Session]
    var sessionIDs: [Int64] { pieces.map(\.id) }
    var edited: Bool { pieces.contains(where: \.edited) }
    var children: [WorkNode]?

    static func tree(_ pieces: [Session]) -> [WorkNode] {
        let byEvent = Dictionary(grouping: pieces) { $0.context.eventKey }
        return byEvent.map { key, list in
            let byProject = Dictionary(grouping: list) { $0.context.displayProject }
            let projects = byProject.map { name, ps in
                WorkNode(id: key.id + "/" + name, name: name, seconds: ps.reduce(0) { $0 + $1.duration },
                         pieces: ps, children: nil)
            }.sorted { $0.seconds > $1.seconds }
            return WorkNode(id: key.id, name: key.event, seconds: list.reduce(0) { $0 + $1.duration },
                            pieces: list, children: projects)
        }.sorted { $0.seconds > $1.seconds }
    }
}

/// Totals for a date range, grouped client → event → project.
struct Report {
    let interval: DateInterval
    let sessions: [Session]          // clipped to the interval
    let tree: [ReportNode]
    let chart: [ChartPoint]
    /// The same columns, stacked by task instead of event.
    let taskChart: [ChartPoint]
    /// Every column in order, including empty days.
    let chartColumns: [String]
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
        // Don't draw empty columns before the first tracked day ("All Time").
        let chartStart = max(interval.start, clipped.map(\.start).min().map { cal.startOfDay(for: $0) } ?? interval.end)
        let chartInterval = DateInterval(start: min(chartStart, interval.end), end: interval.end)

        // One column per day (per month for ranges over two months), every
        // one shown even when empty.
        let unit: Calendar.Component = chartInterval.duration > 62 * 86400 ? .month : .day
        let labelFormat = DateFormatter()
        let days = chartInterval.duration / 86400
        labelFormat.setLocalizedDateFormatFromTemplate(unit == .month ? (days <= 366 ? "MMM" : "MMM yy") : (days <= 7 ? "EEE d" : (days <= 31 ? "d" : "MMM d")))
        var columnStarts: [Date] = []
        var c = cal.dateInterval(of: unit, for: chartInterval.start)!.start
        while c < chartInterval.end {
            columnStarts.append(c)
            c = cal.date(byAdding: unit, value: 1, to: c)!
        }
        let label = { (d: Date) in labelFormat.string(from: d) }
        chartColumns = columnStarts.map(label)

        // client -> event key -> project -> seconds
        var grouped: [String: [EventKey: [String: Double]]] = [:]
        var buckets: [String: [Date: Double]] = [:]   // event -> column start -> seconds
        var taskBuckets: [String: [Date: Double]] = [:]
        // client -> event -> project -> task -> seconds
        var tasks: [String: [EventKey: [String: [String: Double]]]] = [:]
        for s in clipped {
            let client = store.clientName(for: s.context.eventKey, map: map)
            grouped[client, default: [:]][s.context.eventKey, default: [:]][s.context.displayProject, default: 0] += s.duration
            tasks[client, default: [:]][s.context.eventKey, default: [:]][s.context.displayProject, default: [:]][s.taskLabel, default: 0] += s.duration

            // Split across day/month boundaries for the chart.
            var cursor = s.start
            while cursor < s.end {
                let bucket = cal.dateInterval(of: unit, for: cursor)!
                let next = min(bucket.end, s.end)
                buckets[s.context.event, default: [:]][bucket.start, default: 0] += next.timeIntervalSince(cursor)
                taskBuckets[s.taskLabel, default: [:]][bucket.start, default: 0] += next.timeIntervalSince(cursor)
                cursor = next
            }
        }

        let libraryCount = Set(clipped.map { $0.context.library }).count
        tree = grouped.map { client, events -> ReportNode in
            let rate = rates[client] ?? 0
            let eventNodes = events.map { key, projects -> ReportNode in
                let projectNodes = projects.map { name, secs -> ReportNode in
                    let pid = "\(client)/\(key.id)/\(name)"
                    let taskNodes = (tasks[client]?[key]?[name] ?? [:]).map { task, t in
                        ReportNode(id: pid + "/task/" + task, name: task, detail: nil, seconds: t, rate: rate, children: nil, isTask: true)
                    }.sorted { $0.seconds > $1.seconds }
                    return ReportNode(id: pid, name: name, detail: nil, seconds: secs, rate: rate, children: taskNodes, isProject: true)
                }.sorted { $0.seconds > $1.seconds }
                return ReportNode(id: "\(client)/\(key.id)", name: key.event,
                                  detail: libraryCount > 1 ? key.library : nil, library: key.library,
                                  seconds: projectNodes.reduce(0) { $0 + $1.seconds }, rate: rate, children: projectNodes,
                                  isEvent: true)
            }.sorted { $0.seconds > $1.seconds }
            return ReportNode(id: client, name: client, detail: rate > 0 ? "\(Fmt.money(rate))/h" : nil,
                              seconds: eventNodes.reduce(0) { $0 + $1.seconds }, rate: rate, children: eventNodes)
        }.sorted { $0.seconds > $1.seconds }

        chart = buckets.flatMap { event, days in
            days.map { ChartPoint(column: label($0.key), event: event, hours: $0.value / 3600) }
        }.sorted { $0.event < $1.event }
        taskChart = taskBuckets.flatMap { task, days in
            days.map { ChartPoint(column: label($0.key), event: task, hours: $0.value / 3600) }
        }.sorted { TaskKind.order($0.event) < TaskKind.order($1.event) }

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
        var lines = [Self.csv(["Client", "Event", "Library", "Project", "Time (H:MM)", "Rate", "Amount"])]
        for client in tree {
            for event in client.children ?? [] {
                let library = event.library
                for project in event.children ?? [] {
                    lines.append(Self.csv([client.name, event.name, library, project.name,
                                           Fmt.hm(project.seconds),
                                           String(format: "%.2f", project.rate),
                                           String(format: "%.2f", project.amount)]))
                }
            }
        }
        lines.append(Self.csv(["Total", "", "", "", Fmt.hm(totalSeconds), "", String(format: "%.2f", totalAmount)]))
        return lines.joined(separator: "\n") + "\n"
    }

    /// Time per task for each project.
    var tasksCSV: String {
        var lines = [Self.csv(["Client", "Event", "Library", "Project", "Task", "Time (H:MM)"])]
        for client in tree {
            for event in client.children ?? [] {
                for project in event.children ?? [] {
                    for task in project.children ?? [] {
                        lines.append(Self.csv([client.name, event.name, event.library, project.name, task.name, Fmt.hm(task.seconds)]))
                    }
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// One line per work session and project: date, session start/end,
    /// and the time spent on each project in it.
    func sessionsCSV(store: Store, maxGap: TimeInterval) -> String {
        var lines = [Self.csv(["Date", "Session start", "Session end", "Client", "Library", "Event", "Project", "Time (H:MM)", "Manual"])]
        for w in WorkSession.group(sessions, maxGap: maxGap).reversed() {
            let byProject = Dictionary(grouping: w.pieces) { $0.context }
            for (ctx, ps) in byProject.sorted(by: { ($0.key.event, $0.key.displayProject) < ($1.key.event, $1.key.displayProject) }) {
                lines.append(Self.csv([
                    Fmt.isoDay.string(from: w.start), Fmt.hmClock.string(from: w.start), Fmt.hmClock.string(from: w.end),
                    store.clientName(for: ctx.eventKey, map: clientMap), ctx.library, ctx.event, ctx.displayProject,
                    Fmt.hm(ps.reduce(0) { $0 + $1.duration }), w.manual ? "yes" : "",
                ]))
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

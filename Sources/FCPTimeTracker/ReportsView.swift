import SwiftUI
import Charts
import UniformTypeIdentifiers
import ServiceManagement

enum ReportsTab: String, CaseIterable, Identifiable {
    case summary = "Summary"
    case sessions = "Sessions"
    case clients = "Clients & Rates"
    case settings = "Settings"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .summary: return "chart.bar.fill"
        case .sessions: return "list.bullet"
        case .clients: return "person.2.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ReportsView: View {
    @AppStorage("reportsTab") private var tab: ReportsTab = .summary

    var body: some View {
        HStack(spacing: 0) {
            // Sidebar
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ReportsTab.allCases) { t in
                    Button { tab = t } label: {
                        HStack(spacing: 10) {
                            Image(systemName: t.icon)
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 18)
                                .foregroundStyle(tab == t ? Theme.heading : Theme.faint)
                            Text(t.rawValue)
                                .font(AppFont.text(14, tab == t ? .bold : .regular))
                                .foregroundStyle(tab == t ? Theme.heading : Theme.muted)
                            Spacer()
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background {
                            if tab == t { HighlightShape(cornerRadius: 12) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Appearance").font(AppFont.text(11, .medium)).foregroundStyle(Theme.faint)
                    .padding(.horizontal, 4)
                AppearancePicker()
                    .labelsHidden()
                    .controlSize(.small)
            }
            .padding(12)
            .padding(.top, 6)
            .frame(width: 210)
            .frame(maxHeight: .infinity)
            .raisedSurface(cornerRadius: 22, depth: 0.6)
            .padding(12)

            Group {
                switch tab {
                case .summary: SummaryView()
                case .sessions: SessionsView()
                case .clients: ClientsView()
                case .settings: SettingsView()
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(GlassBackground().ignoresSafeArea())
        .font(AppFont.text(13))
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
    }
}

/// Big page heading with an optional muted detail ("This Week  Dec 14 – Dec 20").
struct PageTitle: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(AppFont.text(24, .bold)).foregroundStyle(Theme.highlightGradient)
            if let detail {
                Text(detail).font(AppFont.text(13)).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Date range picker shared by the Summary and Sessions tabs.
struct RangePicker: View {
    @Binding var preset: RangePreset
    @Binding var customStart: Date
    @Binding var customEnd: Date

    var body: some View {
        HStack {
            Picker("Range", selection: $preset) {
                ForEach(RangePreset.allCases) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
            .frame(width: 150)
            if preset == .custom {
                DatePicker("From", selection: $customStart, displayedComponents: .date)
                DatePicker("To", selection: $customEnd, displayedComponents: .date)
            }
        }
    }
}

/// "Dec 14 – Dec 20" for a range (its end is exclusive).
func rangeLabel(_ interval: DateInterval) -> String {
    let end = interval.end.addingTimeInterval(-1)
    let a = interval.start.formatted(.dateTime.month(.abbreviated).day())
    let b = end.formatted(.dateTime.month(.abbreviated).day())
    return a == b ? a : "\(a) – \(b)"
}

// MARK: - Summary

struct SummaryView: View {
    @EnvironmentObject var store: Store
    @AppStorage("summaryRange") private var preset: RangePreset = .thisWeek
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
    @State private var customEnd = Date()
    @AppStorage("sessionGapMinutes") private var sessionGapMinutes: Double = 15
    @AppStorage("chartByTask") private var chartByTask = false
    /// The event or project whose breakdown replaces the time chart, if any.
    @State private var pieProjectID: String?

    var body: some View {
        let interval = preset.interval(customStart: customStart, customEnd: customEnd)
        let report = Report(store: store, interval: interval)

        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                PageTitle(title: preset.rawValue, detail: rangeLabel(interval))
                Spacer()
                RangePicker(preset: $preset, customStart: $customStart, customEnd: $customEnd)
                Menu {
                    Button("Summary by client, event and project…") {
                        save(report.summaryCSV, name: "Final Cut time summary \(rangeName(interval)).csv")
                    }
                    Button("Time per task for each project…") {
                        save(report.tasksCSV, name: "Final Cut tasks by project \(rangeName(interval)).csv")
                    }
                    Button("Every session…") {
                        save(report.sessionsCSV(store: store, maxGap: sessionGapMinutes * 60), name: "Final Cut sessions \(rangeName(interval)).csv")
                    }
                } label: {
                    Text("Export CSV")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .raisedSurface(cornerRadius: 11, depth: 0.5)
            }

            HStack(spacing: 14) {
                StatTile(title: "Tracked", value: Fmt.hm(report.totalSeconds))
                StatTile(title: "Billable", value: Fmt.money(report.totalAmount), tint: Theme.money)
                StatTile(title: "Clients", value: "\(report.tree.count)")
                StatTile(title: "Projects", value: "\(report.tree.flatMap { $0.children ?? [] }.flatMap { $0.children ?? [] }.count)")
            }

            if let id = pieProjectID, let found = Self.find(id, in: report.tree) {
                ProjectPieCard(project: found.node, path: found.path, onClose: {
                    withAnimation(.easeInOut(duration: 0.2)) { pieProjectID = nil }
                }, onSelect: { id in
                    withAnimation(.easeInOut(duration: 0.2)) { pieProjectID = id }
                })
                .transition(.opacity)
            } else {
                chartCard(report)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Client › Event › Project").font(AppFont.text(12, .bold)).foregroundStyle(Theme.heading)
                    Spacer()
                    Text("Time").font(AppFont.text(12, .semibold)).frame(width: 70, alignment: .trailing)
                    Text("Amount").font(AppFont.text(12, .semibold)).frame(width: 100, alignment: .trailing)
                }
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 8)
                List {
                    OutlineGroup(report.tree, children: \.children) { node in
                        HStack(spacing: 8) {
                            Circle()
                                .fill(node.isTask ? (TaskKind(rawValue: node.name)?.color ?? Theme.unclassified) : Theme.eventColor(node.name))
                                .frame(width: 8, height: 8)
                            Text(node.name).lineLimit(1)
                                .font(AppFont.text(13, node.isTask ? .regular : .medium))
                                .foregroundStyle(node.isTask ? Theme.muted : Theme.text)
                            if let detail = node.detail {
                                Text(detail).font(AppFont.text(12)).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            Text(Fmt.hm(node.seconds)).font(AppFont.number(13, .medium))
                                .foregroundStyle(Theme.text)
                                .frame(width: 70, alignment: .trailing)
                            Text(node.rate > 0 ? Fmt.money(node.amount) : "–")
                                .font(AppFont.number(13, .medium))
                                .foregroundStyle(node.rate > 0 ? Theme.money : Theme.faint)
                                .frame(width: 100, alignment: .trailing)
                        }
                        .padding(.vertical, 2)
                        .padding(.horizontal, 4)
                        .background {
                            if (node.isProject || node.isEvent) && node.id == pieProjectID {
                                HighlightShape(cornerRadius: 8)
                            }
                        }
                        .contentShape(Rectangle())
                        .onTapGesture {
                            guard node.isProject || node.isEvent else { return }
                            withAnimation(.easeInOut(duration: 0.2)) {
                                pieProjectID = (pieProjectID == node.id) ? nil : node.id
                            }
                        }
                        .help(node.isProject ? "Show this project's time by task"
                              : node.isEvent ? "Show this event's time by project" : "")
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .card(padding: 12)
        }
    }

    @ViewBuilder
    private func chartCard(_ report: Report) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Time by day").font(AppFont.text(15, .bold)).foregroundStyle(Theme.heading)
                Spacer()
                PillToggle(left: "Events", right: "Tasks", isRight: $chartByTask)
            }

            if report.chart.isEmpty {
                Text("No time tracked in this range.")
                    .font(AppFont.text(13))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                let points = chartByTask ? report.taskChart : report.chart
                let maxHours = Self.maxColumnHours(points)
                let totals = Self.columnTotals(points)
                let domain = chartByTask ? Self.taskDomain(points) : Self.eventDomain(points)
                let colors = chartByTask ? Self.taskColors(points) : Self.eventColors(points)

                Chart(points) { point in
                    BarMark(
                        x: .value("Day", point.column),
                        y: .value("Time", point.hours),
                        width: .ratio(0.62)
                    )
                    .cornerRadius(8)
                    .foregroundStyle(by: .value(chartByTask ? "Task" : "Event", point.event))
                }
                .chartXScale(domain: report.chartColumns)
                .chartForegroundStyleScale(domain: domain, range: colors.map(Theme.barGradient))
                .chartYScale(domain: 0...max(1, maxHours.rounded(.up)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .stride(by: 1)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                            .foregroundStyle(Theme.grid)
                        AxisValueLabel {
                            if let h = value.as(Double.self) {
                                Text("\(Int(h)):00").font(AppFont.number(11, .medium)).foregroundStyle(Theme.faint)
                            }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks { value in
                        AxisValueLabel {
                            if let col = value.as(String.self) {
                                VStack(spacing: 1) {
                                    Text(col).font(AppFont.text(12, .semibold)).foregroundStyle(Theme.text)
                                    Text(totals[col].map { Fmt.hm($0 * 3600) } ?? "–")
                                        .font(AppFont.number(11, .medium))
                                        .foregroundStyle(Theme.faint)
                                }
                            }
                        }
                    }
                }
                .chartLegend(.hidden)
                .frame(height: 230)
                .padding(14)
                .sunkenSurface(cornerRadius: 16)

                // Legend with each colour's total
                let legendTotals = Dictionary(grouping: points, by: \.event).mapValues { $0.reduce(0) { $0 + $1.hours } }
                FlowRow(spacing: 18) {
                    ForEach(Array(zip(domain, colors)), id: \.0) { name, color in
                        HStack(spacing: 7) {
                            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
                            Text(name).font(AppFont.text(12)).foregroundStyle(Theme.text2)
                            Text(Fmt.hm((legendTotals[name] ?? 0) * 3600)).font(AppFont.number(12, .medium)).foregroundStyle(Theme.faint)
                        }
                    }
                }
            }
        }
        .card(padding: 18)
    }

    /// Finds a node by id, with the names above it (client, event).
    static func find(_ id: String, in nodes: [ReportNode], path: [String] = []) -> (node: ReportNode, path: [String])? {
        for n in nodes {
            if n.id == id { return (n, path) }
            if let kids = n.children, let hit = find(id, in: kids, path: path + [n.name]) { return hit }
        }
        return nil
    }

    private static func taskDomain(_ points: [ChartPoint]) -> [String] {
        Array(Set(points.map(\.event))).sorted { TaskKind.order($0) < TaskKind.order($1) }
    }

    private static func taskColors(_ points: [ChartPoint]) -> [Color] {
        taskDomain(points).map { TaskKind(rawValue: $0)?.color ?? Theme.unclassified }
    }

    private static func eventDomain(_ points: [ChartPoint]) -> [String] {
        Array(Set(points.map(\.event))).sorted()
    }

    /// A steady colour per event name, so an event keeps its colour across ranges.
    private static func eventColors(_ points: [ChartPoint]) -> [Color] {
        eventDomain(points).map(Theme.eventColor)
    }

    /// Hours per column, for the totals under each day.
    private static func columnTotals(_ points: [ChartPoint]) -> [String: Double] {
        Dictionary(grouping: points, by: \.column).mapValues { $0.reduce(0) { $0 + $1.hours } }
    }

    /// Tallest stacked column, in hours, so the axis fits it.
    private static func maxColumnHours(_ points: [ChartPoint]) -> Double {
        columnTotals(points).values.max() ?? 0
    }

    private func rangeName(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        return "\(Fmt.isoDay.string(from: interval.start)) to \(Fmt.isoDay.string(from: end))"
    }
}

/// Lays children out left to right, wrapping onto new lines (for chart legends).
struct FlowRow: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += lineHeight + lineSpacing
                x = 0
                lineHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: proposal.width ?? widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += lineHeight + lineSpacing
                x = bounds.minX
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var tint: Color = Theme.text

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(AppFont.text(12)).foregroundStyle(Theme.muted)
            Text(value)
                .font(AppFont.number(28, .semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 14)
    }
}

@MainActor
func save(_ text: String, name: String) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    panel.nameFieldStringValue = name
    NSApp.activate(ignoringOtherApps: true)
    if panel.runModal() == .OK, let url = panel.url {
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

// MARK: - Sessions

struct SessionsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var tracker: Tracker
    @AppStorage("sessionsRange") private var preset: RangePreset = .thisWeek
    @AppStorage("sessionGapMinutes") private var sessionGapMinutes: Double = 15
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
    @State private var customEnd = Date()
    @State private var showingAdd = false
    @State private var pendingDelete: PendingDelete?
    @State private var editing: EditTarget?

    struct PendingDelete { let title: String; let ids: [Int64] }

    var body: some View {
        let interval = preset.interval(customStart: customStart, customEnd: customEnd)
        let work = WorkSession.group(store.sessions(from: interval.start, to: interval.end), maxGap: sessionGapMinutes * 60)
        let cal = Calendar.current
        let days = Dictionary(grouping: work) { cal.startOfDay(for: $0.start) }.sorted { $0.key > $1.key }

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                PageTitle(title: "Sessions", detail: rangeLabel(interval))
                Spacer()
                RangePicker(preset: $preset, customStart: $customStart, customEnd: $customEnd)
                HStack(spacing: 5) {
                    Text("Total").font(AppFont.text(12)).foregroundStyle(Theme.muted)
                    Text(Fmt.hm(work.reduce(0) { $0 + $1.seconds })).font(AppFont.number(15, .semibold))
                }
                Button("Add Time…") { showingAdd = true }
                    .buttonStyle(AccentButtonStyle())
            }

            if work.isEmpty {
                Text("No sessions in this range.")
                    .font(AppFont.text(13))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .card()
            } else {
                List {
                    ForEach(days, id: \.key) { day, sessions in
                        Section {
                            ForEach(sessions) { w in sessionRow(w) }
                        } header: {
                            let total = sessions.reduce(0) { $0 + $1.seconds }
                            HStack(spacing: 8) {
                                Text(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                                    .font(AppFont.text(14, .bold))
                                    .foregroundStyle(Theme.heading)
                                Text(sessions.count == 1 ? "1 session" : "\(sessions.count) sessions")
                                    .font(AppFont.text(12))
                                    .foregroundStyle(Theme.muted)
                                Spacer()
                                Text(Fmt.hm(total)).font(AppFont.number(15, .semibold)).foregroundStyle(Theme.text)
                                Button {
                                    pendingDelete = PendingDelete(
                                        title: "Remove \(Fmt.hm(total)) from \(day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))?",
                                        ids: sessions.flatMap { $0.pieces.map(\.id) })
                                } label: {
                                    Label("Clear Day", systemImage: "trash")
                                        .font(AppFont.text(12, .medium))
                                        .foregroundStyle(Theme.danger)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .card(padding: 10)
            }
            Text("A session is continuous Final Cut work; breaks of up to \(Int(sessionGapMinutes)) min are combined (change this in Settings). Click a session to see its events and projects. Use ✎ to change an event's or project's time, and the trash buttons to clear a session or a whole day. ✎ next to a time means it was edited by hand.")
                .font(AppFont.text(12)).foregroundStyle(Theme.muted)
        }
        .sheet(isPresented: $showingAdd) {
            AddTimeSheet().environmentObject(store)
        }
        .sheet(item: $editing) { target in
            EditTimeSheet(target: target).environmentObject(store).environmentObject(tracker)
        }
        .alert(pendingDelete?.title ?? "", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Remove", role: .destructive) {
                if let ids = pendingDelete?.ids {
                    tracker.endLivePiece()
                    store.deleteSessions(ids: ids)
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("This time will be removed from your reports. This can't be undone.")
        }
    }

    @ViewBuilder
    private func sessionRow(_ w: WorkSession) -> some View {
        DisclosureGroup {
            ForEach(w.tree) { event in
                DisclosureGroup {
                    ForEach(event.children ?? []) { project in
                        let byTask = Dictionary(grouping: project.pieces, by: \.taskLabel)
                            .map { ($0.key, $0.value.reduce(0) { $0 + $1.duration }) }
                            .sorted { TaskKind.order($0.0) < TaskKind.order($1.0) }
                        DisclosureGroup {
                            ForEach(byTask, id: \.0) { task, secs in
                                HStack {
                                    Circle().fill(TaskKind(rawValue: task)?.color ?? Theme.unclassified).frame(width: 8, height: 8)
                                    Text(task).font(AppFont.text(12)).foregroundStyle(Theme.muted)
                                    Spacer()
                                    Text(Fmt.hm(secs)).font(AppFont.number(12, .medium)).foregroundStyle(Theme.muted)
                                }
                            }
                        } label: {
                            itemRow(project, in: w, bold: false)
                        }
                    }
                } label: {
                    itemRow(event, in: w, bold: true)
                }
            }
        } label: {
            HStack(spacing: 10) {
                let tint = Theme.eventColor(w.tree.first?.name ?? "")
                RoundedRectangle(cornerRadius: 2)
                    .fill(tint)
                    .frame(width: 4, height: 30)
                    .shadow(color: tint.opacity(0.6), radius: 4)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.sessionTitle(w)).font(AppFont.text(13, .semibold)).foregroundStyle(Theme.text)
                    Group {
                        if w.manual {
                            Text("added by hand")
                        } else {
                            Text(w.tree.map(\.name).joined(separator: ", "))
                        }
                    }
                    .font(AppFont.text(11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer()
                Text(Fmt.hm(w.seconds) + (w.edited ? " ✎" : "")).font(AppFont.number(14, .semibold)).foregroundStyle(Theme.text)
                IconButton(systemName: "trash", help: "Clear this session", tint: Theme.danger) {
                    pendingDelete = PendingDelete(title: "Remove \(Fmt.hm(w.seconds)) from the session \(Self.sessionTitle(w))?",
                                                  ids: w.pieces.map(\.id))
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func itemRow(_ node: WorkNode, in w: WorkSession, bold: Bool) -> some View {
        HStack(spacing: 8) {
            if bold {
                Circle().fill(Theme.eventColor(node.name)).frame(width: 8, height: 8)
            }
            Text(node.name)
                .font(AppFont.text(13, bold ? .medium : .regular))
                .foregroundStyle(bold ? Theme.text : Theme.text2)
                .lineLimit(1)
            Spacer()
            Text(Fmt.hm(node.seconds) + (node.edited ? " ✎" : "")).font(AppFont.number(13, .medium)).foregroundStyle(Theme.text2)
            IconButton(systemName: "pencil", help: "Edit this time") {
                editing = EditTarget(name: node.name, pieces: node.pieces, sessionPieces: w.pieces, isEvent: bold)
            }
            IconButton(systemName: "trash", help: "Clear this time", tint: Theme.danger) {
                pendingDelete = PendingDelete(title: "Remove \(Fmt.hm(node.seconds)) of “\(node.name)” from this session?",
                                              ids: node.sessionIDs)
            }
        }
    }

    /// "Thu, Dec 17 · 9:02 AM – 11:05 AM"
    static func sessionTitle(_ w: WorkSession) -> String {
        let day = w.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let from = w.start.formatted(date: .omitted, time: .shortened)
        let to = w.end.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(from) – \(to)"
    }
}

struct EditTarget: Identifiable {
    let id = UUID()
    let name: String
    let pieces: [Session]
    let sessionPieces: [Session]
    let isEvent: Bool
}

/// Change an event's or project's time within one session, or move it to
/// another event/project.
struct EditTimeSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var tracker: Tracker
    @Environment(\.dismiss) private var dismiss
    let target: EditTarget
    @State private var timeText = ""
    @State private var eventID = ""
    @State private var project = ""

    private var current: Double { target.pieces.reduce(0) { $0 + $1.duration } }
    /// The event and project the pieces share now (projects only when editing a project).
    private var original: FCPContext { target.pieces[0].context }

    var body: some View {
        let events = store.knownEvents()
        let newSeconds = Fmt.parseHM(timeText)
        Form {
            Text("Edit “\(target.name)” in this session").font(.headline)
            TextField("Time (H:MM)", text: $timeText)
            if newSeconds == nil {
                Text("Enter time as H:MM, for example 1:37.").font(.caption).foregroundStyle(.red)
            }
            Picker("Event", selection: $eventID) {
                ForEach(events) { e in Text("\(e.event)  (\(e.library))").tag(e.id) }
            }
            if !target.isEvent {
                TextField("Project", text: $project)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save") {
                    tracker.endLivePiece()
                    if let secs = newSeconds, abs(secs - current) >= 30 {
                        store.setTotal(secs, of: target.pieces, in: target.sessionPieces)
                    }
                    let key = events.first { $0.id == eventID } ?? original.eventKey
                    let p = project.trimmingCharacters(in: .whitespaces)
                    if key != original.eventKey || (!target.isEvent && p != (original.project ?? "")) {
                        // Pieces deleted by a shorter time are simply skipped by the UPDATE.
                        for piece in target.pieces {
                            let proj = target.isEvent ? piece.context.project : (p.isEmpty ? nil : p)
                            store.reassign(ids: [piece.id], to: FCPContext(library: key.library, event: key.event, project: proj))
                        }
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(newSeconds == nil)
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear {
            timeText = Fmt.hm(current)
            eventID = original.eventKey.id
            project = original.project ?? ""
        }
    }
}

struct AddTimeSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var eventID = ""
    @State private var newEvent = ""
    @State private var project = ""
    @State private var start = Calendar.current.date(byAdding: .hour, value: -1, to: Date())!
    @State private var minutes = 60.0

    var body: some View {
        let events = store.knownEvents()
        Form {
            Picker("Event", selection: $eventID) {
                ForEach(events) { e in Text("\(e.event)  (\(e.library))").tag(e.id) }
                Text("New event…").tag("")
            }
            if eventID.isEmpty {
                TextField("Event name", text: $newEvent)
            }
            TextField("Project (optional)", text: $project)
            DatePicker("Started", selection: $start)
            TextField("Minutes", value: $minutes, format: .number)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Add") {
                    let key = events.first { $0.id == eventID } ?? EventKey(library: "Manual", event: newEvent.trimmingCharacters(in: .whitespaces))
                    let p = project.trimmingCharacters(in: .whitespaces)
                    store.insertSession(start: start, end: start.addingTimeInterval(minutes * 60),
                                        context: FCPContext(library: key.library, event: key.event, project: p.isEmpty ? nil : p),
                                        manual: true)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(minutes <= 0 || (eventID.isEmpty && newEvent.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding()
        .frame(width: 420)
        .onAppear { if eventID.isEmpty { eventID = events.first?.id ?? "" } }
    }
}

// MARK: - Clients

struct ClientsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let map = store.clientMap()
        let rates = store.rates()
        VStack(alignment: .leading, spacing: 18) {
            PageTitle(title: "Clients & Rates")
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Which client is each event for?").font(AppFont.text(15, .bold)).foregroundStyle(Theme.heading)
                    Text("Events bill to a client with the same name until you assign one. Several events can share a client.")
                        .font(AppFont.text(12)).foregroundStyle(Theme.muted)
                    List(store.knownEvents()) { key in
                        EventClientRow(key: key, initial: map[key] ?? "")
                            .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                .card()
                VStack(alignment: .leading, spacing: 8) {
                    Text("Hourly rates").font(AppFont.text(15, .bold)).foregroundStyle(Theme.heading)
                    Text("Used for the Billable column and CSV export.")
                        .font(AppFont.text(12)).foregroundStyle(Theme.muted)
                    List(store.allClientNames(), id: \.self) { client in
                        RateRow(client: client, initial: rates[client] ?? 0)
                            .listRowBackground(Color.clear)
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                .card()
                .frame(width: 320)
            }
        }
    }
}

struct EventClientRow: View {
    @EnvironmentObject var store: Store
    let key: EventKey
    @State private var client: String

    init(key: EventKey, initial: String) {
        self.key = key
        _client = State(initialValue: initial)
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.eventColor(key.event)).frame(width: 10, height: 10)
                .shadow(color: Theme.eventColor(key.event).opacity(0.6), radius: 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(key.event).font(AppFont.text(13, .semibold)).foregroundStyle(Theme.text)
                Text(key.library).font(AppFont.text(11)).foregroundStyle(Theme.muted)
            }
            Spacer()
            TextField(key.event, text: $client)
                .textFieldStyle(.roundedBorder)
                .frame(width: 200)
                .onSubmit { store.setClient(client, for: key) }
                .onChange(of: client) { _ in store.setClient(client, for: key) }
        }
    }
}

struct RateRow: View {
    @EnvironmentObject var store: Store
    let client: String
    @State private var rate: Double

    init(client: String, initial: Double) {
        self.client = client
        _rate = State(initialValue: initial)
    }

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Theme.eventColor(client)).frame(width: 10, height: 10)
            Text(client).font(AppFont.text(13, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
            Spacer()
            TextField("0", value: $rate, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .onSubmit { store.setRate(rate, for: client) }
                .onChange(of: rate) { _ in store.setRate(rate, for: client) }
            Text("/h").font(AppFont.text(12)).foregroundStyle(Theme.muted)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var tracker: Tracker
    @EnvironmentObject var store: Store
    @AppStorage("idleMinutes") private var idleMinutes: Double = 5
    @AppStorage("sessionGapMinutes") private var sessionGapMinutes: Double = 15
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section("Appearance") {
                AppearancePicker()
                Text("System follows your Mac's Light or Dark setting. Dark is Violet Night, Light is Daylight.")
                    .font(AppFont.text(12)).foregroundStyle(Theme.muted)
            }
            Section("Tracking") {
                Stepper(value: $idleMinutes, in: 1...60, step: 1) {
                    Text("Stop counting after \(Int(idleMinutes)) min without keyboard or mouse input")
                }
                Text("Time only counts while Final Cut Pro is the app in front. Raise this if you often watch long playback without touching anything.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                            loginError = nil
                        } catch {
                            loginError = error.localizedDescription
                        }
                    }
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
            }
            Section("Project switching") {
                HStack {
                    Image(systemName: tracker.accessibilityAllowed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(tracker.accessibilityAllowed ? .green : .orange)
                    Text(tracker.accessibilityAllowed
                         ? "Accessibility is allowed: tracking follows the project open in the timeline."
                         : "Accessibility isn't allowed: tracking follows saved changes only, so it switches when you edit, not when you open a project.")
                    Spacer()
                }
                HStack {
                    Button("Open Accessibility Settings") { NSWorkspace.shared.open(AXReader.settingsURL) }
                    Button("Check Again") { tracker.rescan() }
                }
                Text("After an update, if switching stops working, turn FCP Time Tracker off and on again in that list.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Sessions") {
                Stepper(value: $sessionGapMinutes, in: 1...120, step: 1) {
                    Text("Combine work with breaks of up to \(Int(sessionGapMinutes)) min into one session")
                }
            }
            Section("What it sees in Final Cut") {
                ScrollView {
                    Text(tracker.diagnostics.isEmpty ? "Open Final Cut Pro to see what's detected." : tracker.diagnostics)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 140)
                HStack {
                    Button("Rescan Now") { tracker.rescan() }
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tracker.diagnostics, forType: .string)
                    }
                    Button("Show Data in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([store.databaseURL])
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Project / event pie

/// Replaces the time chart while an event or project is selected: an event's
/// time split by project, or a project's time split by task, as a donut with
/// a legend. Esc or the button exits. In an event's pie, clicking a project
/// in the legend opens that project's pie.
struct ProjectPieCard: View {
    let project: ReportNode
    /// Names above the node (client, and event for a project).
    let path: [String]
    let onClose: () -> Void
    var onSelect: (String) -> Void = { _ in }

    struct Slice: Identifiable {
        let id: String
        let name: String
        let seconds: Double
        let color: Color
        /// A project inside an event, which can be opened in turn.
        let canOpen: Bool
    }

    private var slices: [Slice] {
        let kids = (project.children ?? []).filter { $0.seconds > 0 }
        var out: [Slice]
        if project.isEvent {
            // Projects get palette colours in order, so neighbours differ.
            out = kids.enumerated().map { i, n in
                Slice(id: n.id, name: n.name, seconds: n.seconds,
                      color: Theme.eventPalette[i % Theme.eventPalette.count], canOpen: true)
            }
        } else {
            out = kids.map {
                Slice(id: $0.id, name: $0.name, seconds: $0.seconds,
                      color: TaskKind(rawValue: $0.name)?.color ?? Theme.unclassified, canOpen: false)
            }
        }
        // Time that wasn't put under any task.
        let rest = project.seconds - out.reduce(0) { $0 + $1.seconds }
        if rest >= 60 {
            out.append(Slice(id: project.id + "/rest", name: "Other", seconds: rest,
                             color: Theme.unclassified, canOpen: false))
        }
        return out.sorted { $0.seconds > $1.seconds }
    }

    var body: some View {
        let slices = slices
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text((path + [project.isEvent ? "Time by project" : "Time by task"]).joined(separator: " › "))
                        .font(AppFont.text(12, .medium))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                    Text(project.name)
                        .font(AppFont.text(17, .bold))
                        .foregroundStyle(Theme.highlightGradient)
                        .lineLimit(1)
                }
                Spacer()
                Button("Back to time chart", action: onClose)
                    .buttonStyle(SoftButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }

            if slices.isEmpty {
                Text("No time here in this range.")
                    .font(AppFont.text(13))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                HStack(alignment: .center, spacing: 28) {
                    ZStack {
                        pie(slices)
                        VStack(spacing: 2) {
                            Text(Fmt.hm(project.seconds))
                                .font(AppFont.number(26, .bold))
                            Text("total")
                                .font(AppFont.text(11, .medium))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                    .frame(width: 230, height: 230)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(slices) { s in legendRow(s) }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: 260)
                }
                .padding(.vertical, 6)
            }
        }
        .card(padding: 18)
        .onExitCommand(perform: onClose)
    }

    @ViewBuilder
    private func legendRow(_ s: Slice) -> some View {
        let share = project.seconds > 0 ? s.seconds / project.seconds : 0
        let row = VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(s.color).frame(width: 10, height: 10)
                Text(s.name).font(AppFont.text(13, .medium)).lineLimit(1)
                if s.canOpen {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Theme.faint)
                }
                Spacer()
                Text(Fmt.hm(s.seconds)).font(AppFont.number(13, .semibold))
                Text("\(Int((share * 100).rounded()))%")
                    .font(AppFont.number(12, .medium))
                    .foregroundStyle(Theme.faint)
                    .frame(width: 40, alignment: .trailing)
            }
            ProgressBar(fraction: share, color: s.color, height: 8)
        }
        if s.canOpen {
            Button { onSelect(s.id) } label: { row.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Show this project's time by task")
        } else {
            row
        }
    }

    @ViewBuilder
    private func pie(_ slices: [Slice]) -> some View {
        if #available(macOS 14.0, *) {
            Chart(slices) { s in
                SectorMark(angle: .value("Time", s.seconds),
                           innerRadius: .ratio(0.62),
                           angularInset: 2)
                    .cornerRadius(6)
                    .foregroundStyle(Theme.barGradient(s.color))
            }
            .chartLegend(.hidden)
        } else {
            // Pie charts need macOS 14; show a ring of the biggest slice instead.
            Circle()
                .trim(from: 0, to: slices.first.map { $0.seconds / max(1, project.seconds) } ?? 0)
                .stroke(slices.first?.color ?? Theme.unclassified, style: StrokeStyle(lineWidth: 26, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(14)
        }
    }
}

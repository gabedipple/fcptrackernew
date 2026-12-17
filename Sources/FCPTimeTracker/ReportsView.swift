import SwiftUI
import Charts
import UniformTypeIdentifiers
import ServiceManagement

struct ReportsView: View {
    var body: some View {
        TabView {
            SummaryView().tabItem { Label("Summary", systemImage: "chart.bar") }
            SessionsView().tabItem { Label("Sessions", systemImage: "list.bullet") }
            ClientsView().tabItem { Label("Clients & Rates", systemImage: "person.2") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .padding()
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
            .frame(width: 200)
            if preset == .custom {
                DatePicker("From", selection: $customStart, displayedComponents: .date)
                DatePicker("To", selection: $customEnd, displayedComponents: .date)
            }
        }
    }
}

// MARK: - Summary

struct SummaryView: View {
    @EnvironmentObject var store: Store
    @AppStorage("summaryRange") private var preset: RangePreset = .thisWeek
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
    @State private var customEnd = Date()
    @AppStorage("sessionGapMinutes") private var sessionGapMinutes: Double = 15

    var body: some View {
        let interval = preset.interval(customStart: customStart, customEnd: customEnd)
        let report = Report(store: store, interval: interval)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                RangePicker(preset: $preset, customStart: $customStart, customEnd: $customEnd)
                Spacer()
                Menu("Export CSV") {
                    Button("Summary by client, event and project…") {
                        save(report.summaryCSV, name: "Final Cut time summary \(rangeName(interval)).csv")
                    }
                    Button("Every session…") {
                        save(report.sessionsCSV(store: store, maxGap: sessionGapMinutes * 60), name: "Final Cut sessions \(rangeName(interval)).csv")
                    }
                }
                .fixedSize()
            }

            HStack(spacing: 12) {
                StatTile(title: "Time", value: Fmt.hm(report.totalSeconds))
                StatTile(title: "Billable", value: Fmt.money(report.totalAmount))
                StatTile(title: "Clients", value: "\(report.tree.count)")
                StatTile(title: "Projects", value: "\(report.tree.flatMap { $0.children ?? [] }.flatMap { $0.children ?? [] }.count)")
            }

            if report.chart.isEmpty {
                Text("No time tracked in this range.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 160)
            } else {
                let maxHours = Self.maxColumnHours(report.chart)
                Chart(report.chart) { point in
                    BarMark(
                        x: .value("Day", point.column),
                        y: .value("Time", point.hours)
                    )
                    .foregroundStyle(by: .value("Event", point.event))
                }
                .chartXScale(domain: report.chartColumns)
                .chartYScale(domain: 0...max(1, maxHours.rounded(.up)))
                .chartYAxis {
                    AxisMarks(position: .leading, values: .stride(by: 1)) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let h = value.as(Double.self) { Text("\(Int(h)):00") }
                        }
                    }
                }
                .chartLegend(position: .bottom, alignment: .leading)
                .frame(height: 220)
            }

            List {
                HStack {
                    Text("Client › Event › Project").font(.caption.weight(.semibold))
                    Spacer()
                    Text("Time").font(.caption.weight(.semibold)).frame(width: 70, alignment: .trailing)
                    Text("Amount").font(.caption.weight(.semibold)).frame(width: 100, alignment: .trailing)
                }
                .foregroundStyle(.secondary)
                OutlineGroup(report.tree, children: \.children) { node in
                    HStack {
                        Text(node.name).lineLimit(1)
                        if let detail = node.detail {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(Fmt.hm(node.seconds)).monospacedDigit().frame(width: 70, alignment: .trailing)
                        Text(node.rate > 0 ? Fmt.money(node.amount) : "–")
                            .monospacedDigit().frame(width: 100, alignment: .trailing)
                    }
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    /// Tallest stacked column, in hours, so the axis fits it.
    private static func maxColumnHours(_ points: [ChartPoint]) -> Double {
        Dictionary(grouping: points, by: \.column).values.map { $0.reduce(0) { $0 + $1.hours } }.max() ?? 0
    }

    private func rangeName(_ interval: DateInterval) -> String {
        let end = interval.end.addingTimeInterval(-1)
        return "\(Fmt.isoDay.string(from: interval.start)) to \(Fmt.isoDay.string(from: end))"
    }
}

struct StatTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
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
    @AppStorage("sessionsRange") private var preset: RangePreset = .thisWeek
    @AppStorage("sessionGapMinutes") private var sessionGapMinutes: Double = 15
    @State private var customStart = Calendar.current.date(byAdding: .day, value: -30, to: Date())!
    @State private var customEnd = Date()
    @State private var showingAdd = false
    @State private var pendingDelete: (label: String, ids: [Int64])?

    var body: some View {
        let interval = preset.interval(customStart: customStart, customEnd: customEnd)
        let work = WorkSession.group(store.sessions(from: interval.start, to: interval.end), maxGap: sessionGapMinutes * 60)

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RangePicker(preset: $preset, customStart: $customStart, customEnd: $customEnd)
                Spacer()
                Text("Total \(Fmt.hm(work.reduce(0) { $0 + $1.seconds }))").monospacedDigit().foregroundStyle(.secondary)
                Button("Add Time…") { showingAdd = true }
            }

            if work.isEmpty {
                Text("No sessions in this range.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(work) { w in
                        DisclosureGroup {
                            ForEach(w.tree) { event in
                                DisclosureGroup {
                                    ForEach(event.children ?? []) { project in
                                        TimeRow(name: project.name, seconds: project.seconds)
                                            .contextMenu { deleteButton("“\(project.name)” in this session", project.sessionIDs) }
                                    }
                                } label: {
                                    TimeRow(name: event.name, seconds: event.seconds, bold: true)
                                        .contextMenu { deleteButton("“\(event.name)” in this session", event.sessionIDs) }
                                }
                            }
                        } label: {
                            HStack {
                                Text(Self.sessionTitle(w))
                                if w.manual {
                                    Text("added by hand").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Text(w.tree.map(\.name).joined(separator: ", "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text(Fmt.hm(w.seconds)).font(.body.weight(.semibold)).monospacedDigit()
                            }
                            .contextMenu { deleteButton("this whole session", w.pieces.map(\.id)) }
                        }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
            Text("A session is continuous Final Cut work; breaks of up to \(Int(sessionGapMinutes)) min are combined (change this in Settings). Click a session to see its events and projects. Right-click a session, event or project to delete that time.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .sheet(isPresented: $showingAdd) {
            AddTimeSheet().environmentObject(store)
        }
        .alert("Delete \(pendingDelete?.label ?? "")?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Delete", role: .destructive) {
                if let ids = pendingDelete?.ids { store.deleteSessions(ids: ids) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("This time will be removed from your reports. This can't be undone.")
        }
    }

    private func deleteButton(_ label: String, _ ids: [Int64]) -> some View {
        Button("Delete \(label)…", role: .destructive) { pendingDelete = (label, ids) }
    }

    /// "Thu, Dec 17 · 9:02 AM – 11:05 AM"
    static func sessionTitle(_ w: WorkSession) -> String {
        let day = w.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let from = w.start.formatted(date: .omitted, time: .shortened)
        let to = w.end.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(from) – \(to)"
    }
}

struct TimeRow: View {
    let name: String
    let seconds: Double
    var bold = false

    var body: some View {
        HStack {
            Text(name).fontWeight(bold ? .medium : .regular).lineLimit(1)
            Spacer()
            Text(Fmt.hm(seconds)).monospacedDigit().foregroundStyle(.secondary)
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
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Which client is each event for?").font(.headline)
                Text("Events bill to a client with the same name until you assign one. Several events can share a client.")
                    .font(.caption).foregroundStyle(.secondary)
                List(store.knownEvents()) { key in
                    EventClientRow(key: key, initial: map[key] ?? "")
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Hourly rates").font(.headline)
                Text("Used for the Billable column and CSV export.")
                    .font(.caption).foregroundStyle(.secondary)
                List(store.allClientNames(), id: \.self) { client in
                    RateRow(client: client, initial: rates[client] ?? 0)
                }
            }
            .frame(width: 300)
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
        HStack {
            VStack(alignment: .leading) {
                Text(key.event)
                Text(key.library).font(.caption).foregroundStyle(.secondary)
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
        HStack {
            Text(client).lineLimit(1)
            Spacer()
            TextField("0", value: $rate, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 80)
                .onSubmit { store.setRate(rate, for: client) }
                .onChange(of: rate) { _ in store.setRate(rate, for: client) }
            Text("/h").foregroundStyle(.secondary)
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
    }
}

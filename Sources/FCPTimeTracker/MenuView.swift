import SwiftUI

struct MenuView: View {
    @EnvironmentObject var tracker: Tracker
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = Calendar.current.dateInterval(of: .day, for: Date())!
        let report = Report(store: store, interval: today)

        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 9, height: 9)
                Text(tracker.status.label).font(.headline)
                Spacer()
                if tracker.status == .tracking, let start = tracker.sessionStart {
                    Text(start, style: .timer)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            if let ctx = tracker.context {
                VStack(alignment: .leading, spacing: 2) {
                    Text(ctx.displayProject).font(.body.weight(.semibold)).lineLimit(1)
                    Text("\(store.clientName(for: ctx.eventKey)) · \(ctx.event)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(ctx.library).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
                HStack {
                    Text("This project").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("Today \(Fmt.hm(store.totalSeconds(for: ctx, from: today.start, to: today.end)))  ·  All time \(Fmt.hm(store.totalSeconds(for: ctx)))")
                        .font(.caption.weight(.medium)).monospacedDigit()
                }
                if !tracker.accessibilityAllowed {
                    Button("Allow Accessibility for instant project switching…") {
                        NSWorkspace.shared.open(AXReader.settingsURL)
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }

            Divider()

            HStack {
                Text("Today").font(.subheadline.weight(.semibold))
                Spacer()
                Text(Fmt.hm(report.totalSeconds)).font(.subheadline.weight(.semibold)).monospacedDigit()
            }
            if report.tree.isEmpty {
                Text("No Final Cut time yet today.").font(.caption).foregroundStyle(.secondary)
            } else {
                ForEach(report.tree.prefix(6)) { client in
                    HStack {
                        Text(client.name).lineLimit(1)
                        Spacer()
                        Text(Fmt.hm(client.seconds)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
            }

            Divider()

            Toggle("Pause tracking", isOn: $tracker.paused)
                .toggleStyle(.switch)
                .controlSize(.small)

            HStack {
                Button("Open Reports…") {
                    openWindow(id: "reports")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var statusColor: Color {
        switch tracker.status {
        case .tracking: return .green
        case .idle, .inBackground: return .yellow
        case .paused: return .orange
        case .notRunning: return .gray
        }
    }
}

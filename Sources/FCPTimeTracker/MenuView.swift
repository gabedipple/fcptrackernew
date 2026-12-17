import SwiftUI

struct MenuView: View {
    @EnvironmentObject var tracker: Tracker
    @EnvironmentObject var store: Store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let today = Calendar.current.dateInterval(of: .day, for: Date())!
        let report = Report(store: store, interval: today)

        VStack(alignment: .leading, spacing: 14) {
            // Status
            HStack(spacing: 10) {
                StatusDot(color: statusColor, pulsing: tracker.status == .tracking)
                Text(tracker.status.label)
                    .font(AppFont.text(14, .semibold))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if tracker.status == .tracking, let start = tracker.sessionStart {
                    HStack(spacing: 5) {
                        Text("session").font(AppFont.text(12)).foregroundStyle(Theme.muted)
                        Text(start, style: .timer)
                            .font(AppFont.number(13, .medium))
                            .foregroundStyle(Theme.text2)
                    }
                }
            }

            // What Final Cut is working on
            if let ctx = tracker.context {
                let tint = Theme.eventColor(ctx.event)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(store.clientName(for: ctx.eventKey)) · \(ctx.event)")
                        .font(AppFont.text(12, .semibold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                    Text(ctx.displayProject)
                        .font(AppFont.text(17, .bold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Text("Library: \(ctx.library)")
                        .font(AppFont.text(12))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.16), tint.opacity(0.03)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                )
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.28)))

                HStack(spacing: 10) {
                    BigTile(title: "Project today", value: Fmt.hm(store.totalSeconds(for: ctx, from: today.start, to: today.end)))
                    BigTile(title: "All time", value: Fmt.hm(store.totalSeconds(for: ctx)))
                }

                if !tracker.accessibilityAllowed {
                    Button("Allow Accessibility for instant project switching…") {
                        NSWorkspace.shared.open(AXReader.settingsURL)
                    }
                    .buttonStyle(.link)
                    .font(AppFont.text(12))
                }
            }

            // Today, per client
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Today").font(AppFont.text(13, .semibold)).foregroundStyle(Theme.text)
                    Spacer()
                    Text(Fmt.hm(report.totalSeconds)).font(AppFont.number(16, .bold)).foregroundStyle(Theme.text)
                }
                if report.tree.isEmpty {
                    Text("No Final Cut time yet today.").font(AppFont.text(12)).foregroundStyle(Theme.muted)
                } else {
                    let top = report.tree.first?.seconds ?? 1
                    ForEach(report.tree.prefix(6)) { client in
                        VStack(spacing: 5) {
                            HStack {
                                Text(client.name).font(AppFont.text(13)).foregroundStyle(Theme.text).lineLimit(1)
                                Spacer()
                                Text(Fmt.hm(client.seconds)).font(AppFont.number(13, .medium)).foregroundStyle(Theme.text2)
                            }
                            ProgressBar(fraction: top > 0 ? client.seconds / top : 0, color: Theme.eventColor(client.name))
                        }
                    }
                }
            }

            Rectangle().fill(Theme.line).frame(height: 1)

            HStack(spacing: 8) {
                Toggle(isOn: $tracker.paused) {
                    Text("Pause tracking").font(AppFont.text(13)).foregroundStyle(Theme.text2)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(Theme.accent)
                Spacer()
                Button("Open Reports") {
                    openWindow(id: "reports")
                    NSApp.activate(ignoringOtherApps: true)
                }
                .buttonStyle(AccentButtonStyle())
            }

            HStack {
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .buttonStyle(.plain)
                    .font(AppFont.text(12))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(18)
        .frame(width: 320)
        // The popover window doesn't always shrink when the content does
        // (e.g. when Final Cut quits), so fill it and pin the content to the top.
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.popover.ignoresSafeArea())
    }

    private var statusColor: Color {
        switch tracker.status {
        case .tracking: return Theme.live
        case .idle, .inBackground: return Theme.warning
        case .paused: return Theme.danger
        case .notRunning: return Theme.faint
        }
    }
}

/// "Project today 1:25" style tile in the menu.
private struct BigTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(AppFont.text(11, .medium))
                .tracking(0.6)
                .foregroundStyle(Theme.muted)
            Text(value)
                .font(AppFont.number(28, .semibold))
                .foregroundStyle(Theme.text)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
    }
}

/// Thin rounded bar with a soft glow, for share-of-total.
struct ProgressBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.line)
                Capsule()
                    .fill(color)
                    .frame(width: max(height, geo.size.width * min(1, max(0, fraction))))
                    .shadow(color: color.opacity(0.6), radius: 5)
            }
        }
        .frame(height: height)
    }
}

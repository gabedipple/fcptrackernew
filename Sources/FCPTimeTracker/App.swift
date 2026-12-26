import SwiftUI

@main
struct FCPTimeTrackerApp: App {
    @StateObject private var tracker = Tracker.shared
    @StateObject private var store = Store.shared

    init() {
        // Diagnostic: write Final Cut's accessibility tree to
        // ~/Library/Application Support/FCPTimeTracker/ax-dump.txt and quit.
        if CommandLine.arguments.contains("--ax-probe") {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("FCPTimeTracker")
            let text = FCPDetector.runningFinalCut().map { AXReader.probe(pid: $0.processIdentifier) } ?? "Final Cut isn't running"
            try? text.write(to: dir.appendingPathComponent("ax-probe.txt"), atomically: true, encoding: .utf8)
            exit(0)
        }
        if CommandLine.arguments.contains("--ax-dump") {
            AXReader.writeDump()
            exit(0)
        }
        AppFont.registerBundled()
        Appearance.apply()
        AppIcon.followAppearance()
        Tracker.shared.start()
    }

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(tracker)
                .environmentObject(store)
        } label: {
            MenuBarLabel()
                .environmentObject(tracker)
                .environmentObject(store)
        }
        .menuBarExtraStyle(.window)

        Window("Final Cut Time Reports", id: "reports") {
            ReportsView()
                .environmentObject(tracker)
                .environmentObject(store)
                .frame(minWidth: 940, minHeight: 620)
        }
        .defaultSize(width: 1120, height: 780)
    }
}

/// Clapperboard clock in the menu bar, plus today's total while tracking.
struct MenuBarLabel: View {
    @EnvironmentObject var tracker: Tracker
    @EnvironmentObject var store: Store

    var body: some View {
        if tracker.status == .tracking {
            let today = Calendar.current.dateInterval(of: .day, for: Date())!
            let total = store.sessions(from: today.start, to: today.end).reduce(0.0) {
                $0 + min($1.end, today.end).timeIntervalSince(max($1.start, today.start))
            }
            MenuBarGlyph()
            Text(Fmt.hm(total))
        } else {
            if tracker.status == .paused {
                Image(systemName: "pause.circle")
            } else {
                MenuBarGlyph()
            }
        }
    }
}

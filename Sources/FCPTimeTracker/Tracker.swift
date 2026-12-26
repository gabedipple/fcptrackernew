import AppKit
import CoreGraphics

/// Polls every few seconds. Time counts only while Final Cut Pro is the
/// frontmost app and you've touched the keyboard or mouse recently.
@MainActor
final class Tracker: ObservableObject {
    static let shared = Tracker()

    enum Status: Equatable {
        case notRunning, inBackground, idle, paused, tracking

        var label: String {
            switch self {
            case .notRunning: return "Final Cut Pro isn't open"
            case .inBackground: return "Final Cut Pro isn't in front"
            case .idle: return "Idle"
            case .paused: return "Paused"
            case .tracking: return "Tracking"
            }
        }
    }

    @Published private(set) var status: Status = .notRunning
    @Published private(set) var context: FCPContext?
    @Published private(set) var sessionStart: Date?
    @Published private(set) var diagnostics = ""
    /// Where the current project came from: "timeline" (Accessibility) or "saved files".
    @Published private(set) var contextSource = ""
    @Published private(set) var accessibilityAllowed = AXReader.isTrusted
    @Published var paused: Bool = UserDefaults.standard.bool(forKey: "paused") {
        didSet {
            UserDefaults.standard.set(paused, forKey: "paused")
            tick()
        }
    }

    /// Minutes without keyboard or mouse input before tracking stops. Default 5.
    var idleThreshold: TimeInterval {
        let minutes = UserDefaults.standard.double(forKey: "idleMinutes")
        return (minutes > 0 ? minutes : 5) * 60
    }

    let tickInterval: TimeInterval = 5
    private let scanInterval: TimeInterval = 10

    private let store = Store.shared
    private let detector = FCPDetector()
    private let axReader = AXReader()
    private let taskDetector = TaskDetector()
    /// What kind of work is going on, from the latest click or key press in Final Cut.
    @Published private(set) var task: TaskKind = .cutting
    private var sessionTask: TaskKind?
    /// Last project name read from Final Cut's timeline.
    private var timelineProject: String?
    private var timelinePath = ""
    private var timer: Timer?
    private var started = false
    private var sessionID: Int64?
    private var sessionContext: FCPContext?
    /// Time tracked before the project was known, waiting to be assigned.
    private var pendingStart: Date?
    private var pendingLastTick: Date?
    private var lastTrackedTick: Date?
    private var lastScan = Date.distantPast

    func start() {
        guard !started else { return }
        started = true
        AXReader.requestTrust()
        taskDetector.start { [weak self] task in
            guard let self, task != self.task else { return }
            self.task = task
            self.tick()   // start a new piece for the new task right away
        }
        timer = Timer.scheduledTimer(withTimeInterval: tickInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.closeSession() }
            }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeSession() }
        }
        tick()
    }

    /// Re-scan Final Cut's libraries right now (used by the diagnostics panel).
    func rescan() {
        lastScan = .distantPast
        tick()
    }

    func tick() {
        let now = Date()

        guard FCPDetector.runningFinalCut() != nil else {
            closeSession()
            context = nil
            status = .notRunning
            diagnostics = detector.diagnostics
            return
        }

        if now.timeIntervalSince(lastScan) >= scanInterval || context == nil {
            context = detector.refresh()
            contextSource = "saved files"
            lastScan = now
        }

        // The project open in the timeline wins over the saved-files guess.
        // It's read in the background every tick while Final Cut is in front;
        // when it changes, tick() runs again at once so the switch shows up
        // straight away.
        accessibilityAllowed = AXReader.isTrusted
        if accessibilityAllowed, let fcp = NSWorkspace.shared.frontmostApplication, FCPDetector.isFinalCut(fcp) {
            axReader.requestTimelineProjectName(pid: fcp.processIdentifier, knownProjects: detector.knownProjectNames) { [weak self] name, path in
                guard let self else { return }
                self.timelinePath = path
                let changed = name != nil && name != self.timelineProject
                if name != nil { self.timelineProject = name }
                if changed { self.tick() }
            }
        } else if !accessibilityAllowed {
            timelineProject = nil
        }
        if let name = timelineProject {
            var mapped = detector.context(forProject: name)
            if mapped == nil, now.timeIntervalSince(lastScan) >= 2 {
                // A project created since the last scan.
                _ = detector.refresh()
                lastScan = now
                mapped = detector.context(forProject: name)
            }
            if let mapped {
                detector.override(with: mapped)
                context = mapped
                contextSource = "timeline"
            }
        }
        diagnostics = detector.diagnostics + "\nTimeline project (Accessibility): \(timelineProject ?? "not found")"
            + (timelinePath.isEmpty ? "" : "\n  at \(timelinePath)")
            + "\nCurrent task: \(task.rawValue)"

        if paused {
            closeSession()
            status = .paused
            return
        }

        guard FCPDetector.isFinalCut(NSWorkspace.shared.frontmostApplication) else {
            closeSession()
            status = .inBackground
            return
        }

        let idle = Self.secondsSinceLastInput()
        if idle >= idleThreshold {
            // Don't bill the idle stretch: end the session at the last input.
            closeSession(endingAt: now.addingTimeInterval(-idle))
            status = .idle
            return
        }

        status = .tracking
        guard let ctx = context else {
            // The project isn't known yet (usually the first seconds after
            // launch). Hold the time and give it to the first project that's
            // detected, rather than logging it under a placeholder.
            if let last = pendingLastTick, now.timeIntervalSince(last) >= tickInterval * 4 {
                pendingStart = nil
            }
            if pendingStart == nil { pendingStart = now }
            pendingLastTick = now
            return
        }
        let contiguous = lastTrackedTick.map { now.timeIntervalSince($0) < tickInterval * 4 } ?? false

        if let id = sessionID, sessionContext == ctx, sessionTask == task, contiguous {
            store.updateSessionEnd(id: id, end: now)
        } else {
            // Switching projects: hand over seamlessly at the previous tick.
            var startAt = (contiguous && sessionID != nil) ? (lastTrackedTick ?? now) : now
            if let pending = pendingStart, let last = pendingLastTick, now.timeIntervalSince(last) < tickInterval * 4 {
                startAt = min(startAt, pending)
            }
            closeSession()
            sessionID = store.insertSession(start: startAt, end: now, context: ctx, task: task)
            sessionContext = ctx
            sessionTask = task
            sessionStart = startAt
        }
        lastTrackedTick = now
    }

    /// Call before editing or deleting tracked time: ends the piece being
    /// tracked right now, so the next tick starts a fresh one instead of
    /// writing to a row that was just changed or removed.
    func endLivePiece() {
        closeSession()
        if status == .tracking { tick() }
    }

    private func closeSession(endingAt end: Date? = nil) {
        if let id = sessionID, let end, let start = sessionStart {
            if end <= start {
                store.deleteSessions(ids: [id])
            } else if let last = lastTrackedTick, end < last {
                store.updateSessionEnd(id: id, end: end)
            }
        }
        sessionID = nil
        sessionContext = nil
        sessionTask = nil
        sessionStart = nil
        lastTrackedTick = nil
        pendingStart = nil
        pendingLastTick = nil
    }

    static func secondsSinceLastInput() -> TimeInterval {
        // kCGAnyInputEventType
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }
}

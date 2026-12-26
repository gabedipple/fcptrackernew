import AppKit
import ApplicationServices

/// Reads the name of the project open in Final Cut Pro's timeline through the
/// macOS Accessibility API. Needs FCP Time Tracker to be allowed under
/// System Settings › Privacy & Security › Accessibility.
///
/// Finding the element: Final Cut shows the open project's name in the
/// timeline header, an AXMenuButton with identifier
/// "editor/timelineContainer/toolbar/projectNamePopUpButton" whose title is
/// the project name (Final Cut 11, found with --ax-dump). The reader walks Final Cut's window, collects text that
/// exactly matches a project name from the library scan, and accepts it only
/// from the project-name button or from under an element that mentions
/// "timeline". Lists, tables, outlines, the Browser's clips and "display
/// name" fields (which show every project's name) and the timeline's clips
/// (a clip can share a project's name) are skipped: they are also most of
/// Final Cut's elements, and each one takes a round trip to read. Once found, the
/// element is cached and simply re-read each tick, so switching projects
/// shows up as a new value; if it goes stale the walk runs again.
///
/// All Accessibility calls run on a background queue: Final Cut's tree is
/// large and replies can be slow, so the main thread never waits on them.
final class AXReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.fcptimetracker.ax", qos: .utility)
    private var busy = false   // main thread only

    /// Reads the timeline project name in the background and calls back on the
    /// main thread. Skips the request if the previous one is still running.
    func requestTimelineProjectName(pid: pid_t, knownProjects: Set<String>,
                                    completion: @escaping @MainActor (_ name: String?, _ path: String) -> Void) {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !busy else { return }
        busy = true
        queue.async {
            let name = self.timelineProjectName(pid: pid, knownProjects: knownProjects)
            let path = self.lastFoundPath
            DispatchQueue.main.async {
                self.busy = false
                MainActor.assumeIsolated { completion(name, path) }
            }
        }
    }

    static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows macOS's "allow Accessibility" prompt if not yet allowed.
    @discardableResult
    static func requestTrust() -> Bool {
        if AXIsProcessTrusted() { return true }
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!

    private var cached: AXUIElement?
    private var cachedScore = 0
    private var cachedPid: pid_t = 0
    private var lastWalk = Date.distantPast
    private var lastFoundPath = ""
    private var lastName: String?

    /// How long to wait before walking Final Cut's whole window again when
    /// the timeline name wasn't found.
    private let rewalkInterval: TimeInterval = 30

    /// The project name shown in the timeline, or nil if it can't be read.
    /// Call only on `queue`.
    private func timelineProjectName(pid: pid_t, knownProjects: Set<String>) -> String? {
        guard Self.isTrusted, !knownProjects.isEmpty else { lastName = nil; return nil }
        if cachedPid != pid { cached = nil; cachedPid = pid }

        if let el = cached {
            if let text = Self.text(of: el), knownProjects.contains(Self.clean(text)) {
                lastName = Self.clean(text)
                // Not Final Cut's own project-name button: keep looking for
                // it every so often, as this match may be a lookalike.
                if cachedScore < 3, Date().timeIntervalSince(lastWalk) >= rewalkInterval {
                    cached = nil
                } else {
                    return lastName
                }
            } else if cachedScore >= 3, Self.text(of: el) != nil {
                // Final Cut's project-name button, showing something that isn't
                // a known project (a compound clip, or a project created since
                // the last scan). It's still the right element: keep it, as
                // walking Final Cut's window again can take minutes.
                lastName = nil
                return nil
            } else {
                // Element gone or now shows something else (e.g. a compound clip):
                // look again. It was there a moment ago: allow one quick re-find.
                cached = nil
                lastWalk = .distantPast
            }
        }
        guard Date().timeIntervalSince(lastWalk) >= rewalkInterval else { return nil }
        lastWalk = Date()

        let app = AXUIElementCreateApplication(pid)
        Self.limitTimeouts(app)
        var windows = Self.elements(app, kAXWindowsAttribute)
        if let main = Self.element(app, kAXMainWindowAttribute) { windows.insert(main, at: 0) }

        var best: (el: AXUIElement, score: Int, path: String)?
        var budget = 6000
        for w in windows.prefix(3) {
            Self.walk(w, depth: 0, path: "", timeline: false, budget: &budget) { el, text, path, score in
                guard knownProjects.contains(text) else { return false }
                if best == nil || score > best!.score { best = (el, score, path) }
                return score >= 3   // Final Cut's own project-name button: done
            }
            if (best?.score ?? 0) >= 3 { break }
        }
        // Only trust a name read from the timeline itself. A matching name
        // elsewhere (a project's label in the Browser, a filmstrip, a title)
        // isn't what's open, so then the saved-files guess is used instead.
        guard let best, best.score >= 2 else { lastName = nil; return nil }
        cached = best.el
        cachedScore = best.score
        lastFoundPath = best.path
        lastName = Self.text(of: best.el).map(Self.clean)
        return lastName
    }

    // MARK: - Walking

    static let projectNameButtonID = "editor/timelineContainer/toolbar/projectNamePopUpButton"

    private static let skippedRoles: Set<String> = ["AXLayoutArea", "AXList", "AXTable", "AXOutline", "AXRow", "AXCell", "AXBrowser", "AXMenuBar", "AXMenu"]

    private static func walk(_ el: AXUIElement, depth: Int, path: String, timeline: Bool, budget: inout Int,
                             visit: (_ el: AXUIElement, _ text: String, _ path: String, _ score: Int) -> Bool) {
        budget -= 1
        guard budget > 0, depth < 30 else { return }
        // One round trip to Final Cut per element.
        let a = batch(el, [kAXRoleAttribute, kAXIdentifierAttribute, kAXDescriptionAttribute,
                           kAXTitleAttribute, kAXValueAttribute, kAXChildrenAttribute])
        let role = a[0] as? String ?? "?"
        if skippedRoles.contains(role) { return }
        if role == "AXScrollArea", (a[2] as? String) == "organizer" { return }
        let ident = a[1] as? String ?? ""
        let desc = a[2] as? String ?? ""
        let title = a[3] as? String ?? ""
        let value = a[4] as? String ?? ""
        let label = [ident, desc].first { !$0.isEmpty } ?? ""
        // Clip and project names in the Browser ("display name" fields).
        if role == "AXTextField", "\(ident) \(desc)".localizedCaseInsensitiveContains("display name") { return }
        let here = path + "/" + role + (label.isEmpty ? "" : "[\(label.prefix(40))]")
        let inTimeline = timeline || "\(ident) \(desc) \(title)".localizedCaseInsensitiveContains("timeline")
        let t = clean(value).isEmpty ? clean(title) : clean(value)
        // 3: Final Cut's project-name button; 2: anything in the timeline; 1: elsewhere.
        let score = ident == projectNameButtonID ? 3 : (inTimeline ? 2 : 1)
        if !t.isEmpty, visit(el, t, here, score) { budget = 0; return }
        for child in (a[5] as? [AXUIElement]) ?? [] {
            walk(child, depth: depth + 1, path: here, timeline: inTimeline, budget: &budget, visit: visit)
        }
    }

    // MARK: - Dump (run with --ax-dump)

    static func dump(pid: pid_t, maxDepth: Int = 15) -> String {
        var out = ["Accessibility allowed: \(isTrusted)", "Final Cut pid: \(pid)"]
        let app = AXUIElementCreateApplication(pid)
        limitTimeouts(app)
        if let main = element(app, kAXMainWindowAttribute) {
            out.append("Main window title: \(string(main, kAXTitleAttribute) ?? "-")  document: \(string(main, kAXDocumentAttribute) ?? "-")")
        }
        var count = 0
        func rec(_ el: AXUIElement, _ depth: Int) {
            count += 1
            guard count < 30000 else { return }
            let fields: [(String, String)] = [("sub", kAXSubroleAttribute), ("title", kAXTitleAttribute), ("desc", kAXDescriptionAttribute),
                                              ("id", kAXIdentifierAttribute), ("value", kAXValueAttribute), ("help", kAXHelpAttribute),
                                              ("doc", kAXDocumentAttribute)]
            let parts = fields.compactMap { k, a -> String? in
                guard let v = string(el, a), !v.isEmpty else { return nil }
                return "\(k)=\(v.count > 80 ? String(v.prefix(80)) + "…" : v)"
            }
            let role = string(el, kAXRoleAttribute) ?? "?"
            out.append(String(repeating: "  ", count: depth) + "[\(depth)] \(role) " + parts.joined(separator: " | "))
            guard depth < maxDepth else { return }
            for c in elements(el, kAXChildrenAttribute) { rec(c, depth + 1) }
        }
        AXUIElementSetMessagingTimeout(app, 3)
        var windows = elements(app, kAXWindowsAttribute)
        out.append("windows: \(windows.count)")
        if windows.isEmpty, let main = element(app, kAXMainWindowAttribute) { windows = [main] }
        for w in windows { rec(w, 0) }
        out.append("nodes: \(count)")
        return out.joined(separator: "\n")
    }

    /// Quick timing probe (run with --ax-probe): how Final Cut's tree answers.
    static func probe(pid: pid_t) -> String {
        var out = ["Accessibility allowed: \(isTrusted)", "Final Cut pid: \(pid)"]
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var t = Date()
        func lap(_ s: String) { out.append(String(format: "%.2fs ", Date().timeIntervalSince(t)) + s); t = Date() }
        var v: AnyObject?
        let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v)
        lap("windows err=\(err.rawValue) count=\((v as? [AXUIElement])?.count ?? -1)")
        let main = element(app, kAXMainWindowAttribute)
        lap("main window: \(main.map { string($0, kAXTitleAttribute) ?? "-" } ?? "none")")
        var visited = 0
        var found: [String] = []
        func rec(_ el: AXUIElement, _ d: Int) {
            visited += 1
            guard visited < 20000, d < 30 else { return }
            let a = batch(el, [kAXRoleAttribute, kAXIdentifierAttribute, kAXTitleAttribute, kAXChildrenAttribute, kAXDescriptionAttribute])
            let role = a[0] as? String ?? "?"
            if (a[1] as? String) == projectNameButtonID { found.append("button title=\(a[2] as? String ?? "nil") at node \(visited)") }
            if skippedRoles.contains(role) { return }
            if role == "AXScrollArea", (a[4] as? String) == "organizer" { return }
            for c in (a[3] as? [AXUIElement]) ?? [] { rec(c, d + 1) }
        }
        if let main { rec(main, 0) }
        lap("walk visited \(visited) nodes; \(found.isEmpty ? "button not found" : found.joined(separator: "; "))")
        return out.joined(separator: "\n")
    }

    static func writeDump() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FCPTimeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let text: String
        if let fcp = FCPDetector.runningFinalCut() {
            text = dump(pid: fcp.processIdentifier)
        } else {
            text = "Accessibility allowed: \(isTrusted)\nFinal Cut Pro isn't running."
        }
        try? text.write(to: dir.appendingPathComponent("ax-dump.txt"), atomically: true, encoding: .utf8)
    }

    // MARK: - Helpers

    /// Don't let a slow or busy Final Cut block us for long.
    private static func limitTimeouts(_ app: AXUIElement) {
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.5)
        AXUIElementSetMessagingTimeout(app, 0.5)
    }

    /// Several attributes in one call; missing ones come back as nil.
    private static func batch(_ el: AXUIElement, _ attrs: [String]) -> [AnyObject?] {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, attrs as CFArray, [], &values) == .success,
              let arr = values as? [AnyObject], arr.count == attrs.count else {
            return Array(repeating: nil, count: attrs.count)
        }
        // Missing attributes come back as AXValue errors, not the expected type.
        return arr.map { CFGetTypeID($0) == AXValueGetTypeID() ? nil : $0 }
    }

    private static func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func text(of el: AXUIElement) -> String? {
        for a in [kAXValueAttribute, kAXTitleAttribute] {
            if let s = string(el, a), !s.trimmingCharacters(in: .whitespaces).isEmpty { return s }
        }
        return nil
    }

    private static func raw(_ el: AXUIElement, _ attr: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success ? v : nil
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        guard let v = raw(el, attr) else { return nil }
        if let s = v as? String { return s }
        if let u = v as? URL { return u.path }
        return nil
    }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        guard let v = raw(el, attr), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func elements(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        (raw(el, attr) as? [AXUIElement]) ?? []
    }
}

import AppKit
import SwiftUI
import ApplicationServices

/// The kind of work being done in Final Cut Pro.
enum TaskKind: String, CaseIterable, Identifiable {
    case cutting = "Cutting"
    case colour = "Colour grading"
    case audio = "Audio adjustments"
    case captions = "Captioning"
    case effects = "Effects"
    case export = "Export"

    var id: String { rawValue }

    /// Label for time tracked before task detection existed, or added by hand.
    static let unknownLabel = "Not classified"

    /// Fixed colour per task, so charts always match.
    var color: Color {
        switch self {
        case .cutting: return .themed(dark: 0x4FC3F7, light: 0x1E8FE0)
        case .colour: return .themed(dark: 0xFF7A59, light: 0xF0603F)
        case .audio: return .themed(dark: 0x3DF5A2, light: 0x12A87A)
        case .captions: return .themed(dark: 0xFFC857, light: 0xE8A400)
        case .effects: return .themed(dark: 0xC38BFF, light: 0x9B5CF5)
        case .export: return .themed(dark: 0x8E96A8, light: 0x8A90A0)
        }
    }

    static func order(_ label: String) -> Int {
        allCases.firstIndex { $0.rawValue == label } ?? allCases.count
    }
}

/// Works out which kind of task is being done from where you actually click,
/// drag, scroll or type in Final Cut: the element under the mouse (or the
/// focused element for key presses) and the panels it sits in. An inspector
/// that's merely open doesn't count; only interacting with it does.
///
/// Rules:
/// - Share/export windows → Export
/// - Captions anywhere (caption clips, caption inspector, caption editor) → Captioning
/// - Inspector: the section you're in (Final Cut lays sections out as a
///   heading check box followed by its controls) decides: colour board,
///   wheels, curves, hue/saturation, color conform… → Colour grading;
///   volume, pan, audio enhancements, EQ… → Audio adjustments; anything else
///   (transform, crop, distort, compositing, effects, titles) → Effects
/// - Effects/Transitions/Titles browsers → Effects
/// - Timeline, browser, viewer and everything else → Cutting (includes review)
///
/// Every sample is also written to task-log.txt so the rules can be tuned.
final class TaskDetector: @unchecked Sendable {
    private let queue = DispatchQueue(label: "local.fcptimetracker.task", qos: .utility)
    private var busy = false            // main thread only
    private var pending: (Bool, CGPoint)?
    private var lastSample = Date.distantPast
    private var monitor: Any?
    private var onTask: (@MainActor (TaskKind) -> Void)?
    private var lastTask: TaskKind?   // main thread only

    /// Starts watching clicks, drags, scrolls and key presses (only that they
    /// happen, never which keys) while Final Cut Pro is in front, and reports
    /// the task each one belongs to. The latest task applies until the next.
    func start(onTask: @escaping @MainActor (TaskKind) -> Void) {
        self.onTask = onTask
        guard monitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown,
                                           .leftMouseDragged, .scrollWheel, .keyDown]
        monitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            let isClick = [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
            let isKey = event.type == .keyDown
            MainActor.assumeIsolated { self?.handle(isClick: isClick, isKey: isKey) }
        }
    }

    @MainActor
    private func handle(isClick: Bool, isKey: Bool) {
        guard AXReader.isTrusted, let fcp = NSWorkspace.shared.frontmostApplication,
              FCPDetector.isFinalCut(fcp) else { return }
        // Clicks always count; drags, scrolls and typing at most twice a second.
        guard isClick || Date().timeIntervalSince(lastSample) >= 0.5 else { return }
        let loc = NSEvent.mouseLocation
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let point = CGPoint(x: loc.x, y: primaryHeight - loc.y)   // AX uses top-left coordinates
        if busy { pending = (isKey, point); return }
        run(pid: fcp.processIdentifier, useFocus: isKey, point: point)
    }

    @MainActor
    private func run(pid: pid_t, useFocus: Bool, point: CGPoint) {
        busy = true
        lastSample = Date()
        let previous = lastTask
        queue.async {
            let (task, note) = self.detect(pid: pid, useFocus: useFocus, point: point, previous: previous)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.busy = false
                    Self.log(task: task, input: useFocus ? "key" : "mouse", note: note)
                    if let task { self.lastTask = task; self.onTask?(task) }
                    if let (key, pt) = self.pending {
                        self.pending = nil
                        self.run(pid: pid, useFocus: key, point: pt)
                    }
                }
            }
        }
    }

    // MARK: - Detection (background queue)

    private struct Node {
        let el: AXUIElement
        let role: String
        let text: String  // desc, id, title, help, lowercased
    }

    private func detect(pid: pid_t, useFocus: Bool, point: CGPoint, previous: TaskKind?) -> (TaskKind?, String) {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var start: AXUIElement?
        if useFocus {
            start = Self.element(app, kAXFocusedUIElementAttribute)
        } else {
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit) == .success { start = hit }
        }
        guard let start else { return (nil, "no element") }
        var hitPid: pid_t = 0
        AXUIElementGetPid(start, &hitPid)
        guard hitPid == pid else { return (nil, "not Final Cut") }

        // The element and its containers, innermost first.
        var chain: [Node] = []
        var cur: AXUIElement? = start
        while let el = cur, chain.count < 40 {
            let a = Self.batch(el, [kAXRoleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute,
                                    kAXTitleAttribute, kAXHelpAttribute, kAXValueAttribute, kAXParentAttribute])
            let role = a[0] as? String ?? ""
            // Only short values (labels), not long text contents.
            let value = (a[5] as? String).flatMap { $0.count <= 60 ? $0 : nil } ?? ""
            let text = [a[1], a[2], a[3], a[4]].compactMap { $0 as? String }.joined(separator: " ") + " " + value
            chain.append(Node(el: el, role: role, text: text.lowercased()))
            if let p = a[6], CFGetTypeID(p) == AXUIElementGetTypeID() { cur = (p as! AXUIElement) } else { cur = nil }
        }
        let roles = chain.map(\.role)
        let note = chain.prefix(8).map { "\($0.role)[\($0.text.trimmingCharacters(in: .whitespaces).prefix(50))]" }.joined(separator: " < ")
        let all = chain.map(\.text).joined(separator: " | ")

        // Menus are fleeting: keep whatever was going on.
        if roles.contains("AXMenu") || roles.contains("AXMenuBar") || roles.contains("AXMenuItem") { return (nil, "menu: " + note) }

        // Export: a Share window (titled after its destination) or sheet.
        if let w = chain.last(where: { $0.role == "AXWindow" }), !w.text.hasPrefix("final cut pro"), Self.isShareWindow(w) {
            return (.export, note + " [share window]")
        }
        if let sheet = chain.first(where: { $0.role == "AXSheet" }) {
            if Self.subtree(sheet.el, mentions: ["caption", "subtitle"]) { return (.captions, note + " [caption sheet]") }
            if Self.subtree(sheet.el, mentions: ["share", "export"]) { return (.export, note + " [share sheet]") }
        }

        if all.contains("caption") || all.contains("subtitle") { return (.captions, note) }

        // Clicking an inspector's tab button: the tab says what's next.
        if let first = chain.first, first.role == "AXCheckBox", first.text.contains(" inspector") {
            if first.text.contains("color inspector") { return (.colour, note) }
            if first.text.contains("audio inspector") { return (.audio, note) }
            if first.text.contains("caption") { return (.captions, note) }
            if first.text.contains("share inspector") { return (.export, note) }
            return (nil, "inspector tab: " + note)   // video, text, info…: wait for the next click
        }

        // The Text inspector edits titles, and caption text after a caption is selected.
        if chain.contains(where: { $0.role == "AXScrollArea" && $0.text.hasPrefix("text") }) {
            return (previous == .captions ? .captions : .effects, note + " [text inspector]")
        }

        // The audio inspector header (volume slider) and audio meters.
        if all.contains("volume slider") || all.contains("audio meter") { return (.audio, note) }

        // Inspector: which tab is showing, then which section you're in.
        if let pane = Self.inspectorPane(chain) {
            let tab = Self.selectedTab(near: pane.pane, containing: "inspector") ?? ""
            var section: String?
            if let idx = pane.scrollIndex, idx > 0 {
                section = Self.sectionHeading(container: chain[idx].el, child: chain[idx - 1].el)
            }
            let probe = [tab, section ?? "", chain.prefix((pane.scrollIndex ?? 3) + 1).map(\.text).joined(separator: " ")].joined(separator: " | ")
            let detail = " [tab: \(tab.isEmpty ? "?" : String(tab.prefix(30)))\(section.map { "; §" + $0 } ?? "")]"
            return (Self.inspectorTask(tab: tab, section: section, text: probe), note + detail)
        }

        // Caption lists and editor in the Timeline Index (Captions tab selected).
        if let list = chain.firstIndex(where: { ["AXOutline", "AXTable", "AXList"].contains($0.role) }),
           let tab = Self.selectedTab(near: chain[min(list + 2, chain.count - 1)].el, containing: "caption") {
            return (.captions, note + " [\(tab)]")
        }

        // A click on a bare window, toolbar or divider says nothing about the task.
        if let first = chain.first {
            let bare = ["AXWindow", "AXApplication", "AXToolbar", "AXSplitGroup", "AXSplitter"].contains(first.role)
                || (["AXGroup", "AXScrollArea"].contains(first.role) && first.text.trimmingCharacters(in: .whitespaces).isEmpty)
            if bare { return (nil, "background: " + note) }
        }

        if Self.strongColour.contains(where: all.contains) { return (.colour, note) }
        if all.contains("effects browser") || all.contains("transitions browser") || all.contains("effectstransitions")
            || all.contains("titles and generators") || all.contains("generators browser") {
            return (.effects, note)
        }
        return (.cutting, note)
    }

    // MARK: - Rules

    /// Words that only ever mean colour work.
    private static let strongColour = ["color board", "colour board", "color wheels", "colour wheels", "color curves",
                                       "colour curves", "hue/saturation", "color correction", "colour correction",
                                       "color inspector", "colour inspector", "color conform", "balance color", "match color"]
    /// Words that mean colour work when used inside the inspector.
    private static let weakColour = ["color", "colour", "saturation", "exposure", "temperature", "tint", "shadows",
                                     "midtones", "highlights", "luma", "hue", "lut", "white balance"]
    private static let audioWords = ["volume", "pan", "audio", "equaliz", "loudness", "noise removal", "hum removal",
                                     "voice isolation", "channel configuration", "fader"]

    private static func inspectorTask(tab: String, section: String?, text: String) -> TaskKind {
        if tab.contains("caption") { return .captions }
        if tab.contains("color") || tab.contains("colour") { return .colour }
        if tab.contains("audio") { return .audio }
        if tab.contains("share") { return .export }
        if tab.contains("info") { return .cutting }
        // Video, title, text, generator, transition inspectors (or unknown):
        // colour effects like Color Board live here too, so look at the section.
        let sec = section ?? ""
        if strongColour.contains(where: sec.contains) || weakColour.contains(where: sec.contains) { return .colour }
        if strongColour.contains(where: text.contains) { return .colour }
        if tab.isEmpty {
            if weakColour.contains(where: text.contains) { return .colour }
            if audioWords.contains(where: text.contains) { return .audio }
        }
        return .effects
    }

    private static let shareDestinations = ["apple devices", "youtube", "vimeo", "facebook", "export file", "master file",
                                            "dvd", "blu-ray", "compressor", "share", "export", "h.264", "hevc", "prores",
                                            "save current frame", "image sequence", "bundle"]

    private static func isShareWindow(_ w: Node) -> Bool {
        if shareDestinations.contains(where: w.text.contains) { return true }
        return subtree(w.el, maxNodes: 250) { role, text, _ in
            role == "AXButton" && (text.contains("next…") || text.contains("next...") || text == "share" || text.hasPrefix("share "))
        }
    }

    /// The inspector pane in the chain: the AXScrollArea described as
    /// "inspector", or a group that contains one (its header, where e.g. the
    /// audio volume slider sits).
    private static func inspectorPane(_ chain: [Node]) -> (pane: AXUIElement, scrollIndex: Int?)? {
        if let i = chain.firstIndex(where: { $0.role == "AXScrollArea" && $0.text.contains("inspector") }) {
            return (i + 1 < chain.count ? chain[i + 1].el : chain[i].el, i)
        }
        for n in chain.prefix(6) {
            if n.role == "AXSplitGroup" || n.role == "AXWindow" { break }
            guard n.role == "AXGroup" else { continue }
            let kids = elements(n.el, kAXChildrenAttribute)
            guard kids.count <= 40 else { continue }
            for k in kids {
                let a = batch(k, [kAXRoleAttribute, kAXDescriptionAttribute])
                if (a[0] as? String) == "AXScrollArea", ((a[1] as? String) ?? "").lowercased().contains("inspector") {
                    return (n.el, nil)
                }
            }
        }
        return nil
    }

    /// The selected tab-like control (check box, radio button or tab, value 1)
    /// whose label contains `word`, searched in `start` and up to two levels
    /// above it. Returns its label.
    private static func selectedTab(near start: AXUIElement, containing word: String) -> String? {
        var root = start
        for _ in 0..<2 {
            if let p = element(root, kAXParentAttribute) { root = p } else { break }
        }
        var found: String?
        _ = subtree(root, maxNodes: 400) { role, text, value in
            guard ["AXCheckBox", "AXRadioButton", "AXTab"].contains(role), text.contains(word),
                  (value as? NSNumber)?.intValue == 1 else { return false }
            found = text
            return true
        }
        return found
    }

    private static func subtree(_ root: AXUIElement, mentions words: [String]) -> Bool {
        subtree(root, maxNodes: 250) { _, text, _ in words.contains(where: text.contains) }
    }

    /// Breadth-first search of a subtree (capped) for an element matching `match`.
    private static func subtree(_ root: AXUIElement, maxNodes: Int,
                                match: (_ role: String, _ text: String, _ value: AnyObject?) -> Bool) -> Bool {
        var queue = [root]
        var seen = 0
        while !queue.isEmpty, seen < maxNodes {
            let el = queue.removeFirst()
            seen += 1
            let a = batch(el, [kAXRoleAttribute, kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, kAXChildrenAttribute])
            let value = (a[3] as? String).flatMap { $0.count <= 80 ? $0 : nil } ?? ""
            let text = ([a[1], a[2]].compactMap { $0 as? String } + [value]).joined(separator: " ").lowercased()
            if match(a[0] as? String ?? "", text, a[3]) { return true }
            queue += (a[4] as? [AXUIElement]) ?? []
        }
        return false
    }

    /// The heading of the inspector section containing `child`: the closest
    /// earlier sibling that is a section's "… check box" (e.g. "color board 1
    /// check box") or its heading text.
    private static func sectionHeading(container: AXUIElement, child: AXUIElement) -> String? {
        let siblings = elements(container, kAXChildrenAttribute)
        guard let i = siblings.firstIndex(where: { CFEqual($0, child) }) else { return nil }
        var checked = 0
        for s in siblings[..<(i + 1)].reversed() where checked < 80 {
            checked += 1
            let a = batch(s, [kAXRoleAttribute, kAXDescriptionAttribute])
            if (a[0] as? String) == "AXCheckBox", let d = (a[1] as? String)?.lowercased(), d.hasSuffix(" check box") {
                return String(d.dropLast(" check box".count))
            }
        }
        return nil
    }

    // MARK: - Helpers

    private static func batch(_ el: AXUIElement, _ attrs: [String]) -> [AnyObject?] {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(el, attrs as CFArray, [], &values) == .success,
              let arr = values as? [AnyObject], arr.count == attrs.count else {
            return Array(repeating: nil, count: attrs.count)
        }
        return arr.map { CFGetTypeID($0) == AXValueGetTypeID() ? nil : $0 }
    }

    private static func element(_ el: AXUIElement, _ attr: String) -> AXUIElement? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success, let v,
              CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    private static func elements(_ el: AXUIElement, _ attr: String) -> [AXUIElement] {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    // MARK: - Log (for tuning the rules)

    static let logURL: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("FCPTimeTracker/task-log.txt")

    private static func log(task: TaskKind?, input: String, note: String) {
        let line = "\(Fmt.isoDay.string(from: Date())) \(Fmt.hmsClock.string(from: Date()))\t\(task?.rawValue ?? "-")\t\(input)\t\(note)\n"
        guard let data = line.data(using: .utf8) else { return }
        let fm = FileManager.default
        if let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 5_000_000 {
            try? fm.removeItem(at: logURL.deletingPathExtension().appendingPathExtension("old.txt"))
            try? fm.moveItem(at: logURL, to: logURL.deletingPathExtension().appendingPathExtension("old.txt"))
        }
        if let h = try? FileHandle(forWritingTo: logURL) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            try? data.write(to: logURL)
        }
    }
}

import AppKit
import CProc

/// Figures out which Final Cut Pro library, event and project is being worked on.
///
/// How it works:
/// 1. Lists the files Final Cut Pro has open (no special permission needed for
///    your own processes) to find the libraries (.fcpbundle) that are open.
///    Falls back to Final Cut's own preferences if that finds nothing.
/// 2. Inside each library, every event is a folder with a CurrentVersion.fcpevent
///    database, and every project is a subfolder of its event with its own
///    CurrentVersion.fcpevent. Final Cut saves to these databases continuously
///    as you edit.
/// 3. The database that changed most recently is what you're working on. When
///    nothing changes (for example during playback) the last known project is kept.
final class FCPDetector {
    struct Candidate {
        let context: FCPContext
        let modified: Date
    }

    static func isFinalCut(_ app: NSRunningApplication?) -> Bool {
        guard let id = app?.bundleIdentifier else { return false }
        return id.hasPrefix("com.apple.FinalCut")
    }

    static func runningFinalCut() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { isFinalCut($0) }
    }

    private(set) var current: FCPContext?
    private(set) var openLibraries: [URL] = []
    private(set) var librarySource = ""
    private(set) var lastCandidates: [Candidate] = []
    private var lastSeen: [FCPContext: Date] = [:]

    /// Re-scans the open libraries and returns the current context.
    func refresh() -> FCPContext? {
        guard let app = Self.runningFinalCut() else {
            current = nil
            openLibraries = []
            lastCandidates = []
            return nil
        }

        let openPaths = Self.openFilePaths(pid: app.processIdentifier)
        var libs = Set<String>()
        for path in openPaths {
            if let r = path.range(of: ".fcpbundle") {
                libs.insert(String(path[..<r.upperBound]))
            }
        }
        if libs.isEmpty {
            openLibraries = Self.librariesFromPreferences()
            librarySource = "Final Cut preferences"
        } else {
            openLibraries = libs.sorted().map { URL(fileURLWithPath: $0) }
            librarySource = "open files"
        }

        var candidates: [Candidate] = []
        for lib in openLibraries { candidates += Self.scan(library: lib) }
        lastCandidates = candidates.sorted { $0.modified > $1.modified }

        // Which databases changed since the last scan?
        var changed: [Candidate] = []
        for c in candidates {
            if let prev = lastSeen[c.context], c.modified > prev { changed.append(c) }
            lastSeen[c.context] = c.modified
        }

        // Several projects saved within the same second usually means Final Cut
        // saved one project while switching to another: don't guess from them.
        let newestChange = changed.map(\.modified).max() ?? .distantPast
        let simultaneous = changed.filter {
            $0.context.project != nil && newestChange.timeIntervalSince($0.modified) < 1
        }
        let looksLikeSwitch = Set(simultaneous.map(\.context)).count >= 2

        if !looksLikeSwitch, let best = Self.pick(changed) {
            current = best.context
        } else if current == nil || !candidates.contains(where: { $0.context == current }) {
            current = Self.pick(candidates)?.context
        }
        return current
    }

    /// Every project name in the open libraries.
    var knownProjectNames: Set<String> {
        Set(lastCandidates.compactMap(\.context.project))
    }

    /// The library/event/project for a project name read from the timeline.
    /// If several events have a project with that name, prefer the current
    /// event, then the one whose database changed most recently.
    func context(forProject name: String) -> FCPContext? {
        let matches = lastCandidates.filter { $0.context.project == name }
        if let cur = current, let m = matches.first(where: { $0.context.eventKey == cur.eventKey }) {
            return m.context
        }
        return matches.max(by: { $0.modified < $1.modified })?.context
    }

    /// The timeline says which project is open: use it, and let the file
    /// heuristic carry on from there.
    func override(with context: FCPContext) {
        current = context
    }

    /// Newest change wins, but a project edit made within a few seconds of its
    /// event's database changing is preferred over the event itself, since
    /// editing a project can also touch the event database.
    private static func pick(_ candidates: [Candidate]) -> Candidate? {
        guard let newest = candidates.max(by: { $0.modified < $1.modified }) else { return nil }
        if newest.context.project == nil {
            let siblings = candidates.filter {
                $0.context.project != nil &&
                $0.context.eventKey == newest.context.eventKey &&
                newest.modified.timeIntervalSince($0.modified) < 15
            }
            if let project = siblings.max(by: { $0.modified < $1.modified }) { return project }
        }
        return newest
    }

    // MARK: - Library scanning

    static func scan(library: URL) -> [Candidate] {
        let fm = FileManager.default
        let libName = library.deletingPathExtension().lastPathComponent
        var out: [Candidate] = []
        guard let eventDirs = try? fm.contentsOfDirectory(at: library, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return out
        }
        for eventDir in eventDirs where isDirectory(eventDir) {
            guard let eventDate = databaseDate(in: eventDir) else { continue }
            let eventName = eventDir.lastPathComponent
            out.append(Candidate(context: FCPContext(library: libName, event: eventName, project: nil), modified: eventDate))

            guard let projectDirs = try? fm.contentsOfDirectory(at: eventDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { continue }
            for projectDir in projectDirs where isDirectory(projectDir) {
                guard let projectDate = databaseDate(in: projectDir) else { continue }
                out.append(Candidate(
                    context: FCPContext(library: libName, event: eventName, project: projectDir.lastPathComponent),
                    modified: projectDate))
            }
        }
        return out
    }

    /// Latest modification time of the CurrentVersion.* database files in a folder,
    /// or nil if the folder has no Final Cut database.
    private static func databaseDate(in dir: URL) -> Date? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.appendingPathComponent("CurrentVersion.fcpevent").path),
              let files = try? fm.contentsOfDirectory(atPath: dir.path) else { return nil }
        var latest: Date?
        for name in files where name.hasPrefix("CurrentVersion") {
            let attrs = try? fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path)
            if let d = attrs?[.modificationDate] as? Date, d > (latest ?? .distantPast) { latest = d }
        }
        return latest
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    // MARK: - Finding open libraries

    static func openFilePaths(pid: pid_t) -> [String] {
        let size = 1 << 20
        var buffer = [CChar](repeating: 0, count: size)
        let written = cproc_open_paths(pid, &buffer, size)
        guard written > 0 else { return [] }
        let bytes = buffer[0..<written].map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self).split(separator: "\n").map(String.init)
    }

    static func librariesFromPreferences() -> [URL] {
        var urls: [URL] = []
        for key in ["FFActiveLibraries", "FFRecentLibraries"] {
            guard let items = CFPreferencesCopyAppValue(key as CFString, "com.apple.FinalCut" as CFString) as? [Any] else { continue }
            for item in items {
                if let data = item as? Data {
                    var stale = false
                    if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &stale) {
                        urls.append(url)
                    }
                } else if let path = item as? String {
                    urls.append(URL(fileURLWithPath: path))
                }
            }
            if !urls.isEmpty { break }
        }
        return urls.filter { $0.pathExtension == "fcpbundle" }
    }

    // MARK: - Diagnostics

    var diagnostics: String {
        var lines: [String] = []
        lines.append("Final Cut running: \(Self.runningFinalCut()?.bundleIdentifier ?? "no")")
        lines.append("Libraries (from \(librarySource.isEmpty ? "n/a" : librarySource)):")
        for l in openLibraries { lines.append("  \(l.path)") }
        lines.append("Accessibility allowed: \(AXReader.isTrusted ? "yes" : "no")")
        if let c = current {
            lines.append("Current: \(c.library) › \(c.event) › \(c.displayProject)")
        } else {
            lines.append("Current: none")
        }
        lines.append("Most recently saved:")
        for c in lastCandidates.prefix(8) {
            lines.append("  \(Fmt.dateTime.string(from: c.modified))  \(c.context.library) › \(c.context.event) › \(c.context.displayProject)")
        }
        return lines.joined(separator: "\n")
    }
}

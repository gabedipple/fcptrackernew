import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Local SQLite storage for tracked sessions, event-to-client mapping and client rates.
/// Lives in ~/Library/Application Support/FCPTimeTracker/tracker.sqlite.
final class Store: ObservableObject {
    static let shared = Store()

    /// Bumped on every write so SwiftUI views refresh.
    @Published private(set) var revision = 0

    let databaseURL: URL
    private var db: OpaquePointer?

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FCPTimeTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        databaseURL = dir.appendingPathComponent("tracker.sqlite")
        if sqlite3_open(databaseURL.path, &db) != SQLITE_OK {
            NSLog("FCPTimeTracker: could not open database at \(databaseURL.path)")
        }
        exec("PRAGMA journal_mode=WAL;")
        exec("""
        CREATE TABLE IF NOT EXISTS sessions(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            start REAL NOT NULL,
            end REAL NOT NULL,
            library TEXT NOT NULL,
            event TEXT NOT NULL,
            project TEXT,
            manual INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS sessions_start ON sessions(start);
        CREATE TABLE IF NOT EXISTS event_clients(
            library TEXT NOT NULL,
            event TEXT NOT NULL,
            client TEXT NOT NULL,
            PRIMARY KEY(library, event)
        );
        CREATE TABLE IF NOT EXISTS clients(
            name TEXT PRIMARY KEY,
            rate REAL NOT NULL DEFAULT 0
        );
        """)
        // Added later; these fail harmlessly once the columns exist.
        exec("ALTER TABLE sessions ADD COLUMN work_id INTEGER")
        exec("ALTER TABLE sessions ADD COLUMN edited INTEGER NOT NULL DEFAULT 0")
        exec("ALTER TABLE sessions ADD COLUMN task TEXT")
        removeUnknownEvent()
    }

    /// Older versions logged a few seconds under "Unknown event" when the
    /// project wasn't detected yet. Give that time to the project worked on
    /// right after it (or right before it, within 5 minutes); drop it if
    /// there's none. Runs at every launch; does nothing once it's clean.
    private func removeUnknownEvent() {
        let unknown = FCPContext.legacyUnknown
        var rows: [(id: Int64, start: Double, end: Double)] = []
        run("SELECT id, start, end FROM sessions WHERE library = ? AND event = ?", [unknown.library, unknown.event]) { s in
            rows.append((sqlite3_column_int64(s, 0), sqlite3_column_double(s, 1), sqlite3_column_double(s, 2)))
        }
        let gap = 5.0 * 60
        exec("BEGIN")
        for row in rows {
            var target: FCPContext?
            let nearby = "SELECT library, event, project FROM sessions WHERE NOT (library = ? AND event = ?)"
            run(nearby + " AND start >= ? AND start <= ? ORDER BY start LIMIT 1",
                [unknown.library, unknown.event, row.end - 1, row.end + gap]) { s in
                target = FCPContext(library: self.text(s, 0) ?? "", event: self.text(s, 1) ?? "", project: self.text(s, 2))
            }
            if target == nil {
                run(nearby + " AND end <= ? AND end >= ? ORDER BY end DESC LIMIT 1",
                    [unknown.library, unknown.event, row.start + 1, row.start - gap]) { s in
                    target = FCPContext(library: self.text(s, 0) ?? "", event: self.text(s, 1) ?? "", project: self.text(s, 2))
                }
            }
            if let target {
                run("UPDATE sessions SET library = ?, event = ?, project = ? WHERE id = ?",
                    [target.library, target.event, target.project, row.id])
            } else {
                run("DELETE FROM sessions WHERE id = ?", [row.id])
            }
        }
        run("DELETE FROM event_clients WHERE library = ? AND event = ?", [unknown.library, unknown.event])
        run("DELETE FROM clients WHERE name = ? AND NOT EXISTS (SELECT 1 FROM event_clients WHERE client = ?)", [unknown.event, unknown.event])
        exec("COMMIT")
        if !rows.isEmpty { NSLog("FCPTimeTracker: reassigned or removed \(rows.count) 'Unknown event' pieces") }
    }

    // MARK: - SQLite helpers

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    private func run(_ sql: String, _ args: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            NSLog("FCPTimeTracker SQL error: \(String(cString: sqlite3_errmsg(db)))")
            return
        }
        defer { sqlite3_finalize(stmt) }
        for (i, arg) in args.enumerated() {
            let idx = Int32(i + 1)
            switch arg {
            case let v as Double: sqlite3_bind_double(stmt, idx, v)
            case let v as Int64: sqlite3_bind_int64(stmt, idx, v)
            case let v as Int: sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as String: sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            default: sqlite3_bind_null(stmt, idx)
            }
        }
        while sqlite3_step(stmt) == SQLITE_ROW { row?(stmt) }
    }

    private func text(_ stmt: OpaquePointer, _ col: Int32) -> String? {
        guard let c = sqlite3_column_text(stmt, col) else { return nil }
        return String(cString: c)
    }

    private func changed() {
        if Thread.isMainThread { revision &+= 1 } else { DispatchQueue.main.async { self.revision &+= 1 } }
    }

    // MARK: - Sessions

    @discardableResult
    func insertSession(start: Date, end: Date, context: FCPContext, manual: Bool = false, task: TaskKind? = nil) -> Int64 {
        run("INSERT INTO sessions(start, end, library, event, project, manual, task) VALUES(?,?,?,?,?,?,?)",
            [start.timeIntervalSince1970, end.timeIntervalSince1970,
             context.library, context.event, context.project, manual ? 1 : 0, task?.rawValue])
        let id = sqlite3_last_insert_rowid(db)
        changed()
        return id
    }

    func updateSessionEnd(id: Int64, end: Date) {
        run("UPDATE sessions SET end = ? WHERE id = ?", [end.timeIntervalSince1970, id])
        changed()
    }

    /// Sets the total time of `pieces` (one event's or project's time in a
    /// work session) to `seconds`: shortens by trimming the latest pieces,
    /// lengthens by extending the last one. `sessionPieces` are all pieces of
    /// that work session; they're tied together so it stays one session.
    func setTotal(_ seconds: TimeInterval, of pieces: [Session], in sessionPieces: [Session]) {
        guard !pieces.isEmpty else { return }
        let workID = sessionPieces.map(\.id).min()!
        exec("BEGIN")
        for p in sessionPieces {
            run("UPDATE sessions SET work_id = ? WHERE id = ?", [workID, p.id])
        }
        let ordered = pieces.sorted { $0.start < $1.start }
        let current = ordered.reduce(0) { $0 + $1.duration }
        if seconds >= current {
            let last = ordered.last!
            run("UPDATE sessions SET end = ?, edited = 1 WHERE id = ?",
                [last.end.addingTimeInterval(seconds - current).timeIntervalSince1970, last.id])
        } else {
            var toRemove = current - seconds
            for p in ordered.reversed() where toRemove > 0 {
                if p.duration <= toRemove {
                    run("DELETE FROM sessions WHERE id = ?", [p.id])
                    toRemove -= p.duration
                } else {
                    run("UPDATE sessions SET end = ?, edited = 1 WHERE id = ?",
                        [p.end.addingTimeInterval(-toRemove).timeIntervalSince1970, p.id])
                    toRemove = 0
                }
            }
            // Mark what's left as edited too.
            for p in ordered { run("UPDATE sessions SET edited = 1 WHERE id = ?", [p.id]) }
        }
        exec("COMMIT")
        changed()
    }

    /// Moves pieces to another event/project.
    func reassign(ids: [Int64], to context: FCPContext) {
        exec("BEGIN")
        for id in ids {
            run("UPDATE sessions SET library = ?, event = ?, project = ?, edited = 1 WHERE id = ?",
                [context.library, context.event, context.project, id])
        }
        exec("COMMIT")
        changed()
    }

    func deleteSessions(ids: [Int64]) {
        for id in ids { run("DELETE FROM sessions WHERE id = ?", [id]) }
        changed()
    }

    /// Sessions that overlap [from, to), oldest first.
    func sessions(from: Date, to: Date) -> [Session] {
        var out: [Session] = []
        run("SELECT id, start, end, library, event, project, manual, work_id, edited, task FROM sessions WHERE start < ? AND end > ? ORDER BY start",
            [to.timeIntervalSince1970, from.timeIntervalSince1970]) { s in
            out.append(Session(
                id: sqlite3_column_int64(s, 0),
                start: Date(timeIntervalSince1970: sqlite3_column_double(s, 1)),
                end: Date(timeIntervalSince1970: sqlite3_column_double(s, 2)),
                context: FCPContext(library: self.text(s, 3) ?? "", event: self.text(s, 4) ?? "", project: self.text(s, 5)),
                manual: sqlite3_column_int(s, 6) != 0,
                workID: sqlite3_column_type(s, 7) == SQLITE_NULL ? nil : sqlite3_column_int64(s, 7),
                edited: sqlite3_column_int(s, 8) != 0,
                task: self.text(s, 9)))
        }
        return out
    }

    /// Total tracked time for one project (or event work), in [from, to) if given.
    func totalSeconds(for context: FCPContext, from: Date? = nil, to: Date? = nil) -> TimeInterval {
        var sql = "SELECT start, end FROM sessions WHERE library = ? AND event = ? AND project IS ?"
        var args: [Any?] = [context.library, context.event, context.project]
        if let from, let to {
            sql += " AND start < ? AND end > ?"
            args += [to.timeIntervalSince1970, from.timeIntervalSince1970]
        }
        var total = 0.0
        run(sql, args) { s in
            var start = sqlite3_column_double(s, 0), end = sqlite3_column_double(s, 1)
            if let from, let to {
                start = max(start, from.timeIntervalSince1970)
                end = min(end, to.timeIntervalSince1970)
            }
            total += max(0, end - start)
        }
        return total
    }

    // MARK: - Clients

    /// Every library/event pair that has tracked time or a client assigned.
    func knownEvents() -> [EventKey] {
        var out: [EventKey] = []
        run("SELECT library, event FROM sessions UNION SELECT library, event FROM event_clients ORDER BY 2, 1") { s in
            out.append(EventKey(library: self.text(s, 0) ?? "", event: self.text(s, 1) ?? ""))
        }
        return out
    }

    func clientMap() -> [EventKey: String] {
        var out: [EventKey: String] = [:]
        run("SELECT library, event, client FROM event_clients") { s in
            out[EventKey(library: self.text(s, 0) ?? "", event: self.text(s, 1) ?? "")] = self.text(s, 2) ?? ""
        }
        return out
    }

    /// The client an event bills to. Unassigned events bill to a client named after the event.
    func clientName(for key: EventKey, map: [EventKey: String]? = nil) -> String {
        let m = map ?? clientMap()
        if let c = m[key], !c.isEmpty { return c }
        return key.event
    }

    func setClient(_ name: String, for key: EventKey) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            run("DELETE FROM event_clients WHERE library = ? AND event = ?", [key.library, key.event])
        } else {
            run("INSERT INTO event_clients(library, event, client) VALUES(?,?,?) ON CONFLICT(library, event) DO UPDATE SET client = excluded.client",
                [key.library, key.event, trimmed])
        }
        changed()
    }

    func rates() -> [String: Double] {
        var out: [String: Double] = [:]
        run("SELECT name, rate FROM clients") { s in
            out[self.text(s, 0) ?? ""] = sqlite3_column_double(s, 1)
        }
        return out
    }

    func setRate(_ rate: Double, for client: String) {
        run("INSERT INTO clients(name, rate) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET rate = excluded.rate", [client, rate])
        changed()
    }

    /// Every client name in use, sorted.
    func allClientNames() -> [String] {
        let map = clientMap()
        var names = Set(knownEvents().map { clientName(for: $0, map: map) })
        names.formUnion(rates().keys)
        return names.filter { !$0.isEmpty }.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }
}

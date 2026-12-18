import Foundation
import SQLite3
import OrbitKit

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum StoreError: Error, LocalizedError {
    case openFailed(String)
    case prepareFailed(String)
    case stepFailed(String)
    case encodingFailed
    public var errorDescription: String? {
        switch self {
        case .openFailed(let m): return "SQLite open failed: \(m)"
        case .prepareFailed(let m): return "SQLite prepare failed: \(m)"
        case .stepFailed(let m): return "SQLite step failed: \(m)"
        case .encodingFailed: return "JSON encoding failed"
        }
    }
}

public actor LocalStore {
    private var db: OpaquePointer?
    public let databaseURL: URL
    public let supportDirectory: URL
    public let auditFileURL: URL

    public init(directory: URL? = nil) throws {
        let support = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OrbitClean", isDirectory: true)
        self.supportDirectory = support
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        self.databaseURL = support.appendingPathComponent("orbitclean.sqlite3")
        self.auditFileURL = support.appendingPathComponent("audit.jsonl")
        var handle: OpaquePointer?
        if sqlite3_open_v2(databaseURL.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            let msg = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            sqlite3_close(handle)
            throw StoreError.openFailed(msg)
        }
        self.db = handle
        try Self.migrate(db: handle)
    }

    deinit {
        if let db { sqlite3_close(db) }
    }

    private static func migrate(db: OpaquePointer?) throws {
        let sql = """
        PRAGMA journal_mode=WAL;
        PRAGMA foreign_keys=ON;
        CREATE TABLE IF NOT EXISTS uninstall_history (
          id TEXT PRIMARY KEY, kind TEXT NOT NULL,
          target_name TEXT NOT NULL, bundle_id TEXT, freed_bytes INTEGER NOT NULL,
          item_count INTEGER NOT NULL, residue_count INTEGER DEFAULT 0,
          runtime_item_count INTEGER DEFAULT 0, runtime_residue_count INTEGER DEFAULT 0,
          pending_reboot_count INTEGER DEFAULT 0,
          created_at REAL NOT NULL, status TEXT NOT NULL,
          detail_json TEXT, rollback_reason TEXT, rollback_restored INTEGER DEFAULT 0,
          blocked_count INTEGER DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS staging_entry (
          id TEXT PRIMARY KEY, txn_id TEXT NOT NULL, history_id TEXT NOT NULL,
          original_path TEXT NOT NULL, staging_path TEXT NOT NULL, volume_id TEXT NOT NULL,
          size INTEGER NOT NULL, file_identity TEXT NOT NULL,
          state TEXT NOT NULL, created_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS runtime_action_log (
          id TEXT PRIMARY KEY, history_id TEXT NOT NULL,
          deep_kind TEXT NOT NULL, action TEXT NOT NULL,
          target TEXT NOT NULL, requires_auth INTEGER NOT NULL,
          result TEXT NOT NULL, detail TEXT, executed_at REAL NOT NULL
        );
        CREATE TABLE IF NOT EXISTS removal_journal (
          txn_id TEXT NOT NULL, seq INTEGER NOT NULL,
          history_id TEXT NOT NULL, action TEXT NOT NULL, target TEXT NOT NULL,
          identity TEXT, undo TEXT, state TEXT NOT NULL,
          started_at REAL NOT NULL, finished_at REAL,
          PRIMARY KEY (txn_id, seq)
        );
        CREATE TABLE IF NOT EXISTS scan_cache (
          root TEXT PRIMARY KEY, scanned_at REAL NOT NULL, fingerprint TEXT NOT NULL, payload BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS whitelist (path TEXT PRIMARY KEY, added_at REAL NOT NULL);
        CREATE TABLE IF NOT EXISTS audit_log (id INTEGER PRIMARY KEY AUTOINCREMENT, at REAL NOT NULL, action TEXT, path TEXT, outcome TEXT);
        CREATE INDEX IF NOT EXISTS idx_history_created ON uninstall_history(created_at DESC);
        CREATE INDEX IF NOT EXISTS idx_staging_txn ON staging_entry(txn_id);
        CREATE INDEX IF NOT EXISTS idx_journal_txn ON removal_journal(txn_id, seq);
        """
        var errMsg: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(db, sql, nil, nil, &errMsg) != SQLITE_OK {
            let m = errMsg.map { String(cString: $0) } ?? "migration failed"
            sqlite3_free(errMsg)
            throw StoreError.openFailed(m)
        }
    }

    // MARK: Low-level helpers

    private func run(_ sql: String, _ binds: [Any?] = []) throws {
        guard let db else { throw StoreError.openFailed("closed") }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw StoreError.prepareFailed(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        try bind(stmt, binds)
        if sqlite3_step(stmt) != SQLITE_DONE {
            throw StoreError.stepFailed(String(cString: sqlite3_errmsg(db)))
        }
    }

    private func bind(_ stmt: OpaquePointer?, _ binds: [Any?]) throws {
        for (i, value) in binds.enumerated() {
            let idx = Int32(i + 1)
            switch value {
            case nil: sqlite3_bind_null(stmt, idx)
            case let s as String: sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case let d as Double: sqlite3_bind_double(stmt, idx, d)
            case let f as Float: sqlite3_bind_double(stmt, idx, Double(f))
            case let i as Int: sqlite3_bind_int64(stmt, idx, Int64(i))
            case let i as Int64: sqlite3_bind_int64(stmt, idx, i)
            case let b as Bool: sqlite3_bind_int64(stmt, idx, b ? 1 : 0)
            case let d as Date: sqlite3_bind_double(stmt, idx, d.timeIntervalSince1970)
            case let data as Data: sqlite3_bind_blob(stmt, idx, (data as NSData).bytes, Int32(data.count), SQLITE_TRANSIENT)
            default: sqlite3_bind_text(stmt, idx, String(describing: value!), -1, SQLITE_TRANSIENT)
            }
        }
    }

    private func text(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: c)
    }
    private func optText(_ stmt: OpaquePointer?, _ idx: Int32) -> String? {
        guard sqlite3_column_type(stmt, idx) != SQLITE_NULL, let c = sqlite3_column_text(stmt, idx) else { return nil }
        return String(cString: c)
    }

    // MARK: History

    public func insertHistory(_ r: HistoryRecord) throws {
        try run("""
        INSERT OR REPLACE INTO uninstall_history
        (id, kind, target_name, bundle_id, freed_bytes, item_count, residue_count, runtime_item_count,
         runtime_residue_count, pending_reboot_count, created_at, status, detail_json, rollback_reason,
         rollback_restored, blocked_count) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
        """, [r.id, r.kind.rawValue, r.targetName, r.bundleID, r.freedBytes, r.itemCount, r.residueCount,
              r.runtimeItemCount, r.runtimeResidueCount, r.pendingRebootCount, r.createdAt, r.status.rawValue,
              r.detailJSON, r.rollbackReason, r.rollbackRestored, r.blockedCount])
    }

    public func updateHistory(id: String, status: HistoryStatus, residueCount: Int? = nil,
                              runtimeResidueCount: Int? = nil, pendingRebootCount: Int? = nil,
                              rollbackReason: String? = nil, rollbackRestored: Int? = nil,
                              freedBytes: Int64? = nil, itemCount: Int? = nil, detailJSON: String? = nil) throws {
        try run("""
        UPDATE uninstall_history SET status = ?,
          residue_count = COALESCE(?, residue_count),
          runtime_residue_count = COALESCE(?, runtime_residue_count),
          pending_reboot_count = COALESCE(?, pending_reboot_count),
          rollback_reason = COALESCE(?, rollback_reason),
          rollback_restored = COALESCE(?, rollback_restored),
          freed_bytes = COALESCE(?, freed_bytes),
          item_count = COALESCE(?, item_count),
          detail_json = COALESCE(?, detail_json)
        WHERE id = ?
        """, [status.rawValue, residueCount, runtimeResidueCount, pendingRebootCount, rollbackReason,
              rollbackRestored, freedBytes, itemCount, detailJSON, id])
    }

    /// Keeps the most recent 500 entries or 180 days, whichever is smaller; unfinished transactions are kept.
    public func pruneHistory(now: Date = Date()) {
        let cutoff = now.timeIntervalSince1970 - 180 * 86400
        try? run("DELETE FROM uninstall_history WHERE status != 'inProgress' AND created_at < ?", [cutoff])
        try? run("""
            DELETE FROM uninstall_history WHERE status != 'inProgress' AND id NOT IN (
                SELECT id FROM uninstall_history ORDER BY created_at DESC LIMIT 500
            )
            """)
    }

    public func hasInProgressHistory() -> Bool {
        guard let db else { return false }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM uninstall_history WHERE status = 'inProgress'", -1, &stmt, nil) == SQLITE_OK else { return false }
        defer { sqlite3_finalize(stmt) }
        if sqlite3_step(stmt) == SQLITE_ROW { return sqlite3_column_int64(stmt, 0) > 0 }
        return false
    }

    public func fetchHistory(limit: Int = 500) throws -> [HistoryRecord] {
        pruneHistory()
        guard let db else { return [] }
        var stmt: OpaquePointer?
        let sql = """
        SELECT id, kind, target_name, bundle_id, freed_bytes, item_count, residue_count, runtime_item_count,
               runtime_residue_count, pending_reboot_count, created_at, status, detail_json, rollback_reason,
               rollback_restored, blocked_count
        FROM uninstall_history ORDER BY created_at DESC LIMIT ?
        """
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(limit))
        var out: [HistoryRecord] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(HistoryRecord(
                id: text(stmt, 0), kind: ScanKind(rawValue: text(stmt, 1)) ?? .uninstall,
                targetName: text(stmt, 2), bundleID: optText(stmt, 3),
                freedBytes: sqlite3_column_int64(stmt, 4), itemCount: Int(sqlite3_column_int64(stmt, 5)),
                residueCount: Int(sqlite3_column_int64(stmt, 6)),
                runtimeItemCount: Int(sqlite3_column_int64(stmt, 7)),
                runtimeResidueCount: Int(sqlite3_column_int64(stmt, 8)),
                pendingRebootCount: Int(sqlite3_column_int64(stmt, 9)),
                createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 10)),
                status: HistoryStatus(rawValue: text(stmt, 11)) ?? .committed,
                detailJSON: optText(stmt, 12), rollbackReason: optText(stmt, 13),
                rollbackRestored: Int(sqlite3_column_int64(stmt, 14)),
                blockedCount: Int(sqlite3_column_int64(stmt, 15))
            ))
        }
        return out
    }

    public func trimHistory(keep: Int = 500) throws {
        try run("DELETE FROM uninstall_history WHERE id NOT IN (SELECT id FROM uninstall_history ORDER BY created_at DESC LIMIT ?)", [keep])
    }

    public func clearHistory() throws {
        // Unfinished (in-progress) transactions are never cleared (FR-HIST-04).
        try run("DELETE FROM uninstall_history WHERE status != 'inProgress'")
    }

    // MARK: Staging tickets

    public func insertTicket(_ t: StagingTicket) throws {
        try run("""
        INSERT OR REPLACE INTO staging_entry
        (id, txn_id, history_id, original_path, staging_path, volume_id, size, file_identity, state, created_at)
        VALUES (?,?,?,?,?,?,?,?,?,?)
        """, [t.id, t.txnID, t.historyID, t.originalPath, t.stagingPath, t.volumeID, t.size, t.fileIdentity, t.state, t.createdAt])
    }

    public func updateTicketState(txnID: String, state: String) throws {
        try run("UPDATE staging_entry SET state = ? WHERE txn_id = ?", [state, txnID])
    }

    /// Per-ticket state update: only the tickets whose staged copy was really restored/removed
    /// get the terminal state, so an item that still waits for administrator confirmation can be
    /// retried on the next launch instead of being silently marked done.
    public func updateTicketState(ticketID: String, state: String) throws {
        try run("UPDATE staging_entry SET state = ? WHERE id = ?", [state, ticketID])
    }

    /// Adds bytes freed by a delayed cleanup retry and finalizes the history row when complete.
    public func finalizeCleanupRetry(historyID: String, addedBytes: Int64, completed: Bool) throws {
        try run("""
        UPDATE uninstall_history SET freed_bytes = freed_bytes + ?,
          status = CASE WHEN ? = 1 AND status = 'partial' THEN 'committed' ELSE status END
        WHERE id = ?
        """, [addedBytes, completed ? 1 : 0, historyID])
    }

    public func tickets(txnID: String) throws -> [StagingTicket] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, txn_id, history_id, original_path, staging_path, volume_id, size, file_identity, state, created_at FROM staging_entry WHERE txn_id = ?", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, txnID, -1, SQLITE_TRANSIENT)
        var out: [StagingTicket] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(StagingTicket(id: text(stmt, 0), txnID: text(stmt, 1), historyID: text(stmt, 2),
                                     originalPath: text(stmt, 3), stagingPath: text(stmt, 4), volumeID: text(stmt, 5),
                                     size: sqlite3_column_int64(stmt, 6), fileIdentity: text(stmt, 7),
                                     state: text(stmt, 8), createdAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 9))))
        }
        return out
    }

    public func stagedTransactions() throws -> [String] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT txn_id FROM staging_entry WHERE state IN ('staged', 'stagedRoot')", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var ids: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { ids.append(text(stmt, 0)) }
        return ids
    }

    // MARK: Journal

    public func appendJournal(_ e: JournalEntry) throws {
        try run("""
        INSERT OR REPLACE INTO removal_journal
        (txn_id, seq, history_id, action, target, identity, undo, state, started_at, finished_at)
        VALUES (?,?,?,?,?,?,?,?,?,?)
        """, [e.txnID, e.seq, e.historyID, e.action.rawValue, e.target, e.identity, e.undo, e.state.rawValue, e.startedAt, nil])
    }

    public func journal(txnID: String) throws -> [JournalEntry] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT txn_id, seq, history_id, action, target, identity, undo, state, started_at FROM removal_journal WHERE txn_id = ? ORDER BY seq", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, txnID, -1, SQLITE_TRANSIENT)
        var out: [JournalEntry] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(JournalEntry(txnID: text(stmt, 0), seq: Int(sqlite3_column_int64(stmt, 1)), historyID: text(stmt, 2),
                                    action: JournalAction(rawValue: text(stmt, 3)) ?? .begin, target: text(stmt, 4),
                                    identity: optText(stmt, 5), undo: optText(stmt, 6),
                                    state: JournalState(rawValue: text(stmt, 7)) ?? .intended,
                                    startedAt: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))))
        }
        return out
    }

    public func nextJournalSeq(txnID: String) throws -> Int {
        guard let db else { return 0 }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT COALESCE(MAX(seq), -1) + 1 FROM removal_journal WHERE txn_id = ?", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_text(stmt, 1, txnID, -1, SQLITE_TRANSIENT)
        if sqlite3_step(stmt) == SQLITE_ROW { return Int(sqlite3_column_int64(stmt, 0)) }
        return 0
    }

    /// Returns transactions that never reached commitStarted (crash before commit) with their tickets.
    public func pendingRollbackTransactions() throws -> [(txnID: String, tickets: [StagingTicket])] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT DISTINCT txn_id FROM staging_entry WHERE state IN ('staged', 'stagedRoot')", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var ids: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW { ids.append(text(stmt, 0)) }
        var out: [(String, [StagingTicket])] = []
        for id in ids {
            let entries = try journal(txnID: id)
            let commitStarted = entries.contains { $0.action == .commitStarted || $0.action == .commit }
            if commitStarted { continue }
            out.append((id, try tickets(txnID: id).filter { $0.state == "staged" || $0.state == "stagedRoot" }))
        }
        return out
    }

    // MARK: Audit

    public func audit(_ action: AuditAction, path: String, outcome: String) {
        let now = Date()
        try? run("INSERT INTO audit_log (at, action, path, outcome) VALUES (?,?,?,?)", [now, action.rawValue, path, outcome])
        let entry: [String: Any] = [
            "at": ISO8601DateFormatter().string(from: now),
            "action": action.rawValue,
            "path": path,
            "outcome": outcome
        ]
        if let data = try? JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys]),
           let line = String(data: data, encoding: .utf8) {
            if !FileManager.default.fileExists(atPath: auditFileURL.path) {
                FileManager.default.createFile(atPath: auditFileURL.path, contents: nil)
            }
            if let handle = try? FileHandle(forWritingTo: auditFileURL) {
                defer { try? handle.close() }
                try? handle.seekToEnd()
                try? handle.write(contentsOf: (line + "\n").data(using: .utf8)!)
            }
        }
        trimAudit()
    }

    private func trimAudit() {
        // Keep 30 days of local audit entries.
        let cutoff = Date().addingTimeInterval(-30 * 86400).timeIntervalSince1970
        try? run("DELETE FROM audit_log WHERE at < ?", [cutoff])
        if let content = try? String(contentsOf: auditFileURL, encoding: .utf8) {
            let lines = content.split(separator: "\n")
            if lines.count > 8000 {
                let kept = lines.suffix(8000).joined(separator: "\n") + "\n"
                try? kept.write(to: auditFileURL, atomically: true, encoding: .utf8)
            }
        }
    }

    public func auditEntries(limit: Int = 2000) -> [(Date, String, String, String)] {
        guard let db else { return [] }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT at, action, path, outcome FROM audit_log ORDER BY id DESC LIMIT ?", -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, Int64(limit))
        var out: [(Date, String, String, String)] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((Date(timeIntervalSince1970: sqlite3_column_double(stmt, 0)), text(stmt, 1), text(stmt, 2), text(stmt, 3)))
        }
        return out
    }

    public func recordRuntimeOutcome(_ o: RuntimeActionOutcome, historyID: String, deepKind: String = "") {
        try? run("""
        INSERT INTO runtime_action_log (id, history_id, deep_kind, action, target, requires_auth, result, detail, executed_at)
        VALUES (?,?,?,?,?,?,?,?,?)
        """, [UUID().uuidString, historyID, deepKind, o.action.rawValue, o.targetPath, false, o.result.rawValue, o.detail, Date()])
    }
}

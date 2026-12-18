import Foundation
import Darwin
import OrbitKit

public enum StagingError: Error, LocalizedError {
    case cannotCreateStaging
    case crossVolume
    case readOnlyVolume
    case permissionDenied(String)
    /// The item belongs to another user / system or is an app bundle protected by App Management.
    /// Full Disk Access does not help here: these need administrator or App Management permission.
    case adminRequired(String)
    case renameFailed(String)
    case notFound

    public var errorDescription: String? {
        switch self {
        case .cannotCreateStaging: return "stagingUnavailable"
        case .crossVolume: return "stagingUnavailable"
        case .readOnlyVolume: return "readOnlyVolume"
        case .permissionDenied(let m): return "permissionDenied: \(m)"
        case .adminRequired(let m): return "adminRequired: \(m)"
        case .renameFailed(let m): return m
        case .notFound: return "notFound"
        }
    }

    /// Maps a failed `rename(2)` errno to a typed staging outcome.
    /// Permission / read-only failures mean "this item cannot be touched in the current
    /// environment" and must be skipped, not counted as consecutive transaction failures
    /// (three skipped containers used to trip the circuit breaker and roll back everything).
    public static func fromRenameErrno(_ code: Int32, _ message: String) -> StagingError {
        switch code {
        case EXDEV: return .crossVolume
        case EROFS: return .readOnlyVolume
        case EPERM, EACCES: return .permissionDenied(message)
        case ENOENT: return .notFound
        default: return .renameFailed(message)
        }
    }
}

/// Single-transaction mutual exclusion using an advisory flock on `txn.lock`.
public final class TransactionLock: @unchecked Sendable {
    private var fd: Int32 = -1
    public let url: URL

    public init(directory: URL) throws {
        self.url = directory.appendingPathComponent("txn.lock")
        fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { throw StagingError.cannotCreateStaging }
    }

    /// Non-blocking exclusive lock. Returns false when another transaction holds it.
    public func tryLock() -> Bool {
        guard fd >= 0 else { return false }
        return flock(fd, LOCK_EX | LOCK_NB) == 0
    }

    public func unlock() {
        guard fd >= 0 else { return }
        flock(fd, LOCK_UN)
    }

    deinit {
        if fd >= 0 { close(fd) }
    }
}

public struct StagingConfig: Sendable {
    public let supportDirectory: URL
    public let homeDirectory: URL
    public init(supportDirectory: URL? = nil, homeDirectory: URL = URL(fileURLWithPath: NSHomeDirectory())) {
        self.supportDirectory = supportDirectory ?? homeDirectory.appendingPathComponent("Library/Application Support/OrbitClean", isDirectory: true)
        self.homeDirectory = homeDirectory
    }
}

public actor StagingKeeper {
    public let config: StagingConfig
    public let policy: SafetyPolicy

    public init(config: StagingConfig = StagingConfig(), policy: SafetyPolicy) {
        self.config = config
        self.policy = policy
    }

    private func stagingRoot(for target: URL) throws -> URL {
        let targetDev: dev_t? = FileUtil.deviceID(target)
        let homeDev: dev_t? = FileUtil.deviceID(config.homeDirectory)
        if let t = targetDev, let h = homeDev, t == h {
            let dir = config.supportDirectory.appendingPathComponent("Staging", isDirectory: true)
            try ensureDirectory(dir, hidden: false)
            return dir
        }
        // External volume: per-volume hidden staging root, same volume as target.
        guard let vals = try? target.resourceValues(forKeys: [.volumeURLKey]),
              let volumeURL = vals.volume,
              FileUtil.isWritableDirectory(volumeURL) else {
            throw StagingError.cannotCreateStaging
        }
        let dir = volumeURL.appendingPathComponent(".OrbitCleanStaging", isDirectory: true)
        try ensureDirectory(dir, hidden: true)
        return dir
    }

    private func ensureDirectory(_ dir: URL, hidden: Bool) throws {
        if !FileManager.default.fileExists(atPath: dir.path) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                throw StagingError.cannotCreateStaging
            }
            chmod(dir.path, 0o700)
            if hidden {
                var u = dir
                var vals = URLResourceValues()
                vals.isHidden = true
                try? u.setResourceValues(vals)
            }
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
              FileUtil.isWritableDirectory(dir) else { throw StagingError.cannotCreateStaging }
    }

    private func txnDir(_ txnID: String, for target: URL) throws -> URL {
        let root = try stagingRoot(for: target)
        let dir = root.appendingPathComponent(txnID, isDirectory: true)
        try ensureDirectory(dir, hidden: false)
        chmod(dir.path, 0o700)
        return dir
    }

    /// Stage one item: same-volume atomic rename into a 0700 transaction directory.
    public func stage(url: URL, txnID: String, historyID: String, store: LocalStore) async throws -> StagingTicket {
        let std = url.standardizedFileURL
        guard FileUtil.exists(std) else { throw StagingError.notFound }
        let targetDev = FileUtil.deviceID(std)
        let txnDir = try txnDir(txnID, for: std)
        guard let tDev = targetDev, FileUtil.deviceID(txnDir) == tDev else { throw StagingError.crossVolume }
        let name = std.lastPathComponent
        let stagedName = "\(UUID().uuidString.prefix(8))-\(name)"
        let stagedURL = txnDir.appendingPathComponent(stagedName)
        let identity = FileUtil.fileIdentity(std) ?? "unknown"
        let size = FileUtil.allocatedSize(std)
        let vol = FileUtil.volumeUUID(std)

        // POSIX rename is atomic only within the same volume.
        if rename(std.path, stagedURL.path) != 0 {
            let code = errno
            let message = String(cString: strerror(code))
            throw StagingError.fromRenameErrno(code, message)
        }
        let ticket = StagingTicket(txnID: txnID, historyID: historyID, originalPath: std.path,
                                   stagingPath: stagedURL.path, volumeID: vol, size: size, fileIdentity: identity)
        try? await store.insertTicket(ticket)
        return ticket
    }

    /// Stage an item that the current user cannot move (root-owned `.app` bundle) by asking for
    /// administrator authorization. `move` performs the privileged rename; ownership of the staged
    /// copy is handed to the current user so commit/rollback can finish without further prompts.
    public func stageWithAdminMove(url: URL, txnID: String, historyID: String, store: LocalStore,
                                   move: @escaping @Sendable (URL, URL) async -> Bool) async throws -> StagingTicket {
        let std = url.standardizedFileURL
        guard FileUtil.exists(std) else { throw StagingError.notFound }
        let targetDev = FileUtil.deviceID(std)
        let txnDir = try txnDir(txnID, for: std)
        guard let tDev = targetDev, FileUtil.deviceID(txnDir) == tDev else { throw StagingError.crossVolume }
        let name = std.lastPathComponent
        let stagedName = "\(UUID().uuidString.prefix(8))-\(name)"
        let stagedURL = txnDir.appendingPathComponent(stagedName)
        let identity = FileUtil.fileIdentity(std) ?? "unknown"
        let size = FileUtil.allocatedSize(std)
        let vol = FileUtil.volumeUUID(std)

        let moved = await move(std, stagedURL)
        guard moved, FileManager.default.fileExists(atPath: stagedURL.path) else {
            throw StagingError.adminRequired("administrator authorization cancelled")
        }
        let ticket = StagingTicket(txnID: txnID, historyID: historyID, originalPath: std.path,
                                   stagingPath: stagedURL.path, volumeID: vol, size: size, fileIdentity: identity)
        try? await store.insertTicket(ticket)
        return ticket
    }

    /// Stage a root-owned system component (launch daemon plist, audio driver, privileged helper)
    /// through administrator authorization. Ownership is preserved so rollback restores it as root
    /// and commit removes the staged copy with administrator rights; the ticket state records this.
    public func stageWithRootMove(url: URL, txnID: String, historyID: String, store: LocalStore,
                                  move: @escaping @Sendable (URL, URL) async -> Bool) async throws -> StagingTicket {
        let std = url.standardizedFileURL
        guard FileUtil.exists(std) else { throw StagingError.notFound }
        let targetDev = FileUtil.deviceID(std)
        let txnDir = try txnDir(txnID, for: std)
        guard let tDev = targetDev, FileUtil.deviceID(txnDir) == tDev else { throw StagingError.crossVolume }
        let name = std.lastPathComponent
        let stagedName = "\(UUID().uuidString.prefix(8))-\(name)"
        let stagedURL = txnDir.appendingPathComponent(stagedName)
        let identity = FileUtil.fileIdentity(std) ?? "unknown"
        let size = FileUtil.allocatedSize(std)
        let vol = FileUtil.volumeUUID(std)

        let moved = await move(std, stagedURL)
        guard moved, FileManager.default.fileExists(atPath: stagedURL.path) else {
            throw StagingError.adminRequired("administrator authorization cancelled")
        }
        let ticket = StagingTicket(txnID: txnID, historyID: historyID, originalPath: std.path,
                                   stagingPath: stagedURL.path, volumeID: vol, size: size,
                                   fileIdentity: identity, state: "stagedRoot")
        try? await store.insertTicket(ticket)
        return ticket
    }

    /// Restore every staged ticket of a transaction back to its original path.
    /// `restoreRoot` moves root-owned staged tickets back with administrator privileges.
    public func rollback(txnID: String, store: LocalStore,
                         restoreRoot: (@Sendable (URL, URL) async -> Bool)? = nil) async -> RollbackReport {
        var report = RollbackReport()
        guard let tickets = try? await store.tickets(txnID: txnID) else { return report }
        for t in tickets where t.state == "staged" || t.state == "stagedRoot" {
            let staged = URL(fileURLWithPath: t.stagingPath)
            let original = URL(fileURLWithPath: t.originalPath)
            guard FileManager.default.fileExists(atPath: staged.path) else {
                report.missing.append(t.originalPath)
                try? await store.updateTicketState(ticketID: t.id, state: "missing")
                continue
            }
            var dest = original
            if FileManager.default.fileExists(atPath: original.path) {
                // Never overwrite: keep both with a "(restored)" suffix.
                let dir = original.deletingLastPathComponent()
                let base = original.deletingPathExtension().lastPathComponent
                let ext = original.pathExtension
                var candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base) (restored)" : "\(base) (restored).\(ext)")
                var i = 2
                while FileManager.default.fileExists(atPath: candidate.path) {
                    candidate = dir.appendingPathComponent(ext.isEmpty ? "\(base) (restored \(i))" : "\(base) (restored \(i)).\(ext)")
                    i += 1
                }
                dest = candidate
                report.conflicts.append(original.path)
            }
            // Ensure parent exists.
            do {
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            } catch {
                report.failedCount += 1
                report.restoreFailures.append("\(t.originalPath): \(error.localizedDescription)")
                continue
            }
            var restored = false
            if t.state == "stagedRoot" {
                if let restoreRoot {
                    restored = await restoreRoot(staged, dest)
                }
            } else {
                restored = rename(staged.path, dest.path) == 0
                // A root-owned bundle can sometimes be renamed as a user (group-writable parent)
                // yet not be restorable without privileges; fall back to the administrator move.
                if !restored, let restoreRoot {
                    restored = await restoreRoot(staged, dest)
                }
            }
            if restored {
                report.restoredCount += 1
                try? await store.updateTicketState(ticketID: t.id, state: "restored")
                try? await store.appendJournal(JournalEntry(txnID: txnID, seq: (try? await store.nextJournalSeq(txnID: txnID)) ?? 0,
                                                            historyID: t.historyID, action: .rollback, target: t.originalPath,
                                                            identity: t.fileIdentity, undo: nil, state: .applied, startedAt: Date()))
            } else {
                report.failedCount += 1
                report.restoreFailures.append("\(t.originalPath): \(t.state == "stagedRoot" ? "administrator restore failed" : String(cString: strerror(errno)))")
            }
        }
        cleanupEmptyStaging(txnID: txnID, tickets: tickets)
        return report
    }

    /// Permanently delete staged content after `commitStarted` has been persisted.
    /// `removeRoot` deletes root-owned staged tickets with administrator privileges.
    public func commit(txnID: String, store: LocalStore,
                       removeRoot: (@Sendable (URL) async -> Bool)? = nil) async -> (deleted: Int, failed: [String], bytes: Int64) {
        guard let tickets = try? await store.tickets(txnID: txnID) else { return (0, ["tickets unavailable"], 0) }
        var deleted = 0
        var failed: [String] = []
        var bytes: Int64 = 0
        for t in tickets where t.state == "staged" || t.state == "stagedRoot" {
            let staged = URL(fileURLWithPath: t.stagingPath)
            guard FileManager.default.fileExists(atPath: staged.path) else {
                failed.append(t.originalPath)
                try? await store.updateTicketState(ticketID: t.id, state: "missing")
                continue
            }
            var removed = false
            if t.state == "stagedRoot" {
                if let removeRoot {
                    removed = await removeRoot(staged)
                }
            } else {
                do {
                    // Permanent removal: FileManager.removeItem never uses the Trash.
                    try FileManager.default.removeItem(at: staged)
                    removed = true
                } catch {
                    // The item itself can be root-owned even when the user was allowed to rename it
                    // into staging (e.g. a root-owned app bundle inside a group-writable
                    // /Applications). Once the user authorized administrator access, complete the
                    // delete with that privilege instead of leaving it behind in the staging area.
                    if let removeRoot {
                        removed = await removeRoot(staged)
                    }
                }
            }
            if removed {
                deleted += 1
                bytes += t.size
                try? await store.updateTicketState(ticketID: t.id, state: "committed")
                try? await store.appendJournal(JournalEntry(txnID: txnID, seq: (try? await store.nextJournalSeq(txnID: txnID)) ?? 0,
                                                            historyID: t.historyID, action: .commit, target: t.originalPath,
                                                            identity: t.fileIdentity, undo: nil, state: .committed, startedAt: Date()))
            } else {
                failed.append(t.originalPath)
            }
        }
        // Tickets whose removal failed stay in their staged state so `finishCommittedCleanup`
        // can retry them (with administrator authorization) on the next launch.
        cleanupEmptyStaging(txnID: txnID, tickets: tickets)
        return (deleted, failed, bytes)
    }

    private func cleanupEmptyStaging(txnID: String, tickets: [StagingTicket]) {
        var dirs = Set<String>()
        for t in tickets {
            dirs.insert(URL(fileURLWithPath: t.stagingPath).deletingLastPathComponent().path)
        }
        for d in dirs {
            if let contents = try? FileManager.default.contentsOfDirectory(atPath: d), contents.isEmpty {
                try? FileManager.default.removeItem(atPath: d)
            }
        }
    }

    /// Removes leftover empty staging directories for a transaction after commit/rollback.
    public func purgeEmptyTransactionDirs(txnID: String) {
        let userRoot = config.supportDirectory.appendingPathComponent("Staging/\(txnID)")
        try? FileManager.default.removeItem(at: userRoot)
    }
}

// MARK: - Health sentinel

public struct HealthSnapshot: Sendable {
    public var aliveCritical: [String]
    public var homeWritable: Bool
    public var timestamp: Date
}

public struct HealthSentinel: Sendable {
    public let criticalProcesses: [String]
    public let probe: @Sendable () -> HealthSnapshot

    public init(criticalProcesses: [String] = ["WindowServer", "loginwindow", "Finder", "Dock"],
                probe: @escaping @Sendable () -> HealthSnapshot = HealthSentinel.systemProbe) {
        self.criticalProcesses = criticalProcesses
        self.probe = probe
    }

    public func baseline() -> HealthSnapshot {
        var s = probe()
        s.aliveCritical = criticalProcesses.filter { Self.isProcessAlive($0) }
        return s
    }

    /// Returns a human-readable anomaly description when a red-line signal fails.
    public func check(against baseline: HealthSnapshot) -> String? {
        let snap = probe()
        let alive = Set(Self.runningProcessNames())
        for p in baseline.aliveCritical where !alive.contains(p) {
            return "Critical system process missing: \(p)"
        }
        if !snap.homeWritable { return "User volume is not writable" }
        if !baseline.homeWritable && snap.homeWritable { return nil }
        return nil
    }

    public static func systemProbe() -> HealthSnapshot {
        let home = NSHomeDirectory()
        let writable = access(home, W_OK) == 0
        return HealthSnapshot(aliveCritical: [], homeWritable: writable, timestamp: Date())
    }

    public static func isProcessAlive(_ name: String) -> Bool {
        runningProcessNames().contains(name)
    }

    public static func runningProcessNames() -> Set<String> {
        var names = Set<String>()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return names }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return names }
        var buf = [CChar](repeating: 0, count: 256)
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            let len = proc_name(pid, &buf, UInt32(buf.count))
            if len > 0 { names.insert(String(cString: buf)) }
        }
        return names
    }
}

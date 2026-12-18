import Foundation
import OrbitKit

public enum EngineError: Error, LocalizedError, Equatable {
    case licenseExpired
    case notReady
    public var errorDescription: String? {
        switch self {
        case .licenseExpired: return "trialExpired"
        case .notReady: return "notReady"
        }
    }
}

public struct AppScanResult: Sendable {
    public var apps: [AppRecord]
    public var index: ResidueIndex
    public var elapsed: TimeInterval
    public var rulesVersion: String
}

public struct DiskCategorySlice: Sendable, Identifiable, Equatable {
    public var id: String
    public var name: String
    public var bytes: Int64
}

public struct DiskOverview: Sendable, Equatable {
    public var totalBytes: Int64
    public var freeBytes: Int64
    public var usedBytes: Int64
    public var categories: [DiskCategorySlice]
}

public enum DiskInfoProvider {
    public static func overview(appsBytes: Int64) -> DiskOverview {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let total = Int64((try? home.resourceValues(forKeys: [.volumeTotalCapacityKey]).volumeTotalCapacity) ?? 0)
        var free: Int64 = 0
        if let avail = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage {
            free = Int64(avail)
        } else if let avail = try? home.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity {
            free = Int64(avail)
        }
        if total == 0 {
            let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
            free = (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? 0
            if total == 0 {
                let t = (attrs?[.systemSize] as? NSNumber)?.int64Value ?? 0
                return build(total: t, free: free, appsBytes: appsBytes, docsBytes: 0)
            }
        }
        var docs: Int64 = 0
        let deadline = Date().addingTimeInterval(1.0)
        for sub in ["Documents", "Downloads", "Desktop", "Movies", "Music", "Pictures"] {
            if Date() > deadline { break }
            docs += boundedSize(home.appendingPathComponent(sub), deadline: deadline)
        }
        return build(total: total, free: free, appsBytes: appsBytes, docsBytes: docs)
    }

    private static func build(total: Int64, free: Int64, appsBytes: Int64, docsBytes: Int64) -> DiskOverview {
        let used = max(0, total - free)
        let apps = min(appsBytes, used)
        let docs = min(docsBytes, max(0, used - apps))
        // "System" estimate: roughly half of what remains beyond apps/documents (macOS system + snapshots).
        let remaining = max(0, used - apps - docs)
        let system = Int64(Double(remaining) * 0.55)
        let other = max(0, remaining - system)
        return DiskOverview(totalBytes: total, freeBytes: free, usedBytes: used, categories: [
            DiskCategorySlice(id: "apps", name: "apps", bytes: apps),
            DiskCategorySlice(id: "docs", name: "docs", bytes: docs),
            DiskCategorySlice(id: "system", name: "system", bytes: system),
            DiskCategorySlice(id: "other", name: "other", bytes: other)
        ])
    }

    private static func boundedSize(_ url: URL, deadline: Date) -> Int64 {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return 0 }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        var total: Int64 = 0
        guard let en = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys),
                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return 0 }
        for case let u as URL in en {
            if Date() > deadline { break }
            if let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
            }
        }
        return total
    }
}

public actor OrbitEngine {
    public nonisolated let rules: RulePack
    public nonisolated let config: StagingConfig
    public let store: LocalStore
    public let license: LicenseManager
    public let inventory: AppInventory
    public let binder: RuntimeBinder
    public let executor: DeletionExecutor
    public let matcher: ResidueMatcher
    public let orphanScanner: OrphanScanner
    public let largeFileScanner: LargeFileScanner
    public let inUse: InUseInspector

    public init(config: StagingConfig = StagingConfig(),
                rules: RulePack? = nil,
                store: LocalStore? = nil,
                license: LicenseManager? = nil,
                adminMover: AdminMoving = AdminMover.shared,
                runningBundleIDs: @escaping @Sendable () -> Set<String> = { [] }) throws {
        let r = try rules ?? RulePackLoader.load()
        self.rules = r
        self.config = config
        let s = try store ?? LocalStore(directory: config.supportDirectory)
        self.store = s
        self.license = license ?? LicenseManager(directory: config.supportDirectory)
        self.inventory = AppInventory(rules: r, runningBundleIDs: runningBundleIDs)
        self.binder = RuntimeBinder()
        self.inUse = InUseInspector()
        self.executor = DeletionExecutor(config: config, rules: r, store: s, binder: self.binder, inUse: self.inUse, adminMover: adminMover)
        self.matcher = ResidueMatcher(rules: r)
        self.orphanScanner = OrphanScanner(rules: r)
        self.largeFileScanner = LargeFileScanner(rules: r)
    }

    // MARK: App scan

    public func scanApps(progress: (@Sendable (AppScanProgress) -> Void)? = nil) async -> AppScanResult {
        let start = Date()
        CoreTrace.log("inventory.scan begin")
        let apps = await inventory.scan(progress: progress)
        CoreTrace.log("inventory.scan done \(String(format: "%.2f", Date().timeIntervalSince(start)))s apps=\(apps.count)")
        let t1 = Date()
        let catalog = DeepObjectCatalog(rules: rules)
        let builder = ResidueIndexBuilder(rules: rules, catalog: catalog)
        var index = await builder.build(installedApps: apps) { pct in
            progress?(AppScanProgress(phase: "index:\(pct)", inspected: 0, found: apps.count))
        }
        CoreTrace.log("index.build done \(String(format: "%.2f", Date().timeIntervalSince(t1)))s entries=\(index.entries.count)")
        let t2 = Date()
        var updated = apps
        let n = updated.count
        if n > 0 {
            let sizes = UnsafeMutableBufferPointer<Int64>.allocate(capacity: n)
            sizes.initialize(repeating: 0)
            let src = apps
            let idx = index
            let m = matcher
            DispatchQueue.concurrentPerform(iterations: n) { i in
                sizes[i] = m.estimateResidueSize(app: src[i], index: idx, installed: src)
            }
            for i in 0..<n { updated[i].residueSize = sizes[i] }
            sizes.deallocate()
        }
        CoreTrace.log("estimateResidueSize done \(String(format: "%.2f", Date().timeIntervalSince(t2)))s")
        index.installedBundleIDs = Set(updated.compactMap { $0.bundleID })
        return AppScanResult(apps: updated, index: index, elapsed: Date().timeIntervalSince(start), rulesVersion: rules.version)
    }

    // MARK: Planning

    public nonisolated func makePolicy(whitelist: [String], extraRoots: [String] = []) -> SafetyPolicy {
        SafetyPolicy(rules: rules, whitelist: whitelist, extraRoots: extraRoots)
    }

    public func plan(for app: AppRecord, installed: [AppRecord], index: ResidueIndex,
                     policy: SafetyPolicy, deepCleanEnabled: Bool) async -> (plan: RemovalPlan, context: GuardContext) {
        let open = await inUse.snapshot(maxAge: 1.0)
        let ctx = GuardContext(installedApps: installed, policy: policy, openPaths: open,
                               planScoped: [], deepCleanEnabled: deepCleanEnabled)
        let items = matcher.match(app: app, index: index, installed: installed, guardContext: ctx)
        return (RemovalPlan(app: app, items: items), ctx)
    }

    public func scanOrphans(installed: [AppRecord], index: ResidueIndex, policy: SafetyPolicy,
                            deepCleanEnabled: Bool) async -> [OrphanItem] {
        let open = await inUse.snapshot(maxAge: 1.0)
        let ctx = GuardContext(installedApps: installed, policy: policy, openPaths: open,
                               planScoped: [], deepCleanEnabled: deepCleanEnabled)
        return orphanScanner.scan(index: index, installed: installed, guardContext: ctx)
    }

    public nonisolated func largeFileEvents(roots: [URL], threshold: Int64, whitelist: [String]) -> AsyncStream<LargeFileScanEvent> {
        largeFileScanner.scan(roots: roots, threshold: threshold, whitelist: whitelist)
    }

    // MARK: Execution (license gate lives here, in the engine layer)

    public func executeUninstall(app: AppRecord, selected: [ResidueItem], planScoped: Set<String>,
                                 index: ResidueIndex, installed: [AppRecord], policy: SafetyPolicy,
                                 deepCleanEnabled: Bool,
                                 quitApp: @escaping @Sendable (AppRecord) async -> Bool,
                                 onPermissionDenied: (@Sendable (Int) async -> PermissionDecision)? = nil,
                                 onUpdate: @escaping @Sendable (ExecutionUpdate) -> Void) async throws -> UninstallReport {
        let snap = await license.refresh()
        guard snap.state.canExecute else { throw EngineError.licenseExpired }
        return await executor.executeUninstall(app: app, selected: selected, planScoped: planScoped,
                                               index: index, installed: installed, matcher: matcher,
                                               policy: policy, deepCleanEnabled: deepCleanEnabled,
                                               quitApp: quitApp, onPermissionDenied: onPermissionDenied,
                                               onUpdate: onUpdate)
    }

    public func executeBatch(_ request: BatchRemovalRequest, installed: [AppRecord], policy: SafetyPolicy,
                             onPermissionDenied: (@Sendable (Int) async -> PermissionDecision)? = nil,
                             onUpdate: @escaping @Sendable (ExecutionUpdate) -> Void) async throws -> UninstallReport {
        let snap = await license.refresh()
        guard snap.state.canExecute else { throw EngineError.licenseExpired }
        return await executor.executeBatch(request, installed: installed, policy: policy,
                                           onPermissionDenied: onPermissionDenied, onUpdate: onUpdate)
    }

    // MARK: History / audit

    public func history() async -> [HistoryRecord] {
        (try? await store.fetchHistory(limit: 500)) ?? []
    }

    public func clearHistory() async -> Bool {
        let staged = (try? await store.stagedTransactions()) ?? []
        if !staged.isEmpty { return false }
        if await store.hasInProgressHistory() { return false }
        try? await store.clearHistory()
        return true
    }

    public func licenseSnapshot() async -> LicenseSnapshot {
        await license.refresh()
    }

    public func refreshLicense() async -> LicenseSnapshot {
        await license.refresh()
    }

    public func activate(code: String) async throws -> LicenseSnapshot {
        let snap = try await license.activate(code: code)
        await store.audit(.purchase, path: "offline-activation", outcome: "licensed")
        return snap
    }

    public func restorePurchase() async throws -> LicenseSnapshot {
        try await license.restorePurchase()
    }

    public func pendingInterruptions() async -> [(txnID: String, count: Int)] {
        await executor.pendingInterrupted()
    }

    public func rollbackInterrupted(txnID: String) async -> RollbackReport {
        await executor.rollbackInterrupted(txnID: txnID)
    }

    public func finishCommittedCleanup() async {
        await executor.finishCommittedCleanup()
    }

    public nonisolated func exportAudit(to url: URL) -> Bool {
        let src = store.auditFileURL
        if !FileManager.default.fileExists(atPath: src.path) {
            FileManager.default.createFile(atPath: src.path, contents: nil)
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
            try FileManager.default.copyItem(at: src, to: url)
            return true
        } catch { return false }
    }
}

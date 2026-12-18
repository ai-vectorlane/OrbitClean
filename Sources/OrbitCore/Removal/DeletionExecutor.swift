import Foundation
import OrbitKit

public enum ExecutionStage: String, Sendable {
    case gate, preflight, quitApp, unbind, stage, postActions, verify, commit, done, rollback
}

public enum TargetState: String, Sendable {
    case running, done, skipped, failed, blocked, info
}

public struct ExecutionUpdate: Sendable {
    public var stage: ExecutionStage
    public var message: String
    public var targetName: String?
    public var targetState: TargetState?
    public init(stage: ExecutionStage, message: String, targetName: String? = nil, targetState: TargetState? = nil) {
        self.stage = stage; self.message = message; self.targetName = targetName; self.targetState = targetState
    }
}

public struct RemovalTarget: Sendable {
    public var id: UUID = UUID()
    public var name: String
    public var url: URL
    public var size: Int64
    public var category: FileCategory
    public var runtimeAction: RuntimeAction
    public var requiresAuthorization: Bool
    public var isRegistrationOnly: Bool
    public var deepKind: DeepObjectKind?
    public var launchLabel: String?
    public var bundleID: String?
    public var isCurrentSaver: Bool
    public var score: Double

    public init(item: ResidueItem, isCurrentSaver: Bool = false) {
        self.name = item.url.lastPathComponent
        self.url = item.url
        self.size = item.size
        self.category = item.category
        self.runtimeAction = item.runtimeAction
        self.requiresAuthorization = item.requiresAuthorization
        self.isRegistrationOnly = item.isRegistrationOnly
        self.deepKind = item.deepKind
        self.launchLabel = item.launchLabel
        self.bundleID = item.bundleID
        self.isCurrentSaver = isCurrentSaver || (item.note == "note.currentSaver")
        self.score = item.score
    }

    public init(orphan: OrphanItem) {
        self.name = orphan.name
        self.url = orphan.url
        self.size = orphan.size
        self.category = orphan.category
        self.runtimeAction = orphan.runtimeAction
        self.requiresAuthorization = orphan.requiresAuthorization
        self.isRegistrationOnly = orphan.isRegistrationOnly
        self.deepKind = nil
        self.launchLabel = orphan.launchLabel
        self.bundleID = orphan.ownerBundleID
        self.isCurrentSaver = false
        self.score = 0.9
    }

    public init(file: LargeFile) {
        self.name = file.name
        self.url = file.url
        self.size = file.size
        self.category = .other
        self.runtimeAction = .none
        self.requiresAuthorization = false
        self.isRegistrationOnly = false
        self.deepKind = nil
        self.launchLabel = nil
        self.bundleID = nil
        self.isCurrentSaver = false
        self.score = 1.0
    }

    public init(name: String, url: URL, size: Int64, category: FileCategory,
                runtimeAction: RuntimeAction = .none, requiresAuthorization: Bool = false,
                isRegistrationOnly: Bool = false, deepKind: DeepObjectKind? = nil,
                launchLabel: String? = nil, bundleID: String? = nil, isCurrentSaver: Bool = false, score: Double = 1.0) {
        self.name = name; self.url = url; self.size = size; self.category = category
        self.runtimeAction = runtimeAction; self.requiresAuthorization = requiresAuthorization
        self.isRegistrationOnly = isRegistrationOnly; self.deepKind = deepKind
        self.launchLabel = launchLabel; self.bundleID = bundleID
        self.isCurrentSaver = isCurrentSaver; self.score = score
    }
}

public struct BatchRemovalRequest: Sendable {
    public var kind: ScanKind
    public var title: String
    public var bundleID: String?
    public var targets: [RemovalTarget]
    public var planScoped: Set<String>
    public var deepestClean: Bool
    public init(kind: ScanKind, title: String, bundleID: String? = nil, targets: [RemovalTarget],
                planScoped: Set<String> = [], deepestClean: Bool = true) {
        self.kind = kind; self.title = title; self.bundleID = bundleID
        self.targets = targets; self.planScoped = planScoped; self.deepestClean = deepestClean
    }
}

public actor DeletionExecutor {
    private let config: StagingConfig
    private let rules: RulePack
    private let store: LocalStore
    private let binder: RuntimeBinder
    private let sentinel: HealthSentinel
    private let inUse: InUseInspector
    private let adminMover: AdminMoving

    public init(config: StagingConfig = StagingConfig(), rules: RulePack, store: LocalStore,
                binder: RuntimeBinder? = nil, sentinel: HealthSentinel? = nil,
                inUse: InUseInspector? = nil, adminMover: AdminMoving = AdminMover.shared) {
        self.config = config
        self.rules = rules
        self.store = store
        self.binder = binder ?? RuntimeBinder()
        self.sentinel = sentinel ?? HealthSentinel()
        self.inUse = inUse ?? InUseInspector()
        self.adminMover = adminMover
    }

    /// True when the URL is an application bundle itself or a file inside one.
    static func isAppBundleTarget(_ url: URL) -> Bool {
        url.standardizedFileURL.pathComponents.contains { $0.hasSuffix(".app") }
    }

    // MARK: - Permission gate

    private final class PermissionGateState: @unchecked Sendable {
        /// Once the user chooses "skip", later permission-denied items are skipped without prompting again.
        var skipAll = false
        /// Number of consecutive "已授权，继续" retries that still failed (drives the retry hint).
        var failedRetries = 0
        /// User cancelled the administrator password dialog once; do not ask again in this transaction.
        var adminDeclined = false
    }

    /// Stages one item; when rename(2) reports EPERM/EACCES, asks the UI whether the user wants to
    /// grant Full Disk Access and retry (`.retry`) or skip the protected items (`.skip`).
    /// Root-owned items cannot be fixed by FDA: ask for administrator authorization once. `.app`
    /// bundles move with ownership handed to the user; system-level components keep their root
    /// ownership so rollback/commit can act on them with the same administrator authorization.
    private func stageWithPermissionPrompt(staging: StagingKeeper, url: URL, txnID: String, historyID: String, store: LocalStore,
                                           gate: PermissionGateState, requiresElevation: Bool,
                                           onPermissionDenied: (@Sendable (Int) async -> PermissionDecision)?,
                                           adminMove: @escaping @Sendable (URL, URL) async -> Bool,
                                           adminRootMove: @escaping @Sendable (URL, URL) async -> Bool) async throws -> StagingTicket {
        while true {
            do {
                let ticket = try await staging.stage(url: url, txnID: txnID, historyID: historyID, store: store)
                gate.failedRetries = 0
                return ticket
            } catch StagingError.permissionDenied(let message) {
                let isAppBundle = DeletionExecutor.isAppBundleTarget(url)
                if isAppBundle || requiresElevation {
                    guard !gate.adminDeclined else { throw StagingError.adminRequired(message) }
                    do {
                        let ticket: StagingTicket
                        if isAppBundle {
                            ticket = try await staging.stageWithAdminMove(url: url, txnID: txnID, historyID: historyID,
                                                                          store: store, move: adminMove)
                        } else {
                            ticket = try await staging.stageWithRootMove(url: url, txnID: txnID, historyID: historyID,
                                                                         store: store, move: adminRootMove)
                        }
                        gate.failedRetries = 0
                        return ticket
                    } catch let e as StagingError {
                        gate.adminDeclined = true
                        if case .adminRequired = e { throw e }
                        throw StagingError.adminRequired(e.errorDescription ?? message)
                    }
                }
                guard !gate.skipAll, let ask = onPermissionDenied else {
                    throw StagingError.permissionDenied(message)
                }
                let decision = await ask(gate.failedRetries)
                if decision == .retry {
                    gate.failedRetries += 1
                    continue
                }
                gate.skipAll = true
                throw StagingError.permissionDenied(message)
            }
        }
    }

    /// Boots out a system-scoped launchd job, elevating with administrator authorization when the
    /// job lives in the system domain. User-domain jobs under `/Library/LaunchAgents` are tried
    /// in the current GUI domain first so no password is needed for those.
    private func bootoutSystemJob(_ t: RemovalTarget, label: String?) async -> RuntimeActionOutcome {
        let lbl = (label?.isEmpty == false ? label! : t.url.deletingPathExtension().lastPathComponent)
        let loadedSystem = RuntimeVerifier.isJobLoaded(label: lbl, system: true)
        let loadedGui = RuntimeVerifier.isJobLoaded(label: lbl, system: false)
        if !loadedSystem && !loadedGui {
            return RuntimeActionOutcome(label: t.name, action: .bootoutSystem, targetPath: t.url.path,
                                        result: .done, detail: "not loaded")
        }
        if loadedGui && !loadedSystem {
            let gui = await binder.unbind(action: .bootoutGui, itemURL: t.url, label: lbl,
                                          bundleID: t.bundleID, deepKind: t.deepKind)
            if gui.result == .done, !RuntimeVerifier.isJobLoaded(label: lbl, system: false) {
                return RuntimeActionOutcome(label: t.name, action: .bootoutSystem, targetPath: t.url.path,
                                            result: .done, detail: "launchctl bootout gui")
            }
        }
        let ran = await adminMover.run("/bin/launchctl", arguments: ["bootout", "system/\(lbl)"])
        if ran && RuntimeVerifier.isJobLoaded(label: lbl, system: false) {
            _ = await adminMover.run("/bin/launchctl", arguments: ["bootout", "gui/\(getuid())/\(lbl)"])
        }
        let stillLoaded = RuntimeVerifier.isJobLoaded(label: lbl, system: true)
            || RuntimeVerifier.isJobLoaded(label: lbl, system: false)
        if !stillLoaded {
            return RuntimeActionOutcome(label: t.name, action: .bootoutSystem, targetPath: t.url.path,
                                        result: .done, detail: ran ? "launchctl bootout system/\(lbl)" : "not loaded")
        }
        return RuntimeActionOutcome(label: t.name, action: .bootoutSystem, targetPath: t.url.path,
                                    result: .failed,
                                    detail: ran ? "launchd job still loaded" : "administrator authorization failed")
    }

    // MARK: - Uninstall

    public func executeUninstall(app: AppRecord, selected: [ResidueItem], planScoped: Set<String>,
                                 index: ResidueIndex, installed: [AppRecord], matcher: ResidueMatcher,
                                 policy: SafetyPolicy, deepCleanEnabled: Bool,
                                 quitApp: @escaping @Sendable (AppRecord) async -> Bool,
                                 onPermissionDenied: (@Sendable (Int) async -> PermissionDecision)? = nil,
                                 onUpdate: @escaping @Sendable (ExecutionUpdate) -> Void) async -> UninstallReport {
        let txnID = UUID().uuidString
        let historyID = UUID().uuidString
        var report = UninstallReport()
        report.txnID = UUID(uuidString: txnID)
        report.historyID = historyID
        let targets = selected.filter { !$0.isDenied }.map { RemovalTarget(item: $0) }
        var history = HistoryRecord(id: historyID, kind: .uninstall, targetName: app.displayName,
                                    bundleID: app.bundleID, freedBytes: 0, itemCount: targets.count,
                                    status: .inProgress)
        try? await store.insertHistory(history)

        let lock = try? TransactionLock(directory: config.supportDirectory)
        guard let lock, lock.tryLock() else {
            report.status = .rolledBack
            report.circuitTrigger = CircuitTrigger(kind: .lockLost, detail: "anotherTransaction")
            history.status = .rolledBack
            history.rollbackReason = "anotherTransaction"
            try? await store.insertHistory(history)
            await store.audit(.skip, path: app.bundleURL.path, outcome: "concurrentTransaction")
            return report
        }
        defer { lock.unlock() }

        // Journal begin
        var seq = 1
        func journal(_ action: JournalAction, target: String, state: JournalState, identity: String? = nil, undo: String? = nil) async {
            try? await store.appendJournal(JournalEntry(txnID: txnID, seq: seq, historyID: historyID,
                                                        action: action, target: target, identity: identity,
                                                        undo: undo, state: state, startedAt: Date()))
            seq += 1
        }
        await journal(.begin, target: app.bundleURL.path, state: .applied)

        let staging = StagingKeeper(config: config, policy: policy)
        let freshOpen = await inUse.snapshot(maxAge: 0)
        var guardContext = GuardContext(installedApps: installed, policy: policy, openPaths: freshOpen,
                                        planScoped: planScoped, deepCleanEnabled: deepCleanEnabled)
        guardContext.planScoped = planScoped
        let baseline = sentinel.baseline()
        // Another installed copy sharing this bundle ID? Residues and privacy grants keyed by
        // that bundle ID belong to both copies (e.g. "WeChat.app" / "WeChat 2.app").
        let sharesBundleIDWithInstalledCopy: Bool = {
            guard let bid = app.bundleID, !bid.isEmpty else { return false }
            return installed.contains { $0.id != app.id && $0.bundleID == bid }
        }()

        onUpdate(ExecutionUpdate(stage: .preflight, message: "preflight"))
        var blocked: [BlockedItem] = report.blocked
        var executable: [RemovalTarget] = []
        // Preflight guard evaluation (never trusts upstream flags).
        for t in targets {
            let probe = ResidueItem(url: t.url, category: t.category, size: t.size, confidence: Confidence(score: t.score),
                                    deepKind: t.deepKind, bundleID: t.bundleID, launchLabel: t.launchLabel,
                                    runtimeAction: t.runtimeAction, requiresAuthorization: t.requiresAuthorization,
                                    isRegistrationOnly: t.isRegistrationOnly, isSelected: true, score: t.score,
                                    isSystemScoped: t.requiresAuthorization)
            let verdict = generateVerdict(t, probe: probe, app: app, context: &guardContext)
            switch verdict {
            case .denied(let reason):
                blocked.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: reason))
                await store.audit(.block, path: t.url.path, outcome: "preflight:\(reason.rawValue)")
            case .conditional(let reason) where reason == .needsAuthorization && !deepCleanEnabled:
                blocked.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .needsAuthorization))
            default:
                executable.append(t)
            }
        }

        // Quit the app and any helper processes owned by it. Helper apps may still be running
        // even when the main bundle was not listed as running.
        onUpdate(ExecutionUpdate(stage: .quitApp, message: "quitApp"))
        do {
            let ok = await quitApp(app)
            if !ok {
                report.aborted = true
                report.notes.append("appDidNotQuit")
                report.blocked = blocked
                report.status = .rolledBack
                history.status = .rolledBack
                history.rollbackReason = "appDidNotQuit"
                try? await store.insertHistory(history)
                await journal(.undo, target: app.bundleURL.path, state: .undone)
                await store.audit(.skip, path: app.bundleURL.path, outcome: "appDidNotQuit")
                onUpdate(ExecutionUpdate(stage: .rollback, message: "appDidNotQuit"))
                return report
            }
        }

        // Runtime unbind phase.
        onUpdate(ExecutionUpdate(stage: .unbind, message: "unbind"))
        var outcomes: [RuntimeActionOutcome] = []
        var skipped: [BlockedItem] = []
        var manualOnly: [String] = []
        var pendingReboot: [String] = []
        var runtimeResidues: [String] = []
        var failedLabels = Set<String>()
        var verifiedLabels: [(String, DeepObjectKind?)] = []
        var stageable: [RemovalTarget] = []
        var pluginRegistrations: [(String, String?)] = []

        for t in executable {
            if let lbl = t.launchLabel, failedLabels.contains(lbl) {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .inUseBySystem, detail: "bootoutFailed"))
                continue
            }
            if t.isRegistrationOnly || t.category == .systemExtensions {
                let o = await binder.unbind(action: .deactivateSystemExt, itemURL: t.url, label: t.launchLabel,
                                            bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
                manualOnly.append(t.name)
                onUpdate(ExecutionUpdate(stage: .unbind, message: "manualOnly", targetName: t.name, targetState: .skipped))
                continue
            }
            switch t.runtimeAction {
            case .bootoutGui:
                let o = await binder.unbind(action: .bootoutGui, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
                if o.result == .done {
                    if let lbl = t.launchLabel { verifiedLabels.append((lbl, t.deepKind)) }
                    await journal(.bootout, target: t.url.path, state: .applied)
                    await store.recordRuntimeOutcome(o, historyID: historyID, deepKind: t.deepKind?.rawValue ?? "")
                } else {
                    if let lbl = t.launchLabel { failedLabels.insert(lbl) }
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .inUseBySystem, detail: o.detail))
                    await store.audit(.skip, path: t.url.path, outcome: "bootoutFailed")
                    onUpdate(ExecutionUpdate(stage: .unbind, message: "skipped", targetName: t.name, targetState: .failed))
                    continue
                }
            case .bootoutSystem:
                let o = await bootoutSystemJob(t, label: t.launchLabel)
                outcomes.append(o)
                if o.result == .done {
                    if let lbl = t.launchLabel { verifiedLabels.append((lbl, t.deepKind)) }
                    await journal(.bootout, target: t.url.path, state: .applied)
                    await store.recordRuntimeOutcome(o, historyID: historyID, deepKind: t.deepKind?.rawValue ?? "")
                } else {
                    if let lbl = t.launchLabel { failedLabels.insert(lbl) }
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .needsAuthorization, detail: o.detail))
                    await store.audit(.skip, path: t.url.path, outcome: "bootoutSystemFailed")
                    onUpdate(ExecutionUpdate(stage: .unbind, message: "skipped", targetName: t.name, targetState: .failed))
                    continue
                }
            case .unloadLoginItem:
                let o = await binder.unbind(action: .unloadLoginItem, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
            case .unregisterPlugin:
                // Unregister while the bundle still exists, then stage it.
                let o = await binder.unbind(action: .unregisterPlugin, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
                pluginRegistrations.append((t.url.path, t.bundleID))
            case .unregisterApp:
                // Unregister from LaunchServices while the bundle still exists at its original path;
                // doing this after staging fails with -10814 because the bundle has already moved.
                let o = await binder.unbind(action: .unregisterApp, itemURL: t.url, label: nil, bundleID: t.bundleID, deepKind: nil)
                outcomes.append(o)
            case .resetPrivacy, .switchSaver, .deactivateSystemExt:
                break
            case .none:
                if t.isCurrentSaver {
                    let o = await binder.unbind(action: .switchSaver, itemURL: t.url, label: nil, bundleID: nil, deepKind: t.deepKind)
                    outcomes.append(o)
                    if o.result != .done {
                        skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .inUseBySystem, detail: "saverSwitchFailed"))
                        continue
                    }
                }
            }
            stageable.append(t)
        }

        // Staging phase.
        onUpdate(ExecutionUpdate(stage: .stage, message: "stage"))
        var tickets: [StagingTicket] = []
        var consecutiveFailures = 0
        var trigger: CircuitTrigger?
        var stagedCount = 0
        var stagedBytes: Int64 = 0
        var stagedPaths = Set<String>()
        let permissionGate = PermissionGateState()
        let elevator = adminMover

        stageLoop: for t in stageable {
            onUpdate(ExecutionUpdate(stage: .stage, message: "staging", targetName: t.name, targetState: .running))
            let url = t.url.standardizedFileURL
            if !FileUtil.exists(url) {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .notFound))
                onUpdate(ExecutionUpdate(stage: .stage, message: "missing", targetName: t.name, targetState: .skipped))
                continue
            }
            do {
                try policy.validate(url, planScoped: planScoped)
            } catch let e as SafetyError {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: e.reason))
                onUpdate(ExecutionUpdate(stage: .stage, message: "blocked", targetName: t.name, targetState: .blocked))
                if e.reason == .protectedDomain || e.reason == .symlinkRejected {
                    trigger = CircuitTrigger(kind: .guardViolation, detail: "\(t.name): \(e.reason.rawValue)")
                    break stageLoop
                }
                continue
            } catch {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .outsideAllowedRoots))
                continue
            }
            // Execution-time guard re-check with fresh open-file snapshot.
            if let open = await inUse.snapshot(maxAge: 0) {
                guardContext.openPaths = open
            }
            let probe = ResidueItem(url: url, category: t.category, size: t.size, deepKind: t.deepKind,
                                    bundleID: t.bundleID, launchLabel: t.launchLabel, runtimeAction: t.runtimeAction,
                                    requiresAuthorization: t.requiresAuthorization, isRegistrationOnly: t.isRegistrationOnly,
                                    guardVerdict: .allowed, isSelected: true, score: t.score,
                                    isSystemScoped: t.requiresAuthorization)
            let v = generateVerdict(t, probe: probe, app: app, context: &guardContext)
            if case .denied(let r) = v {
                // Red line: guard denied at execution time -> immediate circuit break + rollback.
                trigger = CircuitTrigger(kind: .guardViolation, detail: "\(t.name): \(r.rawValue)")
                await store.audit(.block, path: url.path, outcome: "executionDenied:\(r.rawValue)")
                break stageLoop
            }
            let identityBefore = FileUtil.fileIdentity(url)
            do {
                let ticket = try await stageWithPermissionPrompt(staging: staging, url: url, txnID: txnID, historyID: historyID, store: store,
                                                                 gate: permissionGate,
                                                                 requiresElevation: t.requiresAuthorization,
                                                                 onPermissionDenied: onPermissionDenied,
                                                                 adminMove: { src, dst in await elevator.move(from: src, to: dst) },
                                                                 adminRootMove: { src, dst in await elevator.movePreservingOwnership(from: src, to: dst) })
                tickets.append(ticket)
                stagedPaths.insert(url.standardizedFileURL.path)
                stagedCount += 1
                stagedBytes += ticket.size
                consecutiveFailures = 0
                await journal(.stage, target: url.path, state: .applied, identity: identityBefore ?? ticket.fileIdentity,
                              undo: "restoreFromStaging(\(ticket.stagingPath))")
                await store.audit(.stage, path: url.path, outcome: "staged")
                onUpdate(ExecutionUpdate(stage: .stage, message: "staged", targetName: t.name, targetState: .done))
                if stagedCount % 4 == 0 {
                    if let anomaly = sentinel.check(against: baseline) {
                        trigger = CircuitTrigger(kind: .healthAnomaly, detail: anomaly)
                        break stageLoop
                    }
                }
            } catch let e as StagingError {
                let outcome: String
                switch e {
                case .notFound:
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .notFound))
                    outcome = "notFound"
                case .cannotCreateStaging, .crossVolume, .readOnlyVolume:
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingUnavailable))
                    outcome = "stagingUnavailable"
                case .permissionDenied(let m):
                    // Insufficient permission is a per-item skip, not a transaction failure.
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .permissionDenied, detail: m))
                    outcome = "permissionDenied:\(m)"
                case .adminRequired(let m):
                    // Root-owned / App Store app bundles: administrator authorization declined.
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .adminRequired, detail: m))
                    outcome = "adminRequired:\(m)"
                case .renameFailed(let m):
                    consecutiveFailures += 1
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingFailed, detail: m))
                    outcome = "stagingFailed:\(m)"
                }
                await store.audit(.skip, path: url.path, outcome: outcome)
                let isFailure: Bool
                if case .renameFailed = e { isFailure = true } else { isFailure = false }
                onUpdate(ExecutionUpdate(stage: .stage, message: isFailure ? "failed" : "skipped", targetName: t.name, targetState: isFailure ? .failed : .skipped))
                if consecutiveFailures >= 3 {
                    trigger = CircuitTrigger(kind: .consecutiveFailures, detail: "3 consecutive staging failures")
                    break stageLoop
                }
            } catch {
                consecutiveFailures += 1
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingFailed, detail: error.localizedDescription))
                await store.audit(.skip, path: url.path, outcome: "stagingFailed:\(error.localizedDescription)")
                onUpdate(ExecutionUpdate(stage: .stage, message: "failed", targetName: t.name, targetState: .failed))
                if consecutiveFailures >= 3 {
                    trigger = CircuitTrigger(kind: .consecutiveFailures, detail: "3 consecutive staging failures")
                    break stageLoop
                }
            }
        }

        // Health check after staging batches.
        if trigger == nil, let anomaly = sentinel.check(against: baseline) {
            trigger = CircuitTrigger(kind: .healthAnomaly, detail: anomaly)
        }

        // Post actions (best effort) only if not yet circuit-broken.
        if trigger == nil {
            onUpdate(ExecutionUpdate(stage: .postActions, message: "postActions"))
            if let bid = app.bundleID, !bid.isEmpty {
                if sharesBundleIDWithInstalledCopy {
                    // tccutil resets privacy by bundle ID; doing that while another copy with the
                    // same bundle ID remains installed would wipe that copy's privacy grants.
                    await store.audit(.skip, path: app.bundleURL.path, outcome: "resetPrivacySkipped:sharedBundle")
                    if !report.notes.contains("privacyResetSkipped:sharedBundle") {
                        report.notes.append("privacyResetSkipped:sharedBundle")
                    }
                } else {
                    let tcc = await binder.unbind(action: .resetPrivacy, itemURL: app.bundleURL, label: nil, bundleID: bid, deepKind: nil)
                    outcomes.append(tcc)
                    if tcc.result == .done {
                        await journal(.resetTCC, target: app.bundleURL.path, state: .applied)
                    }
                }
            }

            // Verification phase.
            onUpdate(ExecutionUpdate(stage: .verify, message: "verify"))
            let freshMatch = matcher.match(app: app, index: index, installed: installed, guardContext: guardContext)
            // Verification only covers what this transaction set out to remove: targets selected for
            // removal that were not deliberately skipped/blocked. Shared residues (same bundle ID
            // still installed elsewhere), unchecked items and protected entries were never part of
            // the transaction, so their continued existence must not fail verification.
            let plannedPaths = Set(targets.map { $0.url.standardizedFileURL.path })
            let excusedPaths = Set((blocked + skipped).map { $0.path })
            var fileResidues: [ResidueItem] = []
            for item in freshMatch {
                if item.isRegistrationOnly { continue }
                if !plannedPaths.contains(item.url.standardizedFileURL.path) { continue }
                if item.isShared || item.isDenied { continue }
                if excusedPaths.contains(PathUtil.pretty(item.url)) { continue }
                if FileUtil.exists(item.url) {
                    if item.category == .application || item.isMandatory {
                        fileResidues.append(item)
                    } else if item.confidence >= .high && item.score >= 0.90 {
                        fileResidues.append(item)
                    }
                }
            }
            for (label, deep) in verifiedLabels {
                if deep == .launchDaemon {
                    if RuntimeVerifier.isJobLoaded(label: label, system: true) {
                        runtimeResidues.append("launchd system/\(label)")
                    }
                } else if RuntimeVerifier.isJobLoaded(label: label, system: false) {
                    runtimeResidues.append("launchd gui/\(label)")
                }
            }
            // Login items are reconciled asynchronously by the system; only flag when the owned helper file remains.
            for t in stageable where t.runtimeAction == .unloadLoginItem && stagedPaths.contains(t.url.standardizedFileURL.path) {
                if FileUtil.exists(t.url) { runtimeResidues.append("login item \(t.name)") }
            }
            if let anomaly = sentinel.check(against: baseline) {
                trigger = CircuitTrigger(kind: .healthAnomaly, detail: anomaly)
            } else if !fileResidues.isEmpty || !runtimeResidues.isEmpty {
                trigger = CircuitTrigger(kind: .guardViolation,
                                         detail: "verificationFailed: file \(fileResidues.count) / runtime \(runtimeResidues.count)")
            }
            report.verification.fileResidues = fileResidues
            report.verification.runtimeResidues = runtimeResidues
            report.verification.pendingReboot = pendingReboot
            report.verification.manualOnly = manualOnly
            report.verification.skipped = blocked + skipped
            report.verification.notes = []
            _ = pluginRegistrations
        } else {
            report.verification.skipped = blocked + skipped
            report.verification.manualOnly = manualOnly
            report.verification.pendingReboot = pendingReboot
        }

        // Circuit break → rollback everything staged.
        if let trigger {
            onUpdate(ExecutionUpdate(stage: .rollback, message: trigger.detail))
            let rb = await staging.rollback(txnID: txnID, store: store,
                                            restoreRoot: { src, dst in await elevator.movePreservingOwnership(from: src, to: dst) })
            await journal(.rollback, target: app.bundleURL.path, state: .undone)
            // If LaunchServices was unregistered before staging, restore the registration for
            // the bundle that just returned to its original path.
            if outcomes.contains(where: { $0.action == .unregisterApp && $0.result == .done }) {
                RuntimeBinder.registerApp(at: app.bundleURL)
            }
            report.rollback = rb
            report.status = .rolledBack
            report.circuitTrigger = trigger
            report.outcomes = outcomes
            report.blocked = blocked + skipped
            report.deletedFileCount = 0
            report.freedBytes = 0
            report.finishedAt = Date()
            history.status = .rolledBack
            history.rollbackReason = trigger.detail
            history.rollbackRestored = rb.restoredCount
            history.residueCount = report.verification.fileResidues.count
            history.runtimeResidueCount = report.verification.runtimeResidues.count
            history.detailJSON = encodeDetail(report)
            try? await store.insertHistory(history)
            await store.audit(.rollback, path: app.bundleURL.path, outcome: "\(trigger.kind.rawValue): restored \(rb.restoredCount)")
            onUpdate(ExecutionUpdate(stage: .rollback, message: "rolledBack"))
            return report
        }

        // Commit phase: write commitStarted, then permanently delete staging content.
        onUpdate(ExecutionUpdate(stage: .commit, message: "commit"))
        await journal(.commitStarted, target: app.bundleURL.path, state: .applied)
        let commitResult = await staging.commit(txnID: txnID, store: store,
                                                removeRoot: { url in await elevator.remove(url) })
        let unboundDone = outcomes.filter { [.bootoutGui, .bootoutSystem, .unloadLoginItem, .unregisterPlugin, .unregisterApp, .switchSaver].contains($0.action) && $0.result == .done }.count
        report.freedBytes = commitResult.bytes
        report.deletedFileCount = commitResult.deleted
        report.unboundRegistrationCount = unboundDone
        report.outcomes = outcomes
        report.blocked = blocked + skipped
        report.healthPassed = true
        report.finishedAt = Date()

        let cp = outcomes.filter { $0.action == .resetPrivacy && $0.result == .done }.count
        report.notes.append(contentsOf: cp > 0 ? ["privacyReset:\(cp)"] : [])
        if !commitResult.failed.isEmpty {
            report.notes.append("commitCleanupIncomplete:\(commitResult.failed.count)")
        }
        if pendingReboot.isEmpty == false {
            report.status = .pendingReboot
        } else if !manualOnly.isEmpty || !skipped.isEmpty || !commitResult.failed.isEmpty {
            report.status = .partial
        } else {
            report.status = .committed
        }
        await staging.purgeEmptyTransactionDirs(txnID: txnID)
        history.status = report.status
        history.freedBytes = report.freedBytes
        history.itemCount = report.deletedFileCount
        history.runtimeItemCount = unboundDone
        history.residueCount = report.verification.fileResidues.count
        history.runtimeResidueCount = report.verification.runtimeResidues.count
        history.pendingRebootCount = pendingReboot.count
        history.blockedCount = report.blocked.count
        history.detailJSON = encodeDetail(report)
        try? await store.insertHistory(history)
        try? await store.trimHistory(keep: 500)
        await store.audit(.commit, path: app.bundleURL.path, outcome: "committed:\(report.status.rawValue)")
        onUpdate(ExecutionUpdate(stage: .done, message: "completed"))
        return report
    }

    // MARK: - Batch removal (large files / orphans)

    public func executeBatch(_ request: BatchRemovalRequest, installed: [AppRecord], policy: SafetyPolicy,
                             onPermissionDenied: (@Sendable (Int) async -> PermissionDecision)? = nil,
                             onUpdate: @escaping @Sendable (ExecutionUpdate) -> Void) async -> UninstallReport {
        let txnID = UUID().uuidString
        let historyID = UUID().uuidString
        var report = UninstallReport()
        report.txnID = UUID(uuidString: txnID)
        report.historyID = historyID
        var history = HistoryRecord(id: historyID, kind: request.kind, targetName: request.title,
                                    bundleID: request.bundleID, freedBytes: 0, itemCount: request.targets.count,
                                    status: .inProgress)
        try? await store.insertHistory(history)

        let lock = try? TransactionLock(directory: config.supportDirectory)
        guard let lock, lock.tryLock() else {
            report.status = .rolledBack
            report.circuitTrigger = CircuitTrigger(kind: .lockLost, detail: "anotherTransaction")
            history.status = .rolledBack
            history.rollbackReason = "anotherTransaction"
            try? await store.insertHistory(history)
            return report
        }
        defer { lock.unlock() }

        var seq = 1
        func journal(_ action: JournalAction, target: String, state: JournalState, identity: String? = nil, undo: String? = nil) async {
            try? await store.appendJournal(JournalEntry(txnID: txnID, seq: seq, historyID: historyID,
                                                        action: action, target: target, identity: identity,
                                                        undo: undo, state: state, startedAt: Date()))
            seq += 1
        }
        await journal(.begin, target: request.title, state: .applied)

        let staging = StagingKeeper(config: config, policy: policy)
        let baseline = sentinel.baseline()
        let freshOpen = await inUse.snapshot(maxAge: 0)
        var context = GuardContext(installedApps: installed, policy: policy, openPaths: freshOpen,
                                   planScoped: request.planScoped, deepCleanEnabled: request.deepestClean)
        onUpdate(ExecutionUpdate(stage: .preflight, message: "preflight"))

        var blocked: [BlockedItem] = []
        var skipped: [BlockedItem] = []
        var executable: [RemovalTarget] = []
        for t in request.targets {
            if !FileUtil.exists(t.url) {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .notFound))
                continue
            }
            let probe = ResidueItem(url: t.url, category: t.category, size: t.size, deepKind: t.deepKind,
                                    bundleID: t.bundleID, launchLabel: t.launchLabel, runtimeAction: t.runtimeAction,
                                    requiresAuthorization: t.requiresAuthorization, isRegistrationOnly: t.isRegistrationOnly,
                                    isSelected: true, score: t.score, isSystemScoped: t.requiresAuthorization)
            let v = CrashGuard(rules: rules).verdict(for: probe, app: nil, context: context)
            if case .denied(let r) = v {
                blocked.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: r))
                await store.audit(.block, path: t.url.path, outcome: "preflight:\(r.rawValue)")
                continue
            }
            executable.append(t)
        }

        var outcomes: [RuntimeActionOutcome] = []
        var stageable: [RemovalTarget] = []
        var failedLabels = Set<String>()
        var manualOnly: [String] = []
        onUpdate(ExecutionUpdate(stage: .unbind, message: "unbind"))
        for t in executable {
            if let lbl = t.launchLabel, failedLabels.contains(lbl) {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .inUseBySystem))
                continue
            }
            if t.isRegistrationOnly {
                let o = await binder.unbind(action: .deactivateSystemExt, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o); manualOnly.append(t.name)
                continue
            }
            switch t.runtimeAction {
            case .bootoutGui:
                let o = await binder.unbind(action: .bootoutGui, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
                if o.result == .done {
                    await journal(.bootout, target: t.url.path, state: .applied)
                } else {
                    if let lbl = t.launchLabel { failedLabels.insert(lbl) }
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .inUseBySystem, detail: o.detail))
                    continue
                }
            case .bootoutSystem:
                let o = await bootoutSystemJob(t, label: t.launchLabel)
                outcomes.append(o)
                if o.result == .done {
                    await journal(.bootout, target: t.url.path, state: .applied)
                } else {
                    if let lbl = t.launchLabel { failedLabels.insert(lbl) }
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(t.url), reason: .needsAuthorization, detail: o.detail))
                    await store.audit(.skip, path: t.url.path, outcome: "bootoutSystemFailed")
                    continue
                }
            case .unregisterPlugin:
                let o = await binder.unbind(action: .unregisterPlugin, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
            case .unloadLoginItem:
                let o = await binder.unbind(action: .unloadLoginItem, itemURL: t.url, label: t.launchLabel, bundleID: t.bundleID, deepKind: t.deepKind)
                outcomes.append(o)
            default:
                break
            }
            stageable.append(t)
        }

        var tickets: [StagingTicket] = []
        var trigger: CircuitTrigger?
        var failures = 0
        var staged = 0
        var stagedPaths = Set<String>()
        let permissionGate = PermissionGateState()
        let elevator = adminMover
        onUpdate(ExecutionUpdate(stage: .stage, message: "stage"))
        stageLoop: for t in stageable {
            let url = t.url.standardizedFileURL
            onUpdate(ExecutionUpdate(stage: .stage, message: "staging", targetName: t.name, targetState: .running))
            do {
                try policy.validate(url, planScoped: request.planScoped)
            } catch let e as SafetyError {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: e.reason))
                if e.reason == .protectedDomain || e.reason == .symlinkRejected {
                    trigger = CircuitTrigger(kind: .guardViolation, detail: "\(t.name): \(e.reason.rawValue)")
                    break stageLoop
                }
                continue
            } catch {
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .outsideAllowedRoots))
                continue
            }
            if let open = await inUse.snapshot(maxAge: 0), open.contains(url.path) {
                blocked.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .inUseBySystem))
                continue
            }
            let identityBefore = FileUtil.fileIdentity(url)
            do {
                let ticket = try await stageWithPermissionPrompt(staging: staging, url: url, txnID: txnID, historyID: historyID, store: store,
                                                                 gate: permissionGate,
                                                                 requiresElevation: t.requiresAuthorization,
                                                                 onPermissionDenied: onPermissionDenied,
                                                                 adminMove: { src, dst in await elevator.move(from: src, to: dst) },
                                                                 adminRootMove: { src, dst in await elevator.movePreservingOwnership(from: src, to: dst) })
                tickets.append(ticket)
                stagedPaths.insert(url.standardizedFileURL.path)
                staged += 1
                failures = 0
                await journal(.stage, target: url.path, state: .applied, identity: identityBefore ?? ticket.fileIdentity,
                              undo: "restoreFromStaging(\(ticket.stagingPath))")
                await store.audit(.stage, path: url.path, outcome: "staged")
                onUpdate(ExecutionUpdate(stage: .stage, message: "staged", targetName: t.name, targetState: .done))
                if staged % 4 == 0, let anomaly = sentinel.check(against: baseline) {
                    trigger = CircuitTrigger(kind: .healthAnomaly, detail: anomaly)
                    break stageLoop
                }
            } catch let e as StagingError {
                let outcome: String
                var isFailure = false
                switch e {
                case .cannotCreateStaging, .crossVolume, .readOnlyVolume:
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingUnavailable))
                    outcome = "stagingUnavailable"
                case .notFound:
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .notFound))
                    outcome = "notFound"
                case .permissionDenied(let m):
                    // Insufficient permission (e.g. TCC-protected Containers without Full Disk Access)
                    // is a per-item skip: keep going and commit the rest instead of circuit-breaking.
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .permissionDenied, detail: m))
                    outcome = "permissionDenied:\(m)"
                case .adminRequired(let m):
                    // Root-owned / App Store app bundles: FDA cannot help, skip without prompting.
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .adminRequired, detail: m))
                    outcome = "adminRequired:\(m)"
                case .renameFailed(let m):
                    failures += 1
                    isFailure = true
                    skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingFailed, detail: m))
                    outcome = "stagingFailed:\(m)"
                }
                await store.audit(.skip, path: url.path, outcome: outcome)
                onUpdate(ExecutionUpdate(stage: .stage, message: isFailure ? "failed" : "skipped",
                                         targetName: t.name, targetState: isFailure ? .failed : .skipped))
                if failures >= 3 { trigger = CircuitTrigger(kind: .consecutiveFailures, detail: "3 consecutive failures"); break stageLoop }
            } catch {
                failures += 1
                skipped.append(BlockedItem(name: t.name, path: PathUtil.pretty(url), reason: .stagingFailed, detail: error.localizedDescription))
                await store.audit(.skip, path: url.path, outcome: "stagingFailed:\(error.localizedDescription)")
                if failures >= 3 { trigger = CircuitTrigger(kind: .consecutiveFailures, detail: "3 consecutive failures"); break stageLoop }
            }
        }

        if trigger == nil, let anomaly = sentinel.check(against: baseline) {
            trigger = CircuitTrigger(kind: .healthAnomaly, detail: anomaly)
        }
        if trigger == nil {
            onUpdate(ExecutionUpdate(stage: .verify, message: "verify"))
            var residues: [ResidueItem] = []
            // Only successfully staged targets must be gone; skipped targets (permission denied, …)
            // are expected to remain and are reported through `report.blocked`.
            for t in stageable where stagedPaths.contains(t.url.standardizedFileURL.path) && FileUtil.exists(t.url) {
                residues.append(ResidueItem(url: t.url, category: t.category, size: t.size, confidence: .high,
                                            signals: [], isSelected: false, score: 1.0))
            }
            report.verification.fileResidues = residues
            report.verification.manualOnly = manualOnly
            report.verification.skipped = blocked + skipped
            if !residues.isEmpty {
                trigger = CircuitTrigger(kind: .guardViolation, detail: "verificationFailed: file \(residues.count)")
            }
        } else {
            report.verification.skipped = blocked + skipped
            report.verification.manualOnly = manualOnly
        }

        if let trigger {
            onUpdate(ExecutionUpdate(stage: .rollback, message: trigger.detail))
            let rb = await staging.rollback(txnID: txnID, store: store,
                                            restoreRoot: { src, dst in await elevator.movePreservingOwnership(from: src, to: dst) })
            await journal(.rollback, target: request.title, state: .undone)
            report.rollback = rb
            report.status = .rolledBack
            report.circuitTrigger = trigger
            report.outcomes = outcomes
            report.blocked = blocked + skipped
            report.finishedAt = Date()
            history.status = .rolledBack
            history.rollbackReason = trigger.detail
            history.rollbackRestored = rb.restoredCount
            history.detailJSON = encodeDetail(report)
            try? await store.insertHistory(history)
            await store.audit(.rollback, path: request.title, outcome: "\(trigger.kind.rawValue): restored \(rb.restoredCount)")
            onUpdate(ExecutionUpdate(stage: .rollback, message: "rolledBack"))
            return report
        }

        onUpdate(ExecutionUpdate(stage: .commit, message: "commit"))
        await journal(.commitStarted, target: request.title, state: .applied)
        let commitResult = await staging.commit(txnID: txnID, store: store,
                                                removeRoot: { url in await elevator.remove(url) })
        report.freedBytes = commitResult.bytes
        report.deletedFileCount = commitResult.deleted
        report.unboundRegistrationCount = outcomes.filter { [.bootoutGui, .bootoutSystem, .unloadLoginItem, .unregisterPlugin, .unregisterApp].contains($0.action) && $0.result == .done }.count
        report.outcomes = outcomes
        report.blocked = blocked + skipped
        report.finishedAt = Date()
        if !manualOnly.isEmpty || !skipped.isEmpty || !commitResult.failed.isEmpty {
            report.status = .partial
        } else {
            report.status = .committed
        }
        await staging.purgeEmptyTransactionDirs(txnID: txnID)
        history.status = report.status
        history.freedBytes = report.freedBytes
        history.itemCount = report.deletedFileCount
        history.runtimeItemCount = report.unboundRegistrationCount
        history.residueCount = report.verification.fileResidues.count
        history.pendingRebootCount = report.verification.pendingReboot.count
        history.blockedCount = report.blocked.count
        history.detailJSON = encodeDetail(report)
        try? await store.insertHistory(history)
        try? await store.trimHistory(keep: 500)
        await store.audit(.commit, path: request.title, outcome: "committed:\(report.status.rawValue)")
        onUpdate(ExecutionUpdate(stage: .done, message: "completed"))
        return report
    }

    // MARK: - Recovery

    /// On launch: returns transactions interrupted before commitStarted. Never auto-deletes.
    public func pendingInterrupted() async -> [(txnID: String, count: Int)] {
        guard let pending = try? await store.pendingRollbackTransactions() else { return [] }
        return pending.map { ($0.txnID, $0.tickets.count) }
    }

    public func rollbackInterrupted(txnID: String) async -> RollbackReport {
        let staging = StagingKeeper(config: config, policy: SafetyPolicy(rules: rules))
        let mover = adminMover
        let tickets = (try? await store.tickets(txnID: txnID)) ?? []
        let historyIDs = Set(tickets.map { $0.historyID })
        let rb = await staging.rollback(txnID: txnID, store: store,
                                        restoreRoot: { src, dst in await mover.movePreservingOwnership(from: src, to: dst) })
        // The interrupted transaction must not stay "inProgress" in history after recovery.
        for hid in historyIDs {
            try? await store.updateHistory(id: hid, status: .rolledBack,
                                           rollbackReason: rb.failedCount == 0 ? "manualRecovery" : "manualRecoveryIncomplete: \(rb.failedCount)",
                                           rollbackRestored: rb.restoredCount)
        }
        await store.audit(.rollback, path: txnID, outcome: "manualRecovery restored \(rb.restoredCount)")
        return rb
    }

    /// Committed-start transactions only finish cleaning their staging area.
    public func finishCommittedCleanup() async {
        guard let pending = try? await store.stagedTransactions() else { return }
        for txn in pending {
            let entries = (try? await store.journal(txnID: txn)) ?? []
            if entries.contains(where: { $0.action == .commitStarted || $0.action == .commit }) {
                let tickets = (try? await store.tickets(txnID: txn)) ?? []
                let historyIDs = Set(tickets.map { $0.historyID })
                let staging = StagingKeeper(config: config, policy: SafetyPolicy(rules: rules))
                let mover = adminMover
                let res = await staging.commit(txnID: txn, store: store, removeRoot: { url in await mover.remove(url) })
                if res.deleted > 0 {
                    for hid in historyIDs {
                        try? await store.finalizeCleanupRetry(historyID: hid, addedBytes: res.bytes,
                                                              completed: res.failed.isEmpty)
                    }
                }
            }
        }
    }

    private func generateVerdict(_ t: RemovalTarget, probe: ResidueItem, app: AppRecord?,
                                 context: inout GuardContext) -> GuardVerdict {
        let guardrail = CrashGuard(rules: rules)
        var item = probe
        item.guardVerdict = .allowed
        if t.requiresAuthorization && !context.deepCleanEnabled && t.category != .systemExtensions {
            return .denied(.needsAuthorization)
        }
        let verdict = guardrail.verdict(for: item, app: app, context: context)
        // For user-level runtime registration entries, skip path validation failure if they are system scoped.
        return verdict
    }

    private func encodeDetail(_ report: UninstallReport) -> String? {
        var payload = HistoryDetailPayload()
        payload.outcomes = report.outcomes.map { .init(label: $0.label, action: $0.action.rawValue, path: $0.targetPath, result: $0.result.rawValue, detail: $0.detail) }
        payload.blocked = report.blocked.map { .init(name: $0.name, path: $0.path, reason: $0.reason.rawValue, detail: $0.detail) }
        payload.pendingReboot = report.verification.pendingReboot
        payload.manualOnly = report.verification.manualOnly
        payload.notes = report.notes + (report.circuitTrigger.map { ["trigger:\($0.kind.rawValue):\($0.detail)"] } ?? [])
        let skippedSys = report.outcomes.filter { $0.result == .skippedNoAuth }
        if !skippedSys.isEmpty {
            payload.systemConfigs = skippedSys.map { o in
                let cfg = SystemConfigInspector.describe(path: o.targetPath, label: o.label, action: o.action.rawValue)
                return .init(label: cfg.label, path: cfg.path, programArguments: cfg.programArguments,
                             bundleID: cfg.bundleID, teamID: cfg.teamID, action: cfg.action)
            }
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let data = try? enc.encode(payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

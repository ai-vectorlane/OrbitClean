import Foundation
import SwiftUI
import AppKit
import UniformTypeIdentifiers
import OrbitKit
import OrbitCore

public enum NavPage: String, CaseIterable {
    case dashboard, uninstall, files, orphans, history, settings
}

public enum AppFilter: String, CaseIterable {
    case all, unused, largest
}

public enum FileViewMode: String {
    case treemap, list
}

public enum StepState: Equatable {
    case pending, running, done, failed
}

public struct ExecStep: Identifiable, Equatable {
    public let id: String
    public var titleKey: String
    public var state: StepState
}

public struct ResultContext {
    public var kind: ScanKind
    public var appName: String?
    public var itemTitle: String
}

public enum ActiveSheet: Identifiable {
    case confirmUninstall
    case confirmFiles
    case confirmOrphans
    case result(UninstallReport, ResultContext)
    case paywall
    case activation
    case licensedInfo
    case whitelist
    case legal
    case interrupted(txnID: String, count: Int)

    public var id: String {
        switch self {
        case .confirmUninstall: return "confirmUninstall"
        case .confirmFiles: return "confirmFiles"
        case .confirmOrphans: return "confirmOrphans"
        case .result: return "result"
        case .paywall: return "paywall"
        case .activation: return "activation"
        case .licensedInfo: return "licensedInfo"
        case .whitelist: return "whitelist"
        case .legal: return "legal"
        case .interrupted: return "interrupted"
        }
    }
}

public struct ToastMessage: Identifiable, Equatable {
    public let id = UUID()
    public let text: String
}

/// Requests a graceful quit first (≤5 s) and only force-quits after the user explicitly allows it.
@MainActor
public enum AppQuitter {
    /// Running processes owned by the app: the main bundle plus embedded/helper apps
    /// (e.g. `com.vendor.app.healthagent`) and engines launched from the app's
    /// Application Support folder. Helper processes keep running in the background even
    /// after the main bundle is deleted, unless they are terminated explicitly.
    /// Pure self-check so it can be regression-tested without touching real processes.
    nonisolated public static func isSelfProcess(pid: pid_t, bundleID: String?, bundlePath: String?) -> Bool {
        if pid == ProcessInfo.processInfo.processIdentifier { return true }
        if let bid = bundleID {
            if bid == "cn.orbitclean.app" { return true }
            if let own = Bundle.main.bundleIdentifier, !own.isEmpty, bid == own { return true }
        }
        if let p = bundlePath {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            if std == Bundle.main.bundleURL.standardizedFileURL.path { return true }
            if std == "/Applications/OrbitClean.app" || std.hasPrefix("/Applications/OrbitClean.app/") { return true }
        }
        return false
    }

    /// OrbitClean must never terminate itself. If an orphan entry happens to match our own
    /// bundle ID or data path, skipping it prevents the whole app from quitting mid-delete.
    static func isOwnProcess(_ ra: NSRunningApplication) -> Bool {
        isSelfProcess(pid: ra.processIdentifier, bundleID: ra.bundleIdentifier,
                      bundlePath: ra.bundleURL?.standardizedFileURL.path)
    }

    static func relatedApps(bundleID appBundleID: String?, bundlePath: String?, extraBundleIDs: [String] = []) -> [NSRunningApplication] {
        let appPath = bundlePath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let bid = appBundleID?.lowercased()
        let extra = extraBundleIDs.map { $0.lowercased() }.filter { !$0.isEmpty }
        return NSWorkspace.shared.runningApplications.filter { ra in
            if isOwnProcess(ra) { return false }
            if let raBid = ra.bundleIdentifier?.lowercased(), !raBid.isEmpty {
                if let bid, !bid.isEmpty, raBid == bid || raBid.hasPrefix(bid + ".") { return true }
                if extra.contains(where: { raBid == $0 || raBid.hasPrefix($0 + ".") }) { return true }
            }
            guard let path = ra.bundleURL?.standardizedFileURL.path else { return false }
            let normalizedPath = path.replacingOccurrences(of: " (restored)", with: "")
            if let appPath, normalizedPath == appPath || normalizedPath.hasPrefix(appPath + "/") { return true }
            if let bid, !bid.isEmpty {
                let lower = normalizedPath.lowercased()
                if lower.contains("/application support/\(bid)/") || lower.contains("/application support/\(bid) (restored)/")
                    || lower.contains("/library/caches/\(bid)/") {
                    return true
                }
            }
            return false
        }
    }

    private static func runningApps(_ app: AppRecord) -> [NSRunningApplication] {
        relatedApps(bundleID: app.bundleID, bundlePath: app.bundleURL.path)
    }

    public static func isRunning(_ app: AppRecord) -> Bool {
        !runningApps(app).isEmpty
    }

    /// Sends the normal quit request and waits up to 5 seconds. Never force-kills.
    public static func quitGracefully(_ app: AppRecord) async -> Bool {
        let running = runningApps(app)
        guard !running.isEmpty else { return true }
        for r in running { r.terminate() }
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if running.allSatisfy({ $0.isTerminated }) { return true }
        }
        return false
    }

    /// Only called after the user explicitly confirmed a force quit.
    public static func forceQuit(_ app: AppRecord) async -> Bool {
        let running = runningApps(app)
        guard !running.isEmpty else { return true }
        for r in running { r.forceTerminate() }
        for _ in 0..<15 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if running.allSatisfy({ $0.isTerminated }) { return true }
        }
        return false
    }

    /// Gracefully stop helper processes associated with orphan residues before deleting them.
    public static func quitRelated(bundleIDs: [String], paths: [String]) async {
        let bids = bundleIDs.filter { !$0.isEmpty }
        let running = NSWorkspace.shared.runningApplications.filter { ra in
            if isOwnProcess(ra) { return false }
            if let raBid = ra.bundleIdentifier?.lowercased(), !raBid.isEmpty,
               bids.contains(where: { let b = $0.lowercased(); return raBid == b || raBid.hasPrefix(b + ".") }) {
                return true
            }
            guard let path = ra.bundleURL?.standardizedFileURL.path else { return false }
            let normalized = path.replacingOccurrences(of: " (restored)", with: "")
            return paths.contains { p in
                let np = p.replacingOccurrences(of: " (restored)", with: "")
                return normalized == np || normalized.hasPrefix(np + "/")
            }
        }
        guard !running.isEmpty else { return }
        for r in running { r.terminate() }
        for _ in 0..<25 {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if running.allSatisfy({ $0.isTerminated }) { return }
        }
        for r in running where !r.isTerminated { r.forceTerminate() }
    }
}

public enum AppSort: String, CaseIterable, Sendable {
    case size, name, lastUsed, installed
}

public enum FileSort: String, CaseIterable, Sendable {
    case size, modified, name, kind
}

@MainActor
@Observable
public final class AppModel {
    // MARK: Dependencies
    public let rules: RulePack?
    public let settings: SettingsStore
    public let engine: OrbitEngine?

    // MARK: Navigation
    public var nav: NavPage = .dashboard
    public var globalQuery: String = ""

    // MARK: License & history
    public var license: LicenseSnapshot
    public var history: [HistoryRecord] = []
    public var pendingInterruptions: [(txnID: String, count: Int)] = []

    // MARK: Dashboard / apps
    public var apps: [AppRecord] = []
    public var index: ResidueIndex?
    public var appsLoaded = false
    public var appUnreadable: [String] = []
    public var dashboardScanning = false
    public var dashPhaseKey = ""
    public var dashInspected = 0
    public var dashFoundApps = 0
    public var dashProgress = 0.0
    public var disk: DiskOverview?
    public var lastAnalysisAt: Date?

    // MARK: Uninstall
    public var appFilter: AppFilter = .all
    public var appSort: AppSort = .size
    public var appQuery = ""
    public var selectedAppID: String?
    public var plan: RemovalPlan?
    public var planLoading = false
    public var collapsedGroups: Set<FileCategory> = []

    // MARK: Large files
    public var files: [LargeFile] = []
    public var filesLoaded = false
    public var filesScanning = false
    public var filesScannedCount = 0
    public var filesElapsed: TimeInterval = 0
    public var filesUnreadable: [String] = []
    public var activeTypes: Set<FileKind> = []
    public var fileSort: FileSort = .size
    public var fileView: FileViewMode = .treemap
    public var selectedFileIDs: Set<String> = []
    public var filesProgressScanned = 0
    public var filesProgressFound = 0

    // MARK: Orphans
    public var orphans: [OrphanItem] = []
    public var orphansLoaded = false
    public var orphanHighOnly = false

    // MARK: Execution / UI
    public var sheet: ActiveSheet?
    public var executing = false
    public var execStage: ExecutionStage = .gate
    public var execMessage = ""
    public var execTargetName: String?
    public var execTitle = ""
    public var execSteps: [ExecStep] = []
    public var toast: ToastMessage?
    public var pendingForceQuitApp: String?
    @ObservationIgnored private var forceQuitContinuation: CheckedContinuation<Bool, Never>?
    /// Non-nil while waiting for the user's decision after a permission-denied staging item.
    public var pendingFDAPrompt: Int?
    @ObservationIgnored private var fdaContinuation: CheckedContinuation<PermissionDecision, Never>?
    @ObservationIgnored private var fdaPollTask: Task<Void, Never>?
    public var residualRecheckApp: String?
    public var residualRecheckItems: [OrphanItem] = []
    public var trialBannerDismissed = false
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var planTask: Task<Void, Never>?
    @ObservationIgnored public var filesTask: Task<Void, Never>?
    @ObservationIgnored private var analysisTask: Task<Void, Never>?
    @ObservationIgnored private var initialized = false

    public static let thresholdOptions: [Int64] = [50 * 1_048_576, 100 * 1_048_576, 500 * 1_048_576, 1024 * 1_048_576]

    public init() {
        let loadedRules = try? RulePackLoader.load()
        self.rules = loadedRules
        self.settings = SettingsStore(rulePack: loadedRules)
        var createdEngine: OrbitEngine?
        if let r = loadedRules {
            createdEngine = try? OrbitEngine(rules: r)
        }
        self.engine = createdEngine
        let now = Date()
        self.license = LicenseSnapshot(state: .trial(remainingDays: 15, expiresAt: now.addingTimeInterval(15 * 86400)),
                                       firstLaunchAt: now, expiresAt: now.addingTimeInterval(15 * 86400),
                                       maxSeenAt: now, deviceID: "", clockAnomaly: false)
        self.disk = nil
    }

    // MARK: - Localization helpers

    public var lang: AppLanguage { settings.language }
    public func t(_ key: String) -> String { L10n.t(key, settings.language) }
    public func tf(_ key: String, _ args: CVarArg...) -> String {
        String(format: L10n.t(key, settings.language), locale: Locale(identifier: settings.language == .zh ? "zh_CN" : "en_US"), arguments: args)
    }

    public func palette(for scheme: ColorScheme) -> OrbitPalette {
        switch settings.appearance {
        case .dark: return .dark
        case .light: return .light
        case .system: return scheme == .dark ? .dark : .light
        }
    }

    // MARK: - Bootstrap

    public func bootstrap() async {
        guard !initialized else { return }
        initialized = true
        Self.trace("bootstrap path=\(Bundle.main.bundlePath) fda=\(hasFullDiskAccess)")
        guard let engine else {
            showToast(t("toast.scanFailed"))
            return
        }
        license = await engine.licenseSnapshot()
        await engine.finishCommittedCleanup()
        pendingInterruptions = await engine.pendingInterruptions()
        history = await engine.history()
        refreshDisk()
        if let first = pendingInterruptions.first {
            sheet = .interrupted(txnID: first.txnID, count: first.count)
        }
        if ProcessInfo.processInfo.environment["ORBITCLEAN_NO_SCAN"] == "1" {
            applyDebugHooks()
            return
        }
        startAnalysis(auto: true)
    }

    nonisolated static func trace(_ msg: String) {
        guard ProcessInfo.processInfo.environment["ORBITCLEAN_TRACE"] == "1" else { return }
        let line = "\(Date().timeIntervalSince1970): \(msg)\n"
        if let h = FileHandle(forWritingAtPath: "/tmp/orbit_trace.log") {
            h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); h.closeFile()
        } else { try? line.write(toFile: "/tmp/orbit_trace.log", atomically: true, encoding: .utf8) }
    }

    // MARK: - Toast

    public func showToast(_ text: String) {
        toastTask?.cancel()
        toast = ToastMessage(text: text)
        let current = toast?.id
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if self?.toast?.id == current { self?.toast = nil }
            }
        }
    }

    // MARK: - Policy helper

    public func makePolicy(extraRoots: [String] = []) -> SafetyPolicy? {
        guard let engine else { return nil }
        return engine.makePolicy(whitelist: settings.whitelist, extraRoots: extraRoots)
    }

    // MARK: - Full analysis

    public func startAnalysis(auto: Bool = false) {
        guard engine != nil else { return }
        if dashboardScanning {
            analysisTask?.cancel()
            Self.trace("cancel requested")
            return
        }
        analysisTask?.cancel()
        analysisTask = Task { [weak self] in
            await self?.analyzeAll(auto: auto)
        }
    }

    public func cancelAnalysis() {
        analysisTask?.cancel()
        Self.trace("cancel requested")
    }

    private func finishCancelledAnalysis() {
        dashboardScanning = false
        dashPhaseKey = "dash.phaseDone"
        dashProgress = 0
        Self.trace("analysis cancelled")
        showToast(t("toast.analysisCancelled"))
    }

    public func analyzeAll(auto: Bool = false) async {
        guard let engine, !dashboardScanning else { return }
        dashboardScanning = true
        dashPhaseKey = "dash.phaseApps"
        dashInspected = 0
        dashFoundApps = 0
        dashProgress = 0.05

        Self.trace("analyzeAll begin")
        let result = await engine.scanApps { [weak self] prog in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if prog.phase.hasPrefix("index:") {
                    self.dashPhaseKey = "dash.phaseIndex"
                    self.dashProgress = 0.35
                } else {
                    self.dashPhaseKey = "dash.phaseApps"
                    self.dashInspected = prog.inspected
                    self.dashFoundApps = prog.found
                    self.dashProgress = 0.1 + min(0.25, Double(prog.inspected) * 0.01)
                }
            }
        }
        if Task.isCancelled {
            finishCancelledAnalysis()
            return
        }
        apps = result.apps
        index = result.index
        appUnreadable = result.index.unreadableRoots
        appsLoaded = true
        dashProgress = 0.55
        Self.trace("scanApps done apps=\(result.apps.count)")

        // FR-DASH-02 order: app inventory + deep index → orphan residue → large files.
        dashPhaseKey = "dash.phaseOrphans"
        let policy = makePolicy() ?? SafetyPolicy(rules: rules ?? emptyRules())
        let foundOrphans = await engine.scanOrphans(installed: apps, index: result.index, policy: policy,
                                                    deepCleanEnabled: settings.deepCleanEnabled)
        Self.trace("orphans done \(foundOrphans.count) cancelled=\(Task.isCancelled)")
        if Task.isCancelled {
            finishCancelledAnalysis()
            return
        }
        orphans = foundOrphans
        orphansLoaded = true
        dashProgress = 0.68

        // Large files (scan at the lowest common threshold so changing the threshold filters instantly).
        dashPhaseKey = "dash.phaseFiles"
        await refreshFiles(showToast: false, updatePhase: false)
        Self.trace("refreshFiles returned files=\(files.count) scanned=\(filesScannedCount) scanning=\(filesScanning) cancelled=\(Task.isCancelled)")
        if Task.isCancelled {
            finishCancelledAnalysis()
            return
        }
        dashProgress = 1.0
        dashPhaseKey = "dash.phaseDone"
        lastAnalysisAt = Date()
        dashboardScanning = false
        refreshDisk()
        history = await engine.history()

        if let sel = selectedAppID, let app = apps.first(where: { $0.id == sel }) {
            loadPlan(for: app)
        } else if let first = apps.first(where: { !$0.isProtected }) {
            selectApp(first.id)
        }
        if auto {
            // gently inform once the first automatic analysis completes
            showToast(t("dash.analysisDone") + " · " + tf("dash.analysisDoneSub", reclaimableText))
        }
        applyDebugHooks()
    }

    /// Development-only hooks driven by environment variables (used for automated screenshots and QA):
    /// ORBITCLEAN_NAV=<dashboard|uninstall|files|orphans|history|settings>
    /// ORBITCLEAN_SHEET=<paywall|activation|licensedInfo|whitelist|confirmUninstall|confirmFiles|confirmOrphans|resultSuccess|resultRollback>
    /// ORBITCLEAN_LANG=<zh|en> ORBITCLEAN_APPEARANCE=<dark|light|system>
    /// ORBITCLEAN_RESULT_ONLY=1 keeps the result sheet without scanning.
    private func applyDebugHooks() {
        let env = ProcessInfo.processInfo.environment
        if let l = env["ORBITCLEAN_LANG"], let lang = AppLanguage(rawValue: l) { settings.language = lang }
        if let a = env["ORBITCLEAN_APPEARANCE"], let ap = AppAppearance(rawValue: a) { settings.appearance = ap }
        if let p = env["ORBITCLEAN_NAV"], let page = NavPage(rawValue: p) { nav = page }
        switch env["ORBITCLEAN_SHEET"] {
        case "paywall": sheet = .paywall
        case "activation": sheet = .activation
        case "licensedInfo": sheet = .licensedInfo
        case "whitelist": sheet = .whitelist
        case "legal": sheet = .legal
        case "confirmUninstall":
            if plan != nil { sheet = .confirmUninstall }
            else {
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    guard let self else { return }
                    if let app = self.selectedApp ?? self.apps.first(where: { !$0.isProtected }) {
                        self.loadPlan(for: app)
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                    if self.plan != nil { self.sheet = .confirmUninstall }
                }
            }
        case "confirmFiles":
            if let first = files.first(where: { $0.isSelectable }) { selectedFileIDs.insert(first.id) }
            if !selectedFiles.isEmpty { sheet = .confirmFiles }
        case "confirmOrphans":
            selectHighConfidenceOrphans()
            if !selectedOrphans.isEmpty { sheet = .confirmOrphans }
        case "resultSuccess":
            var r = UninstallReport()
            r.freedBytes = 7_300_000_000
            r.deletedFileCount = 12
            r.unboundRegistrationCount = 3
            r.status = .committed
            sheet = .result(r, ResultContext(kind: .uninstall, appName: "Demo", itemTitle: "Demo App"))
        case "resultRollback":
            var r = UninstallReport()
            r.status = .rolledBack
            r.healthPassed = false
            r.circuitTrigger = CircuitTrigger(kind: .healthAnomaly, detail: "Health sentinel detected Finder not responding after staging 4 items")
            var rb = RollbackReport()
            rb.restoredCount = 4
            rb.failedCount = 0
            r.rollback = rb
            r.blocked = [BlockedItem(name: "libdemo.dylib", path: "/usr/local/lib/libdemo.dylib", reason: .sharedOwnership, detail: nil)]
            r.notes = ["Transaction rolled back before commit; staging area is empty."]
            r.outcomes = [
                RuntimeActionOutcome(label: "com.demo.helper", action: .bootoutGui,
                                     targetPath: "/Library/LaunchAgents/com.demo.helper.plist", result: .done),
                RuntimeActionOutcome(label: "com.demo.agent", action: .bootoutGui,
                                     targetPath: "/Library/LaunchAgents/com.demo.agent.plist", result: .skipped)
            ]
            sheet = .result(r, ResultContext(kind: .uninstall, appName: "Demo", itemTitle: "Demo App"))
        case "interrupted":
            sheet = .interrupted(txnID: "00000000-0000-0000-0000-000000000000", count: 3)
        case "fdaPrompt":
            beginExecution(title: "孤立残留 · 5 项", isUninstall: false)
            pendingFDAPrompt = 0
        case "fdaPromptRetry":
            beginExecution(title: "孤立残留 · 5 项", isUninstall: false)
            pendingFDAPrompt = 1
        default: break
        }
        if env["ORBITCLEAN_SEED_HISTORY"] == "1" {
            Task { [weak self] in
                guard let self, let engine = self.engine else { return }
                if !self.history.contains(where: { $0.targetName == "AeroSaver" }) {
                    let h1 = HistoryRecord(kind: .uninstall, targetName: "AeroSaver", bundleID: "com.aero.saver",
                                           freedBytes: 1_860_000_000, itemCount: 9,
                                           createdAt: Date().addingTimeInterval(-3600 * 5), status: .committed)
                    let h2 = HistoryRecord(kind: .largeFile, targetName: "old_xcode.dmg", freedBytes: 0, itemCount: 3,
                                           createdAt: Date().addingTimeInterval(-86400 * 2), status: .rolledBack,
                                           rollbackReason: "healthAnomaly", rollbackRestored: 1)
                    _ = try? await engine.store.insertHistory(h1)
                    _ = try? await engine.store.insertHistory(h2)
                }
                self.history = await engine.history()
            }
        }
    }

    private func emptyRules() -> RulePack {
        if let r = rules { return r }
        return RulePack(libraryPaths: [], pluginHosts: [], protectedPaths: [], sharedHostPaths: [], weights: [:],
                        typeMap: [:], protectedBundleIDs: ["com.apple."], defaultScanRoots: [], systemAppNames: [], version: "0")
    }

    public func refreshDisk() {
        let bytes = apps.filter { !$0.isProtected }.reduce(Int64(0)) { $0 + $1.bundleSize }
        Task { [weak self] in
            let ov = await Task.detached(priority: .utility) { DiskInfoProvider.overview(appsBytes: bytes) }.value
            self?.disk = ov
        }
    }

    // MARK: - Derived dashboard values

    public var reclaimableBytes: Int64 {
        let appResidue = apps.filter { !$0.isProtected }.reduce(Int64(0)) { $0 + $1.residueSize }
        let orphanBytes = orphans.filter { o in
            if case .denied = o.guardVerdict { return false }
            return !o.requiresAuthorization
        }.reduce(Int64(0)) { $0 + $1.size }
        return appResidue + orphanBytes
    }
    public var reclaimableText: String {
        let b = reclaimableBytes
        return b == 0 ? "0 GB" : ByteFormat.size(b)
    }
    public var visibleFiles: [LargeFile] {
        let filtered = files.filter { f in
            f.size >= settings.thresholdBytes && (activeTypes.isEmpty || activeTypes.contains(f.kind))
        }
        switch fileSort {
        case .size:
            return filtered.sorted { $0.size > $1.size }
        case .modified:
            return filtered.sorted { ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast) }
        case .name:
            return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .kind:
            return filtered.sorted {
                if $0.kind != $1.kind { return $0.kind.rawValue < $1.kind.rawValue }
                return $0.size > $1.size
            }
        }
    }
    public var visibleFilesBytes: Int64 { visibleFiles.reduce(0) { $0 + $1.size } }
    public var selectedFiles: [LargeFile] {
        files.filter { selectedFileIDs.contains($0.id) && $0.isSelectable }
    }
    public var selectedFilesBytes: Int64 { selectedFiles.reduce(0) { $0 + $1.size } }
    public var visibleOrphans: [OrphanItem] {
        orphanHighOnly ? orphans.filter { $0.confidence == .high } : orphans
    }
    public var orphansTotalBytes: Int64 {
        orphans.filter { if case .denied = $0.guardVerdict { return false }; return true }.reduce(0) { $0 + $1.size }
    }
    public var selectedOrphans: [OrphanItem] { orphans.filter { $0.isSelected && !$0.isDenied } }
    public var selectedOrphansBytes: Int64 { selectedOrphans.reduce(0) { $0 + $1.size } }

    // MARK: - Full Disk Access scope

    /// User-level locations that macOS protects behind Full Disk Access for modification.
    private static let fdaProtectedSubpaths: [String] = [
        "Library/Containers", "Library/Group Containers", "Library/Safari", "Library/Mail",
        "Library/Messages", "Library/Cookies", "Library/Calendars", "Library/Contacts",
        "Library/Reminders", "Library/Application Support/com.apple.TCC",
        "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
        "Library/Metadata/CoreSpotlight"
    ]

    public func pathNeedsFullDiskAccess(_ url: URL) -> Bool {
        if hasFullDiskAccess { return false }
        let home = NSHomeDirectory()
        let p = url.standardizedFileURL.path
        for rel in Self.fdaProtectedSubpaths {
            let root = home + "/" + rel
            if p == root || p.hasPrefix(root + "/") { return true }
        }
        return false
    }

    public var selectedOrphansNeedingFDA: Int { selectedOrphans.filter { pathNeedsFullDiskAccess($0.url) }.count }
    public var selectedFilesNeedingFDA: Int { selectedFiles.filter { pathNeedsFullDiskAccess($0.url) }.count }
    public var selectedPlanItemsNeedingFDA: Int {
        guard let plan else { return 0 }
        return plan.items.filter {
            $0.isSelected && !$0.isDenied && !$0.isRegistrationOnly && pathNeedsFullDiskAccess($0.url)
        }.count
    }
    public var appCleanableCount: Int { apps.filter { !$0.isProtected && $0.totalSize > 0 }.count }
    public var appResidueBytes: Int64 { apps.filter { !$0.isProtected }.reduce(0) { $0 + $1.residueSize } }
    public var canExecute: Bool { license.state.canExecute }

    public var filteredApps: [AppRecord] {
        // Keep OrbitClean in `apps` so its own data is never treated as an orphan or residue,
        // but never show it in the uninstall list (it cannot uninstall itself).
        let selfPath = Bundle.main.bundleURL.standardizedFileURL.path
        let selfBundleID = Bundle.main.bundleIdentifier
        var list = apps.filter { app in
            if app.bundleURL.standardizedFileURL.path == selfPath { return false }
            if let sid = selfBundleID, app.bundleID == sid { return false }
            return true
        }
        switch appFilter {
        case .all: break
        case .unused:
            let cutoff = Date().addingTimeInterval(-90 * 86400)
            list = list.filter { app in
                guard !app.isProtected else { return false }
                guard let last = app.lastUsed else { return false }
                return last < cutoff
            }
        case .largest:
            list = list.filter { !$0.isProtected }.sorted { $0.totalSize > $1.totalSize }
            list = Array(list.prefix(10))
        }
        let q = appQuery.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            list = list.filter { ($0.displayName.lowercased().contains(q)) || (($0.bundleID ?? "").lowercased().contains(q)) }
        }
        if appFilter == .largest { return list }
        switch appSort {
        case .size:
            list.sort { $0.totalSize > $1.totalSize }
        case .name:
            list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .lastUsed:
            list.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        case .installed:
            list.sort { ($0.installedAt ?? .distantPast) > ($1.installedAt ?? .distantPast) }
        }
        return list
    }

    public var selectedApp: AppRecord? {
        guard let id = selectedAppID else { return nil }
        return apps.first { $0.id == id }
    }

    public var hasFullDiskAccess: Bool {
        let tcc = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
        if FileManager.default.fileExists(atPath: tcc) {
            return FileManager.default.isReadableFile(atPath: tcc)
        }
        return true
    }

    // MARK: - App selection / plan

    public func selectApp(_ id: String) {
        guard let app = apps.first(where: { $0.id == id }) else { return }
        if app.isProtected {
            showToast("\(app.displayName) · \(t("uninstall.lockedHint"))")
            return
        }
        selectedAppID = id
        loadPlan(for: app)
    }

    public func loadPlan(for app: AppRecord) {
        planTask?.cancel()
        guard let engine, let index else { return }
        planLoading = true
        let policy = makePolicy() ?? SafetyPolicy(rules: emptyRules())
        let installed = apps
        let appID = app.id
        planTask = Task { [weak self] in
            let result = await engine.plan(for: app, installed: installed, index: index, policy: policy,
                                           deepCleanEnabled: self?.settings.deepCleanEnabled ?? true)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.selectedAppID == appID else { return }
                self.plan = result.plan
                self.planLoading = false
                self.collapsedGroups = []
            }
        }
    }

    public func togglePlanItem(_ id: UUID) {
        guard var p = plan, let idx = p.items.firstIndex(where: { $0.id == id }) else { return }
        let item = p.items[idx]
        if item.isMandatory { return }
        if item.isDenied {
            if case .denied(let r) = item.guardVerdict {
                showToast(tf("uninstall.deniedToast", guardReasonText(r)))
            }
            return
        }
        if item.isShared {
            showToast(tf("uninstall.sharedToast", t("guard.sharedOwnership")))
            return
        }
        p.items[idx].isSelected.toggle()
        plan = p
    }

    public func guardReasonText(_ r: GuardReason) -> String {
        if r == .inUseBySystem { return L10n.guardReason(r, lang) }
        return L10n.guardReason(r, lang)
    }

    public func toggleGroup(_ category: FileCategory) {
        if collapsedGroups.contains(category) { collapsedGroups.remove(category) }
        else { collapsedGroups.insert(category) }
    }

    // MARK: - Uninstall request & execution

    public func requestUninstall() {
        guard let plan else { return }
        if !license.state.canExecute { sheet = .paywall; return }
        if plan.selectedItems.isEmpty { showToast(t("toast.noSelection")); return }
        sheet = .confirmUninstall
    }

    public func confirmUninstallAndRun() {
        guard let plan, let engine, let index else { return }
        let app = plan.app
        if !license.state.canExecute { sheet = .paywall; return }
        let selected = plan.selectedItems
        let installed = apps
        let policy = makePolicy() ?? SafetyPolicy(rules: emptyRules())
        let disabled = !settings.deepCleanEnabled
        sheet = nil
        beginExecution(title: app.displayName, isUninstall: true)
        Task { [weak self] in
            do {
                let report = try await engine.executeUninstall(
                    app: app, selected: selected, planScoped: [], index: index, installed: installed,
                    policy: policy, deepCleanEnabled: !disabled,
                    quitApp: { [weak self] app in
                        guard let self else { return false }
                        return await self.quitForExecution(app)
                    },
                    onPermissionDenied: { [weak self] retryCount in
                        guard let self else { return .skip }
                        return await self.awaitFullDiskAccess(retryCount: retryCount)
                    },
                    onUpdate: { [weak self] update in
                        Task { @MainActor [weak self] in self?.applyExecUpdate(update) }
                    })
                await MainActor.run { [weak self] in
                    self?.finishUninstall(report, app: app)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.executing = false
                    if case EngineError.licenseExpired = error {
                        self?.sheet = .paywall
                        self?.showToast(self?.t("toast.licenseExpired") ?? "")
                    } else {
                        self?.showToast(error.localizedDescription)
                    }
                }
            }
        }
    }

    private func finishUninstall(_ report: UninstallReport, app: AppRecord) {
        executing = false
        residualRecheckApp = nil
        residualRecheckItems = []
        let ctx = ResultContext(kind: .uninstall, appName: app.displayName, itemTitle: app.displayName)
        sheet = .result(report, ctx)
        Task { [weak self] in
            guard let self, let engine = self.engine else { return }
            if report.status != .rolledBack && !report.aborted {
                self.apps.removeAll { $0.id == app.id }
                self.plan = nil
                self.selectedAppID = nil
                if let next = self.apps.first(where: { !$0.isProtected }) {
                    self.selectApp(next.id)
                }
                self.refreshDisk()
                // Post-uninstall residue self-check (FR-UNINST-17): reuses the same matcher as the first scan.
                if let idx = self.index {
                    let policy = self.makePolicy() ?? SafetyPolicy(rules: self.emptyRules())
                    let re = await engine.plan(for: app, installed: self.apps, index: idx, policy: policy,
                                               deepCleanEnabled: self.settings.deepCleanEnabled)
                    let fm = FileManager.default
                    let left = re.plan.items.filter { item in
                        item.confidence == .high && !item.isShared && !item.isProtected && !item.isDenied
                            && !item.isRegistrationOnly && fm.fileExists(atPath: item.url.path)
                    }
                    self.residualRecheckApp = app.displayName
                    if !left.isEmpty {
                        let mapped = left.map { i in
                            OrphanItem(url: i.url, name: i.url.lastPathComponent, inferredAppName: app.displayName,
                                       ownerBundleID: app.bundleID, category: i.category, size: i.size,
                                       modifiedAt: i.modifiedAt, confidence: i.confidence, launchLabel: i.launchLabel,
                                       runtimeAction: i.runtimeAction, requiresAuthorization: i.requiresAuthorization,
                                       guardVerdict: i.guardVerdict, isRegistrationOnly: i.isRegistrationOnly,
                                       isSelected: false, note: "recheck")
                        }
                        self.residualRecheckItems = mapped
                        for m in mapped where !self.orphans.contains(where: { $0.url.path == m.url.path }) {
                            self.orphans.append(m)
                        }
                    }
                }
            } else {
                // rolled back / aborted: offer a fresh plan behind the sheet
                if let current = self.apps.first(where: { $0.id == app.id }) {
                    if self.plan != nil { self.loadPlan(for: current) }
                }
            }
            self.history = await engine.history()
        }
    }

    public func dismissResult(action: String) {
        sheet = nil
        switch action {
        case "history":
            nav = .history
        case "replan":
            if let app = selectedApp { loadPlan(for: app) }
        case "residual":
            let paths = Set(residualRecheckItems.map { $0.url.path })
            for i in orphans.indices where paths.contains(orphans[i].url.path) && !orphans[i].isDenied {
                orphans[i].isSelected = true
            }
            orphanHighOnly = false
            nav = .orphans
        default:
            break
        }
    }

    // MARK: - Force-quit prompt (FR-UNINST-12)

    /// Graceful quit first; if the app is still running after 5 s, ask the user whether to force quit.
    /// Returns false when the user declines, which aborts the transaction without deleting anything.
    public func quitForExecution(_ app: AppRecord) async -> Bool {
        if await AppQuitter.quitGracefully(app) { return true }
        guard AppQuitter.isRunning(app) else { return true }
        let allow = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            self.forceQuitContinuation = cont
            self.pendingForceQuitApp = app.displayName
        }
        pendingForceQuitApp = nil
        guard allow else { return false }
        return await AppQuitter.forceQuit(app)
    }

    public func respondForceQuit(_ allow: Bool) {
        pendingForceQuitApp = nil
        let cont = forceQuitContinuation
        forceQuitContinuation = nil
        cont?.resume(returning: allow)
    }

    // MARK: - Full Disk Access prompt (FR-SCAN-02 / permission-denied recovery)

    /// Suspends the running transaction until the user grants access and retries, or chooses to skip.
    public func awaitFullDiskAccess(retryCount: Int) async -> PermissionDecision {
        let decision = await withCheckedContinuation { (cont: CheckedContinuation<PermissionDecision, Never>) in
            self.fdaContinuation = cont
            self.pendingFDAPrompt = retryCount
            self.startFDAPoll()
        }
        fdaPollTask?.cancel()
        fdaPollTask = nil
        pendingFDAPrompt = nil
        return decision
    }

    /// While the permission prompt is visible, watch for the manual authorization to become
    /// effective; once it does, resume automatically so the cleanup continues without another click.
    private func startFDAPoll() {
        fdaPollTask?.cancel()
        fdaPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 800_000_000)
                guard let self, !Task.isCancelled, self.pendingFDAPrompt != nil else { return }
                if self.hasFullDiskAccess {
                    self.respondPermissionPrompt(.retry)
                    return
                }
            }
        }
    }

    public func respondPermissionPrompt(_ decision: PermissionDecision) {
        pendingFDAPrompt = nil
        fdaPollTask?.cancel()
        fdaPollTask = nil
        let cont = fdaContinuation
        fdaContinuation = nil
        cont?.resume(returning: decision)
    }

    public func openFullDiskAccessFromPrompt() {
        openSystemSettingsFullDiskAccess()
    }

    public func openAppManagementSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Reveals the running app bundle in Finder so the user can drag it into the Full Disk Access list.
    public func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    // MARK: - Execution state

    private func beginExecution(title: String, isUninstall: Bool) {
        executing = true
        execTitle = title
        execStage = .gate
        execMessage = ""
        execTargetName = nil
        execSteps = [
            ExecStep(id: "quit", titleKey: isUninstall ? "exec.step.quit" : "exec.preflight", state: .pending),
            ExecStep(id: "unbind", titleKey: "exec.step.unbind", state: .pending),
            ExecStep(id: "stage", titleKey: "exec.step.stage", state: .pending),
            ExecStep(id: "post", titleKey: "exec.step.post", state: .pending),
            ExecStep(id: "verify", titleKey: "exec.step.verify", state: .pending),
            ExecStep(id: "commit", titleKey: "exec.step.commit", state: .pending)
        ]
        if !isUninstall {
            execSteps[0].state = .done
            execSteps[3].state = .done
        }
    }

    private func applyExecUpdate(_ u: ExecutionUpdate) {
        execStage = u.stage
        execMessage = u.message
        if let name = u.targetName { execTargetName = name }
        let map: [ExecutionStage: Int] = [.quitApp: 0, .unbind: 1, .stage: 2, .postActions: 3, .verify: 4, .commit: 5, .done: 5]
        if let idx = map[u.stage] {
            for i in execSteps.indices {
                if i < idx { if execSteps[i].state != .failed { execSteps[i].state = .done } }
                else if i == idx {
                    if u.stage == .done { execSteps[i].state = .done }
                    else if execSteps[i].state != .done { execSteps[i].state = .running }
                }
            }
        }
        if u.stage == .rollback {
            if let i = execSteps.firstIndex(where: { $0.state == .running }) { execSteps[i].state = .failed }
        }
    }

    // MARK: - Large files

    public func refreshFiles(showToast: Bool = true, updatePhase: Bool = true) async {
        guard let engine else { return }
        filesTask?.cancel()
        filesScanning = true
        if updatePhase {
            filesProgressScanned = 0
            filesProgressFound = 0
        }
        let minThr = min(settings.thresholdBytes, 100 * 1_048_576)
        let roots = settings.expandedScanRootURLs()
        let whitelist = settings.whitelist
        let stream = engine.largeFileEvents(roots: roots, threshold: minThr, whitelist: whitelist)
        var result: LargeFileScanResult?
        Self.trace("refreshFiles loop start roots=\(roots.count)")
        for await event in stream {
            if Task.isCancelled { Self.trace("refreshFiles cancelled in loop"); break }
            switch event {
            case .progress(let scanned, let found, _):
                if scanned >= 65536 { Self.trace("progress \(scanned) found \(found)") }
                filesProgressScanned = scanned
                filesProgressFound = found
                filesScannedCount = scanned
            case .finished(let r):
                result = r
            }
        }
        Self.trace("refreshFiles loop end result=\(result != nil)")
        if let r = result {
            files = r.files
            filesScannedCount = r.scannedCount
            filesElapsed = r.elapsed
            filesUnreadable = r.unreadableRoots
            filesLoaded = true
            selectedFileIDs = selectedFileIDs.intersection(Set(r.files.filter { $0.isSelectable }.map { $0.id }))
            if showToast {
                self.showToast(t("toast.filesScanned") + " · " + tf("files.scanSummary", r.scannedCount, r.files.count, r.elapsed))
            }
        }
        filesScanning = false
    }

    public func rescanFiles() {
        filesTask?.cancel()
        Task { [weak self] in await self?.refreshFiles(showToast: true) }
    }

    public func toggleFile(_ id: String) {
        guard let f = files.first(where: { $0.id == id }) else { return }
        if !f.isSelectable {
            if f.tags.contains(.onlyCloud) { showToast(t("files.onlyCloudHint")) }
            else if f.isAppBundle || f.isDeletable == false { showToast(t("files.appBundleTag")) }
            return
        }
        if selectedFileIDs.contains(id) { selectedFileIDs.remove(id) } else { selectedFileIDs.insert(id) }
    }

    public func clearFileSelection() { selectedFileIDs.removeAll() }

    public func toggleType(_ kind: FileKind) {
        if kind == .all { activeTypes.removeAll(); return }
        if activeTypes.contains(kind) { activeTypes.remove(kind) } else { activeTypes.insert(kind) }
    }

    public var thresholdIndex: Int {
        let opts = Self.thresholdOptions
        if let i = opts.firstIndex(of: settings.thresholdBytes) { return i }
        return 1
    }
    public func setThresholdIndex(_ i: Int) {
        let clamped = max(0, min(Self.thresholdOptions.count - 1, i))
        settings.thresholdBytes = Self.thresholdOptions[clamped]
    }
    public var thresholdLabel: String {
        let b = settings.thresholdBytes
        let gb = Int64(1024 * 1_048_576)
        if b >= gb {
            if b % gb == 0 { return "\(b / gb) GB" }
            return String(format: "%.1f GB", Double(b) / Double(gb))
        }
        if b >= 1_048_576 { return "\(b / 1_048_576) MB" }
        return ByteFormat.size(b)
    }

    public func promptCustomThreshold() {
        let alert = NSAlert()
        alert.messageText = t("files.customThresholdTitle")
        alert.informativeText = t("files.customThresholdHint")
        alert.addButton(withTitle: t("common.ok"))
        alert.addButton(withTitle: t("confirm.cancel"))
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        let mb = max(1, Int((Double(settings.thresholdBytes) / 1_048_576).rounded()))
        field.stringValue = "\(mb)"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let raw = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Int(raw), value >= 1, value <= 102400 else {
            showToast(t("files.customThresholdInvalid"))
            return
        }
        settings.thresholdBytes = Int64(value) * 1_048_576
        showToast("\(t("files.threshold")) · \(thresholdLabel)")
    }

    public func addScanRootInteractive() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = t("files.addRoot")
        panel.prompt = t("settings.add")
        if panel.runModal() == .OK, let url = panel.url {
            settings.addScanRoot(url.path)
            showToast(t("toast.rootAdded"))
            rescanFiles()
        }
    }

    public func removeScanRoot(_ raw: String) {
        settings.removeScanRoot(raw)
        showToast(t("toast.rootRemoved"))
        rescanFiles()
    }

    public func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func requestDeleteFiles() {
        if !license.state.canExecute { sheet = .paywall; return }
        if selectedFiles.isEmpty { showToast(t("toast.noSelection")); return }
        sheet = .confirmFiles
    }

    public func confirmDeleteFilesAndRun() {
        guard let engine else { return }
        let selected = selectedFiles
        if !license.state.canExecute { sheet = .paywall; return }
        let targets = selected.map { RemovalTarget(file: $0) }
        let extraRoots = settings.scanRoots
        guard let policy = makePolicy(extraRoots: extraRoots) else { return }
        let title = "\(t("files.title")) · \(selected.count) \(t("history.items"))"
        let request = BatchRemovalRequest(kind: .largeFile, title: title, bundleID: nil, targets: targets,
                                          planScoped: Set(selected.map { $0.url.standardizedFileURL.path }),
                                          deepestClean: settings.deepCleanEnabled)
        let installed = apps
        sheet = nil
        beginExecution(title: title, isUninstall: false)
        Task { [weak self] in
            do {
                let report = try await engine.executeBatch(request, installed: installed, policy: policy, onPermissionDenied: { [weak self] retryCount in
                    guard let self else { return .skip }
                    return await self.awaitFullDiskAccess(retryCount: retryCount)
                }, onUpdate: { [weak self] update in
                    Task { @MainActor [weak self] in self?.applyExecUpdate(update) }
                })
                await MainActor.run { [weak self] in
                    self?.finishBatch(report, ctx: ResultContext(kind: .largeFile, appName: nil, itemTitle: title), removedFileIDs: Set(selected.map { $0.id }))
                }
            } catch {
                await MainActor.run { [weak self] in self?.handleExecError(error) }
            }
        }
    }

    private func finishBatch(_ report: UninstallReport, ctx: ResultContext, removedFileIDs: Set<String>) {
        residualRecheckApp = nil
        residualRecheckItems = []
        executing = false
        if report.status != .rolledBack && !report.aborted {
            files.removeAll { removedFileIDs.contains($0.id) }
            selectedFileIDs.subtract(removedFileIDs)
            if ctx.kind == .orphan {
                orphans.removeAll { o in o.isSelected && report.blocked.allSatisfy { _ in true } && (report.status == .committed || report.status == .partial) && false }
            }
            refreshDisk()
        }
        sheet = .result(report, ctx)
        Task { [weak self] in
            if let engine = self?.engine { self?.history = await engine.history() }
        }
    }

    private func handleExecError(_ error: Error) {
        executing = false
        if case EngineError.licenseExpired = error {
            sheet = .paywall
            showToast(t("toast.licenseExpired"))
        } else {
            showToast(error.localizedDescription)
        }
    }

    // MARK: - Orphans

    public func toggleOrphan(_ id: UUID) {
        guard let idx = orphans.firstIndex(where: { $0.id == id }) else { return }
        if orphans[idx].isRegistrationOnly || orphans[idx].requiresAuthorization {
            if case .conditional = orphans[idx].guardVerdict { /* allowed selection but will be skipped */ }
        }
        if case .denied(let r) = orphans[idx].guardVerdict {
            showToast(tf("uninstall.deniedToast", guardReasonText(r)))
            return
        }
        orphans[idx].isSelected.toggle()
    }

    public func selectLowConfidencePlanItems() {
        guard var p = plan else { return }
        for i in p.items.indices where !p.items[i].isMandatory && p.items[i].category != .application
            && p.items[i].confidence == .low && !p.items[i].isDenied && !p.items[i].isShared {
            p.items[i].isSelected = true
        }
        plan = p
    }

    public func selectAllOrphans() {
        let selectableIDs = Set(visibleOrphans.filter { !$0.isDenied }.map(\.id))
        for i in orphans.indices where selectableIDs.contains(orphans[i].id) {
            orphans[i].isSelected = true
        }
    }

    public func selectHighConfidenceOrphans() {
        for i in orphans.indices where orphans[i].confidence == .high && !orphans[i].isDenied && !orphans[i].requiresAuthorization && !orphans[i].isRegistrationOnly {
            orphans[i].isSelected = true
        }
    }

    public func clearOrphanSelection() {
        for i in orphans.indices { orphans[i].isSelected = false }
    }

    public func requestDeleteOrphans() {
        if !license.state.canExecute { sheet = .paywall; return }
        if selectedOrphans.isEmpty { showToast(t("toast.noSelection")); return }
        sheet = .confirmOrphans
    }

    public func confirmDeleteOrphansAndRun() {
        guard let engine else { return }
        let selected = selectedOrphans
        if !license.state.canExecute { sheet = .paywall; return }
        let targets = selected.map { RemovalTarget(orphan: $0) }
        guard let policy = makePolicy() else { return }
        let title = "\(t("orphans.title")) · \(selected.count) \(t("history.items"))"
        let request = BatchRemovalRequest(kind: .orphan, title: title, bundleID: nil, targets: targets,
                                          planScoped: Set(selected.map { $0.url.standardizedFileURL.path }),
                                          deepestClean: settings.deepCleanEnabled)
        let installed = apps
        let ids = Set(selected.map { $0.id })
        sheet = nil
        beginExecution(title: title, isUninstall: false)
        execSteps[0].titleKey = "exec.preflight"
        Task { [weak self] in
            do {
                // Orphan residues may still belong to running helper agents (e.g. vendor health
                // or wallpaper helpers); stop them before deleting their files.
                await AppQuitter.quitRelated(bundleIDs: selected.compactMap { $0.ownerBundleID },
                                             paths: selected.map { $0.url.path })
                let report = try await engine.executeBatch(request, installed: installed, policy: policy, onPermissionDenied: { [weak self] retryCount in
                    guard let self else { return .skip }
                    return await self.awaitFullDiskAccess(retryCount: retryCount)
                }, onUpdate: { [weak self] update in
                    Task { @MainActor [weak self] in self?.applyExecUpdate(update) }
                })
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.executing = false
                    if report.status != .rolledBack && !report.aborted {
                        self.orphans.removeAll { ids.contains($0.id) }
                    }
                    self.sheet = .result(report, ResultContext(kind: .orphan, appName: nil, itemTitle: title))
                    self.refreshDisk()
                }
                if let engine = self?.engine {
                    let h = await engine.history()
                    await MainActor.run { self?.history = h }
                }
            } catch {
                await MainActor.run { [weak self] in self?.handleExecError(error) }
            }
        }
    }

    // MARK: - History & audit

    public func reloadHistory() async {
        guard let engine else { return }
        history = await engine.history()
    }

    public func clearHistory() {
        guard let engine else { return }
        Task { [weak self] in
            let ok = await engine.clearHistory()
            await MainActor.run {
                if ok { self?.history = []; self?.showToast(self?.t("history.cleared") ?? "") }
                else { self?.showToast(self?.t("history.clearBlocked") ?? "") }
            }
        }
    }

    public func exportAuditInteractive() {
        guard let engine else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "orbitclean-audit.json"
        panel.allowedContentTypes = [.json]
        panel.title = t("history.export")
        let completion: (NSApplication.ModalResponse) -> Void = { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if engine.exportAudit(to: url) {
                    self.showToast(self.tf("toast.auditExported", url.path))
                } else {
                    self.showToast(self.t("toast.auditFailed"))
                }
            }
        }
        if let win = NSApp.keyWindow {
            panel.beginSheetModal(for: win, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    // MARK: - Trial expiry banner (non-blocking, shown once on the expiry day)

    public var trialBannerVisible: Bool {
        guard !trialBannerDismissed, case .trial(let days, let expiresAt) = license.state else { return false }
        let stamp = String(Int64(expiresAt.timeIntervalSince1970))
        if UserDefaults.standard.string(forKey: "orbit.trialBannerShownExpiry") == stamp { return false }
        return days <= 1 && Calendar.current.isDate(expiresAt, inSameDayAs: Date())
    }

    public func dismissTrialBanner() {
        if case .trial(_, let expiresAt) = license.state {
            UserDefaults.standard.set(String(Int64(expiresAt.timeIntervalSince1970)), forKey: "orbit.trialBannerShownExpiry")
        }
        trialBannerDismissed = true
    }

    // MARK: - License actions

    public func refreshLicense() {
        guard let engine else { return }
        Task { [weak self] in
            let snap = await engine.refreshLicense()
            await MainActor.run { self?.license = snap }
        }
    }

    public func activate(code: String) {
        guard let engine else { return }
        Task { [weak self] in
            do {
                let snap = try await engine.activate(code: code)
                await MainActor.run {
                    guard let self else { return }
                    self.license = snap
                    self.sheet = nil
                    self.showToast(self.t("act.success") + " · " + self.t("act.successSub"))
                    if let app = self.selectedApp { self.loadPlan(for: app) }
                }
            } catch let e as LicenseError {
                await MainActor.run {
                    guard let self else { return }
                    let msg: String
                    switch e {
                    case .deviceMismatch: msg = self.t("act.device")
                    case .invalidFormat, .invalidSignature, .corruptedState: msg = self.t("act.invalid")
                    case .noPurchaseFound: msg = self.t("act.noPurchase")
                    }
                    self.showToast(msg)
                }
            } catch {
                await MainActor.run { self?.showToast(self?.t("act.invalid") ?? "") }
            }
        }
    }

    public func restorePurchase() {
        guard let engine else { return }
        Task { [weak self] in
            do {
                let snap = try await engine.restorePurchase()
                await MainActor.run {
                    self?.license = snap
                    self?.showToast((self?.t("act.restored") ?? "") + " · " + (self?.t("act.restoredSub") ?? ""))
                }
            } catch {
                await MainActor.run {
                    self?.showToast((self?.t("act.noPurchase") ?? "") + " · " + (self?.t("act.noPurchaseSub") ?? ""))
                }
            }
        }
    }

    public func openSystemSettingsFullDiskAccess() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            NSWorkspace.shared.open(url)
            showToast(t("settings.fdaOpen"))
        }
    }

    public func checkUpdates() {
        showToast(t("settings.latest"))
    }

    // MARK: - Interrupted transaction recovery

    public func rollbackInterrupted(txnID: String) {
        guard let engine else { return }
        Task { [weak self] in
            let rb = await engine.rollbackInterrupted(txnID: txnID)
            let remaining = await engine.pendingInterruptions()
            await MainActor.run {
                guard let self else { return }
                self.pendingInterruptions = remaining
                self.sheet = nil
                if rb.failedCount == 0 {
                    self.showToast(self.tf("interrupted.restored", rb.restoredCount))
                } else {
                    self.showToast(self.t("toast.rollbackFailed"))
                }
            }
        }
    }

    // MARK: - Global search

    public func submitGlobalSearch() {
        let q = globalQuery.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return }
        if let app = apps.first(where: { $0.displayName.lowercased().contains(q) || ($0.bundleID ?? "").lowercased().contains(q) }) {
            nav = .uninstall
            selectApp(app.id)
            return
        }
        if let f = files.first(where: { $0.name.lowercased().contains(q) || $0.url.path.lowercased().contains(q) }) {
            nav = .files
            if f.isSelectable { selectedFileIDs.insert(f.id) }
            return
        }
        if let o = orphans.first(where: { $0.name.lowercased().contains(q) || ($0.ownerBundleID ?? "").lowercased().contains(q) }) {
            nav = .orphans
            if !o.isSelected { toggleOrphan(o.id) }
            return
        }
        showToast(t("toast.searchNoMatch"))
    }

    // MARK: - Whitelist

    public func addWhitelist(_ path: String) {
        settings.addWhitelist(path)
        showToast(t("toast.whitelistAdded"))
        if let app = selectedApp { loadPlan(for: app) }
    }
    public func removeWhitelist(_ path: String) {
        settings.removeWhitelist(path)
        showToast(t("toast.whitelistRemoved"))
        if let app = selectedApp { loadPlan(for: app) }
    }

    // MARK: - Keyboard navigation

    public func navigate(_ page: NavPage) {
        nav = page
    }

    public func handleShortcutNumber(_ n: Int) {
        let pages: [NavPage] = [.dashboard, .uninstall, .files, .orphans, .history]
        guard n >= 1 && n <= pages.count else { return }
        nav = pages[n - 1]
    }
}

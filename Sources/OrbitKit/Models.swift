import Foundation

// MARK: - Basic value formatters

public enum ByteFormat {
    public static func size(_ bytes: Int64, decimals: Int = 0) -> String {
        let b = Double(max(0, bytes))
        if b >= 1_073_741_824 {
            let gb = b / 1_073_741_824
            if gb >= 100 { return String(format: "%.0f GB", gb) }
            if gb < 0.05 { return "0 GB" }
            return String(format: "%.1f GB", gb)
        }
        if b >= 1_048_576 {
            let mb = b / 1_048_576
            if mb >= 100 { return String(format: "%.0f MB", mb) }
            return String(format: "%.1f MB", mb)
        }
        if b >= 1024 {
            return String(format: "%.0f KB", b / 1024)
        }
        return "\(Int64(b)) B"
    }

    public static func compact(_ bytes: Int64) -> String {
        size(bytes)
    }

    public static func decimalGB(_ bytes: Int64) -> String {
        let gb = Double(max(0, bytes)) / 1_073_741_824
        if gb < 0.05 { return "0 GB" }
        if gb >= 100 { return String(format: "%.0f GB", gb) }
        return String(format: "%.1f GB", gb)
    }
}

public enum DateText {
    private static let zhFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()
    private static let enFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US")
        f.dateFormat = "MMM d, yyyy HH:mm"
        return f
    }()
    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    public static func timestamp(_ date: Date, language: AppLanguage = .zh) -> String {
        (language == .zh ? zhFormatter : enFormatter).string(from: date)
    }
    public static func day(_ date: Date) -> String { dayFormatter.string(from: date) }

    public static func relative(_ date: Date, language: AppLanguage = .zh, now: Date = Date()) -> String {
        let diff = max(0, now.timeIntervalSince(date))
        let zh = language == .zh
        if diff < 60 { return zh ? "刚刚" : "just now" }
        if diff < 3600 { let m = Int(diff / 60); return zh ? "\(m) 分钟前" : "\(m) min ago" }
        if diff < 86400 { let h = Int(diff / 3600); return zh ? "\(h) 小时前" : "\(h) h ago" }
        if diff < 86400 * 30 { let d = Int(diff / 86400); return zh ? "\(d) 天前" : "\(d) d ago" }
        if diff < 86400 * 365 { let mo = Int(diff / (86400 * 30)); return zh ? "\(mo) 个月前" : "\(mo) mo ago" }
        return day(date)
    }
}

public enum AppLanguage: String, Codable, CaseIterable, Sendable {
    case zh
    case en
}

public enum AppAppearance: String, Codable, CaseIterable, Sendable {
    case dark, light, system
}

// MARK: - Domain enums

public enum InstallSource: String, Codable, Sendable {
    case appStore, setapp, thirdParty, pkg, system, unknown
}

public enum Confidence: Int, Codable, Comparable, Sendable {
    case low = 0, medium = 1, high = 2

    public init(score: Double) {
        if score >= 0.90 { self = .high }
        else if score >= 0.70 { self = .medium }
        else { self = .low }
    }
    public static func < (lhs: Confidence, rhs: Confidence) -> Bool { lhs.rawValue < rhs.rawValue }
}

public enum FileCategory: String, Codable, CaseIterable, Sendable {
    case application
    case appSupport, caches, preferences, containers, groupContainers
    case launchAgents, launchDaemons, loginItems, savedState, logs
    case extensions, screenSavers, preferencePanes, quickLook, spotlightImporters
    case internetPlugins, audioPlugins, inputMethods, colorPickers, services, scriptingAdditions, mailPlugins
    case systemExtensions, httpStorages, webKit, cookies, receipts, receiptFiles, privilegedHelpers, privacyRecords, other

    public var isRuntimeRegistration: Bool {
        switch self {
        case .launchAgents, .launchDaemons, .loginItems, .systemExtensions, .privilegedHelpers: return true
        default: return false
        }
    }

    public var isDeepObject: Bool {
        switch self {
        case .extensions, .screenSavers, .preferencePanes, .quickLook, .spotlightImporters,
             .internetPlugins, .audioPlugins, .inputMethods, .colorPickers, .services,
             .scriptingAdditions, .mailPlugins, .launchAgents, .launchDaemons, .loginItems,
             .systemExtensions, .privilegedHelpers, .receiptFiles: return true
        default: return false
        }
    }
}

public enum MatchSignal: String, Codable, Sendable {
    case receiptMatch
    case exactBundleID
    case launchLabel
    case bundleIDPrefix
    case containerMapping
    case groupId
    case nameToken
    case vendorMatch
    case helperName
    case pluginInfoBundleID
    case agentProgramPath
    case agentLabelMatches
    case teamIDMatch
    case receiptFileOwnership
    case loginItemReference
    case saverBundleID
    case pluginkitRegistration

    public var defaultWeight: Double {
        switch self {
        case .receiptMatch, .exactBundleID, .agentProgramPath: return 1.00
        case .pluginInfoBundleID, .saverBundleID: return 0.99
        case .containerMapping, .loginItemReference: return 0.98
        case .launchLabel, .agentLabelMatches, .receiptFileOwnership: return 0.95
        case .groupId: return 0.92
        case .bundleIDPrefix, .teamIDMatch, .pluginkitRegistration: return 0.90
        case .helperName: return 0.85
        case .nameToken: return 0.65
        case .vendorMatch: return 0.55
        }
    }
}

public enum DeepObjectKind: String, Codable, Sendable {
    case extensionPlugin, screenSaver, preferencePane, quickLook, spotlightImporter
    case audioPlugin, inputMethod, colorPicker, service, scriptingAddition, mailPlugin, internetPlugin
    case launchAgent, launchDaemon, loginItem, systemExtension, privilegedHelper, receiptFile, kext
}

public enum RuntimeAction: String, Codable, Sendable {
    case none
    case bootoutGui
    case bootoutSystem
    case unloadLoginItem
    case unregisterPlugin
    case deactivateSystemExt
    case resetPrivacy
    case unregisterApp
    case switchSaver
}

public enum GuardReason: String, Codable, Sendable {
    case protectedDomain
    case appleComponent
    case appleSigned
    case kextManualOnly
    case systemExtensionViaSystemPath
    case needsAuthorization
    case uncertainOwnership
    case sharedOwnership
    case inUseBySystem
    case concurrentTransaction
    case whitelisted
    case outsideAllowedRoots
    case symlinkRejected
    case stagingUnavailable
    case permissionDenied
    case adminRequired
    case stagingFailed
    case notFound
}

public enum GuardVerdict: Equatable, Sendable {
    case allowed
    case conditional(GuardReason)
    case denied(GuardReason)
}

public enum DeletionMode: String, Codable, Sendable {
    case permanent
}

public enum StagingPhase: String, Codable, Sendable {
    case staging
    case verifying
    case committing
    case committed
}

public enum ScanKind: String, Codable, Sendable {
    case uninstall, orphan, largeFile
}

public enum HistoryStatus: String, Codable, Sendable {
    case committed
    case rolledBack
    case partial
    case pendingReboot
    case inProgress
}

// MARK: - App record

public struct AppRecord: Identifiable, Hashable, Sendable {
    public let id: String
    public var displayName: String
    public let bundleID: String?
    public let bundleURL: URL
    public let version: String?
    public var bundleSize: Int64
    public var residueSize: Int64
    public var lastUsed: Date?
    public var lastUsedEstimated: Bool
    public var installedAt: Date?
    public var source: InstallSource
    public var isProtected: Bool
    public var teamID: String?
    public var isRunning: Bool
    public var colorIndex: Int
    public var colorHex: String
    public var shortName: String

    public init(id: String, displayName: String, bundleID: String?, bundleURL: URL, version: String?,
                bundleSize: Int64, residueSize: Int64 = 0, lastUsed: Date? = nil, lastUsedEstimated: Bool = false,
                installedAt: Date? = nil,
                source: InstallSource = .thirdParty, isProtected: Bool = false, teamID: String? = nil,
                isRunning: Bool = false, colorIndex: Int = 0, colorHex: String = "#7B61FF", shortName: String = "") {
        self.id = id
        self.displayName = displayName
        self.bundleID = bundleID
        self.bundleURL = bundleURL
        self.version = version
        self.bundleSize = bundleSize
        self.residueSize = residueSize
        self.lastUsed = lastUsed
        self.lastUsedEstimated = lastUsedEstimated
        self.installedAt = installedAt
        self.source = source
        self.isProtected = isProtected
        self.teamID = teamID
        self.isRunning = isRunning
        self.colorIndex = colorIndex
        self.colorHex = colorHex
        self.shortName = shortName
    }

    public var totalSize: Int64 { bundleSize + residueSize }
}

// MARK: - Residue items

public struct ResidueItem: Identifiable, Sendable {
    public let id: UUID
    public var url: URL
    public var category: FileCategory
    public var size: Int64
    public var modifiedAt: Date?
    public var confidence: Confidence
    public var signals: [MatchSignal]
    public var isShared: Bool
    public var isProtected: Bool
    public var deepKind: DeepObjectKind?
    public var bundleID: String?
    public var launchLabel: String?
    public var runtimeAction: RuntimeAction
    public var requiresAuthorization: Bool
    public var isRegistrationOnly: Bool
    public var guardVerdict: GuardVerdict
    public var isSelected: Bool
    public var isMandatory: Bool
    public var note: String?
    public var score: Double
    public var isSystemScoped: Bool
    public var executablePath: URL?

    public init(id: UUID = UUID(), url: URL, category: FileCategory, size: Int64, modifiedAt: Date? = nil,
                confidence: Confidence = .low, signals: [MatchSignal] = [], isShared: Bool = false,
                isProtected: Bool = false, deepKind: DeepObjectKind? = nil, bundleID: String? = nil,
                launchLabel: String? = nil, runtimeAction: RuntimeAction = .none, requiresAuthorization: Bool = false,
                isRegistrationOnly: Bool = false, guardVerdict: GuardVerdict = .allowed, isSelected: Bool = false,
                isMandatory: Bool = false, note: String? = nil, score: Double = 0, isSystemScoped: Bool = false,
                executablePath: URL? = nil) {
        self.id = id
        self.url = url
        self.category = category
        self.size = size
        self.modifiedAt = modifiedAt
        self.confidence = confidence
        self.signals = signals
        self.isShared = isShared
        self.isProtected = isProtected
        self.deepKind = deepKind
        self.bundleID = bundleID
        self.launchLabel = launchLabel
        self.runtimeAction = runtimeAction
        self.requiresAuthorization = requiresAuthorization
        self.isRegistrationOnly = isRegistrationOnly
        self.guardVerdict = guardVerdict
        self.isSelected = isSelected
        self.isMandatory = isMandatory
        self.note = note
        self.score = score
        self.isSystemScoped = isSystemScoped
        self.executablePath = executablePath
    }

    public var isDenied: Bool {
        if case .denied = guardVerdict { return true }
        return false
    }
    public var isReg: Bool { category.isRuntimeRegistration }
}

public struct RemovalPlan: Sendable {
    public let app: AppRecord
    public var items: [ResidueItem]
    public var blocked: [ResidueItem] {
        items.filter { if case .denied = $0.guardVerdict { return true }; return false }
    }
    public var selectedItems: [ResidueItem] { items.filter { $0.isSelected && !$0.isDenied } }
    public var totalSize: Int64 { selectedItems.reduce(0) { $0 + $1.size } }
    public var selectedCount: Int { selectedItems.count }
    public var runtimeSelectedCount: Int { selectedItems.filter { $0.isReg }.count }
    public var authSelectedCount: Int { selectedItems.filter { $0.requiresAuthorization }.count }
    public var needsAuthorization: Bool { authSelectedCount > 0 }
    public var deepCounts: DeepCounts { DeepCounts(items: items) }
    public var allIncludingBlocked: [ResidueItem] { items }
    public var fullSize: Int64 { items.filter { !$0.isDenied }.reduce(0) { $0 + $1.size } }

    public init(app: AppRecord, items: [ResidueItem]) {
        self.app = app
        self.items = items
    }
}

public struct DeepCounts: Sendable, Equatable {
    public var extensions = 0
    public var launchAgents = 0
    public var launchDaemons = 0
    public var loginItems = 0
    public var screenSavers = 0
    public var systemExtensions = 0
    public var privilegedHelpers = 0
    public var selectedAuth = 0

    public init() {}
    public init(items: [ResidueItem]) {
        for i in items where !i.isDenied {
            switch i.category {
            case .extensions, .preferencePanes, .quickLook, .spotlightImporters, .internetPlugins,
                 .audioPlugins, .inputMethods, .colorPickers, .services, .scriptingAdditions, .mailPlugins:
                extensions += 1
            case .launchAgents: launchAgents += 1
            case .launchDaemons: launchDaemons += 1
            case .loginItems: loginItems += 1
            case .screenSavers: screenSavers += 1
            case .systemExtensions: systemExtensions += 1
            case .privilegedHelpers: privilegedHelpers += 1
            default: break
            }
            if i.isSelected && i.requiresAuthorization { selectedAuth += 1 }
        }
    }
    public var total: Int { extensions + launchAgents + launchDaemons + loginItems + screenSavers + systemExtensions + privilegedHelpers }
    public var isEmpty: Bool { total == 0 }
}

// MARK: - Large files

public enum FileKind: String, Codable, CaseIterable, Sendable {
    case all, video, image, audio, archive, installer, diskImage, document, other

    public var label: String {
        switch self {
        case .all: return "全部"
        case .video: return "视频"
        case .image: return "图片"
        case .audio: return "音频"
        case .archive: return "压缩包"
        case .installer: return "安装包"
        case .diskImage: return "磁盘镜像"
        case .document: return "文稿"
        case .other: return "其他"
        }
    }
    public var shortCode: String {
        switch self {
        case .video: return "MOV"
        case .image: return "IMG"
        case .audio: return "AUD"
        case .archive: return "ZIP"
        case .installer: return "DMG"
        case .diskImage: return "ISO"
        case .document: return "DOC"
        case .other: return "FILE"
        case .all: return "ALL"
        }
    }
}

public enum LargeFileTag: String, Codable, Sendable {
    case stale        // > 1 year not accessed
    case rebuildable  // inside caches/logs
    case installer    // installer package
    case onlyCloud    // iCloud placeholder
    case appBundle    // application bundle (display only, not deletable)
    case sharedBlocks // possible APFS clone / hardlink duplicates
}

public struct LargeFile: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let size: Int64        // allocated bytes (used for totals)
    public let logicalSize: Int64
    public let kind: FileKind
    public let modifiedAt: Date?
    public let accessedAt: Date?
    public let tags: [LargeFileTag]
    public let isDeletable: Bool
    public let isAppBundle: Bool
    public let volumeID: String
    public let fileIdentity: String
    public let parentPath: String

    public init(id: String = UUID().uuidString, name: String, url: URL, size: Int64, logicalSize: Int64,
                kind: FileKind, modifiedAt: Date?, accessedAt: Date?, tags: [LargeFileTag], isDeletable: Bool,
                isAppBundle: Bool, volumeID: String, fileIdentity: String, parentPath: String) {
        self.id = id
        self.name = name
        self.url = url
        self.size = size
        self.logicalSize = logicalSize
        self.kind = kind
        self.modifiedAt = modifiedAt
        self.accessedAt = accessedAt
        self.tags = tags
        self.isDeletable = isDeletable
        self.isAppBundle = isAppBundle
        self.volumeID = volumeID
        self.fileIdentity = fileIdentity
        self.parentPath = parentPath
    }

    public var isSelectable: Bool {
        isDeletable && !tags.contains(.onlyCloud) && !tags.contains(.appBundle)
    }
}

public struct LargeFileScanResult: Sendable {
    public var files: [LargeFile]
    public var unreadableRoots: [String]
    public var scannedCount: Int
    public var elapsed: TimeInterval
    public var dedupedCount: Int
    public init(files: [LargeFile] = [], unreadableRoots: [String] = [], scannedCount: Int = 0,
                elapsed: TimeInterval = 0, dedupedCount: Int = 0) {
        self.files = files; self.unreadableRoots = unreadableRoots; self.scannedCount = scannedCount
        self.elapsed = elapsed; self.dedupedCount = dedupedCount
    }
}

// MARK: - Orphans

public struct OrphanItem: Identifiable, Sendable {
    public let id: UUID
    public let url: URL
    public let name: String
    public let inferredAppName: String
    public let ownerBundleID: String?
    public let category: FileCategory
    public let size: Int64
    public let modifiedAt: Date?
    public let confidence: Confidence
    public let launchLabel: String?
    public let runtimeAction: RuntimeAction
    public let requiresAuthorization: Bool
    public let guardVerdict: GuardVerdict
    public var isRegistrationOnly: Bool
    public var isSelected: Bool
    public var note: String?

    public var isDenied: Bool {
        if case .denied = guardVerdict { return true }
        return false
    }

    public init(id: UUID = UUID(), url: URL, name: String, inferredAppName: String, ownerBundleID: String?,
                category: FileCategory, size: Int64, modifiedAt: Date?, confidence: Confidence,
                launchLabel: String? = nil, runtimeAction: RuntimeAction = .none, requiresAuthorization: Bool = false,
                guardVerdict: GuardVerdict = .allowed, isRegistrationOnly: Bool = false, isSelected: Bool = false,
                note: String? = nil) {
        self.id = id
        self.url = url
        self.name = name
        self.inferredAppName = inferredAppName
        self.ownerBundleID = ownerBundleID
        self.category = category
        self.size = size
        self.modifiedAt = modifiedAt
        self.confidence = confidence
        self.launchLabel = launchLabel
        self.runtimeAction = runtimeAction
        self.requiresAuthorization = requiresAuthorization
        self.guardVerdict = guardVerdict
        self.isRegistrationOnly = isRegistrationOnly
        self.isSelected = isSelected
        self.note = note
    }
}

// MARK: - Execution reports

/// User's answer when staging hits a permission-denied item (e.g. TCC-protected Containers).
public enum PermissionDecision: String, Sendable {
    /// User granted access (or asked to re-check); retry the same item.
    case retry
    /// Skip the protected items and continue with the rest of the transaction.
    case skip
}

public struct BlockedItem: Identifiable, Sendable, Hashable {
    public let id = UUID()
    public let name: String
    public let path: String
    public let reason: GuardReason
    public let detail: String?
    public init(name: String, path: String, reason: GuardReason, detail: String? = nil) {
        self.name = name; self.path = path; self.reason = reason; self.detail = detail
    }
}

public struct RuntimeActionOutcome: Identifiable, Sendable {
    public let id = UUID()
    public let label: String
    public let action: RuntimeAction
    public let targetPath: String
    public let result: RuntimeActionResult
    public let detail: String?
    public init(label: String, action: RuntimeAction, targetPath: String, result: RuntimeActionResult, detail: String? = nil) {
        self.label = label; self.action = action; self.targetPath = targetPath; self.result = result; self.detail = detail
    }
}

public enum RuntimeActionResult: String, Codable, Sendable {
    case done, failed, pendingReboot, skippedNoAuth, manualOnly, skipped
}

public struct VerificationReport: Sendable {
    public var fileResidues: [ResidueItem] = []
    public var runtimeResidues: [String] = []
    public var pendingReboot: [String] = []
    public var manualOnly: [String] = []
    public var skipped: [BlockedItem] = []
    public var notes: [String] = []

    public var isClean: Bool {
        fileResidues.isEmpty && runtimeResidues.isEmpty
    }
    public init() {}
}

public struct RollbackReport: Sendable {
    public var restoredCount: Int = 0
    public var failedCount: Int = 0
    public var conflicts: [String] = []
    public var missing: [String] = []
    public var restoreFailures: [String] = []
    public init() {}
}

public struct CircuitTrigger: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case guardViolation, consecutiveFailures, healthAnomaly, relaunchedJob, journalFailed, lockLost
    }
    public let kind: Kind
    public let detail: String
    public init(kind: Kind, detail: String) { self.kind = kind; self.detail = detail }
}

public struct UninstallReport: Sendable {
    public var freedBytes: Int64 = 0
    public var deletedFileCount: Int = 0
    public var unboundRegistrationCount: Int = 0
    public var verification = VerificationReport()
    public var deletionMode: DeletionMode = .permanent
    public var outcomes: [RuntimeActionOutcome] = []
    public var blocked: [BlockedItem] = []
    public var status: HistoryStatus = .committed
    public var circuitTrigger: CircuitTrigger?
    public var rollback: RollbackReport?
    public var healthPassed: Bool = true
    public var aborted: Bool = false
    public var txnID: UUID?
    public var historyID: String = UUID().uuidString
    public var finishedAt: Date = Date()
    public var notes: [String] = []
    public init() {}

    public var freedText: String { ByteFormat.size(freedBytes) }
    public var fileResidueCount: Int { verification.fileResidues.count }
    public var runtimeResidueCount: Int { verification.runtimeResidues.count }
}

// MARK: - History & journal

public struct HistoryRecord: Identifiable, Sendable, Codable {
    public let id: String
    public var kind: ScanKind
    public var targetName: String
    public var bundleID: String?
    public var freedBytes: Int64
    public var itemCount: Int
    public var residueCount: Int
    public var runtimeItemCount: Int
    public var runtimeResidueCount: Int
    public var pendingRebootCount: Int
    public var createdAt: Date
    public var status: HistoryStatus
    public var detailJSON: String?
    public var rollbackReason: String?
    public var rollbackRestored: Int
    public var blockedCount: Int

    public init(id: String = UUID().uuidString, kind: ScanKind, targetName: String, bundleID: String? = nil,
                freedBytes: Int64, itemCount: Int, residueCount: Int = 0, runtimeItemCount: Int = 0,
                runtimeResidueCount: Int = 0, pendingRebootCount: Int = 0, createdAt: Date = Date(),
                status: HistoryStatus, detailJSON: String? = nil, rollbackReason: String? = nil,
                rollbackRestored: Int = 0, blockedCount: Int = 0) {
        self.id = id; self.kind = kind; self.targetName = targetName; self.bundleID = bundleID
        self.freedBytes = freedBytes; self.itemCount = itemCount; self.residueCount = residueCount
        self.runtimeItemCount = runtimeItemCount; self.runtimeResidueCount = runtimeResidueCount
        self.pendingRebootCount = pendingRebootCount; self.createdAt = createdAt; self.status = status
        self.detailJSON = detailJSON; self.rollbackReason = rollbackReason; self.rollbackRestored = rollbackRestored
        self.blockedCount = blockedCount
    }
}

public struct HistoryDetailPayload: Codable, Sendable {
    public var outcomes: [OutcomeDTO] = []
    public var blocked: [BlockedDTO] = []
    public var pendingReboot: [String] = []
    public var manualOnly: [String] = []
    public var notes: [String] = []
    public var systemConfigs: [SystemConfigDTO]? = nil
    public init() {}
    public struct SystemConfigDTO: Codable, Sendable {
        public var label: String
        public var path: String
        public var programArguments: [String]
        public var bundleID: String?
        public var teamID: String?
        public var action: String
        public init(label: String, path: String, programArguments: [String], bundleID: String?, teamID: String?, action: String) {
            self.label = label; self.path = path; self.programArguments = programArguments
            self.bundleID = bundleID; self.teamID = teamID; self.action = action
        }
    }
    public struct OutcomeDTO: Codable, Sendable {
        public var label: String
        public var action: String
        public var path: String
        public var result: String
        public var detail: String?
        public init(label: String, action: String, path: String, result: String, detail: String?) {
            self.label = label; self.action = action; self.path = path; self.result = result; self.detail = detail
        }
    }
    public struct BlockedDTO: Codable, Sendable {
        public var name: String
        public var path: String
        public var reason: String
        public var detail: String?
        public init(name: String, path: String, reason: String, detail: String? = nil) {
            self.name = name; self.path = path; self.reason = reason; self.detail = detail
        }
    }
}

public struct StagingTicket: Identifiable, Sendable, Codable {
    public let id: String
    public let txnID: String
    public let historyID: String
    public let originalPath: String
    public let stagingPath: String
    public let volumeID: String
    public let size: Int64
    public let fileIdentity: String
    public var state: String // staged / restored / committed
    public let createdAt: Date

    public init(id: String = UUID().uuidString, txnID: String, historyID: String, originalPath: String,
                stagingPath: String, volumeID: String, size: Int64, fileIdentity: String,
                state: String = "staged", createdAt: Date = Date()) {
        self.id = id; self.txnID = txnID; self.historyID = historyID; self.originalPath = originalPath
        self.stagingPath = stagingPath; self.volumeID = volumeID; self.size = size
        self.fileIdentity = fileIdentity; self.state = state; self.createdAt = createdAt
    }
}

public enum JournalAction: String, Codable, Sendable {
    case begin, stage, bootout, resetTCC, unregisterPlugin, rollback, commitStarted, commit, undo
}

public enum JournalState: String, Codable, Sendable {
    case intended, applied, failed, undone, committed
}

public struct JournalEntry: Sendable {
    public let txnID: String
    public let seq: Int
    public let historyID: String
    public let action: JournalAction
    public let target: String
    public let identity: String?
    public let undo: String?
    public let state: JournalState
    public let startedAt: Date

    public init(txnID: String, seq: Int, historyID: String, action: JournalAction, target: String,
                identity: String?, undo: String?, state: JournalState, startedAt: Date) {
        self.txnID = txnID; self.seq = seq; self.historyID = historyID; self.action = action
        self.target = target; self.identity = identity; self.undo = undo; self.state = state
        self.startedAt = startedAt
    }
}

public enum AuditAction: String, Codable, Sendable {
    case stage, commit, rollback, block, skip, bootout, tccReset, pluginUnregister, license, purchase, scan
}

// MARK: - Scan progress

public struct AppScanProgress: Sendable {
    public var phase: String
    public var inspected: Int
    public var found: Int
    public init(phase: String = "", inspected: Int = 0, found: Int = 0) {
        self.phase = phase; self.inspected = inspected; self.found = found
    }
}

// MARK: - Rule models (loaded from JSON by OrbitCore)

public struct LibraryPathRule: Codable, Sendable {
    public let id: String
    public let category: String
    public let userPath: String?
    public let systemPath: String?
    public let requiresAuth: Bool
    public let namePolicy: String?   // bundleID / plistName / plugin / launchd / plain
    public let maxDepth: Int?
}

public struct PluginHostRule: Codable, Sendable {
    public let path: String
    public let scope: String        // user / system
    public let category: String
    public let extensions: [String]
    public let deepKind: String
    public let requiresAuth: Bool
    public let depthLimit: Int?
}

public struct RulePack: Sendable {
    public let libraryPaths: [LibraryPathRule]
    public let pluginHosts: [PluginHostRule]
    public let protectedPaths: [String]
    public let sharedHostPaths: [String]
    public let weights: [String: Double]
    public let typeMap: [String: String]
    public let protectedBundleIDs: [String]
    public let defaultScanRoots: [String]
    public let systemAppNames: [String]
    public let version: String

    public init(libraryPaths: [LibraryPathRule], pluginHosts: [PluginHostRule], protectedPaths: [String],
                sharedHostPaths: [String], weights: [String: Double], typeMap: [String: String],
                protectedBundleIDs: [String], defaultScanRoots: [String], systemAppNames: [String], version: String) {
        self.libraryPaths = libraryPaths
        self.pluginHosts = pluginHosts
        self.protectedPaths = protectedPaths
        self.sharedHostPaths = sharedHostPaths
        self.weights = weights
        self.typeMap = typeMap
        self.protectedBundleIDs = protectedBundleIDs
        self.defaultScanRoots = defaultScanRoots
        self.systemAppNames = systemAppNames
        self.version = version
    }

    public func weight(for signal: MatchSignal) -> Double {
        weights[signal.rawValue] ?? signal.defaultWeight
    }

    public func score(for signals: [MatchSignal]) -> Double? {
        signals.map { weight(for: $0) }.max()
    }
}

// MARK: - Licensing

public enum LicenseState: Equatable, Sendable {
    case trial(remainingDays: Int, expiresAt: Date)
    case licensed(plan: String)
    case expired(expiredAt: Date)

    public var canExecute: Bool {
        switch self {
        case .trial, .licensed: return true
        case .expired: return false
        }
    }
    public var isLicensed: Bool { if case .licensed = self { return true }; return false }
    public var isExpired: Bool { if case .expired = self { return true }; return false }
    public var remainingDays: Int? { if case .trial(let d, _) = self { return d }; return nil }
    public var trialExpiresAt: Date? { if case .trial(_, let e) = self { return e }; return nil }
}

public struct LicenseSnapshot: Sendable, Equatable {
    public var state: LicenseState
    public var firstLaunchAt: Date
    public var expiresAt: Date
    public var maxSeenAt: Date
    public var deviceID: String
    public var clockAnomaly: Bool
    public init(state: LicenseState, firstLaunchAt: Date, expiresAt: Date, maxSeenAt: Date, deviceID: String, clockAnomaly: Bool = false) {
        self.state = state; self.firstLaunchAt = firstLaunchAt; self.expiresAt = expiresAt
        self.maxSeenAt = maxSeenAt; self.deviceID = deviceID; self.clockAnomaly = clockAnomaly
    }
}

public enum LicenseError: Error, LocalizedError, Equatable {
    case invalidFormat
    case invalidSignature
    case deviceMismatch
    case noPurchaseFound
    case corruptedState
    public var errorDescription: String? {
        switch self {
        case .invalidFormat: return "invalidFormat"
        case .invalidSignature: return "invalidSignature"
        case .deviceMismatch: return "deviceMismatch"
        case .noPurchaseFound: return "noPurchaseFound"
        case .corruptedState: return "corruptedState"
        }
    }
}

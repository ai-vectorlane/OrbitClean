import Foundation
import OrbitKit

public struct MatchedItem: Sendable {
    public var item: ResidueItem
}

public struct ResidueMatcher: Sendable {
    public let rules: RulePack
    public let guardrail: CrashGuard

    public init(rules: RulePack) {
        self.rules = rules
        self.guardrail = CrashGuard(rules: rules)
    }

    // MARK: Word boundary

    public static func tokens(_ s: String) -> [String] {
        s.lowercased()
            .components(separatedBy: CharacterSet(charactersIn: ".-_ ").union(.decimalDigits).union(.punctuationCharacters).union(.symbols))
            .filter { !$0.isEmpty }
    }

    public static func nameMatchesWordBoundary(_ entryName: String, appName: String) -> Bool {
        let appTokens = Set(tokens(appName))
        guard !appTokens.isEmpty else { return false }
        // Short names (< 4 chars) never participate in name-token matching.
        let usable = appTokens.filter { $0.count >= 4 }
        guard !usable.isEmpty else { return false }
        let entryTokens = Set(tokens(entryName))
        if !usable.isDisjoint(with: entryTokens) { return true }
        // "Acme Notes" also matches CamelCase/fused artefacts like "AcmeNotes" or "com.acmenotes.helper".
        let fusedApp = appName.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
        if fusedApp.count >= 4 {
            let fusedEntry = entryName.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
            if fusedEntry.contains(fusedApp) { return true }
        }
        return false
    }

    static func isReverseDNS(_ s: String) -> Bool {
        let parts = s.split(separator: ".")
        guard parts.count >= 2 else { return false }
        guard let first = parts.first, first.count >= 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return parts.allSatisfy { $0.unicodeScalars.allSatisfy { allowed.contains($0) } }
    }

    // MARK: Matching

    public func signals(for app: AppRecord, entry: IndexEntry, index: ResidueIndex, installed: [AppRecord]) -> [MatchSignal] {
        var signals: [MatchSignal] = []
        let bid = app.bundleID
        let stem = entry.name.hasSuffix(".plist") ? String(entry.name.dropLast(6)) : entry.name

        switch entry.kind {
        case .library:
            if let bid {
                if stem == bid { signals.append(.exactBundleID) }
                if entry.name == bid || entry.name.hasPrefix(bid + ".") || entry.name.hasPrefix(bid + "-") || entry.name.hasPrefix(bid + "_") {
                    signals.append(.bundleIDPrefix)
                }
                switch entry.category {
                case .containers:
                    if entry.bundleID == bid { signals.append(.containerMapping) }
                case .groupContainers:
                    if entry.name == bid || entry.name.hasSuffix("." + bid) { signals.append(.groupId) }
                default: break
                }
            }
        case .plugin, .screenSaver:
            if let bid, let pbid = entry.bundleID {
                if pbid == bid || pbid.hasPrefix(bid + ".") || bid.hasPrefix(pbid + ".") {
                    signals.append(entry.kind == .screenSaver ? .saverBundleID : .pluginInfoBundleID)
                }
            }
            if entry.kind == .screenSaver, entry.isCurrentSaver, ResidueMatcher.nameMatchesWordBoundary(entry.name, appName: app.displayName) {
                signals.append(.saverBundleID)
            }
        case .launchd:
            if let bid, let label = entry.launchLabel {
                if label == bid || label.hasSuffix("." + bid) || label.hasPrefix(bid + ".") {
                    signals.append(.agentLabelMatches)
                }
            }
            if let p = entry.programPath, let bid {
                let lp = p.lowercased()
                let appPath = app.bundleURL.path.lowercased()
                if lp.hasPrefix(appPath + "/") || lp == appPath { signals.append(.agentProgramPath) }
                else if lp.contains("/application support/" + bid.lowercased()) { signals.append(.agentProgramPath) }
                else if lp.contains("/library/caches/" + bid.lowercased()) { signals.append(.agentProgramPath) }
            }
        case .privilegedHelper:
            if let bid, let label = entry.launchLabel, label == bid || label.hasSuffix("." + bid) || label.hasPrefix(bid + ".") {
                signals.append(.helperName)
            }
            if entry.name == app.bundleURL.lastPathComponent || (app.bundleID.map { entry.name.hasPrefix($0) } ?? false) {
                signals.append(.helperName)
            }
        case .loginItem:
            if let bid {
                if entry.bundleID == bid { signals.append(.loginItemReference) }
                if let p = entry.programPath, p.hasPrefix(app.bundleURL.path + "/") || p == app.bundleURL.path {
                    signals.append(.loginItemReference)
                }
            }
            if let team = entry.teamID, let appTeam = app.teamID, team == appTeam, ResidueMatcher.nameMatchesWordBoundary(entry.name, appName: app.displayName) {
                signals.append(.loginItemReference)
            }
        case .systemExtension:
            if let bid, entry.bundleID == bid { signals.append(.pluginInfoBundleID) }
            if let bid, let eb = entry.bundleID, eb.hasPrefix(bid + ".") { signals.append(.pluginInfoBundleID) }
        case .receiptFile, .receipt:
            if let bid, let rid = entry.receiptID, rid == bid || rid.hasPrefix(bid + ".") || bid.hasPrefix(rid + ".") {
                signals.append(.receiptFileOwnership)
            }
        }

        if entry.kind != .systemExtension && entry.kind != .loginItem,
           ResidueMatcher.nameMatchesWordBoundary(entry.name, appName: app.displayName) {
            // Only let name matching stand alone for directory entries; otherwise it is noise.
            if entry.kind == .plugin || entry.kind == .screenSaver || entry.category != .preferences {
                signals.append(.nameToken)
            }
        }
        if let bid, entry.kind != .systemExtension, entry.kind != .loginItem,
           entry.name.lowercased().contains(bid.lowercased()) {
            signals.append(.bundleIDPrefix)
        }
        // Deduplicate preserving order
        var seen = Set<MatchSignal>()
        return signals.filter { seen.insert($0).inserted }
    }

    public func isShared(entry: IndexEntry, app: AppRecord, installed: [AppRecord]) -> Bool {
        if entry.kind == .receiptFile, let owners = entry.receiptFileOwnersCount {
            _ = owners
        }
        return false
    }

    /// Pure match of one application against the index; guard verdicts are applied afterwards.
    public func match(app: AppRecord, index: ResidueIndex, installed: [AppRecord],
                      guardContext: GuardContext) -> [ResidueItem] {
        var items: [ResidueItem] = []
        var seen = Set<String>()

        // Multiple installed copies sharing one bundle ID (e.g. "WeChat.app" and "WeChat 2.app")
        // share containers, preferences and caches keyed by that bundle ID. Removing those while
        // another copy is still installed would wipe the other copy's data, so mark all matched
        // residue as shared (protected) for as long as a duplicate copy exists.
        let hasDuplicateBundleIDCopy: Bool = {
            guard let bid = app.bundleID, !bid.isEmpty else { return false }
            return installed.contains { $0.id != app.id && $0.bundleID == bid }
        }()

        // Application bundle itself (mandatory).
        let appURL = app.bundleURL.standardizedFileURL
        var appItem = ResidueItem(url: appURL, category: .application, size: app.bundleSize,
                                  modifiedAt: FileUtil.modificationDate(appURL), confidence: .high,
                                  signals: [.exactBundleID], deepKind: nil, bundleID: app.bundleID,
                                  runtimeAction: .unregisterApp, requiresAuthorization: false,
                                  isRegistrationOnly: false, isSelected: true, isMandatory: true,
                                  score: 1.0, isSystemScoped: false)
        appItem.guardVerdict = guardrail.verdict(for: appItem, app: app, context: guardContext)
        if case .denied = appItem.guardVerdict { appItem.isSelected = false }
        items.append(appItem)
        seen.insert(appURL.path)

        for entry in index.entries {
            let path = entry.url.standardizedFileURL.path
            if seen.contains(path) { continue }
            if path == appURL.path || path.hasPrefix(appURL.path + "/") { continue } // embedded content is removed with the bundle
            // Receipt files only attributed via receipt ownership.
            let sigs = signals(for: app, entry: entry, index: index, installed: installed)
            guard let best = sigs.map({ rules.weight(for: $0) }).max(), best > 0 else { continue }

            var shared = hasDuplicateBundleIDCopy
            if entry.kind == .receiptFile {
                let owners = index.receiptFileOwners[path] ?? []
                if owners.count > 1 { shared = true }
                if (path.hasPrefix("/usr/local/") || path.hasPrefix("/opt/")) && owners.count > 1 { shared = true }
            }
            // Vendor folder under a shared host root claimed by multiple installed apps.
            let sharedHost = rules.sharedHostPaths.map { PathUtil.url($0).path }.contains { path.hasPrefix($0 + "/") && !path.dropFirst($0.count + 1).contains("/") }
            if sharedHost, entry.kind == .library {
                // A vendor folder directly under a shared host root is shared when two or more installed apps claim it
                // (e.g. "com.vendor.suite" and "com.vendor.suite.helper"). Never treat it as exclusive residue.
                let owners = installed.filter { other in
                    guard let ob = other.bundleID else { return false }
                    return entry.name == ob || entry.name.hasPrefix(ob + ".") || entry.name.hasPrefix(ob + "-")
                }
                if owners.count >= 2 { shared = true }
            }

            let confidence = Confidence(score: best)
            let requiresAuth = entry.requiresAuth || entry.kind == .systemExtension || entry.isSystemScoped
            let regOnly = entry.kind == .systemExtension
            var item = ResidueItem(url: entry.url, category: entry.category, size: entry.size,
                                   modifiedAt: entry.modifiedAt, confidence: confidence, signals: sigs,
                                   isShared: shared, deepKind: entry.deepKind, bundleID: entry.bundleID ?? app.bundleID,
                                   launchLabel: entry.launchLabel, runtimeAction: entry.runtimeAction,
                                   requiresAuthorization: requiresAuth, isRegistrationOnly: regOnly,
                                   guardVerdict: .allowed,
                                   isSelected: best >= 0.70 && !shared && entry.kind != .systemExtension,
                                   isMandatory: false, note: entry.noteKey, score: best,
                                   isSystemScoped: entry.isSystemScoped,
                                   executablePath: entry.programPath.map { URL(fileURLWithPath: $0) })
            item.guardVerdict = guardrail.verdict(for: item, app: app, context: guardContext)
            if case .denied = item.guardVerdict { item.isSelected = false }
            if item.isDenied && !item.isShared { item.isSelected = false }
            seen.insert(path)
            items.append(item)
        }
        _ = isShared(entry: IndexEntry(kind: .library, url: appURL, name: "", category: .other, size: 0, modifiedAt: nil, isDirectory: false, requiresAuth: false, isSystemScoped: false, bundleID: nil, launchLabel: nil, programPath: nil, runtimeAction: .none, deepKind: nil, isRegistrationOnly: false, isCurrentSaver: false, receiptID: nil, receiptFiles: [], teamID: nil, isSharedCandidate: false, noteKey: nil), app: app, installed: installed)
        return items.sorted { a, b in
            if a.isMandatory != b.isMandatory { return a.isMandatory }
            if a.confidence != b.confidence { return a.confidence > b.confidence }
            return a.size > b.size
        }
    }

    /// Lightweight residue estimate for the application list (no code-sign checks).
    public func estimateResidueSize(app: AppRecord, index: ResidueIndex, installed: [AppRecord]) -> Int64 {
        var total: Int64 = 0
        for entry in index.entries {
            let sigs = signals(for: app, entry: entry, index: index, installed: installed)
            guard let best = sigs.map({ rules.weight(for: $0) }).max(), best >= 0.70 else { continue }
            if entry.kind == .systemExtension { continue }
            total += entry.size
        }
        return total
    }
}

extension IndexEntry {
    var receiptFileOwnersCount: Int? { nil }
}

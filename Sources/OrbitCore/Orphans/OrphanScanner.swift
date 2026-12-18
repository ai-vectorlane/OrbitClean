import Foundation
import OrbitKit

public struct OrphanScanner: Sendable {
    public let rules: RulePack
    public let guardrail: CrashGuard

    public init(rules: RulePack) {
        self.rules = rules
        self.guardrail = CrashGuard(rules: rules)
    }

    public static func ownerID(for entry: IndexEntry) -> String? {
        switch entry.kind {
        case .plugin, .screenSaver:
            return entry.bundleID.flatMap { ResidueMatcher.isReverseDNS($0) ? $0 : nil }
        case .launchd:
            if let label = entry.launchLabel, ResidueMatcher.isReverseDNS(label) { return label }
            return nil
        case .loginItem:
            if let b = entry.bundleID, ResidueMatcher.isReverseDNS(b) { return b }
            return nil
        case .systemExtension:
            return entry.bundleID.flatMap { ResidueMatcher.isReverseDNS($0) ? $0 : nil }
        case .receiptFile, .receipt:
            return nil
        case .privilegedHelper:
            let n = entry.name
            return ResidueMatcher.isReverseDNS(n) ? n : nil
        case .library:
            var candidate = ResidueMatcher.normalizedName(entry.name)
            if candidate.hasSuffix(".plist") { candidate = String(candidate.dropLast(6)) }
            if entry.category == .containers, let b = entry.bundleID, ResidueMatcher.isReverseDNS(b) { return b }
            if entry.category == .groupContainers {
                // TEAMID.bundle.id → drop team prefix
                if let dot = candidate.firstIndex(of: ".") {
                    candidate = String(candidate[candidate.index(after: dot)...])
                }
            }
            if entry.category == .preferences {
                return ResidueMatcher.isReverseDNS(candidate) ? candidate : nil
            }
            if entry.category == .launchAgents || entry.category == .launchDaemons { return nil }
            return ResidueMatcher.isReverseDNS(candidate) ? candidate : nil
        }
    }

    /// OrbitClean's own settings, caches and database must never be offered as orphan residue.
    public static func isOwnData(owner: String, path: String) -> Bool {
        if let own = Bundle.main.bundleIdentifier, !own.isEmpty, owner == own { return true }
        let home = NSHomeDirectory()
        let ownPaths = [
            home + "/Library/Application Support/OrbitClean",
            home + "/Library/Application Support/cn.orbitclean.app",
            home + "/Library/Caches/cn.orbitclean.app",
            home + "/Library/Caches/OrbitClean",
            home + "/Library/Caches/OrbitCleanSelfTest",
            home + "/Library/Preferences/cn.orbitclean.app.plist",
            home + "/Library/Preferences/OrbitClean.plist",
            home + "/Library/HTTPStorages/cn.orbitclean.app",
            home + "/Library/HTTPStorages/OrbitClean",
            home + "/Library/WebKit/cn.orbitclean.app",
            home + "/Library/WebKit/OrbitClean",
            home + "/Library/Saved Application State/cn.orbitclean.app.savedState",
            home + "/Library/Saved Application State/OrbitClean.savedState",
            home + "/Library/Containers/cn.orbitclean.app",
            home + "/Library/Group Containers/cn.orbitclean.app"
        ]
        let normalized = path.replacingOccurrences(of: " (restored)", with: "")
        return ownPaths.contains { normalized == $0 || normalized.hasPrefix($0 + "/") }
    }

    static func inferAppName(from ownerID: String) -> String {
        let parts = ownerID.split(separator: ".").map(String.init)
        let generic: Set<String> = ["app","helper","desktop","mac","macos","client","agent","daemon","extension","ext","pro","lite","vpn","service","ui","ios","osx","electron","bundle","beta","dev"]
        var candidate = parts.last ?? ownerID
        if generic.contains(candidate.lowercased()), parts.count >= 2 {
            candidate = parts[parts.count - 2]
        }
        if candidate.count <= 3, parts.count >= 3 {
            candidate = parts[parts.count - 3]
        }
        return candidate.prefix(1).uppercased() + candidate.dropFirst()
    }

    private func isAttributed(_ ownerID: String, to installed: [AppRecord]) -> Bool {
        let lower = ownerID.lowercased()
        for app in installed {
            guard let bid = app.bundleID?.lowercased(), !bid.isEmpty else { continue }
            if lower == bid || lower.hasPrefix(bid + ".") || bid.hasPrefix(lower + ".") { return true }
            // Vendor helper labels, e.g. com.vendor.helper while app is com.vendor.product
            if let prefix = bid.split(separator: ".").prefix(2).joined(separator: ".").lowercased() as String?,
               prefix.count > 3, lower.hasPrefix(prefix + ".") {
                let appTokens = Set(app.displayName.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
                let ownerTokens = Set(lower.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init))
                if !appTokens.isDisjoint(with: ownerTokens) { return true }
            }
        }
        return false
    }

    public func scan(index: ResidueIndex, installed: [AppRecord], guardContext: GuardContext) -> [OrphanItem] {
        var out: [OrphanItem] = []
        var seen = Set<String>()
        let installedBundleIDs = Set(installed.compactMap { $0.bundleID })

        for entry in index.entries {
            let path = entry.url.standardizedFileURL.path
            if seen.contains(path) { continue }
            if entry.kind == .library && entry.category == .preferences && !entry.name.hasSuffix(".plist") { continue }
            if entry.kind == .library && entry.category == .launchAgents { continue }
            guard let owner = Self.ownerID(for: entry) else { continue }
            if Self.isOwnData(owner: owner, path: path) { continue }
            if owner.hasPrefix("com.apple.") || owner.hasPrefix("org.cups.") { continue }
            if installedBundleIDs.contains(owner) { continue }
            if isAttributed(owner, to: installed) { continue }
            // A launchd job whose label is unknown but whose program lives inside an installed app is not orphan.
            if let p = entry.programPath, installed.contains(where: { p.hasPrefix($0.bundleURL.path + "/") || p == $0.bundleURL.path }) { continue }

            let baseName = entry.name.hasSuffix(".plist") ? String(entry.name.dropLast(6)) : entry.name
            var confidence: Confidence = .high
            if entry.kind == .library && entry.category != .containers && entry.category != .groupContainers {
                // Application support folders named only by short vendor token are medium confidence.
                let dots = owner.filter { $0 == "." }.count
                confidence = dots >= 2 ? .high : .medium
            }
            if entry.kind == .launchd {
                // Broken program path or missing program reinforces orphan status.
                if let p = entry.programPath, !FileUtil.exists(URL(fileURLWithPath: p)) { confidence = .high }
                else { confidence = .medium }
            }
            if entry.kind == .plugin || entry.kind == .screenSaver { confidence = .high }
            if entry.isRegistrationOnly { confidence = .high }

            var item = OrphanItem(url: entry.url, name: entry.name, inferredAppName: Self.inferAppName(from: owner),
                                  ownerBundleID: owner, category: entry.category, size: entry.size,
                                  modifiedAt: entry.modifiedAt, confidence: confidence, launchLabel: entry.launchLabel,
                                  runtimeAction: entry.runtimeAction,
                                  requiresAuthorization: entry.requiresAuth || entry.isSystemScoped,
                                  guardVerdict: .allowed, isRegistrationOnly: entry.isRegistrationOnly,
                                  isSelected: false, note: entry.noteKey)
            let probe = ResidueItem(url: entry.url, category: entry.category, size: entry.size,
                                    modifiedAt: entry.modifiedAt, confidence: confidence, signals: [],
                                    deepKind: entry.deepKind, bundleID: entry.bundleID, launchLabel: entry.launchLabel,
                                    runtimeAction: entry.runtimeAction,
                                    requiresAuthorization: entry.requiresAuth || entry.isSystemScoped,
                                    isRegistrationOnly: entry.isRegistrationOnly, guardVerdict: .allowed,
                                    isSelected: false, note: entry.noteKey, score: 0.9,
                                    isSystemScoped: entry.isSystemScoped)
            let verdict = guardrail.verdict(for: probe, app: nil, context: guardContext)
            if case .denied = verdict {
                // Keep blocked items visible with reason so nothing is silently hidden.
                out.append(OrphanItem(url: item.url, name: item.name, inferredAppName: item.inferredAppName,
                                      ownerBundleID: item.ownerBundleID, category: item.category, size: item.size,
                                      modifiedAt: item.modifiedAt, confidence: item.confidence,
                                      launchLabel: item.launchLabel, runtimeAction: item.runtimeAction,
                                      requiresAuthorization: item.requiresAuthorization, guardVerdict: verdict,
                                      isRegistrationOnly: item.isRegistrationOnly, isSelected: false, note: item.note))
                seen.insert(path)
                continue
            }
            item = OrphanItem(url: item.url, name: item.name, inferredAppName: item.inferredAppName,
                              ownerBundleID: owner, category: item.category, size: item.size,
                              modifiedAt: item.modifiedAt, confidence: item.confidence,
                              launchLabel: item.launchLabel, runtimeAction: item.runtimeAction,
                              requiresAuthorization: item.requiresAuthorization, guardVerdict: verdict,
                              isRegistrationOnly: item.isRegistrationOnly, isSelected: false, note: item.note)
            _ = baseName
            seen.insert(path)
            out.append(item)
        }
        return out.sorted { $0.size > $1.size }
    }
}

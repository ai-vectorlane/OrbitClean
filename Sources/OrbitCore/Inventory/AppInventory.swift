import Foundation
import CoreServices
import OrbitKit

public actor AppInventory {
    private let rules: RulePack
    private let runningBundleIDs: @Sendable () -> Set<String>
    private let palette = ["#7B61FF", "#5CE1E6", "#FF5FA2", "#34D399", "#FBBF24", "#2F80ED", "#A259FF", "#2496ED", "#07C160", "#31A8FF"]

    public init(rules: RulePack, runningBundleIDs: @escaping @Sendable () -> Set<String> = { [] }) {
        self.rules = rules
        self.runningBundleIDs = runningBundleIDs
    }

    private final class ResultBox: @unchecked Sendable {
        var results: [AppRecord?]
        var found = 0
        let lock = NSLock()
        init(count: Int) { results = Array(repeating: nil, count: count) }
        func set(_ rec: AppRecord?, at i: Int) -> Int {
            lock.lock(); defer { lock.unlock() }
            results[i] = rec
            if rec != nil { found += 1 }
            return found
        }
    }

    public func scan(progress: (@Sendable (AppScanProgress) -> Void)? = nil) -> [AppRecord] {
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications", NSHomeDirectory() + "/Applications/Setapp", "/Applications/Setapp"]
        let receiptResult = ProcessRunner.run("/usr/sbin/pkgutil", ["--pkgs"], timeout: 5)
        let receiptIDs = Set(receiptResult.stdout.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) })
        let running = runningBundleIDs()

        var urls: [URL] = []
        var seenPaths = Set<String>()
        for root in roots {
            guard FileUtil.isDirectory(URL(fileURLWithPath: root)) else { continue }
            let baseDepth = URL(fileURLWithPath: root).pathComponents.count
            // Top-level entries first: URL-based enumeration drops symlinked bundles such as
            // /Applications/Safari.app -> /System/..., which made the list look incomplete.
            let topNames = (try? FileUtil.fm.contentsOfDirectory(atPath: root)) ?? []
            for name in topNames where name.lowercased().hasSuffix(".app") {
                let standard = URL(fileURLWithPath: root + "/" + name).standardizedFileURL
                let std = standard.path
                if seenPaths.contains(std) { continue }
                seenPaths.insert(std)
                urls.append(URL(fileURLWithPath: root + "/" + name))
            }
            guard let en = FileUtil.fm.enumerator(at: URL(fileURLWithPath: root),
                                                  includingPropertiesForKeys: [.isDirectoryKey, .contentAccessDateKey],
                                                  options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in en {
                if Task.isCancelled { break }
                guard url.pathExtension.lowercased() == "app" else { continue }
                let depth = url.pathComponents.count - baseDepth
                if depth > 3 { en.skipDescendants(); continue }
                let std = url.standardizedFileURL.path
                if seenPaths.contains(std) { continue }
                seenPaths.insert(std)
                urls.append(url)
            }
        }
        let count = urls.count
        let box = ResultBox(count: count)
        let list = urls
        let ids = receiptIDs
        let run = running
        if count > 0 {
            DispatchQueue.concurrentPerform(iterations: count) { i in
                let rec = self.makeRecord(url: list[i], receiptIDs: ids, running: run, index: i)
                let found = box.set(rec, at: i)
                progress?(AppScanProgress(phase: "inventory", inspected: i + 1, found: found))
            }
        }
        let apps = box.results.compactMap { $0 }
        // Keep OrbitClean itself in the inventory for residue/orphan attribution; the UI
        // hides it from the uninstall list via AppModel.filteredApps.
        progress?(AppScanProgress(phase: "done", inspected: count, found: apps.count))
        CoreTrace.log("inventory inner done inspected=\(count) apps=\(apps.count)")
        return apps.sorted { $0.bundleSize > $1.bundleSize }
    }

    nonisolated private func makeRecord(url: URL, receiptIDs: Set<String>, running: Set<String>, index: Int) -> AppRecord? {
        guard let info = Self.bundleInfo(for: url) else { return nil }
        let bid = info["CFBundleIdentifier"] as? String
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        let version = (info["CFBundleShortVersionString"] as? String) ?? (info["CFBundleVersion"] as? String)
        var source: InstallSource = .thirdParty
        if url.path.hasPrefix("/System/") { source = .system }
        else if FileUtil.exists(url.appendingPathComponent("Contents/_MASReceipt/receipt")) { source = .appStore }
        else if url.path.contains("/Setapp/") { source = .setapp }
        else if let bid, receiptIDs.contains(bid) { source = .pkg }

        var isProtected = false
        if url.path.hasPrefix("/System/") { isProtected = true }
        if let bid, bid.hasPrefix("com.apple.") { isProtected = true }
        if rules.systemAppNames.contains(name) { isProtected = true }
        if source == .system { isProtected = true }
        // Never allow uninstalling OrbitClean itself.
        if url.path == Bundle.main.bundleURL.path || bid == Bundle.main.bundleIdentifier { isProtected = true }

        // System/protected bundles are shown with a lock and can never be removed, so skip
        // their potentially expensive recursive size calculation.
        let size = isProtected ? 0 : FileUtil.allocatedSize(url, includePackages: true)

        // Last used: Spotlight first, then executable access date as an estimate.
        var lastUsed: Date?
        var estimated = false
        if let md = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
           let d = MDItemCopyAttribute(md, kMDItemLastUsedDate) as? Date {
            lastUsed = d
        } else if let exeName = info["CFBundleExecutable"] as? String {
            let exe = url.appendingPathComponent("Contents/MacOS/\(exeName)")
            if let d = FileUtil.accessDate(exe) { lastUsed = d; estimated = true }
        }

        let team = isProtected ? nil : CodeSignInspector.signingInfo(url)?.teamID
        let installedAt = FileUtil.creationDate(url) ?? FileUtil.modificationDate(url)
        let short: String
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.count <= 2 { short = trimmed }
        else if trimmed.range(of: "[\\u4e00-\\u9fa5]", options: .regularExpression) != nil {
            short = String(trimmed.prefix(1))
        } else {
            short = String(trimmed.prefix(2))
        }

        let recID = Self.recordID(bundleID: bid, url: url)
        return AppRecord(id: recID, displayName: name, bundleID: bid,
                         bundleURL: url, version: version, bundleSize: size,
                         lastUsed: lastUsed, lastUsedEstimated: estimated, installedAt: installedAt,
                         source: source, isProtected: isProtected, teamID: team,
                         isRunning: bid.map { running.contains($0) } ?? false,
                         colorIndex: index, colorHex: palette[index % palette.count], shortName: short)
    }

    /// Reads bundle metadata, including iOS-wrapped apps whose real bundle lives under
    /// `Wrapper/*.app` (e.g. App Store mobile apps sideloaded on Apple Silicon).
    nonisolated private static func bundleInfo(for url: URL) -> [String: Any]? {
        if let info = FileUtil.bundleInfo(url) { return info }
        let wrapper = url.appendingPathComponent("Wrapper")
        if let items = try? FileManager.default.contentsOfDirectory(at: wrapper, includingPropertiesForKeys: nil) {
            for inner in items.sorted(by: { $0.path < $1.path }) where inner.pathExtension.lowercased() == "app" {
                if let info = FileUtil.bundleInfo(inner) { return info }
            }
        }
        return nil
    }

    /// Stable, unique row identity. Duplicate copies of the same app (e.g. "WeChat.app" and
    /// "WeChat 2.app" sharing one bundle ID) must not collide, otherwise SwiftUI's ForEach
    /// drops/renders blank rows for the duplicates.
    nonisolated public static func recordID(bundleID: String?, url: URL) -> String {
        let path = url.standardizedFileURL.path
        if let bid = bundleID, !bid.isEmpty { return "\(bid)@\(path)" }
        return "path-\(path)"
    }
}

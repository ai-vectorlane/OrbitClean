import Foundation
import UniformTypeIdentifiers
import OrbitKit

public enum LargeFileScanEvent: Sendable {
    case progress(scanned: Int, found: Int, currentRoot: String)
    case finished(LargeFileScanResult)
}

public struct FileClassifier: Sendable {
    public let rules: RulePack
    public init(rules: RulePack) { self.rules = rules }

    public func kind(for url: URL) -> FileKind {
        let ext = url.pathExtension.lowercased()
        if ext.isEmpty { return .other }
        if let mapped = rules.typeMap[ext], let k = FileKind(rawValue: mapped) { return k }
        if let ut = UTType(filenameExtension: ext) {
            if ut.conforms(to: .movie) || ut.conforms(to: .video) { return .video }
            if ut.conforms(to: .image) { return .image }
            if ut.conforms(to: .audio) { return .audio }
            if ut.conforms(to: .archive) { return .archive }
            if ut.conforms(to: .diskImage) { return .diskImage }
            if ut.conforms(to: .pdf) || ut.conforms(to: .text) || ut.conforms(to: .spreadsheet) || ut.conforms(to: .presentation) { return .document }
        }
        if ext == "dmg" || ext == "pkg" || ext == "mpkg" || ext == "xip" { return .installer }
        return .other
    }
}

public struct LargeFileScanner: Sendable {
    public let rules: RulePack
    public let classifier: FileClassifier

    public init(rules: RulePack) {
        self.rules = rules
        self.classifier = FileClassifier(rules: rules)
    }

    public static func defaultThresholds() -> [Int64] {
        [50 * 1_048_576, 100 * 1_048_576, 500 * 1_048_576, 1024 * 1_048_576]
    }

    public func scan(roots: [URL], threshold: Int64, whitelist: [String] = []) -> AsyncStream<LargeFileScanEvent> {
        let rules = self.rules
        let classifier = self.classifier
        return AsyncStream { continuation in
            let task = Task.detached(priority: .userInitiated) {
                let start = Date()
                let result = Self.scanSync(roots: roots, threshold: threshold, whitelist: whitelist,
                                           rules: rules, classifier: classifier) { scanned, found, root in
                    continuation.yield(.progress(scanned: scanned, found: found, currentRoot: root))
                }
                continuation.yield(.finished(result))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func scanSync(roots: [URL], threshold: Int64, whitelist: [String], rules: RulePack,
                         classifier: FileClassifier,
                         progress: @escaping @Sendable (Int, Int, String) -> Void) -> LargeFileScanResult {
        let start = Date()
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let blocked = rules.protectedPaths.map { PathUtil.url($0).path }
        let wl = whitelist.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        // Keep the per-entry key set as small as possible: enumerator prefetches these values for
        // every single file, and cloud/volume keys in particular are expensive to resolve.
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey,
                                      .totalFileAllocatedSizeKey, .fileSizeKey]
        let keySet = Set(keys)
        let detailKeys: Set<URLResourceKey> = [.contentAccessDateKey, .contentModificationDateKey,
                                               .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]
        var volumeByDevice: [dev_t: String] = [:]
        var files: [LargeFile] = []
        var unreadable: [String] = []
        var identities = Set<String>()
        var scanned = 0
        var deduped = 0
        var lastReport = Date.distantPast

        func isBlocked(_ path: String) -> Bool {
            if blocked.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
            if wl.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) { return true }
            return false
        }

        for root in roots {
            if Task.isCancelled { break }
            let rootPath = root.standardizedFileURL.path
            guard fm.fileExists(atPath: rootPath) else { continue }
            guard fm.isReadableFile(atPath: rootPath) else { unreadable.append(rootPath); continue }
            guard !isBlocked(rootPath) else { continue }
            var rootDevice: dev_t = 0
            if let rootVals = try? root.standardizedFileURL.resourceValues(forKeys: [.volumeUUIDStringKey]),
               let uuid = rootVals.volumeUUIDString {
                var rst = stat()
                if lstat(rootPath, &rst) == 0 {
                    rootDevice = rst.st_dev
                    volumeByDevice[rst.st_dev] = uuid
                }
            }
            var enumErrors = 0
            guard let en = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                         options: [.skipsHiddenFiles, .skipsPackageDescendants],
                                         errorHandler: { _, _ in enumErrors += 1; return true }) else { continue }
            for case let url as URL in en {
                if Task.isCancelled { break }
                scanned += 1
                if scanned % 128 == 0 {
                    let now = Date()
                    if now.timeIntervalSince(lastReport) > 0.12 {
                        lastReport = now
                        progress(scanned, files.count, rootPath)
                    }
                }
                let path = url.path
                if isBlocked(path) { continue }
                guard let values = try? url.resourceValues(forKeys: keySet) else { continue }
                if values.isSymbolicLink == true { continue }
                let isDir = values.isDirectory == true
                let isPkg = values.isPackage == true
                if isDir && !isPkg { continue }
                if values.isRegularFile != true && !isPkg { continue }
                let logical = Int64(values.fileSize ?? 0)
                let allocated = Int64(values.totalFileAllocatedSize ?? values.fileSize ?? 0)
                let size = max(allocated, 0)
                if size < threshold { continue }

                var st = stat()
                let statOK = lstat(path, &st) == 0
                let identity = statOK ? "\(st.st_dev):\(st.st_ino)" : "path:\(path)"
                if !identities.insert(identity).inserted {
                    deduped += 1
                    continue
                }
                let detail = (try? url.resourceValues(forKeys: detailKeys)) ?? URLResourceValues()
                var volumeID = "unknown"
                if statOK {
                    if let cached = volumeByDevice[st.st_dev] { volumeID = cached }
                    else if let rootVal = try? root.standardizedFileURL.resourceValues(forKeys: [.volumeUUIDStringKey]),
                            let uuid = rootVal.volumeUUIDString {
                        volumeByDevice[st.st_dev] = uuid
                        volumeID = uuid
                    }
                }

                let ext = url.pathExtension.lowercased()
                let isAppBundle = isPkg && ext == "app"
                let lowerPath = path.lowercased()
                let inApplications = lowerPath.hasPrefix("/applications/") || lowerPath.hasPrefix(home.lowercased() + "/applications/")
                let kind = isAppBundle ? FileKind.installer : classifier.kind(for: url)
                let accessible = detail.contentAccessDate
                let now = Date()
                var tags: [LargeFileTag] = []
                if isAppBundle { tags.append(.appBundle) }
                if let accessible, now.timeIntervalSince(accessible) > 365 * 86400 { tags.append(.stale) }
                if lowerPath.contains("/library/caches/") || lowerPath.contains("/library/logs/") { tags.append(.rebuildable) }
                if kind == .installer, !isAppBundle { tags.append(.installer) }
                if detail.isUbiquitousItem == true {
                    if let status = detail.ubiquitousItemDownloadingStatus, status != .current {
                        tags.append(.onlyCloud)
                    }
                }
                if statOK && st.st_nlink > 1 { tags.append(.sharedBlocks) }

                let deletable = !isAppBundle && !inApplications && !tags.contains(.onlyCloud)
                files.append(LargeFile(name: url.lastPathComponent, url: url.standardizedFileURL, size: size,
                                       logicalSize: logical, kind: kind, modifiedAt: detail.contentModificationDate,
                                       accessedAt: accessible, tags: tags, isDeletable: deletable,
                                       isAppBundle: isAppBundle || inApplications && ext == "app",
                                       volumeID: volumeID,
                                       fileIdentity: identity,
                                       parentPath: PathUtil.pretty(url.deletingLastPathComponent())))
            }
            if enumErrors > 0 { unreadable.append(rootPath) }
        }
        files.sort { $0.size > $1.size }
        return LargeFileScanResult(files: files, unreadableRoots: unreadable, scannedCount: scanned,
                                   elapsed: Date().timeIntervalSince(start), dedupedCount: deduped)
    }
}

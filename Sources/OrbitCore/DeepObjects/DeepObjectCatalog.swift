import Foundation
import OrbitKit

/// A single candidate entry discovered in `~/Library`, `/Library`, plugin hosts,
/// launchd directories, login items, system extensions or pkg receipts.
public struct IndexEntry: Sendable, Hashable {
    public enum Kind: String, Sendable {
        case library, plugin, launchd, loginItem, systemExtension, receiptFile, receipt, screenSaver, privilegedHelper
    }

    public var kind: Kind
    public var url: URL
    public var name: String
    public var category: FileCategory
    public var size: Int64
    public var modifiedAt: Date?
    public var isDirectory: Bool
    public var requiresAuth: Bool
    public var isSystemScoped: Bool
    public var bundleID: String?          // plugin Info.plist id / container owner / system ext bundle id
    public var launchLabel: String?
    public var programPath: String?
    public var runtimeAction: RuntimeAction
    public var deepKind: DeepObjectKind?
    public var isRegistrationOnly: Bool
    public var isCurrentSaver: Bool
    public var receiptID: String?
    public var receiptFiles: [String]
    public var teamID: String?
    public var isSharedCandidate: Bool
    public var noteKey: String?

    public init(kind: Kind, url: URL, name: String, category: FileCategory, size: Int64, modifiedAt: Date?,
                isDirectory: Bool, requiresAuth: Bool, isSystemScoped: Bool, bundleID: String?, launchLabel: String?,
                programPath: String?, runtimeAction: RuntimeAction, deepKind: DeepObjectKind?, isRegistrationOnly: Bool,
                isCurrentSaver: Bool, receiptID: String?, receiptFiles: [String], teamID: String?,
                isSharedCandidate: Bool, noteKey: String?) {
        self.kind = kind; self.url = url; self.name = name; self.category = category; self.size = size
        self.modifiedAt = modifiedAt; self.isDirectory = isDirectory; self.requiresAuth = requiresAuth
        self.isSystemScoped = isSystemScoped; self.bundleID = bundleID; self.launchLabel = launchLabel
        self.programPath = programPath; self.runtimeAction = runtimeAction; self.deepKind = deepKind
        self.isRegistrationOnly = isRegistrationOnly; self.isCurrentSaver = isCurrentSaver; self.receiptID = receiptID
        self.receiptFiles = receiptFiles; self.teamID = teamID; self.isSharedCandidate = isSharedCandidate
        self.noteKey = noteKey
    }

    public func hash(into hasher: inout Hasher) { hasher.combine(url.path); hasher.combine(kind.rawValue) }
    public static func == (lhs: IndexEntry, rhs: IndexEntry) -> Bool { lhs.url.path == rhs.url.path && lhs.kind == rhs.kind }
}

public struct ResidueIndex: Sendable {
    public var entries: [IndexEntry] = []
    public var receiptFileOwners: [String: [String]] = [:]  // path -> receipt ids
    public var unreadableRoots: [String] = []
    public var builtAt: Date = Date()
    public var installedBundleIDs: Set<String> = []

    public init() {}

    public mutating func merge(_ other: ResidueIndex) {
        entries.append(contentsOf: other.entries)
        unreadableRoots.append(contentsOf: other.unreadableRoots)
        for (k, v) in other.receiptFileOwners {
            receiptFileOwners[k, default: []].append(contentsOf: v)
        }
    }
}

public actor DeepObjectCatalog {
    private let rules: RulePack
    private let rootProvider: @Sendable () -> String
    private let processRunner: @Sendable (String, [String], TimeInterval) -> ProcessResult

    public init(rules: RulePack,
                rootProvider: @escaping @Sendable () -> String = { NSHomeDirectory() },
                processRunner: @escaping @Sendable (String, [String], TimeInterval) -> ProcessResult = { ProcessRunner.run($0, $1, timeout: $2) }) {
        self.rules = rules
        self.rootProvider = rootProvider
        self.processRunner = processRunner
    }

    // MARK: Plugin hosts

    public func scanPluginHosts() -> [IndexEntry] {
        var out: [IndexEntry] = []
        for host in rules.pluginHosts {
            let hostURL = PathUtil.url(host.path)
            guard FileUtil.isDirectory(hostURL) else { continue }
            let exts = Set(host.extensions.map { $0.lowercased() })
            let depthLimit = host.depthLimit ?? 2
            let children = (try? FileUtil.fm.contentsOfDirectory(at: hostURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for child in children {
                let ext = child.pathExtension.lowercased()
                if exts.contains(ext) && FileUtil.isDirectory(child) {
                    if let entry = makePluginEntry(child, host: host) { out.append(entry) }
                    continue
                }
                // Some hosts nest vendor folders (e.g. Audio/Plug-Ins or Application Support subfolders)
                if depthLimit >= 2, FileUtil.isDirectory(child), !["Contents"].contains(child.lastPathComponent) {
                    let grand = (try? FileUtil.fm.contentsOfDirectory(at: child, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                    for g in grand where exts.contains(g.pathExtension.lowercased()) && FileUtil.isDirectory(g) {
                        if let entry = makePluginEntry(g, host: host) { out.append(entry) }
                    }
                }
            }
        }
        return out
    }

    private func makePluginEntry(_ url: URL, host: PluginHostRule) -> IndexEntry? {
        let info = FileUtil.bundleInfo(url)
        let bid = info?["CFBundleIdentifier"] as? String
        let isSaver = url.pathExtension.lowercased() == "saver"
        let currentSaver = isSaver ? Self.currentScreenSaverModule(processRunner) : nil
        let isCurrent = isSaver && Self.saverMatches(url: url, info: info, currentModule: currentSaver)
        var kind = IndexEntry.Kind.plugin
        var deep = DeepObjectKind(rawValue: host.deepKind)
        if isSaver { kind = .screenSaver; deep = .screenSaver }
        let cat = FileCategory(rawValue: host.category) ?? .extensions
        let size = FileUtil.allocatedSize(url)
        return IndexEntry(kind: kind, url: url, name: url.lastPathComponent, category: cat, size: size,
                          modifiedAt: FileUtil.modificationDate(url), isDirectory: true,
                          requiresAuth: host.requiresAuth, isSystemScoped: host.scope == "system",
                          bundleID: bid, launchLabel: nil, programPath: nil,
                          runtimeAction: cat == .quickLook ? .unregisterPlugin : .none,
                          deepKind: deep, isRegistrationOnly: false, isCurrentSaver: isCurrent,
                          receiptID: nil, receiptFiles: [], teamID: nil, isSharedCandidate: false,
                          noteKey: isCurrent ? "note.currentSaver" : nil)
    }

    public static func currentScreenSaverModule(_ runner: @Sendable (String, [String], TimeInterval) -> ProcessResult) -> String? {
        let r = runner("/usr/bin/defaults", ["read", "com.apple.screensaver", "moduleName"], 3)
        guard r.succeeded else { return nil }
        return r.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func saverMatches(url: URL, info: [String: Any]?, currentModule: String?) -> Bool {
        guard let current = currentModule, !current.isEmpty else { return false }
        let base = url.deletingPathExtension().lastPathComponent
        if current == base { return true }
        if current.contains(base) { return true }
        if let bid = info?["CFBundleIdentifier"] as? String, current == bid { return true }
        return false
    }

    // MARK: Launch agents / daemons

    public func scanLaunchd() -> [IndexEntry] {
        var out: [IndexEntry] = []
        let dirs: [(path: String, category: FileCategory, auth: Bool, action: RuntimeAction, deep: DeepObjectKind)] = [
            ("~/Library/LaunchAgents", .launchAgents, false, .bootoutGui, .launchAgent),
            ("/Library/LaunchAgents", .launchAgents, true, .bootoutSystem, .launchAgent),
            ("/Library/LaunchDaemons", .launchDaemons, true, .bootoutSystem, .launchDaemon)
        ]
        for d in dirs {
            let dirURL = PathUtil.url(d.path)
            guard FileUtil.isDirectory(dirURL) else { continue }
            let files = (try? FileUtil.fm.contentsOfDirectory(at: dirURL, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for f in files where f.pathExtension.lowercased() == "plist" {
                guard let plist = FileUtil.readPlist(f) else { continue }
                let label = plist["Label"] as? String
                var program = plist["Program"] as? String
                if program == nil, let args = plist["ProgramArguments"] as? [String], let first = args.first {
                    program = first
                }
                let programURL = program.map { URL(fileURLWithPath: $0) }
                out.append(IndexEntry(kind: .launchd, url: f, name: f.lastPathComponent, category: d.category,
                                      size: max(1, FileUtil.allocatedSize(f)), modifiedAt: FileUtil.modificationDate(f),
                                      isDirectory: false, requiresAuth: d.auth, isSystemScoped: d.auth,
                                      bundleID: nil, launchLabel: label, programPath: program,
                                      runtimeAction: d.action, deepKind: d.deep, isRegistrationOnly: false,
                                      isCurrentSaver: false, receiptID: nil, receiptFiles: [], teamID: nil,
                                      isSharedCandidate: false, noteKey: nil))
                // Executable outside any .app bundle and outside standard bin dirs is also an owned file.
                if let programURL, FileUtil.exists(programURL), !programURL.path.contains(".app/"),
                   Self.isDeletableProgramLocation(programURL) {
                    out.append(IndexEntry(kind: .launchd, url: programURL, name: programURL.lastPathComponent,
                                          category: d.category, size: FileUtil.allocatedSize(programURL),
                                          modifiedAt: FileUtil.modificationDate(programURL), isDirectory: FileUtil.isDirectory(programURL),
                                          requiresAuth: d.auth, isSystemScoped: d.auth, bundleID: nil,
                                          launchLabel: label, programPath: program, runtimeAction: .none,
                                          deepKind: d.deep, isRegistrationOnly: false, isCurrentSaver: false,
                                          receiptID: nil, receiptFiles: [], teamID: nil, isSharedCandidate: false,
                                          noteKey: "note.programOfAgent"))
                }
            }
        }
        return out
    }

    static func isDeletableProgramLocation(_ url: URL) -> Bool {
        let p = url.path
        let allowed = ["/Library/PrivilegedHelperTools/", "/Library/Application Support/", "/usr/local/bin/", "/usr/local/sbin/", "/opt/homebrew/bin/"]
        return allowed.contains { p.hasPrefix($0) } || p.hasPrefix(NSHomeDirectory() + "/Library/")
    }

    // MARK: Login items (legacy plist + BTM dump best-effort)

    public func scanLoginItems() -> [IndexEntry] {
        var out: [IndexEntry] = []
        let legacyURL = PathUtil.url("~/Library/Preferences/com.apple.loginitems.plist")
        if let plist = FileUtil.readPlist(legacyURL), let items = plist["LoginItems"] as? [[String: Any]] {
            for it in items {
                var path = it["Path"] as? String
                if path == nil, let alias = it["Alias"] as? Data {
                    path = String(data: alias, encoding: .utf8)?.trimmingCharacters(in: .controlCharacters)
                }
                guard let p = path, p.hasPrefix("/") else { continue }
                let u = URL(fileURLWithPath: p)
                out.append(IndexEntry(kind: .loginItem, url: u, name: it["Name"] as? String ?? u.lastPathComponent,
                                      category: .loginItems, size: FileUtil.exists(u) ? FileUtil.allocatedSize(u) : 0,
                                      modifiedAt: FileUtil.modificationDate(u), isDirectory: FileUtil.isDirectory(u),
                                      requiresAuth: false, isSystemScoped: false, bundleID: nil, launchLabel: nil,
                                      programPath: p, runtimeAction: .unloadLoginItem, deepKind: .loginItem,
                                      isRegistrationOnly: false, isCurrentSaver: false, receiptID: nil,
                                      receiptFiles: [], teamID: nil, isSharedCandidate: false, noteKey: "note.loginItemBTM"))
            }
        }
        // BTM dump is best-effort; needs no write access to the protected database.
        let r = processRunner("/usr/bin/sfltool", ["dumpbtm"], 0.8)
        if r.succeeded, !r.stdout.isEmpty {
            var currentURL: String?
            var currentID: String?
            var currentTeam: String?
            func flush() {
                guard let urlStr = currentURL, urlStr.hasPrefix("/") else { currentURL = nil; currentID = nil; currentTeam = nil; return }
                let u = URL(fileURLWithPath: urlStr)
                if !out.contains(where: { $0.url.path == u.path }) {
                    out.append(IndexEntry(kind: .loginItem, url: u, name: u.lastPathComponent, category: .loginItems,
                                          size: FileUtil.exists(u) ? FileUtil.allocatedSize(u) : 0,
                                          modifiedAt: FileUtil.modificationDate(u), isDirectory: FileUtil.isDirectory(u),
                                          requiresAuth: false, isSystemScoped: false, bundleID: currentID, launchLabel: nil,
                                          programPath: urlStr, runtimeAction: .unloadLoginItem, deepKind: .loginItem,
                                          isRegistrationOnly: false, isCurrentSaver: false, receiptID: nil,
                                          receiptFiles: [], teamID: currentTeam, isSharedCandidate: false,
                                          noteKey: "note.loginItemBTM"))
                }
                currentURL = nil; currentID = nil; currentTeam = nil
            }
            for raw in r.stdout.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("URL:") { flush(); currentURL = line.replacingOccurrences(of: "URL:", with: "").trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("Bundle Identifier:") { currentID = line.replacingOccurrences(of: "Bundle Identifier:", with: "").trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("Team Identifier:") { currentTeam = line.replacingOccurrences(of: "Team Identifier:", with: "").trimmingCharacters(in: .whitespaces) }
            }
            flush()
        }
        return out
    }

    // MARK: System extensions

    public func scanSystemExtensions() -> [IndexEntry] {
        let r = processRunner("/usr/bin/systemextensionsctl", ["list"], 4)
        guard r.succeeded, !r.stdout.isEmpty else { return [] }
        var out: [IndexEntry] = []
        let regex = try? NSRegularExpression(pattern: "\\(([A-Z0-9]{10})\\)\\s+([A-Za-z0-9_.\\-]+)")
        let ns = r.stdout as NSString
        if let regex {
            let matches = regex.matches(in: r.stdout, range: NSRange(location: 0, length: ns.length))
            for m in matches where m.numberOfRanges >= 3 {
                let team = ns.substring(with: m.range(at: 1))
                let bid = ns.substring(with: m.range(at: 2))
                let synthetic = URL(fileURLWithPath: "/systemextensions/\(bid)")
                out.append(IndexEntry(kind: .systemExtension, url: synthetic, name: bid, category: .systemExtensions,
                                      size: 0, modifiedAt: nil, isDirectory: false, requiresAuth: true,
                                      isSystemScoped: true, bundleID: bid, launchLabel: nil, programPath: nil,
                                      runtimeAction: .deactivateSystemExt, deepKind: .systemExtension,
                                      isRegistrationOnly: true, isCurrentSaver: false, receiptID: nil,
                                      receiptFiles: [], teamID: team, isSharedCandidate: false, noteKey: "note.systemExtension"))
            }
        }
        return out
    }

    // MARK: pkg receipts

    public func scanReceipts(matching bundleIDs: Set<String>) -> (entries: [IndexEntry], owners: [String: [String]]) {
        guard !bundleIDs.isEmpty else { return ([], [:]) }
        let r = processRunner("/usr/sbin/pkgutil", ["--pkgs"], 6)
        guard r.succeeded else { return ([], [:]) }
        let pkgs = r.stdout.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var entries: [IndexEntry] = []
        var owners: [String: [String]] = [:]
        let pluginHostPaths = rules.pluginHosts.map { PathUtil.url($0.path).path }
        for pkg in pkgs {
            // Receipt identifier must equal or prefix-match an installed bundle ID.
            let matched = bundleIDs.contains(pkg) || bundleIDs.contains { pkg.hasPrefix($0 + ".") || $0.hasPrefix(pkg + ".") }
            guard matched else { continue }
            let info = processRunner("/usr/sbin/pkgutil", ["--pkg-info-plist", pkg], 4)
            var installLocation = "/"
            if info.succeeded, let data = info.stdout.data(using: .utf8),
               let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
                installLocation = (pl["install-location"] as? String) ?? "/"
            }
            let files = processRunner("/usr/sbin/pkgutil", ["--files", pkg], 6)
            var paths: [String] = []
            var pkgSeen = Set<String>()
            if files.succeeded {
                for line in files.stdout.split(separator: "\n") {
                    let rel = String(line)
                    if rel.isEmpty { continue }
                    let full: String
                    if rel.hasPrefix("/") { full = rel }
                    else if rel.hasPrefix(".") { continue }
                    else { full = (installLocation as NSString).appendingPathComponent(rel) }
                    let std = URL(fileURLWithPath: full).standardizedFileURL.path
                    // Receipt BOMs contain both the shared plugin host directory itself and every
                    // file inside the installed plugin bundle. Never target the host directory
                    // (e.g. /Library/Audio/Plug-Ins/HAL); target the plugin bundle root instead
                    // so uninstall removes exactly what the package installed.
                    var candidate = std
                    if let host = pluginHostPaths.first(where: { std.hasPrefix($0 + "/") }) {
                        let rest = String(std.dropFirst(host.count + 1))
                        guard let first = rest.split(separator: "/").first else { continue }
                        candidate = (host as NSString).appendingPathComponent(String(first))
                    } else if pluginHostPaths.contains(std) {
                        continue
                    }
                    // Receipt directory entries (other than collapsed plugin bundle roots) are
                    // skipped so shared parent folders are never stage targets.
                    let u = URL(fileURLWithPath: candidate)
                    guard FileUtil.exists(u) else { continue }
                    let isPluginBundleRoot = pluginHostPaths.contains { candidate.hasPrefix($0 + "/") }
                    if !isPluginBundleRoot && FileUtil.isDirectory(u) { continue }
                    guard pkgSeen.insert(candidate).inserted else { continue }
                    paths.append(candidate)
                    owners[candidate, default: []].append(pkg)
                }
            }
            // Receipt metadata itself is never deleted; only listed payload files are candidates.
            for p in paths {
                let u = URL(fileURLWithPath: p)
                guard FileUtil.exists(u) else { continue }
                let isSystem = p.hasPrefix("/usr/") || p.hasPrefix("/Library/") || p.hasPrefix("/opt/")
                entries.append(IndexEntry(kind: .receiptFile, url: u, name: u.lastPathComponent, category: .receiptFiles,
                                          size: FileUtil.allocatedSize(u), modifiedAt: FileUtil.modificationDate(u),
                                          isDirectory: FileUtil.isDirectory(u), requiresAuth: isSystem,
                                          isSystemScoped: isSystem, bundleID: pkg, launchLabel: nil,
                                          programPath: nil, runtimeAction: .none, deepKind: .receiptFile,
                                          isRegistrationOnly: false, isCurrentSaver: false, receiptID: pkg,
                                          receiptFiles: [], teamID: nil, isSharedCandidate: false,
                                          noteKey: "note.receiptFile"))
            }
        }
        return (entries, owners)
    }
}

public actor ResidueIndexBuilder {
    private let rules: RulePack
    private let catalog: DeepObjectCatalog

    public init(rules: RulePack, catalog: DeepObjectCatalog) {
        self.rules = rules
        self.catalog = catalog
    }

    /// Builds the library index and merges deep objects for an installed app set.
    public func build(installedApps: [AppRecord], progress: (@Sendable (Int) -> Void)? = nil) async -> ResidueIndex {
        var index = ResidueIndex()
        index.installedBundleIDs = Set(installedApps.compactMap { $0.bundleID })
        let home = NSHomeDirectory()

        struct LibTask {
            let item: URL
            let name: String
            let category: FileCategory
            let isSystem: Bool
            let requiresAuth: Bool
        }
        var tasks: [LibTask] = []
        var seenPaths = Set<String>()
        let tLib = Date()
        for rule in rules.libraryPaths {
            if Task.isCancelled { break }
            var scopes: [(String, Bool)] = []
            if let up = rule.userPath, !rule.requiresAuth { scopes.append((up, false)) }
            // System paths are covered by the dedicated rule that has no userPath.
            if let sp = rule.systemPath, rule.userPath == nil { scopes.append((sp, true)) }
            for (rawPath, isSystem) in scopes {
                let dirPath = PathUtil.url(rawPath).path
                if seenPaths.contains("\(rule.id)|\(dirPath)") { continue }
                seenPaths.insert("\(rule.id)|\(dirPath)")
                guard FileUtil.isDirectory(URL(fileURLWithPath: dirPath)) else { continue }
                let items = (try? FileUtil.fm.contentsOfDirectory(at: URL(fileURLWithPath: dirPath),
                                                                   includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []
                if items.isEmpty {
                    if !FileUtil.fm.isReadableFile(atPath: dirPath) { index.unreadableRoots.append(PathUtil.pretty(URL(fileURLWithPath: dirPath))) }
                    continue
                }
                let cat = FileCategory(rawValue: rule.category) ?? .other
                if cat == .launchAgents || cat == .launchDaemons { continue } // handled by launchd scanner with Label/Program
                for item in items {
                    let name = item.lastPathComponent
                    if name == ".DS_Store" { continue }
                    tasks.append(LibTask(item: item, name: name, category: cat, isSystem: isSystem,
                                         requiresAuth: isSystem || rule.requiresAuth))
                }
            }
        }
        let taskCount = tasks.count
        if taskCount > 0 {
            let sizes = UnsafeMutableBufferPointer<Int64>.allocate(capacity: taskCount)
            sizes.initialize(repeating: 0)
            let taskList = tasks
            DispatchQueue.concurrentPerform(iterations: taskCount) { i in
                sizes[i] = FileUtil.allocatedSize(taskList[i].item)
            }
            for i in 0..<taskCount {
                let t = tasks[i]
                var entry = IndexEntry(kind: .library, url: t.item, name: t.name, category: t.category, size: sizes[i],
                                       modifiedAt: FileUtil.modificationDate(t.item), isDirectory: FileUtil.isDirectory(t.item),
                                       requiresAuth: t.requiresAuth, isSystemScoped: t.isSystem,
                                       bundleID: nil, launchLabel: nil, programPath: nil,
                                       runtimeAction: .none, deepKind: nil, isRegistrationOnly: false,
                                       isCurrentSaver: false, receiptID: nil, receiptFiles: [], teamID: nil,
                                       isSharedCandidate: false, noteKey: nil)
                if t.category == .containers {
                    let meta = t.item.appendingPathComponent(".com.apple.containermanagerd.metadata.plist")
                    if let pl = FileUtil.readPlist(meta) {
                        entry.bundleID = (pl["MCMMetadataIdentifier"] as? String) ?? entry.bundleID
                    }
                }
                index.entries.append(entry)
            }
            sizes.deallocate()
        }
        _ = home
        CoreTrace.log("library scan \(String(format: "%.2f", Date().timeIntervalSince(tLib)))s entries=\(index.entries.count)")
        progress?(30)

        // Deep objects
        let tPlugins = Date()
        let plugins = Task.isCancelled ? [] : await catalog.scanPluginHosts()
        CoreTrace.log("scanPluginHosts \(String(format: "%.2f", Date().timeIntervalSince(tPlugins)))s n=\(plugins.count)")
        progress?(50)
        let tLaunchd = Date()
        let launchd = Task.isCancelled ? [] : await catalog.scanLaunchd()
        CoreTrace.log("scanLaunchd \(String(format: "%.2f", Date().timeIntervalSince(tLaunchd)))s n=\(launchd.count)")
        progress?(62)
        let tLogin = Date()
        let loginItems = Task.isCancelled ? [] : await catalog.scanLoginItems()
        CoreTrace.log("scanLoginItems \(String(format: "%.2f", Date().timeIntervalSince(tLogin)))s n=\(loginItems.count)")
        progress?(70)
        let tSys = Date()
        let sysExt = Task.isCancelled ? [] : await catalog.scanSystemExtensions()
        CoreTrace.log("scanSystemExtensions \(String(format: "%.2f", Date().timeIntervalSince(tSys)))s n=\(sysExt.count)")
        progress?(74)
        let tReceipts = Date()
        let receipts: (entries: [IndexEntry], owners: [String: [String]])
        if Task.isCancelled {
            receipts = ([], [:])
        } else {
            receipts = await catalog.scanReceipts(matching: index.installedBundleIDs)
        }
        CoreTrace.log("scanReceipts \(String(format: "%.2f", Date().timeIntervalSince(tReceipts)))s n=\(receipts.entries.count)")
        progress?(80)

        index.entries.append(contentsOf: plugins)
        index.entries.append(contentsOf: launchd)
        index.entries.append(contentsOf: loginItems)
        index.entries.append(contentsOf: sysExt)
        index.entries.append(contentsOf: receipts.entries)
        index.receiptFileOwners = receipts.owners
        index.builtAt = Date()
        progress?(100)
        return index
    }
}

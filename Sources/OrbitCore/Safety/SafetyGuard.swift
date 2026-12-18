import Foundation
import Security
import Darwin
import OrbitKit

public enum SafetyError: Error, Equatable {
    case protectedPath(String)
    case outsideAllowedRoots(String)
    case symlinkRejected(String)
    case whitelisted(String)
    case notFound(String)

    public var reason: GuardReason {
        switch self {
        case .protectedPath: return .protectedDomain
        case .outsideAllowedRoots: return .outsideAllowedRoots
        case .symlinkRejected: return .symlinkRejected
        case .whitelisted: return .whitelisted
        case .notFound: return .notFound
        }
    }
}

public struct SafetyPolicy: Sendable {
    public let rules: RulePack
    public let allowedRoots: [String]
    public let hardBlocked: [String]
    public let whitelist: [String]

    public init(rules: RulePack, whitelist: [String] = [], extraRoots: [String] = []) {
        self.rules = rules
        self.whitelist = whitelist.map { PathUtil.url($0).path }
        var roots = ["~/Library", "/Library", "/Applications", "~/Applications"].map { PathUtil.url($0).path }
        for r in extraRoots {
            let p = PathUtil.url(r).path
            // User-authorized scan roots only; system locations are never appended.
            if !p.hasPrefix("/System") && !p.hasPrefix("/usr") && !p.hasPrefix("/bin") && !p.hasPrefix("/sbin") && !p.hasPrefix("/etc") && !p.hasPrefix("/var/db") {
                roots.append(p)
            }
        }
        self.allowedRoots = roots
        self.hardBlocked = rules.protectedPaths.map { PathUtil.url($0).path }
    }

    public func isHardBlocked(_ path: String) -> Bool {
        for blocked in hardBlocked {
            if path == blocked || path.hasPrefix(blocked + "/") { return true }
        }
        return false
    }

    public func isWhitelisted(_ path: String) -> Bool {
        for w in whitelist {
            if path == w || path.hasPrefix(w + "/") { return true }
        }
        return false
    }

    /// Detects paths nested inside a bundle that is not the bundle root itself
    /// (e.g. `/Applications/Other.app/Contents/...` must never be targeted directly).
    public func isInsideForeignBundle(_ path: String) -> Bool {
        let comps = path.split(separator: "/").map(String.init)
        for (i, c) in comps.enumerated() where c.hasSuffix(".app") {
            if i < comps.count - 1 { return true }
        }
        return false
    }

    /// Lexical + symlink-parent validation. The final component itself must not be a symlink.
    public func validate(_ rawURL: URL, planScoped: Set<String> = []) throws {
        let url = rawURL.standardizedFileURL
        let path = url.path
        if !FileManager.default.fileExists(atPath: path) {
            throw SafetyError.notFound(path)
        }
        if isWhitelisted(path) { throw SafetyError.whitelisted(path) }

        // Resolve the parent directory to catch symlinked parent escapes; never follow the leaf.
        let parentResolved = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
        let leaf = url.lastPathComponent
        let resolved = (parentResolved as NSString).appendingPathComponent(leaf)
        let candidates = [path, resolved]

        for c in candidates {
            if isHardBlocked(c) { throw SafetyError.protectedPath(c) }
            if isInsideForeignBundle(c) { throw SafetyError.protectedPath(c) }
        }

        let scoped = planScoped.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        let inScoped = scoped.contains(path) || scoped.contains(resolved)
        // Both the lexical path and the symlink-resolved path must stay inside an allowed root; otherwise a
        // symlinked parent directory inside an allowed root could be used to escape it.
        let lexicalInRoot = allowedRoots.contains { PathUtil.isInside(path, root: $0) && path != $0 }
        let resolvedInRoot = allowedRoots.contains { PathUtil.isInside(resolved, root: $0) && resolved != $0 }
        guard (lexicalInRoot && resolvedInRoot) || inScoped else { throw SafetyError.outsideAllowedRoots(path) }

        if FileUtil.isSymlink(url) { throw SafetyError.symlinkRejected(path) }
    }

    public static func isBundleLike(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        return ["app", "bundle", "plugin", "saver", "prefpane", "qlgenerator", "mdimporter", "appex", "kext", "framework", "dylib", "vst", "vst3", "component", "inputmethod", "colorpicker", "osax", "mailbundle", "workflow", "service"].contains(ext)
    }
}

// MARK: - Code signing

public enum CodeSignInspector {
    public struct SigningInfo: Sendable {
        public let identifier: String?
        public let teamID: String?
        public let isAppleSigned: Bool
    }

    /// Verifies whether the code at `url` satisfies the `anchor apple` requirement.
    public static func isAppleSigned(_ url: URL) -> Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let code = staticCode else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, SecCSFlags(), &requirement) == errSecSuccess,
              let req = requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), req) == errSecSuccess
    }

    public static func signingInfo(_ url: URL) -> SigningInfo? {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, SecCSFlags(), &staticCode) == errSecSuccess,
              let code = staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(code, flags, &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return nil }
        let identifier = dict[kSecCodeInfoIdentifier as String] as? String
        let team = dict[kSecCodeInfoTeamIdentifier as String] as? String
        let apple = isAppleSigned(url)
        return SigningInfo(identifier: identifier, teamID: team, isAppleSigned: apple)
    }
}

// MARK: - In-use inspection (open vnodes)

public actor InUseInspector {
    private var cached: (date: Date, paths: Set<String>?)?

    /// Returns paths of files currently held open by any process (excluding this process).
    /// Returns nil when the kernel query is unavailable; callers must treat nil as "unknown".
    public func snapshot(maxAge: TimeInterval = 1.2) -> Set<String>? {
        if let cached, Date().timeIntervalSince(cached.date) < maxAge { return cached.paths }
        let paths = Self.collectOpenPaths()
        cached = (Date(), paths)
        return paths
    }

    public static func collectOpenPaths() -> Set<String>? {
        let pidCount = proc_listallpids(nil, 0)
        guard pidCount > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(pidCount) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard filled > 0 else { return nil }
        let selfPID = getpid()
        var result = Set<String>()
        var anySuccess = false

        for pid in pids.prefix(Int(filled)) where pid > 0 && pid != selfPID {
            let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
            guard bufferSize > 0 else { continue }
            let count = Int(bufferSize) / MemoryLayout<proc_fdinfo>.size + 16
            var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
            let gotBytes = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(count * MemoryLayout<proc_fdinfo>.size))
            guard gotBytes > 0 else { continue }
            anySuccess = true
            let fdCount = Int(gotBytes) / MemoryLayout<proc_fdinfo>.size
            for i in 0..<fdCount where fds[i].proc_fdtype == UInt32(PROX_FDTYPE_VNODE) {
                var vnodeInfo = vnode_fdinfowithpath()
                let size = Int32(MemoryLayout<vnode_fdinfowithpath>.size)
                let r = proc_pidfdinfo(pid, fds[i].proc_fd, PROC_PIDFDVNODEPATHINFO, &vnodeInfo, size)
                if r == size {
                    let path = withUnsafePointer(to: &vnodeInfo.pvip.vip_path) { ptr in
                        ptr.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) { cstr in
                            String(cString: cstr)
                        }
                    }
                    if !path.isEmpty { result.insert(path) }
                }
            }
        }
        return anySuccess ? result : nil
    }
}

// MARK: - CrashGuard

public struct GuardContext: Sendable {
    public var installedApps: [AppRecord]
    public var policy: SafetyPolicy
    public var openPaths: Set<String>?
    public var planScoped: Set<String>
    public var deepCleanEnabled: Bool

    public init(installedApps: [AppRecord], policy: SafetyPolicy, openPaths: Set<String>?, planScoped: Set<String> = [], deepCleanEnabled: Bool = true) {
        self.installedApps = installedApps
        self.policy = policy
        self.openPaths = openPaths
        self.planScoped = planScoped
        self.deepCleanEnabled = deepCleanEnabled
    }
}

public struct CrashGuard: Sendable {
    public let rules: RulePack

    public init(rules: RulePack) { self.rules = rules }

    private func isAppleIdentifier(_ id: String?) -> Bool {
        guard let id = id?.lowercased() else { return false }
        return id.hasPrefix("com.apple.") || id == "com.apple"
    }

    private func isAppleLabel(_ label: String?) -> Bool {
        guard let label = label?.lowercased() else { return false }
        return label.hasPrefix("com.apple.")
    }

    public func verdict(for item: ResidueItem, app: AppRecord?, context: GuardContext) -> GuardVerdict {
        let path = item.url.standardizedFileURL.path

        if context.policy.isWhitelisted(path) { return .denied(.whitelisted) }
        if context.policy.isHardBlocked(path) || context.policy.isInsideForeignBundle(path) {
            return .denied(.protectedDomain)
        }
        if isAppleIdentifier(item.bundleID) || isAppleLabel(item.launchLabel) || isAppleLabel(item.url.lastPathComponent) {
            return .denied(.appleComponent)
        }
        if isAppleIdentifier(app?.bundleID) && item.category == .application {
            return .denied(.appleComponent)
        }
        if item.deepKind == .kext || item.url.pathExtension.lowercased() == "kext" {
            return .denied(.kextManualOnly)
        }
        // System extensions have no user-deletable files: registration only.
        if item.category == .systemExtensions {
            if !context.deepCleanEnabled { return .denied(.uncertainOwnership) }
            return .conditional(.systemExtensionViaSystemPath)
        }
        if item.isShared || context.policy.sharedCheck(path: item.url.path, installedApps: context.installedApps, app: app) {
            return .denied(.sharedOwnership)
        }
        // Legacy kext directories are off limits for deletion.
        if path.hasPrefix("/Library/Extensions/") || path.hasPrefix("/Library/SystemExtensions/") || path.hasPrefix("/Library/StagedExtensions/") {
            return .denied(.protectedDomain)
        }
        if SafetyPolicy.isBundleLike(item.url) || item.category == .application {
            if CodeSignInspector.isAppleSigned(item.url) {
                return .denied(.appleSigned)
            }
        }
        if item.category == .application, let app, app.isProtected {
            return .denied(.appleComponent)
        }
        if !item.isRegistrationOnly, let openPaths = context.openPaths, openPaths.contains(path) {
            return .denied(.inUseBySystem)
        }
        // System-scoped items require helper authorization; without deep clean enabled they are skipped.
        if item.requiresAuthorization || item.isSystemScoped {
            if !context.deepCleanEnabled { return .denied(.needsAuthorization) }
            return .conditional(.needsAuthorization)
        }
        // Validate path policy for items that will be staged.
        if !item.isRegistrationOnly && item.runtimeAction != .bootoutSystem {
            do {
                try context.policy.validate(item.url, planScoped: context.planScoped)
            } catch let e as SafetyError {
                return .denied(e.reason)
            } catch {
                return .denied(.outsideAllowedRoots)
            }
        }
        return .allowed
    }

    /// Final execution-time re-check. Never trusts the upstream plan.
    public func executionVerdict(for item: ResidueItem, app: AppRecord?, context: GuardContext) -> GuardVerdict {
        if case .denied(let r) = item.guardVerdict, r != .needsAuthorization && r != .inUseBySystem {
            return .denied(r)
        }
        return verdict(for: item, app: app, context: context)
    }
}

extension SafetyPolicy {
    /// Shared ownership heuristic: a vendor folder that matches >= 2 installed apps is shared.
    public func sharedCheck(path: String, installedApps: [AppRecord], app: AppRecord?) -> Bool {
        let comps = path.split(separator: "/").map(String.init)
        guard let idx = comps.firstIndex(where: { $0 == "Library" }) ?? Optional(0), comps.count > idx else { return false }
        // Directly under shared host roots is considered shared unless it is a plugin bundle for this app.
        let sharedHosts = rules.sharedHostPaths.map { PathUtil.url($0).path }
        for host in sharedHosts {
            if path.hasPrefix(host + "/") && path != host {
                // If the entry is a plugin bundle inside a shared host dir, ownership is by Info.plist signal;
                // it's shared only when multiple apps declare the same bundle ID.
                let rest = String(path.dropFirst(host.count + 1))
                if rest.contains("/") { return false }
                // Folder names legitimately contain dots (reverse-DNS bundle IDs); never strip a "path extension".
                let name = rest
                if Self.bundleLikeExtensions.contains((rest as NSString).pathExtension.lowercased()) { return false }
                if let app {
                    let owners = installedApps.filter { other in
                        guard let bid = other.bundleID else { return false }
                        return name == bid || name.hasPrefix(bid + ".") || name.hasPrefix(bid + "-")
                    }
                    if owners.count >= 2 { return true }
                    if let bid = app.bundleID, name.hasPrefix(bid) { return false }
                }
                if installedApps.contains(where: { $0.id != app?.id && (($0.bundleID ?? "").isEmpty == false) && name.localizedCaseInsensitiveContains($0.displayName) }) && !(name.hasPrefix(app?.bundleID ?? "##")) {
                    if name.hasPrefix("com.") || name.hasPrefix("org.") || name.hasPrefix("net.") || name.hasPrefix("io.") { return true }
                }
            }
        }
        return false
    }

    static let bundleLikeExtensions: Set<String> = ["saver","prefpane","qlgenerator","mdimporter","appex","plugin","bundle","vst","vst3","component","workflow","osax","colorpicker","inputmethod","mailbundle","kext"]
}

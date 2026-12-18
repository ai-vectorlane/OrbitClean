import Foundation
import OrbitKit

public actor RuntimeBinder {
    private let uid: uid_t

    public init(uid: uid_t = getuid()) { self.uid = uid }

    public func unbind(action: RuntimeAction, itemURL: URL, label: String?, bundleID: String?, deepKind: DeepObjectKind?) async -> RuntimeActionOutcome {
        let display = itemURL.lastPathComponent
        switch action {
        case .none:
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .skipped, detail: nil)
        case .bootoutGui:
            let lbl = label ?? itemURL.deletingPathExtension().lastPathComponent
            let domain = "gui/\(uid)/\(lbl)"
            var r = ProcessRunner.run("/bin/launchctl", ["bootout", domain], timeout: 6)
            if !r.succeeded {
                r = ProcessRunner.run("/bin/launchctl", ["bootout", "gui/\(uid)", itemURL.path], timeout: 6)
            }
            let still = RuntimeVerifier.isJobLoaded(label: lbl, system: false, uid: uid)
            if !still && r.succeeded {
                return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .done, detail: "launchctl bootout gui/\(uid)/\(lbl)")
            }
            if !still {
                // Already not loaded: idempotent success.
                return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .done, detail: "not loaded")
            }
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .failed, detail: r.stderr.isEmpty ? "launchctl print still returns the job" : r.stderr)
        case .bootoutSystem:
            // System-domain jobs are only handled by the on-demand privileged helper.
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .skippedNoAuth,
                                        detail: "Requires approved OrbitHelper (system domain); file kept")
        case .unregisterPlugin:
            let r = ProcessRunner.run("/usr/bin/pluginkit", ["-r", itemURL.path], timeout: 6)
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path,
                                        result: r.succeeded ? .done : .failed, detail: r.succeeded ? "pluginkit -r" : r.stderr)
        case .resetPrivacy:
            guard let bid = bundleID, !bid.isEmpty else {
                return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .skipped, detail: "no bundle id")
            }
            let r = ProcessRunner.run("/usr/bin/tccutil", ["reset", "All", bid], timeout: 6)
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path,
                                        result: r.succeeded ? .done : .failed, detail: r.succeeded ? "tccutil reset All \(bid)" : r.stderr)
        case .deactivateSystemExt:
            // Never bypass SIP or touch extension files; only the supported system path is allowed.
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .manualOnly,
                                        detail: "System Settings › General › Login Items & Extensions › Driver Extensions / Network Extensions")
        case .switchSaver:
            let r = ProcessRunner.run("/usr/bin/defaults", ["delete", "com.apple.screensaver", "moduleName"], timeout: 4)
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path,
                                        result: r.succeeded || r.stderr.contains("does not exist") ? .done : .failed,
                                        detail: "reset current screen saver to system default")
        case .unloadLoginItem:
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path, result: .done,
                                        detail: "Owned helper removed; system reconciles login items asynchronously")
        case .unregisterApp:
            let r = ProcessRunner.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                                      ["-u", itemURL.path], timeout: 6)
            return RuntimeActionOutcome(label: display, action: action, targetPath: itemURL.path,
                                        result: r.succeeded ? .done : .failed, detail: r.succeeded ? "lsregister -u" : r.stderr)
        }
    }

    /// Re-register an app bundle with LaunchServices (used when a rollback restores the bundle
    /// after it had already been unregistered before staging).
    public static func registerApp(at url: URL) {
        _ = ProcessRunner.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
                              ["-f", url.path], timeout: 6)
    }
}

public enum RuntimeVerifier {
    public static func isJobLoaded(label: String, system: Bool, uid: uid_t = getuid()) -> Bool {
        guard !label.isEmpty else { return false }
        let domain = system ? "system/\(label)" : "gui/\(uid)/\(label)"
        let r = ProcessRunner.run("/bin/launchctl", ["print", domain], timeout: 4)
        return r.succeeded
    }

    public static func isPluginRegistered(bundleID: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let r = ProcessRunner.run("/usr/bin/pluginkit", ["-m", "-i", bundleID], timeout: 5)
        return r.succeeded && r.stdout.contains(bundleID)
    }

    public static func isSystemExtensionListed(bundleID: String) -> Bool {
        let r = ProcessRunner.run("/usr/bin/systemextensionsctl", ["list"], timeout: 4)
        return r.succeeded && r.stdout.contains(bundleID)
    }
}

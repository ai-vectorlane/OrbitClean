import Foundation
import Security

/// Runs privileged file operations with administrator authorization.
/// The system shows the standard macOS administrator password dialog; cancelling it returns `false`
/// and the caller skips the item without failing the transaction.
public protocol AdminMoving: Sendable {
    /// Move an item into staging and hand ownership of the staged copy to the current user.
    func move(from source: URL, to destination: URL) async -> Bool
    /// Move an item into staging while preserving its original ownership (used for root-owned
    /// system components that must be restored as root on rollback and deleted as root on commit).
    func movePreservingOwnership(from source: URL, to destination: URL) async -> Bool
    /// Permanently delete a root-owned staged item.
    func remove(_ url: URL) async -> Bool
    /// Run a privileged tool (for example `launchctl bootout system/<label>`).
    func run(_ executable: String, arguments: [String]) async -> Bool
}

public extension AdminMoving {
    func movePreservingOwnership(from source: URL, to destination: URL) async -> Bool {
        await move(from: source, to: destination)
    }
    func remove(_ url: URL) async -> Bool { false }
    func run(_ executable: String, arguments: [String]) async -> Bool { false }
}

public final class AdminMover: AdminMoving, @unchecked Sendable {
    public static let shared = AdminMover()

    private let lock = NSLock()
    private var authRef: AuthorizationRef?

    public init() {}

    deinit {
        if let auth = authRef {
            AuthorizationFree(auth, [.destroyRights])
        }
    }

    public func move(from source: URL, to destination: URL) async -> Bool {
        await runAsync { [self] in
            let uid = getuid()
            let gid = getgid()
            let ok = self.execute(script: "/bin/mv \"$1\" \"$2\" && /usr/sbin/chown -R \(uid):\(gid) \"$2\"",
                                  arguments: [source.path, destination.path])
            return ok && FileManager.default.fileExists(atPath: destination.path)
                && !FileManager.default.fileExists(atPath: source.path)
        }
    }

    public func movePreservingOwnership(from source: URL, to destination: URL) async -> Bool {
        await runAsync { [self] in
            let ok = self.execute(script: "/bin/mv \"$1\" \"$2\"", arguments: [source.path, destination.path])
            return ok && FileManager.default.fileExists(atPath: destination.path)
                && !FileManager.default.fileExists(atPath: source.path)
        }
    }

    public func remove(_ url: URL) async -> Bool {
        await runAsync { [self] in
            let ok = self.execute(script: "/bin/rm -rf \"$1\"", arguments: [url.path])
            return ok && !FileManager.default.fileExists(atPath: url.path)
        }
    }

    public func run(_ executable: String, arguments: [String]) async -> Bool {
        await runAsync { [self] in
            self.execute(script: "tool=\"$1\"; shift; exec \"$tool\" \"$@\"", arguments: [executable] + arguments)
        }
    }

    private func runAsync(_ work: @escaping @Sendable () -> Bool) async -> Bool {
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: work())
            }
        }
    }

    private func execute(script: String, arguments: [String]) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        guard let auth = ensureAuthorization() else { return false }
        // Use positional arguments so spaces / quotes in paths are handled safely.
        let argvStrings = ["-c", script, "orbitclean-admin"] + arguments
        let count = argvStrings.count
        // C argv must be NULL-terminated; Swift imports the parameter as non-optional pointers.
        let raw = UnsafeMutableRawPointer.allocate(byteCount: (count + 1) * MemoryLayout<UnsafeMutablePointer<CChar>?>.stride,
                                                  alignment: MemoryLayout<UnsafeMutablePointer<CChar>?>.alignment)
        defer { raw.deallocate() }
        let typed = raw.bindMemory(to: UnsafeMutablePointer<CChar>?.self, capacity: count + 1)
        for i in 0..<count { typed[i] = strdup(argvStrings[i]) }
        typed[count] = nil
        defer { for i in 0..<count { free(typed[i]) } }

        // AuthorizationExecuteWithPrivileges is marked unavailable in Swift although the symbol
        // still ships in Security.framework for binary compatibility; resolve it dynamically.
        typealias AuthExecFn = @convention(c) (AuthorizationRef?, UnsafePointer<CChar>, AuthorizationFlags,
                                               UnsafePointer<UnsafeMutablePointer<CChar>>,
                                               UnsafeMutablePointer<UnsafeMutablePointer<FILE>?>?) -> OSStatus
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "AuthorizationExecuteWithPrivileges") else {
            return false
        }
        let exec = unsafeBitCast(sym, to: AuthExecFn.self)

        var pipe: UnsafeMutablePointer<FILE>?
        let status: OSStatus = typed.withMemoryRebound(to: UnsafeMutablePointer<CChar>.self, capacity: count + 1) { ptr in
            exec(auth, "/bin/sh", [], UnsafePointer(ptr), &pipe)
        }
        if let pipe {
            // Wait for the privileged command to finish (pipe reaches EOF on exit).
            while fgetc(pipe) != EOF {}
            fclose(pipe)
        }
        return status == errAuthorizationSuccess
    }

    private func ensureAuthorization() -> AuthorizationRef? {
        if let authRef { return authRef }
        var auth: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &auth) == errAuthorizationSuccess, let auth else {
            return nil
        }
        var item = AuthorizationItem(name: kAuthorizationRightExecute, valueLength: 0, value: nil, flags: 0)
        var rights = AuthorizationRights(count: 1, items: &item)
        let flags: AuthorizationFlags = [.interactionAllowed, .extendRights, .preAuthorize]
        let status = AuthorizationCopyRights(auth, &rights, nil, flags, nil)
        guard status == errAuthorizationSuccess else {
            AuthorizationFree(auth, [])
            return nil
        }
        authRef = auth
        return auth
    }
}

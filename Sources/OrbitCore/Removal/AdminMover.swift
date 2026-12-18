import Foundation
import Security

/// Moves a protected item (typically a root-owned `.app` bundle in /Applications) into the
/// transaction staging directory with administrator privileges. The system shows the standard
/// macOS administrator password dialog; cancelling it returns `false` and the item is skipped.
public protocol AdminMoving: Sendable {
    func move(from source: URL, to destination: URL) async -> Bool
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
        await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                cont.resume(returning: self.moveSync(from: source, to: destination))
            }
        }
    }

    private func moveSync(from source: URL, to destination: URL) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        let auth = ensureAuthorization()
        guard let auth else { return false }

        let uid = getuid()
        let gid = getgid()
        // Use positional arguments so spaces / quotes in app names are handled safely.
        let script = "/bin/mv \"$1\" \"$2\" && /usr/sbin/chown -R \(uid):\(gid) \"$2\""
        let argvStrings = ["-c", script, "orbitclean-admin-move", source.path, destination.path]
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
        guard status == errAuthorizationSuccess else { return false }
        return FileManager.default.fileExists(atPath: destination.path)
            && !FileManager.default.fileExists(atPath: source.path)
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

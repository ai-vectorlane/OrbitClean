import Foundation
import Darwin
import OrbitKit

public enum FileUtil {
    public static let fm = FileManager.default

    public static func exists(_ url: URL) -> Bool {
        fm.fileExists(atPath: url.path)
    }

    public static func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    public static func isSymlink(_ url: URL) -> Bool {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path) else { return false }
        return (attrs[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    /// Total allocated size of a file or directory tree (does not follow symlinks).
    /// Uses lstat/readdir directly: markedly faster than URL resource values for large trees.
    public static func allocatedSize(_ url: URL, includePackages: Bool = false) -> Int64 {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return 0 }
        let mode = st.st_mode & S_IFMT
        if mode == S_IFLNK { return 0 }
        if mode == S_IFREG { return Int64(st.st_blocks) * 512 }
        guard mode == S_IFDIR else { return 0 }
        return directorySize(url.path, includePackages: includePackages)
    }

    private static let packageExts: Set<String> = [
        "app", "framework", "bundle", "plugin", "appex", "kext", "xpc", "prefpane", "saver",
        "qlgenerator", "mdimporter", "vst", "vst3", "component", "photolibrary", "photoslibrary",
        "tvlibrary", "imovielibrary", "aplibrary", "sparsebundle", "playground", "xcodeproj",
        "xcworkspace", "xcassets", "scnassets", "rtfd", "pages", "numbers", "key", "fcpbundle", "logicx"
    ]

    private static func isPackageDirectory(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return !ext.isEmpty && packageExts.contains(ext)
    }

    private static func direntName(_ ent: UnsafeMutablePointer<dirent>) -> String {
        var raw = ent.pointee.d_name
        return withUnsafePointer(to: &raw) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
        }
    }

    private static func directorySize(_ path: String, includePackages: Bool) -> Int64 {
        guard let dir = opendir(path) else { return 0 }
        defer { closedir(dir) }
        var total: Int64 = 0
        while let ent = readdir(dir) {
            let name = direntName(ent)
            if name == "." || name == ".." || name.hasPrefix(".") { continue }
            let dtype = Int(ent.pointee.d_type)
            let child = path + "/" + name
            if dtype == Int(DT_DIR) {
                if !includePackages && isPackageDirectory(name) { continue }
                total += directorySize(child, includePackages: includePackages)
            } else if dtype == Int(DT_REG) {
                var cst = stat()
                if lstat(child, &cst) == 0 { total += Int64(cst.st_blocks) * 512 }
            } else if dtype == Int(DT_LNK) {
                continue
            } else if dtype == Int(DT_UNKNOWN) {
                var cst = stat()
                if lstat(child, &cst) == 0 {
                    let m = cst.st_mode & S_IFMT
                    if m == S_IFREG { total += Int64(cst.st_blocks) * 512 }
                    else if m == S_IFDIR && (includePackages || !isPackageDirectory(name)) {
                        total += directorySize(child, includePackages: includePackages)
                    }
                }
            }
        }
        return total
    }

    public static func modificationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    public static func creationDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate
    }

    public static func accessDate(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentAccessDateKey]))?.contentAccessDate
    }

    /// "dev:ino:mtime" identity string used for TOCTOU re-validation and rollback checks.
    public static func fileIdentity(_ url: URL) -> String? {
        var st = stat()
        guard lstat(url.path, &st) == 0 else { return nil }
        let mtime = Int64(st.st_mtimespec.tv_sec)
        return "\(st.st_dev):\(st.st_ino):\(mtime)"
    }

    public static func deviceID(_ url: URL) -> dev_t? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return st.st_dev
    }

    public static func volumeUUID(_ url: URL) -> String {
        if let v = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]), let s = v.volumeUUIDString { return s }
        return "volume-\(deviceID(url) ?? 0)"
    }

    public static func isWritableDirectory(_ url: URL) -> Bool {
        fm.isWritableFile(atPath: url.path)
    }

    public static func readPlist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        if let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] {
            return obj
        }
        return nil
    }

    /// Reads CFBundleIdentifier from either a bundle's Contents/Info.plist or a bare Info.plist.
    public static func bundleInfo(_ bundleURL: URL) -> [String: Any]? {
        let contentsInfo = bundleURL.appendingPathComponent("Contents/Info.plist")
        if exists(contentsInfo) { return readPlist(contentsInfo) }
        let rootInfo = bundleURL.appendingPathComponent("Info.plist")
        if exists(rootInfo) { return readPlist(rootInfo) }
        // Some legacy bundles (e.g. .qlgenerator / .mdimporter) keep Info.plist at root
        return nil
    }

    public static func timeAgo(_ date: Date?, language: AppLanguage = .zh, now: Date = Date()) -> String {
        guard let date else { return language == .zh ? "未知" : "Unknown" }
        let interval = now.timeIntervalSince(date)
        if interval < 0 { return language == .zh ? "刚刚" : "Just now" }
        let day = interval / 86400
        if day < 1 {
            let hours = interval / 3600
            if hours < 1 {
                let mins = max(1, Int(interval / 60))
                return language == .zh ? "\(mins) 分钟前" : "\(mins) min ago"
            }
            return language == .zh ? "\(Int(hours)) 小时前" : "\(Int(hours)) h ago"
        }
        if day < 30 { return language == .zh ? "\(Int(day)) 天前" : "\(Int(day)) d ago" }
        if day < 365 { return language == .zh ? "\(Int(day / 30)) 个月前" : "\(Int(day / 30)) mo ago" }
        return language == .zh ? "\(Int(day / 365)) 年前" : "\(Int(day / 365)) y ago"
    }
}

public struct ProcessResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public var succeeded: Bool { status == 0 }
}

/// Thin wrapper around Process for whitelisted system tools. Never invokes a shell.
public enum ProcessRunner {
    public static func run(_ executable: String, _ arguments: [String], timeout: TimeInterval = 15) -> ProcessResult {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            return ProcessResult(status: 127, stdout: "", stderr: "not executable")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executable)
        p.arguments = arguments
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe
        p.standardInput = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return ProcessResult(status: 126, stdout: "", stderr: error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline {
            usleep(20_000)
        }
        if p.isRunning {
            p.terminate()
            usleep(100_000)
        }
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        return ProcessResult(status: p.terminationStatus,
                             stdout: String(decoding: outData, as: UTF8.self),
                             stderr: String(decoding: errData, as: UTF8.self))
    }
}

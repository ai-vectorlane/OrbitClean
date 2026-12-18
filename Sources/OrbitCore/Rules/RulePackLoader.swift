import Foundation
import OrbitKit

public enum RulePackError: Error, LocalizedError {
    case missingResource(String)
    case decode(String, Error)

    public var errorDescription: String? {
        switch self {
        case .missingResource(let name): return "Missing rule resource: \(name)"
        case .decode(let name, let error): return "Failed to decode \(name): \(error)"
        }
    }
}

public enum RulePackLoader {
    /// Loads the versioned JSON rule pack that ships inside OrbitCore's resource bundle.
    public static func load(bundle: Bundle? = nil) throws -> RulePack {
        let b = bundle ?? .module
        func url(_ name: String) throws -> URL {
            guard let u = b.url(forResource: name, withExtension: "json", subdirectory: "Rules")
                    ?? b.url(forResource: name, withExtension: "json") else {
                throw RulePackError.missingResource(name)
            }
            return u
        }
        func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
            do {
                let data = try Data(contentsOf: try url(name))
                return try JSONDecoder().decode(type, from: data)
            } catch let e as RulePackError {
                throw e
            } catch {
                throw RulePackError.decode(name, error)
            }
        }

        struct LibFile: Decodable { let version: String; let paths: [LibraryPathRule] }
        struct HostFile: Decodable { let version: String; let hosts: [PluginHostRule] }
        struct ProtectedFile: Decodable {
            let version: String
            let hardBlocked: [String]
            let allowedRoots: [String]
            let sharedHostPaths: [String]
            let protectedBundlePrefixes: [String]
            let systemAppNames: [String]
            let defaultScanRoots: [String]
        }
        struct WeightFile: Decodable { let version: String; let weights: [String: Double] }
        struct TypeFile: Decodable { let version: String; let extensions: [String: [String]] }

        let lib = try decode(LibFile.self, "library_paths")
        let hosts = try decode(HostFile.self, "plugin_hosts")
        let prot = try decode(ProtectedFile.self, "protected_paths")
        let w = try decode(WeightFile.self, "weights")
        let types = try decode(TypeFile.self, "type_map")

        var typeMap: [String: String] = [:]
        for (kind, exts) in types.extensions {
            for e in exts { typeMap[e.lowercased()] = kind }
        }

        return RulePack(
            libraryPaths: lib.paths,
            pluginHosts: hosts.hosts,
            protectedPaths: prot.hardBlocked,
            sharedHostPaths: prot.sharedHostPaths,
            weights: w.weights,
            typeMap: typeMap,
            protectedBundleIDs: prot.protectedBundlePrefixes,
            defaultScanRoots: prot.defaultScanRoots,
            systemAppNames: prot.systemAppNames,
            version: lib.version
        )
    }
}

public enum PathUtil {
    public static func expand(_ path: String) -> String {
        if path == "~" { return NSHomeDirectory() }
        if path.hasPrefix("~/") { return NSHomeDirectory() + String(path.dropFirst(1)) }
        return path
    }

    public static func url(_ path: String) -> URL {
        URL(fileURLWithPath: expand(path)).standardizedFileURL
    }

    public static func pretty(_ url: URL) -> String {
        let home = NSHomeDirectory()
        let p = url.path
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~" + String(p.dropFirst(home.count)) }
        return p
    }

    public static func isInside(_ child: String, root: String) -> Bool {
        if child == root { return true }
        return child.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }
}

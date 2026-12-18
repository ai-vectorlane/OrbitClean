import Foundation
import Observation
import OrbitKit

@MainActor
@Observable
public final class SettingsStore {
    private let defaults: UserDefaults

    public var appearance: AppAppearance { didSet { defaults.set(appearance.rawValue, forKey: Keys.appearance) } }
    public var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: Keys.language) } }
    public var whitelist: [String] { didSet { defaults.set(whitelist, forKey: Keys.whitelist) } }
    public var thresholdBytes: Int64 { didSet { defaults.set(thresholdBytes, forKey: Keys.threshold) } }
    public var scanRoots: [String] { didSet { defaults.set(scanRoots, forKey: Keys.scanRoots) } }
    public var deepCleanEnabled: Bool { didSet { defaults.set(deepCleanEnabled, forKey: Keys.deepClean) } }
    public var menuBarWidget: Bool { didSet { defaults.set(menuBarWidget, forKey: Keys.menuBar) } }
    public var analyticsEnabled: Bool { didSet { defaults.set(analyticsEnabled, forKey: Keys.analytics) } }
    public var reduceMotion: Bool { didSet { defaults.set(reduceMotion, forKey: Keys.reduceMotion) } }

    private enum Keys {
        static let appearance = "orbit.settings.appearance"
        static let language = "orbit.settings.language"
        static let whitelist = "orbit.settings.whitelist"
        static let threshold = "orbit.settings.threshold"
        static let scanRoots = "orbit.settings.scanRoots"
        static let deepClean = "orbit.settings.deepClean"
        static let menuBar = "orbit.settings.menuBar"
        static let analytics = "orbit.settings.analytics"
        static let reduceMotion = "orbit.settings.reduceMotion"
    }

    public static let defaultScanRoots = ["~/Downloads", "~/Desktop", "~/Documents", "~/Movies", "~/Music", "~/Pictures", "~/Library/Caches", "/Applications", "/Users/Shared"]

    public init(defaults: UserDefaults = .standard, rulePack: RulePack? = nil) {
        self.defaults = defaults
        self.appearance = AppAppearance(rawValue: defaults.string(forKey: Keys.appearance) ?? "") ?? .dark
        self.language = AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .zh
        self.whitelist = defaults.stringArray(forKey: Keys.whitelist) ?? []
        let savedThreshold = defaults.object(forKey: Keys.threshold) as? Int64
        self.thresholdBytes = savedThreshold ?? 100 * 1_048_576
        self.scanRoots = defaults.stringArray(forKey: Keys.scanRoots) ?? (rulePack?.defaultScanRoots ?? SettingsStore.defaultScanRoots)
        self.deepCleanEnabled = defaults.object(forKey: Keys.deepClean) as? Bool ?? true
        self.menuBarWidget = defaults.object(forKey: Keys.menuBar) as? Bool ?? true
        self.analyticsEnabled = defaults.bool(forKey: Keys.analytics)
        self.reduceMotion = defaults.bool(forKey: Keys.reduceMotion)
    }

    public func addWhitelist(_ path: String) {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !whitelist.contains(p) else { return }
        whitelist.append(p)
    }

    public func removeWhitelist(_ path: String) {
        whitelist.removeAll { $0 == path }
    }

    public func addScanRoot(_ path: String) {
        let p = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !scanRoots.contains(p) else { return }
        scanRoots.append(p)
    }

    public func removeScanRoot(_ path: String) {
        scanRoots.removeAll { $0 == path }
    }

    public func expandedScanRootURLs() -> [URL] {
        var seen = Set<String>()
        var out: [URL] = []
        for raw in scanRoots {
            let u = PathUtil.url(raw)
            if seen.insert(u.path).inserted { out.append(u) }
        }
        return out
    }
}

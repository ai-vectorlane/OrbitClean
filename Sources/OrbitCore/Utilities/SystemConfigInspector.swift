import Foundation
import OrbitKit

/// Original configuration snapshot of a system-level registration, recorded for manual rebuild only.
/// Never replayed automatically (FR-HIST-03).
public struct SystemConfig: Codable, Sendable, Equatable {
    public var label: String
    public var path: String
    public var programArguments: [String]
    public var bundleID: String?
    public var teamID: String?
    public var action: String

    public init(label: String, path: String, programArguments: [String] = [], bundleID: String? = nil,
                teamID: String? = nil, action: String = "") {
        self.label = label
        self.path = path
        self.programArguments = programArguments
        self.bundleID = bundleID
        self.teamID = teamID
        self.action = action
    }
}

public enum SystemConfigInspector {
    /// Reads Label / ProgramArguments from a launchd plist, plus bundle ID and Team ID when available.
    public static func describe(path: String, label: String, bundleID: String? = nil,
                                teamID: String? = nil, action: String = "") -> SystemConfig {
        let url = URL(fileURLWithPath: path)
        var lbl = label
        var args: [String] = []
        if let pl = FileUtil.readPlist(url) {
            if let l = pl["Label"] as? String, !l.isEmpty { lbl = l }
            if let pa = pl["ProgramArguments"] as? [String] { args = pa }
            else if let p = pl["Program"] as? String { args = [p] }
        }
        var bid = bundleID
        var team = teamID
        let isDir = FileUtil.isDirectory(url)
        if bid == nil || team == nil {
            if isDir, let info = FileUtil.bundleInfo(url) { bid = bid ?? (info["CFBundleIdentifier"] as? String) }
            if team == nil, isDir { team = CodeSignInspector.signingInfo(url)?.teamID }
        }
        return SystemConfig(label: lbl, path: path, programArguments: args, bundleID: bid, teamID: team, action: action)
    }
}

// OrbitSelfTest — dependency-free self-test runner for OrbitClean (works with Command Line Tools only,
// where XCTest is unavailable). Run with:  swift run OrbitSelfTest
import Foundation
import CryptoKit
import OrbitKit
import OrbitCore
import OrbitUI

// MARK: - Mini test harness

struct TestFailure: Error, CustomStringConvertible {
    let message: String
    let file: String
    let line: Int
    var description: String { "\(message) (\(URL(fileURLWithPath: file).lastPathComponent):\(line))" }
}

private var gPassed = 0
private var gFailed: [String] = []

func expect(_ condition: Bool, _ message: String = "expectation failed", file: StaticString = #file, line: UInt = #line) throws {
    if !condition { throw TestFailure(message: message, file: "\(file)", line: Int(line)) }
}

func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) throws {
    if a != b { throw TestFailure(message: "\(message.isEmpty ? "" : message + ": ")expected \(b), got \(a)", file: "\(file)", line: Int(line)) }
}

func require<T>(_ value: T?, _ message: String = "unexpected nil", file: StaticString = #file, line: UInt = #line) throws -> T {
    guard let value else { throw TestFailure(message: message, file: "\(file)", line: Int(line)) }
    return value
}

func runCase(_ name: String, _ body: () async throws -> Void) async {
    do {
        try await body()
        gPassed += 1
        print("  PASS  \(name)")
    } catch {
        gFailed.append("\(name): \(error)")
        print("  FAIL  \(name)\n        \(error)")
    }
}

// MARK: - Fixtures

private final class ClockBox: @unchecked Sendable {
    var date: Date
    init(_ date: Date = Date(timeIntervalSince1970: 1_800_000_000)) { self.date = date }
    func advance(days: Double) { date = date.addingTimeInterval(days * 86400) }
}

private func makeTempDir(_ label: String) throws -> URL {
    // macOS /var/folders is hard-blocked by the safety policy, so fixtures live under ~/Library/Caches.
    let base = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Caches/OrbitCleanSelfTest", isDirectory: true)
    let url = base.appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeApp(bundleID: String = "com.acme.notes", name: String = "Acme Notes") -> AppRecord {
    AppRecord(id: "com.acme.notes", displayName: name, bundleID: bundleID,
              bundleURL: URL(fileURLWithPath: "/Applications/Acme Notes.app"), version: "1.0",
              bundleSize: 120_000_000)
}

private final class Fixture {
    let root: URL
    let rules: RulePack

    init(_ label: String = "fx") throws {
        root = try makeTempDir(label)
        rules = try RulePackLoader.load()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    func path(_ relative: String) -> URL {
        let u = root.appendingPathComponent(relative)
        if !FileManager.default.fileExists(atPath: u.path) {
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: u.path, contents: Data("x".utf8))
        }
        return u
    }
}

private func makeEntry(url: URL, name: String, kind: IndexEntry.Kind = .library, category: FileCategory = .appSupport,
                       bundleID: String? = nil, label: String? = nil, programPath: String? = nil,
                       deepKind: DeepObjectKind? = nil, isSystemScoped: Bool = false, requiresAuth: Bool = false) -> IndexEntry {
    IndexEntry(kind: kind, url: url, name: name, category: category, size: 1024, modifiedAt: nil, isDirectory: false,
               requiresAuth: requiresAuth, isSystemScoped: isSystemScoped, bundleID: bundleID, launchLabel: label,
               programPath: programPath, runtimeAction: .none, deepKind: deepKind, isRegistrationOnly: false,
               isCurrentSaver: false, receiptID: nil, receiptFiles: [], teamID: nil, isSharedCandidate: false, noteKey: nil)
}

// MARK: - Test suites

private func testRulePack() async throws {
    let rules = try RulePackLoader.load()
    try expect(!rules.libraryPaths.isEmpty, "library paths loaded")
    try expect(rules.weights.count >= 17, "weights table complete")
    try expect(rules.weight(for: .exactBundleID) >= 0.90, "exactBundleID weight >= 0.90")
    try expect(rules.weight(for: .agentProgramPath) >= 0.90, "agentProgramPath weight >= 0.90")
    try expect(rules.weight(for: .nameToken) < 0.70, "nameToken weight stays low")
    try expect(!rules.protectedPaths.isEmpty, "protected paths loaded")
    try expect(rules.defaultScanRoots.contains("~/Library/Caches"), "default roots include caches")
}

private func context(_ fx: Fixture, installed: [AppRecord], extra: Set<String> = []) -> GuardContext {
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    return GuardContext(installedApps: installed, policy: policy, openPaths: [], planScoped: extra, deepCleanEnabled: true)
}

private func testWordBoundary() async throws {
    try expect(ResidueMatcher.nameMatchesWordBoundary("AcmeNotes Helper", appName: "Acme Notes"), "joined token")
    try expect(ResidueMatcher.nameMatchesWordBoundary("com.acme-notes.helper.plist", appName: "Acme Notes"), "plist token")
    try expect(!ResidueMatcher.nameMatchesWordBoundary("Notesy", appName: "Acme Notes"), "partial token must not match")
    try expect(!ResidueMatcher.nameMatchesWordBoundary("Orbit", appName: "Or"), "short app tokens ignored")
    try expectEqual(Confidence(score: 0.65), .low)
    try expectEqual(Confidence(score: 0.70), .medium)
    try expectEqual(Confidence(score: 0.89), .medium)
    try expectEqual(Confidence(score: 0.90), .high)
}

private func testResidueSignals() async throws {
    let fx = try Fixture("match")
    // Real .app bundle folder in the fixture so the guard can validate the mandatory app item.
    let appURL = fx.root.appendingPathComponent("Acme Notes.app")
    try FileManager.default.createDirectory(at: appURL.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let app = AppRecord(id: "com.acme.notes", displayName: "Acme Notes", bundleID: "com.acme.notes",
                        bundleURL: appURL, version: "1.0", bundleSize: 120_000_000)
    var index = ResidueIndex()

    let container = fx.path("Library/Containers/com.acme.notes")
    try FileManager.default.removeItem(at: container)
    try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
    index.entries.append(makeEntry(url: container, name: "com.acme.notes", category: .containers, bundleID: "com.acme.notes"))

    let prefs = fx.path("Library/Preferences/com.acme.notes.plist")
    index.entries.append(makeEntry(url: prefs, name: "com.acme.notes.plist", category: .preferences))

    let cache = fx.path("Library/Caches/com.acme.notes")
    index.entries.append(makeEntry(url: cache, name: "com.acme.notes", category: .caches))

    let agent = fx.path("Library/LaunchAgents/com.acme.notes.helper.plist")
    index.entries.append(makeEntry(url: agent, name: "com.acme.notes.helper.plist", kind: .launchd, category: .launchAgents,
                                   label: "com.acme.notes.helper",
                                   programPath: "/Applications/Acme Notes.app/Contents/MacOS/helper"))

    let unrelated = fx.path("Library/Application Support/OtherNotes/db.sqlite")
    index.entries.append(makeEntry(url: unrelated, name: "OtherNotes", category: .appSupport))

    let matcher = ResidueMatcher(rules: fx.rules)
    let items = matcher.match(app: app, index: index, installed: [app], guardContext: context(fx, installed: [app]))

    let appItem = try require(items.first(where: { $0.isMandatory }), "app bundle item present")
    try expectEqual(appItem.category, .application)
    try expectEqual(appItem.confidence, .high)
    try expect(appItem.isSelected, "app bundle preselected")

    func item(_ url: URL) -> ResidueItem? { items.first(where: { $0.url.standardizedFileURL.path == url.standardizedFileURL.path }) }

    let c = try require(item(container), "container matched")
    try expect(c.signals.contains(.containerMapping) || c.signals.contains(.exactBundleID), "container signal: \(c.signals)")
    try expect(c.score >= 0.98, "container score \(c.score)")
    try expect(c.isSelected, "container preselected")

    let p = try require(item(prefs), "prefs matched")
    try expect(p.signals.contains(.exactBundleID), "exact bundle id signal")
    try expect(abs(p.score - 1.0) < 0.0001, "prefs score \(p.score)")
    try expect(p.isSelected, "prefs preselected")

    let cc = try require(item(cache), "cache matched")
    try expectEqual(cc.confidence, .high)

    let a = try require(item(agent), "launch agent matched")
    try expect(a.signals.contains(.agentLabelMatches) || a.signals.contains(.agentProgramPath), "agent signals: \(a.signals)")
    try expectEqual(a.confidence, .high)

    // An unrelated entry sharing only a generic word must not be attributed at all.
    try expect(item(unrelated) == nil, "unrelated entry must not be attributed to the app")
}

private func testSharedHostFolder() async throws {
    let fx = try Fixture("shared")
    let rules = fx.rules
    let host = try require(rules.sharedHostPaths.first, "rules define sharedHostPaths")
    let appA = AppRecord(id: "a", displayName: "Alpha", bundleID: "com.vendor.alpha",
                         bundleURL: URL(fileURLWithPath: "/Applications/Alpha.app"), version: "1", bundleSize: 1)
    let appB = AppRecord(id: "b", displayName: "Alpha Helper", bundleID: "com.vendor.alpha.helper",
                         bundleURL: URL(fileURLWithPath: "/Applications/Alpha Helper.app"), version: "1", bundleSize: 1)
    let vendorPath = host + "/com.vendor.alpha.helper"
    let policy = SafetyPolicy(rules: rules, extraRoots: [fx.root.path])
    try expect(policy.sharedCheck(path: vendorPath, installedApps: [appA, appB], app: appA),
               "vendor folder claimed by two installed apps is shared")

    var index = ResidueIndex()
    index.entries.append(makeEntry(url: URL(fileURLWithPath: vendorPath), name: "com.vendor.alpha.helper", category: .appSupport))
    let ctx = GuardContext(installedApps: [appA, appB], policy: policy, openPaths: [], planScoped: [], deepCleanEnabled: true)
    let items = ResidueMatcher(rules: rules).match(app: appA, index: index, installed: [appA, appB], guardContext: ctx)
    let it = try require(items.first(where: { $0.url.path == vendorPath }), "shared entry matched")
    try expect(it.isShared, "shared flag set")
    try expect(!it.isSelected, "shared item never preselected")
    if case .denied(let reason) = it.guardVerdict {
        try expect(reason == .sharedOwnership || reason == .outsideAllowedRoots, "unexpected guard reason \(reason)")
    }
}

private func testSafetyPolicy() async throws {
    let fx = try Fixture("safety")
    let kept = fx.path("keep/important.txt")
    let policy = SafetyPolicy(rules: fx.rules, whitelist: [kept.deletingLastPathComponent().path], extraRoots: [fx.root.path])
    let normal = fx.path("targets/data.bin")
    try policy.validate(normal)

    // Leaf symlink rejected.
    let link = fx.root.appendingPathComponent("targets/link.bin")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: normal)
    do { try policy.validate(link); throw TestFailure(message: "symlink leaf should be rejected", file: #file, line: #line) }
    catch let err as SafetyError { if case .symlinkRejected = err {} else { throw TestFailure(message: "expected symlinkRejected, got \(err)", file: #file, line: #line) } }

    // Symlinked parent escaping the allowed root is rejected.
    let outside = URL(fileURLWithPath: "/tmp/OrbitCleanOutside-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: outside) }
    let target = outside.appendingPathComponent("evil.txt")
    FileManager.default.createFile(atPath: target.path, contents: Data())
    let parentLink = fx.root.appendingPathComponent("targets/escape")
    try FileManager.default.createSymbolicLink(at: parentLink, withDestinationURL: outside)
    do { try policy.validate(parentLink.appendingPathComponent("evil.txt")); throw TestFailure(message: "symlink parent escape should be rejected", file: #file, line: #line) } catch is SafetyError {}

    // Hard-blocked system and private paths.
    for p in ["/System/Library/CoreServices/Finder.app", "/usr/bin/ls", "/bin/sh", "/Library/Apple/System", "/Library/Extensions"] {
        try expect(policy.isHardBlocked(p), "\(p) must be hard blocked")
    }
    try expect(policy.isHardBlocked(NSHomeDirectory() + "/Library/Keychains/login.keychain-db"), "keychains blocked")
    try expect(policy.isHardBlocked(NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs/x"), "iCloud Drive blocked")
    try expect(policy.isInsideForeignBundle("/Applications/Other.app/Contents/MacOS/Other"), "foreign bundle content")
    try expect(!policy.isInsideForeignBundle("/Applications/Other.app"), "the bundle itself is fine")

    // Whitelisted path rejected.
    do { try policy.validate(kept); throw TestFailure(message: "whitelisted path should throw", file: #file, line: #line) }
    catch let err as SafetyError { if case .whitelisted = err {} else { throw TestFailure(message: "expected whitelisted, got \(err)", file: #file, line: #line) } }

    // Outside allowed roots rejected, unless plan-scoped.
    let outsideFile = outside.appendingPathComponent("evil.txt")
    do { try policy.validate(outsideFile); throw TestFailure(message: "outside path should throw", file: #file, line: #line) }
    catch let err as SafetyError { if case .outsideAllowedRoots = err {} else { throw TestFailure(message: "expected outsideAllowedRoots, got \(err)", file: #file, line: #line) } }
    try policy.validate(outsideFile, planScoped: [outsideFile.path])
}

private func testCrashGuard() async throws {
    let fx = try Fixture("guard")
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let appleApp = AppRecord(id: "com.apple.Safari", displayName: "Safari", bundleID: "com.apple.Safari",
                             bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"), version: "1", bundleSize: 1)
    let guardRail = CrashGuard(rules: fx.rules)
    let ctx = GuardContext(installedApps: [appleApp], policy: policy, openPaths: [], planScoped: [], deepCleanEnabled: true)
    let item = ResidueItem(url: fx.path("Library/Caches/com.apple.Safari"), category: .caches, size: 1,
                           signals: [.exactBundleID], bundleID: "com.apple.Safari", score: 1.0)
    guard case .denied = guardRail.verdict(for: item, app: appleApp, context: ctx) else {
        throw TestFailure(message: "Apple component must be denied", file: #file, line: #line)
    }

    // In-use file is blocked from staging.
    let inUse = fx.path("Library/Caches/com.acme.notes/live.db")
    let openCtx = GuardContext(installedApps: [makeApp()], policy: policy, openPaths: [inUse.standardizedFileURL.path],
                               planScoped: [], deepCleanEnabled: true)
    let liveItem = ResidueItem(url: inUse, category: .caches, size: 1, signals: [.exactBundleID], bundleID: "com.acme.notes", score: 1.0)
    guard case .denied = guardRail.verdict(for: liveItem, app: makeApp(), context: openCtx) else {
        throw TestFailure(message: "in-use file must be denied", file: #file, line: #line)
    }
}

private func makeKeeper(_ fx: Fixture) throws -> (StagingKeeper, LocalStore, URL) {
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let store = try LocalStore(directory: support)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    return (StagingKeeper(config: config, policy: policy), store, support)
}

private func testStagingTransaction() async throws {
    let fx = try Fixture("staging")
    let (keeper, store, _) = try makeKeeper(fx)
    let fm = FileManager.default
    let file = fx.root.appendingPathComponent("targets/notes.txt")
    try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("precious payload".utf8).write(to: file)

    // Stage = atomic rename into a 0700 txn directory; the original disappears.
    let ticket = try await keeper.stage(url: file, txnID: "txn-A", historyID: "h-A", store: store)
    try expect(!fm.fileExists(atPath: file.path), "original moved away after staging")
    try expect(fm.fileExists(atPath: ticket.stagingPath), "staged copy exists")
    try expectEqual(ticket.originalPath, file.standardizedFileURL.path)
    let dirAttrs = try fm.attributesOfItem(atPath: URL(fileURLWithPath: ticket.stagingPath).deletingLastPathComponent().path)
    try expectEqual(((dirAttrs[.posixPermissions] as? Int) ?? 0) & 0o777, 0o700, "staging dir permissions")

    // Rollback restores path and content.
    let report = await keeper.rollback(txnID: "txn-A", store: store)
    try expectEqual(report.restoredCount, 1)
    try expectEqual(report.failedCount, 0)
    try expect(fm.fileExists(atPath: file.path), "file restored to original path")
    try expectEqual(try String(contentsOf: file, encoding: .utf8), "precious payload")

    // Rollback never overwrites a file recreated at the original path.
    _ = try await keeper.stage(url: file, txnID: "txn-B", historyID: "h-B", store: store)
    try Data("new file".utf8).write(to: file)
    let report2 = await keeper.rollback(txnID: "txn-B", store: store)
    try expectEqual(report2.restoredCount, 1)
    try expectEqual(report2.conflicts, [file.standardizedFileURL.path])
    let restored = file.deletingLastPathComponent().appendingPathComponent("notes (restored).txt")
    try expect(fm.fileExists(atPath: restored.path), "conflict copy kept")
    try expectEqual(try String(contentsOf: restored, encoding: .utf8), "precious payload")
    try expectEqual(try String(contentsOf: file, encoding: .utf8), "new file")

    // Commit deletes staged content permanently (never the Trash).
    let t3 = try await keeper.stage(url: file, txnID: "txn-C", historyID: "h-C", store: store)
    let res = await keeper.commit(txnID: "txn-C", store: store)
    try expectEqual(res.deleted, 1)
    try expect(res.failed.isEmpty, "no commit failures")
    try expect(res.bytes > 0, "bytes reclaimed reported")
    try expect(!fm.fileExists(atPath: t3.stagingPath), "staged content deleted at commit")
    try expect(!fm.fileExists(atPath: file.path), "original stays gone after commit")
    try expect(fm.fileExists(atPath: restored.path), "unrelated files remain")
    let tickets = try await store.tickets(txnID: "txn-C")
    try expectEqual(tickets.first?.state, "committed")
    try expectEqual(tickets.count, 1)
}

private func testStagingErrorsAndLock() async throws {
    let fx = try Fixture("staging-missing")
    let (keeper, store, _) = try makeKeeper(fx)
    let missing = fx.root.appendingPathComponent("targets/nope.bin")
    do {
        _ = try await keeper.stage(url: missing, txnID: "txn-M", historyID: "h-M", store: store)
        throw TestFailure(message: "expected staging failure", file: #file, line: #line)
    } catch let err as StagingError {
        if case .notFound = err {} else { throw TestFailure(message: "expected notFound, got \(err)", file: #file, line: #line) }
    }

    let dir = fx.root.appendingPathComponent("lockdir")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let a = try TransactionLock(directory: dir)
    let b = try TransactionLock(directory: dir)
    try expect(a.tryLock(), "first lock acquired")
    try expect(!b.tryLock(), "second concurrent transaction rejected")
    a.unlock()
    try expect(b.tryLock(), "lock available after release")
    b.unlock()
}

private func makeManager(_ dir: URL, clock: ClockBox) -> LicenseManager {
    LicenseManager(directory: dir, useKeychain: false, now: { clock.date }, deviceIDProvider: { "TEST-DEVICE" })
}

private func testLicenseTrial() async throws {
    let dir = try makeTempDir("license-trial")
    defer { try? FileManager.default.removeItem(at: dir) }
    let clock = ClockBox()
    let mgr = makeManager(dir, clock: clock)
    let start = await mgr.loadOrStart()
    let expectedExpiry = Date(timeIntervalSince1970: clock.date.timeIntervalSince1970 + LicenseManager.trialSeconds)
    try expectEqual(start.state, .trial(remainingDays: 15, expiresAt: expectedExpiry))
    try expect(start.state.canExecute, "trial can execute")

    clock.advance(days: 14)
    let day14 = await mgr.refresh()
    if case .trial(let days, _) = day14.state { try expectEqual(days, 1) } else { throw TestFailure(message: "expected trial, got \(day14.state)", file: #file, line: #line) }
    try expect(day14.state.canExecute, "trial day 14 can execute")

    clock.advance(days: 2) // day 16
    let expired = await mgr.refresh()
    try expect(!expired.state.canExecute, "expired trial blocks execution")
    if case .expired = expired.state {} else { throw TestFailure(message: "expected expired, got \(expired.state)", file: #file, line: #line) }
}

private func testLicenseClockRollback() async throws {
    let dir = try makeTempDir("license-clock")
    defer { try? FileManager.default.removeItem(at: dir) }
    let clock = ClockBox()
    let mgr = makeManager(dir, clock: clock)
    _ = await mgr.loadOrStart()
    clock.advance(days: 10)
    let day10 = await mgr.refresh()
    clock.advance(days: -5) // user winds clock back
    let rolled = await mgr.refresh()
    try expect(rolled.clockAnomaly, "clock anomaly flagged")
    if case .trial(let before, _) = day10.state, case .trial(let after, _) = rolled.state {
        try expect(after <= before, "rolling back the clock never adds trial time")
    } else { throw TestFailure(message: "expected trial states", file: #file, line: #line) }

    // Tampered license.json invalidates the envelope; a fresh trial is started without crashing.
    let file = dir.appendingPathComponent("license.json")
    var raw = try Data(contentsOf: file)
    raw.append(contentsOf: Data("tampered".utf8))
    try raw.write(to: file)
    let mgr2 = makeManager(dir, clock: clock)
    let afterTamper = await mgr2.loadOrStart()
    try expectEqual(afterTamper.deviceID, "TEST-DEVICE")
}

private func testLicenseActivation() async throws {
    let dir = try makeTempDir("license-activate")
    defer { try? FileManager.default.removeItem(at: dir) }
    let clock = ClockBox()
    let mgr = makeManager(dir, clock: clock)
    _ = await mgr.loadOrStart()

    for bad in ["", "garbage", "OC1.bm90LWpzb24=.AAAA", "OC1.eyJ2IjoxfQ.invalid"] {
        do { _ = try await mgr.activate(code: bad); throw TestFailure(message: "code should be rejected: \(bad)", file: #file, line: #line) } catch is LicenseError {}
    }

    let snap = try await mgr.activate(code: LicenseManager.demoActivationCode)
    try expectEqual(snap.state, .licensed(plan: "pro"))
    try expect(snap.state.canExecute, "licensed can execute")

    clock.advance(days: 400)
    let still = await mgr.refresh()
    try expectEqual(still.state, .licensed(plan: "pro"))

    let mgr2 = makeManager(dir, clock: clock)
    let reloaded = await mgr2.loadOrStart()
    try expectEqual(reloaded.state, .licensed(plan: "pro"))

    // The bundled public key must verify the bundled demo code.
    let parts = LicenseManager.demoActivationCode.split(separator: ".")
    try expectEqual(parts.count, 3)
    func b64url(_ s: Substring) -> Data {
        var t = String(s).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t) ?? Data()
    }
    let payload = b64url(parts[1])
    let sig = b64url(parts[2])
    let pubKey = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: LicenseManager.activationPublicKeyBase64)!)
    try expect(pubKey.isValidSignature(sig, for: payload), "demo code signature verifies")
}

private func testDeviceBoundLicense() async throws {
    let priv = Curve25519.Signing.PrivateKey()
    let pubB64 = priv.publicKey.rawRepresentation.base64EncodedString()
    let payload = #"{"v":1,"plan":"pro","deviceId":"DEVICE-A","issuedAt":1800000000}"#
    let code = "OC1." + Data(payload.utf8).base64EncodedString() + "." + (try priv.signature(for: Data(payload.utf8))).base64EncodedString()

    let dirA = try makeTempDir("license-devA"); defer { try? FileManager.default.removeItem(at: dirA) }
    let dirB = try makeTempDir("license-devB"); defer { try? FileManager.default.removeItem(at: dirB) }
    let clock = ClockBox()
    let mgrA = LicenseManager(directory: dirA, useKeychain: false, now: { clock.date },
                              activationPublicKeyBase64: pubB64, deviceIDProvider: { "DEVICE-A" })
    _ = await mgrA.loadOrStart()
    let ok = try await mgrA.activate(code: code)
    try expectEqual(ok.state, .licensed(plan: "pro"))

    let mgrB = LicenseManager(directory: dirB, useKeychain: false, now: { clock.date },
                              activationPublicKeyBase64: pubB64, deviceIDProvider: { "DEVICE-B" })
    _ = await mgrB.loadOrStart()
    do {
        _ = try await mgrB.activate(code: code)
        throw TestFailure(message: "device-bound code must be rejected on another device", file: #file, line: #line)
    } catch is LicenseError {}
}

private func testLargeFiles() async throws {
    let rules = try RulePackLoader.load()
    let c = FileClassifier(rules: rules)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.dmg")), .installer)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.pkg")), .installer)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.zip")), .archive)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.mp4")), .video)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.png")), .image)
    try expectEqual(c.kind(for: URL(fileURLWithPath: "/tmp/a.pdf")), .document)

    let fx = try Fixture("scanner")
    let scanner = LargeFileScanner(rules: rules)
    let root = fx.root.appendingPathComponent("scanroot")
    try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
    try Data(count: 3 * 1_048_576).write(to: root.appendingPathComponent("sub/big.bin"))
    try Data(count: 4096).write(to: root.appendingPathComponent("small.bin"))
    let cacheDir = root.appendingPathComponent("Caches", isDirectory: true)
    try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    try Data(count: 2 * 1_048_576).write(to: cacheDir.appendingPathComponent("blob.dat"))

    func collect(roots: [URL], whitelist: [String]) async -> LargeFileScanResult {
        var final = LargeFileScanResult()
        for await ev in scanner.scan(roots: roots, threshold: 1_048_576, whitelist: whitelist) {
            if case .finished(let r) = ev { final = r }
        }
        return final
    }
    let result = await collect(roots: [root], whitelist: [])
    let names = Set(result.files.map { $0.name })
    try expect(names.contains("big.bin"), "big file found")
    try expect(names.contains("blob.dat"), "cache blob found")
    try expect(!names.contains("small.bin"), "small file filtered")
    let blob = try require(result.files.first(where: { $0.name == "blob.dat" }))
    try expect(blob.tags.contains(.rebuildable), "cache tagged rebuildable")
    try expect(blob.size > 1_048_576, "allocated size measured")
    try expect(result.scannedCount >= 3, "scanned count reported")

    let wlResult = await collect(roots: [root], whitelist: [cacheDir.path])
    try expect(!wlResult.files.contains(where: { $0.name == "blob.dat" }), "whitelisted root excluded")
}

private func testFormattingAndTreemap() async throws {
    try expectEqual(ByteFormat.size(0), "0 B")
    try expectEqual(ByteFormat.size(512), "512 B")
    try expectEqual(ByteFormat.size(1_500), "1 KB")
    try expectEqual(ByteFormat.size(1024), "1 KB")
    try expectEqual(ByteFormat.size(2048), "2 KB")
    try expectEqual(ByteFormat.size(2 * 1_048_576), "2.0 MB")
    try expectEqual(ByteFormat.size(3_000_000_000), "2.8 GB")
    try expectEqual(ByteFormat.decimalGB(0), "0 GB")
    try expectEqual(ByteFormat.decimalGB(Int64(17.5 * 1_073_741_824)), "17.5 GB")
    try expectEqual(ByteFormat.compact(Int64(7.3 * 1_073_741_824)), "7.3 GB")

    func file(_ name: String, _ size: Int64) -> LargeFile {
        LargeFile(name: name, url: URL(fileURLWithPath: "/tmp/\(name)"), size: size, logicalSize: size,
                  kind: .archive, modifiedAt: nil, accessedAt: nil, tags: [], isDeletable: true, isAppBundle: false,
                  volumeID: "v", fileIdentity: name, parentPath: "~/Downloads")
    }
    let files = [file("a.bin", 500), file("b.bin", 250), file("c.bin", 150), file("d.bin", 100)]
    let bounds = CGRect(x: 0, y: 0, width: 800, height: 400)
    let tiles = TreemapLayout.layout(files: files, in: bounds)
    try expectEqual(tiles.count, 4)
    let total = 1000.0
    for t in tiles {
        try expect(t.rect.minX >= -0.01 && t.rect.minY >= -0.01, "tile inside bounds (min)")
        try expect(t.rect.maxX <= bounds.width + 0.01 && t.rect.maxY <= bounds.height + 0.01, "tile inside bounds (max)")
        let expected = Double(bounds.width * bounds.height) * Double(t.file.size) / total
        let actual = Double(t.rect.width * t.rect.height)
        try expect(abs(actual - expected) <= expected * 0.15, "tile area proportional for \(t.file.name): \(actual) vs \(expected)")
    }
    for i in 0..<tiles.count {
        for j in (i + 1)..<tiles.count {
            let overlap = tiles[i].rect.insetBy(dx: 0.5, dy: 0.5).intersects(tiles[j].rect.insetBy(dx: 0.5, dy: 0.5))
            try expect(!overlap, "tiles \(tiles[i].file.name) and \(tiles[j].file.name) overlap")
        }
    }
    try expect(TreemapLayout.layout(files: [], in: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty, "empty layout")
    try expectEqual(TreemapLayout.layout(files: [file("empty.bin", 0)], in: CGRect(x: 0, y: 0, width: 100, height: 100)).count, 1)

    try expect(!OrbitCoreInfo.version.isEmpty, "core version exposed")
}

private func testEngineBatchEndToEnd() async throws {
    let fx = try Fixture("engine")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST" })
    let engine = try OrbitEngine(config: config, store: store, license: license)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])

    let dir = fx.root.appendingPathComponent("targets", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let f1 = dir.appendingPathComponent("big1.bin")
    let f2 = dir.appendingPathComponent("big2.bin")
    try Data(count: 2 * 1_048_576).write(to: f1)
    try Data(count: 1_048_576).write(to: f2)
    let size: (URL) -> Int64 = { FileUtil.allocatedSize($0) }
    let targets = [
        RemovalTarget(name: "big1.bin", url: f1, size: size(f1), category: .other),
        RemovalTarget(name: "big2.bin", url: f2, size: size(f2), category: .other)
    ]
    let request = BatchRemovalRequest(kind: .largeFile, title: "Self-test cleanup", targets: targets)
    let report = try await engine.executeBatch(request, installed: [], policy: policy, onUpdate: { _ in })
    try expectEqual(report.status, .committed, "batch transaction committed")
    try expect(report.freedBytes > 0, "freed bytes reported")
    try expectEqual(report.deletedFileCount, 2, "both files permanently deleted")
    try expect(!FileManager.default.fileExists(atPath: f1.path), "file 1 gone")
    try expect(!FileManager.default.fileExists(atPath: f2.path), "file 2 gone")
    try expect(report.verification.fileResidues.isEmpty, "no file residues after commit")

    let history = await engine.history()
    try expectEqual(history.count, 1, "one history record written")
    try expectEqual(history.first?.status, .committed)
    try expect(history.first?.targetName == "Self-test cleanup", "history target name")
    try expect(history.first?.id == report.historyID, "history record matches report")

    // Engine-level license gate: an expired trial must refuse to execute.
    let expiredDir = fx.root.appendingPathComponent("expired-support", isDirectory: true)
    try FileManager.default.createDirectory(at: expiredDir, withIntermediateDirectories: true)
    let f3 = dir.appendingPathComponent("big3.bin")
    try Data(count: 1_048_576).write(to: f3)
    let expiredStore = try LocalStore(directory: expiredDir)
    let expiredLicense = LicenseManager(directory: expiredDir, useKeychain: false,
                                        now: { Date().addingTimeInterval(-20 * 86400) }, deviceIDProvider: { "SELF-TEST" })
    _ = await expiredLicense.loadOrStart()
    // Re-load with the real current clock: more than 15 days have elapsed since the fake first launch.
    let gateLicense = LicenseManager(directory: expiredDir, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST" })
    let gateEngine = try OrbitEngine(config: StagingConfig(supportDirectory: expiredDir, homeDirectory: fx.root),
                                     store: expiredStore, license: gateLicense)
    do {
        _ = try await gateEngine.executeBatch(BatchRemovalRequest(kind: .largeFile, title: "blocked",
                                                                  targets: [RemovalTarget(name: "big3.bin", url: f3, size: size(f3), category: .other)]),
                                              installed: [], policy: policy, onUpdate: { _ in })
        throw TestFailure(message: "expired license must block execution", file: #file, line: #line)
    } catch EngineError.licenseExpired {
        try expect(FileManager.default.fileExists(atPath: f3.path), "file untouched when license expired")
    }
}

private func testPermissionDeniedClassificationAndBatchSkip() async throws {
    // rename(2) errno mapping: permission / read-only errors are per-item skips, not transaction failures.
    if case .permissionDenied = StagingError.fromRenameErrno(EPERM, "Operation not permitted") {} else {
        throw TestFailure(message: "EPERM must map to permissionDenied", file: #file, line: #line)
    }
    if case .permissionDenied = StagingError.fromRenameErrno(EACCES, "Permission denied") {} else {
        throw TestFailure(message: "EACCES must map to permissionDenied", file: #file, line: #line)
    }
    if case .readOnlyVolume = StagingError.fromRenameErrno(EROFS, "Read-only file system") {} else {
        throw TestFailure(message: "EROFS must map to readOnlyVolume", file: #file, line: #line)
    }
    if case .crossVolume = StagingError.fromRenameErrno(EXDEV, "Cross-device link") {} else {
        throw TestFailure(message: "EXDEV must map to crossVolume", file: #file, line: #line)
    }
    if case .notFound = StagingError.fromRenameErrno(ENOENT, "No such file") {} else {
        throw TestFailure(message: "ENOENT must map to notFound", file: #file, line: #line)
    }
    if case .renameFailed = StagingError.fromRenameErrno(EIO, "Input/output error") {} else {
        throw TestFailure(message: "other errno must map to renameFailed", file: #file, line: #line)
    }

    // Batch with 2 accessible + 3 permission-locked items: must commit the accessible ones and skip
    // the locked ones, never trip the circuit breaker or roll back the whole transaction.
    let fx = try Fixture("perm-batch")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-PERM" })
    let engine = try OrbitEngine(config: config, store: store, license: license)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let fm = FileManager.default

    let openDir = fx.root.appendingPathComponent("open", isDirectory: true)
    let lockedDir = fx.root.appendingPathComponent("locked", isDirectory: true)
    try fm.createDirectory(at: openDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let f1 = openDir.appendingPathComponent("a.bin")
    let f2 = openDir.appendingPathComponent("b.bin")
    try Data(count: 8192).write(to: f1)
    try Data(count: 8192).write(to: f2)
    var targets: [RemovalTarget] = [
        RemovalTarget(name: "a.bin", url: f1, size: FileUtil.allocatedSize(f1), category: .other),
        RemovalTarget(name: "b.bin", url: f2, size: FileUtil.allocatedSize(f2), category: .other)
    ]
    for i in 0..<3 {
        let f = lockedDir.appendingPathComponent("locked\(i).bin")
        try Data(count: 8192).write(to: f)
        targets.append(RemovalTarget(name: "locked\(i).bin", url: f, size: FileUtil.allocatedSize(f), category: .other))
    }
    // Read+execute only: rename(2) inside this directory fails with EACCES for the owner.
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }

    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .largeFile, title: "Permission skip test", targets: targets),
                                               installed: [], policy: policy, onUpdate: { _ in })
    try expectEqual(report.status, .partial, "accessible items commit while locked items are skipped")
    try expect(report.circuitTrigger == nil, "permission denials must not trip the circuit breaker")
    try expectEqual(report.deletedFileCount, 2, "both accessible files deleted")
    try expect(!fm.fileExists(atPath: f1.path), "accessible file 1 deleted")
    try expect(!fm.fileExists(atPath: f2.path), "accessible file 2 deleted")
    for i in 0..<3 {
        let f = lockedDir.appendingPathComponent("locked\(i).bin")
        try expect(fm.fileExists(atPath: f.path), "locked file \(i) kept in place")
    }
    try expectEqual(report.blocked.filter { $0.reason == .permissionDenied }.count, 3, "three items reported as permissionDenied")
    try expect(report.blocked.allSatisfy { $0.reason != .concurrentTransaction && $0.reason != .stagingFailed }, "no bogus rename-failure reasons")
    let hist = await engine.history()
    try expectEqual(hist.first?.status, .partial)
    try expect(hist.first?.rollbackReason == nil, "no rollback reason recorded")
    let detail = hist.first?.detailJSON ?? ""
    try expect(detail.contains("permissionDenied"), "history detail keeps the permissionDenied reason")
}

private func testPermissionPromptRetryContinuesBatch() async throws {
    let fx = try Fixture("perm-retry")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-RETRY" })
    let engine = try OrbitEngine(config: config, store: store, license: license)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let fm = FileManager.default

    let openDir = fx.root.appendingPathComponent("open", isDirectory: true)
    let lockedDir = fx.root.appendingPathComponent("locked", isDirectory: true)
    try fm.createDirectory(at: openDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let f1 = openDir.appendingPathComponent("a.bin")
    let f2 = lockedDir.appendingPathComponent("locked.bin")
    try Data(count: 4096).write(to: f1)
    try Data(count: 4096).write(to: f2)
    let targets = [
        RemovalTarget(name: "a.bin", url: f1, size: FileUtil.allocatedSize(f1), category: .other),
        RemovalTarget(name: "locked.bin", url: f2, size: FileUtil.allocatedSize(f2), category: .other)
    ]
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }

    let counter = PromptCounter()
    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .largeFile, title: "Permission retry test", targets: targets),
                                               installed: [], policy: policy,
                                               onPermissionDenied: { retryCount in
        await counter.record(retryCount)
        // Simulate the user granting Full Disk Access in System Settings, then clicking "continue".
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path)
        return .retry
    }, onUpdate: { _ in })

    let prompts = await counter.prompts
    try expectEqual(prompts, [0], "one prompt with initial retry count")
    try expectEqual(report.status, .committed, "transaction completes after grant and retry")
    try expectEqual(report.deletedFileCount, 2, "both files deleted after retry")
    try expect(!fm.fileExists(atPath: f1.path), "accessible file deleted")
    try expect(!fm.fileExists(atPath: f2.path), "previously denied file deleted after grant")
    try expect(report.circuitTrigger == nil, "no circuit breaker after recovery")
}

private actor PromptCounter {
    private(set) var prompts: [Int] = []
    func record(_ retryCount: Int) { prompts.append(retryCount) }
}

private func testAppBundlePermissionSkipsAsAdminRequiredWithoutPrompt() async throws {
    let fx = try Fixture("app-bundle-admin")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-ADMIN" })
    let denyAdmin = DenyAdminMover()
    let engine = try OrbitEngine(config: config, store: store, license: license, adminMover: denyAdmin)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let fm = FileManager.default

    let openDir = fx.root.appendingPathComponent("open", isDirectory: true)
    let lockedDir = fx.root.appendingPathComponent("locked", isDirectory: true)
    try fm.createDirectory(at: openDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let okFile = openDir.appendingPathComponent("residue.plist")
    try Data(count: 2048).write(to: okFile)

    // Root-owned / App Store bundle style target: an `.app` directory inside a read-only parent,
    // so rename(2) fails with EACCES (Permission denied), exactly like /Applications/WPS Office.app.
    let fakeApp = lockedDir.appendingPathComponent("Protected.app", isDirectory: true)
    try fm.createDirectory(at: fakeApp, withIntermediateDirectories: true)
    try Data(count: 1024).write(to: fakeApp.appendingPathComponent("Info.plist"))
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }

    let targets = [
        RemovalTarget(name: "residue.plist", url: okFile, size: FileUtil.allocatedSize(okFile), category: .other),
        RemovalTarget(name: "Protected.app", url: fakeApp, size: FileUtil.allocatedSize(fakeApp), category: .other)
    ]
    let counter = PromptCounter()
    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .uninstall, title: "App bundle admin test", targets: targets),
                                               installed: [], policy: policy,
                                               onPermissionDenied: { retryCount in
        await counter.record(retryCount)
        return .skip
    }, onUpdate: { _ in })

    let prompts = await counter.prompts
    try expect(prompts.isEmpty, "app bundle permission errors must never trigger the Full Disk Access prompt")
    try expectEqual(report.status, .partial, "residue commits while the protected app bundle is skipped")
    try expect(report.circuitTrigger == nil, "admin-required skip must not trip the circuit breaker")
    try expect(!fm.fileExists(atPath: okFile.path), "accessible residue deleted")
    try expect(fm.fileExists(atPath: fakeApp.path), "protected app bundle kept in place")
    try expectEqual(report.blocked.filter { $0.reason == .adminRequired }.count, 1, "bundle reported as adminRequired")
    try expect(report.blocked.allSatisfy { $0.reason != .permissionDenied }, "no misleading FDA permissionDenied reason")
    let detail = await engine.history().first?.detailJSON ?? ""
    try expect(detail.contains("adminRequired"), "history detail keeps adminRequired reason")
    try expect(!detail.contains("permissionDenied"), "history detail does not claim FDA was the problem")
}

// MARK: - Duplicate bundle ID row identity

func testDuplicateBundleIDAppsHaveUniqueIDs() async throws {
    let a = AppInventory.recordID(bundleID: "com.tencent.xinWeChat", url: URL(fileURLWithPath: "/Applications/WeChat.app"))
    let b = AppInventory.recordID(bundleID: "com.tencent.xinWeChat", url: URL(fileURLWithPath: "/Applications/WeChat 2.app"))
    try expect(a != b, "two copies sharing a bundle ID must get distinct list identities")
    try expect(a.hasPrefix("com.tencent.xinWeChat@"), "identity keeps the bundle ID readable")
    let noID1 = AppInventory.recordID(bundleID: nil, url: URL(fileURLWithPath: "/Applications/A.app"))
    let noID2 = AppInventory.recordID(bundleID: nil, url: URL(fileURLWithPath: "/Applications/B.app"))
    try expect(noID1 != noID2, "path-only identities stay distinct")
    let same = AppInventory.recordID(bundleID: "com.acme.app", url: URL(fileURLWithPath: "/Applications/./Acme.app"))
    try expectEqual(same, AppInventory.recordID(bundleID: "com.acme.app", url: URL(fileURLWithPath: "/Applications/Acme.app")), "identities normalize paths")
}

// MARK: - Administrator elevation for root-owned app bundles

private final class DenyAdminMover: AdminMoving, @unchecked Sendable {
    private let lock = NSLock()
    private var callCount = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return callCount }
    func move(from source: URL, to destination: URL) async -> Bool {
        lock.lock(); callCount += 1; lock.unlock()
        return false
    }
}

/// Simulates the privileged rename performed by `AdminMover` (in tests the fixture is owned by us,
/// so relaxing the parent directory lets the same rename succeed).
private final class UnlockingAdminMover: AdminMoving, @unchecked Sendable {
    let lockedParent: URL
    private let lock = NSLock()
    private var callCount = 0
    var calls: Int { lock.lock(); defer { lock.unlock() }; return callCount }
    init(lockedParent: URL) { self.lockedParent = lockedParent }
    func move(from source: URL, to destination: URL) async -> Bool {
        lock.lock(); callCount += 1; lock.unlock()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedParent.path)
        return rename(source.path, destination.path) == 0
    }
}

private func testAdminElevationStagesAndDeletesProtectedAppBundle() async throws {
    let fx = try Fixture("admin-elevate")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-ELEVATE" })
    let fm = FileManager.default

    let openDir = fx.root.appendingPathComponent("open", isDirectory: true)
    let lockedDir = fx.root.appendingPathComponent("locked", isDirectory: true)
    try fm.createDirectory(at: openDir, withIntermediateDirectories: true)
    try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let okFile = openDir.appendingPathComponent("residue.plist")
    try Data(count: 2048).write(to: okFile)

    let fakeApp = lockedDir.appendingPathComponent("Protected.app", isDirectory: true)
    try fm.createDirectory(at: fakeApp.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try Data(count: 1024).write(to: fakeApp.appendingPathComponent("Contents/Info.plist"))
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }

    let mover = UnlockingAdminMover(lockedParent: lockedDir)
    let engine = try OrbitEngine(config: config, store: store, license: license, adminMover: mover)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let targets = [
        RemovalTarget(name: "residue.plist", url: okFile, size: FileUtil.allocatedSize(okFile), category: .other),
        RemovalTarget(name: "Protected.app", url: fakeApp, size: FileUtil.allocatedSize(fakeApp), category: .other)
    ]
    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .uninstall, title: "Admin elevation test", targets: targets),
                                               installed: [], policy: policy, onUpdate: { _ in })

    try expectEqual(mover.calls, 1, "administrator move requested once for the protected app bundle")
    try expectEqual(report.status, .committed, "transaction commits after administrator-authorized staging")
    try expect(report.circuitTrigger == nil, "no circuit breaker for elevated staging")
    try expect(report.blocked.isEmpty, "no adminRequired block once elevation succeeds")
    try expect(!fm.fileExists(atPath: okFile.path), "accessible residue deleted")
    try expect(!fm.fileExists(atPath: fakeApp.path), "protected app bundle removed after staged commit")
}

private func testAdminElevationDeclinedSkipsBundleOnly() async throws {
    // Cancelling the administrator dialog behaves exactly like the previous adminRequired skip.
    let fx = try Fixture("admin-declined")
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-DECLINE" })
    let fm = FileManager.default
    let lockedDir = fx.root.appendingPathComponent("locked", isDirectory: true)
    try fm.createDirectory(at: lockedDir, withIntermediateDirectories: true)
    let fakeApp = lockedDir.appendingPathComponent("Protected.app", isDirectory: true)
    try fm.createDirectory(at: fakeApp, withIntermediateDirectories: true)
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedDir.path) }

    let mover = DenyAdminMover()
    let engine = try OrbitEngine(config: config, store: store, license: license, adminMover: mover)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .uninstall, title: "Admin decline test",
                                                                    targets: [RemovalTarget(name: "Protected.app", url: fakeApp,
                                                                                            size: FileUtil.allocatedSize(fakeApp), category: .other)]),
                                               installed: [], policy: policy, onUpdate: { _ in })
    try expectEqual(mover.calls, 1, "one administrator prompt attempted")
    try expect(fm.fileExists(atPath: fakeApp.path), "bundle kept in place after cancellation")
    try expectEqual(report.blocked.filter { $0.reason == .adminRequired }.count, 1, "reported as adminRequired")
    try expect(report.circuitTrigger == nil, "cancelled elevation never trips the circuit breaker")
}

/// Simulates administrator-authorized operations on root-owned system components: the parent
/// directory stays locked for the user, elevation makes the move/removal succeed.
private final class RootSystemAdminMover: AdminMoving, @unchecked Sendable {
    let lockedParent: URL
    private let lock = NSLock()
    private var preserveCount = 0
    private var removeCount = 0
    var preservingMoves: Int { lock.lock(); defer { lock.unlock() }; return preserveCount }
    var removals: Int { lock.lock(); defer { lock.unlock() }; return removeCount }
    init(lockedParent: URL) { self.lockedParent = lockedParent }
    func move(from source: URL, to destination: URL) async -> Bool { false }
    func movePreservingOwnership(from source: URL, to destination: URL) async -> Bool {
        lock.lock(); preserveCount += 1; lock.unlock()
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedParent.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedParent.path) }
        return rename(source.path, destination.path) == 0
    }
    func remove(_ url: URL) async -> Bool {
        lock.lock(); removeCount += 1; lock.unlock()
        try? FileManager.default.removeItem(at: url)
        return !FileManager.default.fileExists(atPath: url.path)
    }
    func run(_ executable: String, arguments: [String]) async -> Bool { true }
}

private func testAdminElevationStagesAndRemovesSystemLevelResidue() async throws {
    let fx = try Fixture("system-admin")
    let fm = FileManager.default
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try fm.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-SYS-ADMIN" })
    let lockedParent = fx.root.appendingPathComponent("Library/LaunchDaemons", isDirectory: true)
    try fm.createDirectory(at: lockedParent, withIntermediateDirectories: true)
    let plist = lockedParent.appendingPathComponent("com.acme.demo.plist")
    try Data("plist".utf8).write(to: plist)
    let plugin = lockedParent.appendingPathComponent("FakeHelper", isDirectory: true)
    try fm.createDirectory(at: plugin, withIntermediateDirectories: true)
    try Data("bin".utf8).write(to: plugin.appendingPathComponent("FakeHelper"))
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lockedParent.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lockedParent.path) }

    let mover = RootSystemAdminMover(lockedParent: lockedParent)
    let engine = try OrbitEngine(config: config, store: store, license: license, adminMover: mover)
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let targets = [
        RemovalTarget(name: "com.acme.demo.plist", url: plist, size: FileUtil.allocatedSize(plist),
                      category: .launchDaemons, requiresAuthorization: true),
        RemovalTarget(name: "FakeHelper", url: plugin, size: FileUtil.allocatedSize(plugin),
                      category: .privilegedHelpers, requiresAuthorization: true)
    ]
    let report = try await engine.executeBatch(BatchRemovalRequest(kind: .orphan, title: "System residue test", targets: targets),
                                               installed: [], policy: policy, onUpdate: { _ in })
    try expectEqual(report.status, .committed, "system-level residue is removed via administrator authorization")
    try expect(report.circuitTrigger == nil, "no circuit breaker for elevated system cleanup")
    try expect(report.blocked.isEmpty, "no needsAuthorization block once elevation succeeds")
    try expectEqual(mover.preservingMoves, 2, "root-owned items staged with ownership preserved")
    try expectEqual(mover.removals, 2, "staged root-owned items permanently deleted via admin")
    try expect(!fm.fileExists(atPath: plist.path), "launch daemon plist removed")
    try expect(!fm.fileExists(atPath: plugin.path), "privileged helper bundle removed")
}

// MARK: - Duplicate bundle ID residues stay deletable for a clean uninstall

private func testDuplicateBundleIDResidueStaysSelectable() async throws {
    let fx = try Fixture("dup-bid")
    let fm = FileManager.default
    let appAURL = fx.root.appendingPathComponent("Applications/WeChat.app", isDirectory: true)
    let appBURL = fx.root.appendingPathComponent("Applications/WeChat 2.app", isDirectory: true)
    try fm.createDirectory(at: appAURL.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    try fm.createDirectory(at: appBURL.appendingPathComponent("Contents"), withIntermediateDirectories: true)
    let bid = "com.tencent.xinWeChat"
    let appA = AppRecord(id: AppInventory.recordID(bundleID: bid, url: appAURL), displayName: "WeChat", bundleID: bid,
                         bundleURL: appAURL, version: "1", bundleSize: 1000)
    let appB = AppRecord(id: AppInventory.recordID(bundleID: bid, url: appBURL), displayName: "WeChat 2", bundleID: bid,
                         bundleURL: appBURL, version: "1", bundleSize: 1000)
    let container = fx.root.appendingPathComponent("Library/Containers/\(bid)", isDirectory: true)
    try fm.createDirectory(at: container, withIntermediateDirectories: true)
    let prefs = fx.path("Library/Preferences/\(bid).plist")
    var index = ResidueIndex()
    index.entries.append(makeEntry(url: container, name: bid, category: .containers, bundleID: bid))
    index.entries.append(makeEntry(url: prefs, name: "\(bid).plist", category: .preferences))
    let matcher = ResidueMatcher(rules: fx.rules)

    // Another copy sharing the bundle ID must not lock the residues: uninstalling must clean them.
    let both = matcher.match(app: appA, index: index, installed: [appA, appB], guardContext: context(fx, installed: [appA, appB]))
    let appItem = try require(both.first(where: { $0.isMandatory }), "mandatory app item present")
    try expect(!appItem.isShared, "the app bundle itself is not shared")
    try expect(appItem.isSelected, "the app bundle stays selectable")
    let containerItem = try require(both.first(where: { $0.url.path == container.path }), "container matched")
    try expect(!containerItem.isShared, "same-bundle-ID container stays deletable")
    try expect(containerItem.isSelected, "same-bundle-ID container preselected for clean removal")
    if case .denied = containerItem.guardVerdict {
        throw TestFailure(message: "duplicate bundle-ID residue must not be guard-denied", file: #file, line: #line)
    }
    let prefsItem = try require(both.first(where: { $0.url.path == prefs.path }), "prefs matched")
    try expect(!prefsItem.isShared && prefsItem.isSelected, "prefs also stay deletable")

    let single = matcher.match(app: appA, index: index, installed: [appA], guardContext: context(fx, installed: [appA]))
    let soloContainer = try require(single.first(where: { $0.url.path == container.path }), "container matched for single copy")
    try expect(!soloContainer.isShared, "single copy owns its residue")
    try expect(soloContainer.isSelected, "single copy residue preselected")
}

// MARK: - Uninstall verification scope

private func makeSharedBundleIndex(container: URL, prefs: URL, bundleID: String) -> ResidueIndex {
    var index = ResidueIndex()
    index.entries.append(makeEntry(url: container, name: bundleID, category: .containers, bundleID: bundleID))
    index.entries.append(makeEntry(url: prefs, name: "\(bundleID).plist", category: .preferences))
    return index
}

private func testDuplicateBundleIDUninstallCleansResiduesEndToEnd() async throws {
    let fx = try Fixture("shared-verify")
    let fm = FileManager.default
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try fm.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-SHARED-VERIFY" })
    let bid = "com.acme.dupdemo"
    let appAURL = fx.root.appendingPathComponent("Applications/Acme Demo.app", isDirectory: true)
    let appBURL = fx.root.appendingPathComponent("Applications/Acme Demo 2.app", isDirectory: true)
    try fm.createDirectory(at: appAURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try fm.createDirectory(at: appBURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    let appA = AppRecord(id: AppInventory.recordID(bundleID: bid, url: appAURL), displayName: "Acme Demo", bundleID: bid,
                         bundleURL: appAURL, version: "1", bundleSize: 1000)
    let appB = AppRecord(id: AppInventory.recordID(bundleID: bid, url: appBURL), displayName: "Acme Demo 2", bundleID: bid,
                         bundleURL: appBURL, version: "1", bundleSize: 1000)
    let container = fx.root.appendingPathComponent("Library/Containers/\(bid)", isDirectory: true)
    try fm.createDirectory(at: container, withIntermediateDirectories: true)
    let prefs = fx.path("Library/Preferences/\(bid).plist")
    let index = makeSharedBundleIndex(container: container, prefs: prefs, bundleID: bid)
    let installed = [appA, appB]
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let engine = try OrbitEngine(config: config, store: store, license: license)
    let (plan, _) = await engine.plan(for: appB, installed: installed, index: index, policy: policy, deepCleanEnabled: true)
    let selected = plan.selectedItems
    try expect(selected.contains { $0.url.standardizedFileURL.path == appBURL.standardizedFileURL.path }, "app bundle selected")
    try expect(selected.contains { $0.url.standardizedFileURL.path == container.standardizedFileURL.path }, "same-bundle-ID container selected")
    try expect(selected.contains { $0.url.standardizedFileURL.path == prefs.standardizedFileURL.path }, "same-bundle-ID prefs selected")

    let report = try await engine.executeUninstall(app: appB, selected: selected, planScoped: [], index: index,
                                                   installed: installed, policy: policy, deepCleanEnabled: true,
                                                   quitApp: { _ in true }, onUpdate: { _ in })
    try expectEqual(report.status, .committed, "uninstall of the duplicate copy commits cleanly")
    try expect(report.circuitTrigger == nil, "no verification false positive")
    try expect(report.verification.fileResidues.isEmpty, "no file residues remain")
    try expect(!fm.fileExists(atPath: appBURL.path), "app bundle removed")
    try expect(!fm.fileExists(atPath: container.path), "same-bundle-ID container removed")
    try expect(!fm.fileExists(atPath: prefs.path), "same-bundle-ID prefs removed")
    try expect(fm.fileExists(atPath: appAURL.path), "the other app copy itself stays")
    try expect(!report.outcomes.contains { $0.action == .resetPrivacy }, "privacy reset skipped for shared bundle ID")
    try expect(report.notes.contains("privacyResetSkipped:sharedBundle"), "note explains the skipped privacy reset")
}

private func testUninstallVerifyIgnoresUserUncheckedResidue() async throws {
    let fx = try Fixture("unchecked-verify")
    let fm = FileManager.default
    let support = fx.root.appendingPathComponent("support", isDirectory: true)
    try fm.createDirectory(at: support, withIntermediateDirectories: true)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let store = try LocalStore(directory: support)
    let license = LicenseManager(directory: support, useKeychain: false, now: { Date() }, deviceIDProvider: { "SELF-TEST-UNCHECKED" })
    let bid = "com.acme.dupdemo"
    let appURL = fx.root.appendingPathComponent("Applications/Acme Demo 2.app", isDirectory: true)
    try fm.createDirectory(at: appURL.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    let app = AppRecord(id: AppInventory.recordID(bundleID: bid, url: appURL), displayName: "Acme Demo 2", bundleID: bid,
                        bundleURL: appURL, version: "1", bundleSize: 1000)
    let container = fx.root.appendingPathComponent("Library/Containers/\(bid)", isDirectory: true)
    try fm.createDirectory(at: container, withIntermediateDirectories: true)
    let prefs = fx.path("Library/Preferences/\(bid).plist")
    let index = makeSharedBundleIndex(container: container, prefs: prefs, bundleID: bid)
    let installed = [app]
    let policy = SafetyPolicy(rules: fx.rules, extraRoots: [fx.root.path])
    let engine = try OrbitEngine(config: config, store: store, license: license)
    let (plan, _) = await engine.plan(for: app, installed: installed, index: index, policy: policy, deepCleanEnabled: true)
    let appItem = try require(plan.items.first(where: { $0.isMandatory }), "mandatory app bundle present")
    try expect(plan.selectedItems.contains { $0.url.standardizedFileURL.path == container.standardizedFileURL.path },
               "owned residue preselected before manual uncheck")

    // User manually unchecks the residue and removes only the application bundle.
    let report = try await engine.executeUninstall(app: app, selected: [appItem], planScoped: [], index: index,
                                                   installed: installed, policy: policy, deepCleanEnabled: true,
                                                   quitApp: { _ in true }, onUpdate: { _ in })
    try expectEqual(report.status, .committed, "commits when unchecked residues remain")
    try expect(report.circuitTrigger == nil, "unchecked residue must not trip verification")
    try expect(report.verification.fileResidues.isEmpty, "unchecked entries are not file residues")
    try expect(!fm.fileExists(atPath: appURL.path), "app bundle is removed")
    try expect(fm.fileExists(atPath: container.path), "unchecked container remains")
    try expect(fm.fileExists(atPath: prefs.path), "unchecked preferences remain")
}

// MARK: - Root-owned staged items (admin confirmation completes the delete)

private func testCommitFallsBackToAdminForRootOwnedStagedItem() async throws {
    let fx = try Fixture("root-commit")
    let (keeper, store, _) = try makeKeeper(fx)
    let fm = FileManager.default
    let bundle = fx.root.appendingPathComponent("Applications/RootTool.app", isDirectory: true)
    try fm.createDirectory(at: bundle.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
    try Data("payload".utf8).write(to: bundle.appendingPathComponent("Contents/MacOS/RootTool"))
    let ticket = try await keeper.stage(url: bundle, txnID: "txn-root-commit", historyID: "h-root", store: store)
    let txnDir = URL(fileURLWithPath: ticket.stagingPath).deletingLastPathComponent()
    // Make the transaction directory read-only so the user-level removeItem fails as it does for
    // a root-owned app bundle in staging; the privileged remover then completes the deletion.
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: txnDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: txnDir.path) }

    var adminCalls = 0
    let result = await keeper.commit(txnID: "txn-root-commit", store: store, removeRoot: { url in
        adminCalls += 1
        let parent = url.deletingLastPathComponent()
        _ = try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try? FileManager.default.removeItem(at: url)
        return !FileManager.default.fileExists(atPath: url.path)
    })
    try expectEqual(result.deleted, 1, "commit counts the item once administrator confirmation removes it")
    try expect(result.failed.isEmpty, "no failed items remain after privileged removal")
    try expectEqual(adminCalls, 1, "administrator remover invoked as fallback")
    try expect(!fm.fileExists(atPath: ticket.stagingPath), "staged root-owned item is actually deleted")
    let tickets = try await store.tickets(txnID: "txn-root-commit")
    try expect(tickets.allSatisfy { $0.state == "committed" }, "ticket marked committed once removed")
    let pending = try await store.stagedTransactions()
    try expect(!pending.contains("txn-root-commit"), "no staged leftovers remain")
}

private func testFailedCommitKeepsTicketForLaterAdminRetry() async throws {
    let fx = try Fixture("commit-retry")
    let (keeper, store, _) = try makeKeeper(fx)
    let fm = FileManager.default
    let file = fx.path("Library/Application Support/RootTool/data.bin")
    let ticket = try await keeper.stage(url: file, txnID: "txn-retry", historyID: "h-retry", store: store)
    let txnDir = URL(fileURLWithPath: ticket.stagingPath).deletingLastPathComponent()
    try fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: txnDir.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: txnDir.path) }

    // Without administrator authorization the removal fails: the ticket must stay "staged"
    // (not silently marked committed) so a later launch can retry once the user confirms.
    let first = await keeper.commit(txnID: "txn-retry", store: store, removeRoot: nil)
    try expectEqual(first.deleted, 0, "nothing deleted without privilege")
    try expectEqual(first.failed.count, 1, "failure reported")
    try expect(fm.fileExists(atPath: ticket.stagingPath), "staged item kept for retry")
    let afterFirst = try await store.tickets(txnID: "txn-retry")
    try expect(afterFirst.allSatisfy { $0.state == "staged" }, "failed ticket stays staged")
    let pending = try await store.stagedTransactions()
    try expect(pending.contains("txn-retry"), "committed-but-leftover ticket still discovered for cleanup")

    // Once the user confirms (administrator removal available), the retry finishes the delete.
    try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: txnDir.path)
    let second = await keeper.commit(txnID: "txn-retry", store: store, removeRoot: { url in
        try? FileManager.default.removeItem(at: url)
        return !FileManager.default.fileExists(atPath: url.path)
    })
    try expectEqual(second.deleted, 1, "retry deletes the leftover staged item")
    try expect(second.failed.isEmpty, "no failures on retry")
    try expect(!fm.fileExists(atPath: ticket.stagingPath), "staged file gone after retry")
    let afterSecond = try await store.tickets(txnID: "txn-retry")
    try expect(afterSecond.allSatisfy { $0.state == "committed" }, "ticket committed after retry")
}

private func testInterruptedRecoveryRestoresAndClosesHistory() async throws {
    let fx = try Fixture("interrupted")
    let (keeper, store, support) = try makeKeeper(fx)
    let fm = FileManager.default
    let file = fx.path("Library/Application Support/Demo/data.bin")
    let history = HistoryRecord(id: "h-int", kind: .uninstall, targetName: "Demo", bundleID: "com.acme.demo",
                                freedBytes: 0, itemCount: 1, status: .inProgress)
    try await store.insertHistory(history)
    let ticket = try await keeper.stage(url: file, txnID: "txn-int", historyID: "h-int", store: store)
    let config = StagingConfig(supportDirectory: support, homeDirectory: fx.root)
    let executor = DeletionExecutor(config: config, rules: fx.rules, store: store)
    let pending = await executor.pendingInterrupted()
    try expect(pending.contains { $0.txnID == "txn-int" }, "staged txn reported as interrupted")
    let rb = await executor.rollbackInterrupted(txnID: "txn-int")
    try expectEqual(rb.restoredCount, 1, "manual recovery restored the item")
    try expect(fm.fileExists(atPath: file.path), "original restored to its path")
    try expect(!fm.fileExists(atPath: ticket.stagingPath), "staged copy moved back")
    let rows = try await store.fetchHistory(limit: 20)
    try expectEqual(rows.first { $0.id == "h-int" }?.status, .rolledBack, "history no longer stuck inProgress")
    let after = await executor.pendingInterrupted()
    try expect(!after.contains { $0.txnID == "txn-int" }, "no pending interruption after recovery")
}

private func testRestoredSuffixNormalization() throws {
    let name = "com.tencent (restored).yybmac"
    try expectEqual(ResidueMatcher.normalizedName(name), "com.tencent.yybmac", "restored suffix stripped")
    let entry = makeEntry(url: URL(fileURLWithPath: "/Users/demo/Library/Application Support/\(name)"),
                          name: name, category: .appSupport)
    try expectEqual(OrphanScanner.ownerID(for: entry), "com.tencent.yybmac",
                    "restored folder attributed to its original bundle ID")
    let plist = makeEntry(url: URL(fileURLWithPath: "/Users/demo/Library/Preferences/com.demo.helper (restored).plist"),
                          name: "com.demo.helper (restored).plist", category: .preferences)
    try expectEqual(OrphanScanner.ownerID(for: plist), "com.demo.helper", "restored plist normalized")
}

private func testSelfDataAndSelfQuitProtection() async throws {
    let rules = try RulePackLoader.load()
    let policy = SafetyPolicy(rules: rules)
    let ctx = GuardContext(installedApps: [], policy: policy, openPaths: [], planScoped: [], deepCleanEnabled: true)
    let home = NSHomeDirectory()
    let prefsPath = home + "/Library/Preferences/cn.orbitclean.app.plist"
    let supportPath = home + "/Library/Application Support/OrbitClean"
    var index = ResidueIndex()
    index.entries.append(makeEntry(url: URL(fileURLWithPath: prefsPath), name: "cn.orbitclean.app.plist", category: .preferences))
    index.entries.append(makeEntry(url: URL(fileURLWithPath: supportPath), name: "OrbitClean", category: .appSupport))
    let found = OrphanScanner(rules: rules).scan(index: index, installed: [], guardContext: ctx)
    try expect(!found.contains { $0.url.path == prefsPath }, "OrbitClean preferences must never be offered as orphan")
    try expect(!found.contains { $0.url.path == supportPath }, "OrbitClean data must never be offered as orphan")
    try expect(OrphanScanner.isOwnData(owner: "cn.orbitclean.app", path: prefsPath), "own data detected by owner")
    // Self-quit guard: own pid, own bundle ID and own /Applications path must all be rejected.
    try expect(AppQuitter.isSelfProcess(pid: getpid(), bundleID: nil, bundlePath: nil), "own pid protected")
    try expect(AppQuitter.isSelfProcess(pid: 1, bundleID: "cn.orbitclean.app", bundlePath: nil), "own bundle ID protected")
    try expect(AppQuitter.isSelfProcess(pid: 1, bundleID: nil, bundlePath: "/Applications/OrbitClean.app"), "own app path protected")
    try expect(!AppQuitter.isSelfProcess(pid: 1, bundleID: "com.vendor.helper", bundlePath: "/Applications/Other.app"), "other apps still eligible")
}

// MARK: - Runner

print("OrbitClean self-test")
await runCase("RulePack loads rules, weights and protected paths") { try await testRulePack() }
await runCase("ResidueMatcher word-boundary tokens and confidence thresholds") { try await testWordBoundary() }
await runCase("ResidueMatcher exact bundle ID / container / launch agent signals") { try await testResidueSignals() }
await runCase("ResidueMatcher shared host folder protected") { try await testSharedHostFolder() }
await runCase("SafetyPolicy symlink, hard-block, whitelist and scope checks") { try await testSafetyPolicy() }
await runCase("CrashGuard denies Apple components and in-use files") { try await testCrashGuard() }
await runCase("StagingKeeper stage → rollback → conflict → commit lifecycle") { try await testStagingTransaction() }
await runCase("StagingKeeper not-found error and single-transaction lock") { try await testStagingErrorsAndLock() }
await runCase("LicenseManager 15-day trial and expiry gate") { try await testLicenseTrial() }
await runCase("LicenseManager clock rollback detection and tamper fallback") { try await testLicenseClockRollback() }
await runCase("LicenseManager offline activation (demo code, bad codes, restart)") { try await testLicenseActivation() }
await runCase("LicenseManager device-bound activation code") { try await testDeviceBoundLicense() }
await runCase("LargeFileScanner classification, threshold, tags and whitelist") { try await testLargeFiles() }
await runCase("Byte formatting and squarified treemap layout") { try await testFormattingAndTreemap() }
await runCase("OrbitEngine.executeBatch end-to-end commit, history and license gate") { try await testEngineBatchEndToEnd() }
await runCase("History 180-day retention, clear guard and system config snapshot") { try await testHistoryRetentionAndSystemConfig() }
await runCase("Permission-denied staging skips without circuit break") { try await testPermissionDeniedClassificationAndBatchSkip() }
await runCase("Permission prompt retry continues and commits after grant") { try await testPermissionPromptRetryContinuesBatch() }
await runCase("App bundle permission denial skips as adminRequired without FDA prompt") { try await testAppBundlePermissionSkipsAsAdminRequiredWithoutPrompt() }
await runCase("Apps sharing a bundle ID keep unique list identities") { try await testDuplicateBundleIDAppsHaveUniqueIDs() }
await runCase("Administrator elevation stages and removes a root-style app bundle") { try await testAdminElevationStagesAndDeletesProtectedAppBundle() }
await runCase("Declined administrator authorization skips the app bundle only") { try await testAdminElevationDeclinedSkipsBundleOnly() }
await runCase("Administrator elevation removes root-owned system-level residues") { try await testAdminElevationStagesAndRemovesSystemLevelResidue() }
await runCase("Duplicate bundle-ID residue stays selectable for clean uninstall") { try await testDuplicateBundleIDResidueStaysSelectable() }
await runCase("Duplicate bundle-ID uninstall cleans shared residues end to end") { try await testDuplicateBundleIDUninstallCleansResiduesEndToEnd() }
await runCase("Uninstall verify ignores residue the user left unchecked") { try await testUninstallVerifyIgnoresUserUncheckedResidue() }
await runCase("Commit falls back to administrator removal for root-owned staged items") { try await testCommitFallsBackToAdminForRootOwnedStagedItem() }
await runCase("Failed commit keeps ticket staged for later administrator retry") { try await testFailedCommitKeepsTicketForLaterAdminRetry() }
await runCase("Interrupted recovery restores items and closes inProgress history") { try await testInterruptedRecoveryRestoresAndClosesHistory() }
await runCase("Restored rollback conflict suffix maps back to original bundle ID") { try testRestoredSuffixNormalization() }
await runCase("OrbitClean own data is never an orphan and delete never quits itself") { try await testSelfDataAndSelfQuitProtection() }

// MARK: - History retention / clear guard / system config snapshot

func testHistoryRetentionAndSystemConfig() async throws {
    let dir = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Caches/OrbitCleanSelfTest/hist-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = try LocalStore(directory: dir)
    let old = Date().addingTimeInterval(-200 * 86400)
    for i in 0..<3 {
        let h = HistoryRecord(kind: .uninstall, targetName: "Old\(i)", bundleID: nil, freedBytes: 10,
                              itemCount: 1, createdAt: old, status: .committed)
        try await store.insertHistory(h)
    }
    let stuck = HistoryRecord(kind: .uninstall, targetName: "Stuck", bundleID: nil, freedBytes: 5,
                              itemCount: 1, createdAt: old, status: .inProgress)
    try await store.insertHistory(stuck)
    let recent = HistoryRecord(kind: .largeFile, targetName: "Recent.dmg", bundleID: nil, freedBytes: 20,
                               itemCount: 1, createdAt: Date().addingTimeInterval(-86400), status: .committed)
    try await store.insertHistory(recent)

    // 180-day retention keeps unfinished transactions even when old; old history is pruned on fetch.
    let fetched = try await store.fetchHistory(limit: 500)
    try expect(!fetched.contains { $0.targetName == "Old0" || $0.targetName == "Old1" || $0.targetName == "Old2" },
               "history older than 180 days should be pruned")
    try expect(fetched.contains { $0.targetName == "Stuck" && $0.status == .inProgress }, "in-progress record must be kept")
    try expect(fetched.contains { $0.targetName == "Recent.dmg" }, "recent record must be kept")

    // Clearing history never removes unfinished transaction records and is reported as blocked.
    try expect(await store.hasInProgressHistory(), "in-progress detection")
    let engine = try OrbitEngine(config: StagingConfig(supportDirectory: dir))
    let cleared = await engine.clearHistory()
    try expect(!cleared, "clearHistory must refuse while a transaction is in progress")
    try await store.clearHistory()
    let after = try await store.fetchHistory(limit: 500)
    try expect(after.count == 1 && after.first?.targetName == "Stuck", "only unfinished history should remain")

    // Original configuration of a system-level launchd item is captured for manual rebuild.
    let plistURL = dir.appendingPathComponent("com.demo.helper.plist")
    let plist: [String: Any] = ["Label": "com.demo.helper", "ProgramArguments": ["/Library/PrivilegedHelperTools/com.demo.helper", "--daemon"]]
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    try data.write(to: plistURL)
    let cfg = SystemConfigInspector.describe(path: plistURL.path, label: "fallback", action: "bootoutGui")
    try expectEqual(cfg.label, "com.demo.helper", "launchd label")
    try expectEqual(cfg.programArguments, ["/Library/PrivilegedHelperTools/com.demo.helper", "--daemon"], "program arguments")
    try expectEqual(cfg.action, "bootoutGui", "action")
    let missing = SystemConfigInspector.describe(path: dir.appendingPathComponent("nope.plist").path, label: "com.fallback")
    try expectEqual(missing.label, "com.fallback", "fallback label when plist is missing")
}

print("\n\(gPassed) passed, \(gFailed.count) failed")
if !gFailed.isEmpty {
    for f in gFailed { print("  FAILED: \(f)") }
    exit(1)
}

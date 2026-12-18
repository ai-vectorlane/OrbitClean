import Foundation
import CryptoKit
import Security
import IOKit
import OrbitKit

public struct LicenseSnapshotPayload: Codable, Sendable {
    public var v: Int
    public var deviceID: String
    public var firstLaunchAt: Double
    public var maxSeenAt: Double
    public var licensed: Bool
    public var plan: String?
    public var issuedAt: Double
}

private struct SignedEnvelope: Codable {
    var payload: String
    var signature: String
}

public actor LicenseManager {
    public static let trialDays = 15
    public static let trialSeconds: TimeInterval = 15 * 24 * 3600

    /// Public key that verifies offline activation codes signed by the vendor licensing service.
    public static let activationPublicKeyBase64 = "Vce9sSNhwAkUKKfg0PAGMHVMbUYFs5fsCyKajExeAoA="
    /// Demo offline activation code (payload deviceId "*", plan "pro"), signed with the demo private key that matches the bundled public key.
    public static let demoActivationCode = "OC1.eyJ2IjoxLCJwbGFuIjoicHJvIiwiZGV2aWNlSWQiOiIqIiwiaXNzdWVkQXQiOjE3OTc1MDk0NzMsIm5vdGUiOiJkZW1vIn0.aZUoTWIkZt4NQTv4ucrG85VfD-Z9VUD76LNjLzcuWth-s9R4y7SovoQoM5VbPDztoMRB8k9CK2k7yKOzcJO2Aw"
    /// Local-only key used to protect the trial/licence state file from casual editing.
    private static let localSeedBase64 = "ClRSFxjcvI9v7/XwZ0H5AZe855XgS31tLNjoLUzlyuo="

    private let directory: URL
    private let now: @Sendable () -> Date
    private let useKeychain: Bool
    private let activationKey: Curve25519.Signing.PublicKey
    private let localKey: Curve25519.Signing.PrivateKey
    private let deviceIDProvider: @Sendable () -> String
    private let keychainService = "cn.orbitclean.license"

    private var snapshot: LicenseSnapshot?
    private var payload: LicenseSnapshotPayload?
    private let fileURL: URL

    public init(directory: URL? = nil, useKeychain: Bool = true,
                now: @escaping @Sendable () -> Date = { Date() },
                activationPublicKeyBase64: String = LicenseManager.activationPublicKeyBase64,
                deviceIDProvider: @escaping @Sendable () -> String = LicenseManager.hardwareDeviceID) {
        let dir = directory ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/OrbitClean", isDirectory: true)
        self.directory = dir
        self.fileURL = dir.appendingPathComponent("license.json")
        self.now = now
        self.useKeychain = useKeychain
        self.activationKey = (try? Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: activationPublicKeyBase64) ?? Data())) ?? Curve25519.Signing.PrivateKey().publicKey
        let seed = Data(base64Encoded: LicenseManager.localSeedBase64) ?? Data(repeating: 7, count: 32)
        self.localKey = (try? Curve25519.Signing.PrivateKey(rawRepresentation: seed)) ?? Curve25519.Signing.PrivateKey()
        self.deviceIDProvider = deviceIDProvider
    }

    // MARK: Load / persist

    public func loadOrStart() -> LicenseSnapshot {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: fileURL), let p = verifyEnvelope(data) {
            payload = p
            return refresh(loadOnly: true)
        }
        // File missing or tampered: try Keychain backup.
        if useKeychain, let data = KeychainStore.read(service: keychainService), let p = verifyEnvelope(data) {
            payload = p
            try? data.write(to: fileURL, options: [.atomic])
            return refresh(loadOnly: true)
        }
        // New device / first launch: start the 15-day full-feature trial automatically.
        let t = now().timeIntervalSince1970
        let p = LicenseSnapshotPayload(v: 1, deviceID: deviceIDProvider(), firstLaunchAt: t, maxSeenAt: t,
                                       licensed: false, plan: nil, issuedAt: t)
        payload = p
        persist(p)
        return refresh(loadOnly: true)
    }

    public func refresh(loadOnly: Bool = false) -> LicenseSnapshot {
        if payload == nil { return loadOrStart() }
        guard var p = payload else { return licenseSnapshot() }
        let current = now().timeIntervalSince1970
        var anomaly = false
        if p.maxSeenAt > current + 24 * 3600 { anomaly = true }
        if current > p.maxSeenAt {
            p.maxSeenAt = current
            payload = p
            if !loadOnly { persist(p) }
        }
        let effectiveNow = max(current, p.maxSeenAt)
        let expires = p.firstLaunchAt + Self.trialSeconds
        let state: LicenseState
        if p.licensed {
            state = .licensed(plan: p.plan ?? "pro")
        } else if effectiveNow < expires {
            let remaining = max(1, Int(ceil((expires - effectiveNow) / 86400)))
            state = .trial(remainingDays: remaining, expiresAt: Date(timeIntervalSince1970: expires))
        } else {
            state = .expired(expiredAt: Date(timeIntervalSince1970: expires))
        }
        let s = LicenseSnapshot(state: state, firstLaunchAt: Date(timeIntervalSince1970: p.firstLaunchAt),
                                expiresAt: Date(timeIntervalSince1970: expires),
                                maxSeenAt: Date(timeIntervalSince1970: p.maxSeenAt),
                                deviceID: p.deviceID, clockAnomaly: anomaly)
        snapshot = s
        return s
    }

    private func licenseSnapshot() -> LicenseSnapshot {
        let p = payload ?? LicenseSnapshotPayload(v: 1, deviceID: deviceIDProvider(), firstLaunchAt: now().timeIntervalSince1970,
                                                  maxSeenAt: now().timeIntervalSince1970, licensed: false, plan: nil, issuedAt: 0)
        let expires = p.firstLaunchAt + Self.trialSeconds
        return LicenseSnapshot(state: .expired(expiredAt: Date(timeIntervalSince1970: expires)),
                               firstLaunchAt: Date(timeIntervalSince1970: p.firstLaunchAt),
                               expiresAt: Date(timeIntervalSince1970: expires),
                               maxSeenAt: Date(timeIntervalSince1970: p.maxSeenAt),
                               deviceID: p.deviceID, clockAnomaly: false)
    }

    private func verifyEnvelope(_ data: Data) -> LicenseSnapshotPayload? {
        guard let env = try? JSONDecoder().decode(SignedEnvelope.self, from: data),
              let payloadData = Data(base64Encoded: env.payload),
              let sigData = Data(base64Encoded: env.signature),
              localKey.publicKey.isValidSignature(sigData, for: payloadData),
              let p = try? JSONDecoder().decode(LicenseSnapshotPayload.self, from: payloadData),
              p.v == 1, p.deviceID == deviceIDProvider() || p.licensed else { return nil }
        return p
    }

    private func persist(_ p: LicenseSnapshotPayload) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        guard let payloadData = try? enc.encode(p),
              let sig = try? localKey.signature(for: payloadData) else { return }
        let env = SignedEnvelope(payload: payloadData.base64EncodedString(), signature: sig.base64EncodedString())
        guard let data = try? JSONEncoder().encode(env) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: [.atomic])
        if useKeychain { KeychainStore.write(data, service: keychainService) }
    }

    // MARK: Activation / restore

    /// Activates a Pro licence from an offline activation code: `OC1.<base64url(payload)>.<base64url(signature)>`.
    public func activate(code: String) throws -> LicenseSnapshot {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: ".").map(String.init)
        guard parts.count == 3, parts[0] == "OC1",
              let payloadData = Self.base64URLDecode(parts[1]),
              let sigData = Self.base64URLDecode(parts[2]) else { throw LicenseError.invalidFormat }
        guard activationKey.isValidSignature(sigData, for: payloadData) else { throw LicenseError.invalidSignature }
        guard let obj = try? JSONSerialization.jsonObject(with: payloadData) as? [String: Any],
              let plan = obj["plan"] as? String, plan == "pro" else { throw LicenseError.invalidFormat }
        let boundDevice = obj["deviceId"] as? String ?? "*"
        let currentDevice = deviceIDProvider()
        if boundDevice != "*" && boundDevice != currentDevice { throw LicenseError.deviceMismatch }

        var p = payload ?? LicenseSnapshotPayload(v: 1, deviceID: currentDevice, firstLaunchAt: now().timeIntervalSince1970,
                                                  maxSeenAt: now().timeIntervalSince1970, licensed: false, plan: nil,
                                                  issuedAt: now().timeIntervalSince1970)
        p.licensed = true
        p.plan = plan
        p.deviceID = currentDevice
        p.issuedAt = now().timeIntervalSince1970
        payload = p
        persist(p)
        return refresh(loadOnly: true)
    }

    public func restorePurchase() throws -> LicenseSnapshot {
        if payload?.licensed == true { return refresh(loadOnly: true) }
        if useKeychain, let data = KeychainStore.read(service: keychainService), let p = verifyEnvelope(data), p.licensed {
            payload = p
            try? data.write(to: fileURL, options: [.atomic])
            return refresh(loadOnly: true)
        }
        throw LicenseError.noPurchaseFound
    }

    /// Used by vendoring/tests to build activation codes; never called by the app UI.
    public static func makeActivationCode(payloadJSON: String, privateKeyBase64: String) -> String? {
        guard let privData = Data(base64Encoded: privateKeyBase64),
              let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: privData),
              let data = payloadJSON.data(using: .utf8),
              let sig = try? key.signature(for: data) else { return nil }
        return "OC1.\(base64URLEncode(data)).\(base64URLEncode(sig))"
    }

    static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func base64URLDecode(_ s: String) -> Data? {
        var str = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while str.count % 4 != 0 { str.append("=") }
        return Data(base64Encoded: str)
    }

    public static func hardwareDeviceID() -> String {
        var uuid = ""
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        if service != 0 {
            if let cf = IORegistryEntryCreateCFProperty(service, kIOPlatformUUIDKey as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String {
                uuid = cf
            }
            IOObjectRelease(service)
        }
        if uuid.isEmpty { uuid = Host.current().name ?? "unknown-mac" }
        let digest = SHA256.hash(data: Data(uuid.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined().uppercased()
    }
}

// MARK: - Keychain backup (best effort)

enum KeychainStore {
    static func write(_ data: Data, service: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "state"]
        let attrs: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            _ = SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func read(service: String) -> Data? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "state",
                                    kSecReturnData as String: true,
                                    kSecMatchLimit as String: kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
}

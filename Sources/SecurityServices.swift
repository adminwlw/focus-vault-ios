import CommonCrypto
import CryptoKit
import Foundation
import LocalAuthentication
import Security
import UIKit

enum AppSecurityError: LocalizedError {
    case keychain(OSStatus)
    case invalidCiphertext
    case keyDerivationFailed

    var errorDescription: String? {
        switch self {
        case .keychain(let status):
            return L("系统钥匙串操作失败（%@）。", String(describing: status))
        case .invalidCiphertext:
            return L("本地数据已损坏或无法读取。")
        case .keyDerivationFailed:
            return L("密钥生成失败。")
        }
    }
}

enum SecureStore {
    private static var service: String {
        Bundle.main.bundleIdentifier ?? "com.sim360.focusvault"
    }

    static func set(_ data: Data, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let updated = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw AppSecurityError.keychain(updated) }
        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(insert as CFDictionary, nil)
        guard status == errSecSuccess else { throw AppSecurityError.keychain(status) }
    }

    static func get(account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else {
            throw AppSecurityError.keychain(status)
        }
        return data
    }

    static func delete(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AppSecurityError.keychain(status)
        }
    }
}

enum CryptoBox {
    static func randomData(count: Int) throws -> Data {
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw AppSecurityError.keychain(status) }
        return data
    }

    #if DEBUG
    static func seal(_ data: Data, using keyData: Data) throws -> Data {
        let key = SymmetricKey(data: keyData)
        let sealed = try AES.GCM.seal(data, using: key)
        guard let combined = sealed.combined else { throw AppSecurityError.invalidCiphertext }
        return combined
    }

    #endif

    static func open(_ data: Data, using keyData: Data) throws -> Data {
        do {
            let sealed = try AES.GCM.SealedBox(combined: data)
            return try AES.GCM.open(sealed, using: SymmetricKey(data: keyData))
        } catch {
            throw AppSecurityError.invalidCiphertext
        }
    }

    static func constantTimeEqual(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
    }

    static func legacyPasscodeDigest(passcode: String, salt: Data) -> Data {
        var input = Data(passcode.utf8)
        input.append(salt)
        return Data(SHA256.hash(data: input))
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> Data {
        var derived = [UInt8](repeating: 0, count: 32)
        let status: Int32 = password.withCString { passwordPointer in
            salt.withUnsafeBytes { saltPointer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordPointer,
                    password.utf8.count,
                    saltPointer.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else { throw AppSecurityError.keyDerivationFailed }
        return Data(derived)
    }
}

@MainActor
final class VaultAuthStore: ObservableObject {
    private struct AuthRecord: Codable {
        let salt: Data
        let iterations: Int?
        let digest: Data
    }

    private let authAccount: String
    private let keyAccount: String
    private let defaults: UserDefaults
    private let vaultURL: URL
    private let installationKey = "vault-setup-completed-v1"
    private let biometricPreference = "vault-biometrics-enabled"
    private let protectedDataAvailable: @MainActor () -> Bool
    private let hintKey = "vault-passcode-hint"
    private var failedAttempts = 0
    private var nextAllowedAttempt = Date.distantPast
    private var biometricKey: Data?
    var usedBiometrics: Bool { biometricKey != nil }

    struct UnlockTiming {
        let requested: TimeInterval
        let returned: TimeInterval
        let verified: TimeInterval
        var ready: TimeInterval?
        var appeared: TimeInterval?
        var reactivated: TimeInterval?
    }
    private(set) var timing: UnlockTiming?
    private var waitingForActivation = false
    private var lastActivation: TimeInterval?

    func recordActivation() {
        let now = ProcessInfo.processInfo.systemUptime
        if biometricBusy { lastActivation = now }
        if waitingForActivation {
            waitingForActivation = false
            timing?.reactivated = now
        }
    }

    func recordReady() {
        timing?.ready = ProcessInfo.processInfo.systemUptime
    }

    func recordAppearance() {
        if timing?.appeared == nil { timing?.appeared = ProcessInfo.processInfo.systemUptime }
    }

    private var authenticationSession = UUID()

    @Published private(set) var isUnlocked = false
    @Published private(set) var lastError: String?
    @Published private(set) var biometricsEnabled: Bool
    @Published private(set) var biometricBusy = false
    @Published var biometricError: String?

    init(vaultURL: URL = VaultLocalState.location(),
         defaults: UserDefaults = .standard,
         accountPrefix: String = "",
         protectedDataAvailable: @escaping @MainActor () -> Bool = { UIApplication.shared.isProtectedDataAvailable }) {
        self.vaultURL = vaultURL
        self.defaults = defaults
        self.authAccount = accountPrefix + "vault-auth-v1"
        self.keyAccount = accountPrefix + "vault-key-v1"
        self.protectedDataAvailable = protectedDataAvailable
        self.biometricsEnabled = defaults.bool(forKey: "vault-biometrics-enabled")
    }

    func launchMode() throws -> VaultLaunchMode {
        guard protectedDataAvailable() else {
            throw ValidationError(L("请先解锁 iPhone，再重试。"))
        }
        let local = try VaultLocalState.inspect(vaultURL)
        // 0.4.0 and earlier always wrote a hint (including the empty string) at setup.
        // Entries for using the public timer are not proof of a configured vault.
        let configured = local == .indexed || defaults.object(forKey: installationKey) != nil
            || defaults.object(forKey: hintKey) != nil || defaults.bool(forKey: biometricPreference)
        let auth = try SecureStore.get(account: authAccount)
        let key = try SecureStore.get(account: keyAccount)
        if auth == nil && key == nil && !configured { return .firstUse }
        guard let auth, let key, key.count == 32,
              let record = try? JSONDecoder().decode(AuthRecord.self, from: auth),
              !record.salt.isEmpty, record.digest.count == 32,
              (record.iterations ?? 1) > 0 else {
            throw ValidationError(L("无法核对原有密码或密钥。请保留当前安装，确认签名及钥匙串权限后重试。"))
        }
        return configured ? .existing : .reinstalled
    }

    func setBiometricsEnabled(_ enabled: Bool) async throws {
        guard isUnlocked, !biometricBusy else { throw ValidationError(L("请先解锁私人空间。")) }
        let session = authenticationSession
        if enabled {
            let key = try vaultKey()
            try await BiometricVaultKey.enable(key)
            guard session == authenticationSession, isUnlocked else {
                try? BiometricVaultKey.disable()
                throw ValidationError(L("私人空间已锁定，请重新解锁后开启。"))
            }
        } else {
            try BiometricVaultKey.disable()
        }
        biometricsEnabled = enabled
        defaults.set(enabled, forKey: biometricPreference)
    }

    func verifyBiometrics() async -> Bool {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-ui-simulate-biometric") {
            biometricsEnabled = true
            return await authenticate { account in
                guard let key = try SecureStore.get(account: account) else {
                    throw AppSecurityError.invalidCiphertext
                }
                return .init(key: key, returned: ProcessInfo.processInfo.systemUptime)
            }
        }
        #endif
        return await authenticate(using: BiometricVaultKey.verified(account:))
    }

    private func authenticate(using verifier: (String) async throws -> BiometricVaultKey.Verified) async -> Bool {
        guard biometricsEnabled, !biometricBusy, !isUnlocked else { return false }
        let session = authenticationSession
        let requested = ProcessInfo.processInfo.systemUptime
        waitingForActivation = false
        lastActivation = nil
        biometricError = nil
        biometricBusy = true
        defer { biometricBusy = false }
        do {
            let result = try await verifier(keyAccount)
            guard !Task.isCancelled, session == authenticationSession, biometricsEnabled,
                  !isUnlocked, UIApplication.shared.applicationState != .background else {
                return false
            }
            guard protectedDataAvailable() else {
                biometricError = L("快捷认证暂时不可用，请解锁设备后使用原口令重试。")
                return false
            }
            waitingForActivation = UIApplication.shared.applicationState == .inactive
            timing = UnlockTiming(requested: requested, returned: result.returned,
                                  verified: ProcessInfo.processInfo.systemUptime, reactivated: lastActivation)
            biometricKey = result.key
            isUnlocked = true
            return true
        } catch {
            guard session == authenticationSession, !Task.isCancelled else { return false }
            let cancelled: Bool
            if let security = error as? AppSecurityError, case .keychain(let status) = security {
                cancelled = status == errSecUserCanceled
            } else if let la = error as? LAError {
                cancelled = [.userCancel, .systemCancel, .appCancel].contains(la.code)
            } else {
                cancelled = error is CancellationError
            }
            if !cancelled {
                biometricError = L("快捷认证暂时不可用，请使用原口令进入，并在快捷认证设置中检查。")
            }
            return false
        }
    }

    #if DEBUG && targetEnvironment(simulator)
    func testBiometricResult(_ verifier: (String) async throws -> BiometricVaultKey.Verified) async -> Bool {
        await authenticate(using: verifier)
    }
    #endif

    var hint: String {
        defaults.string(forKey: hintKey) ?? ""
    }

    static func isValidPasscode(_ value: String) -> Bool {
        value.utf8.count >= 4 && value.utf8.allSatisfy { (48...57).contains($0) }
    }

    func create(passcode: String, confirmation: String, hint: String, mode: VaultLaunchMode = .firstUse) throws {
        guard mode != .existing else { throw ValidationError(L("私人空间已存在，请使用原口令解锁。")) }
        guard passcode == confirmation else {
            throw ValidationError(L("两次输入的口令不一致。"))
        }
        guard Self.isValidPasscode(passcode) else {
            throw ValidationError(L("口令至少需要 4 位数字。"))
        }
        guard !hint.isEmpty ? !hint.localizedCaseInsensitiveContains(passcode) : true else {
            throw ValidationError(L("提示词不能包含完整口令。"))
        }

        let salt = try CryptoBox.randomData(count: 16)
        let iterations = 210_000
        let record = AuthRecord(
            salt: salt,
            iterations: iterations,
            digest: try CryptoBox.deriveKey(password: passcode, salt: salt, iterations: iterations)
        )
        let encoded = try JSONEncoder().encode(record)
        let freshKey = try CryptoBox.randomData(count: 32)
        // Recheck local evidence and Keychain availability when the user submits.
        guard try launchMode() == mode else {
            throw ValidationError(L("本机数据状态已变化。请重新打开 App，原密码和密钥已保留。"))
        }
        let priorKey = try SecureStore.get(account: keyAccount)
        try SecureStore.set(freshKey, account: keyAccount)
        do {
            try SecureStore.set(encoded, account: authAccount)
        } catch {
            if let priorKey { try SecureStore.set(priorKey, account: keyAccount) }
            else { try SecureStore.delete(account: keyAccount) }
            throw error
        }
        // A previous biometric key cannot unlock the fresh vault, even if cleanup fails.
        lock()
        if mode == .reinstalled && authAccount == "vault-auth-v1" { try? BiometricVaultKey.disable() }
        biometricsEnabled = false
        defaults.removeObject(forKey: biometricPreference)
        defaults.set(hint, forKey: hintKey)
        defaults.set(true, forKey: installationKey)
        nextAllowedAttempt = .distantPast
        isUnlocked = true
        failedAttempts = 0
    }

    enum EntryCheck: Equatable { case unlocked, mismatch, unavailable }

    func verify(_ passcode: String, quietly: Bool = false) -> Bool {
        checkEntry(passcode, quietly: quietly) == .unlocked
    }

    func checkEntry(_ passcode: String, quietly: Bool = true) -> EntryCheck {
        checkEntry(passcode, quietly: quietly, allowUnlock: true)
    }

    func canDisplayDuration(_ input: String) -> Bool {
        !Self.isValidPasscode(input) || checkEntry(input, quietly: true, allowUnlock: false) == .mismatch
    }

    private func checkEntry(_ passcode: String, quietly: Bool, allowUnlock: Bool) -> EntryCheck {
        guard Date() >= nextAllowedAttempt else { return .unavailable }
        do {
            guard
                let data = try SecureStore.get(account: authAccount),
                let record = try? JSONDecoder().decode(AuthRecord.self, from: data)
            else { return .unavailable }

            let candidate: Data
            if let iterations = record.iterations {
                candidate = try CryptoBox.deriveKey(password: passcode, salt: record.salt, iterations: iterations)
            } else {
                candidate = CryptoBox.legacyPasscodeDigest(passcode: passcode, salt: record.salt)
            }
            let matches = CryptoBox.constantTimeEqual(candidate, record.digest)
            if matches {
                guard allowUnlock else { return .unavailable }
                if record.iterations == nil { try upgradeLegacyPasscode(passcode) }
                isUnlocked = true
                failedAttempts = 0
                nextAllowedAttempt = .distantPast
                lastError = nil
                return .unlocked
            }

            failedAttempts += 1
            if failedAttempts >= 5 {
                let delay = min(pow(2.0, Double(min(failedAttempts - 5, 5))), 30)
                nextAllowedAttempt = Date().addingTimeInterval(delay)
            }
            if !quietly { lastError = L("口令不正确。") }
            return .mismatch
        } catch {
            if !quietly { lastError = error.localizedDescription }
            return .unavailable
        }
    }

    func changePasscode(current: String, new: String, confirmation: String, hint: String) throws {
        guard verify(current) else { throw ValidationError(L("当前口令不正确。")) }
        guard new == confirmation, Self.isValidPasscode(new) else {
            throw ValidationError(L("新口令至少需要 4 位数字，并且两次输入必须一致。"))
        }
        guard hint.isEmpty || !hint.localizedCaseInsensitiveContains(new) else {
            throw ValidationError(L("提示词不能包含完整口令。"))
        }
        let salt = try CryptoBox.randomData(count: 16)
        let iterations = 210_000
        let record = AuthRecord(
            salt: salt,
            iterations: iterations,
            digest: try CryptoBox.deriveKey(password: new, salt: salt, iterations: iterations)
        )
        try SecureStore.set(try JSONEncoder().encode(record), account: authAccount)
        defaults.set(hint, forKey: hintKey)
    }

    func lock() {
        authenticationSession = UUID()
        biometricKey = nil
        timing = nil
        waitingForActivation = false
        lastActivation = nil
        isUnlocked = false
        lastError = nil
        biometricError = nil
    }

    private func upgradeLegacyPasscode(_ passcode: String) throws {
        let salt = try CryptoBox.randomData(count: 16)
        let iterations = 210_000
        let record = AuthRecord(
            salt: salt,
            iterations: iterations,
            digest: try CryptoBox.deriveKey(password: passcode, salt: salt, iterations: iterations)
        )
        try SecureStore.set(try JSONEncoder().encode(record), account: authAccount)
    }

    func vaultKey() throws -> Data {
        if isUnlocked, let biometricKey { return biometricKey }
        guard isUnlocked, let key = try SecureStore.get(account: keyAccount) else {
            throw ValidationError(L("私人空间尚未解锁。"))
        }
        return key
    }
}

struct ValidationError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}


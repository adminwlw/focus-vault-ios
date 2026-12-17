import XCTest
import UIKit
@testable import FocusVault

@MainActor
final class VaultInstallationTests: XCTestCase {
    private let manager = FileManager.default

    private func withInstallation(_ run: (URL, UserDefaults, String, VaultAuthStore) throws -> Void) throws {
        let suite = "install-test-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = manager.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        let auth = VaultAuthStore(vaultURL: directory, defaults: defaults, accountPrefix: suite)
        defer {
            try? SecureStore.delete(account: suite + "vault-auth-v1")
            try? SecureStore.delete(account: suite + "vault-key-v1")
            defaults.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: directory)
        }
        try run(directory, defaults, suite, auth)
    }

    private func setUpEmptyVault(_ auth: VaultAuthStore) throws {
        XCTAssertEqual(try auth.launchMode(), .firstUse)
        try auth.create(passcode: "00123456", confirmation: "00123456", hint: "")
        auth.lock()
        XCTAssertEqual(try auth.launchMode(), .existing)
    }

    func testReinstallWithOnlyKeychainLeftPromptsAndRotatesOnlyOnConfirmation() throws {
        try withInstallation { root, defaults, suite, auth in
            try setUpEmptyVault(auth)
            let previousKey = try XCTUnwrap(SecureStore.get(account: suite + "vault-key-v1"))
            let previousAuth = try XCTUnwrap(SecureStore.get(account: suite + "vault-auth-v1"))
            defaults.removePersistentDomain(forName: suite)
            // An earlier reinstall may have used the timer before applying this patch.
            defaults.set(false, forKey: "vault-entry-practice-needed")
            defaults.set(25, forKey: "timer-minutes")
            let installed = VaultAuthStore(vaultURL: root, defaults: defaults, accountPrefix: suite)
            XCTAssertEqual(try installed.launchMode(), .reinstalled)
            XCTAssertThrowsError(try installed.create(passcode: "123", confirmation: "123", hint: "", mode: .reinstalled))
            XCTAssertEqual(try SecureStore.get(account: suite + "vault-key-v1"), previousKey)
            XCTAssertEqual(try SecureStore.get(account: suite + "vault-auth-v1"), previousAuth)
            try installed.create(passcode: "00998877", confirmation: "00998877", hint: "新", mode: .reinstalled)
            installed.lock()
            XCTAssertFalse(installed.verify("00123456"))
            XCTAssertTrue(installed.verify("00998877"))
            XCTAssertNotEqual(try installed.vaultKey(), previousKey)
            XCTAssertEqual(installed.hint, "新")
            XCTAssertFalse(installed.biometricsEnabled)
            XCTAssertEqual(defaults.integer(forKey: "timer-minutes"), 25)
            XCTAssertEqual(try VaultAuthStore(vaultURL: root, defaults: defaults, accountPrefix: suite).launchMode(), .existing)
        }
    }

    func testLegacyUpgradeWithoutAnyImportsKeepsOriginalPasscode() throws {
        try withInstallation { _, defaults, _, auth in
            try setUpEmptyVault(auth)
            defaults.removeObject(forKey: "vault-setup-completed-v1")
            XCTAssertEqual(defaults.string(forKey: "vault-passcode-hint"), "")
            XCTAssertEqual(try auth.launchMode(), .existing)
            XCTAssertThrowsError(try auth.create(passcode: "333333", confirmation: "333333", hint: "", mode: .reinstalled))
            XCTAssertTrue(auth.verify("00123456"))
        }
    }

    func testEncryptedIndexProtectsMediaEvenWhenPreferencesAreGone() throws {
        try withInstallation { root, defaults, suite, auth in
            try setUpEmptyVault(auth)
            XCTAssertTrue(auth.verify("00123456"))
            let key = try auth.vaultKey()
            let vault = VaultStore(directory: root)
            try vault.unlock(using: key)
            let bytes = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { ctx in
                UIColor.green.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            }
            try vault.importData(bytes, kind: .photo, originalName: "photo.png")
            vault.lock()
            auth.lock()
            defaults.removePersistentDomain(forName: suite)
            XCTAssertEqual(try auth.launchMode(), .existing)
            XCTAssertThrowsError(try auth.create(passcode: "333333", confirmation: "333333", hint: "", mode: .reinstalled))
            XCTAssertTrue(auth.verify("00123456"))
            XCTAssertEqual(try auth.vaultKey(), key)
            try vault.unlock(using: auth.vaultKey())
            XCTAssertEqual(try vault.data(for: XCTUnwrap(vault.activeItems.first)), bytes)
            vault.lock()
            try SecureStore.delete(account: suite + "vault-auth-v1")
            try SecureStore.delete(account: suite + "vault-key-v1")
            XCTAssertThrowsError(try auth.launchMode())
            XCTAssertThrowsError(try auth.create(passcode: "333333", confirmation: "333333", hint: ""))
        }
    }

    func testMissingIndexWithMediaNeverResetsOrCleansOrphans() throws {
        try withInstallation { root, defaults, suite, auth in
            try setUpEmptyVault(auth)
            defaults.removePersistentDomain(forName: suite)
            let key = try XCTUnwrap(SecureStore.get(account: suite + "vault-key-v1"))
            let media = root.appendingPathComponent("Media")
            try manager.createDirectory(at: media, withIntermediateDirectories: true)
            XCTAssertEqual(try auth.launchMode(), .reinstalled)
            let file = media.appendingPathComponent("media.vault")
            let encrypted = try CryptoBox.seal(Data([1, 2, 3]), using: key)
            try encrypted.write(to: file)
            XCTAssertThrowsError(try auth.launchMode())
            XCTAssertThrowsError(try auth.create(passcode: "111111", confirmation: "111111", hint: "", mode: .reinstalled))
            let vault = VaultStore(directory: root)
            XCTAssertThrowsError(try vault.unlock(using: key))
            XCTAssertEqual(try Data(contentsOf: file), encrypted)
            XCTAssertEqual(try SecureStore.get(account: suite + "vault-key-v1"), key)
        }
    }

    func testAmbiguousLayoutAndEmptyIndexDoNotAllowSetup() throws {
        try withInstallation { root, _, _, auth in
            try manager.createDirectory(at: root, withIntermediateDirectories: true)
            let unknown = root.appendingPathComponent("unknown")
            try Data([1]).write(to: unknown)
            XCTAssertThrowsError(try auth.launchMode())
            try manager.removeItem(at: unknown)
            try Data().write(to: root.appendingPathComponent("index.vault"))
            XCTAssertThrowsError(try auth.launchMode())
        }
    }

    func testProtectedDataAndPartialKeychainFailClosed() throws {
        try withInstallation { root, defaults, suite, auth in
            let locked = VaultAuthStore(vaultURL: root, defaults: defaults, accountPrefix: suite,
                                        protectedDataAvailable: { false })
            XCTAssertThrowsError(try locked.launchMode())
            XCTAssertThrowsError(try locked.create(passcode: "123456", confirmation: "123456", hint: ""))
            try setUpEmptyVault(auth)
            defaults.removePersistentDomain(forName: suite)
            try SecureStore.delete(account: suite + "vault-key-v1")
            XCTAssertThrowsError(try auth.launchMode())
            XCTAssertThrowsError(try auth.create(passcode: "123456", confirmation: "123456", hint: "", mode: .reinstalled))
            XCTAssertNil(try SecureStore.get(account: suite + "vault-key-v1"))
        }
    }
}

import XCTest
@testable import FocusVault

final class FocusVaultTests: XCTestCase {
    @MainActor
    func testVaultAuthCreateLockAndVerify() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            try? SecureStore.delete(account: suite + "vault-auth-v1")
            try? SecureStore.delete(account: suite + "vault-key-v1")
            defaults.removePersistentDomain(forName: suite)
        }
        let store = VaultAuthStore(vaultURL: directory, defaults: defaults, accountPrefix: suite)
        try store.create(passcode: "12345678", confirmation: "12345678", hint: "旧提示")
        XCTAssertEqual(store.hint, "旧提示")
        store.lock()

        XCTAssertFalse(store.verify("00000000", quietly: true))
        XCTAssertTrue(store.verify("12345678", quietly: true))

        XCTAssertThrowsError(
            try store.changePasscode(
                current: "12345678",
                new: "letters123",
                confirmation: "letters123",
                hint: ""
            )
        )

        XCTAssertThrowsError(
            try store.changePasscode(
                current: "12345678",
                new: "87654321",
                confirmation: "87654321",
                hint: "87654321 的提示"
            )
        )
        try store.changePasscode(
            current: "12345678",
            new: "87654321",
            confirmation: "87654321",
            hint: "新的提示"
        )
        store.lock()
        XCTAssertFalse(store.verify("12345678", quietly: true))
        XCTAssertTrue(store.verify("87654321", quietly: true))
        XCTAssertEqual(store.hint, "新的提示")
    }

    func testAESRoundTrip() throws {
        let key = try CryptoBox.randomData(count: 32)
        let original = Data("private photo bytes".utf8)
        let encrypted = try CryptoBox.seal(original, using: key)

        XCTAssertNotEqual(encrypted, original)
        XCTAssertEqual(try CryptoBox.open(encrypted, using: key), original)
    }

    func testAESRejectsWrongKey() throws {
        let encrypted = try CryptoBox.seal(
            Data("secret".utf8),
            using: CryptoBox.randomData(count: 32)
        )
        let wrongKey = try CryptoBox.randomData(count: 32)

        XCTAssertThrowsError(try CryptoBox.open(encrypted, using: wrongKey))
    }

    func testPasscodeKeyDerivationIsDeterministic() throws {
        let salt = Data(repeating: 3, count: 16)
        let first = try CryptoBox.deriveKey(password: "passcode", salt: salt, iterations: 1_000)
        let second = try CryptoBox.deriveKey(password: "passcode", salt: salt, iterations: 1_000)
        let different = try CryptoBox.deriveKey(password: "different", salt: salt, iterations: 1_000)

        XCTAssertEqual(first.count, 32)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, different)
    }

    func testTimerStateRoundTrip() throws {
        let original = FocusTimerState(
            taskName: "写方案",
            plannedSeconds: 1_500,
            remainingWhenPaused: 900,
            endDate: Date(timeIntervalSince1970: 1_800_000_000),
            startedAt: Date(timeIntervalSince1970: 1_799_999_100),
            phase: .paused,
            sessionID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")
        )
        let restored = try JSONDecoder().decode(
            FocusTimerState.self,
            from: JSONEncoder().encode(original)
        )
        XCTAssertEqual(restored, original)
    }

    func testDurationAcceptsOnlyOneToFourDigitsWithinOneDay() {
        for text in ["1", "25", "0090", "1234", "1440"] {
            XCTAssertEqual(FocusTimerState.minutes(from: text), Int(text))
        }
        for text in ["", "0", "1441", "25000", "000025", "00998877", "+30", "1.5", " 30"] {
            XCTAssertNil(FocusTimerState.minutes(from: text))
        }
    }

    func testRestoredDurationOnlyBelongsToAnActiveTimer() throws {
        for phase in [FocusPhase.idle, .finished, .paused, .running] {
            var timer = FocusTimerState()
            timer.phase = phase
            timer.plannedSeconds = 1234 * 60
            timer.remainingWhenPaused = 15 * 60
            let data = try JSONEncoder().encode(timer)
            let restored = try JSONDecoder().decode(FocusTimerState.self, from: data)
            XCTAssertEqual(restored.displayMinutes, phase == .running || phase == .paused ? 1234 : 25)
        }
    }

    @MainActor
    func testTimerSnoozeReplacesFinishedSessionAndStopClearsIt() throws {
        let defaults = UserDefaults.standard
        let key = "focus-timer-state-v1"
        let previous = defaults.data(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(previous, forKey: key) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let timer = FocusTimerStore(nowProvider: { now }, deliverAlerts: false)
        timer.configure(taskName: "测试", seconds: 60)
        timer.start()
        let oldID = try XCTUnwrap(timer.state.sessionID)
        now.addTimeInterval(60)
        timer.refresh()
        XCTAssertEqual(timer.state.phase, .finished)
        timer.snoozeAlert()
        XCTAssertEqual(timer.remainingSeconds, 300)
        XCTAssertEqual(timer.state.phase, .running)
        XCTAssertNotEqual(oldID, timer.state.sessionID)
        timer.stopAlert()
        XCTAssertEqual(timer.state.phase, .idle)
        XCTAssertNil(timer.state.endDate)
        XCTAssertNil(timer.state.sessionID)
    }

    @MainActor
    func testTimerConfiguredDurationAndPauseResumeUseFreshClock() {
        let defaults = UserDefaults.standard
        let keys = ["focus-timer-state-v1", "focus-sessions-v1", "focus-reminders-v1"]
        keys.forEach { defaults.removeObject(forKey: $0) }
        defer { keys.forEach { defaults.removeObject(forKey: $0) } }

        var current = Date(timeIntervalSince1970: 1_800_000_000)
        let store = FocusTimerStore(nowProvider: { current }, deliverAlerts: false)
        store.configure(taskName: "回归测试", seconds: 120)
        store.start()
        XCTAssertEqual(store.remainingSeconds, 120)

        current.addTimeInterval(30)
        store.refresh()
        store.pause()
        XCTAssertEqual(store.remainingSeconds, 90)

        current.addTimeInterval(300)
        store.resume()
        XCTAssertEqual(store.remainingSeconds, 90)

        current.addTimeInterval(15)
        store.refresh()
        XCTAssertEqual(store.remainingSeconds, 75)
        store.endEarly()
    }
}


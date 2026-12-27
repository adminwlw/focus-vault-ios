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

    @MainActor
    func testFourDigitCodesPreserveZerosAndKeepExistingMediaKey() throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            try? SecureStore.delete(account: suite + "vault-auth-v1")
            try? SecureStore.delete(account: suite + "vault-key-v1")
            defaults.removePersistentDomain(forName: suite)
        }
        let auth = VaultAuthStore(vaultURL: directory, defaults: defaults, accountPrefix: suite)
        XCTAssertFalse(VaultAuthStore.isValidPasscode("123"))
        XCTAssertFalse(VaultAuthStore.isValidPasscode("1a34"))
        try auth.create(passcode: "0042", confirmation: "0042", hint: "")
        let key = try auth.vaultKey()
        auth.lock()
        XCTAssertFalse(auth.isUnlocked)
        XCTAssertFalse(auth.verify("42", quietly: true))
        XCTAssertTrue(auth.verify("0042", quietly: true))
        try auth.changePasscode(current: "0042", new: "1080", confirmation: "1080", hint: "")
        auth.lock()
        XCTAssertFalse(auth.isUnlocked)
        XCTAssertEqual(auth.checkEntry("1080"), .unlocked)
        XCTAssertEqual(try auth.vaultKey(), key)
        auth.lock()
        for _ in 0..<5 { XCTAssertEqual(auth.checkEntry("9876"), .mismatch) }
        XCTAssertEqual(auth.checkEntry("1080"), .unavailable)
    }

    private func dialPoint(_ minutes: CGFloat) -> CGPoint {
        let angle = minutes * 2 * .pi / 1440
        return CGPoint(x: 100 + 95 * sin(angle), y: 100 - 95 * cos(angle))
    }

    func testDialTurnsAcrossDaysAndReversesWithoutLifting() {
        var dial = MinuteDial.Rotation(minutes: 1500, start: dialPoint(0), diameter: 200)
        for step in 1...4320 {
            dial.move(to: dialPoint(CGFloat(step)), diameter: 200)
            XCTAssertEqual(dial.minutes, 1500 + step)
        }
        for step in 1...5760 {
            dial.move(to: dialPoint(CGFloat(-step)), diameter: 200)
            XCTAssertEqual(dial.minutes, 5820 - step)
        }
    }

    func testDialRetainsDaysOnRegripAndSmallDrags() {
        var dial = MinuteDial.Rotation(minutes: 1500, start: dialPoint(1435), diameter: 200)
        for sample in 1...100 {
            dial.move(to: dialPoint(1435 + CGFloat(sample) / 10), diameter: 200)
        }
        XCTAssertEqual(dial.minutes, 1510)
        dial = MinuteDial.Rotation(minutes: dial.minutes, start: dialPoint(725), diameter: 200)
        dial.move(to: dialPoint(715), diameter: 200)
        XCTAssertEqual(dial.minutes, 1500)
        dial.move(to: CGPoint(x: 100, y: 100), diameter: 200)
        dial.move(to: dialPoint(0), diameter: 200)
        XCTAssertEqual(dial.minutes, 1500)
    }

    func testDialReversesImmediatelyAtLimits() {
        var dial = MinuteDial.Rotation(minutes: 999990, start: dialPoint(0), diameter: 200)
        dial.move(to: dialPoint(300), diameter: 200)
        XCTAssertEqual(dial.minutes, 999999)
        dial.move(to: dialPoint(299), diameter: 200)
        XCTAssertEqual(dial.minutes, 999998)
        dial = MinuteDial.Rotation(minutes: 10, start: dialPoint(0), diameter: 200)
        dial.move(to: dialPoint(-300), diameter: 200)
        XCTAssertEqual(dial.minutes, 1)
        dial.move(to: dialPoint(-299), diameter: 200)
        XCTAssertEqual(dial.minutes, 2)
    }

    func testDialFeedbackUsesVisibleTicksAndLimitsFastSwipes() {
        var ticks = MinuteDial.TickFeedback()
        XCTAssertFalse(ticks.consume(from: 8, to: 10, at: 0))
        XCTAssertTrue(ticks.consume(from: 10, to: 12, at: 0.01))
        XCTAssertFalse(ticks.consume(from: 12, to: 36, at: 0.03))
        XCTAssertTrue(ticks.consume(from: 36, to: 90, at: 0.10))
        XCTAssertTrue(ticks.consume(from: 90, to: 84, at: 0.20))
        XCTAssertFalse(ticks.consume(from: 84, to: 83, at: 0.30))
        XCTAssertTrue(ticks.consume(from: 2, to: 1, at: 0.40))
        XCTAssertFalse(ticks.consume(from: 1, to: 1, at: 0.50))
        XCTAssertTrue(ticks.consume(from: 1439, to: 1440, at: 0.60))
    }

    func testFullScreenPhotoCoversViewportAndClampsEdgeTaps() {
        for screen in [CGSize(width: 390, height: 844), CGSize(width: 844, height: 390)] {
            for image in [CGSize(width: 640, height: 480), CGSize(width: 400, height: 3200),
                          CGSize(width: 4200, height: 560), screen] {
                let fit = VaultPhotoLayout(image: image, viewport: screen, focus: nil)
                XCTAssertLessThanOrEqual(fit.size.width, screen.width + 0.001)
                XCTAssertLessThanOrEqual(fit.size.height, screen.height + 0.001)
                for point in [CGPoint.zero, CGPoint(x: 0.5, y: 0.5), CGPoint(x: 1, y: 1)] {
                    let layout = VaultPhotoLayout(image: image, viewport: screen, focus: point)
                    XCTAssertEqual(layout.size.width / layout.size.height, image.width / image.height, accuracy: 0.0001)
                    XCTAssertGreaterThanOrEqual(layout.offset.x, 0)
                    XCTAssertGreaterThanOrEqual(layout.offset.y, 0)
                    XCTAssertGreaterThanOrEqual(layout.size.width - layout.offset.x, screen.width - 0.001)
                    XCTAssertGreaterThanOrEqual(layout.size.height - layout.offset.y, screen.height - 0.001)
                }
            }
        }
    }

    func testPreviewDismissNeedsADeliberateDownwardSwipe() {
        XCTAssertTrue(VaultPhotoLayout.returnsToList(CGSize(width: 18, height: 110), height: 640))
        XCTAssertFalse(VaultPhotoLayout.returnsToList(CGSize(width: 2, height: 30), height: 640))
        XCTAssertFalse(VaultPhotoLayout.returnsToList(CGSize(width: 100, height: 105), height: 640))
        XCTAssertFalse(VaultPhotoLayout.returnsToList(CGSize(width: 12, height: -130), height: 640))
    }

    func testSelectionRangeAndExitAreMutuallyExclusive() {
        let drag = CGSize(width: 140, height: 10)
        XCTAssertTrue(VaultGridSelection.canExit(startX: 16, translation: drag, selecting: false))
        XCTAssertFalse(VaultGridSelection.canExit(startX: 150, translation: drag, selecting: false))
        XCTAssertFalse(VaultGridSelection.canExit(startX: 8, translation: drag, selecting: true))
        XCTAssertFalse(VaultGridSelection.canExit(startX: 8, translation: CGSize(width: 130, height: 120), selecting: false))
        let order = (0..<5).map { _ in UUID() }
        let swipe = VaultGridSelection(order: order, original: [order[4]], anchor: 1)
        XCTAssertEqual(swipe.applying(through: 3), Set(order[1...4]))
        XCTAssertEqual(swipe.applying(through: 2), [order[1], order[2], order[4]])
        let undo = VaultGridSelection(order: order, original: Set(order), anchor: 3)
        XCTAssertEqual(undo.applying(through: 1), [order[0], order[4]])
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

    func testDurationAcceptsUpToSixDigitsAcrossDays() {
        for text in ["1", "25", "0090", "1234", "1440", "1441", "1500", "25000", "99999", "100000", "123456", "999999", "000025"] {
            XCTAssertEqual(FocusTimerState.minutes(from: text), Int(text))
        }
        for text in ["", "0", "1000000", "00998877", "+30", "1.5", " 30"] {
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

    func testLegacyReminderOptionsUseDefaultDuration() throws {
        for continuous in [true, false] {
            let data = Data(#"{"enabled":true,"sound":true,"vibration":false,"continuous":\#(continuous)}"#.utf8)
            let options = try JSONDecoder().decode(TimerAlertOptions.self, from: data)
            XCTAssertTrue(options.useSystemAlarm)
            XCTAssertFalse(options.vibration)
            XCTAssertNil((try JSONSerialization.jsonObject(with: JSONEncoder().encode(options)) as? [String: Any])?["continuous"])
        }
    }

    @MainActor
    func testTimerStopClearsFinishedSession() throws {
        let defaults = UserDefaults.standard
        let key = "focus-timer-state-v1"
        let previous = defaults.data(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(previous, forKey: key) }

        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let timer = FocusTimerStore(nowProvider: { now }, deliverAlerts: false)
        timer.configure(taskName: "测试", seconds: 60)
        timer.start()
        XCTAssertNotNil(timer.state.sessionID)
        now.addTimeInterval(60)
        timer.refresh()
        XCTAssertEqual(timer.state.phase, .finished)
        timer.stopAlert()
        XCTAssertEqual(timer.state.phase, .idle)
        XCTAssertNil(timer.state.endDate)
        XCTAssertNil(timer.state.sessionID)
    }

    @MainActor
    func testMultiDayCountdownAndPausedRestore() {
        let defaults = UserDefaults.standard
        let key = "focus-timer-state-v1"
        let saved = defaults.data(forKey: key)
        defaults.removeObject(forKey: key)
        defer { defaults.set(saved, forKey: key) }
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let timer = FocusTimerStore(nowProvider: { now }, deliverAlerts: false)
        timer.configure(taskName: "测试", seconds: 1500 * 60)
        timer.start()
        XCTAssertEqual(timer.remainingSeconds, 90_000)
        now.addTimeInterval(1)
        timer.refresh()
        XCTAssertEqual(timer.remainingSeconds, 89_999)
        now.addTimeInterval(86_400)
        timer.pause()
        let restored = FocusTimerStore(nowProvider: { now }, deliverAlerts: false)
        XCTAssertEqual(restored.state.displayMinutes, 1500)
        XCTAssertEqual(restored.remainingSeconds, 3599)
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


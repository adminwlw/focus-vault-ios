import XCTest

final class FocusVaultUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testReinstallWithRetainedKeychain() {
        let app = XCUIApplication()
        let setup = app.navigationBars["设置私人空间"]
        let timer = app.navigationBars["计时器"]
        func create(_ value: String) {
            let code = app.secureTextFields["setup-passcode"]
            let again = app.secureTextFields["setup-confirmation"]
            XCTAssertTrue(code.waitForExistence(timeout: 20))
            code.tap()
            code.typeText(value)
            again.tap()
            again.typeText(value)
            app.buttons["setup-create"].tap()
            XCTAssertTrue(timer.waitForExistence(timeout: 15))
        }

        app.launchArguments = ["-ui-reset-state"]
        launch(app)
        XCTAssertTrue(setup.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["reinstall-notice"].exists)
        create("00123456")
        app.terminate()

        // Same Keychain, cleared app container, as after a deletion and reinstall.
        app.launchArguments = ["-ui-reinstall-keep-keychain"]
        launch(app)
        XCTAssertTrue(setup.waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["reinstall-notice"].waitForExistence(timeout: 8))
        keepScreenshot("reinstall-new-passcode")
        create("00998877")
        app.terminate()

        // A regular launch of an empty, already configured vault must not prompt again.
        app.launchArguments = []
        launch(app)
        XCTAssertTrue(timer.waitForExistence(timeout: 20))
        XCTAssertFalse(setup.exists)
        let duration = app.textFields["timer-duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        XCTAssertTrue(duration.isHittable)
        keepScreenshot("reinstall-entry-practice")
        replaceText(in: duration, with: "00998877")
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.navigationBars["私人空间"].waitForExistence(timeout: 12))
        keepScreenshot("reinstall-unlocked")
    }

    func testDeepPhotosToSingleVideo() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-deep-scroll", "-ui-seed-video"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText("00837624")
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 12))
        skip.tap()
        replaceText(in: app.textFields["timer-duration"], with: "00837624")
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.navigationBars["私人空间"].waitForExistence(timeout: 20))
        let scroll = app.scrollViews.firstMatch
        let tabs = app.buttons["vault-albums"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        let expandedY = tabs.frame.minY
        app.buttons["照片"].tap()
        for attempt in 1...2 {
            for _ in 0..<4 { scroll.swipeUp() }
            XCTAssertLessThan(tabs.frame.minY, expandedY - 12)
            keepScreenshot("deep-photos-\(attempt)")
            app.buttons["视频"].tap()
            let links = app.buttons.matching(identifier: "vault-media-link")
            let video = links.matching(NSPredicate(format: "label CONTAINS %@", "UI测试视频")).firstMatch
            XCTAssertTrue(video.waitForExistence(timeout: 10))
            XCTAssertEqual(links.count, 1)
            XCTAssertTrue(video.isHittable)
            XCTAssertEqual(tabs.frame.minY, expandedY, accuracy: 3)
            XCTAssertGreaterThanOrEqual(video.frame.minY, tabs.frame.maxY)
            XCTAssertLessThan(video.frame.minY, tabs.frame.maxY + 100)
            XCTAssertLessThan(video.frame.maxY, app.frame.maxY - 50)
            keepScreenshot("single-video-\(attempt)")
            app.buttons["照片"].tap()
            XCTAssertEqual(tabs.frame.minY, expandedY, accuracy: 3)
        }
        scroll.swipeUp()
        app.buttons["收藏"].tap()
        XCTAssertTrue(app.staticTexts["没有符合条件的项目"].waitForExistence(timeout: 8))
        XCTAssertEqual(tabs.frame.minY, expandedY, accuracy: 3)
        tabs.tap()
        XCTAssertTrue(app.buttons["albums-create"].waitForExistence(timeout: 8))
        XCTAssertEqual(tabs.frame.minY, expandedY, accuracy: 3)
    }

    func testVaultHeaderAndCategorySwitches() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-seed-scroll"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText("00837624")
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 12))
        skip.tap()
        replaceText(in: app.textFields["timer-duration"], with: "00837624")
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.navigationBars["私人空间"].waitForExistence(timeout: 20))
        let scroll = app.scrollViews.firstMatch
        let tabs = app.buttons["vault-albums"]
        XCTAssertTrue(tabs.waitForExistence(timeout: 10))
        let expandedY = tabs.frame.minY
        XCTAssertFalse(app.textFields["vault-search"].exists)
        scroll.swipeUp()
        scroll.swipeUp()
        XCTAssertTrue(tabs.isHittable)
        XCTAssertLessThan(tabs.frame.minY, expandedY - 12)
        XCTAssertTrue(app.buttons["vault-settings"].isHittable)
        keepScreenshot("vault-header-collapsed")
        app.buttons["视频"].tap()
        XCTAssertTrue(app.staticTexts["没有符合条件的项目"].waitForExistence(timeout: 8))
        tabs.tap()
        XCTAssertTrue(app.buttons["albums-create"].waitForExistence(timeout: 8))
        app.buttons["照片"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "vault-media-link").firstMatch.waitForExistence(timeout: 8))
        app.buttons["全部"].tap()
        XCTAssertTrue(app.buttons["vault-settings"].isHittable)
    }

    func testSimulatedBiometricEntryAndRelock() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-simulate-biometric"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText("00837624")
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 12))
        skip.tap()
        let name = app.textFields["timer-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 15))
        let dial = name.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0))
            .withOffset(CGVector(dx: 0, dy: -30))
        dial.press(forDuration: 1.2)
        let settings = app.buttons["vault-settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertTrue(settings.isHittable)
        app.buttons["vault-lock"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 12))
        XCTAssertFalse(settings.exists)
        dial.press(forDuration: 1.2)
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        XCTAssertTrue(settings.isHittable)
    }

    func testVaultLocksWithManagementOpen() {
        let app = XCUIApplication()
        let code = "00837624"
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(code)
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 12))
        skip.tap()
        let duration = app.textFields["timer-duration"]
        for attempt in 0...1 {
            replaceText(in: duration, with: code)
            app.buttons["timer-confirm-input"].tap()
            let settings = app.buttons["vault-settings"]
            XCTAssertTrue(settings.waitForExistence(timeout: 15))
            XCTAssertTrue(settings.isHittable)
            XCTAssertTrue(app.buttons["vault-lock"].isHittable)
            XCTAssertFalse(duration.exists && duration.isHittable)
            if attempt == 0 {
                settings.tap()
                XCTAssertTrue(app.navigationBars["管理私人空间"].waitForExistence(timeout: 8))
                XCUIDevice.shared.press(.home)
                let away = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let state = app.state
                    print("VAULT_BACKGROUND_STATE=\(state.rawValue)")
                    return state == .runningBackground || state == .runningBackgroundSuspended
                }, object: app)
                XCTAssertEqual(XCTWaiter.wait(for: [away], timeout: 15), .completed)
                app.activate()
            } else {
                app.buttons["vault-lock"].tap()
            }
            XCTAssertTrue(duration.waitForExistence(timeout: 12))
            XCTAssertFalse(app.buttons["vault-settings"].exists)
            XCTAssertFalse(app.navigationBars["管理私人空间"].exists)
        }
    }

    func testMultiDayDialGestures() {
        let app = XCUIApplication()
        let passcode = "1080"
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(passcode)
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()

        let duration = app.textFields["timer-duration"]
        replaceText(in: duration, with: "1500")
        app.toolbars.buttons["完成"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 8))
        let ring = app.descendants(matching: .any)["timer-minute-dial"]
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        func drag(_ from: CGVector, _ to: CGVector, expected: Int) {
            let start = ring.coordinate(withNormalizedOffset: from)
            let end = ring.coordinate(withNormalizedOffset: to)
            start.press(forDuration: 0.1, thenDragTo: end)
            let value = Int(duration.value as? String ?? "") ?? 0
            print("DIAL_MINUTES=\(value) expected=\(expected)")
            XCTAssertEqual(Double(value), Double(expected), accuracy: 6)
        }
        let top = CGVector(dx: 0.5, dy: 0.06)
        let right = CGVector(dx: 0.94, dy: 0.5)
        let left = CGVector(dx: 0.06, dy: 0.5)
        drag(top, right, expected: 1860)
        keepScreenshot("dial-clockwise")
        drag(top, left, expected: 1500)
        drag(top, left, expected: 1140)
        keepScreenshot("dial-backward")
        drag(left, top, expected: 1500)
        keepScreenshot("dial-restored")
    }

    func testMatchingMinutes() {
        let app = XCUIApplication()
        let passcode = "654321"
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(passcode)
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()

        let duration = app.textFields["timer-duration"]
        let start = app.buttons["timer-start"]
        let done = app.toolbars.buttons["完成"]
        let keyboard = app.keyboards.firstMatch
        let confirm = app.buttons["timer-confirm-input"]
        replaceText(in: duration, with: passcode)
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(duration.value as? String, passcode)
        XCTAssertTrue(start.isHittable)
        keepScreenshot("matching-duration")
        app.buttons["计时结束提醒"].tap()
        let disable = app.alerts.buttons["关闭提醒"]
        if disable.waitForExistence(timeout: 5) { disable.tap() }
        else { app.alerts.buttons["取消"].tap() }
        start.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 10))
        XCTAssertEqual(duration.value as? String, passcode)
        app.buttons["结束"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        replaceText(in: duration, with: passcode)
        start.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 10))
        app.buttons["结束"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        replaceText(in: duration, with: passcode)
        confirm.tap()
        let photo = app.buttons.matching(identifier: "vault-media-link").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        keepScreenshot("confirmed-vault")
    }

    func testDurationKeyboardAndPreviewLock() {
        let app = XCUIApplication()
        let passcode = "654321"
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media"]
        launch(app)
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(passcode)
        }
        app.buttons["setup-create"].tap()
        let skip = app.buttons["暂不练习"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()

        let duration = app.textFields["timer-duration"]
        let start = app.buttons["timer-start"]
        app.buttons["计时结束提醒"].tap()
        let reminder = app.alerts.firstMatch
        XCTAssertTrue(reminder.waitForExistence(timeout: 10))
        XCTAssertEqual(reminder.frame.midX, app.frame.midX, accuracy: 5)
        XCTAssertEqual(reminder.frame.midY, app.frame.midY, accuracy: 55)
        keepScreenshot("reminder-center")
        reminder.buttons["取消"].tap()
        let done = app.toolbars.buttons["完成"]
        let confirm = app.buttons["timer-confirm-input"]
        let keyboard = app.keyboards.firstMatch
        for (input, expected) in [("60", "60"), ("0", "60"), ("1441", "1441"), ("123456", "123456"), (passcode, passcode), ("1440", "1440")] {
            replaceText(in: duration, with: input)
            done.tap()
            XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
            XCTAssertEqual(duration.value as? String, expected)
            if input == "123456" {
                XCTAssertTrue(app.staticTexts["timer-readout"].label.contains("2057:36:00"))
                keepScreenshot("six-digit-done")
            }
            if input == "1441" {
                XCTAssertTrue(app.staticTexts["timer-readout"].label.contains("24:01:00"))
                keepScreenshot("duration-1441")
            }
            XCTAssertTrue(start.isHittable)
            XCTAssertFalse(app.buttons["vault-lock"].exists)
        }
        replaceText(in: duration, with: "1500")
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(start.isHittable)
        XCTAssertTrue(duration.isHittable)
        XCTAssertLessThanOrEqual(duration.frame.maxY, start.frame.minY + 1)
        XCTAssertLessThanOrEqual(start.frame.maxY, keyboard.frame.minY + 1)
        XCTAssertLessThan(confirm.frame.midX, done.frame.midX)
        keepScreenshot("timer-keyboard-actions")
        confirm.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertTrue(start.isHittable)
        XCTAssertEqual(duration.value as? String, "1500")
        XCTAssertFalse(app.staticTexts["计时中"].exists)
        start.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 5))
        app.buttons["暂停"].tap()
        XCTAssertTrue(app.buttons["继续"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["-ui-seed-media"]
        launch(app)
        XCTAssertTrue(app.buttons["继续"].waitForExistence(timeout: 15))
        XCTAssertEqual(duration.value as? String, "1500")
        app.buttons["结束"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        app.terminate()
        launch(app)
        XCTAssertTrue(duration.waitForExistence(timeout: 15))
        XCTAssertEqual(duration.value as? String, "25")
        replaceText(in: duration, with: passcode)
        done.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5))
        XCTAssertEqual(duration.value as? String, passcode)
        XCTAssertTrue(start.isHittable)
        keepScreenshot("matching-duration")
        app.buttons["计时结束提醒"].tap()
        let disable = app.alerts.buttons["关闭提醒"]
        if disable.waitForExistence(timeout: 5) { disable.tap() }
        else { app.alerts.buttons["取消"].tap() }
        start.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 10))
        XCTAssertEqual(duration.value as? String, passcode)
        app.buttons["结束"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        replaceText(in: duration, with: passcode)
        start.tap()
        XCTAssertTrue(app.buttons["暂停"].waitForExistence(timeout: 10))
        app.buttons["结束"].tap()
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        replaceText(in: duration, with: passcode)
        confirm.tap()
        let photo = app.buttons.matching(identifier: "vault-media-link").firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        photo.tap()
        checkPhotoSwipe(in: app)
        backgroundAndReturn(app)
        XCTAssertTrue(duration.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["detail-lock"].exists)
        XCTAssertFalse(app.buttons["vault-lock"].exists)
        XCTAssertEqual(duration.value as? String, "25")
        keepScreenshot("timer-after-preview-background")

        replaceText(in: duration, with: passcode)
        confirm.tap()
        XCTAssertTrue(photo.waitForExistence(timeout: 12))
        photo.tap()
        XCTAssertTrue(app.images["preview-photo-content"].waitForExistence(timeout: 10))
        app.buttons["导出副本"].tap()
        XCTAssertTrue(app.buttons["保存到系统相册"].waitForExistence(timeout: 5))
        app.buttons["其他分享方式"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
        keepScreenshot("first-photo-export")
    }

    private func backgroundAndReturn(_ app: XCUIApplication) {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertTrue(app.textFields["timer-duration"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func checkPhotoSwipe(in app: XCUIApplication) {
        let photo = app.images["preview-photo-content"]
        XCTAssertTrue(photo.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["上一项"].exists)
        XCTAssertFalse(app.buttons["下一项"].exists)
        XCTAssertFalse(app.staticTexts["gallery-position"].exists)
        let first = app.navigationBars["UI测试照片1.png"]
        let second = app.navigationBars["UI测试照片2.png"]
        let target = second.exists ? first : second
        XCTAssertFalse(target.exists)
        photo.swipeLeft()
        XCTAssertTrue(target.waitForExistence(timeout: 6))
        XCTAssertTrue(photo.waitForExistence(timeout: 6))
        keepScreenshot("preview-swipe")
    }

    func testFirstRunTimerAndVaultFlowFitsScreen() throws {
        let app = XCUIApplication()
        let passcode = "12345678"
        app.launchArguments = ["-ui-seed-media", "-ui-reset-state"]
        launch(app)

        let setupTitle = app.navigationBars["设置私人空间"]
        XCTAssertTrue(setupTitle.waitForExistence(timeout: 5))
        let portraitWindow = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(portraitWindow.width, 375)
        XCTAssertGreaterThanOrEqual(portraitWindow.height, 667)
        assertContained(setupTitle, in: app)
        keepScreenshot("01-first-run-password")

        let password = app.secureTextFields["setup-passcode"]
        let confirmation = app.secureTextFields["setup-confirmation"]
        XCTAssertTrue(password.exists)
        XCTAssertTrue(confirmation.exists)
        password.tap()
        password.typeText(passcode)
        confirmation.tap()
        confirmation.typeText(passcode)
        app.buttons["setup-create"].tap()
        XCTAssertTrue(setupTitle.waitForNonExistence(timeout: 5))

        let timerTitle = app.navigationBars["计时器"]
        XCTAssertTrue(timerTitle.waitForExistence(timeout: 5))
        let duration = app.textFields["timer-duration"]
        XCTAssertTrue(duration.exists)
        if app.otherElements["entry-practice-hint"].exists || app.buttons["暂不练习"].exists {
            replaceText(in: duration, with: passcode)
            app.buttons["timer-confirm-input"].tap()
            XCTAssertTrue(app.navigationBars["私人空间"].waitForExistence(timeout: 8))
            keepScreenshot("02-entry-practice-complete")
            app.buttons["vault-lock"].tap()
            XCTAssertTrue(timerTitle.waitForExistence(timeout: 5))
        }
        assertContained(duration, in: app)
        duration.tap()
        XCTAssertTrue(app.keyboards.keys["1"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.keyboards.keys["Q"].exists)
        app.toolbars.buttons["完成"].tap()
        keepScreenshot("02-manual-timer-portrait")

        XCTAssertFalse(app.tabBars.buttons["记录"].exists)
        app.tabBars.buttons["秒表"].tap()
        let watch = app.buttons["stopwatch-start-pause"]
        XCTAssertTrue(watch.waitForExistence(timeout: 3))
        watch.tap()
        XCTAssertEqual(watch.label, "暂停")
        app.buttons["stopwatch-lap-reset"].tap()
        XCTAssertTrue(app.staticTexts["第 1 次"].exists)
        watch.tap()
        keepScreenshot("03-stopwatch-lap")
        app.buttons["stopwatch-lap-reset"].tap()
        XCTAssertFalse(app.staticTexts["第 1 次"].exists)
        app.tabBars.buttons["计时"].tap()

        replaceText(in: duration, with: "000038")
        app.buttons["timer-start"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(duration.value as? String, "25")
        XCTAssertFalse(app.staticTexts["计时中"].exists)
        replaceText(in: duration, with: "38")
        app.buttons["timer-start"].tap()
        XCTAssertTrue(app.staticTexts["计时中"].waitForExistence(timeout: 5))
        app.buttons["结束"].tap()

        let editableDuration = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "enabled == true"),
            object: duration
        )
        XCTAssertEqual(XCTWaiter.wait(for: [editableDuration], timeout: 3), .completed)

        replaceText(in: duration, with: passcode)
        app.buttons["timer-start"].tap()
        let vaultTitle = app.navigationBars["私人空间"]
        XCTAssertTrue(vaultTitle.waitForExistence(timeout: 5))
        assertContained(vaultTitle, in: app)
        keepScreenshot("04-private-vault-media")
        app.buttons.matching(identifier: "vault-select-day").firstMatch.tap()
        assertSelection(0, in: app)
        let cells = app.buttons.matching(identifier: "vault-select-cell")
        let left = cells.element(boundBy: 0).coordinate(withNormalizedOffset: CGVector(dx: 0.06, dy: 0.5))
        let right = cells.element(boundBy: 1).coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
        left.press(forDuration: 0.05, thenDragTo: right)
        assertSelection(2, in: app)
        right.press(forDuration: 0.05, thenDragTo: left)
        assertSelection(0, in: app)
        app.buttons["取消"].tap()
        app.buttons.matching(identifier: "vault-media-link").firstMatch.tap()
        checkPhotoSwipe(in: app)
        let preview = app.images["preview-photo-content"]
        preview.doubleTap()
        XCTAssertTrue(app.buttons["detail-lock"].waitForNonExistence(timeout: 4))
        let viewport = app.windows.firstMatch.frame
        XCTAssertGreaterThanOrEqual(preview.frame.width, viewport.width - 2)
        XCTAssertGreaterThanOrEqual(preview.frame.height, viewport.height - 2)
        keepScreenshot("preview-double-tap-fullscreen")
        app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).doubleTap()
        XCTAssertTrue(app.buttons["detail-lock"].waitForExistence(timeout: 4))
        preview.swipeDown()
        XCTAssertTrue(vaultTitle.waitForExistence(timeout: 5))

        app.buttons["vault-albums"].tap()
        XCTAssertTrue(app.scrollViews["vault-album-grid"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["vault-albums"].isSelected)
        app.buttons["albums-create"].tap()
        let albumName = app.alerts.textFields.firstMatch
        XCTAssertTrue(albumName.waitForExistence(timeout: 3))
        albumName.typeText("生活")
        app.alerts.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["album-生活"].waitForExistence(timeout: 3))
        keepScreenshot("06-empty-album-created")
        app.buttons["album-生活"].tap()
        XCTAssertTrue(app.navigationBars["生活"].waitForExistence(timeout: 3))
        keepScreenshot("07-album-import-entry")
        app.buttons["全部"].tap()
        XCTAssertTrue(app.buttons["vault-select"].waitForExistence(timeout: 5))
        app.buttons["vault-select"].tap()
        app.buttons.matching(identifier: "vault-select-cell").firstMatch.tap()
        app.buttons["移动"].tap()
        XCTAssertTrue(app.scrollViews["vault-move-grid"].waitForExistence(timeout: 4))
        app.navigationBars.buttons["取消"].tap()
        assertSelection(1, in: app)
        app.buttons["移动"].tap()
        app.buttons["album-生活"].tap()
        XCTAssertTrue(app.navigationBars["生活"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.buttons.matching(identifier: "vault-media-link").count, 1)
        XCTAssertFalse(app.buttons["导入到当前相册"].exists)
        let window = app.windows.firstMatch
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.65))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)))
        XCTAssertTrue(app.navigationBars["生活"].exists)
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.65))
            .press(forDuration: 0.05, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)))
        XCTAssertTrue(timerTitle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["生活"].exists)

        replaceText(in: duration, with: passcode)
        app.buttons["timer-start"].tap()
        XCTAssertTrue(vaultTitle.waitForExistence(timeout: 5))
        app.buttons["vault-albums"].tap()
        XCTAssertTrue(app.buttons["album-生活"].waitForExistence(timeout: 3))
        app.buttons["album-actions-生活"].tap()
        app.buttons["重命名"].tap()
        let rename = app.alerts.textFields.firstMatch
        replaceText(in: rename, with: "旅行")
        app.alerts.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["album-旅行"].waitForExistence(timeout: 3))
        app.buttons["album-旅行"].tap()
        app.buttons["vault-import"].tap()
        app.buttons["source-photos"].tap()
        let pickerCancel = app.buttons.matching(NSPredicate(format: "label IN %@", ["Cancel", "取消"])).firstMatch
        XCTAssertTrue(pickerCancel.waitForExistence(timeout: 5))
        let pickerPhoto = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        XCTAssertTrue(pickerPhoto.waitForExistence(timeout: 45))
        keepScreenshot("08-system-photo-picker")
        pickerPhoto.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let addPhoto = app.navigationBars.buttons.matching(NSPredicate(format: "label IN %@", ["Done", "完成", "Add", "添加"])).firstMatch
        XCTAssertTrue(addPhoto.waitForExistence(timeout: 5))
        addPhoto.tap()
        let remove = app.switches["delete-originals-toggle"]
        XCTAssertTrue(remove.waitForExistence(timeout: 12))
        XCTAssertEqual(remove.value as? String, "1")
        keepScreenshot("09-import-delete-default")
        remove.coordinate(withNormalizedOffset: CGVector(dx: 0.91, dy: 0.5)).tap()
        XCTAssertEqual(remove.value as? String, "0")
        app.buttons["import-save"].tap()
        XCTAssertTrue(app.staticTexts["已选择保留系统原件"].waitForExistence(timeout: 20))
        keepScreenshot("09-import-original-choice")
        let done = app.buttons["import-done"]
        XCTAssertTrue(done.isHittable)
        XCTAssertEqual(done.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 3)
        XCTAssertGreaterThan(done.frame.midY, app.windows.firstMatch.frame.height * 0.65)
        done.tap()
        XCTAssertTrue(app.navigationBars["旅行"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons.matching(identifier: "vault-media-link").firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["vault-settings"].exists)
        keepScreenshot("10-imported-into-album")
        openMenu(app.buttons["vault-more"])
        app.buttons["vault-originals"].tap()
        XCTAssertTrue(app.navigationBars["系统原件"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["已选择保留系统原件"].exists)
        keepScreenshot("13-original-state-retained")
        // Return from a nested sheet without exposing either the sheet or its parent.
        backgroundAndReturn(app)
        XCTAssertTrue(timerTitle.waitForExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["旅行"].exists)
        XCTAssertFalse(app.navigationBars["系统原件"].exists)
        keepScreenshot("11-background-locked")
        replaceText(in: duration, with: "1")
        app.buttons["timer-start"].tap()
        XCTAssertTrue(app.staticTexts["计时中"].waitForExistence(timeout: 3))
        replaceText(in: duration, with: passcode)
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(vaultTitle.waitForExistence(timeout: 5))
        app.buttons["vault-lock"].tap()
        XCTAssertTrue(app.staticTexts["计时中"].waitForExistence(timeout: 3))
        app.buttons["结束"].tap()

        // Finish orientation checks just before the large-text relaunch.
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(timerTitle.waitForExistence(timeout: 3))
        XCTAssertTrue(duration.exists)
        app.swipeUp()
        XCTAssertTrue(app.buttons["timer-start"].exists)
        keepScreenshot("03-manual-timer-landscape")
        XCUIDevice.shared.orientation = .portrait

        app.terminate()
        app.launchArguments.removeAll { $0 == "-ui-reset-state" }
        app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        launch(app)
        XCTAssertTrue(timerTitle.waitForExistence(timeout: 5))
        app.swipeUp()
        XCTAssertTrue(app.buttons["timer-start"].exists)
        keepScreenshot("12-large-text-timer")
    }

    func testGalleryMenuPlacement() {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-tall-thumbnail", "-ui-seed-video"]
        launch(app)
        let code = "05936127"
        for id in ["setup-passcode", "setup-confirmation"] {
            let field = app.secureTextFields[id]
            XCTAssertTrue(field.waitForExistence(timeout: 20))
            field.tap()
            field.typeText(code)
        }
        app.buttons["setup-create"].tap()
        XCTAssertTrue(app.buttons["暂不练习"].waitForExistence(timeout: 12))
        app.buttons["暂不练习"].tap()
        let nameField = app.textFields["timer-name"]
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        XCTAssertEqual(nameField.frame.midX, app.windows.firstMatch.frame.midX, accuracy: 1)
        keepScreenshot("timer-centered-title")
        replaceText(in: app.textFields["timer-duration"], with: code)
        app.buttons["timer-confirm-input"].tap()

        func inspect(_ title: String, screenshot: String) {
            let action = app.buttons[title].firstMatch
            XCTAssertTrue(action.waitForExistence(timeout: 8))
            XCTAssertTrue(action.isHittable)
            assertContained(action, in: app)
            keepScreenshot(screenshot)
            let cancel = app.sheets.buttons["取消"].firstMatch
            if cancel.exists && cancel.isHittable { cancel.tap() }
            else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.22)).tap() }
            XCTAssertTrue(action.waitForNonExistence(timeout: 5))
        }

        let select = app.buttons.matching(identifier: "vault-select-day").firstMatch
        XCTAssertTrue(select.waitForExistence(timeout: 20))
        XCTAssertTrue(select.isHittable)
        XCTAssertGreaterThanOrEqual(select.frame.height, 44)
        keepScreenshot("01-gallery-tall-thumbnail")
        select.tap()
        assertSelection(0, in: app)
        select.tap()
        assertSelection(3, in: app)
        keepScreenshot("02-selection-bar")
        app.buttons["导出"].tap()
        inspect("保存到系统相册", screenshot: "03-batch-export")
        app.buttons["删除"].tap()
        inspect("移动 3 个项目", screenshot: "04-batch-trash")
        app.buttons["移动"].tap()
        XCTAssertTrue(app.navigationBars["移动到相册"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "已选 ")).firstMatch.exists)
        keepScreenshot("05-move-inline")
        app.navigationBars.buttons["取消"].tap()
        assertSelection(3, in: app)
        app.navigationBars.buttons["取消"].tap()

        let photo = app.buttons.matching(identifier: "vault-media-link")
            .matching(NSPredicate(format: "label CONTAINS %@", "UI测试照片1")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 8))
        photo.tap()
        XCTAssertTrue(app.images["preview-photo-content"].waitForExistence(timeout: 10))
        app.buttons["导出副本"].tap()
        inspect("保存到系统相册", screenshot: "06-detail-export")
        app.buttons["删除"].tap()
        inspect("移到最近删除", screenshot: "07-detail-trash")
        app.images["preview-photo-content"].swipeDown()
        XCTAssertTrue(select.waitForExistence(timeout: 6))
        let video = app.buttons.matching(identifier: "vault-media-link")
            .matching(NSPredicate(format: "label CONTAINS %@", "UI测试视频")).firstMatch
        video.tap()
        let mute = app.buttons["video-mute"]
        XCTAssertTrue(mute.waitForExistence(timeout: 10))
        XCTAssertEqual(mute.label, "开启声音")
        mute.tap()
        let unmuted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "关闭声音"), object: mute)
        XCTAssertEqual(XCTWaiter.wait(for: [unmuted], timeout: 5), .completed)
        keepScreenshot("08-video-audio")
    }

    func testOrganizingVideoFiltersTrashAndBatchExport() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-seed-video"]
        launch(app)
        XCTAssertTrue(app.secureTextFields["setup-passcode"].waitForExistence(timeout: 5))
        app.secureTextFields["setup-passcode"].tap()
        app.secureTextFields["setup-passcode"].typeText("12345678")
        app.secureTextFields["setup-confirmation"].tap()
        app.secureTextFields["setup-confirmation"].typeText("12345678")
        app.buttons["setup-create"].tap()
        XCTAssertTrue(app.buttons["暂不练习"].waitForExistence(timeout: 5))
        app.buttons["暂不练习"].tap()
        let duration = app.textFields["timer-duration"]
        replaceText(in: duration, with: "12345678")
        app.buttons["timer-confirm-input"].tap()
        let video = app.buttons.matching(identifier: "vault-media-link")
            .matching(NSPredicate(format: "label CONTAINS %@", "UI测试视频")).firstMatch
        XCTAssertTrue(video.waitForExistence(timeout: 15))
        video.tap()
        let mute = app.buttons["video-mute"]
        XCTAssertTrue(mute.waitForExistence(timeout: 10))
        XCTAssertEqual(mute.label, "开启声音")
        XCTAssertFalse(app.buttons["上一项"].exists)
        XCTAssertFalse(app.buttons["下一项"].exists)
        XCTAssertFalse(app.staticTexts["gallery-position"].exists)
        keepScreenshot("14-video-paused-muted")
        app.buttons["detail-more"].tap()
        app.buttons["名称与备注"].tap()
        let name = app.textFields["media-display-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("海边片段")
        let note = app.textViews["media-note"]
        note.tap(); note.typeText("周末散步")
        app.navigationBars["名称与备注"].buttons["保存"].tap()
        XCTAssertTrue(app.navigationBars["海边片段"].waitForExistence(timeout: 5))
        keepScreenshot("15-renamed-video")
        app.buttons["detail-lock"].tap()
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        replaceText(in: duration, with: "12345678")
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.buttons["视频"].waitForExistence(timeout: 8))
        app.buttons["视频"].tap()
        XCTAssertEqual(app.buttons.matching(identifier: "vault-media-link").count, 1)
        app.buttons["全部"].tap()
        openMenu(app.buttons["vault-calendar"])
        app.buttons["选择日期…"].tap()
        XCTAssertTrue(app.navigationBars["按日期查找"].waitForExistence(timeout: 5))
        keepScreenshot("17-date-picker")
        app.buttons["查看当天"].tap()
        XCTAssertTrue(app.buttons["清除"].waitForExistence(timeout: 3))
        app.buttons["清除"].tap()
        let photo = app.buttons.matching(identifier: "vault-media-link")
            .matching(NSPredicate(format: "label CONTAINS %@", "UI测试照片2")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 3))
        photo.tap()
        app.buttons["detail-more"].tap()
        app.buttons["移到最近删除"].tap()
        app.buttons["移到最近删除"].tap()
        XCTAssertTrue(app.buttons["vault-more"].waitForExistence(timeout: 5))
        openMenu(app.buttons["vault-more"])
        app.buttons["最近删除"].tap()
        XCTAssertTrue(app.staticTexts["剩余 30 天"].waitForExistence(timeout: 5))
        keepScreenshot("18-trash-thumbnail-days")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "预览 ")).firstMatch.tap()
        XCTAssertTrue(app.buttons["detail-more"].waitForExistence(timeout: 5))
        app.buttons["detail-more"].tap()
        app.buttons["恢复项目"].tap()
        XCTAssertTrue(app.navigationBars["最近删除"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["最近删除为空"].exists)
        keepScreenshot("19-trash-restored")
        app.navigationBars["最近删除"].buttons["完成"].tap()
        let settingsButton = app.buttons["vault-settings"]
        XCTAssertTrue(settingsButton.waitForExistence(timeout: 5))
        XCTAssertGreaterThan(settingsButton.frame.minX, app.windows.firstMatch.frame.midX)
        settingsButton.tap()
        app.buttons["面容 ID / 触控 ID"].tap()
        XCTAssertTrue(app.switches["vault-biometric-toggle"].waitForExistence(timeout: 5))
        keepScreenshot("20-biometric-settings")
        app.buttons["modal-lock"].firstMatch.tap()
        XCTAssertTrue(duration.waitForExistence(timeout: 5))
        replaceText(in: duration, with: "12345678")
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.buttons["vault-select"].waitForExistence(timeout: 5))
        app.buttons["vault-select"].tap()
        assertSelection(0, in: app)
        app.buttons["全选"].tap()
        app.buttons["导出"].tap()
        XCTAssertTrue(app.buttons["保存到系统相册"].waitForExistence(timeout: 5))
        app.buttons["其他分享方式"].tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 10))
        keepScreenshot("21-batch-export-share")
    }

    private func assertSelection(_ expected: Int, in app: XCUIApplication) {
        let cells = app.buttons.matching(identifier: "vault-select-cell")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(cells.allElementsBoundByIndex.filter(\.isSelected).count, expected)
        XCTAssertFalse(app.buttons["锁定退出"].exists)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "已选 ")).firstMatch.exists)
        for title in ["收藏", "移动", "导出", "删除"] {
            XCTAssertEqual(app.buttons[title].isEnabled, expected > 0)
        }
    }

    private func openMenu(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 5))
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    // Existing interaction assertions use Chinese labels; language coverage has its own suite.
    private func launch(_ app: XCUIApplication) {
        app.launchArguments += ["-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
    }

    private func replaceText(in field: XCUIElement, with value: String) {
        XCTAssertTrue(field.waitForExistence(timeout: 6))
        field.tap()
        if field.identifier == "timer-duration" {
            let keyboardAction = XCUIApplication().buttons["timer-confirm-input"]
            XCTAssertTrue(keyboardAction.waitForExistence(timeout: 8))
        } else {
            let rightEdge = field.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5))
            rightEdge.tap()
            if let previous = field.value as? String, !previous.isEmpty {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: previous.count + 1))
            }
        }
        field.typeText(value)
        // The accessibility snapshot can still contain a prefix just after typeText returns.
        let complete = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: field)
        XCTAssertEqual(XCTWaiter.wait(for: [complete], timeout: 8), .completed)
    }

    private func assertContained(_ element: XCUIElement, in app: XCUIApplication) {
        let window = app.windows.firstMatch.frame
        let frame = element.frame
        XCTAssertGreaterThanOrEqual(frame.minX, window.minX - 1)
        XCTAssertGreaterThanOrEqual(frame.minY, window.minY - 1)
        XCTAssertLessThanOrEqual(frame.maxX, window.maxX + 1)
        XCTAssertLessThanOrEqual(frame.maxY, window.maxY + 1)
    }

    private func keepScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}


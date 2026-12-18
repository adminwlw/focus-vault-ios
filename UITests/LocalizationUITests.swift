import XCTest

final class LocalizationUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testTraditionalChinese() throws {
        try check(language: "zh-Hant", locale: "zh_TW", setup: "設定私人空間",
                  timer: "計時器", settings: "設定", brand: "時光獨享", vault: "私人空間")
    }

    func testEnglish() throws {
        try check(language: "en", locale: "en_US", setup: "Set Up Private Space",
                  timer: "Timer", settings: "Settings", brand: "Time Den", vault: "Private Space")
    }

    func testSimplifiedChinese() throws {
        try check(language: "zh-Hans", locale: "zh_CN", setup: "设置私人空间",
                  timer: "计时器", settings: "设置", brand: "时光独享", vault: "私人空间")
    }

    private func check(language: String, locale: String, setup: String,
                       timer: String, settings: String, brand: String, vault: String) throws {
        func title(_ en: String, _ hans: String, _ hant: String) -> String {
            language == "en" ? en : (language == "zh-Hant" ? hant : hans)
        }
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-localization",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        defer { app.terminate() }
        func show(_ element: XCUIElement, _ page: String) throws {
            XCTAssertTrue(element.waitForExistence(timeout: 30), page)
            let bounds = app.windows.firstMatch.frame.insetBy(dx: -2, dy: -2)
            XCTAssertTrue(bounds.contains(element.frame), "\(page) outside viewport \(element.frame) \(bounds)")
            try capture(app, "\(language)-\(page)")
        }
        func tap(_ element: XCUIElement) {
            XCTAssertTrue(element.waitForExistence(timeout: 15))
            element.tap()
        }
        func openMore() {
            let more = app.buttons["vault-more"]
            XCTAssertTrue(more.waitForExistence(timeout: 15))
            more.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }

        try show(app.navigationBars[setup], "01-setup")
        app.swipeUp()
        try capture(app, "\(language)-02-setup-notices")
        app.swipeDown()
        let passcode = "00837624"
        let first = app.secureTextFields["setup-passcode"]
        tap(first)
        first.typeText(String(passcode.prefix(2)))
        XCTAssertTrue(app.descendants(matching: .any).matching(identifier: "setup-validation").firstMatch.waitForExistence(timeout: 10))
        try capture(app, "\(language)-03-validation")
        first.typeText(String(passcode.dropFirst(2)))
        let second = app.secureTextFields["setup-confirmation"]
        tap(second)
        second.typeText(passcode)
        tap(app.buttons["setup-create"])
        try show(app.navigationBars[timer], "04-practice")
        tap(app.tabBars.buttons[title("Stopwatch", "秒表", "秒錶")])
        let watch = app.buttons["stopwatch-start-pause"]
        tap(watch)
        tap(app.buttons["stopwatch-lap-reset"])
        tap(watch)
        try show(app.staticTexts[title("Lap 1", "第 1 次", "第 1 圈")], "05-stopwatch")
        tap(app.tabBars.buttons[settings])
        try show(app.staticTexts[brand], "06-settings-name")
        XCTAssertTrue(app.switches["timer-haptics-toggle"].exists)
        let alerts = app.switches["timer-alert-toggle"]
        XCTAssertTrue(alerts.waitForExistence(timeout: 15))
        if !alerts.isHittable { app.swipeUp() }
        alerts.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        app.swipeUp()
        try show(app.navigationBars[settings], "07-alerts")
        XCTAssertTrue(app.staticTexts[title("Sound", "响铃", "響鈴")].exists || app.switches[title("Sound", "响铃", "響鈴")].exists)
        tap(app.tabBars.buttons.element(boundBy: 0))
        let duration = app.textFields["timer-duration"]
        tap(duration)
        XCTAssertTrue(app.buttons["timer-confirm-input"].waitForExistence(timeout: 10))
        try capture(app, "\(language)-07b-keyboard")
        duration.typeText(passcode)
        tap(app.buttons["timer-confirm-input"])
        try show(app.navigationBars[vault], "08-private-space")
        let cancel = title("Cancel", "取消", "取消")
        let done = title("Done", "完成", "完成")
        tap(app.buttons["vault-import"])
        try show(app.buttons["source-photos"], "09-import-sources")
        tap(app.navigationBars.buttons[cancel])
        tap(app.buttons["vault-albums"])
        try show(app.buttons["albums-create"], "10-albums")
        tap(app.buttons["albums-create"])
        try show(app.alerts.textFields.firstMatch, "11-new-album")
        tap(app.alerts.buttons[cancel])
        tap(app.buttons[title("All", "全部", "全部")])
        tap(app.buttons["vault-select"])
        tap(app.buttons.matching(identifier: "vault-select-cell").firstMatch)
        try show(app.buttons[title("Export", "导出", "匯出")], "12-selection")
        tap(app.buttons[title("Export", "导出", "匯出")])
        try show(app.buttons[title("Save to Photos", "保存到系统相册", "儲存到系統相簿")], "13-export")
        let dismissExport = app.sheets.buttons[cancel].firstMatch
        if dismissExport.exists && dismissExport.isHittable { dismissExport.tap() }
        else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.22)).tap() }
        tap(app.navigationBars.buttons[cancel])
        tap(app.buttons.matching(identifier: "vault-media-link").firstMatch)
        try show(app.buttons["detail-lock"], "14-preview")
        tap(app.buttons[title("Item Details", "项目详情", "項目詳情")])
        try show(app.textFields["media-display-name"], "14b-editor")
        app.swipeUp()
        try capture(app, "\(language)-14c-file-info")
        tap(app.navigationBars.buttons[cancel])
        let preview = app.images["preview-photo-content"]
        XCTAssertTrue(preview.waitForExistence(timeout: 15))
        preview.swipeDown()
        let manage = title("Manage Private Space", "管理私人空间", "管理私人空間")
        openMore()
        try show(app.buttons[manage], "15-more")
        tap(app.buttons["vault-originals"])
        try show(app.navigationBars[title("Originals in Photos", "系统原件", "系統原件")], "16-originals")
        tap(app.navigationBars.buttons[done])
        openMore()
        tap(app.buttons[title("Recently Deleted", "最近删除", "最近刪除")])
        try show(app.navigationBars[title("Recently Deleted", "最近删除", "最近刪除")], "17-trash")
        tap(app.navigationBars.buttons[done])
        openMore()
        tap(app.buttons[manage])
        try show(app.navigationBars[manage], "18-management")
        let password = title("Change Passcode", "修改口令", "修改密碼")
        tap(app.buttons[password])
        try show(app.navigationBars[password], "19-passcode")
        tap(app.navigationBars[password].buttons.firstMatch)
        tap(app.buttons[title("Face ID / Touch ID", "面容 ID / 触控 ID", "Face ID / Touch ID")])
        try show(app.switches["vault-biometric-toggle"], "20-biometrics")
        tap(app.navigationBars[title("Biometric Access", "快捷认证", "快速驗證")].buttons.firstMatch)
        let help = title("How to Use", "使用说明", "使用說明")
        if !app.buttons[help].isHittable { app.swipeUp() }
        tap(app.buttons[help])
        try show(app.navigationBars[help], "21-help")
        app.swipeUp()
        try capture(app, "\(language)-22-help-end")
        tap(app.buttons["modal-lock"])
        try show(app.buttons["timer-start"], "23-timer")
        XCUIDevice.shared.orientation = .landscapeLeft
        try show(duration, "24-landscape")
    }

    private func capture(_ app: XCUIApplication, _ name: String) throws {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if #available(iOS 17.0, *) {
            // Record system findings next to the screenshot, including offscreen list cells.
            // A finding is reviewed against the rendered image before signing off.
            try app.performAccessibilityAudit(for: .textClipped) { issue in
                print("TEXT_CLIPPED \(name) \(issue.detailedDescription) \(String(describing: issue.element))")
                return true
            }
            print("AUDITED \(name)")
        }
    }
}

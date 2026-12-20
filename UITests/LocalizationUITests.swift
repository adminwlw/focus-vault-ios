import XCTest

final class LocalizationUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testTraditionalChinese() {
        check(language: "zh-Hant", locale: "zh_TW", setup: "設定私人空間",
                  timer: "計時器", settings: "設定", brand: "時光獨享", vault: "私人空間")
    }

    func testEnglish() {
        check(language: "en", locale: "en_US", setup: "Set Up Private Space",
                  timer: "Timer", settings: "Settings", brand: "Time Den", vault: "Private Space")
    }

    func testSimplifiedChinese() {
        check(language: "zh-Hans", locale: "zh_CN", setup: "设置私人空间",
                  timer: "计时器", settings: "设置", brand: "时光独享", vault: "私人空间")
    }

    private func check(language: String, locale: String, setup: String,
                       timer: String, settings: String, brand: String, vault: String) {
        func title(_ en: String, _ hans: String, _ hant: String) -> String {
            language == "en" ? en : (language == "zh-Hant" ? hant : hans)
        }
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-ui-seed-media", "-ui-localization", "-store-capture",
                               "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        defer { if app.state != .notRunning { app.terminate() } }
        func show(_ element: XCUIElement, _ page: String) {
            XCTAssertTrue(element.waitForExistence(timeout: 30), page)
            capture(app, "\(language)-\(page)")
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

        show(app.navigationBars[setup], "01-setup")
        let passcode = "00837624"
        let first = app.secureTextFields["setup-passcode"]
        tap(first)
        first.typeText(passcode)
        let second = app.secureTextFields["setup-confirmation"]
        tap(second)
        second.typeText(passcode)
        tap(app.buttons["setup-create"])
        show(app.navigationBars[timer], "04-practice")
        let duration = app.textFields["timer-duration"]
        tap(duration)
        show(app.buttons["timer-confirm-input"], "07b-keyboard")
        duration.typeText(passcode)
        tap(app.buttons["timer-confirm-input"])
        show(app.staticTexts["vault-title"], "08-private-space")
        let cancel = title("Cancel", "取消", "取消")
        let done = title("Done", "完成", "完成")
        let all = app.buttons[title("All", "全部", "全部")]
        let links = app.buttons.matching(identifier: "vault-media-link")
        XCTAssertTrue(links.firstMatch.waitForExistence(timeout: 10))
        tap(app.buttons["vault-albums"])
        show(app.buttons["albums-create"], "10-albums")
        tap(app.buttons[title("Videos", "视频", "影片")])
        show(links.firstMatch, "11-videos")
        tap(all)
        tap(app.buttons["vault-select"])
        let cells = app.buttons.matching(identifier: "vault-select-cell")
        for index in [0,2,4,8] { tap(cells.element(boundBy: index)) }
        let export = app.buttons[title("Export", "导出", "匯出")]
        show(export, "12-selection")
        tap(export)
        show(app.buttons[title("Save to Photos", "保存到系统相册", "儲存到系統相簿")], "13-export")
        let dismissExport = app.sheets.buttons[cancel].firstMatch
        if dismissExport.exists && dismissExport.isHittable { dismissExport.tap() }
        else { app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.22)).tap() }
        tap(app.navigationBars.buttons[cancel])
        tap(links.element(boundBy: 2))
        let preview = app.images["preview-photo-content"]
        show(preview, "14-preview")
        preview.swipeDown()
        tap(app.buttons["vault-import"])
        show(app.buttons["source-photos"], "09-import-sources")
        tap(app.navigationBars.buttons[cancel])
        tap(app.buttons["vault-settings"])
        show(app.buttons[title("Change Passcode", "修改口令", "修改密碼")], "18-management")
        tap(app.buttons[title("Face ID / Touch ID", "面容 ID / 触控 ID", "Face ID / Touch ID")])
        show(app.switches["vault-biometric-toggle"], "20-biometrics")
        tap(app.navigationBars[title("Biometric Access", "快捷认证", "快速驗證")].buttons.firstMatch)
        tap(app.navigationBars.buttons[done])
        tap(app.buttons["vault-lock"])
        show(app.buttons["timer-start"], "23-timer")
        tap(duration)
        duration.typeText(passcode)
        tap(app.buttons["timer-confirm-input"])
        tap(app.buttons["vault-select"])
        for index in [2,3,5] { tap(cells.element(boundBy: index)) }
        tap(app.buttons[title("Delete", "删除", "刪除")])
        tap(app.buttons[title("Move 3 Items", "移动 3 个项目", "移動 3 個項目")])
        openMore()
        let trash = title("Recently Deleted", "最近删除", "最近刪除")
        tap(app.buttons[trash])
        show(app.navigationBars[trash], "17-trash")
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 0.75)
        let shot = XCUIScreen.main.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        print("STORE_CAPTURE \(name)")
    }
}

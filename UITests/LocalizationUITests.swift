import XCTest

final class LocalizationUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    func testEnglish() {
        check(language: "en", locale: "en_US", setup: "Set Up Private Space",
              timer: "Timer", settings: "Settings", brand: "Time Den", vault: "Private Space")
    }

    func testSimplifiedChinese() {
        check(language: "zh-Hans", locale: "zh_CN", setup: "设置私人空间",
              timer: "计时器", settings: "设置", brand: "时光独享", vault: "私人空间")
    }

    func testTraditionalChinese() {
        check(language: "zh-Hant", locale: "zh_TW", setup: "設定私人空間",
              timer: "計時器", settings: "設定", brand: "時光獨享", vault: "私人空間")
    }

    private func check(language: String, locale: String, setup: String,
                       timer: String, settings: String, brand: String, vault: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-reset-state", "-AppleLanguages", "(\(language))", "-AppleLocale", locale]
        app.launch()
        XCTAssertTrue(app.navigationBars[setup].waitForExistence(timeout: 25))
        keepScreenshot(app, "\(language)-setup")
        let passcode = "00837624"
        let first = app.secureTextFields["setup-passcode"]
        first.tap()
        first.typeText(passcode)
        let second = app.secureTextFields["setup-confirmation"]
        second.tap()
        second.typeText(passcode)
        app.buttons["setup-create"].tap()
        XCTAssertTrue(app.navigationBars[timer].waitForExistence(timeout: 15))
        keepScreenshot(app, "\(language)-timer")
        app.tabBars.buttons[settings].tap()
        XCTAssertTrue(app.staticTexts[brand].waitForExistence(timeout: 10))
        XCTAssertTrue(app.switches["timer-haptics-toggle"].exists)
        keepScreenshot(app, "\(language)-settings-name")
        app.tabBars.buttons.element(boundBy: 0).tap()
        let duration = app.textFields["timer-duration"]
        duration.tap()
        let value = duration.value as? String ?? ""
        duration.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count) + passcode)
        app.buttons["timer-confirm-input"].tap()
        XCTAssertTrue(app.navigationBars[vault].waitForExistence(timeout: 15))
        keepScreenshot(app, "\(language)-private-space")
        app.terminate()
    }

    private func keepScreenshot(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

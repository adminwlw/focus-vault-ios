import XCTest
@testable import FocusVault

final class LocalizationTests: XCTestCase {
    private func strings(_ file: String, language: String) throws -> [String: String] {
        let root = try XCTUnwrap(Bundle.main.resourceURL)
        let url = root.appendingPathComponent("\(language).lproj/\(file).strings")
        let data = try Data(contentsOf: url)
        return try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String])
    }

    func testLocalizedResourcesMatchInEveryLanguage() throws {
        let english = try strings("Localizable", language: "en")
        let permissions = ["NSAlarmKitUsageDescription", "NSCameraUsageDescription", "NSFaceIDUsageDescription",
                           "NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription"]
        for (language, name) in ["en": "Time Den", "zh-Hans": "时光独享", "zh-Hant": "時光獨享"] {
            let info = try strings("InfoPlist", language: language)
            XCTAssertEqual(info["CFBundleDisplayName"], name)
            XCTAssertEqual(info["CFBundleName"], name)
            for permission in permissions {
                XCTAssertFalse(try XCTUnwrap(info[permission]).isEmpty, "\(language) \(permission)")
            }
            let table = try strings("Localizable", language: language)
            XCTAssertEqual(Set(table.keys), Set(english.keys))
            for (key, value) in table {
                XCTAssertFalse(value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, key)
                XCTAssertEqual(key.components(separatedBy: "%@").count,
                               value.components(separatedBy: "%@").count, "\(language) \(key)")
                if language == "en" {
                    XCTAssertNil(value.range(of: "[一-鿿]", options: .regularExpression), key)
                }
            }
            if language == "zh-Hant" {
                XCTAssertEqual(table["来源文件将保留。"], "來源檔案將保留。")
                XCTAssertEqual(table["添加项目"], "新增項目")
                XCTAssertTrue(try XCTUnwrap(table["项目将在 30 天后自动永久删除。"]).contains("天後"))
            }
        }
    }

    func testCountsAndLiteralUserText() throws {
        let english = try strings("Localizable", language: "en")
        XCTAssertEqual(english["1 张照片"], "1 photo")
        XCTAssertEqual(english["1 个视频"], "1 video")
        XCTAssertEqual(english["导出 1 项"], "Export 1 Item")
        for count in [0, 1, 2, 1200] {
            let text = localizedCount(count, one: "1 张照片", other: "%@ 张照片")
            XCTAssertEqual(text, count == 1 ? L("1 张照片") : L("%@ 张照片", String(count)))
        }
        let filename = "旅行 100% %@.jpg"
        XCTAssertTrue(L("预览 %@", filename).contains(filename))
    }
}

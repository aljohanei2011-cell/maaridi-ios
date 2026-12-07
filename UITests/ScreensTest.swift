import XCTest

final class ScreensTest: XCTestCase {
    let app = XCUIApplication()
    func shot(_ n: String) { sleep(1); try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: "/tmp/maaridi-shots/\(n).png")) }
    func tap(_ q: XCUIElement, _ file: StaticString = #filePath, line: UInt = #line) { XCTAssertTrue(q.waitForExistence(timeout: 12), "missing \(q)", file: file, line: line); q.tap() }
    var any: XCUIElementQuery { app.descendants(matching: .any) }
    var board: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

    func passcode() {
        let f = board.secureTextFields.firstMatch; guard f.waitForExistence(timeout: 8) else { return }
        f.tap(); f.typeText("1234\n"); sleep(2)
    }

    override func setUp() {
        continueAfterFailure = true; app.launchArguments = ["-seedfiles"]; app.launch()
        let ask = app.buttons["السماح"].firstMatch
        if ask.waitForExistence(timeout: 6) {
            ask.tap(); let full = board.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Full'")).firstMatch
            if full.waitForExistence(timeout: 10) { full.tap() }; shot("00-permission"); sleep(2)
        }
    }

    func test1Main() {
        shot("01-home"); tap(app.buttons["theme"]); shot("02-home-dark"); tap(app.buttons["theme"])
        tap(app.buttons["tab-photos"]); shot("03-photos"); tap(app.buttons.matching(identifier: "asset").element(boundBy: 1)); sleep(2); shot("04-viewer"); tap(app.buttons["viewer-close"])
        tap(app.buttons["tab-files"]); shot("05-files"); tap(app.buttons["tab-home"]); tap(app.buttons["settings"]); shot("06-settings"); tap(app.buttons["settings-close"])
        tap(app.buttons["cleanup"]); sleep(5); shot("07-cleanup")
    }
    func test1bFiles() {
        tap(app.buttons["tab-files"]); shot("30-files"); tap(app.buttons.matching(identifier: "folder").element(boundBy: 0)); shot("31-folder"); tap(app.buttons.matching(identifier: "folder").element(boundBy: 0)); sleep(1); shot("32-nested")
        tap(app.buttons.matching(identifier: "file").firstMatch); sleep(3); shot("33-preview"); app.terminate(); app.launch()
        tap(app.buttons["tab-files"]); let q = app.textFields["file-search"]; tap(q); q.typeText("الرياض\n"); sleep(1); shot("34-search"); XCTAssertEqual(app.buttons.matching(identifier: "file").count, 1); tap(app.buttons["مسح البحث"])
        app.buttons.matching(identifier: "file").firstMatch.press(forDuration: 1.2); shot("35-menu"); tap(app.buttons["نقل"].firstMatch); tap(app.buttons["pick-root"]); sleep(1); tap(app.buttons.matching(identifier: "pick-folder").firstMatch); sleep(1); shot("36-move"); tap(app.buttons["pick-here"].firstMatch); sleep(2); shot("37-moved"); XCTAssertEqual(app.buttons.matching(identifier: "file").count, 1)
        app.buttons.matching(identifier: "folder").element(boundBy: 0).press(forDuration: 1.2); tap(app.buttons["حذف"].firstMatch); sleep(1); XCTAssertEqual(app.buttons.matching(identifier: "folder").count, 1)
        tap(app.buttons["files-options"]); shot("38-options"); tap(app.buttons["المحذوفة مؤخرًا"].firstMatch); sleep(1); shot("39-trash"); tap(app.buttons["untrash"].firstMatch); tap(app.buttons["إغلاق"].firstMatch); sleep(1); XCTAssertEqual(app.buttons.matching(identifier: "folder").count, 2)
        tap(app.buttons["link-folder"]); sleep(3); shot("40-link")
    }
    func test1cPhotos() {
        tap(app.buttons["tab-photos"]); tap(app.buttons["تصفية بالتاريخ"]); tap(app.buttons["هجري"]); sleep(1); tap(app.buttons["رمضان"]); sleep(1); shot("41-hijri"); app.terminate(); app.launch()
        tap(app.buttons["tab-photos"]); tap(app.buttons["تحديد عدة صور"]); app.buttons.matching(identifier: "asset").element(boundBy: 1).tap(); app.buttons.matching(identifier: "asset").element(boundBy: 2).tap(); tap(app.buttons["مشاركة المحدد"]); sleep(1); shot("42-share-ask"); tap(app.buttons["بدون الموقع"].firstMatch); sleep(5); shot("43-share")
    }
    func test2Wallpaper() {
        tap(app.buttons["tab-walls"]); tap(app.buttons["new-wallpaper"]); tap(app.buttons.matching(identifier: "video").firstMatch); sleep(4); shot("08-maker")
        tap(app.buttons["create"]); sleep(1); shot("09-working")
        XCTAssertTrue(any["saved"].waitForExistence(timeout: 90)); shot("10-saved"); tap(app.buttons["done"]); sleep(1); shot("11-wallpapers")
        XCTAssertTrue(any["wallpaper"].waitForExistence(timeout: 5))
    }
    func test3Vault() {
        tap(app.buttons["tab-photos"]); app.buttons.matching(identifier: "asset").element(boundBy: 3).press(forDuration: 1.2); shot("12-menu"); tap(app.buttons["نقل إلى الخزنة"].firstMatch); sleep(1)
        let f = app.secureTextFields; tap(f.element(boundBy: 0)); f.element(boundBy: 0).typeText("testphrase1"); tap(f.element(boundBy: 1)); f.element(boundBy: 1).typeText("testphrase1\n"); shot("13-vault-new")
        tap(app.buttons["vault-create"]); tap(app.buttons["intake-go"]); sleep(6); shot("14-delete-prompt")
        for b in [board.alerts.buttons, app.alerts.buttons] where b.count > 1 { b.element(boundBy: b.count - 1).tap() }
        sleep(2); shot("15-intake-done"); tap(app.buttons["intake-done"])
        tap(app.buttons["tab-files"]); tap(any["vault"].firstMatch); sleep(2); shot("16-vault-locked")
        passcode()
        if !any["vault-item"].waitForExistence(timeout: 5) {
            shot("16b-phrase"); let link = app.buttons["استخدام كلمة الاسترداد"]; if link.exists { link.tap() }
            let p = app.secureTextFields.firstMatch; tap(p); p.typeText("testphrase1\n"); tap(app.buttons["vault-open"])
        }
        let item = any["vault-item"].firstMatch; XCTAssertTrue(item.waitForExistence(timeout: 15)); shot("17-vault")
        item.tap(); sleep(4); shot("17b-preview"); if !app.buttons["Done"].exists && !app.buttons["Close"].exists && !app.buttons["إغلاق"].exists && !app.buttons["تم"].exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap(); sleep(2); shot("17b2-controls") }; print("error: preview buttons", app.buttons.allElementsBoundByIndex.map { $0.identifier + "/" + $0.label }); for n in ["Done", "Close", "تم", "إغلاق"] where app.buttons[n].exists { app.buttons[n].firstMatch.tap(); break }
        sleep(2); shot("17c-after-preview"); if !app.buttons["vault-options"].isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: 0.1)).tap(); sleep(2) }; tap(app.buttons["vault-options"]); shot("17d-options"); tap(app.buttons["حفظ نسخة احتياطية"].firstMatch); sleep(4); shot("17e-backup"); for n in ["Cancel", "إلغاء", "Close"] where app.buttons[n].exists { app.buttons[n].firstMatch.tap(); break }
        sleep(2); item.press(forDuration: 1.5); shot("18-vault-menu"); tap(app.buttons["إرجاع إلى الصور"].firstMatch); sleep(4); shot("19-restored"); XCTAssertFalse(any["vault-item"].exists)
        tap(app.buttons["إغلاق الخزنة"]); tap(app.buttons["tab-photos"]); sleep(1); shot("20-photos-after")
        XCUIDevice.shared.press(.home); sleep(2); app.activate(); sleep(1); shot("21-back"); XCTAssertTrue(app.buttons["tab-home"].isHittable)
    }
}

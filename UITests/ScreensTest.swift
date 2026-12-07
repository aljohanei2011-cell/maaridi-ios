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
        continueAfterFailure = true; app.launch()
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
        item.press(forDuration: 1.5); shot("18-vault-menu"); tap(app.buttons["إرجاع إلى الصور"].firstMatch); sleep(4); shot("19-restored"); XCTAssertFalse(any["vault-item"].exists)
        tap(app.buttons["إغلاق الخزنة"]); tap(app.buttons["tab-photos"]); sleep(1); shot("20-photos-after")
        XCUIDevice.shared.press(.home); sleep(2); app.activate(); sleep(1); shot("21-back"); XCTAssertTrue(app.buttons["tab-home"].isHittable)
    }
}

import XCTest

final class Flow: XCTestCase {
    func testTapToCopySettingsAndRestart() {
        let app = XCUIApplication()
        let marker = "UClip-" + UUID().uuidString
        app.launchArguments = ["-UITestLibrary", marker, "-cloud", "NO", "-desktop", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons["新建"].waitForExistence(timeout: 15))
        app.buttons["新建"].tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText(marker)
        app.buttons["保存"].tap()
        let item = app.buttons.matching(identifier: "history-item").firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        XCTAssertTrue(item.label.contains(marker))
        item.tap()
        XCTAssertTrue(app.staticTexts["已复制"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.textViews.firstMatch.exists)
        app.buttons["settings"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(item.waitForExistence(timeout: 10))
    }
}

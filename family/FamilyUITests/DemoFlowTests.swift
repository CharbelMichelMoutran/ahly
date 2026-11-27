import XCTest

/// Walks the demo flow and saves a screenshot of each screen to SCREENSHOT_DIR, if set.
/// Run with TEST_RUNNER_SCREENSHOT_DIR=<folder> on the xcodebuild command line.
final class DemoFlowTests: XCTestCase {
    private let app = XCUIApplication()

    func testDemoFlow() throws {
        app.launch()

        // A previous run may have left this phone linked; unlink so the flow starts from pairing.
        if app.tabBars.buttons["Settings"].waitForExistence(timeout: 8) {
            app.tabBars.buttons["Settings"].tap()
            app.buttons["Unlink from Hoda"].firstMatch.tap()
            app.sheets.buttons["Unlink from Hoda"].firstMatch.tap()
        }

        XCTAssertTrue(app.buttons["Try the demo"].waitForExistence(timeout: 10))
        save("1-pairing")
        app.textFields["For example Rima"].tap()
        app.textFields["For example Rima"].typeText("Rima")
        app.buttons["Try the demo"].tap()

        // Allow the notification prompt that appears right after linking.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        if springboard.buttons["Allow"].waitForExistence(timeout: 15) { springboard.buttons["Allow"].tap() }

        XCTAssertTrue(app.navigationBars["Hoda"].waitForExistence(timeout: 20))
        save("2-today")
        app.swipeUp()
        save("3-today-earlier")

        app.tabBars.buttons["Notes"].tap()
        app.buttons["Write a note"].firstMatch.tap()
        app.textFields["Note"].typeText("Remind her I'll call Sunday at 6.")
        app.switches.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        save("4-compose")
        app.buttons["Save note"].tap()
        XCTAssertTrue(app.staticTexts["Remind her I'll call Sunday at 6."].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Will tell her"].firstMatch.waitForExistence(timeout: 5))
        save("5-notes")

        app.tabBars.buttons["Settings"].tap()
        app.buttons["Invite another family member"].tap()
        XCTAssertTrue(app.buttons["Send invite"].waitForExistence(timeout: 10))
        save("6-settings")
    }

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}

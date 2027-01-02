import XCTest

/// A plain terminal beside an agent: opened from the chat's title, listed in
/// its tab, and closed on its own (GitHub: OhYee).
final class AgentTerminalsUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let png = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["ALMA_TEST_SHOTS"] {
            try? png.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name + ".png"))
        }
        let a = XCTAttachment(screenshot: png)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func launch(_ env: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment = ["ALMA_DEV_SCREEN": "herdr", "ALMA_DEV_NO_SAFE_MODE": "1"].merging(env) { $1 }
        app.launch()
        return app
    }

    func testSplitsFromTheTitleAndClosesAgain() {
        let app = launch(["ALMA_DEV_HERDR_OPEN": "p1"])
        let title = app.buttons["agentTitleMenu"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 20), "no title menu")
        title.tap()
        let new = app.buttons["New Terminal"].firstMatch
        XCTAssertTrue(new.waitForExistence(timeout: 8), "no New Terminal in the title's menu")
        shot("split-1-title")
        new.tap()
        let down = app.buttons["Split Down"].firstMatch
        XCTAssertTrue(down.waitForExistence(timeout: 8))
        shot("split-2-sides")
        down.tap()
        let shell = app.buttons.matching(NSPredicate(format: "identifier == 'agentTitleMenu' AND label CONTAINS 'zsh'")).firstMatch
        XCTAssertTrue(shell.waitForExistence(timeout: 10), "the new terminal's page didn't open under its own name")
        shot("split-3-shell")
        shell.tap()
        let close = app.buttons["Close Terminal"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        shot("split-4-menu")
        close.tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 8))
        shot("split-5-ask")
        alert.buttons["Close Terminal"].tap()
        XCTAssertTrue(shell.waitForNonExistence(timeout: 10), "the closed terminal's page stayed")
        shot("split-6-closed")
    }

    func testTheTabListsItsTerminals() {
        let app = launch(["ALMA_DEV_HERDR_SHELL": "1"])
        let chat = app.staticTexts["Flaky UI tests"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 20))
        chat.press(forDuration: 1)
        XCTAssertTrue(app.buttons["New Terminal"].firstMatch.waitForExistence(timeout: 8), "no New Terminal in the row's menu")
        shot("tab-1-row")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["New Terminal"].firstMatch.waitForNonExistence(timeout: 8))
        chat.tap()
        let shell = app.staticTexts["npm run dev"].firstMatch
        XCTAssertTrue(shell.waitForExistence(timeout: 10), "the tab doesn't list its shell")
        shot("tab-2-list")
        shell.press(forDuration: 1)
        let close = app.buttons["Close Terminal"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 8))
        shot("tab-3-menu")
        close.tap()
        app.alerts.firstMatch.buttons["Close Terminal"].tap()
        XCTAssertTrue(shell.waitForNonExistence(timeout: 10))
        shot("tab-4-closed")
    }
}

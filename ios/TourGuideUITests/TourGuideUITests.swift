import XCTest

/// Walks through the app with the live sample tour, keeping a screenshot of each screen.
final class TourGuideUITests: XCTestCase {
    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    @MainActor func testTakeATourOnlineThenOffline() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        app.launch()
        shot("01-first-launch")
        if app.buttons["Try a Sample Tour"].exists { app.buttons["Try a Sample Tour"].tap() } else { app.staticTexts["Buckingham Palace"].firstMatch.tap() }
        XCTAssert(app.buttons["Start Tour"].waitForExistence(timeout: 20))
        sleep(3)
        shot("02-tour")
        if app.buttons["Download"].exists { app.buttons["Download"].tap() }
        XCTAssert(app.buttons["Downloaded"].waitForExistence(timeout: 60))
        app.swipeUp()
        sleep(2)
        shot("03-stops")
        app.swipeDown(); app.swipeDown()

        app.buttons["Start Tour"].tap()
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 5))
        app.buttons["Play"].tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["0:03"].waitForExistence(timeout: 15), "The voice note should be advancing")
        shot("04-playing")
        app.buttons["Next stop"].tap()
        XCTAssert(app.navigationBars["Stop 2 of 6"].waitForExistence(timeout: 5))
        sleep(1)
        shot("05-next-stop")
        app.buttons["Close"].tap()

        app.terminate()
        app.launchEnvironment["TG_OFFLINE"] = "1"
        app.launch()
        sleep(2)
        shot("06-library")
        app.staticTexts["Buckingham Palace"].firstMatch.tap()
        let map = app.buttons["Open map"]
        XCTAssert(map.waitForExistence(timeout: 5))
        while !map.isHittable { app.swipeUp(velocity: .slow) }
        map.tap()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 4) { allow.tap() }
        sleep(3)
        shot("07-offline-map")
        app.buttons["Close"].tap()
        app.terminate()
    }

    /// Needs a session token in TEST_RUNNER_TG_SESSION.
    @MainActor func testConnectAnAgent() throws {
        guard let token = ProcessInfo.processInfo.environment["TG_SESSION"] else { throw XCTSkip("No session token") }
        let app = XCUIApplication()
        app.launchEnvironment["TG_SESSION"] = "" // start signed out
        app.launch()
        app.buttons["Account"].tap()
        XCTAssert(app.staticTexts["Make your own tours"].waitForExistence(timeout: 5))
        sleep(1)
        shot("08-account")
        app.terminate()
        app.launchEnvironment["TG_SESSION"] = token
        app.launch()
        app.buttons["Account"].tap()
        XCTAssert(app.buttons["Connect an Agent"].waitForExistence(timeout: 10))
        app.buttons["Connect an Agent"].tap()
        XCTAssert(app.buttons["Copy Instructions"].waitForExistence(timeout: 10))
        shot("09-connect")
        app.buttons["Copy Instructions"].tap()
        app.navigationBars["Connect an Agent"].buttons["Done"].tap()
        sleep(2)
        shot("10-agents")
        app.buttons["Done"].tap()
        app.staticTexts["Buckingham Palace"].firstMatch.tap()
        XCTAssert(app.buttons["Tour settings"].waitForExistence(timeout: 10))
        app.buttons["Tour settings"].tap()
        sleep(1)
        shot("11-settings")
    }
}

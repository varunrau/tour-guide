import XCTest

/// Walks through the app with the live sample tour, keeping a screenshot of each screen.
final class TourGuideUITests: XCTestCase {
    @MainActor private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// The title on screen, ignoring the same title on the tour page underneath.
    @MainActor private func visible(_ title: String, in app: XCUIApplication) -> XCUIElement? {
        app.staticTexts.matching(identifier: title).allElementsBoundByIndex.first { $0.isHittable }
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
        let before = [app.buttons["Start Tour"].frame, app.buttons["Share…"].frame]
        for name in ["Download", "Update available"] where app.buttons[name].exists { app.buttons[name].tap() }
        // Tapping the spinner shows how far along it is, and then that it's done. Where the download has already
        // finished, the same spot opens the downloaded menu instead.
        let spot = app.buttons["Downloading"].exists ? app.buttons["Downloading"].frame : .null
        if !spot.isNull {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.midX, dy: spot.midY)).tap()
            if app.staticTexts.containing(NSPredicate(format: "label ENDSWITH ' downloaded'")).firstMatch.waitForExistence(timeout: 2) { shot("02b-downloading") }
            if app.staticTexts["Downloaded"].waitForExistence(timeout: 60) { shot("02c-downloaded") }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        }
        XCTAssert(app.buttons["Downloaded"].waitForExistence(timeout: 60))
        XCTAssertEqual([app.buttons["Start Tour"].frame, app.buttons["Share…"].frame], before, "Downloading shouldn't move anything")
        let weather = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Weather in London'")).firstMatch
        XCTAssert(weather.waitForExistence(timeout: 15))
        weather.tap()
        XCTAssert(app.navigationBars["Weather in London"].waitForExistence(timeout: 5))
        sleep(1)
        shot("02d-forecast")
        app.navigationBars["Weather in London"].buttons["Done"].tap()
        sleep(1)
        app.swipeUp()
        sleep(2)
        shot("03-stops")
        XCTAssert(app.staticTexts["Before you go"].exists)
        while !app.staticTexts["Where to eat"].isHittable { app.swipeUp() }
        app.swipeUp()
        sleep(1)
        shot("03b-where-to-eat")
        // Pulling down again from the top would close the tour.
        while !app.buttons["Start Tour"].isHittable { app.swipeDown() }

        app.buttons["Start Tour"].tap()
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 5))
        // At double speed the 35-second recording is over in under 20. Changed before playing, because
        // taps wait for the screen to settle, which it doesn't while the words are being followed.
        app.buttons["Playback speed"].tap()
        app.buttons["2×"].tap()
        XCTAssertEqual(app.buttons["Playback speed"].value as? String, "2×")
        app.buttons["Play"].tap()
        let started = Date()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 10))
        XCTAssert(app.buttons["Play"].waitForExistence(timeout: 40))
        XCTAssertLessThan(Date().timeIntervalSince(started), 28, "Double speed should finish well before the recording's 35 seconds")
        app.buttons["Playback speed"].tap()
        app.buttons["1×"].tap()
        app.buttons["Play"].tap()
        XCTAssert(app.buttons["Pause"].waitForExistence(timeout: 10))
        XCTAssert(app.staticTexts["0:03"].waitForExistence(timeout: 15), "The voice note should be advancing")
        shot("04-playing")
        app.buttons["Next stop"].tap()
        XCTAssert(app.navigationBars["Stop 2 of 6"].waitForExistence(timeout: 5))
        sleep(1)
        shot("05-next-stop")
        XCTAssertNotNil(visible("Victoria Memorial", in: app), "The page should move with the header")
        visible("Victoria Memorial", in: app)?.swipeLeft()
        XCTAssert(app.navigationBars["Stop 3 of 6"].waitForExistence(timeout: 5))
        app.buttons["Previous stop"].tap()
        XCTAssert(app.navigationBars["Stop 2 of 6"].waitForExistence(timeout: 5))
        sleep(1)
        XCTAssertNotNil(visible("Victoria Memorial", in: app))
        app.buttons["Close"].tap()
        // Starting partway through has to open on that stop.
        let third = app.buttons["Stop 3, The East Front and the Balcony"]
        while !third.isHittable { app.swipeUp(velocity: .slow) }
        third.tap()
        XCTAssert(app.navigationBars["Stop 3 of 6"].waitForExistence(timeout: 5))
        sleep(1)
        shot("05b-third-stop")
        XCTAssertNotNil(visible("The East Front and the Balcony", in: app))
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
        // Picking a stop brings up its card, and swiping the card moves on to the next stop.
        app.otherElements["The Blue Bridge"].firstMatch.tap()
        // The tour page underneath has buttons with the same names.
        let card = { (name: String) in app.buttons.matching(identifier: name).allElementsBoundByIndex.first { $0.isHittable } }
        sleep(2)
        XCTAssertNotNil(card("Stop 1, The Blue Bridge"))
        card("Stop 1, The Blue Bridge")?.swipeLeft()
        sleep(2)
        XCTAssertNotNil(card("Stop 2, Victoria Memorial"), "Swiping the card should move on to the next stop")
        shot("07b-swiped-to-second-stop")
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

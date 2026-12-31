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
        sleep(6) // the opening animation covers the home screen, and takes any taps
        shot("01-first-launch")
        if app.buttons["Try a Sample Tour"].exists { app.buttons["Try a Sample Tour"].tap() } else { app.staticTexts["Buckingham Palace"].firstMatch.tap() }
        // The ticket on the home screen has a Start Tour button too; only the tour's page can be shared.
        XCTAssert(app.buttons["Share…"].waitForExistence(timeout: 20))
        sleep(3)
        XCTAssert(app.buttons["Start Tour"].exists)
        shot("02-tour")
        let before = [app.buttons["Start Tour"].frame, app.buttons["Share…"].frame]
        // The tour saves itself for offline use without being asked.
        let saving = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'Saving for offline' OR label BEGINSWITH 'Updating'")).firstMatch
        if saving.exists { shot("02b-saving") }
        XCTAssert(saving.waitForNonExistence(timeout: 90))
        sleep(1)
        XCTAssertEqual([app.buttons["Start Tour"].frame, app.buttons["Share…"].frame], before, "Downloading shouldn't move anything")
        app.swipeUp()
        sleep(2)
        shot("03-stops")
        while !app.buttons["Start Tour"].isHittable { app.swipeDown() }
        let advice = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Before you go'")).firstMatch
        while !advice.isHittable { app.swipeDown() }
        advice.tap()
        XCTAssert(app.staticTexts["When to go"].waitForExistence(timeout: 5))
        shot("03-advice")
        app.buttons["Close"].firstMatch.tap()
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
        // The big button carries on from there.
        XCTAssert(app.buttons["Continue at Stop 3"].waitForExistence(timeout: 5))

        app.terminate()
        app.launchEnvironment["TG_OFFLINE"] = "1"
        app.launch()
        sleep(6)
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
        app.buttons["Show in 3D"].tap()
        sleep(3)
        shot("07a-offline-map-3d")
        app.buttons["Show flat map"].tap()
        sleep(2)
        // Picking a stop brings up its card, and swiping the card moves on to the next stop.
        // The tour page underneath has buttons with the same names.
        let card = { (name: String) in app.buttons.matching(identifier: name).allElementsBoundByIndex.first { $0.isHittable } }
        card("The Blue Bridge")?.tap()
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
        app.navigationBars["Connect an Agent"].buttons["Close"].tap()
        sleep(2)
        shot("10-agents")
        app.buttons["Close"].tap()
        app.staticTexts["Buckingham Palace"].firstMatch.tap()
        XCTAssert(app.buttons["Tour settings"].waitForExistence(timeout: 10))
        app.buttons["Tour settings"].tap()
        sleep(1)
        shot("11-settings")
    }
}

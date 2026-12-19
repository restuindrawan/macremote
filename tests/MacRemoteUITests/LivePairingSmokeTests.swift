import XCTest

/// Live smoke test against a running MacRemote Companion.
///
/// Pairing needs a person to click Pair on the Mac, so this test is skipped unless
/// the runner sets `MACREMOTE_LIVE=1`:
///
///     TEST_RUNNER_MACREMOTE_LIVE=1 xcodebuild test -scheme MacRemote \
///         -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max'
@MainActor
final class LivePairingSmokeTests: XCTestCase {
    func testPairAndVisitEveryScreen() throws {
        continueAfterFailure = false
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["MACREMOTE_LIVE"] == "1",
            "Requires a running MacRemote Companion and someone to approve pairing on the Mac."
        )

        let app = XCUIApplication()
        app.launch()

        // Navigate's Back button is enabled only while connected.
        let back = app.buttons["Back"]
        let connected = NSPredicate(format: "exists == true AND isEnabled == true")

        if XCTWaiter.wait(for: [expectation(for: connected, evaluatedWith: back)], timeout: 8) != .completed {
            attach(app, "0-not-connected")
            startPairing(app)

            let code = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Pairing code'")).firstMatch
            XCTAssertTrue(code.waitForExistence(timeout: 15), "No pairing code shown")
            attach(app, "1-pairing-code")

            let paired = XCTWaiter.wait(for: [expectation(for: connected, evaluatedWith: back)], timeout: 130)
            XCTAssertEqual(paired, .completed, "Pairing wasn’t approved on the Mac")
        }

        sleep(2)
        attach(app, "2-navigate")

        for (tab, name) in [("Trackpad", "3-trackpad"), ("Media", "4-media"), ("Keyboard", "6-keyboard")] {
            app.tabBars.buttons[tab].tap()
            sleep(2)
            attach(app, name)
            if tab == "Media" {
                app.swipeUp()
                sleep(1)
                attach(app, "5-media-scrolled")
            }
        }
        app.swipeUp()
        sleep(1)
        attach(app, "7-keyboard-scrolled")

        // Title menu.
        app.tabBars.buttons["Navigate"].tap()
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label CONTAINS 'Mac'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "No title menu")
        title.tap()
        sleep(1)
        attach(app, "8-title-menu")

        let manage = app.buttons["Manage Macs…"]
        XCTAssertTrue(manage.waitForExistence(timeout: 5))
        manage.tap()
        sleep(2)
        attach(app, "9-macs")

        app.buttons["Connect by Address…"].tap()
        sleep(2)
        attach(app, "10-connect-by-address")
        app.buttons["Cancel"].tap()
        sleep(1)
        app.buttons["Close"].firstMatch.tap()
        sleep(1)

        app.buttons["Settings"].firstMatch.tap()
        sleep(2)
        attach(app, "11-settings")
        app.buttons["Close"].firstMatch.tap()
    }

    private func startPairing(_ app: XCUIApplication) {
        let pairAgain = app.buttons["Pair Again"]
        if pairAgain.exists {
            pairAgain.tap()
            return
        }
        // Open the Macs sheet (it opens by itself on first launch) and pick the nearby Mac.
        if !app.navigationBars["Macs"].exists {
            app.buttons["Pair a Mac"].firstMatch.tap()
        }
        let nearbyMac = app.buttons.matching(NSPredicate(format: "label CONTAINS 'MacBook'")).firstMatch
        XCTAssertTrue(nearbyMac.waitForExistence(timeout: 20), "No Mac found nearby")
        nearbyMac.tap()
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

import XCTest

/// Drives the real iOS shell in a deterministic local mode (`VEIL_UITEST=1`):
/// no network, no credentials, one conversation with 60 messages.
final class VeilIOSUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["VEIL_UITEST"] = "1"
        app.launch()
        return app
    }

    private func openConversation(_ app: XCUIApplication) {
        let row = app.buttons["conversation-uitest-conversation"]
        XCTAssertTrue(row.waitForExistence(timeout: 15), "conversation row missing")
        row.tap()
    }

    func testConversationOpensAtNewestMessageAndJumpButton() {
        let app = launch()
        openConversation(app)

        let newest = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Newest message")
        ).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 10), "chat did not open at the newest message")
        XCTAssertTrue(newest.isHittable, "newest message is off-screen after opening")
        XCTAssertFalse(app.buttons["jump-to-latest"].exists, "jump button is visible while already at the latest message")

        for _ in 0..<4 { app.swipeDown() }
        let jump = app.buttons["jump-to-latest"]
        XCTAssertTrue(jump.waitForExistence(timeout: 5), "jump-to-latest button did not appear after scrolling up")
        jump.tap()
        let returned = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Newest message")
        ).firstMatch
        XCTAssertTrue(returned.waitForExistence(timeout: 5), "jump did not return to the newest message")
        waitForDisappearance(jump, timeout: 5, "jump button stayed visible at the latest message")
    }

    func testLeftEdgeSwipeLeavesConversation() {
        let app = launch()
        openConversation(app)

        // Start a few points inside the screen so the system edge gesture does
        // not steal the touch, then drag slowly enough for SwiftUI to update
        // the interactive offset before the release.
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5))
        start.press(forDuration: 0.15, thenDragTo: end,
                    withVelocity: .slow, thenHoldForDuration: 0.15)

        let row = app.buttons["conversation-uitest-conversation"]
        let hittable = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "hittable == true"), object: row
        )
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: 6), .completed,
                       "left-edge swipe did not return to the conversation list")
    }


    func testOngoingCallVisibleWithoutJoining() {
        let app = XCUIApplication()
        app.launchEnvironment["VEIL_UITEST"] = "1"
        app.launchEnvironment["VEIL_UITEST_CALL_REMOTE"] = "1"
        app.launch()
        openConversation(app)

        let card = app.descendants(matching: .any)["active-call-status"]
        XCTAssertTrue(card.waitForExistence(timeout: 8), "live call card missing for a member who is not in the call")
        XCTAssertTrue(app.staticTexts["Call ongoing"].exists)
        let ongoing = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Ongoing Call")
        ).firstMatch
        XCTAssertTrue(ongoing.waitForExistence(timeout: 4), "live card did not show Ongoing Call")
        XCTAssertFalse(
            app.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] %@", "Tap to join")).firstMatch.exists,
            "a live call must not ask the user to tap to join"
        )
        let voice = app.buttons["call-voice-button"]
        XCTAssertEqual(voice.label, "Join ongoing audio call")
        let video = app.buttons["call-video-button"]
        XCTAssertFalse(video.isEnabled, "video button must not turn into a join control for an audio call")
        XCTAssertEqual(video.label, "Video call")
    }

    func testDirectionalReplyGesturesWithoutLeavingTheChat() {
        let app = launch()
        openConversation(app)

        let incoming = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Newest message")
        ).firstMatch
        XCTAssertTrue(incoming.waitForExistence(timeout: 10))
        // Left-aligned messages reply by dragging right.
        incoming.swipeRight()

        let replyingToPeer = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Replying to Test Peer")
        ).firstMatch
        XCTAssertTrue(replyingToPeer.waitForExistence(timeout: 4), "right swipe on an incoming message did not open Reply")
        XCTAssertTrue(app.buttons["call-voice-button"].exists, "incoming reply swipe accidentally left the conversation")

        // Right-aligned messages reply by dragging left.
        let outgoing = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Message 57")
        ).firstMatch
        XCTAssertTrue(outgoing.waitForExistence(timeout: 4))
        outgoing.swipeLeft()
        let replyingToSelf = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Replying to yourself")
        ).firstMatch
        XCTAssertTrue(replyingToSelf.waitForExistence(timeout: 4), "left swipe on an outgoing message did not open Reply")

        // Vertical scrolling must keep the DM open and must not trigger the
        // horizontal back gesture.
        for _ in 0..<3 { app.swipeUp() }
        XCTAssertTrue(app.buttons["call-voice-button"].exists, "vertical scroll triggered DM navigation")
    }

    func testLinkOpensInAppBrowser() {
        let app = launch()
        openConversation(app)

        let link = app.buttons["message-link"]
        if !link.waitForExistence(timeout: 3) {
            // The link is the newest row; a short upward swipe reveals it if it
            // sits just under the composer.
            app.swipeUp()
        }
        XCTAssertTrue(link.waitForExistence(timeout: 5), "URL link not found in message text")
        link.tap()

        let browser = app.otherElements["in-app-browser"]
        let close = app.buttons["browser-close"]
        let web = app.webViews.firstMatch
        let appeared = browser.waitForExistence(timeout: 12)
            || close.waitForExistence(timeout: 5)
            || web.waitForExistence(timeout: 5)
        XCTAssertTrue(appeared, "in-app browser did not appear")
    }

    private func launchCall(alone: Bool = false, joined: Bool = false, failed: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["VEIL_UITEST"] = "1"
        app.launchEnvironment["VEIL_UITEST_CALL"] = "1"
        if alone { app.launchEnvironment["VEIL_UITEST_CALL_ALONE"] = "1" }
        if joined { app.launchEnvironment["VEIL_UITEST_CALL_JOINED"] = "1" }
        if failed { app.launchEnvironment["VEIL_UITEST_CALL_FAILED"] = "1" }
        app.launch()
        return app
    }

    func testCallScreens() {
        let app = launchCall()
        XCTAssertTrue(app.staticTexts["Test Peer"].waitForExistence(timeout: 10))
        attach(app.screenshot(), name: "04-call-ringing")

        let minimize = app.buttons["call-minimize-button"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5), "call minimize button missing")
        minimize.tap()
        XCTAssertTrue(app.staticTexts["Call ongoing"].waitForExistence(timeout: 4),
                      "the conversation did not show a live call status")
        attach(app.screenshot(), name: "05-ongoing-call")
        let bubble = app.descendants(matching: .any)
            .matching(identifier: "ongoing-call-bubble")
            .firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 6), "floating ongoing-call bubble missing")

        // Drag it across the screen; it must remain present, snap back inside
        // the safe area, and still restore the call on tap.
        let start = bubble.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let destination = app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.42))
        start.press(forDuration: 0.12, thenDragTo: destination,
                    withVelocity: .slow, thenHoldForDuration: 0.08)
        XCTAssertTrue(bubble.waitForExistence(timeout: 3), "dragging dismissed the floating call")
        Thread.sleep(forTimeInterval: 0.35)
        bubble.tap()
        let menu = app.buttons["call-menu-button"]
        XCTAssertTrue(menu.waitForExistence(timeout: 6), "call menu button missing after restore")
        menu.tap()
        XCTAssertTrue(app.staticTexts["Activities"].waitForExistence(timeout: 6), "call menu did not open")
        attach(app.screenshot(), name: "06-call-menu")
        let scroll = app.descendants(matching: .any)
            .matching(identifier: "call-menu-scroll")
            .firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 4), "call menu is not a scroll view")
        scroll.swipeUp()
        scroll.swipeUp()
        let developers = app.staticTexts["For Developers"]
        XCTAssertTrue(developers.waitForExistence(timeout: 4), "later call-menu sections missing")
        XCTAssertTrue(developers.isHittable, "call menu did not scroll to its later sections")
        attach(app.screenshot(), name: "07-call-menu-scrolled")
        app.terminate()

        let joined = launchCall(joined: true)
        XCTAssertTrue(joined.staticTexts["Test Peer"].waitForExistence(timeout: 10))
        // The fixture uses fractional-second timestamps like the server. The
        // old parser silently failed and the header timer stayed at 0:00.
        let runningClock = joined.staticTexts.matching(
            NSPredicate(format: "label MATCHES %@", "0:0[1-9]")
        ).firstMatch
        XCTAssertTrue(runningClock.waitForExistence(timeout: 5),
                      "call timer stayed at 0:00")
        attach(joined.screenshot(), name: "08-call-connected")
        joined.terminate()

        let alone = launchCall(alone: true)
        XCTAssertTrue(alone.staticTexts["You're alone in this call."].waitForExistence(timeout: 10))
        attach(alone.screenshot(), name: "09-call-alone")
        alone.terminate()

        let failed = launchCall(failed: true)
        XCTAssertTrue(failed.buttons["call-reconnect-button"].waitForExistence(timeout: 10),
                      "failed call must offer a way to reconnect or leave")
        XCTAssertTrue(failed.buttons["call-leave-button"].exists)
        XCTAssertTrue(
            failed.staticTexts["Network has failed. Please check your connection."].waitForExistence(timeout: 5),
            "failed calls must show the exact network error"
        )
        attach(failed.screenshot(), name: "11-call-reconnect")
        failed.terminate()
    }

    func testStartCallPromptScreenshot() {
        let app = launch()
        openConversation(app)
        let voice = app.buttons["call-voice-button"]
        XCTAssertTrue(voice.waitForExistence(timeout: 6), "voice call button missing")
        voice.tap()
        XCTAssertTrue(app.staticTexts["Start a voice call"].waitForExistence(timeout: 5))
        attach(app.screenshot(), name: "10-start-call-prompt")
        let cancel = app.buttons["start-call-cancel"]
        if cancel.exists { cancel.tap() }
    }

    func testTapOutsideComposerDismissesKeyboardAndKeepsDraft() {
        let app = launch()
        openConversation(app)

        let composer = app.descendants(matching: .any)
            .matching(identifier: "message-composer")
            .firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout: 10), "message composer missing")
        composer.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 6), "keyboard did not open")
        composer.typeText("draft stays here")

        let newest = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Newest message")
        ).firstMatch
        XCTAssertTrue(newest.waitForExistence(timeout: 5))
        newest.tap()
        waitForDisappearance(app.keyboards.firstMatch, timeout: 6, "keyboard did not dismiss on message tap")
        XCTAssertEqual(composer.value as? String, "draft stays here", "dismissing the keyboard lost the draft")
    }

    func testEndCallFromHeaderLeavesNoFloatingAvatar() {
        let app = launchCall()
        XCTAssertTrue(app.staticTexts["Test Peer"].waitForExistence(timeout: 10))
        let minimize = app.buttons["call-minimize-button"]
        XCTAssertTrue(minimize.waitForExistence(timeout: 5))
        minimize.tap()

        let bubble = app.descendants(matching: .any)
            .matching(identifier: "ongoing-call-bubble")
            .firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 6), "floating call avatar missing")

        let callButton = app.buttons["call-voice-button"]
        XCTAssertTrue(callButton.waitForExistence(timeout: 4))
        XCTAssertEqual(callButton.label, "End call", "active call must turn the header call button into End call")
        callButton.tap()
        waitForDisappearance(bubble, timeout: 5, "ending the call left the floating avatar behind")
        XCTAssertEqual(app.buttons["call-voice-button"].label, "Voice call", "the header call button did not return to its neutral action")
    }

    func testScreenshotGallery() {
        let app = launch()
        attach(app.screenshot(), name: "01-conversations")

        let settings = app.buttons["settings-button"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15))
        settings.tap()
        XCTAssertTrue(app.staticTexts["Settings"].waitForExistence(timeout: 8))
        attach(app.screenshot(), name: "02-settings")
        app.buttons["settings-close"].tap()

        openConversation(app)
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Newest message")
        ).firstMatch.waitForExistence(timeout: 10))
        attach(app.screenshot(), name: "03-chat")
    }

    private func attach(_ screenshot: XCUIScreenshot, name: String) {
        let attachment = XCTAttachment(screenshot: screenshot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval, _ message: String) {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: element
        )
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed, message)
    }

    func testNotificationToggleChangesAndPersists() {
        let app = launch()
        let settings = app.buttons["settings-button"]
        XCTAssertTrue(settings.waitForExistence(timeout: 15), "settings button missing")
        settings.tap()

        let toggle = app.switches["notify-messages"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "message notifications switch missing")
        let before = toggle.value as? String
        toggle.tap()
        let after = toggle.value as? String
        XCTAssertNotEqual(before, after, "notification switch did not change")

        let close = app.buttons["settings-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 5))
        close.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.terminate()

        let again = launch()
        again.buttons["settings-button"].tap()
        let persisted = again.switches["notify-messages"]
        XCTAssertTrue(persisted.waitForExistence(timeout: 5))
        XCTAssertEqual(persisted.value as? String, after, "notification setting did not persist across launch")
    }
}

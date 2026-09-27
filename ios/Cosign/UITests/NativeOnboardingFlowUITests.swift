import XCTest

final class NativeOnboardingFlowUITests: XCTestCase {
    @MainActor
    func testIntroOpensBothWorkspacesAndDoesNotReplay() throws {
        let previousAppearance = XCUIDevice.shared.appearance
        defer { XCUIDevice.shared.appearance = previousAppearance }
        try exerciseProductFlow(in: .light)
        try exerciseProductFlow(in: .dark)
    }

    @MainActor
    func testAccountlessPreviewFlagHidesEveryEntryPath() throws {
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.startInProductPreview"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator and brand work, together."].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Start with your role."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        app.buttons["Get started"].tap()
        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        app.buttons["Create an account"].tap()
        XCTAssertTrue(app.staticTexts["Email sign-up isn’t ready yet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        XCTAssertFalse(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "without an account")
        ).firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Your work, in one place."].exists)
    }

    @MainActor
    private func exerciseProductFlow(in appearance: XCUIDevice.Appearance) throws {
        XCUIDevice.shared.appearance = appearance

        let app = XCUIApplication()
        let introTitle = app.staticTexts["Creator and brand work, together."]

        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(introTitle.waitForExistence(timeout: 10))
        try app.performAccessibilityAudit()
        XCTAssertTrue(app.buttons["Continue"].exists)
        app.buttons["Continue"].tap()

        XCTAssertTrue(app.staticTexts["Start with your role."].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit()
        app.buttons["Back"].tap()
        XCTAssertTrue(introTitle.waitForExistence(timeout: 5))

        app.buttons["Continue"].tap()
        app.buttons["Get started"].tap()

        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit()
        let legalFooter = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Final Terms and Privacy policies are not published.")
        ).firstMatch
        XCTAssertTrue(legalFooter.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            legalFooter.frame.maxY,
            app.frame.maxY - 20,
            "The complete legal footer should stay within the initial iPhone viewport."
        )
        let unavailableAccountNote = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Sign-in and sign-up aren’t available yet")
        ).firstMatch
        XCTAssertTrue(unavailableAccountNote.exists)
        app.buttons["Create an account"].tap()
        XCTAssertTrue(app.staticTexts["Email sign-up isn’t ready yet"].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit()
        XCTAssertTrue(unavailableAccountNote.exists)
        XCTAssertTrue(app.buttons["Explore the app"].exists)
        app.buttons["Back"].tap()
        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 10))

        app.terminate()
        app.launchArguments = []
        app.launch()

        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 10))
        XCTAssertFalse(introTitle.exists)
        try app.performAccessibilityAudit()

        app.buttons["Explore the app"].tap()

        XCTAssertTrue(app.staticTexts["Your work, in one place."].waitForExistence(timeout: 10))
        try app.performAccessibilityAudit(for: [.hitRegion, .dynamicType, .contrast])

        let creatorDestinations = [
            ("Board", "Find your next opportunity."),
            ("Community", "Your creator community."),
            ("Deals", "Your collaborations."),
            ("Training", "Learn at your own pace."),
            ("Office", "Your Creator Office.")
        ]
        for (tab, heading) in creatorDestinations {
            app.buttons[tab].tap()
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 5))
            try app.performAccessibilityAudit(for: [.hitRegion, .dynamicType, .contrast])
        }

        app.buttons["Brand"].tap()
        XCTAssertTrue(app.staticTexts["Your brand workspace."].waitForExistence(timeout: 5))
        try app.performAccessibilityAudit(for: [.hitRegion, .dynamicType, .contrast])
        let brandDestinations = [
            ("Campaigns", "Campaigns and reviews."),
            ("Creators", "Discover creators."),
            ("Contracts", "Contracts, kept in context."),
            ("Inbox", "Conversations with context.")
        ]
        for (tab, heading) in brandDestinations {
            app.buttons[tab].tap()
            XCTAssertTrue(app.staticTexts[heading].waitForExistence(timeout: 5))
            try app.performAccessibilityAudit(for: [.hitRegion, .dynamicType, .contrast])
        }

        app.buttons["Creator"].tap()
        XCTAssertTrue(app.staticTexts["Your work, in one place."].waitForExistence(timeout: 5))

        app.buttons["Back to sign in"].tap()
        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 5))
        XCTAssertFalse(introTitle.exists)

        // Leave the Simulator on the useful app surface so a completed Xcode
        // run opens into the product tour instead of stopping at sign-in.
        app.buttons["Explore the app"].tap()
        XCTAssertTrue(app.staticTexts["Your work, in one place."].waitForExistence(timeout: 5))
    }
}

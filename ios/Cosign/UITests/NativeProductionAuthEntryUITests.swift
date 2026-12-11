import XCTest

final class NativeProductionAuthEntryUITests: XCTestCase {
    @MainActor
    func testReleaseDefaultsKeepSignedOutWorkspaceAndSignInGated() throws {
        #if DEBUG
        throw XCTSkip("Use the Release configuration for this test.")
        #else
        if ProcessInfo.processInfo.environment["COSIGN_UI_TEST_RELEASE_WORKSPACES_OPT_IN"] == "YES" {
            throw XCTSkip("Use the default Release build for this test.")
        }
        let app = launchAtSignInEntry()
        let signInHeading = app.staticTexts["authScreenTitle"]
        XCTAssertEqual(signInHeading.label, "Sign in")

        let unavailableMessage = app.staticTexts["authUnavailableMessage"]
        XCTAssertTrue(unavailableMessage.exists)
        XCTAssertTrue(
            unavailableMessage.label == "Sign-in isn’t available right now. Try again later."
                || unavailableMessage.label == "Account access isn’t available right now. Try again later.",
            "A normal Release launch must keep the signed-out account path closed, even when a Production backend is configured."
        )
        XCTAssertFalse(app.textFields["authEmailField"].exists)
        XCTAssertFalse(app.secureTextFields["authPasswordField"].exists)
        XCTAssertFalse(app.buttons["authSignInButton"].exists)
        XCTAssertFalse(app.buttons["Continue with email"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)
        XCTAssertFalse(app.buttons["Create an account"].exists)
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        #endif
    }

    @MainActor
    func testReleaseWorkspaceOptInOpensSignInWithoutSignup() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_UI_TEST_RELEASE_WORKSPACES_OPT_IN"] == "YES" else {
            throw XCTSkip(
                "Run this UI assertion with COSIGN_ENABLE_IOS_WORKSPACES=YES in the Release app build and COSIGN_UI_TEST_RELEASE_WORKSPACES_OPT_IN=YES in the test runner environment."
            )
        }

        let app = launchAtSignInEntry()
        let signInHeading = app.staticTexts["authScreenTitle"]
        XCTAssertTrue(signInHeading.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            abs(signInHeading.frame.midX - app.frame.midX),
            8,
            "The sign-in heading should be centered in the iPhone viewport."
        )
        XCTAssertTrue(app.textFields["authEmailField"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.secureTextFields["authPasswordField"].exists)
        XCTAssertTrue(app.buttons["authSignInButton"].isEnabled)
        XCTAssertFalse(app.buttons["Create an account"].exists)
        XCTAssertFalse(app.buttons["Continue with Apple"].exists)
        XCTAssertFalse(app.buttons["Continue with Google"].exists)
        XCTAssertEqual(
            app.staticTexts["authAvailabilityNotice"].label,
            "Existing accounts can sign in."
        )
        XCTAssertFalse(app.buttons["Explore the app"].exists)
    }

    @MainActor
    private func launchAtSignInEntry() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()

        // Release builds may keep the welcome state from an earlier launch.
        let introTitle = app.staticTexts["Creator partnerships"]
        if introTitle.waitForExistence(timeout: 3) {
            app.buttons["Continue"].tap()
        }
        XCTAssertTrue(app.staticTexts["authScreenTitle"].waitForExistence(timeout: 5))
        return app
    }
}

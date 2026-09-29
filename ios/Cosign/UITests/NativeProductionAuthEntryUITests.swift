import XCTest

final class NativeProductionAuthEntryUITests: XCTestCase {
    @MainActor
    func testValidatedProductionBackendOpensSignInWithoutAccountlessSignup() throws {
        let app = XCUIApplication()
        app.launch()

        // The Preview UI suite runs first on the same simulator and may leave
        // the persisted intro complete. Release builds intentionally ignore
        // the DEBUG-only reset argument, so accept either first-run or return.
        let introTitle = app.staticTexts["Creator and brand work, together."]
        if introTitle.waitForExistence(timeout: 3) {
            app.buttons["Continue"].tap()
            XCTAssertTrue(app.staticTexts["Start with your role."].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Explore the app"].exists)
            app.buttons["Get started"].tap()
        }

        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 5))
        let productionStatus = app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Account deletion is not available yet.")
        ).firstMatch
        guard productionStatus.exists else {
            throw XCTSkip("Run this UI check with validated production backend settings and all preview flags disabled.")
        }
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        XCTAssertTrue(app.buttons["Continue with email"].isEnabled)
        app.buttons["Continue with email"].tap()

        let welcomeHeading = app.staticTexts["Welcome back."]
        XCTAssertTrue(welcomeHeading.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(
            abs(welcomeHeading.frame.midX - app.frame.midX),
            8,
            "The sign-in heading should be centered in the iPhone viewport."
        )
        XCTAssertTrue(app.buttons["Sign in"].exists)
        app.buttons["Create an account"].tap()

        let signupUnavailableNotice = app.descendants(matching: .any)["emailSignupUnavailableNotice"]
        XCTAssertTrue(signupUnavailableNotice.waitForExistence(timeout: 5))
        XCTAssertTrue(signupUnavailableNotice.label.contains("Email sign-up isn’t ready yet"))
        XCTAssertTrue(signupUnavailableNotice.label.contains("website address"))
        XCTAssertTrue(signupUnavailableNotice.label.contains("confirmation-email flow"))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Account deletion is not available yet.")
        ).firstMatch.exists)
    }
}

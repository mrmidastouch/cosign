import XCTest

final class NativeProductionAuthEntryUITests: XCTestCase {
    @MainActor
    func testValidatedProductionBackendOpensSignInWithoutAccountlessSignup() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator and brand work, together."].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["Start with your role."].waitForExistence(timeout: 5))
        app.buttons["Get started"].tap()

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

        XCTAssertTrue(app.staticTexts["Welcome back."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Sign in"].exists)
        app.buttons["Create an account"].tap()

        XCTAssertTrue(app.staticTexts["Email sign-up isn’t ready yet"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        XCTAssertTrue(app.staticTexts.containing(
            NSPredicate(format: "label CONTAINS %@", "Account deletion is not available yet.")
        ).firstMatch.exists)
    }
}

import XCTest

final class NativeOnboardingFlowUITests: XCTestCase {
    @MainActor
    func testIntroOpensBothWorkspacesAndDoesNotReplay() {
        let app = XCUIApplication()
        let introTitle = app.staticTexts["Creator and brand work, together."]

        app.launchArguments = ["-cosign.onboardingIntro.completed.v1", "NO"]
        app.launch()

        XCTAssertTrue(introTitle.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Continue"].exists)
        app.buttons["Continue"].tap()

        XCTAssertTrue(app.staticTexts["Start with your role."].waitForExistence(timeout: 5))
        app.buttons["Back"].tap()
        XCTAssertTrue(introTitle.waitForExistence(timeout: 5))

        app.buttons["Continue"].tap()
        app.buttons["Get started"].tap()

        app.terminate()
        app.launchArguments = []
        app.launch()

        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 10))
        XCTAssertFalse(introTitle.exists)

        app.buttons["Explore the app"].tap()

        XCTAssertTrue(app.staticTexts["Your work, in one place."].waitForExistence(timeout: 10))
        app.buttons["Brand"].tap()
        XCTAssertTrue(app.staticTexts["Your brand workspace."].waitForExistence(timeout: 5))
        app.buttons["Creator"].tap()
        XCTAssertTrue(app.staticTexts["Your work, in one place."].waitForExistence(timeout: 5))

        app.buttons["Back to sign in"].tap()
        XCTAssertTrue(app.staticTexts["Get cosigned."].waitForExistence(timeout: 5))
        XCTAssertFalse(introTitle.exists)
    }
}

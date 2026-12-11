import CryptoKit
import XCTest
import UIKit

final class NativeBrandStagingWorkflowUITests: XCTestCase {
    @MainActor
    func testLoopbackRevokedReviewerLosesOpenApplicantSheet() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let brand_name: String
            let revoked_campaign: String
            let retained_campaign: String
            let revoked_applicant: String
            let retained_applicant: String
            let revoked_handle: String
            let revoked_application_id: UUID
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_REVIEWER_REVOKE"] == "YES",
              let fixturePath = environment["COSIGN_QA_LOOPBACK_REVIEWER_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Use only the owner-scoped loopback reviewer fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath)))
        guard fixture.gateway_url == "http://127.0.0.1:60257",
              fixture.email == "assignment.reviewer.native@example.test", !fixture.password.isEmpty,
              fixture.brand_name == "Loopback Reviewer Studio",
              fixture.revoked_campaign == "Assignment to revoke",
              fixture.retained_campaign == "Assignment to keep",
              fixture.revoked_applicant != fixture.retained_applicant else {
            throw XCTSkip("The fixtures must identify the exact two synthetic campaign assignments.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
            "-cosign.skipCreatorLoginRewardForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            XCTFail("The isolated app must start signed out.")
            return
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 12), password.waitForExistence(timeout: 8) else {
            XCTFail("The reviewer must be able to enter the synthetic credentials.")
            return
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable && signIn.isEnabled else {
            XCTFail("The synthetic reviewer credentials could not sign in.")
            return
        }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              waitUntil(timeout: 35, condition: { app.staticTexts[fixture.brand_name].exists && app.staticTexts["Desk"].exists }) else {
            XCTFail("The assigned editor did not reach the exact Brand Desk.")
            return
        }
        try tapBrandDestination("Campaigns", in: app)
        let firstCampaign = app.buttons["Review applications for \(fixture.revoked_campaign)"]
        let nextCampaign = app.buttons["Review applications for \(fixture.retained_campaign)"]
        let restrictedBudget = labelContaining("Budget details aren’t available for your role", in: app)
        let campaignScroll = app.scrollViews.firstMatch
        guard firstCampaign.waitForExistence(timeout: 20), nextCampaign.exists, restrictedBudget.exists else {
            XCTFail("Both assigned campaigns must be visible with budget details withheld.")
            return
        }
        for _ in 0..<7 where !firstCampaign.isHittable { campaignScroll.swipeUp(velocity: .slow) }
        guard firstCampaign.isHittable else {
            XCTFail("The first assigned review action must be reachable.")
            return
        }
        print("QA_LOOPBACK_REVIEWER_HAS_CAMPAIGNS_WITHOUT_BUDGET")
        firstCampaign.tap()
        let applicant = app.buttons["Review application from \(fixture.revoked_applicant)"]
        let queueScroll = app.scrollViews.firstMatch
        guard app.staticTexts["Applicants"].waitForExistence(timeout: 15), applicant.waitForExistence(timeout: 15) else {
            XCTFail("The granted reviewer must see the exact first application.")
            return
        }
        for _ in 0..<6 where !applicant.isHittable { queueScroll.swipeUp(velocity: .slow) }
        guard applicant.isHittable else {
            XCTFail("The first exact applicant must be reachable.")
            return
        }
        applicant.tap()
        let close = app.buttons["brand.applicant.close.\(fixture.revoked_application_id.uuidString.lowercased())"]
        let review = app.buttons["brand.applicant.mark-under-review"]
        guard close.waitForExistence(timeout: 10), app.staticTexts["@\(fixture.revoked_handle)"].exists,
              waitUntil(timeout: 10, condition: { review.exists && review.isEnabled }) else {
            XCTFail("The exact applicant sheet must open with its authorized review control.")
            return
        }
        // The loopback runner lets the other actor revoke this campaign only
        // after this witness. The editor stays foregrounded with the sheet open.
        print("QA_LOOPBACK_REVIEWER_SHEET_OPEN")
        let denied = app.staticTexts["Applicant access unavailable"]
        guard waitUntil(timeout: 28, condition: {
            denied.exists && !close.exists && !applicant.exists && !review.exists
        }) else {
            XCTFail("Foreground revalidation must remove the revoked applicant, sheet, and decision controls.")
            return
        }
        XCTAssertFalse(app.buttons["Pass"].exists)
        XCTAssertFalse(app.buttons["Accept"].exists)
        print("QA_LOOPBACK_REVIEWER_SHEET_AND_ROWS_CLEARED")

        let back = app.buttons["brand-applicants.back"]
        guard back.waitForExistence(timeout: 8), back.isHittable else {
            XCTFail("The denied queue must still offer a route back to the workspace.")
            return
        }
        back.tap()
        guard nextCampaign.waitForExistence(timeout: 15) else {
            XCTFail("The other assignment must remain in the same workspace.")
            return
        }
        for _ in 0..<7 where !nextCampaign.isHittable { campaignScroll.swipeUp(velocity: .slow) }
        guard nextCampaign.isHittable else {
            XCTFail("The retained assignment must remain reachable.")
            return
        }
        nextCampaign.tap()
        let retained = app.buttons["Review application from \(fixture.retained_applicant)"]
        guard retained.waitForExistence(timeout: 15), !applicant.exists else {
            XCTFail("The retained campaign must still return its own exact applicant.")
            return
        }
        print("QA_LOOPBACK_REVIEWER_OTHER_CAMPAIGN_STILL_ALLOWED")
    }

    @MainActor
    func testLoopbackBrandOpensVerificationForExactUnpaidDeal() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let brand_name: String
            let deal_id: UUID
            let workspace_id: UUID
            let campaign_title: String
        }
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_BRAND_VERIFICATION"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_BRAND_VERIFICATION_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the isolated unpaid Brand payment verification fixture.")
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        guard fixture.gateway_url == "http://127.0.0.1:60087",
              fixture.email.lowercased().hasSuffix("@example.test"), !fixture.password.isEmpty,
              fixture.brand_name == "Loopback Payment Verification Brand",
              fixture.campaign_title == "Loopback Brand Payment Verification Handoff" else {
            throw XCTSkip("Use only the exact synthetic Brand and campaign.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableBrandReminderMaterializationForUITests",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15) else {
            return XCTFail("Expected signed-out entry on the disposable device.")
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            return XCTFail("Expected isolated password sign-in with signup off.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        app.buttons["authSignInButton"].tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              app.staticTexts[fixture.brand_name].firstMatch.waitForExistence(timeout: 40) else {
            return XCTFail("The synthetic Brand must reach its ready workspace.")
        }
        try tapBrandDestination("Inbox", in: app)
        let caseLabel = app.descendants(matching: .any).matching(NSPredicate(
            format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@",
            "Loopback Payment Verification Creator", fixture.campaign_title
        )).firstMatch
        guard caseLabel.waitForExistence(timeout: 25), caseLabel.isHittable else {
            return XCTFail("Brand Inbox must show the exact signed Creator deal.")
        }
        caseLabel.tap()
        guard app.navigationBars["Conversation"].waitForExistence(timeout: 15) else {
            return XCTFail("The Brand must be able to open the deal conversation.")
        }
        let handoff = app.buttons["deal.payment.open-business-verification"].firstMatch
        let conversation = app.scrollViews.firstMatch
        guard handoff.waitForExistence(timeout: 25) else {
            return XCTFail("The signed unpaid deal must show the verification action.")
        }
        for _ in 0..<7 where !handoff.isHittable {
            if handoff.frame.midY < conversation.frame.midY { conversation.swipeDown(velocity: .slow) }
            else { conversation.swipeUp(velocity: .slow) }
        }
        guard handoff.isHittable, handoff.isEnabled,
              !app.buttons["deal.payment.collect-test"].exists,
              !app.buttons["deal.payment.prepare-test-intent"].exists else {
            return XCTFail("The verification action must open from the unpaid deal with both Test payment actions off.")
        }
        handoff.tap()
        let notStarted = app.staticTexts["Not started"].firstMatch
        let close = app.buttons["Close business verification"].firstMatch
        let check = app.buttons["billing.business-verification.check-status"].firstMatch
        guard close.waitForExistence(timeout: 20), notStarted.waitForExistence(timeout: 15), check.exists,
              !app.buttons["billing.business-verification.start"].exists else {
            return XCTFail("Open the scoped Not started state with provider intake off.")
        }
        print("QA_LOOPBACK_BRAND_VERIFICATION_INITIAL")
        let verified = app.staticTexts["Verified"].firstMatch
        for _ in 0..<8 where !verified.exists {
            if check.isHittable && check.isEnabled { check.tap() }
            _ = verified.waitForExistence(timeout: 2)
        }
        guard verified.exists, close.isHittable else {
            return XCTFail("The workspace must display the later provider-confirmed result.")
        }
        print("QA_LOOPBACK_BRAND_VERIFICATION_CONFIRMED")
        close.tap()
        let cleared = app.staticTexts[
            "Business verification is complete. You can review the test payment when it’s available."
        ].firstMatch
        guard cleared.waitForExistence(timeout: 20), !handoff.exists,
              !app.buttons["deal.payment.collect-test"].exists else {
            return XCTFail("Returning to the same deal must clear the verification block without opening checkout.")
        }
        print("QA_LOOPBACK_BRAND_VERIFICATION_RETURNED")
    }

    @MainActor
    private func openStagingBrandWorkspaceSettingsRoute(
        selector: String, entryIdentifier: String, entryTitle: String
    ) throws -> XCUIApplication? {
        guard ProcessInfo.processInfo.environment[selector] == "YES",
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated Staging runner and synthetic Brand credentials for this Profile route.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let email = app.textFields["authEmailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        let profile = app.buttons["Edit Brand profile"]
        guard app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
              profile.waitForExistence(timeout: 10),
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            attachScreenshot(of: app, named: "Brand workspace settings fixture did not reach Desk")
            XCTFail("The synthetic Staging Brand must reach its profile entry from Desk.")
            return nil
        }
        profile.tap()
        let profileScroll = app.scrollViews["brand-profile.scroll-view"]
        XCTAssertTrue(profileScroll.waitForExistence(timeout: 10))
        let dock = app.buttons["brand-destination-desk"]
        func isAboveDock(_ control: XCUIElement) -> Bool {
            let bottom = dock.exists ? min(dock.frame.minY, profileScroll.frame.maxY) : profileScroll.frame.maxY
            return control.isHittable && control.frame.maxY + 16 < bottom
        }
        let settings = app.buttons["brand-profile.workspace-settings"]
        for _ in 0..<10 where !isAboveDock(settings) { profileScroll.swipeUp() }
        guard isAboveDock(settings), (settings.value as? String)?.lowercased() == "collapsed" else {
            attachScreenshot(of: app, named: "Workspace settings row is not reachable")
            XCTFail("Workspace settings must start collapsed and be fully visible before expanding it.")
            return nil
        }
        let teamMembers = app.buttons["brand-profile.team-members"]
        settings.tap()
        guard waitUntil(timeout: 10, condition: {
            (settings.value as? String)?.lowercased() == "expanded" && teamMembers.exists
        }) else {
            attachScreenshot(of: app, named: "Workspace settings did not expand")
            XCTFail("Workspace settings should reveal Team members before its rows are inspected.")
            return nil
        }

        let entry = app.buttons[entryIdentifier]
        for _ in 0..<10 where !isAboveDock(entry) { profileScroll.swipeUp() }
        guard isAboveDock(entry), entry.label == entryTitle else {
            attachScreenshot(of: app, named: "Brand \(entryTitle) entry missing in Workspace settings")
            XCTFail("Workspace settings must expose the \(entryTitle) entry for this build.")
            return nil
        }
        entry.tap()
        return app
    }

    @MainActor
    func testBrandCampaignNotificationPreferenceCanSaveAndRestoreOnStaging() throws {
        let selector = "COSIGN_STAGING_QA_BRAND_NOTIFICATION_SAVE_RESTORE"
        let process = ProcessInfo.processInfo
        guard process.environment[selector] == "YES",
              process.environment["COSIGN_QA_CREDENTIALS_FILE"] != nil else {
            throw XCTSkip("Use the standalone synthetic Brand notification save/restore runner.")
        }
        guard let app = try openStagingBrandWorkspaceSettingsRoute(
            selector: selector, entryIdentifier: "brand-profile.notification-settings", entryTitle: "Notifications"
        ) else { return }

        let heading = app.staticTexts["Brand preferences"]
        let categories = app.staticTexts["Alert categories"]
        let scroll = app.scrollViews.firstMatch
        let campaign = app.switches["notification-preferences-category-campaigns"]
        let save = app.buttons["notification-preferences-save"]

        func scrollToTop() -> Bool {
            for _ in 0..<12 where !heading.isHittable { scroll.swipeDown() }
            return heading.isHittable
        }
        func reach(_ control: XCUIElement) -> Bool {
            for _ in 0..<12 where !control.isHittable { scroll.swipeUp() }
            return control.exists && control.isHittable
        }
        func campaignValue() -> Bool? {
            switch (campaign.value as? String)?.lowercased() {
            case "1", "on", "true": true
            case "0", "off", "false": false
            default: nil
            }
        }
        func saveChanges() -> Bool {
            guard reach(save), save.isEnabled else { return false }
            save.tap()
            return app.staticTexts["Preferences saved."].waitForExistence(timeout: 20)
        }
        func refreshAndReadCampaigns() -> Bool? {
            guard scrollToTop() else { return nil }
            scroll.swipeDown()
            guard categories.waitForExistence(timeout: 15), reach(campaign), campaign.isEnabled else { return nil }
            return campaignValue()
        }

        guard heading.waitForExistence(timeout: 15), categories.waitForExistence(timeout: 20),
              reach(campaign), campaign.label == "Campaigns", campaign.isEnabled,
              let original = campaignValue() else {
            attachScreenshot(of: app, named: "Brand notification Campaigns setting unavailable")
            XCTFail("The saved Brand Campaigns preference must be readable before changing it.")
            return
        }
        addTeardownBlock {
            if !campaign.isHittable {
                guard scrollToTop(), reach(campaign) else { return }
            }
            guard let current = campaignValue(), current != original else { return }
            guard campaign.isEnabled else {
                XCTFail("The synthetic Brand Campaigns preference could not be restored in teardown.")
                return
            }
            campaign.tap()
            XCTAssertTrue(saveChanges(), "The original synthetic Brand Campaigns preference must be restored.")
        }

        campaign.tap()
        guard campaignValue() == !original, saveChanges() else {
            XCTFail("Staging must confirm saving the changed Campaigns value.")
            return
        }
        guard refreshAndReadCampaigns() == !original else {
            XCTFail("The changed Campaigns value must remain after a server refresh.")
            return
        }
        campaign.tap()
        guard campaignValue() == original, saveChanges() else {
            XCTFail("Staging must confirm restoration of the original Campaigns preference.")
            return
        }
        XCTAssertEqual(refreshAndReadCampaigns(), original,
                       "The exact original Campaigns preference must remain after restoration and refresh.")
    }

    @MainActor
    func testBrandProfileShowsBusinessVerificationStatusOnStaging() throws {
        guard let app = try openStagingBrandWorkspaceSettingsRoute(
            selector: "COSIGN_STAGING_QA_BRAND_CHECK_VERIFICATION_STATUS",
            entryIdentifier: "brand-profile.business-verification",
            entryTitle: "Business verification"
        ) else { return }

        let status = app.staticTexts["Not started"]
        let checkStatus = app.buttons["billing.business-verification.check-status"]
        guard app.staticTexts["Business verification"].waitForExistence(timeout: 10),
              app.buttons["Close business verification"].exists,
              status.waitForExistence(timeout: 20),
              checkStatus.isHittable, checkStatus.isEnabled else {
            attachScreenshot(of: app, named: "Brand Business verification status did not load")
            XCTFail("The status-only sheet should show the server-confirmed Not started status and its check action.")
            return
        }
        XCTAssertEqual(checkStatus.label, "Check status")
        checkStatus.tap()
        guard waitUntil(timeout: 20, condition: {
            status.exists && checkStatus.exists && checkStatus.isEnabled && checkStatus.label == "Check status"
        }) else {
            attachScreenshot(of: app, named: "Brand Business verification status refresh did not settle")
            XCTFail("The read-only check must return the server-confirmed Not started state.")
            return
        }
        XCTAssertFalse(app.buttons["billing.business-verification.start"].exists)
        XCTAssertFalse(app.staticTexts["Payment records"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["billing.payment.obligation"].exists)
        attachScreenshot(of: app, named: "Brand Profile Business verification after read-only status check")
    }

    @MainActor
    func testBrandProfileShowsReadOnlyBillingRecordsOnStaging() throws {
        guard let app = try openStagingBrandWorkspaceSettingsRoute(
            selector: "COSIGN_STAGING_QA_BRAND_CHECK_BILLING_RECORDS",
            entryIdentifier: "brand-profile.business-verification", entryTitle: "Billing"
        ) else { return }

        let empty = app.descendants(matching: .any)["billing.obligations.empty"]
        let currencyRows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier MATCHES %@", "billing\\.obligations\\.[a-z]{3}")
        )
        guard app.staticTexts["Billing"].waitForExistence(timeout: 10),
              app.buttons["Close billing"].exists,
              app.staticTexts["Not started"].waitForExistence(timeout: 20),
              app.staticTexts["Workspace obligations"].waitForExistence(timeout: 10),
              waitUntil(timeout: 20, condition: { empty.exists || currencyRows.count > 0 }) else {
            attachScreenshot(of: app, named: "Brand Billing records did not load")
            XCTFail("Read-only Billing should show the server’s verification status and loaded obligation totals.")
            return
        }
        XCTAssertFalse(app.buttons["billing.business-verification.start"].exists)
        XCTAssertFalse(app.buttons["deal.payment.collect-test"].exists)
        XCTAssertFalse(app.staticTexts["Payment options"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["billing.obligations.error"].exists)
        attachScreenshot(of: app, named: "Brand Billing records and verification status")

        let hasNoObligations = empty.exists
        let summary = hasNoObligations ? empty : currencyRows.firstMatch
        if hasNoObligations {
            XCTAssertEqual(summary.label, "No signed obligations are currently awaiting receipt confirmation.")
        } else {
            XCTAssertTrue(summary.label.contains("Awaiting receipt"))
        }
        let billingScroll = app.scrollViews.firstMatch
        if billingScroll.exists {
            for _ in 0..<2 where !summary.isHittable { billingScroll.swipeUp() }
        }
        let summaryType = hasNoObligations ? "No signed obligations" : "Recorded obligations"
        attachScreenshot(of: app, named: "Brand Billing workspace obligations · \(summaryType)")
    }

    @MainActor
    func testBrandCreatorDiscoveryRanksPublishedBriefOnStaging() throws {
        let environment = ProcessInfo.processInfo.environment
        let inspectInvitationPicker = environment["COSIGN_STAGING_QA_BRAND_INSPECT_INVITATION_PICKER"] == "YES"
        guard environment["COSIGN_STAGING_QA_BRAND_RANK_CREATOR_DISCOVERY"] == "YES",
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated Staging runner with synthetic Brand credentials and ranking enabled.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests"
        ]
        if inspectInvitationPicker { app.launchArguments.append("-cosign.invitationPickerReadOnlyForUITests") }
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        guard app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            attachScreenshot(of: app, named: "Brand ranking fixture did not reach Desk")
            XCTFail("The synthetic Staging Brand must reach Desk before opening Creator Discovery.")
            return
        }
        try tapBrandDestination("Creators", in: app)
        XCTAssertTrue(app.staticTexts["Compare with a brief"].waitForExistence(timeout: 15))

        let briefPicker = app.buttons["Select a published campaign for profile comparison"]
        guard waitUntil(timeout: 25, condition: { briefPicker.exists && briefPicker.isEnabled && briefPicker.isHittable }) else {
            attachScreenshot(of: app, named: "Published brief picker unavailable")
            XCTFail("Creator Discovery must load the published campaign picker.")
            return
        }
        briefPicker.tap()
        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let publishedBrief = app.buttons[campaignTitle]
        guard publishedBrief.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Exact published QA brief missing")
            XCTFail("The published campaign picker must include the exact synthetic UGC brief.")
            return
        }
        publishedBrief.tap()

        let rankedCaption = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Profiles are ranked by this brief’s fit estimate.")
        ).firstMatch
        let resultCount = app.staticTexts.matching(
            NSPredicate(format: "label ENDSWITH %@", " creator profiles shown")
        ).firstMatch
        guard rankedCaption.waitForExistence(timeout: 25), resultCount.waitForExistence(timeout: 25) else {
            attachScreenshot(of: app, named: "Brand ranked Creator Discovery results unavailable")
            XCTFail("The exact published brief should load its ranked caption and a populated result count.")
            return
        }
        XCTAssertFalse(app.staticTexts["Couldn’t refresh. Showing the last results."].exists)
        attachScreenshot(of: app, named: "Brand ranked Creator Discovery for published QA brief")
        if inspectInvitationPicker {
            inspectPublishedInvitationPicker(in: app, campaignTitle: campaignTitle)
            return
        }

        let scorePrefix = "Estimated profile-to-brief fit: "
        let fitScores = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", scorePrefix))
        let discoveryScroll = app.scrollViews.firstMatch
        if discoveryScroll.exists {
            for _ in 0..<3 {
                if fitScores.count >= 2, fitScores.element(boundBy: 1).isHittable { break }
                discoveryScroll.swipeUp()
            }
        }
        let scores = fitScores.allElementsBoundByIndex.compactMap { row in
            Int(row.label.dropFirst(scorePrefix.count).prefix(while: \.isNumber))
        }
        XCTAssertGreaterThanOrEqual(scores.count, 2, "Ranking should expose multiple numeric brief-fit scores.")
        XCTAssertTrue(scores.allSatisfy { (0...100).contains($0) })
        XCTAssertEqual(scores, scores.sorted(by: >), "The higher brief-fit scores should appear first.")
        XCTAssertFalse(firstButton(in: app, whoseLabelBeginsWith: ["Reach out to "]).exists,
                       "The read-only ranking run keeps Creator outreach disabled.")
        attachScreenshot(of: app, named: "Brand ranked Creator Discovery scores · \(scores.count) rows")
    }

    @MainActor
    private func inspectPublishedInvitationPicker(in app: XCUIApplication, campaignTitle: String) {
        let creatorName = "Cosign QA Creator"
        let dock = app.buttons.matching(NSPredicate(format: "label == %@", "Creators"))
        XCTAssertTrue(waitUntil(timeout: 10, condition: { dock.count == 1 && dock.firstMatch.isHittable }),
                      "Creator Discovery must keep one visible Brand root dock.")
        let profile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "View \(creatorName)'s profile")).firstMatch
        let reachOut = app.buttons["Reach out to \(creatorName)"].firstMatch
        let list = app.scrollViews.firstMatch
        func aboveDock(_ element: XCUIElement) -> Bool {
            guard element.exists && element.isHittable else { return false }
            return !dock.firstMatch.exists || element.frame.midY < dock.firstMatch.frame.minY - 12
        }
        func scrollTowardAction(_ scroll: XCUIElement) {
            scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.70)).press(
                forDuration: 0.10,
                thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.53))
            )
        }
        if list.exists {
            for _ in 0..<7 where !aboveDock(reachOut) { scrollTowardAction(list) }
        }
        guard profile.exists else {
            attachScreenshot(of: app, named: "Exact synthetic Creator missing from ranked list")
            return XCTFail("The invitation check requires the exact synthetic Creator row.")
        }
        if aboveDock(reachOut) {
            reachOut.tap()
        } else if aboveDock(profile) {
            profile.tap()
            guard waitUntil(timeout: 20, condition: { reachOut.exists && reachOut.isHittable }) else {
                attachScreenshot(of: app, named: "Exact synthetic Creator profile outreach unavailable")
                return XCTFail("The exact synthetic Creator profile must expose its Reach out action.")
            }
            reachOut.tap()
        } else {
            attachScreenshot(of: app, named: "Exact synthetic Creator row action is obscured")
            return XCTFail("The exact synthetic Creator’s invitation route must be reachable.")
        }
        let composer = app.navigationBars["Invite creator"]
        guard composer.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Creator-scoped invitation composer unavailable")
            return XCTFail("Reach out must open the Creator-scoped invitation composer.")
        }
        let selectedBrief = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR value == %@ OR label == %@", campaignTitle, campaignTitle,
            "Invitation recipient \(creatorName), campaign \(campaignTitle)"
        ))
        guard waitUntil(timeout: 25, condition: {
            selectedBrief.allElementsBoundByIndex.contains { element in
                !element.frame.isEmpty && element.frame.midY > composer.frame.maxY
                    && app.frame.contains(element.frame.origin)
            }
        }) else {
            attachScreenshot(of: app, named: "Workspace-scoped invitation campaign picker unavailable")
            return XCTFail("The invitation composer must load its workspace-scoped campaign picker.")
        }
        let send = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label == %@",
                                                   "Send invitation to \(creatorName)", "Add a message to continue"))
        XCTAssertTrue(waitUntil(timeout: 10, condition: {
            send.allElementsBoundByIndex.contains { !$0.frame.isEmpty && !$0.isEnabled }
        }), "The untouched invitation form must keep Send disabled.")
        attachScreenshot(of: app, named: "Brand scoped invitation picker · published QA UGC brief")
        XCTAssertFalse(app.staticTexts["Invitation sent"].exists)
    }

    @MainActor
    func testBrandProfileSaveAndRestoreIsReversible() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE"] == "YES",
              let credentials = stagingQACredentials() else {
            throw XCTSkip("Use the exact-Staging runner with the one-shot reversible profile-save opt-in.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        if waitForAnyLabel(in: app, containing: ["Choose your role"], timeout: 12) != nil {
            throw XCTSkip("The synthetic Staging Brand account has no assigned role; no profile data was changed.")
        }
        let profileAction = app.buttons["Edit Brand profile"]
        guard waitUntil(timeout: 45, condition: {
            app.staticTexts["Desk"].exists && app.staticTexts["Cosign QA Brand"].exists && profileAction.exists
        }) else {
            throw XCTSkip("The synthetic Staging Brand workspace is unavailable; no profile data was changed.")
        }

        profileAction.tap()
        XCTAssertTrue(app.staticTexts["Company identity"].waitForExistence(timeout: 30))
        let website = app.textFields["Website"]
        XCTAssertTrue(website.waitForExistence(timeout: 15))
        let originalWebsite = website.value as? String ?? ""
        let expectedWebsite = "https://cosign.example.test"
        let temporaryWebsite = "https://cosign-save-check.example.test"
        guard originalWebsite == expectedWebsite || originalWebsite == temporaryWebsite else {
            throw XCTSkip("The synthetic Brand website differs from the expected QA fixture; no profile data was changed.")
        }

        // Safety net for a failed assertion while the editor remains open.
        // The test also restores and confirms the original value explicitly.
        addTeardownBlock {
            guard website.exists, (website.value as? String) == temporaryWebsite else { return }
            guard self.replaceBrandWebsite(website, from: temporaryWebsite, to: originalWebsite, in: app) else { return }
            let save = app.buttons["brand-profile.save"]
            if !save.isHittable { app.swipeUp() }
            guard save.waitForExistence(timeout: 5), save.isEnabled else { return }
            save.tap()
            let saved = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Saved")
            ).firstMatch
            let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: saved)
            _ = XCTWaiter.wait(for: [restored], timeout: 20)
        }

        if originalWebsite == temporaryWebsite {
            // Recover cleanly if an interrupted prior opt-in run left its
            // temporary value in the synthetic Staging fixture.
            guard replaceBrandWebsite(website, from: temporaryWebsite, to: expectedWebsite, in: app) else {
                XCTFail("The previously saved QA check value could not be restored.")
                return
            }
            let recoverySave = app.buttons["brand-profile.save"]
            if !recoverySave.isHittable { app.swipeUp() }
            guard recoverySave.waitForExistence(timeout: 8), recoverySave.isEnabled else {
                XCTFail("The Brand editor did not enable saving the recovered QA value.")
                return
            }
            recoverySave.tap()
            guard waitForBrandProfileSave(in: app, timeout: 40) else {
                XCTFail("Staging did not confirm recovery of the original synthetic Brand website.")
                return
            }
            app.buttons["Back to Desk"].tap()
            XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 12))
            XCTAssertTrue(app.buttons["Edit Brand profile"].waitForExistence(timeout: 10))
            app.buttons["Edit Brand profile"].tap()
            XCTAssertTrue(app.staticTexts["Company identity"].waitForExistence(timeout: 30))
            XCTAssertTrue(waitUntil(timeout: 20, condition: { (website.value as? String) == expectedWebsite }),
                          "Recovery must read back the original synthetic website from Staging.")
            return
        }

        guard replaceBrandWebsite(website, from: originalWebsite, to: temporaryWebsite, in: app) else {
            XCTFail("The known synthetic website field could not be edited safely.")
            return
        }
        let saveButton = app.buttons["brand-profile.save"]
        if !saveButton.isHittable { app.swipeUp() }
        XCTAssertTrue(saveButton.waitForExistence(timeout: 8) && saveButton.isEnabled)
        saveButton.tap()
        guard waitForBrandProfileSave(in: app, timeout: 40) else {
            if (website.value as? String) == temporaryWebsite {
                if replaceBrandWebsite(website, from: temporaryWebsite, to: originalWebsite, in: app) {
                    let rollback = app.buttons["brand-profile.save"]
                    if !rollback.isHittable { app.swipeUp() }
                    if rollback.waitForExistence(timeout: 8), rollback.isEnabled {
                        rollback.tap()
                        _ = waitForBrandProfileSave(in: app, timeout: 40)
                    }
                }
            }
            attachScreenshot(of: app, named: "Brand profile save status before rollback")
            XCTFail("Staging did not confirm the Brand profile save.")
            return
        }

        // Leave and re-enter the editor to force a fresh profile read from
        // Staging before restoring the fixture value.
        app.buttons["Back to Desk"].tap()
        XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Edit Brand profile"].waitForExistence(timeout: 10))
        app.buttons["Edit Brand profile"].tap()
        XCTAssertTrue(app.staticTexts["Company identity"].waitForExistence(timeout: 30))
        XCTAssertTrue(waitUntil(timeout: 20, condition: { (website.value as? String) == temporaryWebsite }),
                      "Reopening the editor must read back the saved Staging value.")

        guard replaceBrandWebsite(website, from: temporaryWebsite, to: originalWebsite, in: app) else {
            XCTFail("The saved QA value could not be restored in the Brand profile editor.")
            return
        }
        let restoreButton = app.buttons["brand-profile.save"]
        if !restoreButton.isHittable { app.swipeUp() }
        XCTAssertTrue(restoreButton.waitForExistence(timeout: 8) && restoreButton.isEnabled)
        restoreButton.tap()
        guard waitForBrandProfileSave(in: app, timeout: 40) else {
            XCTFail("Staging did not confirm restoration of the original synthetic Brand website.")
            return
        }

        app.buttons["Back to Desk"].tap()
        XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["Edit Brand profile"].waitForExistence(timeout: 10))
        app.buttons["Edit Brand profile"].tap()
        XCTAssertTrue(app.staticTexts["Company identity"].waitForExistence(timeout: 30))
        XCTAssertTrue(waitUntil(timeout: 20, condition: { (website.value as? String) == originalWebsite }),
                      "Reopening the editor must confirm the original Staging fixture value was restored.")
    }

    @MainActor
    func testPrepareBrandWorkEmailVerificationOnStaging() throws {
        guard let credentials = stagingQACredentials(),
              credentials.requestWorkEmailVerification == true,
              let workEmail = credentials.brandWorkEmail else {
            throw XCTSkip("Use the exact-Staging runner with an owner-controlled work email and explicit verification opt-in.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        if waitForAnyLabel(in: app, containing: ["Choose your role"], timeout: 12) != nil {
            throw XCTSkip("The Staging QA account has no assigned role; no setup state was changed.")
        }

        let reviewTitle = brandProfileReviewTitle(in: app)
        if !reviewTitle.waitForExistence(timeout: 8),
           app.staticTexts["Campaign plan"].exists {
            // The approved QA Brand is already at step 2 of saved setup. Go
            // back to its business details to update the controlled work
            // email, then resume the existing draft to Review.
            let backToBusiness = app.buttons["Back"]
            XCTAssertTrue(backToBusiness.waitForExistence(timeout: 5))
            backToBusiness.tap()
        }

        guard reviewTitle.exists || app.textFields["brand-business-work-email"].waitForExistence(timeout: 8) else {
            if app.buttons["Desk"].exists {
                let reason = "The Brand workspace is already available. Rerun the read-only route tour instead."
                recordBrandSetupPrerequisite(reason)
                throw XCTSkip(reason)
            }
            attachScreenshot(of: app, named: "Brand email verification - current setup gate")
            let reason = "The Staging Brand account is not at profile review or business details; no email was sent."
            recordBrandSetupPrerequisite(reason)
            throw XCTSkip(reason)
        }

        let exactWorkEmail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", workEmail))
            .firstMatch
        if !exactWorkEmail.exists {
            let businessEmail = app.textFields["brand-business-work-email"]
            if !businessEmail.exists {
                let editBusiness = app.buttons.matching(identifier: "Edit").firstMatch
                XCTAssertTrue(editBusiness.waitForExistence(timeout: 8), "Business profile edit should be available at review.")
                editBusiness.tap()
            }
            XCTAssertTrue(businessEmail.waitForExistence(timeout: 10))
            businessEmail.tap()
            let currentValue = businessEmail.value as? String ?? ""
            if currentValue.caseInsensitiveCompare(workEmail) != .orderedSame {
                if !currentValue.isEmpty && currentValue != "name@company.com" {
                    let clearEmail = app.buttons["brand-business-work-email-clear"]
                    guard clearEmail.waitForExistence(timeout: 4) else {
                        attachScreenshot(of: app, named: "Brand email verification - clear control unavailable")
                        XCTFail("The saved work email cannot be replaced through the field's accessible clear control.")
                        return
                    }
                    clearEmail.tap()
                    let didClear = waitUntil(timeout: 4) {
                        let value = businessEmail.value as? String ?? ""
                        return value.isEmpty || value == "name@company.com"
                    }
                    guard didClear else {
                        attachScreenshot(of: app, named: "Brand email verification - work email clear result")
                        XCTFail("The saved work email could not be cleared for a safe replacement.")
                        return
                    }
                }
                businessEmail.typeText(workEmail)
            }
            guard (businessEmail.value as? String)?.caseInsensitiveCompare(workEmail) == .orderedSame else {
                attachScreenshot(of: app, named: "Brand email verification - work email entry result")
                XCTFail("The controlled work-email address did not replace the saved draft value.")
                return
            }
            let keyboardDone = app.buttons["brand-business-keyboard-done"]
            if keyboardDone.exists { keyboardDone.tap() }
            let continueButton = app.buttons["Continue"].firstMatch
            XCTAssertTrue(continueButton.waitForExistence(timeout: 8))
            continueButton.tap()
            let returnedToReview = reviewTitle.waitForExistence(timeout: 3)
            if !returnedToReview && app.staticTexts["Campaign plan"].waitForExistence(timeout: 8) {
                let continueToReview = app.buttons["Continue to review"]
                XCTAssertTrue(continueToReview.waitForExistence(timeout: 8))
                continueToReview.tap()
            }
            let reachedReview = reviewTitle.waitForExistence(timeout: 30)
            if !reachedReview {
                let saveError = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label CONTAINS[c] %@", "couldn’t save this step")
                ).firstMatch
                attachScreenshot(of: app, named: "Brand email verification - work email save result")
                XCTFail(saveError.exists
                        ? "The Brand work email did not save: \(saveError.label)"
                        : "The saved work email did not return to Brand profile review.")
                return
            }
        }

        let targetEmailRow = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", workEmail))
            .firstMatch
        XCTAssertTrue(
            targetEmailRow.waitForExistence(timeout: 8),
            "Review must display the exact configured work email; no verification email will be sent otherwise."
        )
        let rowLabel = targetEmailRow.label.lowercased()
        if rowLabel.contains(", verified") && !rowLabel.contains("not verified") {
            attachScreenshot(of: app, named: "Brand email verification - already verified")
            return
        }

        let sendLink = app.buttons["Send verification link"]
        XCTAssertTrue(sendLink.waitForExistence(timeout: 8), "The Staging-only work-email verification action should be enabled.")
        sendLink.tap()
        let sent = waitForAnyLabel(in: app, containing: ["Verification link sent."], timeout: 25)
        guard sent != nil else {
            attachScreenshot(of: app, named: "Brand email verification - send result")
            XCTFail("Cosign did not confirm that the Staging work-email verification link was sent.")
            return
        }
        attachScreenshot(of: app, named: "Brand email verification - awaiting mailbox confirmation")
        XCTContext.runActivity(named: "Staging Brand work-email verification email sent") { _ in }
    }

    @MainActor
    func testAuthenticatedBrandRoutesAreReadOnly() throws {
        guard let credentials = stagingQACredentials() else {
            let reason = "Staging-only QA credentials are unavailable to the UI test runner. \(stagingQACredentialsUnavailableReason())"
            recordBrandRoutePrerequisite(reason)
            throw XCTSkip(reason)
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests"
        ]
        if ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility" {
            app.launchArguments.append("-cosign.accessibilitySizeForUITests")
        }
        app.launch()

        let introTitle = app.staticTexts["Creator partnerships"]
        XCTAssertTrue(introTitle.waitForExistence(timeout: 15), "The app should open its normal signed-out entry point.")
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10), "Email sign-in should be available for the Staging QA account.")
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        if waitForAnyLabel(in: app, containing: ["Choose your role"], timeout: 12) != nil {
            attachScreenshot(of: app, named: "Brand QA gate - role not assigned")
            let reason = "The Staging QA account has no assigned role. The onboarding gate was captured without choosing a role."
            recordBrandRoutePrerequisite(reason)
            throw XCTSkip(reason)
        }

        let pendingBrandReview = brandProfileReviewTitle(in: app)
        if pendingBrandReview.waitForExistence(timeout: 8) {
            let accountDataEntry = app.buttons["brand-onboarding-account-data-entry"]
            XCTAssertTrue(
                accountDataEntry.waitForExistence(timeout: 8),
                "Brand owners must be able to reach Account & data before work-email verification."
            )
            accountDataEntry.tap()
            XCTAssertTrue(
                app.navigationBars["Account and data"].waitForExistence(timeout: 10),
                "The Brand onboarding account entry should open Account & data."
            )
            XCTAssertTrue(
                app.staticTexts["Download a copy of your Cosign account data as a JSON file."]
                    .waitForExistence(timeout: 10),
                "The exact-Staging Account & data route should enable its data export controls."
            )
            attachScreenshot(of: app, named: "Account and data - Brand setup in progress")
            let dismissAccountData = app.buttons["brand-onboarding-account-data-dismiss"]
            XCTAssertTrue(dismissAccountData.waitForExistence(timeout: 5))
            dismissAccountData.tap()
            XCTAssertTrue(pendingBrandReview.waitForExistence(timeout: 8))
        }

        let brandWorkspaceHeader = app.staticTexts["Cosign QA Brand"]
        let profileAction = app.buttons["Edit Brand profile"]
        let reachedBrandDesk = waitUntil(timeout: 45) {
            brandWorkspaceHeader.exists && profileAction.exists && app.staticTexts["Desk"].exists
        }
        guard reachedBrandDesk else {
            attachScreenshot(of: app, named: "Brand QA gate - current authenticated state")
            if hasAnyLabel(in: app, containing: ["Review your profile", "Brand setup"]),
               hasAnyLabel(in: app, containing: ["Work-email verification is unavailable right now."]) {
                let reason = "The Staging Brand QA account is at final profile review because work-email verification is disabled in QA Preview. Enable Staging verification and verify a deliverable, owner-controlled work email before the Brand route tour. The tour did not edit the profile or send an email."
                recordBrandRoutePrerequisite(reason)
                throw XCTSkip(reason)
            }
            if hasAnyLabel(in: app, containing: ["Review your profile"]),
               hasAnyLabel(in: app, containing: ["Not verified"]) {
                let reason = "The Staging Brand QA account is saved at final profile review, but its work email is not verified. Verify a deliverable, owner-controlled work email before opening Brand workspace routes. The tour did not edit the profile or send a verification email."
                recordBrandRoutePrerequisite(reason)
                throw XCTSkip(reason)
            }
            if hasAnyLabel(in: app, containing: [
                "Review your profile", "Review profile", "Public profile",
                "No Brand workspace found", "We couldn’t load your setup",
                "Creator workspace:"
            ]) || app.buttons["Board"].exists {
                let reason = "The Staging QA account has not reached an authenticated Brand workspace. Complete the Brand profile and work-email verification, or use the confirmed Staging Brand account, before running this tour. No setup state was changed."
                recordBrandRoutePrerequisite(reason)
                throw XCTSkip(reason)
            }
            recordBrandRoutePrerequisite("The confirmed Staging QA account did not reach an authenticated Brand desk; the current state was captured.")
            XCTFail("The confirmed Staging QA account did not reach an authenticated Brand desk. The current state was captured.")
            return
        }

        attachScreenshot(of: app, named: "Brand desk")

        // Browse existing published/draft metadata only. Never open draft editors.
        try tapBrandDestination("Campaigns", in: app)
        XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 10))
        let campaignState = waitForAnyLabel(in: app, containing: [
            "Loading campaigns", "Campaigns couldn’t load", "No campaigns",
            "Published", "Drafts & checks", "Paused and past campaigns",
            "campaigns loaded", "campaign matches", "campaign matching"
        ], timeout: 30)
        XCTAssertNotNil(campaignState, "Campaigns should show a loading, empty, error, or populated state.")
        attachScreenshot(of: app, named: "Brand campaigns - \(campaignState ?? "state unavailable")")

        // Applicant review is read-only until a Brand explicitly chooses a decision.
        let reviewAction = firstButton(in: app, whoseLabelBeginsWith: [
            "Review applications for", "View applications for"
        ])
        if reviewAction.exists {
            reviewAction.tap()
            let applicationCount = app.staticTexts.matching(
                NSPredicate(format: "label MATCHES %@", "^[0-9]+ (application|applications|shown)$")
            ).firstMatch
            let emptyApplicationState = app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "No applications")
            ).firstMatch
            let loadError = app.staticTexts.matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@ OR label CONTAINS[c] %@",
                    "couldn’t load", "access unavailable", "Sign in to continue"
                )
            ).firstMatch
            let settled = waitUntil(timeout: 45, condition: {
                applicationCount.exists || emptyApplicationState.exists || loadError.exists
            })
            guard settled else {
                attachScreenshot(of: app, named: "Brand applicants remained loading")
                XCTFail("Applicant review must finish loading into results, an empty state, or a visible error.")
                return
            }
            guard !loadError.exists else {
                attachScreenshot(of: app, named: "Brand applicant route returned a load error")
                XCTFail("The applicant route opened but did not load authorized Staging data.")
                return
            }
            let applicantState = applicationCount.exists
                ? applicationCount.label
                : emptyApplicationState.label
            XCTAssertFalse(
                app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", "Loading applicants"))
                    .firstMatch.exists,
                "A spinner is not a successful applicant-route result."
            )
            attachScreenshot(of: app, named: "Brand applicants - \(applicantState)")
            let backToCampaigns = app.buttons["brand-applicants.back"]
            XCTAssertTrue(
                backToCampaigns.waitForExistence(timeout: 10),
                "Applicant review must provide a visible way back to the campaign list."
            )
            backToCampaigns.tap()
            XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 10))
        } else {
            XCTContext.runActivity(named: "Applicant route not available: no published campaign") { _ in
                attachScreenshot(of: app, named: "Brand applicants - no published campaign available")
            }
        }

        try tapBrandDestination("Creators", in: app)
        XCTAssertTrue(app.staticTexts["Creators"].waitForExistence(timeout: 15))
        let creatorState = waitForAnyLabel(in: app, containing: [
            "Loading creator profiles", "Creator profiles couldn’t load",
            "No creators found", "No published creator profiles",
            "creator profiles shown", "profiles"
        ], timeout: 30)
        XCTAssertNotNil(creatorState, "Creator discovery should show a loading, empty, error, or populated state.")
        attachScreenshot(of: app, named: "Brand creator discovery - \(creatorState ?? "state unavailable")")

        try tapBrandDestination("Inbox", in: app)
        XCTAssertTrue(app.staticTexts["Inbox"].waitForExistence(timeout: 10))
        let inboxState = waitForAnyLabel(in: app, containing: [
            "Loading conversations", "Inbox couldn’t load", "Inbox access is no longer available",
            "No conversations yet", "No private conversations", "Loading campaign rooms",
            "TikTok Shop", "UGC", "Meta Ads", "private conversation", "campaign room"
        ], timeout: 30)
        XCTAssertNotNil(inboxState, "Inbox should show a loading, empty, error, or populated state.")
        attachScreenshot(of: app, named: "Brand inbox - \(inboxState ?? "state unavailable")")

        // Return to Desk and inspect the profile without typing or saving.
        try tapBrandDestination("Desk", in: app)
        XCTAssertTrue(app.staticTexts["Desk"].waitForExistence(timeout: 10))
        let editProfile = app.buttons["Edit Brand profile"]
        XCTAssertTrue(editProfile.waitForExistence(timeout: 10))
        editProfile.tap()
        XCTAssertTrue(app.staticTexts["Profile"].waitForExistence(timeout: 12))
        XCTAssertTrue(
            app.staticTexts["Company identity"].waitForExistence(timeout: 30),
            "A completed Brand workspace should load its editable profile details."
        )
        XCTAssertFalse(
            app.staticTexts["Brand profile unavailable"].exists,
            "The Brand profile editor must receive the profile ID, not the workspace ID."
        )
        attachScreenshot(of: app, named: "Brand profile - company identity loaded")
        XCTAssertFalse(app.buttons["brand-profile.save"].isHittable,
                       "The tour must not enable or tap profile saving; the form remains untouched.")
    }

    @MainActor
    func testCompleteVerifiedBrandSetupOnStaging() throws {
        guard let credentials = stagingQACredentials(),
              let workEmail = credentials.brandWorkEmail,
              workEmail.lowercased().hasSuffix("@join-cosign.com") else {
            throw XCTSkip("Use the exact-Staging runner with the owner-controlled Brand work email.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        if waitForAnyLabel(in: app, containing: ["Choose your role"], timeout: 12) != nil {
            throw XCTSkip("The Staging QA account has no assigned role; setup was not changed.")
        }

        if app.staticTexts["Desk"].waitForExistence(timeout: 8) {
            attachScreenshot(of: app, named: "Brand setup already complete")
            return
        }

        let reviewTitle = brandProfileReviewTitle(in: app)
        guard reviewTitle.waitForExistence(timeout: 20) else {
            attachScreenshot(of: app, named: "Brand setup completion - profile review unavailable")
            throw XCTSkip("The Staging Brand is not at final profile review; setup was not changed.")
        }

        let exactWorkEmail = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", workEmail))
            .firstMatch
        XCTAssertTrue(exactWorkEmail.waitForExistence(timeout: 10),
                      "The final review must show the exact owner-controlled QA work email.")
        let verifiedLabel = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label ==[c] %@", "Verified"))
            .firstMatch
        XCTAssertTrue(verifiedLabel.waitForExistence(timeout: 10),
                      "Final Brand setup must remain closed until the work email is verified.")

        let finishSetup = app.buttons["Finish setup"]
        XCTAssertTrue(finishSetup.waitForExistence(timeout: 8))
        XCTAssertTrue(finishSetup.isEnabled, "The verified Staging Brand setup should be finishable.")
        finishSetup.tap()

        let reachedDesk = waitUntil(timeout: 40) {
            app.staticTexts["Desk"].exists && app.staticTexts["Cosign QA Brand"].exists
        }
        guard reachedDesk else {
            attachScreenshot(of: app, named: "Brand setup completion - result")
            XCTFail("Finishing the verified Staging Brand profile did not open its workspace.")
            return
        }
        attachScreenshot(of: app, named: "Brand workspace after verified setup")
    }

    @MainActor
    func testBrandPublicUGCWorkflowCampaignOnStaging() throws {
        guard let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("The public campaign write path requires the synthetic Staging Brand account.")
        }

        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let activeFixtureTitle = "QA: Public UGC Application Workflow 2026-11-12"
        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
                      "The synthetic Brand must reach its Staging workspace before creating a QA brief.")
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 5) {
            savePasswordPromptDismissal.tap()
        }
        try tapBrandDestination("Campaigns", in: app)
        XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 15))

        // A rerun may reuse the already-published fixture, but must never
        // create duplicate public campaigns or silently edit another brief.
        // A campaign with a pending applicant is labeled "Review applications";
        // otherwise the action is labeled "View applications".
        let existingPublishedReviewRoute = app.buttons["Review applications for \(campaignTitle)"]
        let existingPublishedViewRoute = app.buttons["View applications for \(campaignTitle)"]
        if existingPublishedReviewRoute.waitForExistence(timeout: 3)
            || existingPublishedViewRoute.waitForExistence(timeout: 3) {
            XCTAssertTrue(app.staticTexts[campaignTitle].exists)
            XCTAssertTrue(app.otherElements["Status: Published"].exists,
                          "The reusable public UGC fixture must already be published.")
            attachScreenshot(of: app, named: "Existing public UGC workflow campaign in Staging")
            return
        }

        // Keep one reusable public UGC listing at a time. Close only the exact
        // prior synthetic fixture, and only after the app exposes the server-
        // guarded action (which is absent while applications need review).
        let manageActiveFixture = app.buttons["Manage campaign \(activeFixtureTitle)"]
        if manageActiveFixture.waitForExistence(timeout: 3) {
            manageActiveFixture.tap()
            let closeActiveFixture = app.buttons["Close listing for \(activeFixtureTitle)"]
            guard closeActiveFixture.waitForExistence(timeout: 5) else {
                attachScreenshot(of: app, named: "Prior UGC listing cannot be closed safely")
                XCTFail("Close only the exact synthetic listing after pending applications are resolved.")
                return
            }
            closeActiveFixture.tap()
            let confirmClose = app.buttons["Close listing"]
            XCTAssertTrue(confirmClose.waitForExistence(timeout: 8),
                          "The app should explain the effect before the synthetic listing closes.")
            confirmClose.tap()
            XCTAssertFalse(closeActiveFixture.waitForExistence(timeout: 10),
                           "After closure, the prior fixture must no longer offer an active close action.")
        }
        let sectionPicker = app.buttons["brand.campaign-editor.section-picker"]
        let existingDraftEdit = app.buttons["Continue editing for \(campaignTitle)"]
        if existingDraftEdit.waitForExistence(timeout: 3) {
            let campaignsScrollView = app.scrollViews.firstMatch
            XCTAssertTrue(campaignsScrollView.waitForExistence(timeout: 5),
                          "The Brand campaign list should expose its scroll container.")
            for _ in 0..<5 where !existingDraftEdit.isHittable {
                campaignsScrollView.swipeUp()
            }
            guard existingDraftEdit.isHittable && existingDraftEdit.isEnabled else {
                XCTFail("The existing Staging QA draft edit action must be visible and enabled before opening it.")
                return
            }
            existingDraftEdit.tap()
            guard sectionPicker.waitForExistence(timeout: 20) else {
                attachScreenshot(of: app, named: "Existing QA draft did not open in the campaign editor")
                XCTFail("Opening the existing QA draft should show the native campaign editor.")
                return
            }
            chooseCampaignEditorSection("Review", picker: sectionPicker, in: app)
        } else {
            guard !app.staticTexts[campaignTitle].exists else {
                XCTFail("The fixed QA title exists without a published or draft action; stop instead of creating a duplicate fixture.")
                return
            }

            let createMenu = app.buttons["brand.campaigns.create-menu"]
            XCTAssertTrue(createMenu.waitForExistence(timeout: 12))
            createMenu.tap()
            let publicCampaignMenu = app.buttons["Public campaign"]
            XCTAssertTrue(publicCampaignMenu.waitForExistence(timeout: 8))
            publicCampaignMenu.tap()
            let ugcDraft = app.buttons["UGC draft"]
            XCTAssertTrue(ugcDraft.waitForExistence(timeout: 8))
            ugcDraft.tap()
            XCTAssertTrue(sectionPicker.waitForExistence(timeout: 20),
                          "Creating a public UGC draft should open the native campaign editor.")

            let titleField = app.textFields["Campaign name, required"]
            XCTAssertTrue(titleField.waitForExistence(timeout: 10))
            titleField.tap()
            titleField.typeText(campaignTitle)
            dismissCampaignEditorKeyboard(in: app)

            let briefField = app.textViews["Campaign brief, required"]
            XCTAssertTrue(briefField.waitForExistence(timeout: 8))
            briefField.tap()
            briefField.typeText("Create one short-form skincare video and a caption for a synthetic Staging workflow check.")
            dismissCampaignEditorKeyboard(in: app)

            chooseCampaignEditorSection("Production", picker: sectionPicker, in: app)
            let postingModel = app.textFields["Posting model, required"]
            XCTAssertTrue(postingModel.waitForExistence(timeout: 8))
            postingModel.tap()
            postingModel.typeText("Creator delivers content without posting")
            dismissCampaignEditorKeyboard(in: app)

            let creatorAccountPicker = app.buttons["brand.campaign-editor.creator-account-setup"]
            XCTAssertTrue(creatorAccountPicker.waitForExistence(timeout: 8))
            creatorAccountPicker.tap()
            let newAccountChoice = app.buttons["Creator makes a new account"]
            XCTAssertTrue(newAccountChoice.waitForExistence(timeout: 5))
            newAccountChoice.tap()

            let usageTerms = app.textViews["Usage terms, required"]
            XCTAssertTrue(usageTerms.waitForExistence(timeout: 8))
            usageTerms.tap()
            usageTerms.typeText("Staging-only usage: the Brand may review the submitted work in Cosign. No external publishing or paid usage is authorized.")
            dismissCampaignEditorKeyboard(in: app)

            chooseCampaignEditorSection("Pay & deliverables", picker: sectionPicker, in: app)
            let payout = app.textFields["Flat payout"]
            XCTAssertTrue(payout.waitForExistence(timeout: 8))
            payout.tap()
            payout.typeText("125")
            dismissCampaignEditorKeyboard(in: app)
            let deliverables = app.textViews["Deliverables overview, required"]
            XCTAssertTrue(deliverables.waitForExistence(timeout: 8))
            deliverables.tap()
            deliverables.typeText("One short-form video concept and one caption. Staging fixture only; no payment is enabled.")
            dismissCampaignEditorKeyboard(in: app)

            chooseCampaignEditorSection("Review", picker: sectionPicker, in: app)
            let saveDraft = app.buttons["Save draft"]
            XCTAssertTrue(saveDraft.waitForExistence(timeout: 8),
                          "The completed QA brief should offer an explicit draft save before publication.")
            saveDraft.tap()
        }

        let preview = app.buttons["Preview campaign"]
        XCTAssertTrue(preview.waitForExistence(timeout: 35),
                      "Saving the complete UGC brief should enable its publication review.")
        if !preview.isHittable { app.swipeUp() }
        preview.tap()
        let publish = app.buttons["Publish"]
        XCTAssertTrue(publish.waitForExistence(timeout: 8),
                      "The Brand must review terms before the first public listing is published.")
        let reviewScrollView = app.scrollViews.firstMatch
        for _ in 0..<5 {
            let visibleScrollFrame = reviewScrollView.frame.insetBy(dx: 2, dy: 2)
            if publish.isHittable && visibleScrollFrame.contains(publish.frame) { break }
            reviewScrollView.swipeUp()
        }
        XCTAssertTrue(publish.isHittable,
                      "The final Publish action must be visible above the fixed editor footer before tapping it.")
        XCTAssertTrue(reviewScrollView.frame.insetBy(dx: 2, dy: 2).contains(publish.frame),
                      "The entire Publish control must be inside the scroll view, clear of the sticky Back footer.")
        XCTAssertTrue(publish.isEnabled,
                      "The saved, ready Staging campaign should enable its final Publish action.")
        publish.tap()

        let publishedMessage = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Applications are open")
        ).firstMatch
        XCTAssertTrue(publishedMessage.waitForExistence(timeout: 40),
                      "Staging should confirm that this public campaign is live with application intake open.")
        attachScreenshot(of: app, named: "Public UGC workflow campaign published in Staging")
    }

    @MainActor
    func testBrandCanSendAcceptedPublicUGCDealMessageOnStaging() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE"] == "YES",
              let credentials = stagingQACredentials(),
              credentials.sendAcceptedPublicUGCDealMessage == true,
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the exact-Staging runner with the one-shot synthetic Brand message opt-in.")
        }

        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let creatorDisplayName = "Cosign QA Creator"
        let qaMessageBody = "Cosign Staging QA: Brand-to-Creator deep-link recheck 2026-11-18"
        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
                      "The synthetic Brand must reach its Staging workspace before opening the accepted deal.")
        try tapBrandDestination("Inbox", in: app)
        XCTAssertTrue(app.staticTexts["Inbox"].waitForExistence(timeout: 15))
        let conversation = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@",
                creatorDisplayName,
                campaignTitle
            )
        ).firstMatch
        guard conversation.waitForExistence(timeout: 30) else {
            attachScreenshot(of: app, named: "Brand inbox missing the accepted QA deal")
            XCTFail("The Brand inbox must contain the exact application-created Creator deal.")
            return
        }
        conversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 15))
        let conversationCampaign = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", campaignTitle)
        ).firstMatch
        XCTAssertTrue(conversationCampaign.waitForExistence(timeout: 15),
                      "The conversation must remain scoped to the accepted QA campaign.")

        let existingMessage = app.staticTexts[qaMessageBody]
        if !existingMessage.waitForExistence(timeout: 5) {
            let messageField = app.textFields["Message"]
            XCTAssertTrue(messageField.waitForExistence(timeout: 20),
                          "The accepted deal should expose its private message composer.")
            let currentDraft = messageField.value as? String ?? ""
            guard currentDraft.isEmpty || currentDraft == "Message" else {
                throw XCTSkip("A local Brand message draft already exists; leaving it unchanged.")
            }
            messageField.tap()
            messageField.typeText(qaMessageBody)
            let sendMessage = app.buttons["Send message"]
            XCTAssertTrue(sendMessage.waitForExistence(timeout: 5))
            XCTAssertTrue(sendMessage.isEnabled,
                          "A non-empty Brand draft should enable sending in the accepted deal conversation.")
            sendMessage.tap()
            let sentNotice = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Message sent")
            ).firstMatch
            XCTAssertTrue(sentNotice.waitForExistence(timeout: 20),
                          "The Brand send should be confirmed only after Staging history readback.")
        }
        XCTAssertTrue(existingMessage.waitForExistence(timeout: 20),
                      "The exact QA message should appear in the Brand conversation history.")

        let backToInbox = app.buttons["BackButton"]
        XCTAssertTrue(backToInbox.waitForExistence(timeout: 10),
                      "Return to the Brand inbox through the conversation’s accessible Back control.")
        backToInbox.tap()
        XCTAssertTrue(app.staticTexts["Inbox"].waitForExistence(timeout: 10))
        XCTAssertTrue(conversation.waitForExistence(timeout: 20))
        conversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[qaMessageBody].waitForExistence(timeout: 20),
                      "Reopening the private conversation must read the sent message from Staging history.")
        attachScreenshot(of: app, named: "Brand sent message in accepted public UGC deal")
    }

    @MainActor
    func testBrandCanReviewAcceptedContractDraftOnStaging() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT"] == "YES",
              let credentials = stagingQACredentials(),
              credentials.reviewAcceptedContractDraft == true,
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the exact-Staging runner with the read-only synthetic contract-draft route opt-in.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
                      "The synthetic Brand must reach its Staging workspace before reviewing contract terms.")
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("Dismiss the system credential prompt before opening the Staging contract draft.")
            return
        }
        try tapBrandDestination("Contracts", in: app)
        XCTAssertTrue(app.staticTexts["Contracts"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Accepted work"].waitForExistence(timeout: 30),
                      "The contract list must finish loading before its draft route is inspected.")

        let billing = app.buttons["Billing & plan"]
        XCTAssertTrue(billing.waitForExistence(timeout: 10))
        billing.tap()
        XCTAssertTrue(app.staticTexts["Billing"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Business verification"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Not started"].waitForExistence(timeout: 15),
                      "Billing must display the synthetic workspace’s current server verification status.")
        XCTAssertFalse(app.buttons["billing.business-verification.start"].exists,
                       "The read-only Staging run keeps the Persona provider action off.")
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.staticTexts["Not started"].waitForExistence(timeout: 15),
                      "Returning to Billing must retain the server-confirmed verification gate.")
        XCTAssertFalse(app.buttons["billing.business-verification.start"].exists)
        attachScreenshot(of: app, named: "Read-only Staging Billing after foreground refresh")
        let closeBilling = app.buttons["Close billing"]
        XCTAssertTrue(closeBilling.waitForExistence(timeout: 10))
        closeBilling.tap()
        XCTAssertTrue(app.staticTexts["Contracts"].waitForExistence(timeout: 15))

        let reviewDraft = app.buttons["brand.contract.review-draft.cbf1952b-bb8a-4612-be76-3491d365fad4"]
        guard reviewDraft.waitForExistence(timeout: 30) else {
            attachScreenshot(of: app, named: "Brand contract list missing the accepted QA draft")
            XCTFail("The accepted synthetic QA deal should expose its private unsigned draft for review.")
            return
        }
        reviewDraft.tap()

        XCTAssertTrue(app.navigationBars["Contract draft"].waitForExistence(timeout: 15),
                      "Reviewing an accepted deal should open its private draft editor.")
        XCTAssertTrue(app.staticTexts["QA: Installment and Deliverable Workflow (Meta Ads) 2026-11-27"].exists,
                      "The exact synthetic installment draft must be selected.")
        XCTAssertTrue(app.staticTexts["Accepted campaign terms"].waitForExistence(timeout: 30),
                      "The contract editor must show the campaign terms that both sides accepted.")
        XCTAssertTrue(app.staticTexts["Draft terms"].exists,
                      "The private draft section should be distinct from the accepted campaign scope.")
        XCTAssertTrue(app.staticTexts["Payment schedule"].exists,
                      "The Brand must be able to review the schedule before sending an agreement.")
        XCTAssertTrue(app.staticTexts["You can edit the payment schedule, its installments, and additional notes."].exists,
                      "The editor should describe the available draft inputs alongside the accepted campaign terms.")
        XCTAssertTrue(app.staticTexts["Payment plan"].waitForExistence(timeout: 15))
        for (number, dueDate, work) in [
            (1, "Nov 27, 2026", "QA product demo video"),
            (2, "Dec 4, 2026", "QA campaign caption"),
        ] {
            let amount = app.textFields["Amount for payment \(number)"]
            XCTAssertTrue(amount.waitForExistence(timeout: 10))
            XCTAssertTrue(amount.isEnabled,
                          "The Brand should be able to edit this draft installment while legal approval is pending.")
            let amountValue = (amount.value as? String).flatMap {
                Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX"))
            }
            XCTAssertEqual(amountValue, Decimal(string: "62.50"))
            XCTAssertTrue(app.staticTexts[dueDate].exists)
            let workMenu = app.descendants(matching: .any)["Work assigned to payment \(number)"]
            XCTAssertTrue(workMenu.exists)
            XCTAssertEqual(workMenu.value as? String, work)
        }
        let availability = app.descendants(matching: .any)["brand.contract.send-availability"]
        guard availability.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Brand contract draft missing send availability")
            XCTFail("The draft editor should explain why sending is unavailable.")
            return
        }
        let availabilityLabel = availability.label.lowercased()
        XCTAssertTrue(availabilityLabel.contains("counsel must approve"),
                      "The signing policy must explain the pending legal gate for the Staging fixture.")
        XCTAssertTrue(app.buttons["Sign and send to Creator"].exists)
        XCTAssertFalse(app.buttons["Sign and send to Creator"].isEnabled,
                       "The exact unsigned Staging draft must not be sendable before approval.")
        XCTAssertFalse(app.buttons["deal.contract.signed-copy.prepare"].exists,
                       "The unsigned draft must not offer a signed PDF download.")
        XCTAssertFalse(app.buttons["deal.contract.signed-copy.share"].exists,
                       "The unsigned draft must not offer a signed PDF share sheet.")
        if availabilityLabel.contains("no pinned deliverables") {
            XCTAssertTrue(availabilityLabel.contains("payment plan"),
                          "An invalid payment plan must be named as a blocker.")
        }
        XCTAssertTrue(app.buttons["Done"].exists,
                      "The read-only route must have a clear exit without saving or sending the draft.")
        attachScreenshot(of: app, named: "Brand reviewed accepted contract draft without changes")
    }

    @MainActor
    func testBrandAcceptsExistingPublicUGCApplicationOnStaging() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION"] == "YES",
              let credentials = stagingQACredentials(),
              credentials.acceptPublicUGCApplication == true,
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the exact-Staging runner with the one-shot synthetic application acceptance opt-in.")
        }

        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let creatorHandle = "@cosign-qa-creator-20261020"
        let creatorDisplayName = "Cosign QA Creator"
        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
                      "The synthetic Brand must reach its Staging workspace before reviewing the QA application.")
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 5) {
            savePasswordPromptDismissal.tap()
        }
        try tapBrandDestination("Campaigns", in: app)
        XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 15))

        let reviewRoute = app.buttons["Review applications for \(campaignTitle)"]
        let viewRoute = app.buttons["View applications for \(campaignTitle)"]
        guard waitUntil(timeout: 20, condition: { reviewRoute.exists || viewRoute.exists }) else {
            attachScreenshot(of: app, named: "Public UGC application acceptance - fixture route unavailable")
            XCTFail("The exact public Staging campaign must already exist; application acceptance will not create fixtures.")
            return
        }
        XCTAssertTrue(app.staticTexts[campaignTitle].exists,
                      "Only the explicitly named synthetic UGC campaign may be reviewed.")
        XCTAssertTrue(app.otherElements["Status: Published"].exists,
                      "The target Staging campaign must remain published before accepting its applicant.")
        if reviewRoute.exists {
            reviewRoute.tap()
        } else {
            viewRoute.tap()
        }

        let pendingApplicant = app.buttons["Review application from \(creatorDisplayName)"]
        let existingApplicant = app.buttons["View application from \(creatorDisplayName)"]
        guard waitUntil(timeout: 30, condition: { pendingApplicant.exists || existingApplicant.exists }) else {
            attachScreenshot(of: app, named: "Public UGC application acceptance - exact QA applicant unavailable")
            XCTFail("The target campaign must contain the exact synthetic QA Creator application before acceptance.")
            return
        }

        if existingApplicant.exists {
            // A prior successful one-shot run leaves the application accepted.
            // Verify that state and exit without retrying or creating another deal.
            existingApplicant.tap()
            XCTAssertTrue(app.staticTexts[creatorHandle].waitForExistence(timeout: 12),
                          "The accepted fixture must resolve to the exact synthetic Creator handle.")
            XCTAssertTrue(labelContaining("Accepted", in: app).waitForExistence(timeout: 10),
                          "A rerun must recognize the existing accepted state without another decision write.")
            attachScreenshot(of: app, named: "Public UGC QA application already accepted in Staging")
            return
        }

        pendingApplicant.tap()
        XCTAssertTrue(app.staticTexts[creatorHandle].waitForExistence(timeout: 12),
                      "Before accepting, verify the applicant is the exact synthetic QA Creator.")
        let disclosure = app.staticTexts["Creates a deal with draft terms. No contract is sent."]
        if !disclosure.exists {
            let accept = app.buttons["Accept"]
            XCTAssertTrue(accept.waitForExistence(timeout: 10),
                          "The submitted synthetic application should offer a separate Accept confirmation.")
            accept.tap()
        }
        XCTAssertTrue(disclosure.waitForExistence(timeout: 8),
                      "The explicit no-contract-sent disclosure must be visible before accepting.")
        let confirm = app.buttons["Confirm accepting this application"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 8))
        confirm.tap()

        let acceptedCampaignTerms = app.staticTexts["Accepted campaign terms"]
        let draftTerms = app.staticTexts["Draft terms"]
        guard acceptedCampaignTerms.waitForExistence(timeout: 45),
              draftTerms.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Public UGC QA application acceptance - draft handoff result")
            XCTFail("Accepting the QA application should open its persisted draft terms without sending a contract.")
            return
        }
        attachScreenshot(of: app, named: "Public UGC QA application accepted - unsigned draft terms")
        XCTContext.runActivity(named: "Staging application accepted; draft contract opened, no contract sent") { _ in }
    }

    @MainActor
    private func chooseCampaignEditorSection(
        _ title: String, picker: XCUIElement, in app: XCUIApplication
    ) {
        dismissCampaignEditorKeyboard(in: app)
        if !picker.isHittable { app.swipeDown() }
        guard picker.waitForExistence(timeout: 6) else {
            XCTFail("Campaign editor section picker should be available before navigating to \(title).")
            return
        }
        picker.tap()
        let destination = app.buttons[title]
        guard destination.waitForExistence(timeout: 5) else {
            XCTFail("Campaign editor section should be available: \(title).")
            return
        }
        destination.tap()
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 6),
                      "Campaign editor should navigate to \(title).")
    }

    @MainActor
    private func dismissCampaignEditorKeyboard(in app: XCUIApplication) {
        let done = app.buttons["brand-campaign-editor-keyboard-done"]
        if done.exists && done.isHittable {
            done.tap()
            return
        }
        let keyboardDone = app.keyboards.buttons["Done"].firstMatch
        if keyboardDone.exists && keyboardDone.isHittable { keyboardDone.tap() }
    }

    @MainActor
    private func tapBrandDestination(_ title: String, in app: XCUIApplication,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
        let destination = app.buttons.matching(NSPredicate(format: "label == %@", title)).firstMatch
        guard destination.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Brand destination missing: \(title)")
            XCTFail("Missing Brand destination: \(title). UI: \(app.debugDescription)", file: file, line: line)
            return
        }
        guard destination.isHittable else {
            attachScreenshot(of: app, named: "Brand destination not reachable: \(title)")
            XCTFail("Brand destination is not reachable: \(title). UI: \(app.debugDescription)", file: file, line: line)
            return
        }
        destination.tap()
    }

    @MainActor
    private func firstButton(in app: XCUIApplication, whoseLabelBeginsWith prefixes: [String]) -> XCUIElement {
        let predicates = prefixes.map { NSPredicate(format: "label BEGINSWITH[c] %@", $0) }
        return app.buttons.matching(NSCompoundPredicate(orPredicateWithSubpredicates: predicates)).firstMatch
    }

    @MainActor
    private func labelContaining(_ value: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] %@", value))
            .firstMatch
    }

    @MainActor
    private func brandProfileReviewTitle(in app: XCUIApplication) -> XCUIElement {
        let selectors = [
            NSPredicate(format: "identifier == %@", "brand-onboarding-review-title"),
            NSPredicate(format: "label CONTAINS[c] %@", "Review your profile")
        ]
        return app.descendants(matching: .any)
            .matching(NSCompoundPredicate(orPredicateWithSubpredicates: selectors))
            .firstMatch
    }

    @MainActor
    private func waitForAnyLabel(in app: XCUIApplication, containing fragments: [String],
                                 timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for fragment in fragments where hasAnyLabel(in: app, containing: [fragment]) {
                return fragment
            }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return nil
    }

    @MainActor
    private func hasAnyLabel(in app: XCUIApplication, containing fragments: [String]) -> Bool {
        fragments.contains { fragment in
            app.descendants(matching: .any)
                .matching(NSPredicate(format: "label CONTAINS[c] %@", fragment))
                .firstMatch.exists
        }
    }

    @MainActor
    private func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        } while Date() < deadline
        return condition()
    }

    @MainActor
    private func replaceBrandWebsite(_ field: XCUIElement, from expected: String, to replacement: String,
                                     in app: XCUIApplication) -> Bool {
        guard field.waitForExistence(timeout: 5), (field.value as? String) == expected else { return false }
        field.tap()
        let clear = app.buttons["brand-profile.website-clear"]
        guard clear.waitForExistence(timeout: 5) else { return false }
        clear.tap()
        guard waitUntil(timeout: 5, condition: {
            let value = field.value as? String ?? ""
            return value.isEmpty || value == "https://"
        }) else { return false }
        field.tap()
        guard app.keyboards.firstMatch.waitForExistence(timeout: 5) else { return false }
        field.typeText(replacement)
        guard (field.value as? String) == replacement else { return false }
        let done = app.buttons["brand-profile.keyboard-done"]
        if done.exists { done.tap() }
        return true
    }

    @MainActor
    private func waitForBrandProfileSave(in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        waitUntil(timeout: timeout) {
            let saved = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Saved")
            ).firstMatch
            return saved.exists && !app.buttons["brand-profile.save"].exists
        }
    }

    @MainActor
    func testBrandCampaignCardsAreReadOnly() throws {
        guard let credentials = stagingQACredentials() else {
            throw XCTSkip("Staging QA credentials are unavailable to the Brand campaign visual route.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests"
        ]
        if ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility" {
            app.launchArguments.append("-cosign.accessibilitySizeForUITests")
        }
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        let brandWorkspaceHeader = app.staticTexts["Cosign QA Brand"]
        let reachedBrandDesk = waitUntil(timeout: 45) {
            brandWorkspaceHeader.exists && app.staticTexts["Desk"].exists
        }
        guard reachedBrandDesk else {
            attachScreenshot(of: app, named: "Brand campaign visual route - workspace unavailable")
            XCTFail("The authorized Staging Brand did not reach its workspace.")
            return
        }
        XCTAssertTrue(
            dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
            "The non-saving password-prompt dismissal must finish before workspace navigation."
        )

        let campaignsDestination = app.buttons.matching(
            NSPredicate(format: "label == %@", "Campaigns")
        ).firstMatch
        XCTAssertTrue(campaignsDestination.waitForExistence(timeout: 10))
        XCTAssertTrue(campaignsDestination.isHittable)
        attachScreenshot(of: app, named: "Brand Desk before campaigns tab switch")
        campaignsDestination.tap()
        Thread.sleep(forTimeInterval: 0.05)
        attachScreenshot(of: app, named: "Brand campaigns tab transition 50ms")
        Thread.sleep(forTimeInterval: 0.15)
        attachScreenshot(of: app, named: "Brand campaigns tab transition 200ms")
        Thread.sleep(forTimeInterval: 0.30)
        attachScreenshot(of: app, named: "Brand campaigns tab transition 500ms")
        XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 10))
        let campaignState = waitForAnyLabel(in: app, containing: [
            "Loading campaigns", "Campaigns couldn’t load", "No campaigns",
            "Published", "Drafts & checks", "Paused and past campaigns",
            "campaigns loaded", "campaign matches", "campaign matching"
        ], timeout: 30)
        XCTAssertNotNil(campaignState, "Campaigns should show a loading, empty, error, or populated state.")

        let createMenu = app.buttons["New campaign"]
        XCTAssertTrue(createMenu.waitForExistence(timeout: 5))
        XCTAssertEqual(createMenu.label, "New campaign")
        XCTAssertTrue(createMenu.isHittable)
        XCTAssertGreaterThan(
            createMenu.frame.height,
            90,
            "At accessibility sizes, the create control should grow to show the title on two intact lines."
        )

        let filterControl = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Filter campaigns by status")
        ).firstMatch
        let emptyState = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "No campaigns")
        ).firstMatch
        XCTAssertTrue(
            filterControl.waitForExistence(timeout: 5) || emptyState.exists,
            "The read-only visual route should show campaign controls or a settled empty state."
        )
        if ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility" {
            let brandDestinationGroups = app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", "Brand destinations")
            )
            XCTAssertEqual(
                brandDestinationGroups.count,
                1,
                "The workspace host should render one Brand dock when Campaigns is embedded."
            )
        }
        attachScreenshot(of: app, named: "Brand campaigns - read-only initial cards")

        guard filterControl.exists else { return }
        let campaignList = app.scrollViews.firstMatch
        XCTAssertTrue(campaignList.waitForExistence(timeout: 5))
        let applicationsAction = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "applications for")
        ).firstMatch
        for page in 1...3 {
            campaignList.swipeUp()
            Thread.sleep(forTimeInterval: 0.5)
            attachScreenshot(of: app, named: "Brand campaigns - read-only scroll \(page)")
            if page == 2, applicationsAction.exists {
                let actionFitsCampaignViewport = {
                    let actionFrame = applicationsAction.frame
                    let viewportFrame = campaignList.frame
                    return actionFrame.minX >= viewportFrame.minX
                        && actionFrame.maxX <= viewportFrame.maxX
                        && actionFrame.minY >= viewportFrame.minY
                        && actionFrame.maxY <= viewportFrame.maxY
                }
                let dockGroups = app.descendants(matching: .any).matching(
                    NSPredicate(format: "label == %@", "Brand destinations")
                )
                let rootDock = dockGroups.firstMatch
                let start = campaignList.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: 0.62)
                )
                let end = campaignList.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: 0.50)
                )
                XCTAssertLessThan(start.screenPoint.y, rootDock.frame.minY)
                XCTAssertLessThan(end.screenPoint.y, rootDock.frame.minY)
                start.press(forDuration: 0.05, thenDragTo: end)
                Thread.sleep(forTimeInterval: 0.5)
                let targetLabel = applicationsAction.label
                XCTAssertTrue(
                    targetLabel.localizedCaseInsensitiveContains("View applications for")
                        || targetLabel.localizedCaseInsensitiveContains("Review applications for"),
                    "The visible target must be the campaign’s applications action, not another card control."
                )
                XCTAssertEqual(dockGroups.count, 1, "The workspace host should render one Brand dock.")
                XCTAssertTrue(
                    applicationsAction.isHittable,
                    "The target applications action should remain reachable above the single workspace dock."
                )
                XCTAssertTrue(
                    actionFitsCampaignViewport(),
                    "The full applications action should fit inside the visible Campaigns scroll viewport."
                )
                XCTAssertLessThanOrEqual(
                    applicationsAction.frame.maxY,
                    rootDock.frame.minY,
                    "The application action should sit fully above the workspace dock."
                )
                let actionCenterY = applicationsAction.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
                ).screenPoint.y
                XCTAssertLessThan(
                    actionCenterY,
                    rootDock.frame.minY,
                    "The target action’s hit center should remain above the workspace dock."
                )
                attachScreenshot(of: app, named: "Brand campaigns - target applications action visible")
            }
        }
        XCTAssertTrue(filterControl.exists, "Scrolling the campaign cards must not remove their filter control.")
    }

    @MainActor
    func testBrandAcceptedApplicantProfileIsReadOnlyAtAccessibilitySize() throws {
        try verifyBrandAcceptedApplicantProfile(checkPaymentRecords: false)
    }

    @MainActor
    func testBrandReadsUnsignedDealPaymentRecordsOnStaging() throws {
        try verifyBrandAcceptedApplicantProfile(checkPaymentRecords: true)
    }

    @MainActor
    private func verifyBrandAcceptedApplicantProfile(checkPaymentRecords: Bool) throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility",
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test"),
              credentials.acceptPublicUGCApplication != true,
              credentials.sendAcceptedPublicUGCDealMessage != true,
              credentials.reviewAcceptedContractDraft != true else {
            throw XCTSkip("Use the accessibility-size read-only runner with synthetic Staging credentials and all action flags off.")
        }
        let recordsOptedIn = ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS"] == "YES"
        guard checkPaymentRecords == recordsOptedIn else {
            throw XCTSkip("Use the matching isolated saved-deal route for Payment records.")
        }

        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let creatorDisplayName = "Cosign QA Creator"
        let creatorHandle = "@cosign-qa-creator-20261020"
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
            "-cosign.accessibilitySizeForUITests"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        let reachedBrandDesk = waitUntil(timeout: 45) {
            app.staticTexts["Cosign QA Brand"].exists && app.staticTexts["Desk"].exists
        }
        guard reachedBrandDesk else {
            attachScreenshot(of: app, named: "Brand applicant visual route - workspace unavailable")
            throw XCTSkip("The synthetic Brand workspace is unavailable; no application state was changed.")
        }
        XCTAssertTrue(
            dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
            "Dismiss only the system's non-saving password-prompt option before navigation."
        )

        try tapBrandDestination("Campaigns", in: app)
        XCTAssertTrue(app.staticTexts["Campaigns"].waitForExistence(timeout: 15))
        let campaignRoute = app.buttons["View applications for \(campaignTitle)"]
        let reviewRoute = app.buttons["Review applications for \(campaignTitle)"]
        guard waitUntil(timeout: 25, condition: { campaignRoute.exists || reviewRoute.exists }) else {
            attachScreenshot(of: app, named: "Brand applicant visual route - campaign unavailable")
            throw XCTSkip("The exact synthetic UGC campaign is unavailable; no application state was changed.")
        }
        (campaignRoute.exists ? campaignRoute : reviewRoute).tap()
        XCTAssertTrue(app.staticTexts["Applicants"].waitForExistence(timeout: 20))

        let applicantsScrollView = app.scrollViews.firstMatch
        XCTAssertTrue(applicantsScrollView.waitForExistence(timeout: 5))
        let firstStatus = app.buttons["To review"]
        for _ in 0..<6 where !firstStatus.isHittable {
            applicantsScrollView.swipeUp()
        }
        let acceptedFilter = app.buttons["Accepted"]
        let statusFilters = app.scrollViews["Application status"]
        for _ in 0..<5 where !acceptedFilter.isHittable {
            if statusFilters.exists && statusFilters.isHittable {
                statusFilters.swipeLeft()
            } else if let visibleStatus = ["To review", "All", "Submitted", "In review"]
                .map({ app.buttons[$0] }).first(where: \.isHittable) {
                visibleStatus.swipeLeft()
            } else {
                break
            }
        }
        guard acceptedFilter.isHittable else {
            attachScreenshot(of: app, named: "Brand Applicants - accepted filter offscreen")
            XCTFail("The Accepted status filter should be reachable at accessibility text size.")
            return
        }
        acceptedFilter.tap()

        let acceptedApplicant = app.buttons["View application from \(creatorDisplayName)"]
        for _ in 0..<8 where !acceptedApplicant.isHittable {
            applicantsScrollView.swipeUp()
            if waitUntil(timeout: 2, condition: { acceptedApplicant.isHittable }) { break }
        }
        guard waitUntil(timeout: 30, condition: { acceptedApplicant.exists }) else {
            attachScreenshot(of: app, named: "Brand applicant visual route - exact Creator row unavailable")
            throw XCTSkip("The exact synthetic Creator row is unavailable; no row was opened or changed.")
        }
        let applicantState = acceptedApplicant.value as? String ?? ""
        guard applicantState.localizedCaseInsensitiveContains("Accepted") else {
            attachScreenshot(of: app, named: "Brand applicant visual route - Creator is not already accepted")
            throw XCTSkip("The exact synthetic Creator is not already Accepted; the row was not opened or changed.")
        }
        guard acceptedApplicant.isHittable else {
            attachScreenshot(of: app, named: "Brand applicant visual route - Accepted Creator row below first viewport")
            XCTFail("Scroll the Applicants list to make the exact Accepted Creator row hittable before opening it.")
            return
        }
        attachScreenshot(of: app, named: "Brand applicants - exact existing Accepted Creator row")
        acceptedApplicant.tap()

        XCTAssertTrue(app.staticTexts[creatorHandle].waitForExistence(timeout: 12))
        XCTAssertTrue(labelContaining("Accepted", in: app).waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Pass"].exists, "Accepted applications must not expose a Pass action.")
        XCTAssertFalse(app.buttons["Accept"].exists, "Accepted applications must not expose an Accept action.")
        XCTAssertFalse(
            app.buttons["Mark application under review"].exists,
            "Accepted applications must not expose a review-state action."
        )
        attachScreenshot(of: app, named: "Brand accepted applicant profile - accessibility top")

        guard waitUntil(timeout: 8, condition: { app.staticTexts["UGC"].exists }) else {
            attachScreenshot(of: app, named: "Brand accepted applicant profile - unexpected campaign kind")
            throw XCTSkip("The exact Accepted applicant fixture is not a UGC campaign; UGC account terms do not apply.")
        }
        let pinnedUGCRequirements = app.descendants(matching: .any).matching(
            identifier: "brand.applicant.pinned-ugc-requirements"
        ).firstMatch
        XCTAssertTrue(
            pinnedUGCRequirements.waitForExistence(timeout: 12),
            "The UGC profile should load its account-requirements section for the applied brief version."
        )
        let creatorAccountRequirement = app.staticTexts["New Creator account"]
        XCTAssertTrue(
            creatorAccountRequirement.waitForExistence(timeout: 20),
            "The exact synthetic UGC v2 brief pins the New Creator account requirement."
        )

        let applicantProfileScroll = app.scrollViews.firstMatch
        XCTAssertTrue(applicantProfileScroll.waitForExistence(timeout: 5))
        for _ in 0..<5 where !creatorAccountRequirement.isHittable {
            applicantProfileScroll.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(pinnedUGCRequirements.isHittable,
                      "The loaded pinned UGC requirements should be reachable in the accepted profile.")
        XCTAssertTrue(creatorAccountRequirement.isHittable,
                      "The pinned Creator account value should be visible before capturing the requirements card.")
        let requirementText = pinnedUGCRequirements.descendants(matching: .staticText)
            .allElementsBoundByIndex.map(\.label)
        XCTAssertTrue(
            requirementText.contains { $0.localizedCaseInsensitiveContains("Creator account") },
            "A populated creator-account field should have its visible label."
        )
        XCTAssertTrue(requirementText.contains("New Creator account"))
        XCTAssertFalse(
            requirementText.contains { $0.localizedCaseInsensitiveContains("Minimum followers") || $0 == "1200" },
            "The pinned v2 brief has no follower minimum; the profile must not invent one."
        )
        XCTAssertFalse(
            requirementText.contains {
                $0.localizedCaseInsensitiveContains("Minimum account age") ||
                    $0.localizedCaseInsensitiveContains("month") ||
                    $0.localizedCaseInsensitiveContains("year")
            },
            "The pinned v2 brief has no account-age minimum; the profile must not invent one."
        )
        XCTAssertFalse(
            requirementText.contains {
                $0.localizedCaseInsensitiveContains("Required account pairs") ||
                    $0.localizedCaseInsensitiveContains("verified accounts")
            },
            "The pinned v2 brief requires no account pairs; the profile must not invent any."
        )
        attachScreenshot(of: app, named: "Brand accepted UGC applicant - pinned account requirements")

        let savedDeal = app.buttons["brand.applicant.open-saved-deal"]
        XCTAssertTrue(savedDeal.waitForExistence(timeout: 15),
                      "A fresh device should offer the accepted application's saved deal.")
        for _ in 0..<8 where !savedDeal.isHittable {
            applicantProfileScroll.swipeUp()
            if waitUntil(timeout: 2, condition: { savedDeal.isHittable }) { break }
        }
        guard savedDeal.isHittable else {
            attachScreenshot(of: app, named: "Brand accepted applicant - saved deal action offscreen")
            XCTFail("Scroll the accepted applicant profile to reveal the existing deal action.")
            return
        }
        savedDeal.tap()
        guard app.navigationBars["Contract draft"].waitForExistence(timeout: 25) else {
            attachScreenshot(of: app, named: "Brand accepted applicant - saved deal did not open")
            XCTFail("The accepted application did not open its existing unsigned draft.")
            return
        }
        XCTAssertTrue(app.staticTexts[campaignTitle].waitForExistence(timeout: 15),
                      "The saved deal should display terms pinned to the exact accepted QA campaign.")
        XCTAssertTrue(app.staticTexts["Accepted campaign terms"].exists)
        attachScreenshot(of: app, named: "Brand accepted applicant - existing deal from a fresh device")
        if checkPaymentRecords {
            verifyBrandUnsignedDealPaymentRecords(in: app)
            return
        }

        let notes = app.textViews["Anything else the Creator should know"]
        let draftScroll = app.scrollViews.firstMatch
        let saveDraft = app.buttons["Save draft"]
        let draftBar = app.navigationBars["Contract draft"]
        func visibleNotesTapOffset() -> CGVector? {
            guard notes.exists, notes.isEnabled, notes.isHittable, notes.frame.height > 0,
                  saveDraft.exists, draftBar.exists else { return nil }
            let notesFrame = notes.frame
            let top = max(notesFrame.minY, draftBar.frame.maxY + 8)
            let bottom = min(notesFrame.maxY, draftScroll.frame.maxY, saveDraft.frame.minY - 24)
            guard bottom - top >= 44 else { return nil }
            return CGVector(dx: 0.15, dy: (top + 20 - notesFrame.minY) / notesFrame.height)
        }
        for _ in 0..<12 where visibleNotesTapOffset() == nil { draftScroll.swipeUp() }
        guard waitUntil(timeout: 8, condition: { visibleNotesTapOffset() != nil }),
              let notesTapOffset = visibleNotesTapOffset() else {
            attachScreenshot(of: app, named: "Brand accepted applicant - draft notes outside editing area")
            XCTFail("Expose the unsaved draft notes editor above the bottom actions before typing.")
            return
        }
        let localNote = "QA unsaved foreground draft."
        notes.coordinate(withNormalizedOffset: notesTapOffset).tap()
        guard app.keyboards.firstMatch.waitForExistence(timeout: 5) else {
            attachScreenshot(of: app, named: "Brand accepted applicant - draft notes keyboard unavailable")
            XCTFail("The visible draft notes editor should focus and open the keyboard.")
            return
        }
        notes.typeText(localNote)
        func draftNoteIsVisible() -> Bool {
            (notes.value as? String)?.contains(localNote) == true
        }
        guard waitUntil(timeout: 8, condition: draftNoteIsVisible) else {
            attachScreenshot(of: app, named: "Brand accepted applicant - typed note unavailable")
            XCTFail("Wait for the editor to expose the typed draft note before backgrounding.")
            return
        }

        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(app.navigationBars["Contract draft"].waitForExistence(timeout: 15))
        XCTAssertTrue(waitUntil(timeout: 8, condition: draftNoteIsVisible),
                      "A foreground access recheck must preserve authorized unsaved notes.")
        attachScreenshot(of: app, named: "Brand accepted applicant - accessible notes after reopening")
    }

    @MainActor
    private func verifyBrandUnsignedDealPaymentRecords(in app: XCUIApplication) {
        let panel = app.descendants(matching: .any).matching(identifier: "deal.payment.records").firstMatch
        guard panel.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Brand saved deal Payment records panel unavailable")
            XCTFail("The exact accepted deal must expose the read-only Payment records panel.")
            return
        }
        let refresh = app.buttons["Refresh records"]
        let scroll = app.scrollViews.firstMatch
        let draftBar = app.navigationBars["Contract draft"]
        let saveDraft = app.buttons["Save draft"]
        let recordsHeading = app.staticTexts["Payment records"]
        let draftTerms = app.staticTexts["Draft terms"]
        guard scroll.waitForExistence(timeout: 5) else {
            XCTFail("The accepted draft must expose its scroll view.")
            return
        }
        func recordsViewport() -> CGRect {
            let frame = scroll.frame
            let top = max(frame.minY, draftBar.frame.maxY) + 8
            let bottom = (saveDraft.exists ? min(frame.maxY, saveDraft.frame.minY) : frame.maxY) - 12
            return CGRect(x: frame.minX, y: top, width: frame.width, height: max(0, bottom - top))
        }
        func refreshIsInViewport() -> Bool {
            refresh.isHittable && recordsViewport().contains(refresh.frame)
        }
        for _ in 0..<16 {
            if refreshIsInViewport() { break }
            let viewport = recordsViewport()
            guard viewport.height >= 100 else { break }
            let scrollTowardTop: Bool
            if refresh.exists && refresh.frame.height > 0 {
                scrollTowardTop = refresh.frame.midY < viewport.midY
            } else if recordsHeading.exists && recordsHeading.frame.height > 0 {
                scrollTowardTop = recordsHeading.frame.maxY < viewport.minY
            } else {
                scrollTowardTop = draftTerms.exists && draftTerms.frame.minY < viewport.midY
            }
            let step = min(80, viewport.height * 0.28)
            let direction: CGFloat = scrollTowardTop ? 1 : -1
            let origin = scroll.coordinate(withNormalizedOffset: .zero)
            let centerY = viewport.midY - scroll.frame.minY
            let x = viewport.width * 0.5
            let start = origin.withOffset(CGVector(dx: x, dy: centerY - direction * step / 2))
            let end = origin.withOffset(CGVector(dx: x, dy: centerY + direction * step / 2))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        guard refreshIsInViewport() else {
            attachScreenshot(of: app, named: "Brand saved deal Refresh records outside visible area")
            XCTFail("Refresh records must fit between the contract navigation and fixed draft actions.")
            return
        }
        let unsignedMessage = "Payment records appear after both parties sign the agreement."
        let unsignedState = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "deal.payment.records.unsigned", unsignedMessage
        )).firstMatch
        guard unsignedState.waitForExistence(timeout: 25),
              waitUntil(timeout: 10, condition: { refresh.isEnabled }) else {
            attachScreenshot(of: app, named: "Brand saved deal unsigned Payment records unavailable")
            XCTFail("The visible records panel must show its server-confirmed unsigned status and an enabled refresh.")
            return
        }
        XCTAssertEqual(unsignedState.label, unsignedMessage)
        refresh.tap()
        guard waitUntil(timeout: 20, condition: { unsignedState.exists && refresh.exists && refresh.isEnabled }) else {
            attachScreenshot(of: app, named: "Brand saved deal Payment records refresh failed")
            XCTFail("Refreshing the exact saved deal must confirm the same unsigned status.")
            return
        }
        XCTAssertFalse(app.staticTexts["Completion & payment"].exists)
        XCTAssertFalse(app.buttons["deal.payment.collect-test"].exists)
        XCTAssertFalse(app.buttons["deal.payment.prepare-test-intent"].exists)
        let signAndSend = app.buttons["Sign and send to Creator"]
        XCTAssertFalse(signAndSend.exists && signAndSend.isEnabled)
        attachScreenshot(of: app, named: "Brand unsigned deal Payment records after refresh")
    }

    @MainActor
    func testBrandTeamPreservesUnsentInvitationOnForeground() throws {
        guard let app = try openStagingBrandWorkspaceSettingsRoute(
            selector: "COSIGN_STAGING_QA_BRAND_CHECK_TEAM_REFRESH",
            entryIdentifier: "brand-profile.team-members", entryTitle: "Team members"
        ) else { return }
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 10))
        let rosterTitle = app.staticTexts["Members"]
        XCTAssertTrue(rosterTitle.waitForExistence(timeout: 20), "The active workspace owner should load the Members roster.")
        let ownRosterLabel = app.staticTexts["You"]
        for _ in 0..<5 where !ownRosterLabel.isHittable { scroll.swipeUp() }
        let ownerBadge = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR (label == %@ AND value == %@)", "Owner", "Workspace role", "Owner"
        )).firstMatch
        let ownOwnerActions = app.buttons["Actions for your account"]
        guard ownRosterLabel.exists, ownerBadge.exists, ownOwnerActions.exists else {
            attachScreenshot(of: app, named: "Brand Team owner missing from loaded roster")
            XCTFail("The signed-in synthetic account must be listed as Owner in its server roster.")
            return
        }
        let syntheticTeammateMenus = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Actions for ", "@example.test"
        ))
        attachScreenshot(of: app, named: "Brand Team owner roster · \(syntheticTeammateMenus.count) other synthetic members")

        let invite = app.textFields["brand.team-members.invite-email"]
        XCTAssertTrue(invite.waitForExistence(timeout: 15))
        for _ in 0..<5 where !invite.isHittable { scroll.swipeDown() }
        XCTAssertTrue(invite.isHittable)
        let send = app.buttons["brand.team-members.send-invitation"]
        XCTAssertTrue(send.exists)
        XCTAssertFalse(send.isEnabled, "An empty invitation should have a disabled send action.")
        let draft = "unsent-team-refresh@example.test"
        invite.tap()
        invite.typeText(draft)
        XCTAssertEqual(invite.value as? String, draft)

        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 15) { send.exists && send.isEnabled && (invite.value as? String) == draft },
                      "An authorized foreground recheck should keep the unsent draft.")
        XCTAssertFalse(app.staticTexts[draft].exists, "The draft email must not appear as a sent invitation.")
        attachScreenshot(of: app, named: "Brand Team preserves unsent invitation after foreground refresh")
    }

    @MainActor
    func testBrandOpensExistingMessageNoticeOnStaging() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_OPEN_MESSAGE_NOTICE"] == "YES",
              let noticeID = ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_MESSAGE_NOTICE_ID"],
              UUID(uuidString: noticeID) != nil,
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated Staging message-notice route with the synthetic Brand.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
            "-cosign.accessibilitySizeForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45))
        XCTAssertTrue(dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15))

        let bell = app.buttons["brand-notifications-link"]
        guard bell.waitForExistence(timeout: 15), bell.isHittable else {
            throw XCTSkip("The synthetic Brand Desk did not expose Notifications.")
        }
        bell.tap()
        let elements = app.descendants(matching: .any)
        let itemsIdentifier = "notification-feed.items"
        let items = elements[itemsIdentifier].firstMatch
        let feed = app.scrollViews.containing(NSPredicate(format: "identifier == %@", itemsIdentifier)).firstMatch
        let loadFailure = elements["notification-feed.failure"].firstMatch
        guard items.waitForExistence(timeout: 20), feed.exists else {
            throw XCTSkip("The Brand notification feed did not load (load failure: \(loadFailure.exists)).")
        }
        let count = elements["notification-feed.unread-count"].firstMatch
        func unreadCount() -> Int? {
            count.exists ? count.label.split(separator: " ").first.flatMap { Int($0) } : 0
        }
        let initialUnread = try XCTUnwrap(unreadCount())
        let selectedNotice = elements["notification-feed.open.private_message.\(noticeID.lowercased())"].firstMatch
        let loadMore = feed.buttons["Load more notifications"].firstMatch
        func isVisibleInFeed(_ control: XCUIElement) -> Bool {
            guard control.exists else { return false }
            let row = control.frame
            let viewport = feed.frame
            return !row.isEmpty && row.midY > viewport.minY && row.midY < viewport.maxY && control.isHittable
        }
        for _ in 0..<16 where !isVisibleInFeed(selectedNotice) {
            if !selectedNotice.exists, isVisibleInFeed(loadMore), loadMore.isEnabled {
                loadMore.tap()
            } else if selectedNotice.exists && selectedNotice.frame.midY < feed.frame.minY {
                feed.swipeDown(velocity: .slow)
            } else {
                feed.swipeUp(velocity: .slow)
            }
        }
        for _ in 0..<16 where !isVisibleInFeed(selectedNotice) { feed.swipeDown(velocity: .slow) }
        guard isVisibleInFeed(selectedNotice) else {
            let renderedRows = feed.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "notification-feed.open.")
            ).count
            throw XCTSkip("The exact private notice was not reachable (exact row: \(selectedNotice.exists), " +
                          "rendered rows: \(renderedRows), load failure: \(loadFailure.exists)).")
        }
        let expectedBodyHash = ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_MESSAGE_BODY_HASH"] ?? ""
        let alreadyRead = selectedNotice.label.localizedCaseInsensitiveContains(", read,")
        if !expectedBodyHash.isEmpty, !alreadyRead {
            throw XCTSkip("The exact-message readback uses an already-read synthetic alert.")
        }
        selectedNotice.tap()

        XCTAssertTrue(app.staticTexts["Conversation"].waitForExistence(timeout: 20))
        let exactMessage = elements["deal-message-notice.body"].firstMatch
        let conversation = elements["deal-message-notice.conversation"].firstMatch
        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-12"
        var originalBody: String?
        if !expectedBodyHash.isEmpty {
            guard exactMessage.waitForExistence(timeout: 20), app.staticTexts[campaignTitle].firstMatch.exists else {
                XCTFail("The preview must contain the exact message and pinned campaign heading.")
                return
            }
            let displayedHash = SHA256.hash(data: Data(exactMessage.label.utf8))
                .map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(displayedHash, expectedBodyHash)
            guard displayedHash == expectedBodyHash else { return }
            originalBody = exactMessage.label
            attachScreenshot(of: app, named: "Brand alert opened the exact Staging message")
            for _ in 0..<5 where !(conversation.exists && conversation.isHittable) { app.swipeUp() }
            guard conversation.exists, conversation.isHittable, conversation.label == "Open conversation" else {
                XCTFail("The exact message preview must provide Open conversation.")
                return
            }
            conversation.tap()
        }
        let pinnedCampaign = elements.matching(NSPredicate(
            format: "label == %@", "Campaign: \(campaignTitle)"
        )).firstMatch
        XCTAssertTrue(pinnedCampaign.waitForExistence(timeout: 20),
                      "The Brand notice must open its exact accepted QA campaign.")
        XCTAssertTrue(waitUntil(timeout: 20) {
            app.textFields["Message"].exists || app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "Messages are read-only")
            ).firstMatch.exists
        }, "The alert must open an authorized conversation or its read-only archive.")
        if expectedBodyHash.isEmpty {
            XCTAssertFalse(conversation.exists, "The older backend should open the full conversation directly.")
        }
        if let originalBody {
            XCTAssertTrue(app.staticTexts[originalBody].firstMatch.waitForExistence(timeout: 15),
                          "The exact preview message must also be present in the pinned conversation.")
        }
        attachScreenshot(of: app, named: "Brand message notice opened its Staging conversation")

        let back = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()
        if !expectedBodyHash.isEmpty {
            XCTAssertTrue(exactMessage.waitForExistence(timeout: 15),
                          "Back from the full conversation should return to the same exact message.")
            app.navigationBars.buttons.firstMatch.tap()
        }
        XCTAssertTrue(waitUntil(timeout: 15) {
            items.exists && unreadCount() == initialUnread - (alreadyRead ? 0 : 1)
        }, "Only the opened notification should change the unread count.")
    }

    @MainActor
    func testBrandApplicantNoticeOpensExactApplicationAndReconcilesUnreadCount() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let noticeID = environment["COSIGN_STAGING_QA_BRAND_APPLICATION_NOTICE_ID"],
              UUID(uuidString: noticeID) != nil,
              let applicationID = environment["COSIGN_STAGING_QA_BRAND_NOTICE_APPLICATION_ID"],
              UUID(uuidString: applicationID) != nil,
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated Staging applicant alert route with two exact synthetic fixture IDs.")
        }
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
            "-cosign.accessibilitySizeForUITests"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45))
        XCTAssertTrue(dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15))

        let bell = app.buttons["brand-notifications-link"]
        XCTAssertTrue(bell.waitForExistence(timeout: 15))
        bell.tap()
        let count = app.descendants(matching: .any)["notification-feed.unread-count"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        let initialUnread = try XCTUnwrap(count.label.split(separator: " ").first.flatMap { Int($0) })
        let notice = app.descendants(matching: .any)["notification-feed.open.new_application.\(noticeID.lowercased())"]
        XCTAssertTrue(notice.waitForExistence(timeout: 15))
        for _ in 0..<5 where !notice.isHittable { app.swipeUp() }
        XCTAssertTrue(waitUntil(timeout: 15) { notice.isHittable && notice.isEnabled })
        let wasRead = notice.label.localizedCaseInsensitiveContains(", read,")
        notice.tap()

        let close = app.buttons["brand.applicant.close.\(applicationID.lowercased())"]
        XCTAssertTrue(close.waitForExistence(timeout: 25), "Open the exact application specified by the alert.")
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].exists)
        attachScreenshot(of: app, named: "Brand applicant alert opened the exact Staging application")
        close.tap()
        let back = app.buttons["brand-applicants.back"]
        XCTAssertTrue(back.waitForExistence(timeout: 10))
        back.tap()

        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(waitUntil(timeout: 15) {
            count.exists && count.label.split(separator: " ").first.flatMap { Int($0) }
                == initialUnread - (wasRead ? 0 : 1)
                && notice.exists && notice.label.localizedCaseInsensitiveContains(", read,")
        }, "Foreground refresh should retain the notice's confirmed read state and the scoped unread count.")
    }

    @MainActor
    func testBrandSupportTranscriptKeepsDraftOnForegroundAndSendsOneReply() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_BRAND_CHECK_SUPPORT_TRANSCRIPT"] == "YES",
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated Staging Support runner with a synthetic Brand account.")
        }
        let app = try openStagingBrandSupport(using: credentials)

        let subject = "Cosign Staging QA Brand support transcript"
        let opening = "Synthetic iOS QA case for transcript refresh. No action is needed."
        let followUp = "Synthetic iOS QA requester reply after foreground refresh."
        let refresh = app.buttons["Refresh"]
        XCTAssertTrue(waitUntil(timeout: 20) { refresh.exists && refresh.isEnabled })
        let supportCase = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", subject)).firstMatch
        if !supportCase.exists {
            let subjectField = app.textFields["support.compose.subject"]
            XCTAssertTrue(subjectField.waitForExistence(timeout: 10))
            subjectField.tap()
            subjectField.typeText(subject + "\n")
            let message = app.textViews["support.compose.message"]
            XCTAssertTrue(message.waitForExistence(timeout: 10))
            message.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.16)).tap()
            message.typeText(opening)
            let create = app.buttons["support.compose.send"]
            XCTAssertTrue(waitUntil(timeout: 10) { create.isHittable && create.isEnabled })
            create.tap()
            XCTAssertTrue(app.staticTexts["Message sent"].waitForExistence(timeout: 20))
        }

        for _ in 0..<8 where !supportCase.isHittable { app.swipeUp() }
        XCTAssertTrue(supportCase.isHittable)
        supportCase.tap()
        XCTAssertTrue(app.staticTexts[opening].waitForExistence(timeout: 20))
        let savedReply = app.staticTexts[followUp]
        let replyAlreadyExists = savedReply.exists
        let draft = replyAlreadyExists ? "Unsent QA draft to keep on foreground." : followUp
        let editor = app.textViews["support.reply.editor"]
        for _ in 0..<8 where !editor.isHittable { app.swipeUp() }
        XCTAssertTrue(editor.isHittable)
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.16)).tap()
        editor.typeText(draft)
        XCTAssertEqual(editor.value as? String, draft)

        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        let send = app.buttons["support.reply.send"]
        XCTAssertTrue(waitUntil(timeout: 20) { send.isEnabled && (editor.value as? String) == draft })
        XCTAssertTrue(app.staticTexts[opening].exists)
        if !replyAlreadyExists {
            let keyboardDone = app.buttons["support.reply.keyboard-done"]
            if keyboardDone.isHittable { keyboardDone.tap() }
            for _ in 0..<6 where !send.isHittable { app.swipeUp() }
            guard waitUntil(timeout: 20, condition: { send.isHittable && send.isEnabled }) else {
                attachScreenshot(of: app, named: "Brand Support send availability after foreground refresh")
                XCTFail("The requester reply should become tappable after the case refresh and keyboard dismissal.")
                return
            }
            send.tap()
            XCTAssertTrue(savedReply.waitForExistence(timeout: 20))
        }
        XCTAssertEqual(app.staticTexts.matching(identifier: followUp).count, 1)
    }

    @MainActor
    func testBrandReopensExistingSupportCaseWithoutSending() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_STAGING_QA_BRAND_REOPEN_SUPPORT_CASE"] == "YES",
              environment["COSIGN_QA_CREDENTIALS_FILE"] != nil,
              let ticket = environment["COSIGN_STAGING_QA_BRAND_SUPPORT_CASE_ID"],
              UUID(uuidString: ticket) != nil,
              let credentials = stagingQACredentials(),
              credentials.email.hasSuffix("@example.test") else {
            throw XCTSkip("Use the isolated read-only Brand Support runner and its exact synthetic case.")
        }

        let app = try openStagingBrandSupport(using: credentials)
        let subject = "Cosign Staging QA Brand support transcript"
        let opening = "Synthetic iOS QA case for transcript refresh. No action is needed."
        let reply = "Synthetic iOS QA requester reply after foreground refresh."
        let draft = "Unsent synthetic QA support draft."
        let support = app.navigationBars["Support"]
        let caseNavigation = app.navigationBars["Support case"]
        let supportCase = app.descendants(matching: .any)["support.case.\(ticket.lowercased())"].firstMatch
        let historyRefresh = app.buttons["Refresh"].firstMatch
        guard waitUntil(timeout: 20, condition: { historyRefresh.exists && historyRefresh.isEnabled }) else {
            throw XCTSkip("The authenticated Brand Support history was unavailable.")
        }
        for _ in 0..<8 where !(supportCase.exists && supportCase.isHittable) { app.swipeUp(velocity: .slow) }
        guard supportCase.exists, supportCase.isHittable, supportCase.label.contains(subject) else {
            throw XCTSkip("The exact saved Brand Support case was missing from the requester’s history.")
        }
        supportCase.tap()

        func showsSavedTranscript() -> Bool {
            caseNavigation.exists && app.staticTexts[subject].exists
                && app.staticTexts.matching(identifier: opening).count == 1
                && app.staticTexts.matching(identifier: reply).count == 1
        }
        guard waitUntil(timeout: 25, condition: showsSavedTranscript) else {
            XCTFail("The exact Brand Support case must display its original two messages.")
            return
        }
        let editor = app.textViews["support.reply.editor"]
        for _ in 0..<8 where !(editor.exists && editor.isHittable) { app.swipeUp(velocity: .slow) }
        guard editor.exists, editor.isHittable else {
            XCTFail("The exact Brand Support case must expose the local reply editor.")
            return
        }
        editor.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.16)).tap()
        editor.typeText(draft)
        XCTAssertEqual(editor.value as? String, draft)
        let done = app.buttons["support.reply.keyboard-done"]
        if done.exists && done.isHittable { done.tap() }

        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        let replyReadiness = app.buttons["support.reply.send"]
        guard waitUntil(timeout: 25, condition: {
            showsSavedTranscript() && editor.exists && editor.value as? String == draft
                && replyReadiness.exists && replyReadiness.isEnabled
        }) else {
            XCTFail("Foreground refresh must preserve the exact Brand transcript and the same unsent draft.")
            return
        }
        XCTAssertFalse(app.staticTexts[draft].exists)

        let back = caseNavigation.buttons.firstMatch
        guard back.exists, back.isHittable else {
            XCTFail("The Brand case must allow returning to history without sending the draft.")
            return
        }
        back.tap()
        guard support.waitForExistence(timeout: 15), !caseNavigation.exists else {
            XCTFail("Leaving the case must return to Brand Support history.")
            return
        }
        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/app/support?ticket=\(ticket.lowercased())")))
        XCTAssertTrue(waitUntil(timeout: 35, condition: showsSavedTranscript),
                      "The canonical Support case link must reopen the exact requester transcript.")
        XCTAssertNotEqual(editor.value as? String, draft, "The reopened case must omit the abandoned draft.")
        XCTAssertFalse(app.staticTexts[draft].exists)
    }

    @MainActor
    private func openStagingBrandSupport(using credentials: BrandStagingQACredentials) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()
        guard app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 45),
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            throw XCTSkip("The synthetic Brand Desk did not become available for Support.")
        }

        let support = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Contact support")).firstMatch
        let dock = app.buttons["brand-destination-desk"]
        for _ in 0..<10 {
            if support.exists, !support.frame.isEmpty,
               !dock.exists || support.frame.maxY + 12 < dock.frame.minY, support.isHittable { break }
            app.swipeUp()
        }
        guard support.exists, support.isHittable else {
            throw XCTSkip("The synthetic Brand Desk did not expose Contact support.")
        }
        support.tap()
        guard app.navigationBars["Support"].waitForExistence(timeout: 15) else {
            throw XCTSkip("The synthetic Brand Desk did not open the Support screen.")
        }
        return app
    }

    @MainActor
    func testBrandDeskInboxDockRoundTripAtAccessibilitySize() throws {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_CONTENT_SIZE"] == "accessibility",
              let credentials = stagingQACredentials(),
              credentials.email.lowercased().hasSuffix("@example.test"),
              credentials.acceptPublicUGCApplication != true,
              credentials.sendAcceptedPublicUGCDealMessage != true,
              credentials.reviewAcceptedContractDraft != true else {
            throw XCTSkip("Use the accessibility-size Inbox route with synthetic Staging credentials and all action flags off.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.accessibilitySizeForUITests"
        ]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()

        let reachedBrandDesk = waitUntil(timeout: 45) {
            app.staticTexts["Cosign QA Brand"].exists && app.staticTexts["Desk"].exists
        }
        guard reachedBrandDesk else {
            attachScreenshot(of: app, named: "Brand Inbox visual route - workspace unavailable")
            throw XCTSkip("The synthetic Brand workspace is unavailable; no message or deal state was changed.")
        }
        XCTAssertTrue(
            dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
            "Dismiss only the system's non-saving password-prompt option before navigation."
        )

        let brandDockGroups = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Brand destinations")
        )
        XCTAssertEqual(brandDockGroups.count, 1, "The Brand workspace starts with one host dock.")
        XCTAssertTrue(app.buttons["Desk"].isSelected, "Desk should be the active workspace root before switching tabs.")
        attachScreenshot(of: app, named: "Brand Desk before Inbox dock transition")

        try tapBrandDestination("Inbox", in: app)
        let inboxDestination = app.buttons["Inbox"]
        XCTAssertTrue(waitUntil(timeout: 10) { inboxDestination.isSelected },
                      "Selecting Inbox should change the active workspace tab.")
        XCTAssertFalse(app.buttons["Desk"].isSelected,
                       "The Desk tab should no longer be selected while Inbox is active.")
        XCTAssertTrue(app.staticTexts["Inbox"].waitForExistence(timeout: 15))
        XCTAssertEqual(
            brandDockGroups.count,
            1,
            "Embedded Inbox should leave workspace dock rendering to its host."
        )
        let rootDock = brandDockGroups.firstMatch
        XCTAssertTrue(rootDock.isHittable, "The single host dock should remain reachable.")
        XCTAssertLessThanOrEqual(rootDock.frame.maxY, app.frame.maxY)
        attachScreenshot(of: app, named: "Brand Inbox after Desk-to-Inbox tab switch - single dock")

        try tapBrandDestination("Desk", in: app)
        let deskDestination = app.buttons["Desk"]
        XCTAssertTrue(waitUntil(timeout: 10) { deskDestination.isSelected },
                      "Selecting Desk from Inbox should restore the Desk workspace root.")
        XCTAssertFalse(inboxDestination.isSelected,
                       "The Inbox tab should no longer be selected after returning to Desk.")
        XCTAssertTrue(app.staticTexts["Cosign QA Brand"].waitForExistence(timeout: 15))
        XCTAssertEqual(brandDockGroups.count, 1, "Returning to Desk should keep one host-owned dock.")
        XCTAssertTrue(brandDockGroups.firstMatch.isHittable)
        XCTAssertLessThanOrEqual(brandDockGroups.firstMatch.frame.maxY, app.frame.maxY)
        attachScreenshot(of: app, named: "Brand Desk after Inbox-to-Desk tab switch - single dock")

        try tapBrandDestination("Inbox", in: app)
        XCTAssertTrue(waitUntil(timeout: 10) { inboxDestination.isSelected },
                      "Inbox should remain a root tab after the round trip, not a pushed route.")
        XCTAssertFalse(deskDestination.isSelected)
        XCTAssertTrue(app.staticTexts["Inbox"].waitForExistence(timeout: 15))
        XCTAssertEqual(brandDockGroups.count, 1)
        XCTAssertTrue(brandDockGroups.firstMatch.isHittable)
        XCTAssertLessThanOrEqual(brandDockGroups.firstMatch.frame.maxY, app.frame.maxY)
        attachScreenshot(of: app, named: "Brand Inbox after round trip - single dock")
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func stagingQACredentials() -> BrandStagingQACredentials? {
        let process = ProcessInfo.processInfo
        let environment = process.environment
        if let email = environment["COSIGN_QA_EMAIL"] ?? environment["TEST_RUNNER_COSIGN_QA_EMAIL"],
           let password = environment["COSIGN_QA_PASSWORD"] ?? environment["TEST_RUNNER_COSIGN_QA_PASSWORD"],
           !email.isEmpty, !password.isEmpty {
            return BrandStagingQACredentials(
                email: email,
                password: password,
                brandWorkEmail: environment["COSIGN_STAGING_QA_BRAND_WORK_EMAIL"],
                requestWorkEmailVerification: environment["COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION"]?.uppercased() == "YES",
                acceptPublicUGCApplication: environment["COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION"]?.uppercased() == "YES",
                sendAcceptedPublicUGCDealMessage: environment["COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE"]?.uppercased() == "YES",
                reviewAcceptedContractDraft: environment["COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT"]?.uppercased() == "YES"
            )
        }

        let argumentPrefix = "--cosign-qa-credentials-file="
        let argumentPath = process.arguments.first(where: { $0.hasPrefix(argumentPrefix) })
            .map { String($0.dropFirst(argumentPrefix.count)) }
        guard let path = process.environment["COSIGN_QA_CREDENTIALS_FILE"] ?? argumentPath,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let decoded = try? JSONDecoder().decode(BrandStagingQACredentials.self, from: data),
              !decoded.email.isEmpty, !decoded.password.isEmpty else {
            return nil
        }
        return decoded
    }

    private func stagingQACredentialsUnavailableReason() -> String {
        let process = ProcessInfo.processInfo
        let environment = process.environment
        let hasEmail = !(environment["COSIGN_QA_EMAIL"] ?? environment["TEST_RUNNER_COSIGN_QA_EMAIL"] ?? "").isEmpty
        let hasPassword = !(environment["COSIGN_QA_PASSWORD"] ?? environment["TEST_RUNNER_COSIGN_QA_PASSWORD"] ?? "").isEmpty
        if hasEmail != hasPassword {
            return "Only one QA credential variable reached XCTest."
        }
        if hasEmail && hasPassword {
            return "The QA credential variables reached XCTest but were invalid."
        }
        let argumentPrefix = "--cosign-qa-credentials-file="
        let argumentPath = process.arguments.first(where: { $0.hasPrefix(argumentPrefix) })
            .map { String($0.dropFirst(argumentPrefix.count)) }
        guard let path = process.environment["COSIGN_QA_CREDENTIALS_FILE"] ?? argumentPath else {
            return "The Staging QA credential variables and fallback path were not passed."
        }
        if FileManager.default.isReadableFile(atPath: path) {
            return "A fallback file reached XCTest but could not be decoded."
        }
        return "The fallback file path reached XCTest, but its host temporary file is not readable from the simulator."
    }

    @MainActor
    private func recordBrandRoutePrerequisite(_ reason: String) {
        XCTContext.runActivity(named: "Brand route prerequisite: \(reason)") { _ in }
    }

    @MainActor
    private func recordBrandSetupPrerequisite(_ reason: String) {
        XCTContext.runActivity(named: "Brand setup prerequisite: \(reason)") { _ in }
    }

    @MainActor
    private func continueWithEmailWhenNeeded(in app: XCUIApplication) {
        guard !app.textFields["authEmailField"].waitForExistence(timeout: 2) else { return }
        let emailChoice = app.buttons["Continue with email"]
        if emailChoice.waitForExistence(timeout: 5) {
            emailChoice.tap()
        }
    }
}

@MainActor
func dismissSystemSavePasswordPromptIfPresent(
    in app: XCUIApplication,
    waitForAppearance: TimeInterval = 0
) -> Bool {
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    let dismissalLabels = ["Not Now", "Never for This App", "Never"]
    let appButtons = dismissalLabels.map { app.buttons[$0] }
    let springboardButtons = dismissalLabels.map { springboard.buttons[$0] }
    let appTitle = app.staticTexts["Save Password?"]
    let springboardTitle = springboard.staticTexts["Save Password?"]
    let deadline = Date().addingTimeInterval(waitForAppearance)
    var sawPrompt = false
    var promptClearSince: Date?

    while Date() < deadline {
        let appPromptExists = appButtons.contains(where: \.exists) || appTitle.exists
        let springboardPromptExists = springboardButtons.contains(where: \.exists) || springboardTitle.exists
        if !appPromptExists && !springboardPromptExists {
            if !sawPrompt {
                Thread.sleep(forTimeInterval: 0.25)
                continue
            }
            if promptClearSince == nil {
                promptClearSince = Date()
            } else if Date().timeIntervalSince(promptClearSince!) >= 1.5 {
                return true
            }
            Thread.sleep(forTimeInterval: 0.25)
            continue
        }
        sawPrompt = true
        promptClearSince = nil

        if let button = springboardButtons.first(where: { $0.exists && $0.isHittable }) {
            button.tap()
        } else if let button = appButtons.first(where: { $0.exists && $0.isHittable }) {
            button.tap()
        } else if springboardTitle.exists || appTitle.exists {
            let promptSurface = springboardTitle.exists ? springboard : app
            // If iOS omits the sheet's buttons from accessibility, its
            // left control is “Not Now”; never tap Save.
            promptSurface.coordinate(
                withNormalizedOffset: CGVector(dx: 0.32, dy: 0.63)
            ).tap()
        }
        Thread.sleep(forTimeInterval: 0.25)
    }

    return !appButtons.contains(where: \.exists)
        && !springboardButtons.contains(where: \.exists)
        && !appTitle.exists
        && !springboardTitle.exists
}

private struct BrandStagingQACredentials: Decodable {
    let email: String
    let password: String
    let brandWorkEmail: String?
    let requestWorkEmailVerification: Bool?
    let acceptPublicUGCApplication: Bool?
    let sendAcceptedPublicUGCDealMessage: Bool?
    let reviewAcceptedContractDraft: Bool?
}

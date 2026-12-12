import CryptoKit
import Vision
import XCTest

final class NativeOnboardingFlowUITests: XCTestCase {
    @MainActor
    func testLoopbackCreatorRetriesOnlyExactRevokedYouTubeAccount() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let revoked_connection: UUID
            let healthy_connection: UUID
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_YOUTUBE_RECONNECT"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_YOUTUBE_RECONNECT_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the private disposable YouTube reconnect fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == "http://127.0.0.1:60475",
              fixture.email == "youtube.reconnect.ios@example.test", !fixture.password.isEmpty,
              fixture.revoked_connection != fixture.healthy_connection else {
            throw XCTSkip("Use the exact local Creator and two isolated channel rows.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let intro = app.buttons["Continue"]
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), intro.isHittable else {
            return XCTFail("The isolated app must open at its signed-out entry.")
        }
        intro.tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            return XCTFail("The local Creator must reach password sign-in.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable && signIn.isEnabled else { return XCTFail("Local sign-in must be available.") }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12),
              app.staticTexts["YouTube Reconnect QA Creator"].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The local Creator must reach Desk.")
        }
        let editProfile = app.buttons["Edit Creator profile"].firstMatch
        guard editProfile.waitForExistence(timeout: 10), editProfile.isHittable else {
            return XCTFail("Desk must expose the profile editor.")
        }
        editProfile.tap()
        let socialAccounts = app.buttons["creator-profile.public-accounts"]
        guard socialAccounts.waitForExistence(timeout: 15) else { return XCTFail("Profile must expose Social accounts.") }
        let profileScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !socialAccounts.isHittable { profileScroll.swipeUp(velocity: .slow) }
        guard socialAccounts.isHittable else { return XCTFail("Social accounts must be reachable in the editor.") }
        socialAccounts.tap()
        let heading = app.staticTexts["Social accounts"].firstMatch
        guard heading.waitForExistence(timeout: 15) else { return XCTFail("The normal Social accounts screen must open.") }

        let revokedID = fixture.revoked_connection.uuidString.lowercased()
        let healthyID = fixture.healthy_connection.uuidString.lowercased()
        let reconnect = app.buttons["creator-account-reconnect.\(revokedID)"]
        let healthyReconnect = app.buttons["creator-account-reconnect.\(healthyID)"]
        let revokedChannel = app.descendants(matching: .any)["YouTube, @RevokedReconnectQA"].firstMatch
        let healthyChannel = app.descendants(matching: .any)["YouTube, @HealthyReconnectQA"].firstMatch
        let accountsScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !reconnect.isHittable { accountsScroll.swipeUp(velocity: .slow) }
        guard reconnect.waitForExistence(timeout: 15), reconnect.isHittable, reconnect.isEnabled,
              reconnect.label == "Reconnect YouTube", revokedChannel.exists,
              (revokedChannel.value as? String)?.contains("Provider access revoked") == true,
              healthyChannel.exists, (healthyChannel.value as? String)?.contains("Connected and synced") == true,
              !healthyReconnect.exists else {
            return XCTFail("Only the exact revoked channel should expose Reconnect YouTube.")
        }
        print("QA_LOOPBACK_YOUTUBE_RECONNECT_ONLY_REVOKED_ROW_ACTIONABLE")

        let unavailable = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@", "YouTube reconnect is unavailable in this environment."
        )).firstMatch
        for _ in 0..<2 {
            reconnect.tap()
            guard unavailable.waitForExistence(timeout: 15), heading.exists, app.state == .runningForeground,
                  !healthyReconnect.exists else {
                return XCTFail("Unavailable provider setup must leave the Creator on the same native account screen.")
            }
            let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: reconnect)
            guard XCTWaiter.wait(for: [enabled], timeout: 10) == .completed, reconnect.isHittable,
                  reconnect.label == "Reconnect YouTube" else {
                return XCTFail("Only the exact revoked YouTube channel should remain retryable.")
            }
        }
        print("QA_LOOPBACK_YOUTUBE_RECONNECT_EXACT_ROW_RETRY_AFTER_PROVIDER_SETUP_ERROR")
    }

    @MainActor
    func testLoopbackCreatorReadsExactStripeTestReceiptInWalletPaymentActivity() async throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let event_nonce: String
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_WALLET_ACTIVITY"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_WALLET_ACTIVITY_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the private disposable Wallet Payment activity fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == "http://127.0.0.1:60471",
              fixture.email == "wallet.payment.activity.ios@example.test", !fixture.password.isEmpty,
              !fixture.event_nonce.isEmpty else {
            throw XCTSkip("Use the exact isolated Creator and payment fixture.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let intro = app.buttons["Continue"]
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), intro.isHittable else {
            return XCTFail("The local app must open at its signed-out entry.")
        }
        intro.tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            return XCTFail("The synthetic Creator must reach password sign-in.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable && signIn.isEnabled else { return XCTFail("Local sign-in must be available.") }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12),
              app.staticTexts["Payment Activity QA Creator"].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The local Creator must reach Desk.")
        }
        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else { return XCTFail("Office must be reachable.") }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let walletEntry = app.buttons["creator-wallet-office-entry"]
        guard officeScroll.waitForExistence(timeout: 10), walletEntry.waitForExistence(timeout: 10) else {
            return XCTFail("Office must expose Wallet.")
        }
        for _ in 0..<8 where !walletEntry.isHittable { officeScroll.swipeUp(velocity: .slow) }
        guard walletEntry.isHittable else { return XCTFail("The native Wallet entry must be reachable.") }
        walletEntry.tap()
        guard waitForWorkspaceRoute("Wallet", in: app, timeout: 15) else {
            return XCTFail("The normal Wallet route must open.")
        }

        let wallet = app.scrollViews.firstMatch
        let verifiedTitle = "Verified payment QA Brief"
        let legacyTitle = "Legacy payment QA Brief"
        func paymentRow(title: String, status: String) -> XCUIElement {
            app.descendants(matching: .any).matching(NSPredicate(
                format: "label BEGINSWITH %@", "\(title), $50.00, \(status)."
            )).firstMatch
        }
        let received = paymentRow(title: verifiedTitle, status: "Stripe Test payment received")
        let legacy = paymentRow(title: legacyTitle, status: "Received")
        for _ in 0..<8 where !received.exists || !legacy.exists { wallet.swipeUp(velocity: .slow) }
        guard received.waitForExistence(timeout: 15), legacy.waitForExistence(timeout: 15),
              received.label.contains("The receipt is recorded in Stripe Test and uses simulated funds."),
              legacy.label.contains("Receipt is recorded; clearance hasn’t been recorded.") else {
            return XCTFail("Only the exact fee-bound receipt should have the Stripe Test wording on its deal row.")
        }
        print("QA_LOOPBACK_WALLET_ACTIVITY_EXACT_TEST_RECEIPT_WITH_LEGACY_CONTROL")

        let eventURL = try XCTUnwrap(URL(string: fixture.gateway_url + "/__fixture/adjust-exact-test-payment"))
        var event = URLRequest(url: eventURL, timeoutInterval: 10)
        event.httpMethod = "POST"
        event.setValue(fixture.event_nonce, forHTTPHeaderField: "X-Cosign-Fixture-Nonce")
        let (_, response) = try await URLSession.shared.data(for: event)
        guard (response as? HTTPURLResponse)?.statusCode == 204 else {
            return XCTFail("The isolated fixture must apply the synthetic Test refund to the exact receipt.")
        }

        let back = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Back to Office")).firstMatch
        for _ in 0..<10 where !back.isHittable { wallet.swipeDown(velocity: .slow) }
        guard back.isHittable else { return XCTFail("Wallet must offer a way back to Office.") }
        back.tap()
        guard waitForWorkspaceRoute("Office", in: app, timeout: 15), walletEntry.waitForExistence(timeout: 10) else {
            return XCTFail("Office must offer Wallet after returning.")
        }
        for _ in 0..<8 where !walletEntry.isHittable { officeScroll.swipeUp(velocity: .slow) }
        guard walletEntry.isHittable else { return XCTFail("Wallet must be reachable again after the adjustment.") }
        walletEntry.tap()
        guard waitForWorkspaceRoute("Wallet", in: app, timeout: 15) else { return XCTFail("Wallet must reopen.") }
        let adjusted = paymentRow(title: verifiedTitle, status: "Stripe Test payment adjusted")
        for _ in 0..<8 where !adjusted.exists || !legacy.exists { wallet.swipeUp(velocity: .slow) }
        guard adjusted.waitForExistence(timeout: 15),
              adjusted.label.contains("Stripe Test recorded a $9.00 adjustment to this simulated payment."),
              !received.exists, legacy.exists,
              legacy.label.contains("Receipt is recorded; clearance hasn’t been recorded.") else {
            return XCTFail("Reopening Wallet must show the exact deal’s $9.00 Test adjustment with the legacy row unchanged.")
        }
        print("QA_LOOPBACK_WALLET_ACTIVITY_EXACT_TEST_ADJUSTMENT_WITH_LEGACY_CONTROL")
    }

    @MainActor
    func testLoopbackCreatorSeparatesStripeTestBalanceAndWithdrawalHistory() async throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let event_nonce: String
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_TEST_WALLET"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_TEST_WALLET_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the private disposable Stripe Test Wallet fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == "http://127.0.0.1:60465",
              fixture.email == "stripe.test.wallet.ios@example.test", !fixture.password.isEmpty,
              !fixture.event_nonce.isEmpty else {
            throw XCTSkip("The fixture must identify the exact local Test Wallet account and withdrawals.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let intro = app.buttons["Continue"]
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), intro.isHittable else {
            return XCTFail("The disposable app must start signed out.")
        }
        intro.tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            return XCTFail("The local Creator must reach password sign-in.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable && signIn.isEnabled else { return XCTFail("Local sign-in must be available.") }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12),
              app.staticTexts["Stripe Test Wallet QA Creator"].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The synthetic Creator must reach Desk.")
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else {
            return XCTFail("Desk must offer the normal Office entry.")
        }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let walletEntry = app.buttons["creator-wallet-office-entry"]
        guard officeScroll.waitForExistence(timeout: 10), walletEntry.waitForExistence(timeout: 10) else {
            return XCTFail("Office must offer the normal Wallet entry.")
        }
        for _ in 0..<8 where !walletEntry.isHittable { officeScroll.swipeUp(velocity: .slow) }
        guard walletEntry.isHittable else { return XCTFail("The native Wallet entry must be reachable.") }
        walletEntry.tap()
        let title = app.staticTexts["workspace-route-title"]
        guard title.waitForExistence(timeout: 15), title.label == "Wallet" else {
            return XCTFail("The normal native Wallet must open.")
        }

        let wallet = app.scrollViews.firstMatch
        let ordinaryBalance = app.staticTexts["No balance entries yet."]
        for _ in 0..<8 where !ordinaryBalance.exists { wallet.swipeUp(velocity: .slow) }
        guard ordinaryBalance.waitForExistence(timeout: 15) else {
            return XCTFail("The ordinary Wallet should stay empty after the Stripe Test payment and payout.")
        }
        print("QA_LOOPBACK_STRIPE_TEST_WALLET_ORDINARY_BALANCE_EMPTY")

        let testBalance = app.staticTexts["Available Stripe Test balance"]
        for _ in 0..<8 where !testBalance.isHittable { wallet.swipeUp(velocity: .slow) }
        guard testBalance.waitForExistence(timeout: 15),
              app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "14.00")).firstMatch.exists else {
            return XCTFail("The separate Test balance should show USD 14.00 after the paid and reserved amounts.")
        }
        print("QA_LOOPBACK_STRIPE_TEST_WALLET_SEPARATE_AVAILABLE_BALANCE")

        let reserved = app.staticTexts["Request on file"]
        let confirmed = app.staticTexts.matching(NSPredicate(format: "label == %@", "Payout confirmed"))
        let reservedAmount = app.staticTexts["$20.00"]
        let paidAmount = app.staticTexts["$16.00"]
        func hasConfirmedPayout(_ amount: XCUIElement) -> Bool {
            guard amount.exists else { return false }
            return confirmed.allElementsBoundByIndex.contains { abs($0.frame.midY - amount.frame.midY) < 12 }
        }
        for _ in 0..<6 where !reserved.exists || !confirmed.firstMatch.exists { wallet.swipeUp(velocity: .slow) }
        guard reserved.waitForExistence(timeout: 15), reservedAmount.exists,
              abs(reserved.frame.midY - reservedAmount.frame.midY) < 12,
              hasConfirmedPayout(paidAmount), confirmed.count == 1 else {
            return XCTFail("The Test history must show the exact USD 20.00 reservation and confirmed USD 16.00 payout.")
        }
        print("QA_LOOPBACK_STRIPE_TEST_WALLET_EXACT_RESERVED_AND_PAID_HISTORY")

        // Settle the already reserved synthetic payout while Wallet remains open.
        let eventURL = try XCTUnwrap(URL(string: fixture.gateway_url + "/__fixture/settle-reserved-test-payout"))
        var event = URLRequest(url: eventURL, timeoutInterval: 10)
        event.httpMethod = "POST"
        event.setValue(fixture.event_nonce, forHTTPHeaderField: "X-Cosign-Fixture-Nonce")
        let (_, response) = try await URLSession.shared.data(for: event)
        guard (response as? HTTPURLResponse)?.statusCode == 204 else {
            return XCTFail("The fixture must settle the exact reserved Test payout.")
        }

        for _ in 0..<10 where !ordinaryBalance.isHittable { wallet.swipeDown(velocity: .slow) }
        // Reach the top of the Wallet and invoke its own pull-to-refresh.
        for _ in 0..<3 { wallet.swipeDown(velocity: .slow) }
        wallet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.22)).press(
            forDuration: 0.05,
            thenDragTo: wallet.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        )
        for _ in 0..<6 where !reservedAmount.exists || !paidAmount.exists { wallet.swipeUp(velocity: .slow) }
        guard confirmed.element(boundBy: 1).waitForExistence(timeout: 15),
              !reserved.exists, confirmed.count == 2,
              hasConfirmedPayout(reservedAmount), hasConfirmedPayout(paidAmount) else {
            return XCTFail("Wallet pull-to-refresh must show the newly confirmed payout and retain the existing paid row.")
        }
        print("QA_LOOPBACK_STRIPE_TEST_WALLET_PULL_REFRESH_APPLIES_SETTLEMENT")
    }

    @MainActor
    func testLoopbackFriendConversationCatchesUpAcrossMissedPages() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let friend: String
            let owner: String
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_FRIEND_HISTORY"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_FRIEND_HISTORY_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the isolated Friend history fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == "http://127.0.0.1:60457",
              fixture.email == "friend.history.ios@example.test", !fixture.password.isEmpty,
              fixture.friend == "History QA Friend", fixture.owner == "History QA Creator" else {
            throw XCTSkip("The fixture must identify the exact synthetic local Creator and Friend.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), app.buttons["Continue"].isHittable else {
            XCTFail("The isolated app must start signed out.")
            return
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            XCTFail("The synthetic Creator must be able to enter their credentials.")
            return
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable && signIn.isEnabled else {
            XCTFail("The local Creator sign-in must be available.")
            return
        }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12),
              app.staticTexts[fixture.owner].firstMatch.waitForExistence(timeout: 30) else {
            XCTFail("The local account must reach its completed Creator Desk.")
            return
        }
        guard captureCreatorDestination(app, name: "Community", heading: "Friends") else { return }
        let friends = app.otherElements["Friend list category"].buttons["Friends"]
        guard friends.waitForExistence(timeout: 12), friends.isHittable else {
            XCTFail("Community must expose the accepted Friend list.")
            return
        }
        friends.tap()
        let friendMessage = app.buttons["Message \(fixture.friend)"]
        guard friendMessage.waitForExistence(timeout: 15) else {
            XCTFail("The exact accepted Friend must be listed.")
            return
        }
        let community = app.scrollViews["creator-community-scroll"]
        for _ in 0..<5 where !friendMessage.isHittable { community.swipeUp(velocity: .slow) }
        guard friendMessage.isHittable else {
            XCTFail("The accepted Friend’s message action must be reachable.")
            return
        }
        friendMessage.tap()
        guard app.navigationBars["Messages"].waitForExistence(timeout: 12),
              app.textFields["Message"].waitForExistence(timeout: 10) else {
            XCTFail("The exact private conversation must open.")
            return
        }

        let transcript = app.scrollViews.firstMatch
        let rows = transcript.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator.friend-message.")
        )
        func row(_ number: Int) -> XCUIElement {
            rows[String(format: "creator.friend-message.a5000000-0000-0000-0000-%012d", number)]
        }
        func visible(_ item: XCUIElement) -> Bool {
            guard item.exists else { return false }
            let frame = transcript.frame.insetBy(dx: 1, dy: 8)
            return frame.contains(CGPoint(x: item.frame.midX, y: item.frame.midY))
        }
        func drag(towardOlder: Bool) {
            let upper = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.17))
            let lower = transcript.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.83))
            let start = towardOlder ? upper : lower
            let end = towardOlder ? lower : upper
            start.press(forDuration: 0.04, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.06)
        }

        guard row(42).waitForExistence(timeout: 15), !row(1).exists else {
            XCTFail("Only the initial recent page should load on entry.")
            return
        }
        let loadOlder = app.buttons["creator.friend-messages.load-older"]
        for _ in 0..<12 where !visible(loadOlder) { drag(towardOlder: true) }
        guard visible(loadOlder), loadOlder.isHittable else {
            XCTFail("The older-page control must be reachable at the top of the transcript.")
            return
        }
        loadOlder.tap()
        for _ in 0..<7 where !visible(row(1)) { drag(towardOlder: true) }
        guard visible(row(1)), !loadOlder.exists else {
            XCTFail("The second older page must already be loaded before the missed messages arrive.")
            return
        }
        // The runner commits 66 fixture rows only after this UI witness.
        print("QA_LOOPBACK_FRIEND_HISTORY_OLDER_PAGE_VISIBLE")
        let interrupted = app.staticTexts["Couldn’t refresh. Pull to retry."]
        guard interrupted.waitForExistence(timeout: 26), visible(row(1)), !row(108).exists else {
            XCTFail("An interrupted intermediate read must leave the oldest loaded page and existing transcript intact.")
            return
        }
        print("QA_LOOPBACK_FRIEND_HISTORY_PARTIAL_REFRESH_NOT_SHOWN")
        guard interrupted.waitForNonExistence(timeout: 27) else {
            XCTFail("The next foreground refresh must retry the incomplete catch-up.")
            return
        }
        for _ in 0..<25 where !visible(row(1)) { drag(towardOlder: true) }
        guard visible(row(1)), app.navigationBars["Messages"].exists else {
            XCTFail("The open conversation must retain the preloaded oldest row after catch-up.")
            return
        }

        var traversed: Set<Int> = []
        for _ in 0..<31 {
            let visibleRows = rows.allElementsBoundByIndex.filter(visible).sorted { $0.frame.midY < $1.frame.midY }
            let numbers = visibleRows.compactMap { item -> Int? in
                guard let number = Int(item.identifier.suffix(12)),
                      item.label.contains(String(format: "History QA message %03d", number)) else { return nil }
                return number
            }
            guard numbers.count == visibleRows.count,
                  numbers == numbers.sorted(), Set(numbers).count == numbers.count else {
                XCTFail("Each mounted transcript page must show exact message labels, in order and without duplicates.")
                return
            }
            traversed.formUnion(numbers)
            if traversed.contains(108) { break }
            drag(towardOlder: false)
        }
        let expected = Set(1...108)
        XCTAssertEqual(traversed, expected, "The visible transcript should contain all 108 messages, including the retained oldest and intervening pages.")
        guard traversed == expected else { return }
        print("QA_LOOPBACK_FRIEND_HISTORY_CONTIGUOUS_108_ROWS")
    }

    @MainActor
    func testLoopbackCampaignSendRechecksSelectedAccounts() async throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
        }
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_CAMPAIGN_SEND"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_CAMPAIGN_SEND_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Use only the isolated campaign application fixture.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == "http://127.0.0.1:60463",
              fixture.email == "campaign.send.ios@example.test", !fixture.password.isEmpty else {
            throw XCTSkip("Use the exact synthetic local campaign application account.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let intro = app.buttons["Continue"]
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), intro.isHittable else {
            return XCTFail("The isolated app must start signed out.")
        }
        intro.tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            return XCTFail("The local Creator must reach password sign-in.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        app.buttons["authSignInButton"].tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12),
              app.staticTexts["Send Recheck QA Creator"].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The local Creator must reach the completed Desk.")
        }

        let board = app.buttons["creator-destination-board"]
        guard board.waitForExistence(timeout: 10), board.isHittable else {
            return XCTFail("The Creator must be able to open Board.")
        }
        board.tap()
        let campaign = app.buttons["Apply to Loopback Campaign Send Recheck"]
        guard campaign.waitForExistence(timeout: 20) else {
            return XCTFail("Board must expose its Apply action for the exact open brief.")
        }
        for _ in 0..<4 where !campaign.isHittable { app.scrollViews["creator-board-scroll-view"].swipeUp() }
        guard campaign.isHittable else { return XCTFail("The exact public brief must be reachable.") }
        campaign.tap()

        let first = app.buttons["Instagram, @send_recheck_one"]
        let second = app.buttons["Instagram, @send_recheck_two"]
        let review = app.buttons["campaign.application.review"]
        guard first.waitForExistence(timeout: 20), second.exists, review.exists else {
            return XCTFail("Both eligible verified accounts must appear in the application.")
        }
        let form = app.scrollViews.containing(.button, identifier: "Instagram, @send_recheck_one").firstMatch
        for _ in 0..<4 where !first.isHittable { form.swipeUp(velocity: .slow) }
        guard first.isHittable else { return XCTFail("The first verified account must be selectable.") }
        first.tap()
        for _ in 0..<4 where !second.isHittable { form.swipeUp(velocity: .slow) }
        guard second.isHittable else { return XCTFail("The second verified account must be selectable.") }
        second.tap()
        guard review.isEnabled, review.isHittable else {
            return XCTFail("Selecting the exact verified pair must enable Review.")
        }
        review.tap()
        let send = app.buttons["campaign.application.submit"]
        guard send.waitForExistence(timeout: 15), send.isHittable, send.isEnabled,
              app.staticTexts["Instagram · @send_recheck_one"].exists,
              app.staticTexts["Instagram · @send_recheck_two"].exists else {
            return XCTFail("Review must show both selected accounts with Send enabled.")
        }
        print("QA_LOOPBACK_CAMPAIGN_SEND_REVIEWED_PAIR")

        // Only the loopback fixture can change this synthetic account after Review.
        let disconnectURL = try XCTUnwrap(URL(string: fixture.gateway_url + "/__fixture/disconnect-second"))
        var disconnect = URLRequest(url: disconnectURL, timeoutInterval: 10)
        disconnect.httpMethod = "POST"
        let (_, response) = try await URLSession.shared.data(for: disconnect)
        guard (response as? HTTPURLResponse)?.statusCode == 204, send.isEnabled else {
            return XCTFail("The fixture must disconnect the second account while Review still has the old pair.")
        }
        send.tap()

        let changed = app.staticTexts["Your application details changed. Review them before sending."]
        guard changed.waitForExistence(timeout: 18), !send.exists, !second.exists,
              first.exists, first.value as? String == "Selected", !review.isEnabled,
              app.buttons["campaign.application.manage-accounts"].exists,
              !app.buttons["campaign.application.retry"].exists,
              !app.descendants(matching: .any)["campaign.application.receipt"].exists else {
            return XCTFail("Send must restore editing, retain the verified selection, remove the disconnected account, and require a new review.")
        }
        print("QA_LOOPBACK_CAMPAIGN_SEND_DISCONNECTED_ACCOUNT_REMOVED")

        let back = app.buttons["campaign.application.back-to-campaign"]
        guard back.isHittable else { return XCTFail("The application must be dismissible after the stale review.") }
        back.tap()
        let apply = app.buttons["campaign.detail.apply"]
        let applyIsReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
            object: apply
        )
        guard await XCTWaiter.fulfillment(of: [applyIsReady], timeout: 15) == .completed else {
            return XCTFail("The open brief must allow the Creator to reopen their application.")
        }
        apply.tap()
        guard review.waitForExistence(timeout: 15), !review.isEnabled,
              !app.buttons["campaign.application.check-saved"].exists,
              !app.buttons["campaign.application.retry"].exists else {
            return XCTFail("Reopening the application must show no saved submission attempt.")
        }
        print("QA_LOOPBACK_CAMPAIGN_SEND_NO_SAVED_ATTEMPT")
    }

    @MainActor
    func testLoopbackPartnerRefreshesCampaignAndRemovesRevokedBrand() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let brand_a_name: String
            let brand_b_name: String
            let unassigned_brand_name: String
            let campaign_a_title: String
            let renamed_campaign_a_title: String
            let campaign_b_title: String
            let unassigned_campaign_title: String
        }
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_PARTNER_SUMMARY"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_PARTNER_SUMMARY_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only against the disposable Partner revision fixture.")
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        guard fixture.gateway_url == "http://127.0.0.1:60097", fixture.email == "partner.revision@example.test",
              !fixture.password.isEmpty, fixture.brand_a_name == "Loopback Partner Brand A",
              fixture.brand_b_name == "Loopback Partner Brand B",
              fixture.campaign_a_title == "Partner Campaign A Original",
              fixture.renamed_campaign_a_title == "Partner Campaign A Renamed",
              fixture.campaign_b_title == "Partner Campaign B" else {
            throw XCTSkip("Use the exact synthetic Partner, Brand assignments, and campaign summaries.")
        }
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            return XCTFail("The disposable build must show its normal signed-out entry.")
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            return XCTFail("The Partner must reach the isolated password sign-in.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        app.buttons["authSignInButton"].tap()
        let heading = app.staticTexts["Assigned summaries"]
        let brandA = app.staticTexts[fixture.brand_a_name].firstMatch
        let brandB = app.staticTexts[fixture.brand_b_name].firstMatch
        let campaignA = app.staticTexts[fixture.campaign_a_title].firstMatch
        let renamed = app.staticTexts[fixture.renamed_campaign_a_title].firstMatch
        let campaignB = app.staticTexts[fixture.campaign_b_title].firstMatch
        func excludesUnassignedData() -> Bool {
            !app.staticTexts[fixture.unassigned_brand_name].firstMatch.exists
                && !app.staticTexts[fixture.unassigned_campaign_title].firstMatch.exists
        }
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              heading.waitForExistence(timeout: 30), campaignA.waitForExistence(timeout: 20),
              brandA.exists, brandB.exists, campaignB.exists, !renamed.exists, excludesUnassignedData() else {
            return XCTFail("The Partner must see both assigned Brands and campaigns only.")
        }
        print("QA_LOOPBACK_PARTNER_SUMMARY_INITIAL")

        guard renamed.waitForExistence(timeout: 35), heading.exists, !campaignA.exists,
              brandA.exists, brandB.exists, campaignB.exists, excludesUnassignedData() else {
            return XCTFail("An edited assigned campaign must refresh while the Partner screen stays open.")
        }
        print("QA_LOOPBACK_PARTNER_SUMMARY_RENAMED")

        let removed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: brandA)
        guard XCTWaiter.wait(for: [removed], timeout: 35) == .completed,
              campaignB.waitForExistence(timeout: 15), heading.exists, brandB.exists,
              !brandA.exists, !campaignA.exists, !renamed.exists, excludesUnassignedData() else {
            return XCTFail("Revocation must remove the Brand and its campaigns while retaining the other assignment.")
        }
        print("QA_LOOPBACK_PARTNER_SUMMARY_REMOVED")
    }

    private struct LoopbackStaffAuthenticationFixture: Decodable {
        let gateway_url: String
        let email: String
        let password: String
        let totp_secret: String

        func authenticatorCode(at now: Date) -> String? {
            let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
            var bytes: [UInt8] = []
            var value = 0
            var bits = 0
            for digit in totp_secret.uppercased() where digit != "=" {
                guard let index = alphabet.firstIndex(of: digit) else { return nil }
                value = (value << 5) | index
                bits += 5
                if bits >= 8 {
                    bits -= 8
                    bytes.append(UInt8(value >> bits))
                    value &= (1 << bits) - 1
                }
            }
            guard bytes.count >= 16 else { return nil }
            var counter = UInt64(now.timeIntervalSince1970 / 30).bigEndian
            let message = withUnsafeBytes(of: &counter) { Data($0) }
            let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(
                for: message, using: SymmetricKey(data: Data(bytes))
            ))
            let offset = Int(digest[digest.count - 1] & 15)
            let truncated = digest[offset..<(offset + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return String(format: "%06u", (truncated & 0x7fff_ffff) % 1_000_000)
        }
    }

    @MainActor
    private func signInLoopbackStaff(_ fixture: LoopbackStaffAuthenticationFixture, in app: XCUIApplication) -> Bool {
        let begin = app.buttons["Continue"]
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15), begin.isHittable else { return false }
        begin.tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else { return false }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        app.buttons["authSignInButton"].tap()
        return dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 12)
    }

    @MainActor
    private func verifyLoopbackStaff(_ fixture: LoopbackStaffAuthenticationFixture, in app: XCUIApplication) throws -> Bool {
        let code = app.secureTextFields["staff.support.authenticator-code"]
        guard code.waitForExistence(timeout: 15) else { return false }
        let remaining = 30 - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: 30)
        if remaining < 10 {
            RunLoop.current.run(until: Date().addingTimeInterval(remaining + 1))
        }
        code.tap()
        code.typeText(try XCTUnwrap(fixture.authenticatorCode(at: Date())))
        let verify = app.buttons["staff.support.verify"]
        guard verify.isHittable, verify.isEnabled else { return false }
        verify.tap()
        return true
    }

    @MainActor
    func testLoopbackStaffRecoversDisputeDecisionAfterRelaunch() throws {
        struct CaseFixture: Decodable {
            let dispute_id: UUID
            let campaign_title: String
        }
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_DISPUTE"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_DISPUTE_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only against the disposable completion dispute fixture.")
        }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let fixture = try JSONDecoder().decode(LoopbackStaffAuthenticationFixture.self, from: data)
        let dispute = try JSONDecoder().decode(CaseFixture.self, from: data)
        guard fixture.gateway_url == "http://127.0.0.1:60067",
              fixture.email == "completion.dispute.staff@example.test", !fixture.password.isEmpty,
              fixture.authenticatorCode(at: Date()) != nil,
              dispute.campaign_title == "Loopback Staff Completion Dispute Recovery" else {
            throw XCTSkip("Use the exact synthetic Staff case and enrolled authenticator.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard signInLoopbackStaff(fixture, in: app) else {
            return XCTFail("The synthetic Staff account must sign in through the public entry.")
        }
        let disputes = app.buttons["staffCompletionDisputes.open"]
        func reveal(_ control: XCUIElement) -> Bool {
            for _ in 0..<8 {
                if control.exists, control.isHittable { return true }
                app.swipeUp(velocity: .slow)
            }
            return control.exists && control.isHittable
        }
        guard disputes.waitForExistence(timeout: 30), reveal(disputes) else {
            return XCTFail("Staff must reach completion disputes with Support disabled.")
        }
        disputes.tap()
        let verify = app.buttons["staff.support.verify"]
        guard verify.waitForExistence(timeout: 15), verify.label == "Verify and open disputes",
              try verifyLoopbackStaff(fixture, in: app) else {
            return XCTFail("Completion disputes must verify the enrolled authenticator before showing case data.")
        }
        let filter = app.buttons["staffCompletionDisputes.filter"]
        guard filter.waitForExistence(timeout: 20), filter.isHittable else {
            return XCTFail("The verified Staff session could not open the queue.")
        }
        print("QA_LOOPBACK_DISPUTE_AAL2")
        filter.tap()
        let responded = app.buttons["Creator responded"].firstMatch
        guard responded.waitForExistence(timeout: 10) else { return XCTFail("Missing responded-case filter.") }
        responded.tap()
        let title = app.staticTexts[dispute.campaign_title].firstMatch
        let resolve = app.buttons["staffCompletionDisputes.resolve.\(dispute.dispute_id.uuidString)"]
        guard title.waitForExistence(timeout: 20) else {
            let visibleText = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
            return XCTFail("The exact Creator-responded case must load. Visible text: \(visibleText)")
        }
        guard reveal(resolve), resolve.isEnabled else {
            let actions = app.buttons.allElementsBoundByIndex.map { "\($0.label) [\($0.identifier)]" }.joined(separator: " | ")
            return XCTFail("The exact Creator-responded case must be actionable. Controls: \(actions)")
        }
        resolve.tap()
        let brandOutcome = app.buttons["Brand concern upheld"]
        guard brandOutcome.waitForExistence(timeout: 15), reveal(brandOutcome) else {
            return XCTFail("The case must offer its Brand-upheld resolution.")
        }
        brandOutcome.tap()
        let summary = app.textViews["staffCompletionDisputes.publicSummary"]
        let decision = "The submitted edit needs the agreed disclosure on screen before the Brand reviews it again."
        guard summary.waitForExistence(timeout: 10), reveal(summary) else {
            return XCTFail("The decision summary field must be reachable.")
        }
        summary.tap()
        summary.typeText(decision)
        let record = app.buttons["staffCompletionDisputes.record"]
        guard record.isHittable, record.isEnabled else { return XCTFail("The valid decision must be recordable.") }
        record.tap()
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "Record decision", "staffCompletionDisputes.record"
        )).firstMatch
        guard confirm.waitForExistence(timeout: 10), confirm.isHittable else {
            return XCTFail("The Staff decision must require explicit confirmation.")
        }
        confirm.tap()
        let uncertain = app.staticTexts["Cosign couldn’t confirm this update. Retry the same action to check its status."]
        guard uncertain.waitForExistence(timeout: 20) else {
            return XCTFail("An ambiguous response must leave the decision available for retry.")
        }
        print("QA_LOOPBACK_DISPUTE_RESPONSE_LOST")

        app.terminate()
        app.launchArguments.removeAll { $0 == "-cosign.resetIntroForUITests" }
        app.launch()
        guard disputes.waitForExistence(timeout: 30), reveal(disputes) else {
            return XCTFail("Staff must be able to reopen the same queue after relaunch.")
        }
        disputes.tap()
        let pending = app.buttons["staffCompletionDisputes.pending.\(dispute.dispute_id.uuidString)"]
        guard pending.waitForExistence(timeout: 20), reveal(pending), pending.isEnabled,
              !resolve.exists else {
            return XCTFail("The saved decision must be reachable from Open after the case leaves that filter.")
        }
        print("QA_LOOPBACK_DISPUTE_PENDING_ON_RELAUNCH")
        pending.tap()
        let confirmed = app.staticTexts["The decision was recorded."]
        guard confirmed.waitForExistence(timeout: 20), !pending.exists else {
            return XCTFail("The exact replay must confirm and clear the durable pending decision.")
        }
        filter.tap()
        let resolved = app.buttons["Resolved"].firstMatch
        guard resolved.waitForExistence(timeout: 10) else { return XCTFail("Missing resolved-case filter.") }
        resolved.tap()
        guard title.waitForExistence(timeout: 20),
              app.staticTexts[decision].firstMatch.waitForExistence(timeout: 10), !resolve.exists else {
            return XCTFail("The resolved case must show the exact recorded decision.")
        }
        print("QA_LOOPBACK_DISPUTE_RECONCILED")
    }

    @MainActor
    func testLoopbackSupportKeepsExactAssignmentAcrossLostResponse() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_SUPPORT_ASSIGNMENT"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_SUPPORT_ASSIGNMENT_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only against the isolated Support assignment fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackStaffAuthenticationFixture.self, from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        guard fixture.gateway_url == "http://127.0.0.1:60057",
              fixture.email == "support.assignment.manager@example.test", !fixture.password.isEmpty,
              fixture.authenticatorCode(at: Date()) != nil else {
            throw XCTSkip("The exact synthetic Support manager and verified authenticator are required.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard signInLoopbackStaff(fixture, in: app) else {
            return XCTFail("The synthetic Staff account must sign in through the public entry.")
        }
        let support = app.buttons["staffSupportQueue.open"]
        guard support.waitForExistence(timeout: 30), support.isHittable else {
            return XCTFail("The synthetic Staff manager could not reach Support.")
        }
        support.tap()
        guard try verifyLoopbackStaff(fixture, in: app) else {
            return XCTFail("Support must request the enrolled authenticator before loading cases.")
        }

        let ticket = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@", "Loopback Support Assignment Recovery."
        )).firstMatch
        guard ticket.waitForExistence(timeout: 25), ticket.isHittable else {
            return XCTFail("The verified Staff session must reach the exact fixture case.")
        }
        print("QA_LOOPBACK_SUPPORT_ASSIGNMENT_AAL2")
        ticket.tap()

        let picker = app.buttons["staff.support.assignment.picker"]
        let save = app.buttons["staff.support.assignment.save"]
        let reload = app.buttons["Reload assignment"]
        let detailScroll = app.scrollViews.firstMatch
        func reveal(_ control: XCUIElement) -> Bool {
            for _ in 0..<8 {
                if control.exists, control.isHittable { return true }
                detailScroll.swipeUp(velocity: .slow)
            }
            return control.exists && control.isHittable
        }
        guard reload.waitForExistence(timeout: 20), reveal(reload),
              picker.exists, !picker.isEnabled, save.exists, !save.isEnabled else {
            return XCTFail("A failed lookup must leave assignment editing disabled.")
        }
        print("QA_LOOPBACK_SUPPORT_ASSIGNMENT_BASELINE_BLOCKED")
        reload.tap()
        let editable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: picker)
        guard XCTWaiter.wait(for: [editable], timeout: 20) == .completed, reveal(picker) else {
            return XCTFail("Reload must expose the confirmed assignment.")
        }
        picker.tap()
        let unassigned = app.buttons["Unassigned"].firstMatch
        guard unassigned.waitForExistence(timeout: 10), unassigned.isHittable else {
            return XCTFail("The manager must be able to select Unassigned.")
        }
        unassigned.tap()
        guard reveal(save), save.isEnabled else {
            return XCTFail("Confirming unassignment must enable Save assignment.")
        }
        save.tap()
        let uncertain = app.staticTexts["The assignment couldn’t be confirmed. Retry to check the same request status."]
        guard uncertain.waitForExistence(timeout: 20), !picker.isEnabled else {
            return XCTFail("The response loss must keep the exact attempt and lock the picker.")
        }
        print("QA_LOOPBACK_SUPPORT_ASSIGNMENT_RETRY_LOCKED")
        app.buttons["Close support case"].tap()
        guard ticket.waitForExistence(timeout: 15), ticket.isHittable else {
            return XCTFail("The manager could not return to the Support queue.")
        }
        ticket.tap()
        let retryReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@ AND enabled == true", "Retry assignment update"), object: save
        )
        guard XCTWaiter.wait(for: [retryReady], timeout: 20) == .completed,
              !picker.isEnabled, reveal(save) else {
            return XCTFail("Reopening the case must recover the exact earlier assignment attempt.")
        }
        save.tap()
        let confirmed = app.staticTexts["Your update was recorded. The case assignment has since changed."]
        guard confirmed.waitForExistence(timeout: 20), picker.isEnabled, !save.isEnabled else {
            return XCTFail("The exact replay must display the intervening manager’s assignment.")
        }
        print("QA_LOOPBACK_SUPPORT_ASSIGNMENT_RECONCILED")
    }

    private struct LoopbackInstallmentDeliverablesFixture: Decodable {
        struct Creator: Decodable {
            let email: String
            let password: String
            let display_name: String
        }

        struct Deliverable: Decodable {
            let id: UUID
            let title: String
            let installment_sequence: Int
            let due_on: String

            var cardIdentifier: String { "creator-deliverable-card.\(id.uuidString.lowercased())" }
            var installmentIdentifier: String {
                "creator-deliverable-installment.\(id.uuidString.lowercased()).\(installment_sequence)"
            }
        }

        let gateway_url: String
        let creator: Creator
        let deal_id: UUID
        let deal_title: String
        let campaign_id: UUID
        let campaign_version: Int
        let contract_version: Int
        let brand_name: String
        let deliverables: [Deliverable]
    }

    @MainActor
    func testLoopbackCreatorOpensPinnedDeliverablesFromCalendar() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_CALENDAR_DELIVERABLES"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_CALENDAR_DELIVERABLES_FIXTURE"],
              let origin = environment["COSIGN_QA_LOOPBACK_CALENDAR_DELIVERABLES_ORIGIN"],
              origin.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only against the isolated Creator Calendar deliverables fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackInstallmentDeliverablesFixture.self,
            from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        guard fixture.gateway_url == origin, fixture.creator.email == "creator.calendar.qa@example.test",
              !fixture.creator.password.isEmpty, fixture.creator.display_name == "Calendar QA Creator",
              fixture.deal_title == "Loopback QA Calendar Brief", fixture.campaign_version == 1,
              fixture.deliverables.map(\.title) == ["First item", "Final item"] else {
            throw XCTSkip("Use the exact pinned Calendar brief and its two synthetic deliverables.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            return XCTFail("The disposable app must open at its signed-out entry.")
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else { return XCTFail("Use synthetic sign-in with signups off.") }
        email.tap()
        email.typeText(fixture.creator.email)
        password.tap()
        password.typeText(fixture.creator.password)
        guard signIn.isHittable, signIn.isEnabled else { return XCTFail("The synthetic Creator must be able to sign in.") }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              app.staticTexts[fixture.creator.display_name].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The signed-in Creator must reach Desk.")
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else { return XCTFail("Office must be reachable.") }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let calendar = app.buttons["creator-campaign-calendar-entry"]
        guard waitForWorkspaceRoute("Office", in: app), officeScroll.waitForExistence(timeout: 10),
              revealHeldCreatorAccountControl(calendar, in: officeScroll, above: office.frame.minY) else {
            return XCTFail("Office must expose the Calendar route.")
        }
        calendar.tap()
        let dealID = fixture.deal_id.uuidString.lowercased()
        let deadline = app.descendants(matching: .any)["creator-calendar-deadline-\(dealID)"].firstMatch
        let deliverables = app.buttons["creator-calendar-deliverables-\(dealID)"]
        guard waitForWorkspaceRoute("Calendar", in: app), deadline.waitForExistence(timeout: 20),
              deliverables.waitForExistence(timeout: 10), deliverables.isHittable,
              deliverables.label.contains("View deliverables") else {
            return XCTFail("The dated deal must show its own View deliverables action.")
        }
        XCTAssertFalse(app.buttons["creator-calendar-match-post-\(dealID)"].exists)
        deliverables.tap()
        let firstCard = app.descendants(matching: .any)[fixture.deliverables[0].cardIdentifier].firstMatch
        let finalCard = app.descendants(matching: .any)[fixture.deliverables[1].cardIdentifier].firstMatch
        guard firstCard.waitForExistence(timeout: 20), finalCard.exists,
              let viewport = app.scrollViews.allElementsBoundByIndex.last else {
            return XCTFail("Calendar must open the exact deal and its pinned deliverables.")
        }
        let scrolled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            firstCard.frame.intersects(viewport.frame)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [scrolled], timeout: 10), .completed,
                       "The Calendar action must scroll directly to the first deliverable.")
        XCTAssertTrue(app.staticTexts[fixture.deal_title].firstMatch.exists)
        XCTAssertTrue(firstCard.staticTexts[fixture.deliverables[0].title].exists)
        XCTAssertTrue(finalCard.staticTexts[fixture.deliverables[1].title].exists)
    }

    @MainActor
    func testLoopbackCreatorCalendarRevalidatesWhileOpen() async throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let creator_name: String
            let approved_deal_id: UUID
            let unchanged_deal_id: UUID
        }
        struct Audit: Decodable {
            let calendar_read_count: Int
            let reminder_calls: Int
            let provider_calls: Int
        }

        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_CALENDAR_REVALIDATION"] == "YES" else {
            throw XCTSkip("Run only against the isolated Creator Calendar revalidation fixture.")
        }
        guard let path = environment["COSIGN_QA_LOOPBACK_CALENDAR_REVALIDATION_FIXTURE"],
              let origin = environment["COSIGN_QA_LOOPBACK_CALENDAR_REVALIDATION_ORIGIN"],
              origin.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              let baseURL = URL(string: origin) else {
            return XCTFail("Provide the fixture path and a numeric loopback origin.")
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: path)
        guard let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 == 0 else {
            return XCTFail("The Calendar fixture must be readable only by its owner.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fixture.gateway_url == origin, fixture.email == "creator.calendar.qa@example.test",
              fixture.creator_name == "Calendar QA Creator", !fixture.password.isEmpty,
              fixture.approved_deal_id != fixture.unchanged_deal_id else {
            return XCTFail("Use the exact synthetic Creator and two distinct calendar deals.")
        }

        func control(_ path: String, method: String) async throws -> Audit {
            var request = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: 5)
            request.httpMethod = method
            let (body, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            return try JSONDecoder().decode(Audit.self, from: body)
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            return XCTFail("The disposable app must open at its signed-out entry.")
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else { return XCTFail("Use synthetic sign-in with signups off.") }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable, signIn.isEnabled else { return XCTFail("The synthetic Creator must be able to sign in.") }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              app.staticTexts[fixture.creator_name].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The signed-in Creator must reach Desk.")
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else { return XCTFail("Office must be reachable.") }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let calendar = app.buttons["creator-campaign-calendar-entry"]
        guard waitForWorkspaceRoute("Office", in: app), officeScroll.waitForExistence(timeout: 10),
              revealHeldCreatorAccountControl(calendar, in: officeScroll, above: office.frame.minY) else {
            return XCTFail("Office must expose the Calendar route.")
        }
        calendar.tap()

        func deadline(_ id: UUID) -> XCUIElement {
            app.descendants(matching: .any)["creator-calendar-deadline-\(id.uuidString.lowercased())"].firstMatch
        }

        let approved = deadline(fixture.approved_deal_id)
        let unchanged = deadline(fixture.unchanged_deal_id)
        guard waitForWorkspaceRoute("Calendar", in: app), approved.waitForExistence(timeout: 20),
              unchanged.waitForExistence(timeout: 10) else {
            return XCTFail("Calendar must initially show both exact deadlines.")
        }

        // Establish the opening reminder call before changing the fixture membership.
        var baseline = try await control("qa/calendar/audit", method: "GET")
        for _ in 0..<10 where baseline.reminder_calls == 0 {
            try await Task.sleep(for: .milliseconds(200))
            baseline = try await control("qa/calendar/audit", method: "GET")
        }
        XCTAssertEqual(baseline.reminder_calls, 1)
        let changed = try await control("qa/calendar/approve-deadline", method: "POST")
        XCTAssertGreaterThanOrEqual(changed.calendar_read_count, 1)

        let revalidated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: approved)
        let outcome = await XCTWaiter.fulfillment(of: [revalidated], timeout: 32)
        XCTAssertEqual(outcome, .completed, "The Brand-approved deadline must disappear without a swipe or route change.")
        XCTAssertTrue(waitForWorkspaceRoute("Calendar", in: app))
        XCTAssertTrue(unchanged.exists, "The untouched deadline must stay on the visible Calendar.")
        let audit = try await control("qa/calendar/audit", method: "GET")
        XCTAssertGreaterThan(audit.calendar_read_count, changed.calendar_read_count)
        XCTAssertEqual(audit.reminder_calls, changed.reminder_calls)
        XCTAssertEqual(audit.provider_calls, 0)
        print("QA_LOOPBACK_CALENDAR_AUTOMATIC_REVALIDATION")
    }

    @MainActor
    func testLoopbackCreatorReadsExactTestPaymentAdjustments() throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let creator_name: String
            let deal_title: String
            let brand_name: String
        }
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_TEST_ADJUSTMENTS"] == "YES",
              let path = environment["COSIGN_QA_LOOPBACK_TEST_ADJUSTMENTS_FIXTURE"],
              let origin = environment["COSIGN_QA_LOOPBACK_TEST_ADJUSTMENTS_ORIGIN"],
              origin.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the isolated Test installment payment records fixture.")
        }
        let fixture = try JSONDecoder().decode(
            Fixture.self, from: Data(contentsOf: URL(fileURLWithPath: path))
        )
        guard fixture.gateway_url == origin, fixture.email == "due.installments.creator@example.test",
              !fixture.password.isEmpty, fixture.creator_name == "Test Installments QA Creator",
              fixture.deal_title == "Loopback QA Test Installments", fixture.brand_name == "Loopback QA Test Studio" else {
            throw XCTSkip("Use only the designated synthetic deal and Creator.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            return XCTFail("The disposable app must open at signed-out entry.")
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            return XCTFail("The isolated app must allow sign-in with signup disabled.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable, signIn.isEnabled else {
            return XCTFail("The synthetic account must be able to sign in.")
        }
        signIn.tap()
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              app.staticTexts[fixture.creator_name].firstMatch.waitForExistence(timeout: 30) else {
            return XCTFail("The signed-in Creator must reach Desk.")
        }

        let deals = app.buttons["creator-destination-deals"]
        guard deals.waitForExistence(timeout: 10), deals.isHittable else {
            return XCTFail("The Creator Deals dock must be reachable.")
        }
        deals.tap()
        let workrooms = app.buttons.matching(NSPredicate(
            format: "label ENDSWITH %@", " for \(fixture.brand_name) — \(fixture.deal_title)"
        ))
        let workroom = workrooms.firstMatch
        let dealsScroll = app.scrollViews.firstMatch
        guard waitForWorkspaceRoute("Deals", in: app), dealsScroll.waitForExistence(timeout: 10),
              workroom.waitForExistence(timeout: 20), workrooms.count == 1,
              revealHeldCreatorAccountControl(workroom, in: dealsScroll, above: deals.frame.minY) else {
            return XCTFail("The synthetic deal must have one exact Creator workroom.")
        }
        workroom.tap()
        let views = app.descendants(matching: .any)
        let schedule = views["deal.payment.schedule"].firstMatch
        guard app.buttons["Back to my deals"].waitForExistence(timeout: 15), schedule.waitForExistence(timeout: 20),
              let viewport = app.scrollViews.allElementsBoundByIndex.last else {
            return XCTFail("The signed workroom must show its payment schedule.")
        }

        let expected = [
            (1, "Stripe Test payment reversed", "50.00", "9.00"),
            (2, "Stripe Test payment adjusted", "9.00", "50.00"),
        ]
        for (sequence, status, amount, otherAmount) in expected {
            let row = views["deal.payment.cycle.\(sequence)"].firstMatch
            guard row.waitForExistence(timeout: 15), revealHeldCreatorAccountControl(row, in: viewport) else {
                return XCTFail("Payment \(sequence) must be visible in the signed workroom.")
            }
            let label = row.label
            guard label.contains("Payment \(sequence)"), label.contains(status),
                  let amountAndDate = label.range(of: "Stripe Test adjustment: "),
                  label[amountAndDate.upperBound...].contains(amount),
                  !label[amountAndDate.upperBound...].contains(otherAmount) else {
                return XCTFail("Each installment must show only its own verified Test adjustment amount and status.")
            }
            print("QA_LOOPBACK_TEST_ADJUSTMENT_VISIBLE_\(sequence)")
        }
        XCTAssertFalse(app.buttons["deal.payment.collect-test"].exists)
    }

    @MainActor
    func testLoopbackCreatorReadsEachSignedDeliverableInstallment() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_SIGNED_INSTALLMENTS"] == "YES",
              let fixturePath = environment["COSIGN_QA_LOOPBACK_SIGNED_INSTALLMENTS_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the exact isolated signed deliverables fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackInstallmentDeliverablesFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        let deliverables = fixture.deliverables.sorted { $0.installment_sequence < $1.installment_sequence }
        guard fixture.gateway_url == "http://127.0.0.1:60047",
              fixture.creator.email == "installment.qa.creator@example.test", !fixture.creator.password.isEmpty,
              fixture.creator.display_name == "Installment QA Creator",
              fixture.deal_id.uuidString.lowercased() == "bd600000-0000-4000-8000-000000000001",
              fixture.campaign_id.uuidString.lowercased() == "bd300000-0000-4000-8000-000000000001",
              fixture.deal_title == "Loopback QA Weekly Deliverables", fixture.brand_name.hasPrefix("Loopback QA"),
              fixture.campaign_version == 1, fixture.contract_version == 1,
              deliverables.map(\.installment_sequence) == [1, 2],
              deliverables.map(\.title) == ["Product demo cut", "Final edit package"],
              deliverables.map(\.due_on) == ["2026-12-09", "2026-12-16"],
              Set(deliverables.map(\.id)).count == 2 else {
            throw XCTSkip("Use only the two exact signed deliverables and their synthetic Creator.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            XCTFail("The isolated build must open its signed-out entry on a fresh device.")
            return
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            XCTFail("Isolated sign-in must be available with signup off.")
            return
        }
        email.tap()
        email.typeText(fixture.creator.email)
        password.tap()
        password.typeText(fixture.creator.password)
        guard signIn.isHittable, signIn.isEnabled else {
            XCTFail("The synthetic Creator must be able to sign in.")
            return
        }
        signIn.tap()
        let creatorName = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", fixture.creator.display_name)
        ).firstMatch
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              creatorName.waitForExistence(timeout: 30) else {
            XCTFail("The signed-in account must reach the exact completed Creator Desk.")
            return
        }

        let deals = app.buttons["creator-destination-deals"]
        guard deals.waitForExistence(timeout: 10), deals.isHittable else {
            XCTFail("Creator Deals must be reachable from the Desk.")
            return
        }
        deals.tap()
        let matchingWorkrooms = app.buttons.matching(NSPredicate(
            format: "label ENDSWITH %@", " for \(fixture.brand_name) — \(fixture.deal_title)"
        ))
        let workroom = matchingWorkrooms.firstMatch
        let dealsScroll = app.scrollViews.firstMatch
        guard waitForWorkspaceRoute("Deals", in: app), dealsScroll.waitForExistence(timeout: 10),
              workroom.waitForExistence(timeout: 20), matchingWorkrooms.count == 1,
              revealHeldCreatorAccountControl(workroom, in: dealsScroll, above: deals.frame.minY) else {
            XCTFail("Deals must show just one workroom for this signed fixture and Brand.")
            return
        }
        workroom.tap()
        let brief = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Campaign brief version \(fixture.campaign_version)")
        ).firstMatch
        guard app.buttons["Back to my deals"].waitForExistence(timeout: 15),
              app.staticTexts[fixture.deal_title].firstMatch.waitForExistence(timeout: 15),
              brief.waitForExistence(timeout: 15), let workroomScroll = app.scrollViews.allElementsBoundByIndex.last else {
            XCTFail("The Creator must open the exact pinned campaign brief before reading deliverables.")
            return
        }
        print("QA_LOOPBACK_INSTALLMENT_WORKROOM")

        func show(_ label: XCUIElement) -> Bool {
            for _ in 0..<12 {
                let viewport = workroomScroll.frame
                let frame = label.exists ? label.frame : .zero
                if !frame.isEmpty, frame.minY >= viewport.minY + 20, frame.maxY < viewport.maxY - 12 {
                    return true
                }
                if !frame.isEmpty && frame.midY < viewport.midY { workroomScroll.swipeDown(velocity: .slow) }
                else { workroomScroll.swipeUp(velocity: .slow) }
            }
            return false
        }

        let allLabels = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator-deliverable-installment.")
        )
        let dates = ["Dec 9, 2026", "Dec 16, 2026"]
        for (index, item) in deliverables.enumerated() {
            let ownCard = app.descendants(matching: .any)[item.cardIdentifier].firstMatch
            let title = ownCard.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", item.title)
            ).firstMatch
            let label = ownCard.descendants(matching: .any)[item.installmentIdentifier].firstMatch
            let otherItem = deliverables[1 - index]
            let crossedLabel = ownCard.descendants(matching: .any)[otherItem.installmentIdentifier].firstMatch
            guard ownCard.waitForExistence(timeout: 20), title.exists,
                  label.waitForExistence(timeout: 15),
                  label.label == "Installment \(item.installment_sequence) of 2 · Scheduled payment \(dates[index])",
                  !crossedLabel.exists, show(label) else {
                print("QA_LOOPBACK_INSTALLMENT_CARD_STATE sequence=\(item.installment_sequence) card=\(ownCard.exists) title=\(title.exists) exact=\(label.exists) visibleLabels=\(allLabels.count)")
                XCTFail("Each deliverable card must show only its own signed installment number and payment date.")
                return
            }
            print("QA_LOOPBACK_INSTALLMENT_EXACT_\(item.installment_sequence)")
        }
        XCTAssertEqual(Set(allLabels.allElementsBoundByIndex.map(\.identifier)), Set(deliverables.map(\.installmentIdentifier)))
    }

    private struct LoopbackWalletHoldFixture: Decodable {
        struct Creator: Decodable {
            let id: UUID
            let email: String
            let password: String
            let display_name: String
        }

        struct Withdrawal: Decodable {
            let id: UUID
            let amount_minor: Int
            let currency_code: String
            let status: String

            var rowIdentifier: String { "creator.wallet.activity.\(id.uuidString)" }
        }

        let gateway_url: String
        let creator: Creator
        let open: Withdrawal
        let closed: Withdrawal
        let other_open: Withdrawal
    }

    @MainActor
    func testLoopbackCreatorReadsOnlyOwnOpenWalletWithdrawalHold() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_WALLET_HOLD"] == "YES",
              let fixturePath = environment["COSIGN_QA_LOOPBACK_WALLET_HOLD_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only with the isolated loopback wallet hold fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackWalletHoldFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.gateway_url == "http://127.0.0.1:54321",
              fixture.creator.id.uuidString.lowercased() == "bc000000-0000-4000-8000-000000000001",
              fixture.creator.email == "wallet.hold.creator@example.test", !fixture.creator.password.isEmpty,
              fixture.creator.display_name == "Wallet Hold QA Creator",
              fixture.open.id.uuidString.lowercased() == "bc600000-0000-4000-8000-000000000001",
              fixture.closed.id.uuidString.lowercased() == "bc600000-0000-4000-8000-000000000002",
              fixture.other_open.id.uuidString.lowercased() == "bc600000-0000-4000-8000-000000000003",
              fixture.open.status == "requested", fixture.closed.status == "cancelled",
              fixture.other_open.status == "requested",
              fixture.open.amount_minor == 2400, fixture.closed.amount_minor == 1300,
              fixture.other_open.amount_minor == 5700,
              [fixture.open, fixture.closed, fixture.other_open].allSatisfy({ $0.currency_code.lowercased() == "usd" }) else {
            throw XCTSkip("Use only the exact open, closed, and other-owner synthetic wallet records.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            XCTFail("The isolated app must open the signed-out intro before native account access.")
            return
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            XCTFail("Isolated sign-in must be available with account creation off.")
            return
        }
        email.tap()
        email.typeText(fixture.creator.email)
        password.tap()
        password.typeText(fixture.creator.password)
        guard signIn.isHittable, signIn.isEnabled else {
            XCTFail("The synthetic Creator credentials must enable native sign-in.")
            return
        }
        signIn.tap()
        let creatorName = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", fixture.creator.display_name)
        ).firstMatch
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              creatorName.waitForExistence(timeout: 30) else {
            XCTFail("The signed-in fixture must reach the exact completed Creator Desk.")
            return
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else {
            XCTFail("Creator Office must be reachable from Desk.")
            return
        }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let accountData = app.buttons["creator-office.account-data"]
        guard waitForWorkspaceRoute("Office", in: app), officeScroll.waitForExistence(timeout: 10),
              revealHeldCreatorAccountControl(accountData, in: officeScroll, above: office.frame.minY) else {
            XCTFail("Office must expose Account & data above its fixed dock.")
            return
        }
        accountData.tap()
        let accountScroll = app.scrollViews["account-lifecycle.scroll-view"]
        let preflight = app.descendants(matching: .any)["settings-deletion-preflight"].firstMatch
        let hold = app.buttons["settings-deletion-withdrawal-holds"].firstMatch
        guard accountScroll.waitForExistence(timeout: 10), preflight.waitForExistence(timeout: 20),
              preflight.label == "Before deletion can proceed: 1 wallet withdrawal needs to be cancelled or resolved.",
              revealHeldCreatorAccountControl(hold, in: accountScroll), hold.isEnabled else {
            XCTFail("Account & data must present the fixture’s exact one open wallet withdrawal hold.")
            return
        }
        let originalPreflight = preflight.label
        print("QA_LOOPBACK_WALLET_HOLD_PREFLIGHT")
        hold.tap()

        let sheet = app.scrollViews["account-deletion-withdrawal-holds"].firstMatch
        let nav = app.navigationBars["Wallet withdrawals"]
        let heading = app.staticTexts["Pending withdrawals"].firstMatch
        let row = app.descendants(matching: .any)[fixture.open.rowIdentifier].firstMatch
        let closed = app.descendants(matching: .any)[fixture.closed.rowIdentifier].firstMatch
        let other = app.descendants(matching: .any)[fixture.other_open.rowIdentifier].firstMatch
        let walletRows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator.wallet.activity.")
        )
        guard nav.waitForExistence(timeout: 12), sheet.waitForExistence(timeout: 10), heading.exists,
              row.waitForExistence(timeout: 20), row.label.contains("Withdrawal requested"),
              row.label.contains("Requested"), row.label.contains("USD"), row.label.contains("24.00"),
              row.label.contains("Quoted payout"),
              Set(walletRows.allElementsBoundByIndex.map(\.identifier)) == [fixture.open.rowIdentifier],
              !closed.exists, !other.exists else {
            let requested = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "Withdrawal requested")
            ).firstMatch
            let inheritedWalletID = requested.exists && requested.identifier == "creator.wallet.activity"
            print("QA_LOOPBACK_WALLET_HOLD_SHEET_STATE nav=\(nav.exists) sheet=\(sheet.exists) heading=\(heading.exists) exact=\(row.exists) requested=\(requested.exists) rows=\(walletRows.count) inheritedWalletID=\(inheritedWalletID) loadError=\(app.staticTexts["Wallet activity couldn’t load."].exists) loading=\(app.staticTexts["Loading wallet activity…"].exists) empty=\(app.staticTexts["No pending withdrawals."].exists)")
            XCTFail("The pending sheet must show only the signed-in Creator’s exact open withdrawal.")
            return
        }
        let actions = [
            "Cancel withdrawal", "Cancel withdrawal request", "Request withdrawal", "Review withdrawal",
            "Transactions", "Withdrawals", "Load older activity",
            "Confirm withdrawal", "Start test payout", "Request account deletion", "Confirm account deletion",
            "settings-deletion-request", "settings-deletion-confirm", "settings-deletion-cancel",
            "creator.wallet.withdrawal-review", "creator.wallet.withdrawal-confirm",
            "creator.wallet.withdrawal-history.start-test-payout",
        ]
        guard actions.allSatisfy({ !sheet.buttons[$0].exists && !nav.buttons[$0].exists }) else {
            XCTFail("The hold sheet must expose no payment, withdrawal, cancellation or account deletion action.")
            return
        }
        print("QA_LOOPBACK_WALLET_HOLD_EXACT_READ_ONLY_ROW")

        let done = nav.buttons["Done"].firstMatch
        guard done.exists, done.isHittable else {
            XCTFail("The wallet hold sheet must offer Done back to Account & data.")
            return
        }
        done.tap()
        guard sheet.waitForNonExistence(timeout: 10), !row.exists else {
            XCTFail("Done must dismiss the private wallet hold sheet and row.")
            return
        }
        assertHeldCreatorAccountPreflight(app, preflight: preflight, originalHold: originalPreflight)
        XCTAssertTrue(hold.exists && hold.isEnabled, "The same open withdrawal remains in the refreshed preflight.")
        print("QA_LOOPBACK_WALLET_HOLD_RECONCILED")
    }

    private struct LoopbackNotificationBatchFixture: Decodable {
        let gateway_url: String
        let email: String
        let password: String
        let display_name: String
        let first_notice_id: UUID
        let second_page_notice_id: UUID
        let unloaded_notice_id: UUID
    }

    @MainActor
    func testLoopbackCreatorMarksOnlyLoadedNotificationsRead() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_NOTIFICATION_BATCH"] == "YES",
              let fixturePath = environment["COSIGN_QA_LOOPBACK_NOTIFICATION_BATCH_FIXTURE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Use only the private loopback notification fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackNotificationBatchFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.gateway_url == "http://127.0.0.1:60247",
              fixture.email == "notification.batch.creator@example.test",
              fixture.display_name == "Loopback Notification Creator", !fixture.password.isEmpty,
              Set([fixture.first_notice_id, fixture.second_page_notice_id, fixture.unloaded_notice_id]).count == 3 else {
            throw XCTSkip("The test is scoped to the isolated synthetic notification feed.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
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
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            XCTFail("The loopback email sign-in controls were unavailable.")
            return
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        guard signIn.isHittable, signIn.isEnabled else {
            XCTFail("The isolated sign-in could not start.")
            return
        }
        signIn.tap()
        let creatorName = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", fixture.display_name)
        ).firstMatch
        let bell = app.buttons["creator-notifications-link"].firstMatch
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15),
              creatorName.waitForExistence(timeout: 30), bell.waitForExistence(timeout: 15), bell.isHittable else {
            XCTFail("The exact synthetic Creator Desk or Notification bell did not load.")
            return
        }
        bell.tap()
        let elements = app.descendants(matching: .any)
        let items = elements["notification-feed.items"].firstMatch
        let feed = app.scrollViews.containing(NSPredicate(format: "identifier == %@", "notification-feed.items")).firstMatch
        let count = elements["notification-feed.unread-count"].firstMatch
        guard waitForWorkspaceRoute("Notifications", in: app), items.waitForExistence(timeout: 20), feed.exists,
              count.waitForExistence(timeout: 15), count.label.contains("41 unread") else {
            XCTFail("The Creator feed must report all 41 unread notices before pagination.")
            return
        }
        print("QA_LOOPBACK_NOTIFICATION_BATCH_INITIAL_COUNT_41")

        func notice(_ id: UUID) -> XCUIElement {
            elements["notification-feed.open.support_ticket_reply.\(id.uuidString.lowercased())"].firstMatch
        }

        let secondPageNotice = notice(fixture.second_page_notice_id)
        let unloadedNotice = notice(fixture.unloaded_notice_id)
        let startNotice = notice(fixture.first_notice_id)
        guard startNotice.exists, !secondPageNotice.exists, !unloadedNotice.exists else {
            XCTFail("Only the initial page may be present before Load more.")
            return
        }
        let loadMore = feed.buttons["Load more notifications"].firstMatch
        for _ in 0..<16 where !loadMore.isHittable { feed.swipeUp(velocity: .fast) }
        guard loadMore.isHittable, loadMore.isEnabled else {
            XCTFail("The notification footer must offer Load more.")
            return
        }
        loadMore.tap()
        guard secondPageNotice.waitForExistence(timeout: 15), !unloadedNotice.exists else {
            XCTFail("Load more must expose the next page and leave the third page unloaded.")
            return
        }
        print("QA_LOOPBACK_NOTIFICATION_BATCH_SECOND_PAGE")

        let markLoaded = feed.buttons["notification-feed.mark-loaded-read"].firstMatch
        let profileControl = app.buttons["Edit Creator profile"].firstMatch
        func markIsBelowPinnedHeader() -> Bool {
            guard markLoaded.exists, markLoaded.isHittable, markLoaded.isEnabled, profileControl.exists else {
                return false
            }
            return markLoaded.frame.minY >= profileControl.frame.maxY + 4
                && feed.frame.contains(markLoaded.frame)
        }
        for _ in 0..<16 where !markIsBelowPinnedHeader() { feed.swipeDown(velocity: .slow) }
        guard markIsBelowPinnedHeader(), waitForWorkspaceRoute("Notifications", in: app) else {
            XCTFail("Mark loaded as read must be fully visible beneath the pinned header after pagination.")
            return
        }
        print("QA_LOOPBACK_NOTIFICATION_BATCH_SAFE_TAP markY=\(markLoaded.frame.midY) headerBottom=\(profileControl.frame.maxY)")
        markLoaded.tap()
        guard waitForWorkspaceRoute("Notifications", in: app, timeout: 3) else {
            XCTFail("Tapping Mark loaded as read must keep the Notification feed open.")
            return
        }
        let readback = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND label CONTAINS %@", "3 unread"),
            object: count
        )
        guard XCTWaiter.wait(for: [readback], timeout: 20) == .completed else {
            XCTFail("Only the 3 unloaded unread notices should remain after the batch receipt.")
            return
        }
        XCTAssertFalse(unloadedNotice.exists)
        XCTAssertFalse(markLoaded.exists, "Every loaded unread notice should have the applied receipt.")
        print("QA_LOOPBACK_NOTIFICATION_BATCH_REMAINING_COUNT_3")
    }

    private struct LoopbackDealPostFixture: Decodable {
        struct Creator: Decodable {
            let email: String
            let password: String
            let display_name: String
        }

        struct Post: Decodable {
            let connection_id: UUID
            let handle: String
            let content_id: String
            let url: URL

            var accessibilityID: String {
                "creator-campaign-post.instagram:\(connection_id.uuidString.lowercased()):\(content_id)"
            }
        }

        let gateway_url: String
        let creator: Creator
        let deal_id: UUID
        let campaign_version: Int
        let deal_title: String
        let brand_name: String
        let selected: Post
        let unselected: Post
    }

    @MainActor
    func testLoopbackCreatorCanLinkCachedInstagramPostFromUndatedDeal() throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_DEAL_POST_LINK"] == "YES",
              let fixturePath = environment["COSIGN_QA_LOOPBACK_DEAL_POST_FIXTURE"],
              let expectedOrigin = environment["COSIGN_QA_LOOPBACK_DEAL_POST_ORIGIN"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run this mutation only with the exact isolated loopback deal fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackDealPostFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.gateway_url == expectedOrigin,
              expectedOrigin.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              fixture.creator.email == "deal.matcher.creator@example.test", !fixture.creator.password.isEmpty,
              fixture.creator.display_name == "Deal Matcher QA Creator", fixture.campaign_version > 0,
              fixture.deal_title == "Loopback QA Undated Instagram Brief", fixture.brand_name == "Loopback QA Studio",
              fixture.selected.handle == "qa_selected_instagram", fixture.unselected.handle == "qa_unselected_instagram",
              fixture.selected.content_id == "178906000000101", fixture.unselected.content_id == "178906000000102",
              fixture.selected.connection_id != fixture.unselected.connection_id,
              fixture.selected.url.absoluteString == "https://www.instagram.com/p/QALoopbackSelected01/",
              fixture.unselected.url.absoluteString == "https://www.instagram.com/p/QALoopbackUnselected02/" else {
            throw XCTSkip("Use only the designated synthetic Creator, deal and two cached account posts.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else {
            XCTFail("The isolated app must open its signed-out intro before using synthetic credentials.")
            return
        }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            XCTFail("Isolated sign-in must be available with account creation off.")
            return
        }
        email.tap()
        email.typeText(fixture.creator.email)
        password.tap()
        password.typeText(fixture.creator.password)
        guard signIn.isHittable, signIn.isEnabled else {
            XCTFail("The synthetic credentials must enable the native sign-in.")
            return
        }
        signIn.tap()
        let creatorName = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", fixture.creator.display_name)
        ).firstMatch
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("The Simulator password prompt must clear before checking the exact Creator Desk.")
            return
        }
        guard creatorName.waitForExistence(timeout: 30) else {
            print("QA_LOOPBACK_DEAL_POST_SIGN_IN_STATE workspaceFailure=\(app.staticTexts["workspaceLoadFailureTitle"].exists) authFailure=\(app.staticTexts["authErrorMessage"].exists) desk=\(app.buttons["creator-destination-desk"].exists) setup=\(app.buttons["creatorSetupDeskResume"].exists)")
            XCTFail("The signed-in account must reach the exact completed Creator Desk.")
            return
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10), office.isHittable else {
            XCTFail("The Creator Office dock must be reachable before checking Calendar.")
            return
        }
        office.tap()
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let calendar = app.buttons["creator-campaign-calendar-entry"]
        guard waitForWorkspaceRoute("Office", in: app), officeScroll.waitForExistence(timeout: 10),
              revealHeldCreatorAccountControl(calendar, in: officeScroll, above: office.frame.minY) else {
            XCTFail("Office must expose the Campaign calendar entry above the dock.")
            return
        }
        calendar.tap()
        let emptyCalendar = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "No campaign deadlines yet.")
        ).firstMatch
        let dealID = fixture.deal_id.uuidString.lowercased()
        guard waitForWorkspaceRoute("Calendar", in: app), emptyCalendar.waitForExistence(timeout: 20),
              !app.descendants(matching: .any)["creator-calendar-deadline-\(dealID)"].exists,
              !app.buttons["creator-calendar-match-post-\(dealID)"].exists else {
            XCTFail("The undated deal must not appear in the settled Calendar.")
            return
        }
        print("QA_LOOPBACK_DEAL_POST_DATELESS_CALENDAR")

        let deals = app.buttons["creator-destination-deals"]
        guard deals.waitForExistence(timeout: 10), deals.isHittable else {
            XCTFail("The Creator Deals dock must be reachable from Calendar.")
            return
        }
        deals.tap()
        let exactWorkrooms = app.buttons.matching(NSPredicate(
            format: "label ENDSWITH %@", " for \(fixture.brand_name) — \(fixture.deal_title)"
        ))
        let workroom = exactWorkrooms.firstMatch
        let dealsScroll = app.scrollViews.firstMatch
        guard waitForWorkspaceRoute("Deals", in: app), dealsScroll.waitForExistence(timeout: 10),
              workroom.waitForExistence(timeout: 20), exactWorkrooms.count == 1,
              revealHeldCreatorAccountControl(workroom, in: dealsScroll, above: deals.frame.minY) else {
            XCTFail("Deals must expose exactly one route into the seeded Brand’s existing deal.")
            return
        }
        workroom.tap()
        let brief = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Campaign brief version \(fixture.campaign_version)")
        ).firstMatch
        let startMatcher = app.buttons["creator-deal-match-posts"]
        guard app.buttons["Back to my deals"].waitForExistence(timeout: 15),
              app.staticTexts[fixture.deal_title].firstMatch.waitForExistence(timeout: 20),
              brief.waitForExistence(timeout: 10), startMatcher.waitForExistence(timeout: 15),
              let workroomScroll = app.scrollViews.allElementsBoundByIndex.last,
              revealHeldCreatorAccountControl(startMatcher, in: workroomScroll), startMatcher.isEnabled else {
            XCTFail("The exact pinned deal must offer a reachable Match Instagram posts action.")
            return
        }
        startMatcher.tap()

        let matcher = app.navigationBars["Match Instagram posts"]
        let selectedCard = app.descendants(matching: .any)[fixture.selected.accessibilityID].firstMatch
        let unselectedCard = app.descendants(matching: .any)[fixture.unselected.accessibilityID].firstMatch
        let selectedHandle = app.staticTexts[fixture.selected.handle].firstMatch
        let unselectedHandle = app.staticTexts[fixture.unselected.handle].firstMatch
        let linkActions = app.buttons.matching(NSPredicate(format: "label == %@", "Link post to campaign"))
        let exactLink = selectedCard.buttons["Link post to campaign"].firstMatch
        let linked = selectedCard.staticTexts["Linked"].firstMatch
        let externalLink = selectedCard.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Open post on Instagram")
        ).firstMatch
        guard matcher.waitForExistence(timeout: 15), selectedHandle.waitForExistence(timeout: 20),
              selectedCard.waitForExistence(timeout: 10), externalLink.exists,
              !unselectedHandle.exists, !unselectedCard.exists, !linked.exists,
              !app.buttons["Enable post access"].exists,
              exactLink.waitForExistence(timeout: 10), linkActions.count == 1,
              let matcherScroll = app.scrollViews.allElementsBoundByIndex.last,
              revealHeldCreatorAccountControl(exactLink, in: matcherScroll), exactLink.isEnabled else {
            XCTFail("Only the selected account’s exact verified cached post should be offered for linking.")
            return
        }
        print("QA_LOOPBACK_DEAL_POST_EXACT_CANDIDATE")
        exactLink.tap()
        print("QA_LOOPBACK_DEAL_POST_SUBMITTED")

        guard linked.waitForExistence(timeout: 20), externalLink.exists,
              !exactLink.exists, !unselectedCard.exists, !selectedCard.staticTexts["Late"].exists else {
            XCTFail("After one submit, the same exact cached post must show Linked rather than Late.")
            return
        }
        print("QA_LOOPBACK_DEAL_POST_SAME_CARD_LINKED")
    }

    private struct LoopbackBrandInvitationFixture: Decodable {
        struct Actor: Decodable {
            let id: UUID
            let email: String
            let password: String
        }

        let gateway_url: String
        let workspace_id: UUID
        let workspace_name: String
        let invitation_link: String
        let applicant: Actor
        let mismatch: Actor
    }

    @MainActor
    func testLoopbackRoleFreeAccountCannotAcceptAnotherBrandsInvitation() throws {
        try exerciseLoopbackBrandInvitation(expectedDenial: true)
    }

    @MainActor
    func testLoopbackRoleFreeAccountCanJoinInvitingBrandWorkspace() throws {
        try exerciseLoopbackBrandInvitation(expectedDenial: false)
    }

    @MainActor
    private func exerciseLoopbackBrandInvitation(expectedDenial: Bool) throws {
        let environment = ProcessInfo.processInfo.environment
        guard environment["COSIGN_QA_LOOPBACK_BRAND_INVITE_ACTION"] == (expectedDenial ? "mismatch" : "accept"),
              let fixturePath = environment["COSIGN_QA_LOOPBACK_BRAND_INVITE_FIXTURE"],
              let expectedOrigin = environment["COSIGN_QA_LOOPBACK_BRAND_INVITE_ORIGIN"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int, permissions & 0o077 == 0 else {
            throw XCTSkip("Run only the selected native case with an isolated Brand invitation fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackBrandInvitationFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.gateway_url == expectedOrigin,
              expectedOrigin.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              fixture.workspace_name == "Loopback QA Brand Desk",
              fixture.applicant.id != fixture.mismatch.id,
              fixture.applicant.email == "brand.invite.applicant@example.test",
              fixture.mismatch.email == "brand.invite.mismatch@example.test",
              !fixture.applicant.password.isEmpty, !fixture.mismatch.password.isEmpty,
              let origin = URLComponents(string: expectedOrigin),
              let invitation = URLComponents(string: fixture.invitation_link),
              invitation.scheme == origin.scheme, invitation.host == origin.host, invitation.port == origin.port,
              invitation.path == "/app/brand/team", invitation.user == nil, invitation.password == nil,
              invitation.queryItems?.first(where: { $0.name == "workspace" })?.value
                .flatMap(UUID.init(uuidString:)) == fixture.workspace_id,
              let fragment = invitation.fragment,
              let token = URLComponents(string: "?\(fragment)")?.queryItems?.first(where: { $0.name == "token" })?.value,
              token.range(of: #"^[A-Za-z0-9_-]{43}$"#, options: .regularExpression) != nil else {
            throw XCTSkip("The selected fixture must match the seeded workspace and both synthetic sign-ins.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        let intro = app.staticTexts["Creator partnerships"]
        let continueButton = app.buttons["Continue"]
        guard intro.waitForExistence(timeout: 15), continueButton.isHittable else {
            XCTFail("The isolated app must open the signed-out intro on a new device.")
            return
        }
        continueButton.tap()
        continueWithEmailWhenNeeded(in: app)

        let actor = expectedDenial ? fixture.mismatch : fixture.applicant
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        let signIn = app.buttons["authSignInButton"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
              !app.buttons["Create account"].exists else {
            XCTFail("A fresh isolated fixture must expose sign-in with signup disabled.")
            return
        }
        email.tap()
        email.typeText(actor.email)
        password.tap()
        password.typeText(actor.password)
        guard signIn.isHittable, signIn.isEnabled else {
            XCTFail("The synthetic credentials must enable the native password sign-in.")
            return
        }
        signIn.tap()
        let roleChooser = app.staticTexts["Choose your role"]
        let join = app.buttons["onboarding.role.join-brand-workspace"]
        let personalBrandSetup = app.textFields["Company name"]
        let brandDesk = app.buttons["brand-destination-desk"]
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 8),
              roleChooser.waitForExistence(timeout: 30), !brandDesk.exists,
              !personalBrandSetup.exists else {
            XCTFail("The role-free account must reach the role chooser before any workspace is assigned.")
            return
        }
        let roleScroll = app.scrollViews.firstMatch
        let roleContinue = app.buttons["onboarding.role.continue"]
        guard roleScroll.exists, roleContinue.exists,
              revealHeldCreatorAccountControl(join, in: roleScroll, above: roleContinue.frame.minY) else {
            XCTFail("The role chooser must expose a separate Join a Brand workspace action.")
            return
        }
        print("QA_LOOPBACK_BRAND_INVITE_ROLE_CHOOSER")
        join.tap()
        let inputID = "brand.team-members.invitation-link"
        let input = app.secureTextFields[inputID].firstMatch
        let accept = app.buttons["brand.team-members.accept-invitation"].firstMatch
        guard app.navigationBars["Join a Brand workspace"].waitForExistence(timeout: 12),
              input.waitForExistence(timeout: 10), input.isHittable, !app.textFields[inputID].exists,
              accept.waitForExistence(timeout: 10), !accept.isEnabled, !personalBrandSetup.exists else {
            XCTFail("Joining a Brand must show secure link input and disable submission before entry.")
            return
        }
        input.tap()
        input.typeText(fixture.invitation_link)
        if !accept.isHittable {
            app.swipeUp(velocity: .slow)
        }
        guard accept.isHittable, accept.isEnabled else {
            XCTFail("The exact isolated invitation link must enable the native acceptance control.")
            return
        }
        accept.tap()
        print("QA_LOOPBACK_BRAND_INVITE_SUBMITTED")

        let error = app.staticTexts["onboarding.brand-invitation.error"]
        if expectedDenial {
            guard error.waitForExistence(timeout: 20),
                  error.label == "Sign in with the verified email address that received this invitation.",
                  !brandDesk.exists, !personalBrandSetup.exists else {
                XCTFail("The mismatched verified email must receive denial without acquiring a workspace.")
                return
            }
            print("QA_LOOPBACK_BRAND_INVITE_MISMATCH_DENIED")
        } else {
            let workspace = app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", fixture.workspace_name)
            ).firstMatch
            guard workspace.waitForExistence(timeout: 30), brandDesk.waitForExistence(timeout: 12),
                  waitForWorkspaceRoute("Desk", in: app), !personalBrandSetup.exists, !roleChooser.exists,
                  !input.exists, !error.exists else {
                XCTFail("The intended recipient must enter the exact existing Brand Desk without personal Brand setup.")
                return
            }
            print("QA_LOOPBACK_BRAND_INVITE_DESK_OPENED")
        }
    }

    private struct LoopbackCircleFixture: Decodable {
        struct Actor: Decodable {
            let id: UUID
            let email: String
            let password: String
            let display_name: String
        }

        let gateway_url: String
        let circle_id: UUID
        let circle_name: String
        let owner: Actor
        let applicant: Actor
    }

    @MainActor
    func testLoopbackCreatorCanRequestAndApproveCircleJoin() throws {
        let environment = ProcessInfo.processInfo.environment
        let resumePending = environment["COSIGN_QA_LOOPBACK_CIRCLE_RESUME_PENDING"] == "YES"
        guard let fixturePath = environment["COSIGN_QA_LOOPBACK_CIRCLE_FIXTURE"],
              let expectedGateway = environment["COSIGN_QA_LOOPBACK_CIRCLE_ORIGIN"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: fixturePath),
              let permissions = attributes[.posixPermissions] as? Int,
              permissions & 0o077 == 0 else {
            throw XCTSkip("Run this Circle workflow only with the private, isolated loopback fixture.")
        }
        let fixture = try JSONDecoder().decode(
            LoopbackCircleFixture.self, from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.gateway_url == expectedGateway,
              expectedGateway.range(of: #"^http://127\.0\.0\.1:[0-9]{4,5}$"#, options: .regularExpression) != nil,
              fixture.circle_name == "Loopback QA Circle",
              fixture.owner.display_name == "Circle QA Owner", fixture.applicant.display_name == "Circle QA Applicant",
              fixture.owner.id != fixture.applicant.id, fixture.owner.email != fixture.applicant.email,
              [fixture.owner, fixture.applicant].allSatisfy({
                  $0.email.hasSuffix("@example.test") && !$0.password.isEmpty
              }) else {
            throw XCTSkip("The fixture did not match the two synthetic local Creators and seeded Circle.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
            "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15) else {
            XCTFail("The isolated app did not reach its signed-out entry.")
            return
        }
        app.buttons["Continue"].tap()

        func signIn(_ actor: LoopbackCircleFixture.Actor) -> Bool {
            continueWithEmailWhenNeeded(in: app)
            let email = app.textFields["Email address"]
            let password = app.secureTextFields["Password"]
            guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10),
                  !app.buttons["Create account"].exists else { return false }
            email.tap()
            if let current = email.value as? String, current.contains("@") {
                email.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
            }
            email.typeText(actor.email)
            password.tap()
            password.typeText(actor.password)
            app.buttons["Sign in"].tap()
            guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 8) else { return false }
            let heading = app.descendants(matching: .any).matching(
                NSPredicate(format: "label == %@", actor.display_name)
            ).firstMatch
            guard heading.waitForExistence(timeout: 30) else {
                print("QA_LOOPBACK_CIRCLE_SIGN_IN_STATE workspaceFailure=\(app.staticTexts["workspaceLoadFailureTitle"].exists) authFailure=\(app.staticTexts["authErrorMessage"].exists) signIn=\(app.staticTexts["authScreenTitle"].exists) setup=\(app.buttons["creatorSetupDeskResume"].exists) desk=\(app.buttons["creator-destination-desk"].exists) community=\(app.buttons["creator-destination-community"].exists) profile=\(app.buttons["Edit Creator profile"].exists)")
                return false
            }
            return true
        }

        let communityScroll = app.scrollViews["creator-community-scroll"]
        func reveal(_ control: XCUIElement) -> Bool {
            for _ in 0..<16 {
                let frame = control.exists ? control.frame : .zero
                let viewport = communityScroll.frame
                if !frame.isEmpty, frame.midY > viewport.minY + 12,
                   frame.midY < viewport.maxY - 40, control.isHittable { return true }
                if !frame.isEmpty, frame.midY < viewport.midY { communityScroll.swipeDown(velocity: .slow) }
                else { communityScroll.swipeUp(velocity: .slow) }
            }
            return false
        }

        func openDirectory() -> Bool {
            let community = app.buttons["creator-destination-community"]
            guard community.waitForExistence(timeout: 12), community.isHittable else { return false }
            community.tap()
            let circles = app.buttons["creator-community-section-circles"]
            guard circles.waitForExistence(timeout: 12), circles.isHittable else { return false }
            circles.tap()
            return communityScroll.waitForExistence(timeout: 12)
                && app.staticTexts["creator-circle-directory-heading"].waitForExistence(timeout: 12)
                && app.staticTexts[fixture.circle_name].firstMatch.waitForExistence(timeout: 20)
        }

        func openJoinedRoom() -> Bool {
            let roomButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Open Circle"))
            let room = roomButtons.firstMatch
            guard room.waitForExistence(timeout: 15), roomButtons.count == 1, reveal(room) else { return false }
            room.tap()
            return app.buttons["All circles"].waitForExistence(timeout: 15)
                && app.buttons["Refresh Circle room"].waitForExistence(timeout: 20)
                && app.staticTexts[fixture.circle_name].firstMatch.exists
        }

        func signOut() -> Bool {
            let office = app.buttons["creator-destination-office"]
            guard office.waitForExistence(timeout: 10), office.isHittable else { return false }
            office.tap()
            let officeScroll = app.scrollViews["creator-office-scroll-view"]
            let accountData = app.buttons["creator-office.account-data"]
            guard waitForWorkspaceRoute("Office", in: app, timeout: 15),
                  officeScroll.waitForExistence(timeout: 10),
                  revealHeldCreatorAccountControl(accountData, in: officeScroll, above: office.frame.minY) else {
                return false
            }
            accountData.tap()
            let accountScroll = app.scrollViews["account-lifecycle.scroll-view"]
            let signOut = accountScroll.buttons["Sign out"].firstMatch
            guard accountScroll.waitForExistence(timeout: 10),
                  revealHeldCreatorAccountControl(signOut, in: accountScroll) else { return false }
            signOut.tap()
            let confirmation = app.staticTexts["Changes not yet saved on this screen may be lost."]
            let actions = app.buttons.matching(NSPredicate(format: "label == %@", "Sign out"))
            guard confirmation.waitForExistence(timeout: 8),
                  let confirm = actions.allElementsBoundByIndex.last(where: \.isHittable) else {
                return false
            }
            confirm.tap()
            return app.staticTexts["authScreenTitle"].waitForExistence(timeout: 15)
                && !accountScroll.exists
        }

        guard signIn(fixture.applicant) else {
            XCTFail("The isolated applicant must reach their completed Creator Desk.")
            return
        }
        guard openDirectory() else {
            XCTFail("The isolated applicant must reach the seeded public Circle directory.")
            return
        }
        if !resumePending {
            let requests = app.buttons.matching(NSPredicate(format: "label == %@", "Request to join"))
            let request = requests.firstMatch
            guard request.waitForExistence(timeout: 15), requests.count == 1, reveal(request), request.isEnabled,
                  !app.buttons["Open Circle"].exists else {
                XCTFail("Only the exact seeded Circle should offer a join request to the outsider.")
                return
            }
            request.tap()
        }
        let pending = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "Request sent · awaiting approval")
        ).firstMatch
        guard pending.waitForExistence(timeout: 20),
              !app.buttons["Request to join"].exists, !app.buttons["Open Circle"].exists else {
            XCTFail("The applicant must remain outside the Circle while the request is pending.")
            return
        }
        print("QA_LOOPBACK_CIRCLE_APPLICANT_PENDING")
        guard signOut() else {
            XCTFail("The pending applicant must sign out through their native account settings.")
            return
        }

        guard signIn(fixture.owner), openDirectory(), openJoinedRoom() else {
            XCTFail("The exact owner must reach the same seeded Circle room after sign-out.")
            return
        }
        let applicant = app.buttons["View \(fixture.applicant.display_name)’s profile"].firstMatch
        let approvals = app.buttons.matching(NSPredicate(format: "label == %@", "Approve"))
        let approve = approvals.firstMatch
        guard applicant.waitForExistence(timeout: 20), approve.waitForExistence(timeout: 15),
              approvals.count == 1, reveal(approve), approve.isEnabled else {
            XCTFail("The owner’s moderation queue must identify exactly the synthetic applicant before approval.")
            return
        }
        approve.tap()
        guard app.staticTexts["No requests to review."].waitForExistence(timeout: 20),
              applicant.waitForNonExistence(timeout: 10) else {
            XCTFail("The owner’s approval should remove the exact pending request from moderation.")
            return
        }
        print("QA_LOOPBACK_CIRCLE_OWNER_APPROVED")
        guard signOut() else {
            XCTFail("The approving owner must sign out through their native account settings.")
            return
        }

        let messageComposer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Circle message")
        ).firstMatch
        guard signIn(fixture.applicant), openDirectory(), openJoinedRoom(),
              messageComposer.waitForExistence(timeout: 15),
              !app.buttons["Approve"].exists else {
            XCTFail("The approved applicant must open the same Circle as a member without moderator controls.")
            return
        }
        print("QA_LOOPBACK_CIRCLE_APPLICANT_JOINED_ROOM")
    }

    @MainActor
    func testLoopbackCircleHidesAndRestoresMessagesOnPrivateVisibilityEvent() async throws {
        struct Fixture: Decodable {
            let gateway_url: String
            let email: String
            let password: String
            let control_token: String
        }
        struct Audit: Decodable {
            let viewer_visibility_subscriptions: Int
            let viewer_visibility_broadcasts: Int
            let room_access_reads: Int
            let provider_calls: Int
        }

        let environment = ProcessInfo.processInfo.environment
        let fixtureVariable = "COSIGN_QA_LOOPBACK_CIRCLE_VISIBILITY_FIXTURE"
        let originVariable = "COSIGN_QA_LOOPBACK_CIRCLE_VISIBILITY_ORIGIN"
        let fixtureData: Data
        if let payload = environment["COSIGN_QA_LOOPBACK_CIRCLE_VISIBILITY_FIXTURE_BASE64"] {
            guard let decoded = Data(base64Encoded: payload) else {
                return XCTFail("The synthetic Circle fixture must be valid Base64.")
            }
            fixtureData = decoded
        } else if let path = environment[fixtureVariable] {
            let fixtureURL = URL(fileURLWithPath: path)
            let attributes = try FileManager.default.attributesOfItem(atPath: fixtureURL.path)
            guard let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 == 0 else {
                return XCTFail("Restrict the synthetic fixture file to its owner.")
            }
            fixtureData = try Data(contentsOf: fixtureURL)
        } else {
            throw XCTSkip("Supply the synthetic Circle fixture to the isolated test runner.")
        }
        let fixture = try JSONDecoder().decode(Fixture.self, from: fixtureData)
        let origin = environment[originVariable] ?? fixture.gateway_url
        guard let baseURL = URL(string: origin), let port = baseURL.port, (1024...65535).contains(port),
              origin == "http://127.0.0.1:" + String(port), fixture.gateway_url == origin else {
            return XCTFail("Use a canonical numeric loopback gateway matching the fixture.")
        }
        guard fixture.email == "creator.circle.viewer@example.test",
              !fixture.password.isEmpty, !fixture.control_token.isEmpty else {
            return XCTFail("Use the exact synthetic Circle viewer.")
        }

        func control(_ name: String, method: String = "GET") async throws -> Audit {
            let url = baseURL.appending(path: "qa/circle-visibility/\(name)")
            var request = URLRequest(url: url, timeoutInterval: 5)
            request.httpMethod = method
            request.setValue(fixture.control_token, forHTTPHeaderField: "X-Cosign-Fixture-Control")
            let (body, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return try JSONDecoder().decode(Audit.self, from: body)
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests", "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests", "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests", "-AppleLanguages", "(en)", "-AppleLocale", "en_US",
        ]
        app.launch()
        guard app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15),
              app.buttons["Continue"].isHittable else { return XCTFail("The isolated app must be signed out.") }
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["authEmailField"]
        let password = app.secureTextFields["authPasswordField"]
        guard email.waitForExistence(timeout: 15), password.waitForExistence(timeout: 10) else {
            return XCTFail("Reach the native email sign-in screen.")
        }
        email.tap()
        email.typeText(fixture.email)
        password.tap()
        password.typeText(fixture.password)
        app.buttons["authSignInButton"].tap()
        let viewer = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Circle QA Viewer")
        ).firstMatch
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 10),
              viewer.waitForExistence(timeout: 30) else {
            return XCTFail("The exact synthetic Creator must reach Desk.")
        }

        let community = app.buttons["creator-destination-community"]
        guard community.waitForExistence(timeout: 12), community.isHittable else {
            return XCTFail("Creator Community must be reachable.")
        }
        community.tap()
        let circles = app.buttons["creator-community-section-circles"]
        guard circles.waitForExistence(timeout: 12), circles.isHittable else {
            return XCTFail("Creator Circles must be enabled for the fixture.")
        }
        circles.tap()
        let room = app.buttons["Open Circle"].firstMatch
        let scrollView = app.scrollViews["creator-community-scroll"]
        guard app.staticTexts["Loopback QA Circle"].firstMatch.waitForExistence(timeout: 15),
              room.waitForExistence(timeout: 15),
              revealHeldCreatorAccountControl(room, in: scrollView) else {
            return XCTFail("Open the exact joined Circle from the directory.")
        }
        room.tap()

        let viewerMessage = app.staticTexts["Circle QA viewer message"].firstMatch
        let otherMessage = app.staticTexts["Circle QA other message"].firstMatch
        guard otherMessage.waitForExistence(timeout: 20), viewerMessage.waitForExistence(timeout: 10) else {
            return XCTFail("The initial transcript must show each Creator’s message.")
        }
        var before = try await control("audit")
        for _ in 0..<20 where before.viewer_visibility_subscriptions == 0 {
            try await Task.sleep(for: .milliseconds(200))
            before = try await control("audit")
        }
        guard before.viewer_visibility_subscriptions > 0 else {
            return XCTFail("The app must join the viewer’s private owner topic before the block.")
        }
        let openingReads = before.room_access_reads
        for _ in 0..<85 where before.room_access_reads == openingReads {
            try await Task.sleep(for: .milliseconds(225))
            before = try await control("audit")
        }
        guard before.room_access_reads > openingReads else {
            return XCTFail("Wait for one normal foreground poll before measuring the socket response.")
        }

        let transitionStarted = ContinuousClock.now
        let blocked = try await control("block", method: "POST")
        XCTAssertEqual(blocked.viewer_visibility_broadcasts, before.viewer_visibility_broadcasts + 1)
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: otherMessage)
        let hiddenResult = await XCTWaiter.fulfillment(of: [hidden], timeout: 7)
        XCTAssertEqual(hiddenResult, .completed, "The blocked transcript must clear without a gesture.")
        XCTAssertTrue(viewerMessage.waitForExistence(timeout: 5), "The viewer’s own message must return after reload.")

        let unblocked = try await control("unblock", method: "POST")
        XCTAssertEqual(unblocked.viewer_visibility_broadcasts, blocked.viewer_visibility_broadcasts + 1)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: otherMessage)
        let restoredResult = await XCTWaiter.fulfillment(of: [restored], timeout: 7)
        XCTAssertEqual(restoredResult, .completed, "Unblocking must restore the transcript without a gesture.")
        XCTAssertLessThan(transitionStarted.duration(to: .now), .seconds(14),
                          "Both transitions must finish before the next 15-second foreground poll.")
        XCTAssertTrue(viewerMessage.exists)
        XCTAssertTrue(app.buttons["All circles"].exists, "The same Circle must stay open throughout the test.")
        XCTAssertEqual(unblocked.provider_calls, 0)
        print("QA_LOOPBACK_CIRCLE_PRIVATE_VISIBILITY_REVALIDATION")
    }

    @MainActor
    private func waitForWorkspaceRoute(
        _ title: String,
        in app: XCUIApplication,
        timeout: TimeInterval = 10
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        let routeTitles = app.staticTexts.matching(identifier: "workspace-route-title")
        while Date() < deadline {
            if routeTitles.allElementsBoundByIndex.contains(where: {
                $0.isHittable && $0.label == title
            }) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }
    @MainActor
    func testSignedOutLaunchLeadsToEmailEntryWithoutProductDemo() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        let introTitle = app.staticTexts["Creator partnerships"]
        XCTAssertTrue(introTitle.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Explore the app"].exists)

        app.buttons["Continue"].tap()

        let signInHeading = app.staticTexts["authScreenTitle"]
        XCTAssertTrue(signInHeading.waitForExistence(timeout: 5))
        XCTAssertEqual(signInHeading.label, "Sign in")
        XCTAssertLessThanOrEqual(
            abs(signInHeading.frame.midX - app.frame.midX),
            8,
            "The sign-in heading should be centered in the iPhone viewport."
        )
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        let emailField = app.textFields["authEmailField"]
        let unavailableMessage = app.staticTexts["authUnavailableMessage"]
        let emailChoice = app.buttons["Continue with email"]
        let authEntryDeadline = Date().addingTimeInterval(10)
        while Date() < authEntryDeadline
            && !unavailableMessage.exists
            && !emailChoice.exists
            && !emailField.exists {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if unavailableMessage.exists {
            XCTAssertEqual(
                unavailableMessage.label,
                "Account access isn’t available right now. Try again later.",
                "Without a configured backend, signed-out entry should fail closed with a clear status."
            )
            XCTAssertFalse(emailField.exists)
            XCTAssertFalse(app.buttons["Continue with email"].exists)
            XCTAssertFalse(app.buttons["Continue with Apple"].exists)
            XCTAssertFalse(app.buttons["Continue with Google"].exists)
            return
        }
        let providerChoiceShown = emailChoice.exists
        if providerChoiceShown {
            XCTAssertTrue(app.buttons["Continue with Google"].exists,
                           "The Staging provider chooser should expose its configured Google sign-in method.")
            XCTAssertTrue(app.buttons["Continue with Apple"].exists,
                           "The Staging provider chooser should expose native Sign in with Apple.")
            emailChoice.tap()
        } else if !emailField.exists {
            attachScreenshot(of: app, named: "Email sign-in entry did not settle")
            XCTFail("The signed-out screen should show Email sign-in, a provider choice, or an explicit unavailable state.")
            return
        }
        let emailFormOpened = emailField.waitForExistence(timeout: 10)
        if !emailFormOpened {
            attachScreenshot(of: app, named: "Email form did not open from the signed-out provider chooser")
        }
        XCTAssertTrue(emailFormOpened)
        XCTAssertTrue(app.secureTextFields["authPasswordField"].waitForExistence(timeout: 5))
        let signInButton = app.buttons["authSignInButton"]
        XCTAssertTrue(signInButton.waitForExistence(timeout: 5))
        XCTAssertTrue(signInButton.isEnabled)
        XCTAssertFalse(app.buttons["Continue with email"].exists,
                       "Choosing email should open the credential form.")
        XCTAssertFalse(app.buttons["Continue with Apple"].exists,
                       "The provider chooser should close after the email form is selected.")
        XCTAssertFalse(app.buttons["Continue with Google"].exists,
                       "Provider actions should be replaced by the credential form after choosing email.")
        let availabilityNotice = app.staticTexts["authAvailabilityNotice"]
        if availabilityNotice.exists {
            XCTAssertEqual(availabilityNotice.label, "Existing accounts can sign in.")
            XCTAssertFalse(availabilityNotice.label.contains("Apple"),
                           "Hidden providers aren’t announced when email sign-in is available.")
            XCTAssertFalse(availabilityNotice.label.contains("Google"),
                           "Hidden providers aren’t announced when email sign-in is available.")
        } else {
            XCTAssertTrue(app.buttons["Create account"].exists,
                          "When signup is enabled, expose it instead of an existing-accounts-only notice.")
        }
        let forgotPassword = app.buttons["authForgotPasswordButton"]
        XCTAssertTrue(forgotPassword.waitForExistence(timeout: 5),
                      "The Staging email form should expose password recovery when its callback is configured.")
        for _ in 0..<8 where !forgotPassword.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(forgotPassword.isHittable,
                      "Password recovery should remain reachable in the signed-out form.")
        forgotPassword.tap()
        let recoveryTitle = app.staticTexts["Reset password"]
        XCTAssertTrue(recoveryTitle.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Enter your account email to request a reset link."]
            .waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["authSendResetLinkButton"].waitForExistence(timeout: 5),
                      "The recovery form should offer a reset action without sending it during this UI check.")
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "we sent a reset link")
        ).firstMatch.exists,
                       "Opening recovery must not send an email or claim that one was sent.")
        app.buttons["authBackButton"].tap()
        let continueWithEmail = app.buttons["Continue with email"]
        XCTAssertTrue(continueWithEmail.waitForExistence(timeout: 5),
                      "Back should return to the sign-in method chooser without submitting a reset request.")
        continueWithEmail.tap()
        let returnedSignInHeading = app.staticTexts.matching(identifier: "authScreenTitle")
            .matching(NSPredicate(format: "label == %@", "Sign in")).firstMatch
        XCTAssertTrue(returnedSignInHeading.waitForExistence(timeout: 5))
        let submit = app.buttons["authSignInButton"]
        let authError = app.descendants(matching: .any)["authErrorMessage"]
        XCTAssertTrue(submit.exists)
        XCTAssertFalse(authError.exists,
                       "Opening email sign-in should not show an error before the user submits the form.")
        attachScreenshot(of: app, named: "iOS email sign-in")

        submit.tap()
        XCTAssertTrue(authError.waitForExistence(timeout: 3))
        XCTAssertEqual(authError.label, "Enter a valid email address.")
        XCTAssertGreaterThan(authError.frame.minY, emailField.frame.maxY,
                             "Email validation should appear next to the email field.")

        emailField.tap()
        emailField.typeText("creator@example.test")
        submit.tap()
        XCTAssertTrue(authError.waitForExistence(timeout: 3))
        XCTAssertEqual(authError.label, "Enter your password.")
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertGreaterThan(authError.frame.minY, passwordField.frame.maxY,
                             "Password validation should appear next to the password field.")
        XCTAssertLessThan(authError.frame.minY, submit.frame.minY,
                          "Password validation should stay above the sign-in action.")
        XCTAssertTrue(app.staticTexts["Sign in"].exists)
        XCTAssertFalse(app.staticTexts["Choose your role"].exists,
                       "Invalid or incomplete credentials must never create an authenticated state.")
    }

    @MainActor
    func testStagingPendingEmailConfirmationCanResumeWithoutSending() throws {
        guard stagingQACredentials() != nil else {
            throw XCTSkip("Use the isolated Staging runner for signup confirmation.")
        }
        let app = XCUIApplication()
        func launchSignedOut(withMarker scope: String) {
            app.launchArguments = [
                "-cosign.resetIntroForUITests",
                "-cosign.pendingEmailSignupConfirmation.v1", scope,
            ]
            app.launch()
            XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 12))
            app.buttons["Continue"].tap()
            XCTAssertTrue(app.staticTexts["authScreenTitle"].waitForExistence(timeout: 8))
        }

        launchSignedOut(withMarker: "https://another-project.example.test")
        let resume = app.buttons["authResumeSignupConfirmation"]
        XCTAssertFalse(resume.exists, "A stored signup status must match the current auth backend.")
        app.terminate()

        // The defaults argument simulates the marker from an earlier signup.
        // The test leaves signup and resend untouched.
        launchSignedOut(withMarker: "https://uezrfdruqotvwzlzglqi.supabase.co")
        XCTAssertTrue(resume.waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Check your email"].exists)
        for _ in 0..<5 where !resume.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(resume.isHittable)
        resume.tap()

        let confirmation = app.staticTexts["signupScreenTitle"]
        XCTAssertTrue(confirmation.waitForExistence(timeout: 8))
        XCTAssertEqual(confirmation.label, "Check your email")
        let email = app.textFields["authEmailField"]
        XCTAssertFalse(email.exists, "Resuming must offer to use the original link first.")
        let requestLink = app.buttons["Request a new link"]
        XCTAssertTrue(requestLink.waitForExistence(timeout: 5))
        requestLink.tap()
        XCTAssertTrue(email.waitForExistence(timeout: 5))
        XCTAssertTrue(((email.value as? String) ?? "").isEmpty,
                      "Relaunch must not prefill an email address from the marker.")
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertTrue(app.buttons["Resend confirmation email"].exists)
        XCTAssertFalse(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "we sent a new link")
        ).firstMatch.exists)
        attachScreenshot(of: app, named: "Resume email confirmation after relaunch")
        let keyboardDone = app.keyboards.buttons["Done"]
        if keyboardDone.isHittable { keyboardDone.tap() }
        let signIn = app.buttons["Return to sign in"]
        for _ in 0..<5 where !signIn.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(signIn.isHittable)
        signIn.tap()
        XCTAssertTrue(app.buttons["authSignInButton"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.staticTexts["Choose your role"].exists)

        // Opening an external URL can relaunch the process without its injected defaults.
        for (path, title) in [("signup-confirmation", "Confirmation link unavailable"),
                              ("recovery", "Reset link unavailable")] {
            app.open(try XCTUnwrap(URL(string: "com.join-cosign.ios://auth/\(path)?code=qa-no-local-verifier")))
            let alert = app.alerts[title]
            XCTAssertTrue(alert.waitForExistence(timeout: 8))
            attachScreenshot(of: app, named: title)
            XCTAssertTrue(alert.staticTexts[
                "Open Cosign on the device where you requested this link, or request a new link here."
            ].exists)
            alert.buttons["OK"].tap()
        }
    }

    @MainActor
    func testStagingRealtimeRecipientCanChooseCreatorRole() throws {
        guard let credentials = stagingQACredentials(account: "creator-realtime-recipient") else {
            XCTFail("The focused Staging runner did not provide the isolated synthetic Creator credentials.")
            return
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let creatorChoice = app.descendants(matching: .any)["onboarding.role.creator"]
        guard creatorChoice.waitForExistence(timeout: 45) else {
            let visibleLabels = app.staticTexts.allElementsBoundByIndex
                .map(\.label)
                .filter { !$0.isEmpty }
                .suffix(36)
                .joined(separator: " | ")
            attachScreenshot(of: app, named: "Second Creator did not reach role selection")
            XCTFail("Expected the profile-free synthetic Creator to reach role selection. Visible labels: " + visibleLabels)
            return
        }
        XCTAssertTrue(app.staticTexts["Choose your role"].exists)
        XCTAssertFalse(app.staticTexts["Your workspace couldn’t load."].exists)
        let continueButton = app.buttons["onboarding.role.continue"]
        XCTAssertFalse(continueButton.isEnabled)

        let notNow = app.buttons["Not Now"]
        if notNow.exists { notNow.tap() }
        let accountData = app.buttons["onboarding.role.account-data"]
        XCTAssertTrue(accountData.waitForExistence(timeout: 5))
        if !accountData.isHittable { app.swipeUp() }
        accountData.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))
        let requestDeletion = app.buttons["settings-deletion-request"]
        for _ in 0..<3 where !requestDeletion.isHittable { app.swipeUp() }
        XCTAssertTrue(requestDeletion.waitForExistence(timeout: 10))
        XCTAssertTrue(requestDeletion.isEnabled)
        app.buttons["brand-onboarding-account-data-dismiss"].tap()
        XCTAssertTrue(creatorChoice.waitForExistence(timeout: 5))
        XCTAssertFalse(continueButton.isEnabled)

        creatorChoice.tap()
        XCTAssertEqual(creatorChoice.value as? String, "Selected")

        XCTAssertTrue(continueButton.isEnabled)
        continueButton.tap()
        XCTAssertTrue(app.staticTexts["Public profile"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["Display name"].exists)
        XCTAssertTrue(app.textFields["Cosign handle"].exists)
        XCTAssertFalse(app.staticTexts["authErrorMessage"].exists)
        // Stop before submitting identity so the synthetic account remains
        // profile-free and can be reused for a controlled two-account setup.
    }

    @MainActor
    func testStagingRealtimeRecipientCanSaveInitialCreatorProfileStep() throws {
        guard let credentials = stagingQACredentials(account: "creator-realtime-setup") else {
            XCTFail("The focused Staging runner did not provide the isolated synthetic Creator credentials.")
            return
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let creatorChoice = app.descendants(matching: .any)["onboarding.role.creator"]
        if creatorChoice.waitForExistence(timeout: 45) {
            XCTAssertTrue(app.staticTexts["Choose your role"].exists)
            creatorChoice.tap()
            let continueRole = app.buttons["onboarding.role.continue"]
            XCTAssertTrue(continueRole.waitForExistence(timeout: 5))
            XCTAssertTrue(continueRole.isEnabled)
            continueRole.tap()

            XCTAssertTrue(app.staticTexts["Public profile"].waitForExistence(timeout: 10))
            let displayName = app.textFields["Display name"]
            let handle = app.textFields["Cosign handle"]
            XCTAssertTrue(displayName.waitForExistence(timeout: 5))
            XCTAssertTrue(handle.waitForExistence(timeout: 5))
            displayName.tap()
            displayName.typeText("Cosign QA Realtime")
            handle.tap()
            handle.typeText("cosign-qa-realtime-20261110")
            let createProfile = app.buttons["Continue"]
            XCTAssertTrue(createProfile.waitForExistence(timeout: 5))
            createProfile.tap()
        } else {
            let creatorDesk = app.staticTexts["Creator Desk"]
            guard creatorDesk.waitForExistence(timeout: 45) else {
                attachScreenshot(of: app, named: "Second Creator did not resume setup")
                let visibleLabels = app.staticTexts.allElementsBoundByIndex
                    .map(\.label)
                    .filter { !$0.isEmpty }
                    .suffix(36)
                    .joined(separator: " | ")
                XCTFail(
                    "The second synthetic Creator should reach role choice or its saved setup. " +
                    "Visible labels: " + visibleLabels
                )
                return
            }
            // The OS password-save prompt can appear after the Desk loads.
            // Dismiss it here, matching the other signed-in Creator route checks.
            let savePasswordPromptDismissal = app.buttons["Not Now"]
            if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
                savePasswordPromptDismissal.tap()
            }
            let resumeSetup = app.buttons["creatorSetupDeskResume"]
            let deskScroll = app.scrollViews["creator-setup-desk-scroll-view"]
            XCTAssertTrue(resumeSetup.waitForExistence(timeout: 5))
            for _ in 0..<8 where !resumeSetup.isHittable { deskScroll.swipeUp() }
            guard resumeSetup.isHittable else {
                attachScreenshot(of: app, named: "Creator setup resume action is not hittable")
                XCTFail("Resume setup is offscreen or covered. Screen: \(app.frame); scroll view exists/hittable: \(deskScroll.exists)/\(deskScroll.isHittable), frame: \(deskScroll.frame); action frame: \(resumeSetup.frame).")
                return
            }
            resumeSetup.tap()
        }

        let accountStepTitle = app.staticTexts["Your profile"]
        if accountStepTitle.waitForExistence(timeout: 8) {
            let verifiedAccountGuidance = app.staticTexts[
                "You can connect a social account now or later in Profile → Social accounts before applying to campaigns or withdrawing."
            ]
            XCTAssertTrue(verifiedAccountGuidance.waitForExistence(timeout: 10),
                          "An unconnected synthetic Creator should see deferred social-account guidance.")

            let continueProfile = app.buttons["Continue"]
            XCTAssertTrue(continueProfile.waitForExistence(timeout: 5))
            continueProfile.tap()
        }
        XCTAssertTrue(app.staticTexts["Experience"].waitForExistence(timeout: 20),
                      "The saved, unpublished Creator draft should resume at Experience after its accounts step.")
        XCTAssertFalse(app.buttons["creatorSetupDeskResume"].exists,
                       "The account must remain in onboarding rather than enter the published Creator workspace.")
    }

    @MainActor
    func testStagingCreatorFriendDeliveryUsesSyntheticPairAndAuthenticatedHistory() throws {
        guard let credentials = stagingFriendDeliveryCredentials() else {
            XCTFail("The one-shot runner must provide both approved synthetic Creator credentials in its private file.")
            return
        }
        XCTAssertTrue(stagingQAEmail(credentials.requesterEmail, matches: "creator"))
        XCTAssertEqual(
            credentials.recipientEmail.lowercased(), "creator.realtime.qa@example.test",
            "Friend acceptance may use only the existing realtime synthetic Creator fixture."
        )
        XCTAssertNotEqual(credentials.requesterEmail.lowercased(), credentials.recipientEmail.lowercased())

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        // This is a read-only eligibility preflight. The existing realtime
        // fixture currently may still be in onboarding; in that state do not
        // create a pending request or alter either account.
        signInFriendDeliveryCreator(
            credentials.recipientEmail, password: credentials.recipientPassword,
            in: app, launch: true
        )
        let recipientOffice = app.buttons["creator-destination-office"]
        guard recipientOffice.waitForExistence(timeout: 15) else {
            let setupDesk = app.scrollViews["creator-setup-desk-scroll-view"].exists
            let onboardingState = app.staticTexts.matching(
                NSPredicate(format: "label IN %@", [
                    "Experience", "Choose your role", "Public profile", "Your profile"
                ])
            ).firstMatch.exists
            if setupDesk || onboardingState {
                throw XCTSkip(
                    "The realtime synthetic Creator is still in setup. Complete its approved Creator profile before friend delivery acceptance; no friend request or message was created."
                )
            }
            XCTFail("The exact realtime synthetic Creator did not reach its expected Staging Office route.")
            return
        }
        signOutFriendDeliveryCreator(in: app)

        // Open the requester session only after confirming the recipient
        // fixture can enter its completed Creator workspace.
        signInFriendDeliveryCreator(
            credentials.requesterEmail, password: credentials.requesterPassword,
            in: app, launch: false
        )
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 30))
        XCTAssertTrue(captureCreatorDestination(app, name: "Community", heading: "Friends"))

        let recipientHandle = "cosign-qa-realtime-20261110"
        let username = app.textFields["Cosign username"]
        XCTAssertTrue(username.waitForExistence(timeout: 10))
        username.tap()
        username.typeText(recipientHandle)
        let search = app.buttons["Search creators"]
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        let resultHandle = app.staticTexts["@\(recipientHandle)"]
        guard resultHandle.waitForExistence(timeout: 15) else {
            XCTFail(
                "The recipient must be a published, searchable Creator before this route can create a request. " +
                "No friend request was sent."
            )
            return
        }
        let addFriend = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Add ")
        ).firstMatch
        if addFriend.waitForExistence(timeout: 2) {
            addFriend.tap()
            XCTAssertTrue(
                app.staticTexts["Request sent"].waitForExistence(timeout: 15)
                    || app.staticTexts["Already friends"].waitForExistence(timeout: 5),
                "The request should resolve to sent or already accepted for this exact profile."
            )
        } else if app.staticTexts["Request sent"].exists || app.staticTexts["Already friends"].exists {
            // Reuse the existing synthetic pair state on reruns.
        } else {
            XCTFail("The exact profile has an unexpected friendship state; refusing to mutate it.")
            return
        }
        if app.staticTexts["Request waiting for you"].exists {
            XCTFail("The recipient initiated a different pending request; refusing to accept or reverse it.")
            return
        }

        signOutFriendDeliveryCreator(in: app)
        signInFriendDeliveryCreator(
            credentials.recipientEmail, password: credentials.recipientPassword,
            in: app, launch: false
        )
        XCTAssertTrue(app.staticTexts["Cosign QA Realtime"].waitForExistence(timeout: 30))
        XCTAssertTrue(captureCreatorDestination(app, name: "Community", heading: "Friends"))
        let incoming = app.buttons[
            "Accept Cosign QA Creator’s friend request"
        ]
        if incoming.waitForExistence(timeout: 5) {
            incoming.tap()
            XCTAssertTrue(app.buttons["Friends"].waitForExistence(timeout: 5))
        }
        let friendsBucket = app.buttons["Friends"]
        XCTAssertTrue(friendsBucket.waitForExistence(timeout: 5))
        friendsBucket.tap()
        let messageLink = app.buttons["Message Cosign QA Creator"]
        XCTAssertTrue(messageLink.waitForExistence(timeout: 15),
                      "The approved pair must be accepted before opening private history.")
        messageLink.tap()
        XCTAssertTrue(app.navigationBars["Messages"].waitForExistence(timeout: 10))

        let qaMessage = "Cosign Staging QA: friend private history acceptance 2026-11-18"
        let existingMessage = app.staticTexts[qaMessage]
        let historyLoaded = app.staticTexts.matching(
            NSPredicate(format: "label == %@ OR label == %@", qaMessage, "No messages yet")
        ).firstMatch
        XCTAssertTrue(historyLoaded.waitForExistence(timeout: 20),
                      "Wait for authenticated history to confirm a message or an empty thread before sending.")
        if !existingMessage.exists {
            let composer = app.textFields["Message"]
            XCTAssertTrue(composer.waitForExistence(timeout: 10))
            composer.tap()
            composer.typeText(qaMessage)
            let send = app.buttons["Send"]
            XCTAssertTrue(send.waitForExistence(timeout: 5))
            XCTAssertTrue(send.isEnabled)
            send.tap()
        }
        XCTAssertTrue(app.staticTexts[qaMessage].waitForExistence(timeout: 20),
                      "The exact QA message must be confirmed from the authenticated friend history.")

        // Force a fresh authenticated history read; this is not a foreground
        // Realtime delivery assertion and sends no second message.
        app.navigationBars["Messages"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Message Cosign QA Creator"].waitForExistence(timeout: 10))
        app.buttons["Message Cosign QA Creator"].tap()
        XCTAssertTrue(app.navigationBars["Messages"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[qaMessage].waitForExistence(timeout: 15),
                      "The message must remain visible after reopening the authenticated server history.")
    }

    @MainActor
    func testStagingEmailSignInResumesCreatorSetupWhenCredentialsProvided() throws {
        guard let credentials = stagingQACredentials(account: "creator-clear-deletion") else {
            throw XCTSkip("Set staging-only COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL and password to run this check.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        app.launch()
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)
        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 5))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        let nextKey = app.keyboards.buttons["Next"]
        if nextKey.waitForExistence(timeout: 2) {
            nextKey.tap()
        } else {
            passwordField.tap()
        }
        let passwordReturnKey = app.keyboards.buttons["Go"]
        if !passwordReturnKey.waitForExistence(timeout: 2) {
            passwordField.tap()
        }
        XCTAssertTrue(passwordReturnKey.waitForExistence(timeout: 5),
                      "Moving from email should focus the password field before typing.")
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()
        let creatorDesk = app.staticTexts["Creator Desk"]
        guard creatorDesk.waitForExistence(timeout: 45) else {
            let visibleText = app.staticTexts.allElementsBoundByIndex
                .filter(\.exists)
                .map(\.label)
                .joined(separator: " | ")
            let visibleButtons = app.buttons.allElementsBoundByIndex
                .filter(\.exists)
                .map(\.identifier)
                .joined(separator: ", ")
            let authError = app.descendants(matching: .any)["authErrorMessage"]
            XCTFail(
                "An unfinished Creator should land on the saved setup Desk after sign-in. " +
                "Visible text: [\(visibleText)]. Visible button identifiers: [\(visibleButtons)]. " +
                "Auth error: \(authError.exists ? authError.label : "none")."
            )
            return
        }
        XCTAssertTrue(dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 4),
                      "A system password prompt must not cover the saved Creator setup route.")
        XCTAssertTrue(app.staticTexts["Your setup is saved"].exists)
        XCTAssertTrue(app.staticTexts["Step 5 of 5"].exists)
        let resumeSetup = app.buttons["creatorSetupDeskResume"]
        guard resumeSetup.waitForExistence(timeout: 5) else {
            attachScreenshot(of: app, named: "Creator setup resume action missing")
            XCTFail("The incomplete Creator Desk should show its saved setup action.")
            return
        }
        let setupDeskScroll = app.scrollViews["creator-setup-desk-scroll-view"]
        guard resumeSetup.isHittable else {
            attachScreenshot(of: app, named: "Creator setup resume action is not hittable")
            let visibleButtons = app.buttons.allElementsBoundByIndex
                .filter(\.exists)
                .map { "\($0.identifier)=\($0.frame)" }
                .joined(separator: ", ")
            XCTFail("The Resume setup bottom action should be immediately hittable without scrolling. Scroll exists/hittable: \(setupDeskScroll.exists)/\(setupDeskScroll.isHittable), frame: \(setupDeskScroll.frame); action frame: \(resumeSetup.frame); buttons: \(visibleButtons)")
            return
        }
        resumeSetup.tap()

        let resumedProfile = app.staticTexts["creator-onboarding-review-title"]
        let reachedReview = resumedProfile.waitForExistence(timeout: 30)
        if !reachedReview {
            attachScreenshot(of: app, named: "Staging Creator setup after resume")
        }
        XCTAssertTrue(reachedReview, "Resume setup should open the Creator’s saved final setup step.")
        if reachedReview {
            attachScreenshot(of: app, named: "Staging Creator Profile Review")
        }
        let providerAccounts = app.descendants(matching: .any)["creator-review-provider-accounts"]
        XCTAssertTrue(providerAccounts.exists,
                      "The Creator review should reflect the account’s current empty provider list.")
        let refreshAccounts = app.buttons["creator-review-refresh-accounts"]
        XCTAssertTrue(refreshAccounts.waitForExistence(timeout: 10),
                      "An incomplete Creator review should offer a read-only account-status refresh.")
        let refreshEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: refreshAccounts
        )
        XCTAssertEqual(XCTWaiter.wait(for: [refreshEnabled], timeout: 20), .completed,
                       "The entry refresh should settle before manual retry is available.")
        XCTAssertFalse(app.staticTexts["Couldn’t refresh social accounts. Try again."].exists,
                        "The owner-scoped account refresh on review entry should succeed for this fixture.")
        refreshAccounts.tap()
        let manualRefreshSettled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"), object: refreshAccounts
        )
        XCTAssertEqual(XCTWaiter.wait(for: [manualRefreshSettled], timeout: 20), .completed,
                       "Manual retry should complete a read-only refresh for the same Creator.")
        XCTAssertEqual(refreshAccounts.label, "Refresh account status")
        XCTAssertFalse(app.staticTexts["Couldn’t refresh social accounts. Try again."].exists,
                        "The manual owner-scoped retry should succeed without changing the draft.")
        let finishSetup = app.buttons["creator-onboarding-finish-setup"]
        XCTAssertTrue(finishSetup.exists,
                      "The review must show the completion action even while social verification is pending.")
        XCTAssertTrue(finishSetup.isEnabled,
                      "Creators can finish setup now and connect social accounts later in Profile → Social accounts.")

        let verificationSupport = app.buttons["creator-onboarding-verification-support"]
        XCTAssertTrue(verificationSupport.waitForExistence(timeout: 10),
                      "The unresolved social-account blocker should offer private signed-in support.")
        if !verificationSupport.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(verificationSupport.isHittable)
        verificationSupport.tap()

        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10),
                      "The onboarding help action should open the private Support sheet.")
        XCTAssertTrue(app.staticTexts["Contact support"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["support.compose.subject"].waitForExistence(timeout: 10),
                      "A signed-in incomplete Creator should see the owner-bound support form.")
        XCTAssertTrue(app.textViews["support.compose.message"].waitForExistence(timeout: 10))
        let supportSend = app.buttons["support.compose.send"]
        XCTAssertTrue(supportSend.waitForExistence(timeout: 10))
        XCTAssertEqual(supportSend.label, "Send to support")
        XCTAssertFalse(supportSend.isEnabled,
                       "Empty support content must remain disabled; this acceptance sends no ticket.")
        app.navigationBars["Support"].buttons["Done"].tap()

        XCTAssertTrue(resumedProfile.waitForExistence(timeout: 10),
                      "Closing Support should return to the same pending Creator review.")
        XCTAssertTrue(app.buttons["creator-onboarding-verification-support"].exists)
        XCTAssertTrue(app.buttons["creator-review-refresh-accounts"].exists)
        XCTAssertTrue(app.buttons["creator-onboarding-finish-setup"].isEnabled,
                      "Returning from Support must keep Finish setup enabled for deferred social linking.")
    }

    @MainActor
    func testStagingAccountSwitchFromCreatorToBrandDoesNotLeakWorkspaceState() throws {
        guard let creator = stagingQACredentials(account: "creator-clear-deletion"),
              let brand = credentialsFromLocalStagingEnvironment() else {
            throw XCTSkip("Set both synthetic Creator and Brand Staging QA credentials to run this check.")
        }
        XCTAssertTrue(creator.email.lowercased().hasSuffix("@example.test"))
        XCTAssertTrue(brand.email.lowercased().hasSuffix("@example.test"))
        XCTAssertNotEqual(creator.email.lowercased(), brand.email.lowercased())
        XCTAssertFalse(creator.email.lowercased().hasSuffix("@stellarblue.ai"))
        XCTAssertFalse(brand.email.lowercased().hasSuffix("@stellarblue.ai"))

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let creatorEmail = app.textFields["Email address"]
        XCTAssertTrue(creatorEmail.waitForExistence(timeout: 10))
        creatorEmail.tap()
        creatorEmail.typeText(creator.email)
        let creatorPassword = app.secureTextFields["Password"]
        XCTAssertTrue(creatorPassword.waitForExistence(timeout: 5))
        creatorPassword.tap()
        creatorPassword.typeText(creator.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Creator Desk"].waitForExistence(timeout: 45))
        XCTAssertTrue(app.staticTexts["Your setup is saved"].exists)
        let accountData = app.buttons["creatorSetupDeskAccountData"]
        let creatorDeskScroll = app.scrollViews["creator-setup-desk-scroll-view"]
        for _ in 0..<8 where !accountData.isHittable {
            creatorDeskScroll.swipeUp()
        }
        XCTAssertTrue(accountData.isHittable,
                      "The incomplete Creator can reach account settings before switching identities.")
        accountData.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))

        let accountDataScroll = app.scrollViews.firstMatch
        let signOut = app.buttons["Sign out"]
        for _ in 0..<8 where !signOut.isHittable {
            accountDataScroll.swipeUp()
        }
        XCTAssertTrue(signOut.isHittable)
        signOut.tap()
        let signOutConfirmationMessage = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Changes not yet saved on this screen may be lost.")
        ).firstMatch
        XCTAssertTrue(signOutConfirmationMessage.waitForExistence(timeout: 5),
                      "The app should ask for confirmation before signing out.")
        let signOutActions = app.buttons.matching(
            NSPredicate(format: "label == %@", "Sign out")
        ).allElementsBoundByIndex
        let confirmSignOut = signOutActions.last(where: \.isHittable)
        XCTAssertNotNil(confirmSignOut,
                        "The sign-out confirmation action should be visible and tappable.")
        confirmSignOut?.tap()

        let signedOutSignIn = app.staticTexts["authScreenTitle"]
        XCTAssertTrue(signedOutSignIn.waitForExistence(timeout: 15),
                      "Signing out should clear the Creator session and return to sign-in.")
        XCTAssertEqual(signedOutSignIn.label, "Sign in")
        continueWithEmailWhenNeeded(in: app)

        let brandEmail = app.textFields["Email address"]
        XCTAssertTrue(brandEmail.waitForExistence(timeout: 10))
        brandEmail.tap()
        brandEmail.typeText(brand.email)
        let brandPassword = app.secureTextFields["Password"]
        XCTAssertTrue(brandPassword.waitForExistence(timeout: 5))
        brandPassword.tap()
        brandPassword.typeText(brand.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Review your profile"].waitForExistence(timeout: 45),
                      "Switching accounts should open the Brand’s own saved setup state.")
        XCTAssertTrue(app.staticTexts["Verify your work email to finish setup."].exists)
        XCTAssertTrue(app.staticTexts["Business profile"].exists)
        XCTAssertFalse(app.staticTexts["Cosign QA Creator"].exists,
                       "The previous Creator’s private profile must not survive the account switch.")
        XCTAssertFalse(app.buttons["creatorSetupDeskResume"].exists,
                       "The previous Creator’s setup action must not appear in the Brand session.")
        XCTAssertFalse(app.buttons["creator-destination-desk"].exists,
                       "Creator workspace navigation must not leak into the Brand session.")
        XCTAssertFalse(app.staticTexts["workspaceLoadFailureTitle"].exists)
    }

    @MainActor
    func testConfirmedStagingBrandAccountSignInResumesProfileReview() throws {
        guard let credentials = stagingQACredentials() else {
            throw XCTSkip("Set staging-only COSIGN_QA_EMAIL and COSIGN_QA_PASSWORD to run this check.")
        }

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        let introTitle = app.staticTexts["Creator partnerships"]
        XCTAssertTrue(introTitle.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let signInHeading = app.staticTexts["authScreenTitle"]
        XCTAssertTrue(signInHeading.waitForExistence(timeout: 10))
        XCTAssertEqual(signInHeading.label, "Sign in")
        let signupEntry = app.buttons["Create account"]
        let existingAccountsNotice = app.staticTexts["authAvailabilityNotice"]
        XCTAssertTrue(
            signupEntry.exists
                || (existingAccountsNotice.exists
                    && existingAccountsNotice.label == "Existing accounts can sign in."),
            "Staging may expose email signup; when signup is disabled, existing-account sign-in must remain available."
        )
        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let reviewHeading = app.staticTexts["Review your profile"]
        let reachedReview = reviewHeading.waitForExistence(timeout: 45)
        XCTAssertTrue(
            reachedReview,
            "The confirmed Staging Brand account should resume its saved profile review after sign-in."
        )
        XCTAssertTrue(app.staticTexts["Verify your work email to finish setup."].exists)
        XCTAssertTrue(app.staticTexts["Business profile"].exists)
        XCTAssertTrue(app.staticTexts["Campaign plan"].exists)
        XCTAssertFalse(app.staticTexts["Choose your role"].exists)
        XCTAssertFalse(app.buttons["Explore the app"].exists)
        XCTAssertFalse(app.staticTexts["authAvailabilityNotice"].exists)
        XCTAssertFalse(app.staticTexts["Your workspace couldn’t load."].exists)
        attachScreenshot(of: app, named: "Staging Brand profile review")
    }

    @MainActor
    func testStagingBrandCanPrepareAccountExportAndReadDeletionHoldWithoutSendingEmail() throws {
        guard let credentials = stagingQACredentials() else {
            throw XCTSkip("Set staging-only COSIGN_QA_EMAIL and COSIGN_QA_PASSWORD to run this check.")
        }
        let verifyFilesDestination = ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_EXPORT_FILES_DESTINATION"] == "YES"
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "This account lifecycle acceptance must use the synthetic Brand QA identity.")

        let app = try XCTUnwrap(openStagingBrandAccountData(credentials))
        let accountDataScroll = app.scrollViews["account-lifecycle.scroll-view"]
        XCTAssertTrue(accountDataScroll.waitForExistence(timeout: 5),
                      "The Account and data page should expose its own scroll view above the Brand route.")
        let privacyHeading = app.staticTexts["Data and privacy"]
        for _ in 0..<8 where !privacyHeading.isHittable {
            accountDataScroll.swipeUp()
        }
        XCTAssertTrue(privacyHeading.waitForExistence(timeout: 10))

        let preflight = app.descendants(matching: .any)["settings-deletion-preflight"]
        for _ in 0..<8 where !preflight.exists {
            accountDataScroll.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(preflight.waitForExistence(timeout: 15),
                      "Brand deletion eligibility should load as server-derived preflight state.")
        XCTAssertTrue(preflight.label.contains("Brand workspace"),
                      "The Brand's ownership-transfer hold should be visible before a deletion request.")

        let ownershipLink = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
            "settings-deletion-owner-workspace.", "Cosign QA Brand"
        )).firstMatch
        for _ in 0..<8 where !ownershipLink.isHittable { accountDataScroll.swipeUp() }
        guard ownershipLink.waitForExistence(timeout: 15), ownershipLink.isHittable else {
            attachScreenshot(of: app, named: "Brand deletion ownership route unavailable")
            XCTFail("The ownership hold should offer the named QA workspace's Team members screen.")
            return
        }
        ownershipLink.tap()
        let teamTitle = app.staticTexts["Team members"]
        let ownerRole = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR (label == %@ AND value == %@)", "Owner", "Workspace role", "Owner"
        )).firstMatch
        let teamBack = app.buttons["Back to settings"]
        guard teamTitle.waitForExistence(timeout: 10),
              ownerRole.waitForExistence(timeout: 20), teamBack.isHittable else {
            attachScreenshot(of: app, named: "Brand deletion host could not load the owned team")
            XCTFail("The exact team should open and load the same account's Owner access.")
            return
        }
        if !verifyFilesDestination { attachScreenshot(of: app, named: "Brand deletion hold opens Team members") }
        teamBack.tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true"), object: ownershipLink
        )], timeout: 20), .completed,
                       "Returning from Team members should refresh and re-enable the outstanding ownership hold.")

        let exportAction = app.buttons["settings-export-request"]
        for _ in 0..<8 where !exportAction.isHittable {
            accountDataScroll.swipeUp()
        }
        XCTAssertTrue(exportAction.waitForExistence(timeout: 10),
                      "The signed-in Brand should be able to reach its own data export action.")
        XCTAssertFalse(app.buttons["settings-deletion-confirm"].exists,
                       "Opening Account & data must not submit a deletion request.")
        XCTAssertFalse(app.buttons["settings-deletion-cancel"].exists,
                       "The export check must not leave a deletion request to clean up.")

        exportAction.tap()
        let shareAction = app.buttons["settings-export-share"]
        XCTAssertTrue(shareAction.waitForExistence(timeout: 45),
                      "The Brand export should produce the native Save or share action.")
        XCTAssertTrue(shareAction.isHittable)
        if !verifyFilesDestination { attachScreenshot(of: app, named: "Staging Brand Account Export Ready") }
        XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.activate()
        XCTAssertTrue(shareAction.waitForExistence(timeout: 15),
                      "The same account should still have the prepared export after foregrounding.")
        for _ in 0..<6 {
            let shareFrame = shareAction.frame
            let scrollFrame = accountDataScroll.frame
            if !shareFrame.isEmpty && scrollFrame.contains(CGPoint(x: shareFrame.midX, y: shareFrame.midY))
                && shareAction.isHittable { break }
            if shareFrame.midY < scrollFrame.midY {
                accountDataScroll.swipeDown()
            } else {
                accountDataScroll.swipeUp()
            }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true AND enabled == true"),
            object: shareAction
        )], timeout: 15), .completed, "The same account should still be able to verify the prepared export.")
        shareAction.tap()

        let saveToFiles = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Save to Files"))
            .firstMatch
        XCTAssertTrue(saveToFiles.waitForExistence(timeout: 15),
                      "The native share sheet should offer Files for the Brand JSON export.")
        if !verifyFilesDestination {
            attachScreenshot(of: XCUIApplication(bundleIdentifier: "com.apple.springboard"),
                             named: "Staging Brand Account Export Share Sheet")
        }
        let exportStatus = app.staticTexts["settings-export-status"]
        XCTAssertTrue(exportStatus.waitForExistence(timeout: 10),
                      "The prepared Brand export status should remain available behind the share sheet.")
        XCTAssertEqual(exportStatus.label, "Export ready. Choose Save to Files or another option from the share sheet.")
        XCTAssertTrue(app.buttons["settings-export-refresh"].waitForExistence(timeout: 5),
                      "The Brand should be able to prepare another export.")

        if verifyFilesDestination {
            guard try verifyAndCancelAccountExportFilesDestination(saveToFiles, in: app) else { return }
        } else {
            let close = app.buttons["Close"].firstMatch
            if close.isHittable {
                close.tap()
            } else {
                let sheetClose = app.coordinate(withNormalizedOffset: CGVector(dx: 0.905, dy: 0.115))
                sheetClose.tap()
            }
        }
        XCTAssertTrue(exportAction.waitForExistence(timeout: 10), "Cancelling should clear the prepared export.")
        XCTAssertFalse(shareAction.exists)
        XCTAssertEqual(exportStatus.label, "Sharing was cancelled. Prepare a fresh export to try again.")
    }

    @MainActor
    private func verifyAndCancelAccountExportFilesDestination(
        _ saveToFiles: XCUIElement, in app: XCUIApplication
    ) throws -> Bool {
        let filesAction = NSPredicate(format: "exists == true AND hittable == true")
        guard XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: filesAction, object: saveToFiles)],
                             timeout: 10) == .completed else {
            throw XCTSkip("The native Save to Files activity was not available to open.")
        }
        saveToFiles.tap()
        print("QA_ACCOUNT_EXPORT_FILES_ACTION_TAPPED")

        let files = XCUIApplication(bundleIdentifier: "com.apple.DocumentsApp")
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let filename = "Cosign account data-[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}(?:\\.json)?"
        let expectedFilename = NSPredicate(format: "label MATCHES[c] %@ OR value MATCHES[c] %@", filename, filename)
        let label = { (surface: XCUIApplication, text: String) in
            surface.descendants(matching: .any).matching(NSPredicate(format: "label == %@", text)).firstMatch
        }
        let surfaces = [("app", app), ("files", files), ("system", system)]
        var destination: (save: XCUIElement, cancel: XCUIElement)?
        var verifiedPicker = false
        let deadline = Date().addingTimeInterval(25)
        repeat {
            for (name, surface) in surfaces where name == "app" || surface.state == .runningForeground {
                let save = label(surface, "Save")
                guard save.exists, save.isEnabled,
                      surface.descendants(matching: .any).matching(expectedFilename).firstMatch.exists else { continue }
                if !verifiedPicker {
                    print("QA_ACCOUNT_EXPORT_FILES_PICKER_READY")
                    verifiedPicker = true
                }
                let cancel = label(surface, "Cancel")
                let close = surface.descendants(matching: .any).matching(NSPredicate(
                    format: "label == %@ AND identifier != %@", "Close", "header.closeButton"
                )).firstMatch
                if let dismissal = [cancel, close].first(where: { $0.exists && $0.isHittable }) {
                    destination = (save, dismissal)
                    break
                }
            }
            if destination == nil { Thread.sleep(forTimeInterval: 0.25) }
        } while destination == nil && Date() < deadline

        guard let destination else {
            let knownNames = ["Save", "Cancel", "Close", "On My iPhone", "Browse", "Save to Files"]
            let diagnostics = surfaces.map { name, surface in
                guard name == "app" || surface.state == .runningForeground else { return "\(name): inactive" }
                let known = knownNames.filter { label(surface, $0).exists }
                let exactName = surface.descendants(matching: .any).matching(expectedFilename).firstMatch.exists
                let stem = surface.descendants(matching: .any).matching(NSPredicate(
                    format: "label BEGINSWITH[c] %@ OR value BEGINSWITH[c] %@",
                    "Cosign account data-", "Cosign account data-"
                )).firstMatch.exists
                return "\(name): \(known), managed filename=\(exactName), filename prefix=\(stem)"
            }.joined(separator: "; ")
            XCTFail("Save to Files did not show a usable destination picker. \(diagnostics)")
            return false
        }
        destination.cancel.tap()
        guard destination.save.waitForNonExistence(timeout: 10) else {
            XCTFail("Cancelling should dismiss the Files destination.")
            return false
        }
        if saveToFiles.exists {
            let close = app.buttons["Close"].firstMatch
            guard close.exists, close.isHittable else {
                XCTFail("The secondary share sheet did not expose its Close action after Files cancelled.")
                return false
            }
            close.tap()
        }
        print("QA_ACCOUNT_EXPORT_FILES_PICKER_CANCELLED")
        return true
    }

    @MainActor
    private func openStagingBrandAccountData(
        _ credentials: (email: String, password: String)
    ) -> XCUIApplication? {
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests"
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let reviewHeading = app.staticTexts["Review your profile"]
        let brandProfileEntry = app.buttons["Edit Brand profile"]
        var reachedReview = false
        var reachedBrandDesk = false
        for _ in 0..<90 {
            reachedReview = reviewHeading.exists
            reachedBrandDesk = brandProfileEntry.exists
            if reachedReview || reachedBrandDesk { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        if !reachedReview && !reachedBrandDesk {
            let authError = app.staticTexts["authErrorMessage"]
            let workspaceError = app.staticTexts["workspaceLoadFailureTitle"]
            XCTFail("Brand sign-in reached neither profile review nor the Brand Desk. Auth error: \(authError.exists ? authError.label : "none"). Workspace error: \(workspaceError.exists ? workspaceError.label : "none").")
            return nil
        }
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("Dismiss the system password prompt before opening the Brand profile.")
            return nil
        }

        if reachedReview {
            XCTAssertTrue(app.staticTexts["Verify your work email to finish setup."].exists,
                          "Unverified work email should remain a gate, without sending a verification message.")
            let accountDataEntry = app.buttons["brand-onboarding-account-data-entry"]
            XCTAssertTrue(accountDataEntry.waitForExistence(timeout: 10),
                          "A Brand can reach Account & data before work-email verification.")
            accountDataEntry.tap()
        } else {
            // The shared Staging Brand QA identity may already have a published
            // profile. In that case it correctly resumes the live Brand Desk;
            // reach account data through the normal profile settings route.
            brandProfileEntry.tap()
            let accountDataEntry = app.buttons["brand-profile.account-data"]
            let profileScroll = app.scrollViews["brand-profile.scroll-view"]
            guard profileScroll.waitForExistence(timeout: 10) else {
                XCTFail("Brand profile settings should expose its own scroll view.")
                return nil
            }
            let dock = app.buttons["brand-destination-desk"]
            func visibleInProfile(_ control: XCUIElement) -> Bool {
                guard control.exists else { return false }
                let scrollFrame = profileScroll.frame
                let visibleBottom = dock.exists ? min(dock.frame.minY, scrollFrame.maxY) : scrollFrame.maxY
                let frame = control.frame
                return !frame.isEmpty && frame.midY > scrollFrame.minY && frame.maxY + 16 < visibleBottom
                    && control.isHittable
            }
            func revealInProfile(_ control: XCUIElement) -> Bool {
                for _ in 0..<16 {
                    if visibleInProfile(control) { return true }
                    if control.exists, !control.frame.isEmpty, control.frame.midY < profileScroll.frame.midY {
                        profileScroll.swipeDown(velocity: .slow)
                    } else {
                        profileScroll.swipeUp(velocity: .slow)
                    }
                }
                return visibleInProfile(control)
            }
            let workspaceSettings = app.buttons["brand-profile.workspace-settings"]
            guard revealInProfile(workspaceSettings) else {
                XCTFail("Brand profile should expose Workspace settings above the navigation dock.")
                return nil
            }
            workspaceSettings.tap()
            guard revealInProfile(accountDataEntry) else {
                XCTFail("Account & data should be tappable above the Brand navigation dock.")
                return nil
            }
            accountDataEntry.tap()
        }

        guard app.navigationBars["Account and data"].waitForExistence(timeout: 10),
              app.staticTexts["Signed in as"].waitForExistence(timeout: 10) else {
            XCTFail("The synthetic Brand should reach its signed-in Account and data screen.")
            return nil
        }
        return app
    }

    @MainActor
    func testStagingBrandReconcilesReversibleDeletionFromSecondSession() async throws {
        let fixtureFile = try XCTUnwrap(ProcessInfo.processInfo.environment["COSIGN_QA_CREDENTIALS_FILE"])
        let fixture = try JSONDecoder().decode(
            StagingQACredentialsFile.self,
            from: Data(contentsOf: URL(fileURLWithPath: fixtureFile))
        )
        let session = try await StagingDeletionSession.signIn(fixture)
        let app = try XCTUnwrap(openStagingBrandAccountData((fixture.email, fixture.password)))
        let scroll = app.scrollViews["account-lifecycle.scroll-view"]
        let startButton = app.buttons["settings-deletion-request"]
        let cancelButton = app.buttons["settings-deletion-cancel"]
        for _ in 0..<8 where !startButton.isHittable { scroll.swipeUp() }
        guard startButton.isHittable, !cancelButton.exists else {
            XCTFail("Start with the synthetic Brand's inactive deletion state.")
            return
        }

        let requestID = UUID()
        addTeardownBlock {
            let status = try await session.readStatus()
            if status.request?.request_id == requestID, status.request?.status == "requested" {
                let result = try await session.cancel(requestID)
                XCTAssertEqual(result.request?.request_id, requestID)
                XCTAssertEqual(result.request?.status, "cancelled")
            }
        }
        XCUIDevice.shared.press(.home)
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.activate()
        guard app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended else {
            XCTFail("Background the app before the second session starts its request.")
            return
        }
        let before = try await session.readStatus()
        guard before.erasureIsLocked,
              before.request == nil || before.request?.status == "cancelled" else {
            XCTFail("Staging must have erasure locked and no open request before this test can start one.")
            return
        }
        let opened = try await session.request(requestID)
        XCTAssertEqual(opened.request?.request_id, requestID)
        XCTAssertEqual(opened.request?.status, "requested")
        XCTAssertTrue(opened.erasureIsLocked)

        app.activate()
        guard cancelButton.waitForExistence(timeout: 20) else {
            XCTFail("Foregrounding the app should show the request started in the second session.")
            return
        }
        XCTAssertFalse(startButton.exists)
        let confirmButton = app.buttons["settings-deletion-confirm"]
        XCTAssertTrue(confirmButton.exists)
        XCTAssertFalse(confirmButton.isEnabled)
        for _ in 0..<8 where !cancelButton.isHittable { scroll.swipeUp() }
        XCTAssertTrue(cancelButton.isHittable)
        cancelButton.tap()

        XCTAssertTrue(startButton.waitForExistence(timeout: 20),
                      "Cancelling should restore the request action.")
        let status = app.descendants(matching: .any)["settings-lifecycle-status"]
        XCTAssertTrue(status.waitForExistence(timeout: 10))
        XCTAssertEqual(status.label, "Deletion request cancelled.")
        let finished = try await session.readStatus()
        XCTAssertTrue(finished.erasureIsLocked)
        XCTAssertEqual(finished.request?.request_id, requestID)
        XCTAssertEqual(finished.request?.status, "cancelled")
        XCTAssertNil(finished.request?.scheduled_at)
        XCTAssertTrue(app.staticTexts["Signed in as"].exists)
    }

    @MainActor
    func testStagingCreatorCanPrepareAccountExport() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set Creator-only Staging QA credentials through the guarded Staging UI-test launcher.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Account export acceptance must use the synthetic Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }
        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10),
                      "The Creator Desk should expose the Office route before export acceptance.")
        if office.isHittable { office.tap() }
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 15),
                      "The Creator should reach the Office route before opening account data.")
        let accountSettings = app.buttons["creator-office.account-data"]
        XCTAssertTrue(accountSettings.waitForExistence(timeout: 10),
                      "Creator Office should expose the account-data route.")
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScroll.waitForExistence(timeout: 5))
        let officeDock = app.buttons["creator-destination-office"]
        for _ in 0..<20 where !accountSettings.isHittable
            || accountSettings.frame.maxY >= officeDock.frame.minY {
            officeScroll.swipeUp()
        }
        XCTAssertTrue(accountSettings.isHittable,
                      "Account & data should be reachable from Creator Office.")
        XCTAssertLessThan(accountSettings.frame.maxY, officeDock.frame.minY,
                          "Account & data must be fully above the fixed navigation dock before tapping.")
        attachScreenshot(of: app, named: "Staging Creator Office Account Data Entry")
        accountSettings.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))

        attachScreenshot(of: app, named: "Staging Creator Account Data Screen")
        let accountDataScroll = app.scrollViews["account-lifecycle.scroll-view"]
        XCTAssertTrue(accountDataScroll.waitForExistence(timeout: 5),
                      "The Account and data page should expose its own scroll view above the Office route.")
        let exportAction = app.buttons["settings-export-request"]
        for _ in 0..<8 where !exportAction.isHittable {
            accountDataScroll.swipeUp()
        }
        XCTAssertTrue(exportAction.isHittable,
                      "The synthetic signed-in Creator should be able to request its data export.")
        exportAction.tap()

        let shareAction = app.buttons["settings-export-share"]
        XCTAssertTrue(shareAction.waitForExistence(timeout: 45),
                      "A successful export should produce the native Save or share action.")
        XCTAssertTrue(shareAction.isHittable)
        attachScreenshot(of: app, named: "Staging Creator Account Export Ready")

        shareAction.tap()
        Thread.sleep(forTimeInterval: 1.5)
        let systemUI = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let saveToFiles = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label == %@", "Save to Files"))
            .firstMatch
        XCTAssertTrue(saveToFiles.waitForExistence(timeout: 5),
                      "The native share sheet should offer the Files destination for the JSON export.")
        attachScreenshot(of: systemUI, named: "Staging Creator Account Export Share Sheet")
        let exportStatus = app.staticTexts["settings-export-status"]
        XCTAssertTrue(exportStatus.waitForExistence(timeout: 10),
                      "The prepared export status should remain available behind the native share sheet.")
        XCTAssertEqual(exportStatus.label, "Export ready. Choose Save to Files or another option from the share sheet.")
        XCTAssertTrue(app.buttons["settings-export-share"].exists,
                      "The prepared export action should remain available behind the share sheet.")
        XCTAssertTrue(app.buttons["settings-export-refresh"].waitForExistence(timeout: 5),
                      "The Creator should be able to prepare another export.")
    }

    @MainActor
    private func openHeldStagingCreatorAccountData() throws -> (
        app: XCUIApplication, scroll: XCUIElement, preflight: XCUIElement, originalHold: String
    )? {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set the held synthetic Creator Staging QA credentials to run this check.")
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let email = app.textFields["Email address"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45) else {
            XCTFail("The held synthetic Creator must load before accessing account data.")
            return nil
        }
        _ = dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15)

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10))
        office.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 15))

        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScroll.waitForExistence(timeout: 10))
        let accountData = app.buttons["creator-office.account-data"]
        guard revealHeldCreatorAccountControl(accountData, in: officeScroll, above: office.frame.minY) else {
            XCTFail("Creator Office must expose the Account & data entry above the dock.")
            return nil
        }
        accountData.tap()

        let accountScroll = app.scrollViews["account-lifecycle.scroll-view"]
        XCTAssertTrue(accountScroll.waitForExistence(timeout: 10))
        let preflight = app.descendants(matching: .any)["settings-deletion-preflight"]
        guard preflight.waitForExistence(timeout: 20) else {
            XCTFail("The current account deletion preflight must load from Staging.")
            return nil
        }
        let originalHold = preflight.label
        XCTAssertTrue(app.buttons["settings-deletion-request"].exists,
                      "The hold must be actionable before submitting deletion.")
        XCTAssertFalse(app.buttons["settings-deletion-cancel"].exists)
        return (app, accountScroll, preflight, originalHold)
    }

    @MainActor
    private func revealHeldCreatorAccountControl(
        _ element: XCUIElement, in scroll: XCUIElement, above bottom: CGFloat? = nil
    ) -> Bool {
        for _ in 0..<10 {
            let scrollFrame = scroll.frame
            let frame = element.exists ? element.frame : .zero
            if !frame.isEmpty, frame.midY > scrollFrame.minY + 24,
               frame.maxY < (bottom ?? scrollFrame.maxY), element.isHittable {
                return true
            }
            if !frame.isEmpty && frame.midY < scrollFrame.midY {
                scroll.swipeDown()
            } else {
                scroll.swipeUp()
            }
        }
        return false
    }

    @MainActor
    func testStagingCreatorCanReviewAccountDeletionHoldRoutes() throws {
        guard let (app, accountScroll, preflight, originalHold) = try openHeldStagingCreatorAccountData() else { return }
        if ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_DELETION_DEAL_HOLD"] == "YES" {
            reviewActiveDealDeletionHold(app, accountScroll: accountScroll, preflight: preflight, originalHold: originalHold)
            return
        }
        guard reviewLinkedAccountsDeletionHold(app, accountScroll: accountScroll,
                                                preflight: preflight, originalHold: originalHold) else { return }
        reviewOpenSupportDeletionHold(app, accountScroll: accountScroll, preflight: preflight, originalHold: originalHold)
    }

    @MainActor
    private func reviewActiveDealDeletionHold(
        _ app: XCUIApplication, accountScroll: XCUIElement, preflight: XCUIElement, originalHold: String
    ) {
        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let dealID = "ebfdd7d9-cc4b-422a-ad23-8d4427f274a6"
        let hold = app.buttons["settings-deletion-deal-holds"]
        guard revealHeldCreatorAccountControl(hold, in: accountScroll), hold.isEnabled else {
            XCTFail("The current Creator’s preflight must offer the active-deal hold route.")
            return
        }
        hold.tap()

        let list = app.navigationBars["Deals and payments"]
        let row = app.descendants(matching: .any)["settings-deletion-deal.\(dealID)"].firstMatch
        guard list.waitForExistence(timeout: 15), row.waitForExistence(timeout: 20),
              row.label.contains(campaignTitle), row.isHittable else {
            XCTFail("The hold list must show the exact synthetic Creator deal and campaign title.")
            return
        }
        row.tap()

        let workroom = app.staticTexts["Deal details"].firstMatch
        let title = app.staticTexts[campaignTitle].firstMatch
        let nextStep = app.buttons["creator.deal.next-step"]
        guard workroom.waitForExistence(timeout: 15), title.waitForExistence(timeout: 20),
              nextStep.waitForExistence(timeout: 15), nextStep.label == "View brief" else {
            XCTFail("The held deal must open its actual unsigned Creator workroom for the pinned campaign.")
            return
        }
        XCTAssertFalse(app.buttons["deal.contract.creator-sign"].exists)
        XCTAssertFalse(app.buttons["Start work"].exists)
        let back = app.buttons["Back to my deals"].firstMatch
        guard back.exists, back.isHittable else {
            XCTFail("The workroom must offer a return to the deals and payments hold list.")
            return
        }
        back.tap()
        let done = list.buttons["Done"].firstMatch
        let reloaded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND enabled == true"), object: row
        )
        guard workroom.waitForNonExistence(timeout: 10),
              XCTWaiter.wait(for: [reloaded], timeout: 20) == .completed,
              row.label.contains(campaignTitle), done.exists, done.isHittable else {
            XCTFail("Back from the workroom must restore the exact deal in the refreshed hold list.")
            return
        }
        done.tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 10))
        assertHeldCreatorAccountPreflight(app, preflight: preflight, originalHold: originalHold)
        XCTAssertTrue(hold.isEnabled)
    }

    @MainActor
    private func reviewLinkedAccountsDeletionHold(
        _ app: XCUIApplication, accountScroll: XCUIElement, preflight: XCUIElement, originalHold: String
    ) -> Bool {
        XCTAssertTrue(originalHold.contains("2 connected social accounts need to be disconnected"))

        let linkedAccounts = app.buttons["settings-deletion-social-accounts"]
        XCTAssertTrue(app.buttons["settings-deletion-social-help"].exists,
                      "The preflight should offer support for a linked account that needs manual help.")
        guard revealHeldCreatorAccountControl(linkedAccounts, in: accountScroll), linkedAccounts.isEnabled else {
            XCTFail("The linked-account hold must open from the current Creator’s preflight.")
            return false
        }
        linkedAccounts.tap()

        let backToAccountData = app.buttons["Back to Account & data"]
        XCTAssertTrue(backToAccountData.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Account connections"].waitForExistence(timeout: 20))
        let currentAccounts = app.descendants(matching: .any).matching(NSPredicate(
            format: "(label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@) AND "
                + "(value BEGINSWITH %@ OR value BEGINSWITH %@ OR value BEGINSWITH %@ OR value BEGINSWITH %@)",
            "YouTube, ", "Instagram, ", "TikTok, ", "Connected", "Sync pending",
            "Limited provider permissions", "Provider unavailable"
        ))
        let originalAccounts = Set(currentAccounts.allElementsBoundByIndex.map(\.label))
        XCTAssertEqual(originalAccounts.count, 2, "The sheet must show the two current linked accounts.")
        XCTAssertFalse(app.staticTexts["Connect Instagram"].exists)
        XCTAssertFalse(app.staticTexts["Connect YouTube"].exists)
        XCTAssertFalse(app.staticTexts["Connect TikTok"].exists)
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "Connect ")).firstMatch.exists)
        XCTAssertFalse(app.buttons["Save changes"].exists)
        XCTAssertFalse(app.buttons["Retry save"].exists)
        XCTAssertFalse(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", "Show ")).firstMatch.exists)

        let disconnect = app.buttons.matching(NSPredicate(
            format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@",
            "creator-account-disconnect.", "Disconnect "
        )).firstMatch
        if disconnect.exists {
            let disconnectAction = disconnect.label
            if !disconnect.isHittable { app.scrollViews.firstMatch.swipeUp() }
            guard disconnect.isHittable else {
                XCTFail("An available disconnect control must be reachable from the linked-accounts sheet.")
                return false
            }
            disconnect.tap()
            let confirmation = app.staticTexts["\(disconnectAction) from Cosign?"]
            guard confirmation.waitForExistence(timeout: 10) else {
                XCTFail("The confirmation must name the selected provider before a disconnect.")
                return false
            }
            let dismiss = app.buttons.matching(NSPredicate(
                format: "label == %@ OR label == %@", "Cancel", "Close"
            )).allElementsBoundByIndex.first { !$0.frame.isEmpty && $0.isHittable }
            if let dismiss {
                dismiss.tap()
            } else {
                // A compact confirmation popover can omit an explicit cancel button.
                // This point is outside the action area and avoids either app's back control.
                let outsideDialog = app.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.15))
                let actionFrames = app.buttons.matching(NSPredicate(format: "label == %@", disconnectAction))
                    .allElementsBoundByIndex.map(\.frame)
                let dialogFrames = [confirmation.frame] + actionFrames
                guard !dialogFrames.contains(where: {
                    $0.insetBy(dx: -16, dy: -16).contains(outsideDialog.screenPoint)
                }) else {
                    XCTFail("The confirmation did not expose a safe dismissal point.")
                    return false
                }
                outsideDialog.tap()
            }
            guard confirmation.waitForNonExistence(timeout: 5) else {
                XCTFail("The disconnect confirmation should close without applying the action.")
                return false
            }
            XCTAssertEqual(Set(currentAccounts.allElementsBoundByIndex.map(\.label)), originalAccounts)
        }

        if !backToAccountData.isHittable { app.scrollViews.firstMatch.swipeDown() }
        guard backToAccountData.isHittable else {
            XCTFail("The linked-account sheet must provide a return to Account & data.")
            return false
        }
        backToAccountData.tap()
        guard backToAccountData.waitForNonExistence(timeout: 10) else {
            XCTFail("The linked-account sheet must dismiss when returning to Account & data.")
            return false
        }
        assertHeldCreatorAccountPreflight(app, preflight: preflight, originalHold: originalHold)
        XCTAssertTrue(linkedAccounts.isEnabled)
        return linkedAccounts.isEnabled && preflight.label == originalHold
    }

    @MainActor
    private func reviewOpenSupportDeletionHold(
        _ app: XCUIApplication, accountScroll: XCUIElement, preflight: XCUIElement, originalHold: String
    ) {
        XCTAssertTrue(originalHold.contains("1 support request needs to be resolved"))
        let supportCases = app.buttons["settings-deletion-support-cases"]
        guard revealHeldCreatorAccountControl(supportCases, in: accountScroll), supportCases.isEnabled else {
            XCTFail("The unresolved support hold must open only the current Creator’s case history.")
            return
        }
        supportCases.tap()

        let openCasesHeading = app.staticTexts["Open support cases"]
        XCTAssertTrue(openCasesHeading.waitForExistence(timeout: 20))
        for identifier in ["support.compose.subject", "support.compose.message", "support.compose.send"] {
            XCTAssertFalse(app.descendants(matching: .any)[identifier].exists,
                           "The deletion-hold route must omit the new case composer.")
        }
        let cases = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "support.case."))
        let firstCase = cases.firstMatch
        guard firstCase.waitForExistence(timeout: 20), firstCase.isHittable,
              let caseID = UUID(uuidString: String(firstCase.identifier.dropFirst("support.case.".count))) else {
            XCTFail("The unresolved hold should list the exact private support case.")
            return
        }
        XCTAssertEqual(cases.count, 1)
        let reference = "Case \(caseID.uuidString.prefix(8).uppercased())"
        XCTAssertTrue(firstCase.label.contains(reference))
        firstCase.tap()
        let caseNavigation = app.navigationBars["Support case"]
        XCTAssertTrue(caseNavigation.waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts[reference].waitForExistence(timeout: 20),
                      "The conversation must match the exact selected case after checking account access.")

        let back = caseNavigation.buttons.matching(NSPredicate(
            format: "label == %@ OR label == %@", "Support", "Back"
        )).firstMatch
        guard back.waitForExistence(timeout: 10), back.isHittable else {
            XCTFail("The private conversation must expose a path back to the open case history.")
            return
        }
        back.tap()
        XCTAssertTrue(openCasesHeading.waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["support.case.\(caseID.uuidString.lowercased())"].exists)
        let done = app.navigationBars["Support"].buttons["Done"]
        guard done.waitForExistence(timeout: 10), done.isHittable else {
            XCTFail("Open support cases should offer a way back to Account & data.")
            return
        }
        done.tap()
        XCTAssertTrue(openCasesHeading.waitForNonExistence(timeout: 10))
        assertHeldCreatorAccountPreflight(app, preflight: preflight, originalHold: originalHold)
        XCTAssertTrue(supportCases.isEnabled)
    }

    @MainActor
    private func assertHeldCreatorAccountPreflight(
        _ app: XCUIApplication, preflight: XCUIElement, originalHold: String
    ) {
        let refresh = app.buttons["settings-deletion-refresh"]
        let refreshSettled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: refresh
        )
        XCTAssertEqual(XCTWaiter.wait(for: [refreshSettled], timeout: 20), .completed,
                       "The deletion hold should load again after dismissing its remediation screen.")
        XCTAssertEqual(preflight.label, originalHold)
        XCTAssertTrue(app.buttons["settings-deletion-request"].exists)
        XCTAssertFalse(app.buttons["settings-deletion-cancel"].exists)
    }

    @MainActor
    func testStagingCreatorCanRequestAndCancelAccountDeletion() async throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only COSIGN_QA_EMAIL and COSIGN_QA_PASSWORD to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Deletion acceptance must use the synthetic Creator QA account.")
        try await runStagingAccountDeletionRequestAndCancel(
            credentials,
            expectsClearPreflight: false
        )
    }

    @MainActor
    func testStagingCreatorWithClearPreflightCanConfirmAndCancelAccountDeletion() async throws {
        guard let credentials = stagingQACredentials(account: "creator-clear-deletion") else {
            throw XCTSkip("Set staging-only clear-deletion Creator QA credentials to run this check.")
        }
        XCTAssertTrue(stagingQAEmail(credentials.email, matches: "creator-clear-deletion"),
                      "Clear-preflight acceptance must use its dedicated synthetic Staging account.")
        let fixturePath = try XCTUnwrap(ProcessInfo.processInfo.environment["COSIGN_QA_CREDENTIALS_FILE"])
        let fixture = try JSONDecoder().decode(
            StagingQACredentialsFile.self,
            from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.email.lowercased() == credentials.email.lowercased() else {
            XCTFail("The server readback session must use the exact clear-deletion UI identity.")
            return
        }
        let deletionSession = try await StagingDeletionSession.signIn(fixture)
        try await runStagingAccountDeletionRequestAndCancel(
            credentials,
            expectsClearPreflight: true,
            deletionSession: deletionSession,
            dropsConfirmationResponse: true
        )
    }

    @MainActor
    func testStagingCreatorRecoversCancellationAfterAppRelaunch() async throws {
        guard let credentials = stagingQACredentials(account: "creator-clear-deletion") else {
            throw XCTSkip("Set staging-only clear-deletion Creator QA credentials to run this check.")
        }
        XCTAssertTrue(stagingQAEmail(credentials.email, matches: "creator-clear-deletion"),
                      "Cancellation recovery must use its dedicated synthetic Staging account.")
        let fixturePath = try XCTUnwrap(ProcessInfo.processInfo.environment["COSIGN_QA_CREDENTIALS_FILE"])
        let fixture = try JSONDecoder().decode(
            StagingQACredentialsFile.self,
            from: Data(contentsOf: URL(fileURLWithPath: fixturePath))
        )
        guard fixture.email.lowercased() == credentials.email.lowercased() else {
            XCTFail("The independent status read must use the exact clear-deletion UI identity.")
            return
        }
        let deletionSession = try await StagingDeletionSession.signIn(fixture)
        try await runStagingAccountDeletionRequestAndCancel(
            credentials,
            expectsClearPreflight: true,
            deletionSession: deletionSession,
            holdsCancellationResponse: true
        )
    }

    @MainActor
    func testStagingCreatorDailyFeatureOptInShowsProfileAndRestoresPreference() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only COSIGN_STAGING_CREATOR_QA_EMAIL and password to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Daily Feature acceptance must use the synthetic Creator QA account.")
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "Daily Feature acceptance must never use a personal or Production identity.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10))
        office.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))

        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let entry = app.buttons["creator-daily-featured-settings-entry"]
        for _ in 0..<12 where !entry.isHittable {
            officeScroll.swipeUp()
        }
        XCTAssertTrue(entry.waitForExistence(timeout: 5) && entry.isHittable)
        entry.tap()
        XCTAssertEqual(app.staticTexts["workspace-route-title"].waitForExistence(timeout: 10), true)
        XCTAssertEqual(app.staticTexts["workspace-route-title"].label, "Daily feature")
        XCTAssertTrue(app.staticTexts["Featured today"].waitForExistence(timeout: 10))

        let toggle = app.descendants(matching: .any)["creator-daily-featured-opt-in"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 15),
                      "The signed-in Creator's saved rotation preference should load.")
        let initialValue = (toggle.value as? String)?.lowercased()
        guard ["0", "off", "false"].contains(initialValue ?? "") else {
            XCTFail("The synthetic fixture must start opted out; the test left its existing preference unchanged.")
            return
        }

        // Register cleanup only after proving this synthetic account starts
        // opted out. The teardown can then safely inspect the persisted value
        // and restore opt-out if a later assertion interrupts the test, with
        // no mutable state shared across XCTest's @Sendable teardown closure.
        addTeardownBlock {
            let office = app.buttons["creator-destination-office"]
            if office.waitForExistence(timeout: 3), office.isHittable {
                office.tap()
            }
            let officeHeading = app.staticTexts["Office"]
            guard officeHeading.waitForExistence(timeout: 10) else { return }

            let officeScroll = app.scrollViews["creator-office-scroll-view"]
            let entry = app.buttons["creator-daily-featured-settings-entry"]
            for _ in 0..<12 where !entry.isHittable {
                officeScroll.swipeUp()
            }
            guard entry.waitForExistence(timeout: 5), entry.isHittable else { return }
            entry.tap()

            let cleanupToggle = app.descendants(matching: .any)["creator-daily-featured-opt-in"]
            guard cleanupToggle.waitForExistence(timeout: 10) else { return }
            let value = (cleanupToggle.value as? String)?.lowercased()
            guard ["1", "on", "true"].contains(value ?? "") else { return }
            cleanupToggle.tap()
            let deadline = Date().addingTimeInterval(20)
            while Date() < deadline {
                let current = (cleanupToggle.value as? String)?.lowercased()
                if ["0", "off", "false"].contains(current ?? "") { break }
                Thread.sleep(forTimeInterval: 0.2)
            }
        }

        toggle.tap()

        let toggleDeadline = Date().addingTimeInterval(20)
        while Date() < toggleDeadline {
            let value = (toggle.value as? String)?.lowercased()
            if ["1", "on", "true"].contains(value ?? "") { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(["1", "on", "true"].contains((toggle.value as? String)?.lowercased() ?? ""),
                      "The preference should show the server-confirmed opt-in state.")

        let ownProfile = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "View public profile for Cosign QA Creator, at ")
        ).firstMatch
        XCTAssertTrue(ownProfile.waitForExistence(timeout: 20),
                      "Opting in should refresh the list so the published QA profile can appear.")
        XCTAssertTrue(app.staticTexts["Your public profile is included in the rotation."].waitForExistence(timeout: 5))
        ownProfile.tap()
        let publicProfileHeading = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Public Creator profile")
        ).firstMatch
        XCTAssertTrue(publicProfileHeading.waitForExistence(timeout: 15),
                      "A featured profile should open through the published Creator profile route.")
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))

        XCTAssertTrue(office.waitForExistence(timeout: 5) && office.isHittable,
                      "The workspace destination dock should remain available from a public profile.")
        office.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))
        for _ in 0..<12 where !entry.isHittable {
            officeScroll.swipeUp()
        }
        XCTAssertTrue(entry.isHittable)
        entry.tap()
        XCTAssertEqual(app.staticTexts["workspace-route-title"].waitForExistence(timeout: 10), true)

        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        XCTAssertTrue(["1", "on", "true"].contains((toggle.value as? String)?.lowercased() ?? ""))
        toggle.tap()
        let optOutDeadline = Date().addingTimeInterval(20)
        while Date() < optOutDeadline {
            let value = (toggle.value as? String)?.lowercased()
            if ["0", "off", "false"].contains(value ?? "") { break }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(["0", "off", "false"].contains((toggle.value as? String)?.lowercased() ?? ""),
                      "Opting out should show the server-confirmed preference.")
        XCTAssertTrue(app.staticTexts["Your profile has been removed from the rotation."].waitForExistence(timeout: 5))
        XCTAssertFalse(ownProfile.waitForExistence(timeout: 3),
                       "The Creator's profile should disappear from today's list after opt-out.")
    }

    @MainActor
    private func runStagingAccountDeletionRequestAndCancel(
        _ credentials: (email: String, password: String),
        expectsClearPreflight: Bool,
        deletionSession: StagingDeletionSession? = nil,
        dropsConfirmationResponse: Bool = false,
        holdsCancellationResponse: Bool = false
    ) async throws {
        let app = XCUIApplication()
        let requestIDForReadback = StagingDeletionRequestIDBox()
        if let deletionSession {
            let baseline = try await deletionSession.readStatus()
            guard baseline.erasureIsLocked,
                  !baseline.deletion_execution_enabled,
                  !baseline.policy_approved,
                  baseline.request == nil || baseline.request?.status == "cancelled",
                  baseline.request?.scheduled_at == nil,
                  baseline.request?.cancellation_deadline_at == nil else {
                XCTFail("Refusing UI acceptance unless the exact fixture is active, unscheduled, unapproved, and has no open request.")
                return
            }
            addTeardownBlock {
                // This fixture is dedicated to reversible lifecycle acceptance.
                // If UI assertions interrupt the flow, cancel only its current
                // unexecuted request and prove that the account remains locked
                // against erasure and active.
                let latest = try await deletionSession.readStatus()
                let expectedRequestID = requestIDForReadback.get()
                if let request = latest.request,
                   (expectedRequestID == nil || expectedRequestID == request.request_id),
                   ["requested", "confirmed_pending_review"].contains(request.status),
                   request.scheduled_at == nil,
                   request.cancellation_deadline_at == nil,
                   latest.erasureIsLocked {
                    let cancelled = try await deletionSession.cancel(request.request_id)
                    XCTAssertEqual(cancelled.request?.request_id, request.request_id)
                    XCTAssertEqual(cancelled.request?.status, "cancelled")
                }
                let final = try await deletionSession.readStatus()
                XCTAssertTrue(final.erasureIsLocked,
                              "The exact QA fixture must remain ineligible for account erasure after cleanup.")
                XCTAssertTrue(final.request == nil || final.request?.status == "cancelled",
                              "A failed UI acceptance must leave no active deletion request.")
                XCTAssertNil(final.request?.scheduled_at)
                XCTAssertNil(final.request?.cancellation_deadline_at)
            }
            let requestID = UUID()
            requestIDForReadback.set(requestID)
            let requested = try await deletionSession.request(requestID)
            guard requested.erasureIsLocked,
                  requested.request?.request_id == requestID,
                  requested.request?.status == "requested",
                  requested.request?.scheduled_at == nil,
                  requested.request?.cancellation_deadline_at == nil else {
                XCTFail("The fixture must open the exact reversible request before UI confirmation.")
                return
            }
        }

        addTeardownBlock {
            // If an assertion interrupts the flow after the request is written,
            // cancel it while the signed-in QA session is still available.
            let cancelAction = app.buttons["settings-deletion-cancel"]
            if cancelAction.waitForExistence(timeout: 2), cancelAction.isHittable {
                cancelAction.tap()
                _ = app.buttons["settings-deletion-request"].waitForExistence(timeout: 10)
            }
        }

        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        if dropsConfirmationResponse {
            app.launchArguments.append("-cosign.dropAccountDeletionConfirmationResponseForUITests")
        }
        if holdsCancellationResponse {
            app.launchArguments.append("-cosign.holdAccountDeletionCancellationResponseForUITests")
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        if expectsClearPreflight {
            let accountDataEntry = app.buttons["creatorSetupDeskAccountData"]
            XCTAssertTrue(accountDataEntry.waitForExistence(timeout: 45),
                          "An in-progress Creator must be able to reach account deletion and export settings.")
            _ = dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 8)
            accountDataEntry.tap()
        } else {
            XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))
            let office = app.buttons["creator-destination-office"]
            XCTAssertTrue(office.waitForExistence(timeout: 10))
            _ = dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 8)
            office.tap()
            XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))
            let officeScroll = app.scrollViews["creator-office-scroll-view"]
            XCTAssertTrue(officeScroll.waitForExistence(timeout: 10))
            let accountSettings = app.buttons["creator-office.account-data"]
            for _ in 0..<10 {
                let scrollFrame = officeScroll.frame
                let rowFrame = accountSettings.frame
                if accountSettings.isHittable,
                   rowFrame.midY > scrollFrame.minY + 24,
                   rowFrame.midY < scrollFrame.maxY - 24 {
                    break
                }
                officeScroll.swipeUp()
            }
            XCTAssertTrue(accountSettings.isHittable,
                          "Account & data should be reachable from Creator Office.")
            accountSettings.tap()
        }
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))

        let accountDataScroll = app.scrollViews["account-lifecycle.scroll-view"]
        XCTAssertTrue(accountDataScroll.waitForExistence(timeout: 10))
        func reveal(_ control: XCUIElement) -> Bool {
            guard control.waitForExistence(timeout: 15) else { return false }
            for _ in 0..<8 {
                let scrollFrame = accountDataScroll.frame
                let controlFrame = control.frame
                if control.isHittable,
                   controlFrame.midY > scrollFrame.minY + 24,
                   controlFrame.midY < scrollFrame.maxY - 24 {
                    return true
                }
                if !control.isHittable, dismissVisiblePasswordPrompt(in: app) { continue }
                if !controlFrame.isEmpty && controlFrame.midY < scrollFrame.midY {
                    accountDataScroll.swipeDown()
                } else {
                    accountDataScroll.swipeUp()
                }
            }
            return control.isHittable
        }
        let requestAction = app.buttons["settings-deletion-request"]
        let cancelAction = app.buttons["settings-deletion-cancel"]
        let refreshDeletionStatus = app.buttons["settings-deletion-refresh"]

        let statusMessage = app.descendants(matching: .any)["settings-lifecycle-status"]
        if deletionSession == nil {
            // Recover safely from a request left by an interrupted prior QA run.
            if cancelAction.waitForExistence(timeout: 5), reveal(cancelAction) {
                cancelAction.tap()
                XCTAssertTrue(requestAction.waitForExistence(timeout: 15),
                              "A cancelled QA request should return to the request action.")
            }
            guard reveal(requestAction) else {
                XCTFail("The request action must be visible and hittable in Account and data.")
                return
            }
            requestAction.tap()
            let confirmRequestAction = app.buttons["Request deletion"]
            XCTAssertTrue(confirmRequestAction.waitForExistence(timeout: 5),
                          "The request should require explicit confirmation before it is recorded.")
            confirmRequestAction.tap()
            XCTAssertTrue(statusMessage.waitForExistence(timeout: 10))
            XCTAssertTrue(statusMessage.label.contains("Request received"),
                          "The UI should confirm receipt without claiming that deletion occurred.")
        }
        XCTAssertTrue(cancelAction.waitForExistence(timeout: 20),
                      "A recorded request must expose its reversible cancellation action.")

        let preflight = app.descendants(matching: .any)["settings-deletion-preflight"]
        XCTAssertTrue(preflight.waitForExistence(timeout: 10),
                      "The request status should include the current server-derived deletion preflight.")
        let hasServerBlockers = preflight.label.contains("Before deletion can proceed:")
        XCTAssertEqual(hasServerBlockers, !expectsClearPreflight,
                       "The selected synthetic Creator fixture must match the intended preflight path.")
        if !expectsClearPreflight {
            let expectedHolds = [
                "5 active deals need to be completed",
                "2 connected social accounts need to be disconnected",
                "1 support request needs to be resolved",
            ]
            for hold in expectedHolds {
                XCTAssertTrue(preflight.label.contains(hold),
                              "The held Creator fixture should display its current server hold: \(hold).")
            }
            let beforeRefresh = preflight.label
            guard reveal(refreshDeletionStatus) else {
                XCTFail("The blocked-request path should expose the read-only Refresh status action.")
                return
            }
            refreshDeletionStatus.tap()
            let refreshSettled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isEnabled == true"), object: refreshDeletionStatus
            )
            XCTAssertEqual(XCTWaiter.wait(for: [refreshSettled], timeout: 20), .completed,
                           "The read-only hold refresh should finish before confirmation is checked.")
            XCTAssertEqual(preflight.label, beforeRefresh,
                           "Refreshing must preserve the same server-reported holds for this Creator.")
            for hold in expectedHolds {
                XCTAssertTrue(preflight.label.contains(hold))
            }
        }
        if !holdsCancellationResponse {
            let confirmationField = app.textFields["settings-deletion-confirmation"]
            guard reveal(confirmationField) else {
                XCTFail("The requested deletion must expose its confirmation phrase field.")
                return
            }
            let confirmDeletionAction = app.buttons["settings-deletion-confirm"]
            XCTAssertTrue(confirmDeletionAction.waitForExistence(timeout: 5))
            if hasServerBlockers {
                // Never dispatch confirmation for a server-blocked fixture,
                // even if a presentation regression accidentally enables the
                // phrase field or button.
                XCTAssertFalse(confirmationField.isEnabled,
                               "An active account hold must keep the confirmation phrase field disabled.")
                XCTAssertFalse(confirmDeletionAction.isEnabled,
                               "An active account hold must keep confirmation disabled before any dispatch.")
                let deletionStatus = app.staticTexts["settings-deletion-status-description"]
                XCTAssertTrue(deletionStatus.waitForExistence(timeout: 5))
                XCTAssertTrue(deletionStatus.label.contains(
                    "Resolve the account holds, then refresh status before confirming."
                ), "The blocked request should explain that the holds must be resolved and rechecked.")
                guard reveal(cancelAction) else {
                    XCTFail("The blocked request must remain cancellable without confirming it.")
                    return
                }
                cancelAction.tap()
                XCTAssertTrue(requestAction.waitForExistence(timeout: 20),
                              "The same blocked request should close through its reversible cancellation action.")
                XCTAssertTrue(statusMessage.waitForExistence(timeout: 10))
                XCTAssertTrue(statusMessage.label.contains("cancelled"),
                              "Cancelling the blocked request must leave the account active.")
                XCTAssertEqual(deletionStatus.label, "Your previous request was cancelled.")
                XCTAssertFalse(cancelAction.exists)
                return
            }
            if dropsConfirmationResponse {
                guard confirmationField.isEnabled else {
                    XCTFail("Response-loss acceptance requires a clear server preflight and an enabled confirmation field.")
                    return
                }
            }
            guard confirmationField.isEnabled else {
                XCTAssertFalse(confirmDeletionAction.isEnabled,
                               "Confirmation must stay disabled until Staging reflects the unapproved-duration gate.")
                let deletionStatus = app.staticTexts["settings-deletion-status-description"]
                XCTAssertTrue(deletionStatus.waitForExistence(timeout: 5))
                XCTAssertTrue(deletionStatus.label.contains(
                    "The cancellation period is pending an owner decision"
                ), "The app should explain that Staging reflects the undecided cancellation-period policy.")
                cancelAction.tap()
                XCTAssertTrue(requestAction.waitForExistence(timeout: 20),
                              "The unconfirmed request must remain reversible while the server policy is corrected.")
                XCTAssertTrue(statusMessage.waitForExistence(timeout: 10))
                XCTAssertTrue(statusMessage.label.contains("cancelled"),
                              "Cancelling the unconfirmed request must leave the account active.")
                XCTAssertEqual(deletionStatus.label, "Your previous request was cancelled.")
                XCTAssertFalse(cancelAction.exists,
                               "The same reversible request must be closed after cancellation.")
                return
            }

            confirmationField.tap()
            confirmationField.typeText("DELETE MY COSIGN ACCOUNT")
            XCTAssertTrue(confirmDeletionAction.isEnabled,
                          "The confirmation action should enable only for the exact phrase.")
            let keyboardDone = app.keyboards.buttons["Done"]
            XCTAssertTrue(keyboardDone.waitForExistence(timeout: 5),
                          "The phrase keyboard should offer a non-submitting Done action.")
            keyboardDone.tap()
            XCTAssertTrue(confirmDeletionAction.isEnabled,
                          "Dismissing the phrase keyboard must preserve the ready confirmation state.")
            if let deletionSession {
                let beforeConfirmation = try await deletionSession.readStatus()
                XCTAssertEqual(beforeConfirmation.request?.request_id, requestIDForReadback.get())
                XCTAssertEqual(beforeConfirmation.request?.status, "requested",
                               "Keyboard Done must not submit or advance the reversible request.")
            }
            guard reveal(confirmDeletionAction) else {
                XCTFail("The confirmation action must be visible above the keyboard.")
                return
            }
            confirmDeletionAction.tap()

            if hasServerBlockers {
                // The combined SwiftUI error row exposes the message through the
                // row identifier, rather than the nested Text identifier.
                let lifecycleError = app.staticTexts["settings-lifecycle-error"]
                XCTAssertTrue(lifecycleError.waitForExistence(timeout: 20),
                              "The server must reject confirmation while its preflight blockers remain.")
                XCTAssertTrue(lifecycleError.label.contains("Resolve the deletion blockers shown above"),
                              "The UI should explain why the request cannot advance.")
            } else {
                let confirmedPredicate = NSPredicate(
                    format: "label CONTAINS %@",
                    "Confirmed. Your request is awaiting staff review"
                )
                let confirmedExpectation = XCTNSPredicateExpectation(
                    predicate: confirmedPredicate,
                    object: statusMessage
                )
                let confirmationWaitResult = await XCTWaiter.fulfillment(
                    of: [confirmedExpectation], timeout: 20
                )
                XCTAssertEqual(confirmationWaitResult, .completed,
                               "The UI must surface the exact confirmed state after the response-loss recovery readback.")
                XCTAssertTrue(statusMessage.label.contains("Confirmed. Your request is awaiting staff review"),
                              "Confirmation must say the request is under review, not that deletion happened.")
                XCTAssertTrue(statusMessage.label.contains(
                    "The cancellation period still needs an owner decision"
                ), "The confirmed request should explain that its duration is undecided while remaining under review.")
                XCTAssertTrue(statusMessage.label.contains("Your account stays active."),
                              "Confirming a deletion request must not claim the account was erased.")
                if let deletionSession {
                    let confirmed = try await deletionSession.readStatus()
                    XCTAssertEqual(confirmed.request?.status, "confirmed_pending_review")
                    XCTAssertEqual(confirmed.request?.request_id, requestIDForReadback.get(),
                                   "Readback must refer to the same request the UI created.")
                    XCTAssertNil(confirmed.request?.scheduled_at)
                    XCTAssertNil(confirmed.request?.cancellation_deadline_at)
                    XCTAssertFalse(confirmed.deletion_execution_enabled)
                    XCTAssertFalse(confirmed.policy_approved)
                    XCTAssertTrue(confirmed.erasureIsLocked)
                }
            }
        }

        guard reveal(cancelAction) else {
            XCTFail("The reversible cancellation action must remain reachable after confirmation.")
            return
        }
        cancelAction.tap()
        if holdsCancellationResponse, let deletionSession {
            let expectedRequestID = try XCTUnwrap(requestIDForReadback.get())
            let updatingPredicate = NSPredicate(format: "label == %@", "Updating…")
            let updatingExpectation = XCTNSPredicateExpectation(
                predicate: updatingPredicate,
                object: cancelAction
            )
            let updatingResult = await XCTWaiter.fulfillment(of: [updatingExpectation], timeout: 10)
            XCTAssertEqual(updatingResult, .completed,
                           "The response hold should keep the native cancellation action pending.")
            XCTAssertFalse(cancelAction.isEnabled,
                           "The native action must remain suspended after the server acknowledged cancellation.")

            let serverReadDeadline = Date().addingTimeInterval(35)
            var cancelledReadback: StagingDeletionSession.Snapshot?
            while Date() < serverReadDeadline {
                let snapshot = try await deletionSession.readStatus()
                if snapshot.request?.request_id == expectedRequestID,
                   snapshot.request?.status == "cancelled" {
                    cancelledReadback = snapshot
                    break
                }
                try await Task.sleep(for: .milliseconds(500))
            }
            guard let cancelledReadback else {
                XCTFail("The independent same-owner read should observe cancellation while the app is still waiting.")
                return
            }
            XCTAssertEqual(cancelledReadback.request?.request_id, expectedRequestID)
            XCTAssertEqual(cancelledReadback.request?.status, "cancelled")
            XCTAssertNil(cancelledReadback.request?.scheduled_at)
            XCTAssertNil(cancelledReadback.request?.cancellation_deadline_at)
            XCTAssertFalse(cancelledReadback.deletion_execution_enabled)
            XCTAssertFalse(cancelledReadback.policy_approved)
            XCTAssertTrue(cancelledReadback.erasureIsLocked)
            let heldStatusMessage = app.staticTexts["settings-lifecycle-status"]
            XCTAssertTrue(!heldStatusMessage.exists || !heldStatusMessage.label.contains("cancelled"),
                           "The held app must not report completion before its response/readback resumes.")

            app.terminate()
            XCTAssertEqual(app.state, .notRunning)
            app.launchArguments = [
                "-cosign.skipCreatorLoginRewardForUITests",
                "-cosign.disableProductAnalyticsForUITests",
                "-cosign.disableCreatorReminderMaterializationForUITests",
            ]
            app.launch()
            if app.staticTexts["Creator partnerships"].waitForExistence(timeout: 3) {
                app.buttons["Continue"].tap()
                continueWithEmailWhenNeeded(in: app)
            }
            if app.textFields["Email address"].waitForExistence(timeout: 3) {
                let emailField = app.textFields["Email address"]
                emailField.tap()
                emailField.typeText(credentials.email)
                let passwordField = app.secureTextFields["Password"]
                XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
                passwordField.tap()
                passwordField.typeText(credentials.password)
                app.buttons["Sign in"].tap()
            }

            let accountDataEntry = app.buttons["creatorSetupDeskAccountData"]
            if accountDataEntry.waitForExistence(timeout: 45) {
                accountDataEntry.tap()
            }
            XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 30),
                          "After relaunch, the Creator can reopen Account and data.")
            let description = app.staticTexts["settings-deletion-status-description"]
            XCTAssertTrue(description.waitForExistence(timeout: 15))
            XCTAssertEqual(description.label, "Your previous request was cancelled.",
                           "The refreshed native screen must show the exact cancelled request state.")
            XCTAssertTrue(statusMessage.waitForExistence(timeout: 10),
                          "The relaunched account screen should render the exact persisted cancellation receipt.")
            XCTAssertEqual(statusMessage.label, "Deletion request cancelled.",
                           "The native cancellation outcome should be restored from the exact saved receipt.")
            XCTAssertTrue(app.buttons["settings-deletion-request"].exists)
            XCTAssertFalse(app.buttons["settings-deletion-cancel"].exists)
            XCTAssertTrue(app.staticTexts["Signed in as"].exists,
                          "Cancellation recovery must leave the synthetic Creator signed in.")
            let final = try await deletionSession.readStatus()
            XCTAssertEqual(final.request?.request_id, expectedRequestID)
            XCTAssertEqual(final.request?.status, "cancelled")
            XCTAssertNil(final.request?.scheduled_at)
            XCTAssertNil(final.request?.cancellation_deadline_at)
            XCTAssertFalse(final.deletion_execution_enabled)
            XCTAssertFalse(final.policy_approved)
            XCTAssertTrue(final.erasureIsLocked)
            return
        }
        XCTAssertTrue(requestAction.waitForExistence(timeout: 20),
                      "Cancellation should restore the request action while keeping the account active.")
        XCTAssertTrue(statusMessage.waitForExistence(timeout: 10))
        XCTAssertTrue(statusMessage.label.contains("cancelled"),
                      "The UI should confirm cancellation and that account data remains.")
        XCTAssertTrue(app.staticTexts["Signed in as"].exists,
                      "The reversible flow must leave the Creator session active.")
        if let deletionSession {
            let cancelled = try await deletionSession.readStatus()
            XCTAssertEqual(cancelled.request?.request_id, requestIDForReadback.get(),
                           "Cancellation readback must target the exact confirmed request.")
            XCTAssertEqual(cancelled.request?.status, "cancelled")
            XCTAssertNil(cancelled.request?.scheduled_at)
            XCTAssertNil(cancelled.request?.cancellation_deadline_at)
            XCTAssertFalse(cancelled.deletion_execution_enabled)
            XCTAssertFalse(cancelled.policy_approved)
            XCTAssertTrue(cancelled.erasureIsLocked)
        }
    }

    @MainActor
    private func dismissVisiblePasswordPrompt(in app: XCUIApplication) -> Bool {
        // The Simulator's Passwords sheet can sit outside both accessibility trees.
        guard let screen = XCUIScreen.main.screenshot().image.cgImage else { return false }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        guard (try? VNImageRequestHandler(cgImage: screen).perform([request])) != nil else { return false }
        let text = request.results ?? []
        guard text.contains(where: { $0.topCandidates(1).first?.string == "Save Password?" }),
              let dismissal = text.first(where: { $0.topCandidates(1).first?.string == "Not Now" }) else {
            return false
        }
        app.coordinate(withNormalizedOffset: CGVector(
            dx: dismissal.boundingBox.midX, dy: 1 - dismissal.boundingBox.midY
        )).tap()
        return true
    }

    @MainActor
    func testStagingCreatorReferralPendingRoute() throws {
        guard let credentials = stagingQACredentials(account: "creator-referral") else {
            throw XCTSkip("Set staging-only COSIGN_STAGING_CREATOR_QA_EMAIL and COSIGN_STAGING_CREATOR_QA_PASSWORD to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The referral route check must use the synthetic Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45) else {
            XCTFail("The synthetic Creator should reach Desk before opening Office.")
            return
        }
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }

        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10) && office.isHittable else {
            XCTFail("Creator Desk should expose its Office destination.")
            return
        }
        office.tap()
        let officeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScrollView.waitForExistence(timeout: 10),
                      "Creator Office should open before its referral entry is selected.")
        let referralEntry = app.buttons["creator-referral-program-entry"]
        XCTAssertTrue(referralEntry.waitForExistence(timeout: 10),
                      "Creator Office should render its referral entry before the scroll begins.")
        for _ in 0..<10 {
            if referralEntry.isHittable { break }
            officeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        let referralEntryIsHittable = referralEntry.isHittable
        if !referralEntryIsHittable {
            attachScreenshot(of: app, named: "Creator Office referral entry after scrolling")
        }
        XCTAssertTrue(referralEntryIsHittable,
                      "Creator Office should scroll the referral entry into a tappable position.")
        referralEntry.tap()

        let referralRoute = app.descendants(matching: .any)["creator-referral-program"]
        XCTAssertTrue(referralRoute.waitForExistence(timeout: 10),
                      "The Creator referral destination should open after tapping its Office entry.")
        // SwiftUI exposes these Text views through their rendered labels in
        // XCTest even though their source accessibility identifiers are not
        // present in the simulator's accessibility snapshot.
        let referralStatus = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Pending launch. Referral links and rewards are not active yet.")
        ).firstMatch
        let visibleReferralLabels = app.staticTexts.allElementsBoundByIndex.map(\.label)
            .filter { $0.localizedCaseInsensitiveContains("referral")
                || $0.localizedCaseInsensitiveContains("pending launch")
                || $0.localizedCaseInsensitiveContains("sign in") }
            .joined(separator: " | ")
        XCTAssertTrue(referralStatus.waitForExistence(timeout: 10),
                      "The referral route should explain that launch is still pending. Visible referral labels: \(visibleReferralLabels)")
        XCTAssertTrue(referralStatus.label.localizedCaseInsensitiveContains("pending launch"))
        XCTAssertTrue(referralStatus.label.localizedCaseInsensitiveContains("referral links and rewards are not active yet"))
        let referralAvailability = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Review the planned rules below.")
        ).firstMatch
        XCTAssertTrue(referralAvailability.waitForExistence(timeout: 5))
        XCTAssertTrue(referralAvailability.label.localizedCaseInsensitiveContains(
            "you can’t share a link, earn, or claim referral rewards until the program opens"
        ))
        let rewardTiming = app.staticTexts.matching(
            NSPredicate(
                format: "label CONTAINS[c] %@",
                "The reward release period is still undecided. Rewards stay off during this preview."
            )
        ).firstMatch
        XCTAssertTrue(rewardTiming.waitForExistence(timeout: 5),
                      "The pending route should say the release period has not been decided.")
        XCTAssertFalse(rewardTiming.label.localizedCaseInsensitiveContains("30 calendar days"))
        XCTAssertTrue(rewardTiming.label.localizedCaseInsensitiveContains("deal is complete, the Brand approves it"))
        XCTAssertTrue(rewardTiming.label.localizedCaseInsensitiveContains("final payment clears"))
        XCTAssertTrue(rewardTiming.label.localizedCaseInsensitiveContains("last approved payment clears"))
        XCTAssertTrue(rewardTiming.label.localizedCaseInsensitiveContains("refunds or chargebacks can reverse"))
        let futureSubscriptionRewards = app.staticTexts.matching(
            NSPredicate(
                format: "label CONTAINS[c] %@",
                "Cosign subscriptions aren’t offered at launch"
            )
        ).firstMatch
        XCTAssertTrue(futureSubscriptionRewards.waitForExistence(timeout: 5),
                      "The pending route should disclose subscription rewards without activating them.")
        XCTAssertTrue(futureSubscriptionRewards.label.localizedCaseInsensitiveContains(
            "these rewards stay inactive"
        ))
        XCTAssertTrue(futureSubscriptionRewards.label.localizedCaseInsensitiveContains(
            "50% of a Creator’s subscription payments during the first six months"
        ))
        XCTAssertTrue(futureSubscriptionRewards.label.localizedCaseInsensitiveContains(
            "25% of a Brand’s during its first 12 months"
        ))
        XCTAssertTrue(futureSubscriptionRewards.label.localizedCaseInsensitiveContains(
            "staying subscribed through month 12 earns another $50"
        ))
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "referral link")).count,
            0,
            "A pending referral program must not expose a usable referral-link action."
        )
    }

    @MainActor
    func testStagingCreatorWalletRouteOpensFromOffice() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The Wallet route check must use the synthetic Creator account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45) else {
            XCTFail("The synthetic Creator should reach Desk before opening Wallet.")
            return
        }
        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10) && office.isHittable else {
            XCTFail("Creator Desk should expose its Office destination.")
            return
        }
        office.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))

        let officeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScrollView.waitForExistence(timeout: 10))
        let walletAction = app.buttons["creator-wallet-office-entry"]
        XCTAssertTrue(walletAction.waitForExistence(timeout: 10),
                      "Creator Office should render its Wallet destination.")
        for _ in 0..<10 {
            if walletAction.isHittable { break }
            officeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        guard walletAction.isHittable else {
            attachScreenshot(of: app, named: "Creator Office Wallet entry")
            XCTFail("Creator Office should scroll the Wallet destination above its dock.")
            return
        }
        attachScreenshot(of: app, named: "Creator Office before Wallet")
        walletAction.tap()
        Thread.sleep(forTimeInterval: 0.5)
        attachScreenshot(of: app, named: "Creator Wallet after Office tap")

        let walletTitle = app.staticTexts["workspace-route-title"]
        let walletOpened = walletTitle.waitForExistence(timeout: 10)
        XCTAssertTrue(walletOpened,
                      "Office Wallet action should open Wallet. Visible text: "
                        + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        if walletOpened {
            XCTAssertEqual(walletTitle.label, "Wallet")
        }
        XCTAssertTrue(
            app.staticTexts["Balance and contract payment records"].waitForExistence(timeout: 10),
            "Wallet should display its balance and contract-payment summary."
        )
        let backToOffice = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Back to Office")
        ).firstMatch
        XCTAssertTrue(backToOffice.waitForExistence(timeout: 10),
                      "Wallet should provide a visible return to Creator Office.")
        backToOffice.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testStagingCreatorCanStartStripeTestConnectOnboarding() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Stripe Test Connect setup must use the synthetic Creator account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45) else {
            XCTFail("The synthetic Creator should reach Desk before opening payout setup.")
            return
        }
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }
        let office = app.buttons["creator-destination-office"]
        guard office.waitForExistence(timeout: 10) && office.isHittable else {
            attachScreenshot(of: app, named: "Stripe Staging Creator Office destination")
            XCTFail("Creator Desk should expose its Office destination.")
            return
        }
        office.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))

        let officeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScrollView.waitForExistence(timeout: 10))
        let walletAction = app.buttons["creator-wallet-office-entry"]
        XCTAssertTrue(walletAction.waitForExistence(timeout: 10))
        for _ in 0..<10 where !walletAction.isHittable {
            officeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        guard walletAction.isHittable else {
            XCTFail("Creator Office should expose Wallet above its dock.")
            return
        }
        walletAction.tap()

        let walletTitle = app.staticTexts["workspace-route-title"]
        XCTAssertTrue(walletTitle.waitForExistence(timeout: 10))
        XCTAssertEqual(walletTitle.label, "Wallet")
        XCTAssertTrue(app.staticTexts["Payout setup"].waitForExistence(timeout: 20))
        let payoutStatusLabels = ["Setup started", "More details needed", "Under review", "Ready in test mode"]
        let payoutStatus = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", payoutStatusLabels)
        ).firstMatch
        guard payoutStatus.waitForExistence(timeout: 20) else {
            attachScreenshot(of: app, named: "Stripe payout status missing")
            XCTFail("Wallet should show the Creator’s server-confirmed Stripe status.")
            return
        }
        let lastChecked = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH[c] %@", "Status checked at")
        ).firstMatch
        guard lastChecked.waitForExistence(timeout: 20) else {
            attachScreenshot(of: app, named: "Stripe status last-checked label missing")
            XCTFail("Wallet should show when Stripe status was last checked.")
            return
        }
        let initialStatusLabel = lastChecked.label
        let walletScrollView = app.scrollViews.firstMatch
        let identifiedStartButton = app.buttons["creator.wallet.stripe-connect.start"]
        let supportedActionTitles: Set<String> = [
            "Set up Stripe payouts",
            "Continue setup",
            "Finish verification",
            "Refresh payout status",
        ]
        let labelledStartButton = app.buttons.matching(
            NSPredicate(format: "label IN %@", Array(supportedActionTitles))
        ).firstMatch
        let startButton = identifiedStartButton.exists ? identifiedStartButton : labelledStartButton
        guard startButton.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Creator Wallet Stripe Test Connect unavailable")
            XCTFail("Wallet should expose its Stripe Test setup action. Visible buttons: "
                + app.buttons.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                + ". Visible text: "
                + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
            return
        }
        for _ in 0..<12 where !startButton.isHittable {
            walletScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard startButton.isHittable else {
            XCTFail("Stripe Test Connect setup should be reachable in Creator Wallet.")
            return
        }
        startButton.tap()

        let doneButton = app.buttons["Done"]
        let stripeWebView = app.webViews.firstMatch
        let stripeSheetOpened = doneButton.waitForExistence(timeout: 15)
            || stripeWebView.waitForExistence(timeout: 15)
        guard stripeSheetOpened else {
            attachScreenshot(of: app, named: "Creator Stripe Test Connect start result")
            XCTFail("Starting payout setup should open Stripe’s hosted onboarding sheet. Visible buttons: "
                + app.buttons.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                + ". Visible text: "
                + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
            return
        }
        if doneButton.exists { doneButton.tap() }

        let statusRefreshExpectation = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", initialStatusLabel),
            object: lastChecked
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [statusRefreshExpectation], timeout: 20),
            .completed,
            "Returning from Stripe onboarding should refresh the server-confirmed payout status."
        )
        XCTAssertTrue(payoutStatusLabels.contains(payoutStatus.label),
                      "Wallet should display a valid status returned by the Staging Stripe handler.")

        let continueSetup = app.buttons["creator.wallet.stripe-connect.start"].exists
            ? app.buttons["creator.wallet.stripe-connect.start"]
            : app.buttons.matching(
                NSPredicate(format: "label IN %@", Array(supportedActionTitles))
            ).firstMatch
        XCTAssertTrue(continueSetup.waitForExistence(timeout: 15))
        XCTAssertTrue(supportedActionTitles.contains(continueSetup.label),
                      "The wallet should retain a supported Stripe action after returning from setup.")
        let setupPermissionError = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Stripe account permission")
        ).firstMatch
        XCTAssertFalse(setupPermissionError.exists,
                       "The configured Stripe Test key should be able to start Connect onboarding.")
        XCTAssertTrue(app.staticTexts["Stripe collects identity and bank details. Cosign receives verification status only. This Staging setup does not send money."].exists)
    }

    @MainActor
    func testStagingCreatorCampaignCalendarRouteOpensFromOffice() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The Campaign calendar route check must use the synthetic Creator account.")

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before opening the calendar.")
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("Dismiss the system credential prompt before the calendar route.")
            return
        }
        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10) && office.isHittable,
                      "Creator Desk should expose its Office destination.")
        office.tap()
        XCTAssertTrue(app.staticTexts["Office"].waitForExistence(timeout: 10))

        let officeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScrollView.waitForExistence(timeout: 10))
        let calendarEntry = app.buttons["creator-campaign-calendar-entry"]
        XCTAssertTrue(calendarEntry.waitForExistence(timeout: 10),
                      "Creator Office should render the Campaign calendar destination.")
        for _ in 0..<10 {
            if calendarEntry.isHittable { break }
            officeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        guard calendarEntry.isHittable else {
            attachScreenshot(of: app, named: "Creator Office Campaign calendar entry")
            XCTFail("Creator Office should scroll the Campaign calendar destination above its dock.")
            return
        }
        calendarEntry.tap()

        let calendarTitle = app.staticTexts["workspace-route-title"]
        XCTAssertTrue(calendarTitle.waitForExistence(timeout: 10),
                      "Office should open the Campaign calendar as a workspace route.")
        XCTAssertEqual(calendarTitle.label, "Calendar")
        let emptyState = app.staticTexts["No campaign deadlines yet."]
        let deadline = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator-calendar-deadline-")
        ).firstMatch
        let failedState = app.staticTexts["Campaign deadlines couldn’t load."]
        let settledState = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "label == %@ OR identifier BEGINSWITH %@ OR label == %@",
                "No campaign deadlines yet.",
                "creator-calendar-deadline-",
                "Campaign deadlines couldn’t load."
            )
        ).firstMatch
        XCTAssertTrue(settledState.waitForExistence(timeout: 20),
                      "The Campaign calendar should settle into empty, populated, or error state.")

        XCTAssertFalse(failedState.exists,
                       "The Campaign calendar should load its owner-scoped Staging state instead of an error.")
        XCTAssertTrue(emptyState.exists || deadline.exists,
                      "The calendar should show either its truthful empty state or an accepted-deal deadline.")
        XCTAssertFalse(app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator-calendar-match-post-")
        ).firstMatch.exists,
                       "Do not expose provider post-matching actions without an eligible connected account fixture.")
        attachScreenshot(of: app, named: "Read-only Creator Calendar without a provider post action")
    }

    @MainActor
    func testStagingCreatorPerformanceWaitsForTikTokSetup() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials through the guarded Staging UI-test launcher.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Performance readiness acceptance must use the synthetic Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before opening Performance.")
        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10) && office.isHittable,
                      "Creator Desk should expose its Office destination.")
        office.tap()

        let officeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(officeScrollView.waitForExistence(timeout: 10))
        let performanceEntry = app.buttons["creator-performance-office-entry"]
        XCTAssertTrue(performanceEntry.waitForExistence(timeout: 10),
                      "Creator Office should render the Performance destination.")
        for _ in 0..<10 {
            if performanceEntry.isHittable { break }
            officeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(performanceEntry.isHittable,
                      "Creator Office should scroll the Performance destination above its dock.")
        performanceEntry.tap()

        let performanceTitle = app.staticTexts["workspace-route-title"]
        XCTAssertTrue(performanceTitle.waitForExistence(timeout: 10),
                      "Office should open Performance as a workspace route.")
        XCTAssertEqual(performanceTitle.label, "Performance")
        XCTAssertTrue(app.staticTexts["TikTok performance access isn’t enabled yet."].waitForExistence(timeout: 30),
                      "An unconfigured TikTok provider should show a truthful pending state.")
        XCTAssertFalse(app.buttons["creator-performance-enable-tiktok"].exists,
                       "Do not present a connect action that cannot run before TikTok setup.")
    }

    @MainActor
    func testStagingCampaignAndSupportLinksOpenForBrandRequester() throws {
        let credentials = try XCTUnwrap(stagingQACredentials(account: "brand"))
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"))
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
        ]
        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/campaigns/d071b24a-df53-4152-b117-c1e1d75618f7?version=1")))
        XCTAssertTrue(app.staticTexts["QA: Public UGC Application Workflow 2026-11-13"].waitForExistence(timeout: 25))
        XCTAssertTrue(app.staticTexts["This brief has changed. Review the latest terms before applying."].exists)
        XCTAssertFalse(app.buttons["campaign.detail.apply"].exists)
        attachScreenshot(of: app, named: "Staging public campaign link after version change")
        app.buttons["Close campaign detail"].tap()
        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/support")))
        XCTAssertTrue(app.buttons["Sign in to view your cases"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.navigationBars["Support"].exists)
        app.buttons["workspace-link.close"].tap()

        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/app/support?mode=contact&ticket=fa43b123-4461-40ae-b70a-71bea0a0195b")))
        XCTAssertFalse(app.navigationBars["Support case"].exists)
        signInForStagingWorkspaceLink(in: app, credentials: credentials)
        XCTAssertTrue(app.navigationBars["Support case"].waitForExistence(timeout: 35))
        XCTAssertTrue(app.staticTexts["Cosign Staging QA Brand support transcript"].waitForExistence(timeout: 10))
        attachScreenshot(of: app, named: "Staging support link exact Brand case")
    }

    @MainActor
    func testStagingSupportLinkHidesAnotherRequestersCase() throws {
        let credentials = try XCTUnwrap(stagingQACredentials(account: "creator"))
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"))
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/campaigns/d071b24a-df53-4152-b117-c1e1d75618f7?version=2")))
        let signInToApply = app.buttons["Sign in to apply"]
        XCTAssertTrue(signInToApply.waitForExistence(timeout: 25))
        signInToApply.tap()
        continueWithEmailWhenNeeded(in: app)
        let emailSignInHeading = app.staticTexts.matching(identifier: "authScreenTitle")
            .matching(NSPredicate(format: "label == %@", "Sign in")).firstMatch
        XCTAssertTrue(emailSignInHeading.waitForExistence(timeout: 10),
                      "The pinned campaign should route the signed-out Creator to email sign-in.")
        XCTAssertTrue(app.textFields["authEmailField"].exists)

        // Simulate process loss after the campaign link has been saved for the
        // sign-in handoff. Keep only the QA-safe skips; in particular, do not
        // replay any initial onboarding reset on relaunch.
        app.terminate()
        app.launchArguments = [
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        app.launch()
        signInForStagingWorkspaceLink(in: app, credentials: credentials)
        let receipt = app.descendants(matching: .any)["campaign.detail.receipt"]
        XCTAssertTrue(receipt.waitForExistence(timeout: 35))
        XCTAssertTrue(app.staticTexts["QA: Public UGC Application Workflow 2026-11-13"].exists)
        XCTAssertTrue(app.staticTexts["Your application was accepted."].waitForExistence(timeout: 10),
                      "Relaunch should restore the exact pinned campaign’s accepted application receipt.")
        XCTAssertTrue(app.buttons["campaign.detail.open-deals"].exists)
        XCTAssertFalse(app.buttons["campaign.detail.apply"].exists)
        attachScreenshot(of: app, named: "Staging campaign link resumed to Creator application receipt")
        app.buttons["Close campaign detail"].tap()

        app.open(try XCTUnwrap(URL(string: "https://join-cosign.com/app/support?ticket=fa43b123-4461-40ae-b70a-71bea0a0195b")))
        XCTAssertTrue(app.staticTexts["That support case isn’t available in your account."].waitForExistence(timeout: 35))
        XCTAssertFalse(app.navigationBars["Support case"].exists)
        XCTAssertFalse(app.staticTexts["Cosign Staging QA Brand support transcript"].exists)
        attachScreenshot(of: app, named: "Staging support link denied for different requester")
    }

    @MainActor
    private func signInForStagingWorkspaceLink(
        in app: XCUIApplication,
        credentials: (email: String, password: String)
    ) {
        continueWithEmailWhenNeeded(in: app)
        let email = app.textFields["Email address"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        _ = dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 5)
    }

    @MainActor
    func testStagingCreatorCanCreateAndReadInAppSupportCase() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            XCTFail("The focused Staging support check needs the synthetic Creator credentials.")
            return
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The support acceptance check must use the synthetic Creator account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        XCTAssertTrue(passwordField.isHittable)
        passwordField.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 0.35)
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10))
        office.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        let officeScroll = app.scrollViews["creator-office-scroll-view"]
        let supportEntries = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Contact support")
        )
        for _ in 0..<10 where !supportEntries.allElementsBoundByIndex.contains(where: { $0.isHittable }) {
            officeScroll.swipeUp()
        }
        guard let supportEntry = supportEntries.allElementsBoundByIndex.first(where: \.isHittable) else {
            attachScreenshot(of: app, named: "Staging support entry is not tappable")
            XCTFail("The visible Contact support row should be tappable from Creator Office. "
                        + "Matching rows: "
                        + supportEntries.allElementsBoundByIndex.map {
                            "label=\($0.label), frame=\($0.frame), hittable=\($0.isHittable)"
                        }.joined(separator: " | "))
            return
        }
        supportEntry.tap()

        XCTAssertTrue(app.navigationBars["Support"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Contact support"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Open Mail")
        ).firstMatch.exists, "Support should remain in-app while outbound email is disabled.")

        let qaSubject = "Cosign Staging QA support acceptance"
        let qaMessage = "Cosign Staging QA only. No customer issue; verify in-app support receipt."
        let qaCase = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", qaSubject)
        ).firstMatch
        let refreshCases = app.buttons["Refresh"]
        let refreshEnabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: refreshCases
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [refreshEnabled], timeout: 20), .completed,
            "The private case list should finish loading before the QA case is created or reopened."
        )

        if !qaCase.exists {
            let subjectField = app.textFields["support.compose.subject"]
            XCTAssertTrue(subjectField.waitForExistence(timeout: 10))
            subjectField.tap()
            subjectField.typeText(qaSubject + "\n")

            let messageField = app.textViews["support.compose.message"]
            XCTAssertTrue(messageField.waitForExistence(timeout: 5))
            messageField.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.16)).tap()
            messageField.typeText(qaMessage)

            let send = app.buttons["support.compose.send"]
            guard send.waitForExistence(timeout: 10) else {
                attachScreenshot(of: app, named: "Staging support send action missing")
                let visibleButtonIDs = app.buttons.allElementsBoundByIndex
                    .map(\.identifier)
                    .filter { !$0.isEmpty }
                    .joined(separator: ", ")
                XCTFail(
                    "The focused composer should pin its send action above the keyboard. "
                        + "Keyboard visible: \(app.keyboards.firstMatch.exists). "
                        + "Visible button identifiers: \(visibleButtonIDs)"
                )
                return
            }
            XCTAssertTrue(send.isHittable)
            XCTAssertTrue(send.isEnabled)
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists {
                XCTAssertLessThanOrEqual(send.frame.maxY, keyboard.frame.minY,
                                         "The send action must be fully above the keyboard.")
            }
            send.tap()
            let receipt = app.staticTexts["Message sent"]
            if !receipt.waitForExistence(timeout: 20) {
                attachScreenshot(of: app, named: "Staging support submission response")
                let visibleState = app.descendants(matching: .any).allElementsBoundByIndex
                    .filter(\.exists)
                    .map { "\($0.elementType.rawValue): \($0.identifier) — \($0.label)" }
                    .filter { !$0.hasSuffix(" — ") }
                    .joined(separator: " | ")
                XCTFail("Support should confirm the case in-app. Visible state: \(visibleState)")
                return
            }
        }

        for _ in 0..<12 where !qaCase.isHittable { app.scrollViews.firstMatch.swipeUp() }
        XCTAssertTrue(qaCase.isHittable,
                      "The synthetic Staging support case should appear in the Creator’s private list.")
        qaCase.tap()
        XCTAssertTrue(app.navigationBars["Support case"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[qaMessage].waitForExistence(timeout: 15),
                      "The submitted message should be readable from its in-app case.")
        XCTAssertFalse(app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Open Mail")
        ).firstMatch.exists, "The support conversation must not open outbound email.")
    }

    @MainActor
    func testStagingCreatorSignInLeavesCreatorDeskReadyForOAuth() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("The focused OAuth UI route requires the synthetic Staging Creator credentials.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."))
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"))

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach the Desk before OAuth navigation.")
        XCTAssertFalse(app.staticTexts["authErrorMessage"].exists)
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }
        attachScreenshot(of: app, named: "Staging Creator Desk ready for OAuth")
    }

    @MainActor
    func testStagingCreatorDeskToSocialRootTabSwitch() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("The focused Staging tab-transition check requires the synthetic Creator credentials.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."))
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"))

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.accessibilitySizeForUITests",
            "-cosign.keepWorkspaceRootAnimationsForUITests",
            "-cosign.disableProductAnalyticsForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let deskHeading = app.staticTexts["Cosign QA Creator"]
        XCTAssertTrue(deskHeading.waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before the read-only Community switch.")
        XCTAssertFalse(app.staticTexts["authErrorMessage"].exists)
        guard dismissSystemSavePasswordPromptIfPresent(in: app) else {
            attachScreenshot(of: app, named: "Creator Desk blocked by system password prompt")
            throw XCTSkip("A system password prompt blocked the read-only tab-transition capture.")
        }

        let runTag = "Preview UI run \(Int(Date().timeIntervalSince1970))"
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Creator Desk before Social root switch · \(runTag)")

        // At accessibility sizes the dock visibly calls this destination
        // “Social,” while its stable accessibility label remains “Community.”
        // Prefer the identifier where present and use the visible label in the
        // accessibility-grid layout, which currently omits per-tab IDs.
        let identifiedCommunityTab = app.buttons["creator-destination-community"]
        let labeledCommunityTab = app.buttons.matching(
            NSPredicate(format: "label == %@", "Community")
        ).firstMatch
        let communityTab = identifiedCommunityTab.exists ? identifiedCommunityTab : labeledCommunityTab
        guard communityTab.waitForExistence(timeout: 10), communityTab.isHittable else {
            attachAccessibilityTree(of: app, named: "Creator Community dock readiness · \(runTag)")
            attachScreenshot(of: app, named: "Creator Community dock unavailable · \(runTag)")
            throw XCTSkip("The Community/Social dock tab is unavailable in this Staging Preview fixture; no route action was taken.")
        }

        communityTab.tap()
        attachScreenshot(of: app, named: "Creator Social root immediately after Desk selection · \(runTag)")
        let communityRoute = app.staticTexts.matching(identifier: "workspace-route-title")
            .matching(NSPredicate(format: "label == %@", "Community")).firstMatch
        guard communityRoute.waitForExistence(timeout: 15) else {
            attachAccessibilityTree(of: app, named: "Creator Community root did not settle · \(runTag)")
            attachScreenshot(of: app, named: "Creator Community root did not settle · \(runTag)")
            XCTFail("The Community/Social dock selection should replace Desk with the Community root.")
            return
        }
        XCTAssertTrue(app.staticTexts["Friends"].waitForExistence(timeout: 10),
                      "Community should show its Friends page heading after the dock root swap.")
        XCTAssertEqual(communityTab.value as? String, "Selected",
                       "The Social/Community destination should own the selected dock state.")
        XCTAssertFalse(app.staticTexts["Cosign QA Creator"].exists,
                       "Selecting Social should replace the Desk root instead of leaving Desk underneath it.")
        XCTAssertFalse(app.navigationBars["Community"].exists,
                       "A dock destination should not be pushed as a navigation page over Desk.")
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Social Community root after Desk switch · \(runTag)")
        attachAccessibilityTree(of: app, named: "Social Community selected root · \(runTag)")

        let communityScroll = app.scrollViews["creator-community-scroll"]
        let friendsTab = app.buttons["creator-community-section-friends"]
        let circlesTab = app.buttons["creator-community-section-circles"]
        guard circlesTab.waitForExistence(timeout: 10), circlesTab.isHittable,
              friendsTab.exists, communityScroll.exists else {
            attachAccessibilityTree(of: app, named: "Community switcher unavailable · \(runTag)")
            attachScreenshot(of: app, named: "Community switcher unavailable · \(runTag)")
            XCTFail("The Community root should expose both section buttons and its scroll view in Staging Preview.")
            return
        }
        let friendsFrame = friendsTab.frame
        let circlesFrame = circlesTab.frame
        let minimumRowWidth = communityScroll.frame.width * 0.8
        XCTAssertGreaterThan(minimumRowWidth, 0)
        XCTAssertLessThanOrEqual(friendsFrame.maxY, circlesFrame.minY,
                                 "Friends and Circles should be stacked at the largest text size.")
        XCTAssertGreaterThanOrEqual(friendsFrame.width, minimumRowWidth,
                                     "Friends should fill most of the Community width.")
        XCTAssertGreaterThanOrEqual(circlesFrame.width, minimumRowWidth,
                                     "Circles should fill most of the Community width.")
        circlesTab.tap()
        let circlesSelected = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", "Selected"), object: circlesTab
        )
        guard XCTWaiter.wait(for: [circlesSelected], timeout: 8) == .completed else {
            attachAccessibilityTree(of: app, named: "Circles tab did not select · \(runTag)")
            attachScreenshot(of: app, named: "Circles tab did not select · \(runTag)")
            XCTFail("Tapping the Circles tab should select the Circles section.")
            return
        }

        let directoryHeading = app.staticTexts["creator-circle-directory-heading"]
        if !directoryHeading.waitForExistence(timeout: 4) {
            for _ in 0..<2 where !directoryHeading.exists { communityScroll.swipeUp() }
        }
        guard directoryHeading.waitForExistence(timeout: 6), directoryHeading.label == "Your circles" else {
            attachAccessibilityTree(of: app, named: "Circles directory heading missing · \(runTag)")
            attachScreenshot(of: app, named: "Circles directory heading missing · \(runTag)")
            XCTFail("The selected Circles section should expose its Your circles directory heading.")
            return
        }
        guard app.buttons["Refresh Circles"].waitForExistence(timeout: 20) else {
            attachAccessibilityTree(of: app, named: "Circles directory did not load · \(runTag)")
            attachScreenshot(of: app, named: "Circles directory did not load · \(runTag)")
            XCTFail("The Circles directory should finish loading and expose its refresh control.")
            return
        }
        attachScreenshot(of: app, named: "Social Circles directory · \(runTag)")
    }

    @MainActor
    func testStagingCreatorDeskCardStandardSizeVisualCheck() throws {
        try captureStagingCreatorDeskCard(accessibilitySize: false)
    }

    @MainActor
    func testStagingCreatorDeskCardAccessibilitySizeVisualCheck() throws {
        try captureStagingCreatorDeskCard(accessibilitySize: true)
    }

    @MainActor
    private func captureStagingCreatorDeskCard(accessibilitySize: Bool) throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("The Creator Desk card layout check requires the synthetic Creator credentials.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."))
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"))

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
        ]
        if accessibilitySize {
            app.launchArguments.append("-cosign.accessibilitySizeForUITests")
        }
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before a layout-only capture.")
        XCTAssertFalse(app.staticTexts["authErrorMessage"].exists)
        let deskDestination = app.buttons["creator-destination-desk"]
        XCTAssertTrue(deskDestination.waitForExistence(timeout: 10),
                      "The Desk destination should remain present while reading its dashboard cards.")
        XCTAssertTrue(deskDestination.isHittable,
                      "The fixed destination dock should remain visible above the home indicator.")
        XCTAssertLessThanOrEqual(deskDestination.frame.maxY, app.frame.maxY + 1,
                                 "The selected Desk tab must fit inside the visible app bounds.")
        // The Simulator can present its password-save sheet a few seconds
        // after authentication has already reached Desk. Watch through that
        // delayed presentation before any scroll geometry is asserted.
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            attachScreenshot(of: app, named: "Creator Desk card layout blocked by system password prompt")
            throw XCTSkip("The system password prompt did not clear after its non-saving dismissal.")
        }
        Thread.sleep(forTimeInterval: 1.0)

        let nextWorkTitle = app.staticTexts["creator-desk-next-work-title"]
        let emptyWorkTitle = app.staticTexts["creator-desk-no-active-deals-title"]
        XCTAssertTrue(
            nextWorkTitle.waitForExistence(timeout: 45)
                || emptyWorkTitle.waitForExistence(timeout: 2),
            "The Desk should load its active-deal card or the no-active-deals card before capture."
        )
        if nextWorkTitle.exists {
            XCTAssertTrue(app.staticTexts["creator-desk-next-work-brand"].exists,
                          "A populated active-deal card should show its Brand name beneath the campaign title.")
        }

        let sizeLabel = accessibilitySize ? "accessibility" : "standard"
        if accessibilitySize, nextWorkTitle.exists {
            let deskScroll = app.scrollViews.firstMatch
            for _ in 0..<16 where !nextWorkTitle.isHittable {
                deskScroll.swipeUp()
            }
            let nextWorkBrand = app.staticTexts["creator-desk-next-work-brand"]
            XCTAssertTrue(nextWorkTitle.isHittable,
                          "The active-deal title should be reachable above the fixed accessibility dock.")
            XCTAssertTrue(nextWorkBrand.isHittable,
                          "The active-deal Brand name should remain visible beside the pinned dock.")
            XCTAssertTrue(deskDestination.isHittable,
                          "Scrolling to the accessibility-size card should not move the Desk dock off screen.")
            XCTAssertLessThanOrEqual(deskDestination.frame.maxY, app.frame.maxY + 1,
                                     "The Desk dock must stay inside the visible app bounds after scrolling.")
            attachScreenshot(of: app, named: "Creator Desk work card after scroll · accessibility text size")
        }
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Creator Desk work card · \(sizeLabel) text size")

        let campaignsHeading = app.staticTexts["Campaigns"]
        if campaignsHeading.waitForExistence(timeout: 10) {
            let deskScroll = app.scrollViews.firstMatch
            for _ in 0..<20 where !campaignsHeading.isHittable {
                deskScroll.swipeUp()
            }
            XCTAssertTrue(campaignsHeading.isHittable,
                          "The campaign list heading should remain reachable above the pinned destination dock.")
            let campaignCards = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "creator-desk-campaign-")
            )
            let noCampaigns = app.staticTexts["No campaigns are open"]
            let campaignSettled = campaignCards.firstMatch.waitForExistence(timeout: 20)
                || noCampaigns.waitForExistence(timeout: 2)
                || app.staticTexts["No other campaigns to explore"].waitForExistence(timeout: 2)
            XCTAssertTrue(campaignSettled,
                          "The campaign card section should settle into cards or an explicit empty state.")
            XCTAssertTrue(deskDestination.isHittable,
                          "The destination dock should stay pinned while campaign cards are inspected.")
            XCTAssertLessThanOrEqual(deskDestination.frame.maxY, app.frame.maxY + 1,
                                     "The dock must remain inside the app bounds after scrolling to campaigns.")
            Thread.sleep(forTimeInterval: 0.5)
            attachScreenshot(of: app, named: "Creator Desk campaign cards · \(sizeLabel) text size")
        }
        attachAccessibilityTree(of: app, named: "Creator Desk card accessibility · \(sizeLabel) text size")
    }

    @MainActor
    func testStagingCreatorAccountSignInOpensCreatorDesk() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only COSIGN_QA_EMAIL and COSIGN_QA_PASSWORD to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The Creator Desk sign-in check must use the Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        // A completed Creator Desk uses the Creator's own display name as its
        // page heading; “Creator Desk” is the name used by the incomplete-setup
        // route, not the completed workspace.
        let creatorDesk = app.staticTexts["Cosign QA Creator"]
        let reachedCreatorDesk = creatorDesk.waitForExistence(timeout: 45)
        XCTAssertTrue(
            reachedCreatorDesk,
            "The completed Staging Creator account should open Creator Desk after email sign-in."
        )
        XCTAssertFalse(app.staticTexts["authErrorMessage"].exists)
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }
        let campaignLoading = app.staticTexts["Loading campaigns…"]
        if campaignLoading.exists {
            let campaignsSettled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: campaignLoading
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [campaignsSettled], timeout: 30),
                .completed,
                "The Desk campaign section should settle before its route capture."
            )
        }
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Desk")

        // The Desk also has a “Browse campaigns” action, so key this check to
        // the Board's unique heading identifier instead of that shared label.
        guard captureCreatorDestination(app, name: "Board", heading: "creator-board.title") else { return }
        // The Staging campaign already has a confirmed application receipt.
        // This route check is read-only: it must show the prior receipt and
        // must never submit a second application.
        let campaignCard = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator-board.campaign-")
        ).firstMatch
        XCTAssertTrue(campaignCard.waitForExistence(timeout: 10))
        campaignCard.tap()
        XCTAssertTrue(app.staticTexts["campaign.detail.title"].waitForExistence(timeout: 15))
        let applicationReceipt = app.descendants(matching: .any)["campaign.detail.receipt"]
        XCTAssertTrue(applicationReceipt.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Existing Application Receipt")
        let closeCampaignDetail = app.buttons["Close campaign detail"]
        XCTAssertTrue(closeCampaignDetail.waitForExistence(timeout: 5))
        closeCampaignDetail.tap()
        XCTAssertTrue(
            app.descendants(matching: .any)["creator-board.title"].waitForExistence(timeout: 10),
            "Closing campaign details should return to the Creator Board before switching destinations."
        )
        guard captureCreatorDestination(app, name: "Community", heading: "Friends") else { return }

        // The Community tour is read-only: it changes list filters and opens
        // existing profiles/rooms only. It never sends a friend request,
        // accepts an invitation, joins a Circle, or sends a message.
        let incomingFriendProfile = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "View ")
        ).firstMatch
        let incomingState = waitForCreatorFriendList(
            app, emptyHeading: "No requests", profileLink: incomingFriendProfile
        )
        XCTAssertNotNil(incomingState,
                        "The incoming-request list should settle into either a loaded empty or populated state.")
        attachScreenshot(of: app, named: "CR-014 Staging Creator Community Requests")

        let friendListBucketSwitcher = app.otherElements["Friend list category"]
        XCTAssertTrue(friendListBucketSwitcher.waitForExistence(timeout: 5))
        let sentBucket = friendListBucketSwitcher.buttons["Sent"]
        XCTAssertTrue(sentBucket.waitForExistence(timeout: 5))
        sentBucket.tap()
        let sentFriendProfile = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "View ")
        ).firstMatch
        let sentState = waitForCreatorFriendList(
            app, emptyHeading: "No sent requests", profileLink: sentFriendProfile
        )
        XCTAssertNotNil(sentState,
                        "The sent-request list should settle into either a loaded empty or populated state.")
        attachScreenshot(of: app, named: "CR-014 Staging Creator Community Sent")

        let friendsBucket = friendListBucketSwitcher.buttons["Friends"]
        XCTAssertTrue(friendsBucket.waitForExistence(timeout: 5))
        friendsBucket.tap()
        let friendProfileLink = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "View ")
        ).firstMatch
        let acceptedFriendState = waitForCreatorFriendList(
            app, emptyHeading: "No friends yet", profileLink: friendProfileLink
        )
        XCTAssertNotNil(acceptedFriendState,
                        "The friend list should settle into either a loaded empty or populated state.")
        let hasAcceptedFriend = acceptedFriendState == true
        attachScreenshot(of: app, named: "CR-014 Staging Creator Community Friends")

        if hasAcceptedFriend {
            friendProfileLink.tap()
            let friendSafetyOptions = app.buttons["Friendship and safety options"]
            XCTAssertTrue(friendSafetyOptions.waitForExistence(timeout: 15),
                          "An existing friend should open their loaded, owner-scoped profile.")
            attachScreenshot(of: app, named: "CR-015 Staging Creator Friend Profile")

            let sharedAnalytics = app.buttons["View shared analytics"]
            if sharedAnalytics.waitForExistence(timeout: 2), sharedAnalytics.isHittable {
                sharedAnalytics.tap()
                XCTAssertTrue(app.navigationBars["Shared analytics"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.staticTexts["Campaigns, deals, payments, and connected accounts stay private."].waitForExistence(timeout: 10))
                attachScreenshot(of: app, named: "CR-016 Staging Creator Friend Shared Analytics")
                app.navigationBars["Shared analytics"].buttons.element(boundBy: 0).tap()
                XCTAssertTrue(friendSafetyOptions.waitForExistence(timeout: 10))
            }

            let friendMessage = app.buttons["Message"]
            if friendMessage.waitForExistence(timeout: 2), friendMessage.isHittable {
                friendMessage.tap()
                XCTAssertTrue(app.navigationBars["Messages"].waitForExistence(timeout: 10))
                XCTAssertTrue(app.textFields["Message"].waitForExistence(timeout: 15),
                              "An accepted friend conversation should load its composer without sending a message.")
                attachScreenshot(of: app, named: "CR-017 Staging Creator Friend Conversation")
                app.navigationBars["Messages"].buttons.element(boundBy: 0).tap()
                XCTAssertTrue(friendSafetyOptions.waitForExistence(timeout: 10))
            }

            app.navigationBars["Creator profile"].buttons.element(boundBy: 0).tap()
            XCTAssertTrue(app.staticTexts["Friends"].waitForExistence(timeout: 10))
        }

        let circlesBucket = app.buttons["Circles"]
        XCTAssertTrue(
            circlesBucket.waitForExistence(timeout: 10),
            "The Staging Preview configuration enables Circles, so Community must expose its route."
        )
        circlesBucket.tap()
        XCTAssertTrue(app.staticTexts["Your circles"].waitForExistence(timeout: 10))
        let circleDirectorySettled = waitForCircleDirectory(app)
        XCTAssertTrue(circleDirectorySettled,
                      "The Circle directory should finish loading or show its explicit retry state.")
        let circleRankAccess = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", "Rank access.")
        ).firstMatch
        XCTAssertTrue(circleRankAccess.waitForExistence(timeout: 10),
                      "The Circle directory should explain the Creator's rank-based access.")
        XCTAssertTrue(circleRankAccess.label.range(
            of: #"\b\d+ of \d+ milestones\b"#,
            options: .regularExpression
        ) != nil,
                      "Circle access should report the Creator’s current milestone progress.")
        XCTAssertTrue(circleRankAccess.label.localizedCaseInsensitiveContains("join at 25 percent, locked"))
        XCTAssertTrue(circleRankAccess.label.localizedCaseInsensitiveContains("create at 50 percent, locked"))
        XCTAssertFalse(app.buttons["Create"].exists,
                       "An under-threshold Creator must not see the Circle creation action.")
        XCTAssertFalse(app.buttons["Request to join"].exists,
                       "An under-threshold Creator must not see the Circle join action.")
        attachScreenshot(of: app, named: "CR-018 Staging Creator Circles Directory")

        // A blank creation form is safe to inspect when this account has
        // already earned the route. Cancel it without creating anything.
        let createCircle = app.buttons["Create"]
        if createCircle.waitForExistence(timeout: 2), createCircle.isHittable {
            createCircle.tap()
            XCTAssertTrue(app.navigationBars["Create a circle"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.textFields["Circle name"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.textViews["Circle purpose"].exists
                          || app.textFields["Circle purpose"].exists)
            attachScreenshot(of: app, named: "CR-019 Staging Creator Create Circle Form")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(app.staticTexts["Your circles"].waitForExistence(timeout: 10))
        }

        // Opening an existing membership is a read-only room visit. Do
        // not select Join, Accept invitation, or any message action.
        let openMemberCircle = app.buttons["Open Circle"]
        if openMemberCircle.waitForExistence(timeout: 2), openMemberCircle.isHittable {
            openMemberCircle.tap()
            XCTAssertTrue(app.buttons["All circles"].waitForExistence(timeout: 15))
            XCTAssertTrue(app.textFields["Circle message"].waitForExistence(timeout: 10)
                          || app.staticTexts["No messages yet"].waitForExistence(timeout: 5))
            attachScreenshot(of: app, named: "CR-020 Staging Creator Circle Room")
            app.buttons["All circles"].tap()
            XCTAssertTrue(app.staticTexts["Your circles"].waitForExistence(timeout: 10))
        }

        guard captureCreatorDestination(app, name: "Deals", heading: "Deals") else { return }
        // Exercise the populated, unsigned Staging deal without changing its
        // agreement, payment, deliverable, or conversation state.
        let openExistingDeal = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Check contract status for ")
        ).firstMatch
        XCTAssertTrue(openExistingDeal.waitForExistence(timeout: 10),
                      "The accepted Staging deal should expose its current agreement action.")
        openExistingDeal.tap()
        XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 15),
                      "The deal action should open the owner-scoped deal workspace.")
        XCTAssertTrue(app.staticTexts["Staging QA · skincare creator campaign"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Contract being prepared"].waitForExistence(timeout: 10),
                      "An unsigned draft should show the current contract step.")
        XCTAssertFalse(app.staticTexts["Agreement"].exists,
                       "An agreement panel should appear only when there is a sent or reviewable agreement.")
        XCTAssertFalse(app.staticTexts["Completion & payment"].exists,
                       "Payment controls should stay out of a deal that has not started.")
        XCTAssertTrue(app.staticTexts["Deliverables"].exists)
        XCTAssertTrue(app.staticTexts["Link submissions open after the contract is signed and the deal starts."].exists)
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "CR-006 CR-007 Staging Creator Deal Workspace Deliverables Locked")
        app.buttons["Back to my deals"].tap()
        XCTAssertTrue(app.staticTexts["Deals"].waitForExistence(timeout: 10),
                      "The deal workspace should return to the same Deals destination.")
        let trainingDestination = app.buttons["creator-destination-training"]
        XCTAssertTrue(trainingDestination.waitForExistence(timeout: 5),
                      "Training should remain visible in navigation while its video curriculum is being created.")
        XCTAssertTrue(trainingDestination.isEnabled,
                      "Training opens its locked information page, not lesson content.")
        XCTAssertEqual(trainingDestination.value as? String, "Locked")
        trainingDestination.tap()
        let trainingAvailability = app.descendants(matching: .any)["creator-training-availability"]
        XCTAssertTrue(trainingAvailability.waitForExistence(timeout: 5),
                      "Training should open its locked status page without presenting demo lessons.")
        XCTAssertEqual(
            trainingAvailability.label,
            "Training is locked. The Creator video curriculum is still being created. Lessons and quizzes will open when it’s ready.",
            "The status should explain why all Creator Training content is unavailable."
        )
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "CR-010 Staging Creator Training Locked")
        guard captureCreatorDestination(app, name: "Office", heading: "Office") else { return }

        // Read the analytics and daily-feature routes without connecting a
        // provider or changing the Creator's opt-in preference.
        let featureRouteOfficeScrollView = app.scrollViews.firstMatch
        let performanceEntry = app.buttons["creator-performance-office-entry"]
        for _ in 0..<12 where !performanceEntry.isHittable {
            featureRouteOfficeScrollView.swipeUp()
        }
        XCTAssertTrue(performanceEntry.isHittable,
                      "Creator Office should expose the Performance route.")
        performanceEntry.tap()
        let performanceTitle = app.staticTexts["workspace-route-title"]
        XCTAssertTrue(performanceTitle.waitForExistence(timeout: 10),
                      "The Performance route should open in the Creator workspace.")
        XCTAssertEqual(performanceTitle.label, "Performance")
        let reportingExplanation = app.staticTexts.matching(
            NSPredicate(format: "label == %@", "TikTok shows lifetime counts for recent videos, YouTube shows a 28-day report, and Instagram shows the latest verified follower and post counts. Each platform’s reporting window is different.")
        ).firstMatch
        XCTAssertTrue(reportingExplanation.waitForExistence(timeout: 10),
                      "Performance should explain each provider's reporting window.")
        let performanceEmpty = app.staticTexts["Connect TikTok to see performance."]
        let performancePending = app.staticTexts["TikTok performance access isn’t enabled yet."]
        let performanceUnavailable = app.staticTexts["Performance data couldn’t load."]
        let performanceRefresh = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "creator-performance-refresh-")
        ).firstMatch
        let performancePermission = app.buttons["creator-performance-enable-tiktok"]
        let performanceStateDeadline = Date().addingTimeInterval(20)
        while Date() < performanceStateDeadline
            && !performanceEmpty.exists
            && !performancePending.exists
            && !performanceUnavailable.exists
            && !performanceRefresh.exists
            && !performancePermission.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(performanceEmpty.exists || performancePending.exists
                      || performanceUnavailable.exists
                      || performanceRefresh.exists || performancePermission.exists,
                      "Performance should settle into an empty, unavailable, or connected-account state.")

        app.buttons["creator-destination-office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        let dailyFeaturedEntry = app.buttons["creator-daily-featured-settings-entry"]
        for _ in 0..<12 where !dailyFeaturedEntry.isHittable {
            featureRouteOfficeScrollView.swipeUp()
        }
        XCTAssertTrue(dailyFeaturedEntry.isHittable,
                      "Creator Office should expose the Daily creator feature setting.")
        dailyFeaturedEntry.tap()
        let dailyFeaturedTitle = app.staticTexts["workspace-route-title"]
        XCTAssertTrue(dailyFeaturedTitle.waitForExistence(timeout: 10),
                      "The Daily feature setting should open in the Creator workspace.")
        XCTAssertEqual(dailyFeaturedTitle.label, "Daily feature")
        XCTAssertTrue(app.staticTexts["Featured today"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["How selection works"].exists)

        let preferenceControl = app.descendants(matching: .any)["creator-daily-featured-opt-in"]
        let preferenceUnavailable = app.buttons["creator-daily-featured-retry"]
        let preferenceDeadline = Date().addingTimeInterval(20)
        while Date() < preferenceDeadline
            && !preferenceControl.exists
            && !preferenceUnavailable.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(preferenceControl.exists || preferenceUnavailable.exists,
                      "The daily-feature setting should resolve without changing its value.")

        let featuredProfilesStateIDs = [
            "creator-daily-featured-profiles-error",
            "creator-daily-featured-profiles-empty",
            "creator-daily-featured-profiles-list"
        ]
        let featuredProfilesDeadline = Date().addingTimeInterval(20)
        let featuredProfilesStateExists = {
            featuredProfilesStateIDs.contains { app.descendants(matching: .any)[$0].exists }
        }
        while Date() < featuredProfilesDeadline && !featuredProfilesStateExists() {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(featuredProfilesStateExists(),
                      "Featured profiles should finish loading without exposing a fake result.")

        app.buttons["creator-destination-office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))

        // The referral program stays pending until launch gates are configured.
        // Accept the honest pending page without creating a link, tracking a
        // signup, or changing any account state.
        let referralEntry = app.buttons["creator-referral-program-entry"]
        let referralOfficeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(referralOfficeScrollView.waitForExistence(timeout: 5),
                      "The Creator Office scroll area should be available before opening referrals.")
        XCTAssertTrue(referralEntry.waitForExistence(timeout: 10),
                      "Creator Office should render its referral entry before the scroll begins.")
        for _ in 0..<10 {
            if referralEntry.isHittable { break }
            referralOfficeScrollView.swipeUp()
            Thread.sleep(forTimeInterval: 0.25)
        }
        let referralEntryIsHittable = referralEntry.isHittable
        if !referralEntryIsHittable {
            attachScreenshot(of: app, named: "Creator Office referral entry after scrolling")
        }
        XCTAssertTrue(referralEntryIsHittable,
                      "Creator Office should scroll the referral entry into a tappable position.")
        referralEntry.tap()
        let referralRoute = app.descendants(matching: .any)["creator-referral-program"]
        XCTAssertTrue(referralRoute.waitForExistence(timeout: 10),
                      "The Creator referral destination should open after tapping its Office entry.")
        // Query the rendered accessibility copy; SwiftUI's current snapshot
        // doesn't surface the Text identifier as a queryable XCTest element.
        let referralStatus = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Pending launch. Referral links and rewards are not active yet.")
        ).firstMatch
        XCTAssertTrue(referralStatus.waitForExistence(timeout: 10),
                      "The referral route should explain that launch is still pending. Visible referral labels: "
                        + app.staticTexts.allElementsBoundByIndex.map(\.label)
                            .filter { $0.localizedCaseInsensitiveContains("referral")
                                || $0.localizedCaseInsensitiveContains("pending launch")
                                || $0.localizedCaseInsensitiveContains("sign in") }
                            .joined(separator: " | "))
        XCTAssertTrue(referralStatus.label.localizedCaseInsensitiveContains("pending launch"))
        XCTAssertTrue(referralStatus.label.localizedCaseInsensitiveContains("referral links and rewards are not active yet"))
        let referralAvailability = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Review the planned rules below.")
        ).firstMatch
        XCTAssertTrue(referralAvailability.waitForExistence(timeout: 5))
        XCTAssertTrue(referralAvailability.label.localizedCaseInsensitiveContains(
            "you can’t share a link, earn, or claim referral rewards until the program opens"
        ))
        XCTAssertEqual(
            app.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", "referral link")).count,
            0,
            "A pending referral program must not expose a usable referral-link action."
        )
        app.buttons["creator-destination-office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))

        let officeScrollView = app.scrollViews.firstMatch
        XCTAssertTrue(officeScrollView.exists)
        let contactSupport = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Contact support")
        ).firstMatch
        for _ in 0..<10 where !contactSupport.isHittable {
            officeScrollView.swipeUp()
        }
        XCTAssertTrue(contactSupport.isHittable,
                      "Creator Office should expose the current Contact support route.")
        contactSupport.tap()
        let supportNavigationBar = app.navigationBars["Support"]
        XCTAssertTrue(supportNavigationBar.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Contact support"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "CR-025 Staging Creator Contact Support")
        let supportBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(supportBack.exists)
        supportBack.tap()
        let supportDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: supportNavigationBar
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [supportDismissed], timeout: 10),
            .completed,
            "The Support route should be dismissed before another Office destination is opened."
        )
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        // Restore the Office resting position before checking its other routes.
        let restoredOfficeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(restoredOfficeScrollView.waitForExistence(timeout: 5),
                      "Returning from Support should provide a fresh Office scroll view.")
        let questsAction = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Quests")
        ).firstMatch
        for _ in 0..<10 where !questsAction.isHittable {
            restoredOfficeScrollView.swipeDown()
        }
        XCTAssertTrue(questsAction.isHittable,
                      "Office should return to its resting position after inspecting the support route.")

        let walletAction = app.buttons["creator-wallet-office-entry"]
        XCTAssertTrue(walletAction.waitForExistence(timeout: 10))
        let walletOfficeScrollView = app.scrollViews["creator-office-scroll-view"]
        XCTAssertTrue(walletOfficeScrollView.waitForExistence(timeout: 5),
                      "Wallet should be scrolled using the currently visible Office route.")
        let officeDock = app.buttons["creator-destination-office"]
        let officeHeaderTitle = app.staticTexts["workspace-route-title"]
        let walletTapTargetIsClear = {
            walletAction.isHittable
                && walletAction.frame.minY > officeHeaderTitle.frame.maxY + 52
                && walletAction.frame.midY < officeDock.frame.minY - 26
        }
        for _ in 0..<12 where !walletTapTargetIsClear() {
            // A full XCTest swipe traverses nearly the entire Office page and
            // alternates Wallet between the pinned header and floating dock.
            // Use a short drag so the route can settle in the clear center lane.
            let movesContentDown = walletAction.frame.minY <= officeHeaderTitle.frame.maxY + 52
            let startY: CGFloat = movesContentDown ? 0.58 : 0.70
            let endY: CGFloat = movesContentDown ? 0.70 : 0.58
            let start = walletOfficeScrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: startY)
            )
            let end = walletOfficeScrollView.coordinate(
                withNormalizedOffset: CGVector(dx: 0.5, dy: endY)
            )
            start.press(forDuration: 0.05, thenDragTo: end)
            Thread.sleep(forTimeInterval: 0.15)
        }
        guard walletTapTargetIsClear() else {
            attachScreenshot(of: app, named: "CR-026 Wallet entry not hittable in expanded route tour")
            XCTFail(
                "Office should expose Wallet with its tap target clear of the route header and floating dock. "
                    + "Wallet frame: \(walletAction.frame); header frame: \(officeHeaderTitle.frame); "
                    + "dock frame: \(officeDock.frame)."
            )
            return
        }
        Thread.sleep(forTimeInterval: 0.35)
        attachScreenshot(of: app, named: "CR-026 Wallet action clear of persistent dock")
        walletAction.tap()
        let walletRouteOpened = waitForWorkspaceRoute("Wallet", in: app, timeout: 10)
        if !walletRouteOpened {
            attachScreenshot(of: app, named: "CR-026 Wallet route did not open from Office")
        }
        XCTAssertTrue(walletRouteOpened,
                      "Office Wallet action should replace the Office heading with its own workspace route. "
                        + "Current workspace titles: "
                        + app.staticTexts.matching(identifier: "workspace-route-title")
                            .allElementsBoundByIndex.map(\.label).joined(separator: " | "))
        XCTAssertTrue(
            app.staticTexts["Balance and contract payment records"].waitForExistence(timeout: 10),
            "Wallet should show the honest balance and contract-payment scope in its route summary."
        )
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Wallet")
        let backToOffice = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Back to Office")
        ).firstMatch
        XCTAssertTrue(backToOffice.waitForExistence(timeout: 10),
                      "Wallet should provide a visible return to Creator Office.")
        backToOffice.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)

        let rankAction = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "View rank path")
        ).firstMatch
        XCTAssertTrue(rankAction.waitForExistence(timeout: 5))
        rankAction.tap()
        XCTAssertTrue(app.staticTexts["Rank path"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Rank Path")
        app.buttons["Back to Office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)

        questsAction.tap()
        XCTAssertTrue(app.staticTexts["Progress"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Progress and Quests")
        app.buttons["Back to Office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)
        app.buttons["Desk"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 0.8)

        let notifications = app.buttons["creator-notifications-link"]
        XCTAssertTrue(notifications.waitForExistence(timeout: 5))
        notifications.tap()
        XCTAssertTrue(app.staticTexts["No notifications yet"].waitForExistence(timeout: 10)
                      || app.navigationBars["Notifications"].waitForExistence(timeout: 2))
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Notifications")

        // Settings routes below are inspected read-only. In particular, don’t
        // change notification consent, appearance, analytics consent, or any
        // account lifecycle state during an acceptance tour.
        let notificationPreferences = app.buttons["Notification preferences"]
        XCTAssertTrue(notificationPreferences.waitForExistence(timeout: 5),
                      "The notification feed should expose its saved delivery preferences.")
        notificationPreferences.tap()
        XCTAssertTrue(app.staticTexts["Delivery status"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Alert categories"].waitForExistence(timeout: 15),
                      "The preferences capture should wait until saved categories have loaded.")
        XCTAssertTrue(app.switches["Email updates"].waitForExistence(timeout: 5))
        let notificationPreferencesScroll = app.scrollViews.firstMatch
        let saveNotificationPreferences = app.buttons["notification-preferences-save"]
        for _ in 0..<6 where !saveNotificationPreferences.isHittable {
            notificationPreferencesScroll.swipeUp()
        }
        XCTAssertTrue(saveNotificationPreferences.waitForExistence(timeout: 15),
                      "Saved notification preferences should expose the save control after loading.")
        attachScreenshot(of: app, named: "Staging Creator Notification Preferences")
        let notificationPreferencesBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(notificationPreferencesBack.exists)
        notificationPreferencesBack.tap()
        let deliveryStatusHeading = app.staticTexts["Delivery status"]
        let preferencesDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: deliveryStatusHeading
        )
        XCTAssertEqual(XCTWaiter.wait(for: [preferencesDismissed], timeout: 10), .completed,
                       "Notification preferences should close before returning to the feed.")

        // Notifications is a pushed screen without the persistent destination
        // dock. Return to Desk before opening Office settings.
        let notificationsBack = app.navigationBars["Notifications"].buttons.element(boundBy: 0)
        XCTAssertTrue(notificationsBack.exists)
        notificationsBack.tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 5))
        office.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        let settingsOfficeScrollView = app.scrollViews.firstMatch

        let accountSettingsRow = app.buttons["creator-office.account-data"]
        for _ in 0..<8 where !accountSettingsRow.isHittable {
            settingsOfficeScrollView.swipeUp()
        }
        XCTAssertTrue(accountSettingsRow.isHittable,
                      "Account and data settings should be reachable above the persistent dock.")
        accountSettingsRow.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Signed in as"].waitForExistence(timeout: 10))
        let accountDataScrollView = app.scrollViews.firstMatch
        let dataPrivacyHeading = app.staticTexts["Data and privacy"]
        for _ in 0..<6 where !dataPrivacyHeading.isHittable {
            accountDataScrollView.swipeUp()
        }
        XCTAssertTrue(dataPrivacyHeading.exists)
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Account and Data Settings")
        XCTAssertTrue(app.buttons["settings-deletion-request"].waitForExistence(timeout: 15),
                      "The acceptance tour must show the request action without submitting it.")
        XCTAssertTrue(app.buttons["settings-export-request"].waitForExistence(timeout: 15),
                      "The acceptance tour must show data export without requesting a file.")
        let accountSettingsBack = app.navigationBars.buttons.element(boundBy: 0)
        XCTAssertTrue(accountSettingsBack.exists)
        accountSettingsBack.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))

        // Return to the Office destination through the dock before checking
        // the next settings row. This waits out the pushed-route transition,
        // gives the scroll view a fresh accessibility query, and prevents a
        // stale element coordinate from landing on a dock button underneath.
        app.buttons["creator-destination-desk"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))
        app.buttons["creator-destination-office"].tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))

        let analyticsSettingsRow = app.buttons["creator-usage-analytics-entry"]
        let analyticsOfficeScrollView = app.scrollViews.firstMatch
        let dockDealsButton = app.buttons["creator-destination-deals"]
        for _ in 0..<8 where !analyticsSettingsRow.isHittable {
            analyticsOfficeScrollView.swipeUp()
        }
        XCTAssertTrue(analyticsSettingsRow.isHittable)
        for _ in 0..<4 where analyticsSettingsRow.frame.maxY >= dockDealsButton.frame.minY {
            analyticsOfficeScrollView.swipeUp()
        }
        XCTAssertLessThan(analyticsSettingsRow.frame.maxY, dockDealsButton.frame.minY,
                          "The analytics row must sit fully above the floating navigation dock before tapping.")
        Thread.sleep(forTimeInterval: 0.3)
        analyticsSettingsRow.tap()
        let analyticsNavigationTitle = app.navigationBars["Usage analytics"]
        XCTAssertTrue(analyticsNavigationTitle.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["workspace-route-title"].isHittable,
                       "Usage analytics should show one route title, not a duplicate workspace header.")
        let availablePreference = app.staticTexts["Limited workspace activity"]
        let unavailablePreference = app.staticTexts["Usage analytics is unavailable."]
        XCTAssertTrue(availablePreference.waitForExistence(timeout: 10)
                      || unavailablePreference.waitForExistence(timeout: 10),
                      "The Usage analytics route should show either the saved preference or its fail-closed retry state.")
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Usage Analytics Settings")
        if unavailablePreference.exists {
            XCTAssertTrue(app.buttons["Reload preference"].exists,
                          "An unavailable analytics preference must expose a retry without changing consent.")
        } else {
            XCTAssertTrue(app.descendants(matching: .any)["product-analytics-consent"].exists,
                            "The saved analytics preference should be accessible by its stable identifier.")
        }
        let officeDestination = app.buttons["creator-destination-office"]
        XCTAssertTrue(officeDestination.exists)
        officeDestination.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 5))

        let appearanceRow = app.buttons["creator-appearance-office-entry"]
        // This is a new Office route instance after leaving for Usage
        // analytics. Reacquire its scroll view instead of reusing the stale
        // element captured before the route change.
        let appearanceOfficeScrollView = app.scrollViews.firstMatch
        let appearanceDockDealsButton = app.buttons["creator-destination-deals"]
        for _ in 0..<8 where !appearanceRow.isHittable {
            appearanceOfficeScrollView.swipeUp()
        }
        XCTAssertTrue(appearanceRow.isHittable)
        for _ in 0..<6 where appearanceRow.frame.maxY >= appearanceDockDealsButton.frame.minY {
            appearanceOfficeScrollView.swipeUp()
        }
        XCTAssertLessThan(
            appearanceRow.frame.maxY,
            appearanceDockDealsButton.frame.minY,
            "The Appearance row must clear the floating navigation dock before tapping."
        )
        appearanceRow.tap()
        let appearanceRouteTitle = app.staticTexts["workspace-route-title"]
        let appearanceRouteOpened = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Appearance"),
            object: appearanceRouteTitle
        )
        XCTAssertEqual(
            XCTWaiter.wait(for: [appearanceRouteOpened], timeout: 10),
            .completed,
            "The route check should wait for Appearance rather than matching the prior Office title."
        )
        let appearancePicker = app.descendants(matching: .any)["appearance-picker"]
        // SwiftUI exposes these custom accessibility elements as contained
        // descendants, not consistently in the top-level Buttons query.
        let lightAppearance = app.descendants(matching: .any)["appearance-option-light"]
        let darkAppearance = app.descendants(matching: .any)["appearance-option-dark"]
        let systemAppearance = app.descendants(matching: .any)["appearance-option-system"]
        let appearanceRetry = app.buttons["Try again"]
        let appearanceStateDeadline = Date().addingTimeInterval(15)
        while Date() < appearanceStateDeadline
            && !appearancePicker.exists
            && !appearanceRetry.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(
            (appearancePicker.exists
                && lightAppearance.exists
                && darkAppearance.exists
                && systemAppearance.exists)
                || appearanceRetry.exists,
            "Appearance should expose all three modes or its explicit retry state."
        )
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Appearance Settings")

        // Finish this read-only route tour with the Creator profile routes.
        // These registered screens were missing from the prior evidence pack.
        let appearanceOfficeDestination = app.buttons["creator-destination-office"]
        XCTAssertTrue(appearanceOfficeDestination.waitForExistence(timeout: 5))
        appearanceOfficeDestination.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))

        let deskDestination = app.buttons["creator-destination-desk"]
        XCTAssertTrue(deskDestination.waitForExistence(timeout: 5))
        deskDestination.tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))

        let editProfile = app.buttons["Edit Creator profile"]
        XCTAssertTrue(editProfile.waitForExistence(timeout: 5))
        editProfile.tap()
        let publicAccounts = app.buttons["creator-profile.public-accounts"]
        let profileRetry = app.buttons["creator-profile.load-retry"]
        let profileUnavailable = app.staticTexts["Creator profile unavailable"]
        let profileLoadDeadline = Date().addingTimeInterval(30)
        while Date() < profileLoadDeadline
            && !publicAccounts.exists
            && !profileRetry.exists
            && !profileUnavailable.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard publicAccounts.exists else {
            attachScreenshot(of: app, named: "Creator profile did not reach an editable state in expanded tour")
            let state = profileRetry.exists
                ? "The profile editor showed its retry state."
                : profileUnavailable.exists
                    ? "The account has no editable Creator profile."
                    : "The profile editor remained in its loading state."
            XCTFail("Creator profile settings should load before the read-only capture. " + state)
            return
        }
        let profileScroll = app.scrollViews.firstMatch
        for _ in 0..<10 where !publicAccounts.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(publicAccounts.isHittable,
                      "The public-account settings link should be reachable in the profile editor.")
        XCTAssertTrue(app.staticTexts["Creative signature"].exists,
                      "The complete Creator profile editor should include its creative-signature controls.")
        attachScreenshot(of: app, named: "Staging Creator Profile Settings")

        let signatureTitle = app.staticTexts["Creative signature"]
        for _ in 0..<8 where !signatureTitle.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(signatureTitle.isHittable,
                      "Creative signature settings should be reachable by scrolling the profile editor.")

        // Save is intentionally absent while the server profile is unchanged.
        // Make a local-only trait edit (never tap Save) so the footer control
        // appears and can be checked against the floating dock.
        let signatureTraits = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Creative signature:")
        )
        let unselectedSignatureTraits = signatureTraits.matching(
            NSPredicate(format: "value == %@", "Not selected")
        )
        for _ in 0..<12 where unselectedSignatureTraits.count == 0 {
            // The profile editor uses a LazyVGrid. Its offscreen choices do
            // not enter the accessibility tree until their rows are rendered.
            profileScroll.swipeUp()
        }
        XCTAssertGreaterThan(unselectedSignatureTraits.count, 0,
                             "The profile editor should expose creative-signature choices.")
        let firstSignatureTrait = unselectedSignatureTraits.element(boundBy: 0)
        for _ in 0..<8 where !firstSignatureTrait.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(firstSignatureTrait.isHittable,
                      "An unselected creative-signature option should be reachable above the dock.")
        attachScreenshot(of: app, named: "Staging Creator Creative Signature")
        let editableTrait = unselectedSignatureTraits.element(boundBy: 0)
        for _ in 0..<8 where !editableTrait.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(editableTrait.isHittable,
                      "Creative-signature choices should remain reachable while scrolling above the dock.")
        editableTrait.tap()
        let saveProfile = app.buttons["creator-profile.save"]
        XCTAssertTrue(saveProfile.waitForExistence(timeout: 5),
                      "A local unsaved profile edit should expose its save action.")
        for _ in 0..<10 where !saveProfile.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(saveProfile.isHittable,
                      "The final profile action must remain reachable above the floating dock.")

        for _ in 0..<8 where !publicAccounts.isHittable {
            profileScroll.swipeDown()
        }
        XCTAssertTrue(publicAccounts.isHittable,
                      "The public-account settings link should remain reachable above the dock.")
        publicAccounts.tap()
        XCTAssertTrue(app.staticTexts["Social accounts"].waitForExistence(timeout: 15))
        let accountSettingsLoaded = app.staticTexts["No connected accounts"].waitForExistence(timeout: 15)
            || app.buttons["Save changes"].waitForExistence(timeout: 3)
            || app.otherElements["creator-profile-accounts.load-error"].waitForExistence(timeout: 3)
            || app.buttons["Try again"].waitForExistence(timeout: 3)
        XCTAssertTrue(accountSettingsLoaded,
                      "Connected-account settings should show a loaded empty or populated state.")
        attachScreenshot(of: app, named: "Staging Creator Connected Accounts")
    }

    @MainActor
    func testStagingCreatorNotificationFeedLoadsWithoutMarkingRead() throws {
        try runStagingCreatorNotificationFeed(requireBrandDealDeepLink: false)
    }

    @MainActor
    func testStagingCreatorReadPrivateMessageNoticeOpensConversationWithoutChangingUnreadCount() throws {
        try runStagingCreatorNotificationFeed(
            requireBrandDealDeepLink: false,
            opensExistingReadDetail: true
        )
    }

    @MainActor
    func testStagingCreatorNotificationOpensExactBrandDealMessage() throws {
        try runStagingCreatorNotificationFeed(requireBrandDealDeepLink: true)
    }

    @MainActor
    private func runStagingCreatorNotificationFeed(
        requireBrandDealDeepLink: Bool,
        opensExistingReadDetail: Bool = false
    ) throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The notification route check must use the Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.accessibilitySizeForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let creatorDesk = app.staticTexts["Cosign QA Creator"]
        XCTAssertTrue(creatorDesk.waitForExistence(timeout: 45),
                      "The Creator QA account should open its authenticated Desk.")
        // The Simulator password-save sheet may arrive after Desk is visible
        // and can be exposed through either app or SpringBoard accessibility.
        let appPasswordPrompt = app.buttons["Not Now"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let springboardPasswordPrompt = springboard.buttons["Not Now"]
        let appPasswordPromptTitle = app.staticTexts["Save Password?"]
        let springboardPasswordPromptTitle = springboard.staticTexts["Save Password?"]
        let passwordPromptDeadline = Date().addingTimeInterval(60)
        var passwordPromptFound = false
        while Date() < passwordPromptDeadline {
            if appPasswordPrompt.exists && appPasswordPrompt.isHittable {
                appPasswordPrompt.tap()
                passwordPromptFound = true
                break
            }
            if springboardPasswordPrompt.exists && springboardPasswordPrompt.isHittable {
                springboardPasswordPrompt.tap()
                passwordPromptFound = true
                break
            }
            if appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists {
                // On some Simulator builds the system sheet is visible but
                // its “Not Now” element is omitted from both accessibility trees.
                // The Staging runner fixes system text at Large and uses the
                // same iPhone layout, so tap the left dismissal button directly.
                let promptSurface = springboardPasswordPromptTitle.exists ? springboard : app
                promptSurface.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.32, dy: 0.63)
                ).tap()
                passwordPromptFound = true
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        if passwordPromptFound {
            let dismissalDeadline = Date().addingTimeInterval(10)
            while Date() < dismissalDeadline &&
                (appPasswordPrompt.exists || springboardPasswordPrompt.exists ||
                 appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists) {
                if springboardPasswordPrompt.exists && springboardPasswordPrompt.isHittable {
                    springboardPasswordPrompt.tap()
                } else if appPasswordPrompt.exists && appPasswordPrompt.isHittable {
                    appPasswordPrompt.tap()
                } else if springboardPasswordPromptTitle.exists || appPasswordPromptTitle.exists {
                    let promptSurface = springboardPasswordPromptTitle.exists ? springboard : app
                    promptSurface.coordinate(
                        withNormalizedOffset: CGVector(dx: 0.32, dy: 0.63)
                    ).tap()
                }
                Thread.sleep(forTimeInterval: 0.5)
            }
            let promptStillVisible = appPasswordPrompt.exists || springboardPasswordPrompt.exists ||
                appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists
            if promptStillVisible {
                attachScreenshot(of: app, named: "Creator password-save prompt remained after dismissal")
            }
            XCTAssertFalse(promptStillVisible,
                           "Dismiss the system password sheet before opening the notification feed.")
            guard !promptStillVisible else { return }
        }
        // SwiftUI can expose the header action before the Desk transition has
        // finished. Match the visible, hittable instance and wait for it rather
        // than failing on the first accessibility snapshot or tapping twice.
        let notificationLinks = app.buttons.matching(identifier: "creator-notifications-link")
        var notificationLink: XCUIElement?
        let notificationLinkDeadline = Date().addingTimeInterval(30)
        while Date() < notificationLinkDeadline {
            notificationLink = notificationLinks.allElementsBoundByIndex.first(where: \.isHittable)
            if notificationLink != nil { break }
            Thread.sleep(forTimeInterval: 0.25)
        }
        guard let notificationLink else {
            attachScreenshot(of: app, named: "Creator notification bell did not become hittable")
            XCTFail("Creator Desk should expose a hittable in-app notification feed link.")
            return
        }
        notificationLink.tap()
        guard waitForWorkspaceRoute("Notifications", in: app, timeout: 25) else {
            attachScreenshot(of: app, named: "Creator notification bell did not open the feed")
            XCTFail("The shared workspace header should identify the notification route after one tap.")
            return
        }

        let emptyState = app.descendants(matching: .any)["notification-feed.empty"]
        let populatedState = app.descendants(matching: .any)["notification-feed.items"]
        let loadFailure = app.descendants(matching: .any)["notification-feed.failure"]
        let unreadNotificationRow = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@ AND label CONTAINS[c] %@", "unread", "Open")
        ).firstMatch
        let stateDeadline = Date().addingTimeInterval(30)
        while Date() < stateDeadline && !emptyState.exists && !populatedState.exists
            && !unreadNotificationRow.exists && !loadFailure.exists {
            Thread.sleep(forTimeInterval: 0.25)
        }
        XCTAssertTrue(emptyState.exists || populatedState.exists || unreadNotificationRow.exists,
                      "The notification feed should load an empty or populated owner-scoped state.")
        XCTAssertFalse(loadFailure.exists,
                       "The read-only notification route should not remain in an initial-load failure state.")
        attachScreenshot(of: app, named: "CR-021 Staging Creator Notifications")

        let notificationUnreadCount = app.descendants(matching: .any)["notification-feed.unread-count"]
        let unreadCountBeforeScroll = notificationUnreadCount.exists
            ? notificationUnreadCount.label
            : nil
        let rowMarkReadButtons = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "notification-feed.mark-read.")
        )
        let firstRowMarkReadButton = rowMarkReadButtons.firstMatch
        if firstRowMarkReadButton.waitForExistence(timeout: 5) {
            let notificationScroll = app.scrollViews.firstMatch
            for _ in 0..<6 where !firstRowMarkReadButton.isHittable {
                notificationScroll.swipeUp()
            }
            XCTAssertTrue(firstRowMarkReadButton.isHittable,
                          "The first unread row's separate mark-read control should be reachable by scrolling.")
            attachScreenshot(of: app, named: "CR-021 Staging Creator Notification Row")
            if let unreadCountBeforeScroll {
                XCTAssertEqual(notificationUnreadCount.label, unreadCountBeforeScroll,
                               "Scrolling to a notice's check control must not change unread state.")
            }
        }

        let workspaceRouteTitle = app.staticTexts["workspace-route-title"]
        let deskDockButton = app.buttons["creator-destination-desk"]
        let scrollNotificationRowIntoClearLane: (XCUIElement) -> Bool = { element in
            let scrollView = app.scrollViews.firstMatch
            guard workspaceRouteTitle.exists, deskDockButton.exists else { return false }
            let clearTop = workspaceRouteTitle.frame.maxY + 24
            let clearBottom = deskDockButton.frame.minY - 24
            guard clearBottom > clearTop else { return false }
            let clearCenter = (clearTop + clearBottom) / 2
            let isReachable = {
                element.isHittable
                    && element.frame.midY > clearTop
                    && element.frame.midY < clearBottom
            }
            for _ in 0..<20 where !isReachable() {
                // Small drags prevent large accessibility-size cards from
                // jumping past the tappable area in one full swipe.
                let elementMidY = element.exists ? element.frame.midY : clearBottom + 1
                let movesContentDown = elementMidY < clearCenter
                let startY: CGFloat = movesContentDown ? 0.56 : 0.68
                let endY: CGFloat = movesContentDown ? 0.68 : 0.56
                let start = scrollView.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: startY)
                )
                let end = scrollView.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: endY)
                )
                start.press(forDuration: 0.05, thenDragTo: end)
                Thread.sleep(forTimeInterval: 0.15)
            }
            return isReachable()
        }

        if requireBrandDealDeepLink {
            let brandMessageNotices = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "notification-feed.open.private_message.")
            )
            // This accepted QA campaign's Brand message was created on Nov
            // 12. Other Brand-message rows can point to different deals, so
            // select the fixture row by its date before opening anything.
            let brandMessageNotice = brandMessageNotices.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Nov 12, 2026")
            ).firstMatch
            XCTAssertTrue(brandMessageNotice.waitForExistence(timeout: 20),
                          "The Brand message notice should be visible for the accepted QA deal.")
            let readStateComponents = brandMessageNotice.label
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            XCTAssertTrue(readStateComponents.contains("unread") || readStateComponents.contains("read"),
                          "The private-message notice should expose whether it is read or unread.")
            guard scrollNotificationRowIntoClearLane(brandMessageNotice) else {
                attachScreenshot(of: app, named: "Exact QA Brand notice did not reach the clear lane")
                XCTFail("The exact QA Brand-message row should be available to open.")
                return
            }
            brandMessageNotice.tap()
            guard app.staticTexts["Conversation"].waitForExistence(timeout: 20) else {
                attachScreenshot(of: app, named: "Exact QA Brand notice did not open Conversation")
                XCTFail("Opening the in-app notice should route to its private deal conversation.")
                return
            }
            let exactQACampaign = app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@",
                    "QA: Public UGC Application Workflow 2026-11-12"
                )
            ).firstMatch
            guard exactQACampaign.waitForExistence(timeout: 15) else {
                attachScreenshot(of: app, named: "Exact QA Brand notice opened the wrong conversation")
                XCTFail("The notice deep link must open the exact accepted QA campaign deal.")
                return
            }
            attachScreenshot(of: app, named: "Creator opened exact Brand message notice to QA deal")
            return
        }

        if opensExistingReadDetail {
            let unreadCount = app.descendants(matching: .any)["notification-feed.unread-count"]
            guard unreadCount.waitForExistence(timeout: 10) else {
                throw XCTSkip("The notification list has no unread-count label to verify unchanged state.")
            }
            let unreadCountBefore = unreadCount.label
            let noticeIdentifier = "notification-feed.open.private_message.d1875c1a-1b49-44d7-8bfb-767662124780"
            let feedScroll = app.scrollViews.firstMatch
            func bringPinnedNoticeIntoTree(_ notice: XCUIElement) -> Bool {
                // The feed mounts rows lazily. Paging the viewport does not mark anything read.
                for _ in 0..<16 where !notice.exists {
                    feedScroll.swipeUp(velocity: .slow)
                }
                for _ in 0..<16 where !notice.exists {
                    feedScroll.swipeDown(velocity: .slow)
                }
                return notice.exists
            }
            let readPrivateMessageNotice = app.descendants(matching: .any)[noticeIdentifier]
            guard bringPinnedNoticeIntoTree(readPrivateMessageNotice) else {
                throw XCTSkip("The pinned already-read QA Brand-message notice is unavailable; no notification was opened.")
            }
            guard readPrivateMessageNotice.label.contains(", read,") else {
                throw XCTSkip("The pinned QA Brand-message notice is unread; leaving it unchanged.")
            }
            guard scrollNotificationRowIntoClearLane(readPrivateMessageNotice) else {
                attachScreenshot(of: app, named: "Read QA Brand notice did not reach the clear lane")
                XCTFail("The read QA Brand-message row should be available to open.")
                return
            }
            readPrivateMessageNotice.tap()
            guard app.staticTexts["Conversation"].waitForExistence(timeout: 20) else {
                attachScreenshot(of: app, named: "Read QA Brand notice did not open Conversation")
                XCTFail("The existing read Brand message notice should open its conversation.")
                return
            }
            let exactQACampaign = app.descendants(matching: .any).matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@",
                    "QA: Public UGC Application Workflow 2026-11-13"
                )
            ).firstMatch
            guard exactQACampaign.waitForExistence(timeout: 15) else {
                attachScreenshot(of: app, named: "Read QA Brand notice opened the wrong conversation")
                XCTFail("The read notice must retain its exact accepted QA conversation destination.")
                return
            }
            attachScreenshot(of: app, named: "SH-003 current-build notification conversation header")

            let backButton = app.navigationBars.buttons.element(boundBy: 0)
            XCTAssertTrue(backButton.waitForExistence(timeout: 5))
            backButton.tap()
            let returnedRouteTitle = app.descendants(matching: .any)
                .matching(identifier: "workspace-route-title")
                .matching(NSPredicate(format: "label == %@", "Notifications"))
                .firstMatch
            guard returnedRouteTitle.waitForExistence(timeout: 15) else {
                attachScreenshot(of: app, named: "Notification feed did not return after Conversation")
                attachAccessibilityTree(of: app, named: "Notification feed return accessibility tree")
                XCTFail("Back should return to the Notifications feed. "
                            + "Visible workspace titles: "
                            + app.descendants(matching: .any)
                                .matching(identifier: "workspace-route-title")
                                .allElementsBoundByIndex.map(\.label).joined(separator: " | "))
                return
            }
            let unreadCountAfter = app.descendants(matching: .any)["notification-feed.unread-count"]
            for _ in 0..<16 where !unreadCountAfter.exists {
                feedScroll.swipeDown(velocity: .slow)
            }
            XCTAssertTrue(unreadCountAfter.waitForExistence(timeout: 10))
            XCTAssertEqual(unreadCountAfter.label, unreadCountBefore,
                           "Opening an already-read notice must leave unread notices unchanged.")
            let returnedNotice = app.descendants(matching: .any)[noticeIdentifier]
            guard bringPinnedNoticeIntoTree(returnedNotice) else {
                attachAccessibilityTree(of: app, named: "Pinned notification missing from the returned feed")
                XCTFail("The same notice should remain in the feed after returning.")
                return
            }
            XCTAssertTrue(returnedNotice.label.contains(", read,"),
                          "The exact notice should remain read when returning to the feed.")
            return
        }

        // Opening the feed is read-only. In particular, do not select the
        // explicit “Mark loaded as read” action when unread rows are present.
        app.buttons["creator-destination-desk"].tap()
        let returnedRouteTitle = app.staticTexts["workspace-route-title"]
        let returnedToDesk = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", "Desk"),
            object: returnedRouteTitle
        )
        XCTAssertEqual(XCTWaiter.wait(for: [returnedToDesk], timeout: 10), .completed,
                       "The Desk destination should replace the notification route title.")
    }

    @MainActor
    func testStagingCreatorNotificationCategoryPreferenceCanSaveAndRestore() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        let account = credentials.email.lowercased()
        guard account.hasPrefix("creator.qa."), account.hasSuffix("@example.test") else {
            XCTFail("Preference-write acceptance requires the synthetic Creator QA account.")
            return
        }

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("The synthetic Creator Desk must be unobstructed before testing preferences.")
            return
        }
        let notificationLinks = app.buttons.matching(identifier: "creator-notifications-link")
        let bellDeadline = Date().addingTimeInterval(15)
        var hittableBell = notificationLinks.allElementsBoundByIndex.first(where: \.isHittable)
        while hittableBell == nil && Date() < bellDeadline {
            Thread.sleep(forTimeInterval: 0.25)
            hittableBell = notificationLinks.allElementsBoundByIndex.first(where: \.isHittable)
        }
        guard let notificationBell = hittableBell else {
            attachAccessibilityTree(of: app, named: "Creator Desk notification bell unavailable")
            XCTFail("The Creator Desk must expose a hittable notification bell.")
            return
        }
        notificationBell.tap()
        guard waitForWorkspaceRoute("Notifications", in: app, timeout: 25) else {
            attachAccessibilityTree(of: app, named: "Creator notification route unavailable")
            XCTFail("The notification bell must open the shared Notifications route.")
            return
        }
        let preferencesLink = app.buttons["Notification preferences"]
        let done = app.buttons["notification-preferences-done"]
        func openSavedPreferences() -> Bool {
            guard preferencesLink.waitForExistence(timeout: 10), preferencesLink.isHittable else { return false }
            preferencesLink.tap()
            return app.staticTexts["Delivery status"].waitForExistence(timeout: 15)
                && app.staticTexts["Alert categories"].waitForExistence(timeout: 15)
        }
        func reopenSavedPreferences() -> Bool {
            guard done.waitForExistence(timeout: 10), done.isHittable else { return false }
            done.tap()
            return waitForWorkspaceRoute("Notifications", in: app) && openSavedPreferences()
        }
        guard openSavedPreferences() else {
            attachAccessibilityTree(of: app, named: "Creator notification preferences unavailable")
            XCTFail("Manage must open the saved notification preferences before any write.")
            return
        }

        let categoryID = "notification-preferences-category-campaigns"
        let categoryToggle = app.switches[categoryID]
        let preferencesScroll = app.scrollViews.firstMatch
        func campaignValue(_ toggle: XCUIElement) -> Bool? {
            switch (toggle.value as? String)?.lowercased() {
            case "1", "on", "true": true
            case "0", "off", "false": false
            default: nil
            }
        }
        for _ in 0..<12 where !categoryToggle.isHittable {
            preferencesScroll.swipeUp()
        }
        guard categoryToggle.waitForExistence(timeout: 10), categoryToggle.isHittable,
              let originalIsEnabled = campaignValue(categoryToggle) else {
            XCTFail("The saved Campaigns setting did not expose a readable switch value; no preference was changed.")
            return
        }
        let toggledIsEnabled = !originalIsEnabled

        // If an assertion interrupts the flow after the save, restore the
        // original category on this same Staging preference screen. Email and
        // Push toggles are never touched, and their delivery services remain off.
        addTeardownBlock {
            let deliveryStatus = app.staticTexts["Delivery status"]
            if !deliveryStatus.waitForExistence(timeout: 1) {
                let notificationPreferences = app.buttons["Notification preferences"]
                if !notificationPreferences.waitForExistence(timeout: 2) {
                    if let bell = notificationLinks.allElementsBoundByIndex.first(where: \.isHittable) {
                        bell.tap()
                    }
                }
                if notificationPreferences.waitForExistence(timeout: 4) && notificationPreferences.isHittable {
                    notificationPreferences.tap()
                    _ = deliveryStatus.waitForExistence(timeout: 10)
                }
            }
            let cleanupToggle = app.switches[categoryID]
            for _ in 0..<12 where !cleanupToggle.isHittable {
                app.scrollViews.firstMatch.swipeUp()
            }
            guard cleanupToggle.waitForExistence(timeout: 5), cleanupToggle.isHittable,
                  let cleanupIsEnabled = campaignValue(cleanupToggle) else { return }
            guard cleanupIsEnabled != originalIsEnabled else { return }
            cleanupToggle.tap()
            let cleanupScroll = app.scrollViews.firstMatch
            let save = app.buttons["notification-preferences-save"]
            for _ in 0..<12 where !save.isHittable {
                cleanupScroll.swipeUp()
            }
            guard save.waitForExistence(timeout: 8) && save.isHittable && save.isEnabled else {
                XCTFail("Could not restore the synthetic Creator's original Campaigns preference.")
                return
            }
            save.tap()
            XCTAssertTrue(app.staticTexts["Preferences saved."].waitForExistence(timeout: 15),
                          "The original Campaigns preference should be restored in teardown.")
        }

        categoryToggle.tap()
        let savePreferences = app.buttons["notification-preferences-save"]
        for _ in 0..<12 where !savePreferences.isHittable {
            preferencesScroll.swipeUp()
        }
        guard savePreferences.waitForExistence(timeout: 10), savePreferences.isHittable, savePreferences.isEnabled else {
            XCTFail("Changing one category should enable the save action.")
            return
        }
        savePreferences.tap()
        XCTAssertTrue(app.staticTexts["Preferences saved."].waitForExistence(timeout: 15),
                      "The server should confirm the changed category preference.")

        guard reopenSavedPreferences() else {
            XCTFail("After saving, Done and Manage must reopen the current server preferences.")
            return
        }
        let savedCategory = app.switches[categoryID]
        for _ in 0..<12 where !savedCategory.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        guard savedCategory.waitForExistence(timeout: 10), savedCategory.isHittable else {
            XCTFail("Reopened Campaigns preference is unavailable.")
            return
        }
        guard campaignValue(savedCategory) == toggledIsEnabled else {
            XCTFail("Reopening preferences must read the changed Campaigns value from Staging.")
            return
        }

        savedCategory.tap()
        let restoreSave = app.buttons["notification-preferences-save"]
        for _ in 0..<12 where !restoreSave.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        guard restoreSave.waitForExistence(timeout: 10), restoreSave.isHittable, restoreSave.isEnabled else {
            XCTFail("Restoring the original category should enable save.")
            return
        }
        restoreSave.tap()
        XCTAssertTrue(app.staticTexts["Preferences saved."].waitForExistence(timeout: 15),
                      "Staging should confirm restoration of the original category value.")

        guard reopenSavedPreferences() else {
            XCTFail("After restoration, Done and Manage must reopen the current server preferences.")
            return
        }
        let restoredCategory = app.switches[categoryID]
        for _ in 0..<12 where !restoredCategory.isHittable {
            app.scrollViews.firstMatch.swipeUp()
        }
        XCTAssertEqual(campaignValue(restoredCategory), originalIsEnabled,
                       "The original Campaigns preference should remain saved after restoration.")
    }

    @MainActor
    func testStagingCreatorAnalyticsPreferenceCanBeReadWithoutSaving() throws {
        let settings = try openStagingCreatorAnalyticsSettings(additionalLaunchArguments: [
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests"
        ])
        XCTAssertTrue(settings.consent.isEnabled, "The saved preference should still be manageable.")
        guard settings.save.waitForExistence(timeout: 10) else {
            attachScreenshot(of: settings.app, named: "Creator analytics saved control unavailable")
            XCTFail("The server-loaded analytics preference should show its saved control.")
            return
        }
        XCTAssertEqual(settings.save.label, "Preference saved")
        XCTAssertEqual(settings.save.value as? String, "Saved")
        XCTAssertFalse(settings.save.isEnabled, "An unchanged analytics preference must have a disabled save control.")
        for _ in 0..<3 where !settings.save.isHittable { settings.preferenceScroll.swipeUp() }
        let consent = settings.originalConsent ? "On" : "Off"
        attachScreenshot(of: settings.app, named: "Staging Creator saved analytics preference · \(consent)")
    }

    @MainActor
    func testStagingCreatorAnalyticsPreferenceCanSaveAndRestore() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Analytics-consent acceptance must use the synthetic Creator QA account.")
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "Analytics-consent acceptance must never use a personal or Production identity.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before changing analytics consent.")
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 15) && office.isHittable,
                      "The signed-in Creator dock should expose a tappable Office destination.")
        office.tap()
        guard waitForWorkspaceRoute("Office", in: app, timeout: 20) else {
            attachScreenshot(of: app, named: "Creator Office did not open from the dock")
            XCTFail("The Office destination should finish opening before settings are inspected. Visible labels: "
                        + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | "))
            return
        }

        let analyticsEntry = app.buttons["creator-usage-analytics-entry"]
        // Use the first visible scroll view, matching the broader Creator route
        // acceptance path. The named ScrollView query can disappear during the
        // dock transition even after the Office route has rendered.
        let officeScroll = app.scrollViews.firstMatch
        let dockDealsButton = app.buttons["creator-destination-deals"]
        XCTAssertTrue(officeScroll.waitForExistence(timeout: 10),
                      "Office should expose its scrollable settings list.")
        for _ in 0..<16 where !analyticsEntry.isHittable
            || analyticsEntry.frame.maxY >= dockDealsButton.frame.minY {
            officeScroll.swipeUp()
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(analyticsEntry.waitForExistence(timeout: 10) && analyticsEntry.isHittable,
                      "The Creator should be able to reach usage analytics preferences from Office.")
        for _ in 0..<5 where analyticsEntry.frame.maxY >= dockDealsButton.frame.minY {
            officeScroll.swipeUp()
        }
        XCTAssertLessThan(analyticsEntry.frame.maxY, dockDealsButton.frame.minY,
                          "The analytics entry must sit above the floating navigation dock before tapping.")
        Thread.sleep(forTimeInterval: 0.3)
        analyticsEntry.tap()
        let analyticsNavigation = app.navigationBars["Usage analytics"]
        XCTAssertTrue(analyticsNavigation.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Limited workspace activity"].waitForExistence(timeout: 20),
                      "The server-saved analytics preference must load before the test changes it.")

        let consent = app.descendants(matching: .any)["product-analytics-consent"]
        let save = app.buttons["product-analytics-save"]
        let preferenceScroll = app.scrollViews.firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout: 10))
        func consentValue() -> Bool? {
            guard let value = (consent.value as? String)?.lowercased() else { return nil }
            if ["1", "on", "true"].contains(value) { return true }
            if ["0", "off", "false"].contains(value) { return false }
            return nil
        }
        guard let originalConsent = consentValue() else {
            XCTFail("The saved analytics preference did not expose a readable toggle value; no setting was changed.")
            return
        }

        // Restore the synthetic account's original consent if any later
        // assertion interrupts this reversible Staging check.
        addTeardownBlock {
            let cleanupNavigation = app.navigationBars["Usage analytics"]
            if !cleanupNavigation.waitForExistence(timeout: 1) {
                let cleanupOffice = app.buttons["creator-destination-office"]
                if cleanupOffice.waitForExistence(timeout: 3) && cleanupOffice.isHittable {
                    cleanupOffice.tap()
                }
                guard app.staticTexts["Office"].waitForExistence(timeout: 10) else {
                    XCTFail("Could not return to Office to restore analytics consent.")
                    return
                }
                let cleanupEntry = app.buttons["creator-usage-analytics-entry"]
                let cleanupOfficeScroll = app.scrollViews["creator-office-scroll-view"]
                for _ in 0..<12 where !cleanupEntry.isHittable {
                    cleanupOfficeScroll.swipeUp()
                }
                guard cleanupEntry.waitForExistence(timeout: 8) && cleanupEntry.isHittable else {
                    XCTFail("Could not reopen analytics settings to restore the saved preference.")
                    return
                }
                cleanupEntry.tap()
                guard cleanupNavigation.waitForExistence(timeout: 10) else {
                    XCTFail("Analytics settings did not reopen for preference restoration.")
                    return
                }
            }
            let cleanupConsent = app.descendants(matching: .any)["product-analytics-consent"]
            guard cleanupConsent.waitForExistence(timeout: 8),
                  let value = (cleanupConsent.value as? String)?.lowercased() else {
                XCTFail("Could not read the synthetic Creator's analytics preference during cleanup.")
                return
            }
            let currentConsent = ["1", "on", "true"].contains(value)
            guard currentConsent != originalConsent else { return }
            cleanupConsent.tap()
            let cleanupSave = app.buttons["product-analytics-save"]
            let cleanupScroll = app.scrollViews.firstMatch
            let cleanupDock = app.buttons["creator-destination-office"]
            for _ in 0..<16 where !cleanupSave.isHittable
                    || cleanupSave.frame.maxY >= cleanupDock.frame.minY {
                cleanupScroll.swipeUp()
            }
            guard cleanupSave.waitForExistence(timeout: 8)
                    && cleanupSave.isHittable && cleanupSave.isEnabled
                    && cleanupSave.frame.maxY < cleanupDock.frame.minY else {
                XCTFail("Could not restore the synthetic Creator's original analytics preference.")
                return
            }
            cleanupSave.tap()
            let restorationConfirmation = app.staticTexts[
                originalConsent
                    ? "Usage analytics is on. You can turn it off here at any time."
                    : "Usage analytics is off, and events stored for your account were removed."
            ]
            let restorationDeadline = Date().addingTimeInterval(20)
            while Date() < restorationDeadline
                    && ((cleanupConsent.value as? String).map {
                        ["1", "on", "true"].contains($0.lowercased())
                    } != originalConsent || cleanupSave.isEnabled
                        || !restorationConfirmation.exists) {
                Thread.sleep(forTimeInterval: 0.2)
            }
            let restoredConsent = (cleanupConsent.value as? String).map {
                ["1", "on", "true"].contains($0.lowercased())
            }
            XCTAssertEqual(restoredConsent, originalConsent,
                           "The synthetic Creator's original analytics preference should be restored in cleanup.")
            XCTAssertTrue(restorationConfirmation.exists,
                          "Cleanup must wait for the server-confirmed preference save before ending the test.")
            XCTAssertFalse(cleanupSave.isEnabled,
                            "A restored preference should have no unsaved change or retry request.")
        }

        func saveConsent(_ value: Bool) -> Bool {
            if consentValue() != value { consent.tap() }
            let deadline = Date().addingTimeInterval(10)
            while Date() < deadline && consentValue() != value {
                Thread.sleep(forTimeInterval: 0.2)
            }
            guard consentValue() == value else { return false }
            let dock = app.buttons["creator-destination-office"]
            for _ in 0..<16 where !save.isHittable || save.frame.maxY >= dock.frame.minY {
                preferenceScroll.swipeUp()
            }
            guard save.waitForExistence(timeout: 10) && save.isHittable && save.isEnabled
                    && save.frame.maxY < dock.frame.minY else {
                return false
            }
            save.tap()
            let confirmation = app.staticTexts[
                value
                    ? "Usage analytics is on. You can turn it off here at any time."
                    : "Usage analytics is off, and events stored for your account were removed."
            ]
            let saveDeadline = Date().addingTimeInterval(20)
            while Date() < saveDeadline
                    && (consentValue() != value || save.isEnabled
                        || !confirmation.exists) {
                Thread.sleep(forTimeInterval: 0.2)
            }
            return consentValue() == value && !save.isEnabled && confirmation.exists
        }

        let changedPreferenceSaved = saveConsent(!originalConsent)
        attachScreenshot(of: app, named: "Staging Creator Usage Analytics After Save Attempt")
        XCTAssertTrue(changedPreferenceSaved,
                      "Staging should save the changed analytics consent for the synthetic Creator.")
        analyticsNavigation.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        for _ in 0..<12 where !analyticsEntry.isHittable {
            officeScroll.swipeUp()
        }
        XCTAssertTrue(analyticsEntry.isHittable)
        analyticsEntry.tap()
        XCTAssertTrue(analyticsNavigation.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Limited workspace activity"].waitForExistence(timeout: 20))
        XCTAssertEqual(consentValue(), !originalConsent,
                       "Reopening Usage analytics should read the saved preference from Staging.")

        XCTAssertTrue(saveConsent(originalConsent),
                      "Staging should restore analytics consent to its original value.")
        analyticsNavigation.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 10))
        for _ in 0..<12 where !analyticsEntry.isHittable {
            officeScroll.swipeUp()
        }
        XCTAssertTrue(analyticsEntry.isHittable)
        analyticsEntry.tap()
        XCTAssertTrue(analyticsNavigation.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Limited workspace activity"].waitForExistence(timeout: 20))
        XCTAssertEqual(consentValue(), originalConsent,
                       "The synthetic Creator's original analytics consent should remain saved after restoration.")
    }

    @MainActor
    func testStagingCreatorAnalyticsPageViewCanBeCollectedWithConsent() throws {
        let settings = try openStagingCreatorAnalyticsSettings()
        let originalConsent = settings.originalConsent
        if !originalConsent {
            XCTAssertTrue(saveStagingCreatorAnalyticsConsent(true, settings: settings),
                          "The synthetic Creator should confirm opt-in before emitting a page-view.")
        }
        XCTAssertEqual(stagingCreatorAnalyticsConsentValue(settings.consent), true,
                       "The page-view route must not open until Staging confirms analytics consent.")

        settings.navigation.buttons.element(boundBy: 0).tap()
        let office = settings.app.buttons["creator-destination-office"]
        let analyticsRouteDismissed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: settings.navigation
        )
        guard XCTWaiter.wait(for: [analyticsRouteDismissed], timeout: 15) == .completed
                && office.isSelected else {
            attachScreenshot(of: settings.app, named: "Analytics event acceptance could not return to Office")
            XCTFail("Usage analytics should return to the Creator Office route.")
            return
        }
        let desk = settings.app.buttons["creator-destination-desk"]
        XCTAssertTrue(desk.waitForExistence(timeout: 10) && desk.isHittable,
                      "The Creator Desk destination should be available for a consented page-view.")
        desk.tap()
        let deskRouteDeadline = Date().addingTimeInterval(15)
        while Date() < deskRouteDeadline && !desk.isSelected {
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard desk.isSelected else {
            attachScreenshot(of: settings.app, named: "Analytics event acceptance did not open Desk")
            XCTFail("The Creator Desk page-view route should open after consent is saved.")
            return
        }
        // The app dispatches this route event asynchronously after checking the
        // saved server preference and authenticated owner. The external
        // aggregate readback runs before the restore selector is invoked.
        Thread.sleep(forTimeInterval: 3)
        attachScreenshot(of: settings.app, named: "Staging Creator Desk with analytics consent enabled")
    }

    @MainActor
    func testStagingCreatorAnalyticsConsentCanBeRestoredAfterEventAcceptance() throws {
        let targetConsent = ProcessInfo.processInfo.environment[
            "COSIGN_STAGING_QA_ANALYTICS_RESTORE_TO"
        ]?.lowercased() == "true"
        let settings = try openStagingCreatorAnalyticsSettings()
        XCTAssertTrue(saveStagingCreatorAnalyticsConsent(targetConsent, settings: settings),
                      "The synthetic Creator's original analytics preference should be restored in Staging.")
        XCTAssertEqual(stagingCreatorAnalyticsConsentValue(settings.consent), targetConsent,
                       "The reopened native settings should show the restored server preference.")
    }

    @MainActor
    func testStagingCreatorDealConversationShowsDraftSendsAndReloadsMessage() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set the Staging Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Conversation input acceptance must use the synthetic Creator QA account.")
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "Conversation input acceptance must never use a personal or Production identity.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 3) {
            savePasswordPromptDismissal.tap()
        }

        let dealsDestination = app.buttons["creator-destination-deals"]
        XCTAssertTrue(dealsDestination.waitForExistence(timeout: 10))
        XCTAssertTrue(dealsDestination.isHittable, "The Deals dock item must be visible and tappable.")
        dealsDestination.tap()
        guard waitForWorkspaceRoute("Deals", in: app, timeout: 15) else {
            attachScreenshot(of: app, named: "Creator Deals dock tap did not open the route")
            XCTFail("Selecting the Deals dock item must navigate away from the Desk route. Visible labels: "
                        + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                        + "\nUI tree: \(app.debugDescription)")
            return
        }
        let openExistingDeal = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Check contract status for ")
        ).firstMatch
        guard openExistingDeal.waitForExistence(timeout: 20) else {
            attachScreenshot(of: app, named: "Creator deal list missing expected action")
            let visibleButtons = app.buttons.allElementsBoundByIndex
                .filter(\.isHittable)
                .map(\.label)
            let visibleText = app.staticTexts.allElementsBoundByIndex
                .filter(\.isHittable)
                .map(\.label)
            XCTFail(
                "The synthetic Creator's two Staging deals should expose the contract action. " +
                "Visible buttons: \(visibleButtons.joined(separator: " | ")). " +
                "Visible text: \(visibleText.joined(separator: " | "))."
            )
            return
        }
        openExistingDeal.tap()
        let backToDeals = app.buttons["Back to my deals"]
        guard backToDeals.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Creator deal action did not open deal details")
            let visibleButtons = app.buttons.allElementsBoundByIndex
                .filter(\.isHittable)
                .map(\.label)
            let visibleText = app.staticTexts.allElementsBoundByIndex
                .filter(\.isHittable)
                .map(\.label)
            XCTFail(
                "Opening the existing QA deal did not show its detail route. " +
                "Visible buttons: \(visibleButtons.joined(separator: " | ")). " +
                "Visible text: \(visibleText.joined(separator: " | "))."
            )
            return
        }
        let openConversation = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Open conversation with ")
        ).firstMatch
        guard openConversation.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Creator deal details missing conversation action")
            XCTFail("The loaded pre-contract workspace should expose its scoped conversation route.")
            return
        }
        guard let workspaceScroll = app.scrollViews.allElementsBoundByIndex.last else {
            attachScreenshot(of: app, named: "Creator deal workspace has no scroll view")
            XCTFail("The loaded Creator deal workspace should expose its scroll view.")
            return
        }
        for _ in 0..<8 where !openConversation.isHittable {
            workspaceScroll.swipeUp()
        }
        guard openConversation.isHittable else {
            attachScreenshot(of: app, named: "Creator conversation action remains under dock")
            XCTFail("The deal workspace should let the Creator scroll its conversation action above the dock.")
            return
        }
        openConversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))

        let messageField = app.textFields["Message"]
        guard messageField.waitForExistence(timeout: 20) else {
            XCTFail("The existing Staging deal should open an editable message composer.")
            return
        }
        let draftText = "TypingCheck123"
        let originalValue = messageField.value as? String ?? ""
        guard originalValue.isEmpty || originalValue == "Message" else {
            throw XCTSkip("The disposable QA Simulator already has a conversation draft; leaving it unchanged.")
        }

        addTeardownBlock {
            let cleanupField = app.textFields["Message"]
            guard cleanupField.waitForExistence(timeout: 1),
                  (cleanupField.value as? String) == draftText else { return }
            cleanupField.tap()
            cleanupField.typeText(
                String(repeating: XCUIKeyboardKey.delete.rawValue, count: draftText.count)
            )
        }

        messageField.tap()
        messageField.typeText(draftText)
        let draftVisible = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@", draftText),
            object: messageField
        )
        XCTAssertEqual(XCTWaiter.wait(for: [draftVisible], timeout: 8), .completed,
                       "Typed text should appear in the Creator conversation composer.")
        let sendMessage = app.buttons["Send message"]
        XCTAssertTrue(sendMessage.waitForExistence(timeout: 5),
                      "The send control should be visible without being tapped.")
        XCTAssertTrue(sendMessage.isEnabled,
                      "A non-empty draft should enable Send after the conversation has loaded.")

        messageField.typeText(
            String(repeating: XCUIKeyboardKey.delete.rawValue, count: draftText.count)
        )
        let draftCleared = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@ OR value == %@", "", "Message"),
            object: messageField
        )
        XCTAssertEqual(XCTWaiter.wait(for: [draftCleared], timeout: 8), .completed,
                       "Clearing the text should remove the draft before leaving the conversation.")
        XCTAssertFalse(sendMessage.isEnabled,
                       "An empty composer must not be sendable.")
        Thread.sleep(forTimeInterval: 1)

        app.navigationBars["Conversation"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 10))
        openConversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))
        let reopenedField = app.textFields["Message"]
        XCTAssertTrue(reopenedField.waitForExistence(timeout: 15))
        let noSavedDraft = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "value == %@ OR value == %@", "", "Message"),
            object: reopenedField
        )
        guard XCTWaiter.wait(for: [noSavedDraft], timeout: 8) == .completed else {
            let restoredValue = String(describing: reopenedField.value ?? "<nil>")
            XCTFail(
                "Leaving and reopening restored a cleared local draft; " +
                "the composer value was \(restoredValue). Stopping before sending " +
                "the stable QA message so this failure cannot create a duplicate."
            )
            return
        }
        XCTAssertFalse(app.buttons["Send message"].isEnabled)

        // Use a stable, clearly labeled QA-only message so repeated focused
        // acceptance runs verify history without appending duplicate records.
        let qaMessageBody = "Cosign Staging QA: deal message delivery check"
        let sentMessage = app.staticTexts[qaMessageBody]
        if !sentMessage.exists {
            reopenedField.tap()
            reopenedField.typeText(qaMessageBody)
            let sendMessage = app.buttons["Send message"]
            XCTAssertTrue(sendMessage.waitForExistence(timeout: 5))
            XCTAssertTrue(sendMessage.isEnabled,
                          "The loaded QA deal should permit a non-empty message send.")
            sendMessage.tap()

            let deliveryConfirmed = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@", "Message sent")
            ).firstMatch
            XCTAssertTrue(deliveryConfirmed.waitForExistence(timeout: 20),
                          "The app should confirm the message after reading it back from Staging history.")
        }

        app.navigationBars["Conversation"].buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 10))
        openConversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts[qaMessageBody].waitForExistence(timeout: 20),
                      "The sent QA message should remain visible after a fresh conversation history load.")
    }

    @MainActor
    func testStagingCreatorBoardCampaignDetailOpensAndCloses() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only COSIGN_QA_EMAIL and COSIGN_QA_PASSWORD to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The Board route check must use the Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.accessibilitySizeForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        let creatorDeskHeading = app.staticTexts["Cosign QA Creator"]
        XCTAssertTrue(creatorDeskHeading.waitForExistence(timeout: 45),
                      "The confirmed Staging Creator should reach the Desk.")
        let appPasswordPrompt = app.buttons["Not Now"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let springboardPasswordPrompt = springboard.buttons["Not Now"]
        let appPasswordPromptTitle = app.staticTexts["Save Password?"]
        let springboardPasswordPromptTitle = springboard.staticTexts["Save Password?"]
        let passwordPromptDeadline = Date().addingTimeInterval(20)
        while Date() < passwordPromptDeadline {
            if appPasswordPrompt.exists && appPasswordPrompt.isHittable {
                appPasswordPrompt.tap()
                break
            }
            if springboardPasswordPrompt.exists && springboardPasswordPrompt.isHittable {
                springboardPasswordPrompt.tap()
                break
            }
            if appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists {
                let promptSurface = springboardPasswordPromptTitle.exists ? springboard : app
                promptSurface.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.32, dy: 0.63)
                ).tap()
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        let promptDismissalDeadline = Date().addingTimeInterval(10)
        while Date() < promptDismissalDeadline &&
            (appPasswordPrompt.exists || springboardPasswordPrompt.exists ||
             appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists) {
            if springboardPasswordPrompt.exists && springboardPasswordPrompt.isHittable {
                springboardPasswordPrompt.tap()
            } else if appPasswordPrompt.exists && appPasswordPrompt.isHittable {
                appPasswordPrompt.tap()
            } else if springboardPasswordPromptTitle.exists || appPasswordPromptTitle.exists {
                let promptSurface = springboardPasswordPromptTitle.exists ? springboard : app
                promptSurface.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.32, dy: 0.63)
                ).tap()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let passwordPromptStillVisible = appPasswordPrompt.exists || springboardPasswordPrompt.exists ||
            appPasswordPromptTitle.exists || springboardPasswordPromptTitle.exists
        if passwordPromptStillVisible {
            attachScreenshot(of: app, named: "Creator password-save prompt remained before Board capture")
        }
        XCTAssertFalse(passwordPromptStillVisible,
                       "Dismiss the system password-save sheet before capturing the Board.")
        guard !passwordPromptStillVisible else { return }

        let boardDestination = app.buttons["creator-destination-board"]
        XCTAssertTrue(boardDestination.waitForExistence(timeout: 10))
        XCTAssertTrue(boardDestination.isHittable)
        boardDestination.tap()

        let boardTitle = app.descendants(matching: .any)["creator-board.title"]
        guard boardTitle.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Creator Board did not open from the dock")
            let visibleState = app.descendants(matching: .any).allElementsBoundByIndex
                .filter(\.exists)
                .map { "\($0.elementType.rawValue): \($0.identifier) — \($0.label)" }
                .filter { !$0.hasSuffix(" — ") }
                .joined(separator: " | ")
            XCTFail("The Board destination should open from the Creator dock. Visible state: \(visibleState)")
            return
        }
        let campaignCard = app.buttons.matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND label CONTAINS[c] %@",
                "creator-board.campaign-",
                "Staging QA · skincare creator campaign"
            )
        ).firstMatch
        XCTAssertTrue(campaignCard.waitForExistence(timeout: 20),
                      "The known Staging skincare campaign should load on Board.")
        let campaignCardTitle = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Staging QA · skincare creator campaign")
        ).firstMatch
        XCTAssertTrue(campaignCardTitle.waitForExistence(timeout: 10),
                      "The published campaign title should remain a separate readable Board text element.")
        let boardScrollView = app.scrollViews["creator-board-scroll-view"]
        XCTAssertTrue(boardScrollView.waitForExistence(timeout: 5),
                      "The Creator Board should expose its scroll view for campaign navigation.")

        let boardHeader = app.staticTexts["workspace-route-title"]
        let deskDockItem = app.buttons["creator-destination-desk"]
        let alignBoardElementInClearLane: (XCUIElement, CGFloat) -> Bool = { element, verticalPosition in
            guard boardHeader.exists, deskDockItem.exists else { return false }
            let clearTop = boardHeader.frame.maxY + 24
            let clearBottom = deskDockItem.frame.minY - 24
            guard clearBottom > clearTop else { return false }
            let targetY = clearTop + (clearBottom - clearTop) * verticalPosition
            for _ in 0..<24 {
                let frame = element.frame
                if element.isHittable,
                   frame.minY >= clearTop,
                   frame.maxY <= clearBottom,
                   abs(frame.midY - targetY) < 28 {
                    return true
                }
                let movesContentDown = frame.midY < targetY
                let startY: CGFloat = movesContentDown ? 0.56 : 0.70
                let endY: CGFloat = movesContentDown ? 0.70 : 0.56
                let start = boardScrollView.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: startY)
                )
                let end = boardScrollView.coordinate(
                    withNormalizedOffset: CGVector(dx: 0.5, dy: endY)
                )
                start.press(forDuration: 0.05, thenDragTo: end)
                Thread.sleep(forTimeInterval: 0.15)
            }
            return false
        }
        guard alignBoardElementInClearLane(campaignCardTitle, 0.60) else {
            attachScreenshot(of: app, named: "CR-002 max-size Board campaign title did not settle below header")
            XCTFail("The populated campaign title should settle between the pinned header and dock.")
            return
        }
        attachScreenshot(of: app, named: "CR-002 current-build max-size populated campaign card top")

        guard alignBoardElementInClearLane(campaignCard, 0.82) else {
            attachScreenshot(of: app, named: "CR-002 max-size Board campaign action did not settle above dock")
            XCTFail("The populated campaign action should settle between the pinned header and dock.")
            return
        }
        attachScreenshot(of: app, named: "CR-002 current-build max-size populated campaign card lower")
        XCTAssertTrue(campaignCard.isHittable,
                      "The known Staging campaign action should be visible above the Creator dock.")
        campaignCard.tap()

        let campaignTitle = app.staticTexts["campaign.detail.title"]
        guard campaignTitle.waitForExistence(timeout: 20) else {
            attachScreenshot(of: app, named: "Creator campaign detail did not open from Board")
            XCTFail("Tapping the Staging Board campaign did not open its detail. UI tree: \(app.debugDescription)")
            return
        }
        let applicationReceipt = app.descendants(matching: .any)["campaign.detail.receipt"]
        XCTAssertTrue(applicationReceipt.waitForExistence(timeout: 15),
                      "The existing Staging application receipt should appear without submitting another application.")

        let brandProfileLinks = app.buttons.matching(
            NSPredicate(format: "label CONTAINS %@", "Cosign QA Studio")
        )
        XCTAssertTrue(brandProfileLinks.firstMatch.waitForExistence(timeout: 10),
                      "The published campaign should link to its Brand's public profile.")
        let detailScrollView = app.scrollViews["campaign-detail-scroll-view"]
        XCTAssertTrue(detailScrollView.waitForExistence(timeout: 5),
                      "Campaign detail should expose its own scroll view above the Board route.")
        for _ in 0..<6 where brandProfileLinks.allElementsBoundByIndex.allSatisfy({ !$0.isHittable }) {
            detailScrollView.swipeUp()
        }
        let brandProfileLink = brandProfileLinks.allElementsBoundByIndex.first(where: \.isHittable)
        guard let brandProfileLink else {
            attachScreenshot(of: app, named: "Creator Brand profile link after detail scroll")
            let scrollViews = app.scrollViews.allElementsBoundByIndex
                .map { "\($0.identifier): \($0.frame), hittable=\($0.isHittable)" }
            let visibleText = app.staticTexts.allElementsBoundByIndex
                .filter(\.exists)
                .map { "\($0.identifier): \($0.label) at \($0.frame)" }
                .joined(separator: " | ")
            XCTFail(
                "The Brand profile link should remain reachable while scrolling campaign detail. "
                    + "Matches: \(brandProfileLinks.allElementsBoundByIndex.map { "\($0.label): \($0.frame), hittable=\($0.isHittable)" }); "
                    + "Scroll views: \(scrollViews); Text: \(visibleText)"
            )
            return
        }
        brandProfileLink.tap()

        let publicBrandKind = app.descendants(matching: .any).matching(
            NSPredicate(format: "label ==[c] %@", "Public Brand profile")
        ).firstMatch
        XCTAssertTrue(publicBrandKind.waitForExistence(timeout: 25),
                      "The campaign's public Brand profile should load. Visible elements: \(app.descendants(matching: .any).allElementsBoundByIndex.filter(\.exists).map(\.label).joined(separator: " | "))")
        XCTAssertTrue(app.staticTexts["Cosign QA Studio"].exists,
                      "The public page should show the published Brand name.")
        let publicBrandHandle = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "@")
        ).firstMatch
        XCTAssertTrue(publicBrandHandle.exists,
                      "The public page should show the published Brand handle.")
        let publicBrandCampaign = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "View campaign,")
        ).firstMatch
        XCTAssertTrue(publicBrandCampaign.waitForExistence(timeout: 15),
                      "The published Brand profile should expose its public campaign detail route.")
        XCTAssertTrue(publicBrandCampaign.isHittable,
                      "A published Brand campaign should be reachable from its public profile.")
        publicBrandCampaign.tap()
        let nestedCampaignTitle = app.staticTexts["campaign.detail.title"]
        XCTAssertTrue(nestedCampaignTitle.waitForExistence(timeout: 20),
                      "Opening a Brand campaign from its public profile should show campaign detail.")
        let closeNestedCampaign = app.buttons["Close campaign detail"]
        XCTAssertTrue(closeNestedCampaign.waitForExistence(timeout: 5))
        closeNestedCampaign.tap()
        XCTAssertTrue(publicBrandKind.waitForExistence(timeout: 10),
                      "Closing the nested campaign should return to the same public Brand profile.")
        XCTAssertTrue(publicBrandHandle.exists)
        let backToCampaign = app.buttons["Back"]
        XCTAssertTrue(backToCampaign.waitForExistence(timeout: 5))
        backToCampaign.tap()
        XCTAssertTrue(campaignTitle.waitForExistence(timeout: 10),
                      "Back should return from the Brand profile to the same campaign detail.")

        let closeCampaignDetail = app.buttons["Close campaign detail"]
        XCTAssertTrue(closeCampaignDetail.waitForExistence(timeout: 5))
        closeCampaignDetail.tap()
        XCTAssertTrue(app.descendants(matching: .any)["creator-board.title"].waitForExistence(timeout: 10),
                      "Closing campaign details should return to Board.")
    }

    @MainActor
    func testStagingCreatorPublicContentReportsOpenAndCancel() throws {
        try verifyStagingPublicContentReports(submitCampaignReport: false)
    }

    @MainActor
    func testStagingCreatorSubmitsOnePinnedPublicCampaignReport() throws {
        try verifyStagingPublicContentReports(submitCampaignReport: true)
    }

    @MainActor
    private func verifyStagingPublicContentReports(submitCampaignReport: Bool) throws {
        let credentials = try XCTUnwrap(stagingQACredentials(account: "creator"))
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        let campaign = "QA: Public UGC Application Workflow 2026-11-13"
        let brand = "Cosign QA Brand"
        let pinnedLink = try XCTUnwrap(URL(
            string: "https://join-cosign.com/campaigns/d071b24a-df53-4152-b117-c1e1d75618f7?version=2"
        ))
        app.open(pinnedLink)
        let campaignTitle = app.staticTexts["campaign.detail.title"]
        let updated = app.descendants(matching: .any)["campaign.detail.updated"]
        let signIn = app.buttons["Sign in to apply"]
        guard campaignTitle.waitForExistence(timeout: 25), campaignTitle.label == campaign,
              !updated.exists, signIn.waitForExistence(timeout: 15),
              !app.buttons["content-safety-report.open.campaign"].exists else {
            XCTFail("The exact public QA campaign v2 must open on the signed-out pinned link.")
            return
        }
        signIn.tap()
        continueWithEmailWhenNeeded(in: app)
        guard app.textFields["Email address"].waitForExistence(timeout: 10) else {
            XCTFail("The signed-out campaign link must persist through the sign-in handoff.")
            return
        }
        app.terminate()
        app.launch()
        signInForStagingWorkspaceLink(in: app, credentials: credentials)
        let accepted = app.staticTexts["Your application was accepted."]
        let campaignScroll = app.scrollViews["campaign-detail-scroll-view"]
        guard accepted.waitForExistence(timeout: 35), campaignTitle.exists, campaignTitle.label == campaign,
              !updated.exists, campaignScroll.exists,
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("Sign-in must restore the same pinned v2 campaign and the synthetic Creator’s accepted application.")
            return
        }
        guard verifyPublicContentReportSheet(
            kind: "campaign", title: "Report campaign", source: campaignTitle, scroll: campaignScroll, in: app
        ) else { return }

        let brandLink = app.buttons[brand].firstMatch
        guard reachPublicReportControl(brandLink, in: campaignScroll) else {
            XCTFail("The exact campaign must link to its public QA Brand profile.")
            return
        }
        brandLink.tap()
        let brandHandle = app.staticTexts["@cosign-qa-brand-20261020"]
        let profileScroll = app.scrollViews["public-profile.scroll"]
        guard brandHandle.waitForExistence(timeout: 25),
              profileScroll.waitForExistence(timeout: 5) else {
            attachScreenshot(of: app, named: "Exact synthetic public Brand profile did not open")
            XCTFail("The report action must belong to the campaign’s exact synthetic public Brand profile.")
            return
        }
        guard verifyPublicContentReportSheet(
            kind: "profile", title: "Report profile", source: brandHandle, scroll: profileScroll, in: app
        ) else { return }

        let back = app.buttons["Back"].firstMatch
        guard reachPublicReportControl(back, in: profileScroll) else {
            XCTFail("The Brand profile should return to the same campaign.")
            return
        }
        back.tap()
        guard brandHandle.waitForNonExistence(timeout: 12), campaignTitle.waitForExistence(timeout: 15),
              campaignTitle.label == campaign, !updated.exists else {
            XCTFail("The exact pinned v2 campaign should remain current after visiting the Brand profile.")
            return
        }
        if submitCampaignReport { submitPinnedPublicCampaignReport(in: app, scroll: campaignScroll) }
    }

    @MainActor
    private func reachPublicReportControl(_ control: XCUIElement, in scroll: XCUIElement) -> Bool {
        func isReachable() -> Bool {
            guard control.exists, scroll.exists else { return false }
            let frame = control.frame
            return !frame.isEmpty && frame.midY >= scroll.frame.minY
                && frame.maxY < scroll.frame.maxY - 38 && control.isHittable
        }
        for _ in 0..<9 where !isReachable() {
            guard scroll.exists else { return false }
            let moveDown = control.exists && control.frame.midY < scroll.frame.midY
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.42 : 0.68))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: moveDown ? 0.68 : 0.42))
            start.press(forDuration: 0.05, thenDragTo: end)
        }
        return isReachable()
    }

    @MainActor
    private func verifyPublicContentReportSheet(
        kind: String, title: String, source: XCUIElement, scroll: XCUIElement, in app: XCUIApplication
    ) -> Bool {
        let report = app.buttons["content-safety-report.open.\(kind)"]
        guard report.waitForExistence(timeout: 12), reachPublicReportControl(report, in: scroll) else {
            attachScreenshot(of: app, named: "Public report action unavailable for the known QA \(kind)")
            let state = report.exists ? "label \(report.label), frame \(report.frame)" : "missing from accessibility"
            XCTFail("The loaded synthetic public \(kind) should offer its report action (\(state), scroll \(scroll.frame)).")
            return false
        }
        report.tap()

        let sheet = app.navigationBars[title]
        guard sheet.waitForExistence(timeout: 15) else {
            XCTFail("The public \(kind) should open its matching report sheet.")
            return false
        }
        let reason = app.descendants(matching: .any).matching(NSPredicate(
            format: "label == %@ OR label == %@ OR label BEGINSWITH %@", "Reason", "Unsafe content", "Reason,"
        )).firstMatch
        let details = app.descendants(matching: .any)["content-safety-report.details"]
        let editingReady = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: details
        )
        let send = app.buttons["content-safety-report.send"]
        guard reason.waitForExistence(timeout: 10), XCTWaiter.wait(for: [editingReady], timeout: 15) == .completed,
              send.exists, send.label == "Send report", !send.isEnabled else {
            XCTFail("The report form must show a reason and editable details with Send disabled when empty.")
            return false
        }

        let cancel = sheet.buttons["Cancel"]
        guard cancel.waitForExistence(timeout: 10), cancel.isHittable else {
            XCTFail("The report sheet should offer a Cancel action.")
            return false
        }
        cancel.tap()
        guard sheet.waitForNonExistence(timeout: 10), source.waitForExistence(timeout: 10) else {
            XCTFail("Cancel should return to the same loaded synthetic public \(kind).")
            return false
        }
        return true
    }

    @MainActor
    private func submitPinnedPublicCampaignReport(in app: XCUIApplication, scroll: XCUIElement) {
        let report = app.buttons["content-safety-report.open.campaign"]
        guard reachPublicReportControl(report, in: scroll) else {
            XCTFail("The pinned campaign must reopen its own report.")
            return
        }
        report.tap()
        let details = app.descendants(matching: .any)["content-safety-report.details"]
        let send = app.buttons["content-safety-report.send"]
        let reason = app.buttons.matching(NSPredicate(
            format: "label == %@ OR label BEGINSWITH %@", "Reason", "Reason,"
        )).firstMatch
        let canEdit = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: details
        )
        guard app.navigationBars["Report campaign"].waitForExistence(timeout: 15),
              XCTWaiter.wait(for: [canEdit], timeout: 15) == .completed,
              reason.exists, send.exists, send.label == "Send report", !send.isEnabled else {
            XCTFail("A new editable report for the pinned campaign must start with Send disabled.")
            return
        }
        guard reason.value as? String == "Unsafe content" || reason.label.contains("Unsafe content")
                || app.staticTexts["Unsafe content"].exists,
              details.isHittable else {
            XCTFail("The campaign fixture requires the default Unsafe content reason and a reachable details field.")
            return
        }
        let marker = "Cosign Staging QA native public campaign report fixture 20261128"
        details.tap()
        details.typeText(marker)
        guard details.value as? String == marker,
              send.label == "Send report", send.isEnabled, send.isHittable else {
            XCTFail("The exact QA marker must be set before the one authorized Send tap.")
            return
        }
        FileHandle.standardError.write(Data("QA_PUBLIC_CAMPAIGN_REPORT_SEND_TAP_STARTED\n".utf8))
        send.tap()
        let sent = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ AND label == %@", "content-safety-report.sent", "Report sent to Cosign"
        )).firstMatch
        guard sent.waitForExistence(timeout: 35) else {
            XCTFail("The one Send tap did not return a visible confirmation. Check Staging before any further attempt.")
            return
        }
        attachScreenshot(of: app, named: "Exact synthetic public campaign report confirmed")
    }

    @MainActor
    func testStagingCreatorCanSubmitPublicUGCWorkflowApplication() throws {
        try verifyPublicUGCWorkflowApplication(allowSubmission: true)
    }

    @MainActor
    func testStagingCreatorReopensAcceptedPublicUGCApplication() throws {
        try verifyPublicUGCWorkflowApplication(allowSubmission: false)
    }

    @MainActor
    func testStagingCreatorOpensAcceptedOutreachWorkroom() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Use the synthetic Staging Creator account with the accepted outreach fixture.")
        }
        let campaign = "QA: Installment and Deliverable Workflow (Meta Ads) 2026-11-27"
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let email = app.textFields["Email address"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.tap()
        email.typeText(credentials.email)
        let password = app.secureTextFields["Password"]
        XCTAssertTrue(password.waitForExistence(timeout: 5))
        password.tap()
        password.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        guard app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
              dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            XCTFail("The exact synthetic Creator must reach Desk before opening the accepted offer.")
            return
        }

        let deals = app.buttons["creator-destination-deals"]
        guard deals.waitForExistence(timeout: 10), deals.isHittable else {
            XCTFail("The Creator Deals dock destination must be reachable.")
            return
        }
        deals.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Deals", in: app, timeout: 15))

        let workroomLinks = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Review deal for ", " — \(campaign)"
        ))
        let openWorkroom = workroomLinks.firstMatch
        let dealsScroll = app.scrollViews.firstMatch
        XCTAssertTrue(dealsScroll.waitForExistence(timeout: 10))
        if !openWorkroom.waitForExistence(timeout: 10) {
            for _ in 0..<8 where !openWorkroom.exists { dealsScroll.swipeUp() }
        }
        guard openWorkroom.exists, workroomLinks.count == 1 else {
            attachScreenshot(of: app, named: "Accepted Meta Ads outreach missing from Creator Deals")
            XCTFail("The exact accepted Meta Ads deal must show one workroom route in Creator Deals.")
            return
        }
        func workroomLinkIsReachable() -> Bool {
            guard openWorkroom.exists else { return false }
            let frame = openWorkroom.frame
            return !frame.isEmpty && frame.midY > dealsScroll.frame.minY
                && frame.maxY < deals.frame.minY && openWorkroom.isHittable
        }
        for _ in 0..<8 where !workroomLinkIsReachable() {
            if openWorkroom.exists && openWorkroom.frame.midY < dealsScroll.frame.midY {
                dealsScroll.swipeDown()
            } else {
                dealsScroll.swipeUp()
            }
        }
        guard workroomLinkIsReachable() else {
            XCTFail("The accepted deal’s workroom must be reachable above the dock.")
            return
        }
        let pendingLink = app.buttons.matching(NSPredicate(
            format: "label BEGINSWITH %@ AND label ENDSWITH %@", "Review invitation for ", " — \(campaign)"
        )).firstMatch
        XCTAssertFalse(pendingLink.exists)
        XCTAssertFalse(app.buttons["Accept invitation"].exists)
        XCTAssertFalse(app.buttons["Decline"].exists)
        XCTAssertFalse(app.buttons["creator-deals.check-saved-response"].exists)
        openWorkroom.tap()

        XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts[campaign].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Campaign brief version 3"].waitForExistence(timeout: 15),
                      "The accepted outreach workroom must show its exact pinned campaign brief.")
        let progress = app.descendants(matching: .any)["Creator campaign progress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 15))
        XCTAssertTrue((progress.value as? String)?.hasPrefix("Brand reached out.") == true,
                      "The workroom should report the current outreach stage before any signing.")
        XCTAssertFalse(app.buttons["Accept invitation"].exists)
        XCTAssertFalse(app.buttons["Decline"].exists)
        XCTAssertFalse(app.buttons["Sign the agreement"].exists)
        XCTAssertFalse(app.buttons["deal.contract.signed-copy.prepare"].exists)
        attachScreenshot(of: app, named: "Exact accepted Meta Ads outreach in unsigned Creator workroom")
    }

    @MainActor
    func testStagingCreatorReadsUnsignedDealPaymentRecords() throws {
        try verifyPublicUGCWorkflowApplication(allowSubmission: false, verifyPaymentRecords: true)
    }

    @MainActor
    private func verifyPublicUGCWorkflowApplication(
        allowSubmission: Bool, verifyPaymentRecords: Bool = false
    ) throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("The public UGC application path requires the synthetic Staging Creator account.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The application acceptance must use the synthetic Creator QA account.")

        let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
        ]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach the Desk before applying.")
        // Signing in with a freshly typed Staging password can trigger the
        // Simulator's system password-save sheet. It covers the workspace and
        // makes otherwise visible controls report as not hittable.
        let savePasswordPromptDismissal = app.buttons["Not Now"]
        if savePasswordPromptDismissal.waitForExistence(timeout: 5) {
            savePasswordPromptDismissal.tap()
        }
        // iOS may present the password-save sheet from its credential service
        // after the first tap has already been delivered to the app-scoped
        // accessibility tree. Resolve it through SpringBoard as well, then
        // verify it is gone before trying to use the floating dock beneath it.
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let systemSavePasswordDismissal = springboard.buttons["Not Now"]
        if systemSavePasswordDismissal.waitForExistence(timeout: 2) {
            systemSavePasswordDismissal.tap()
        }
        if savePasswordPromptDismissal.waitForExistence(timeout: 2) {
            savePasswordPromptDismissal.tap()
        }
        guard !savePasswordPromptDismissal.waitForExistence(timeout: 1) else {
            attachScreenshot(of: app, named: "Creator password-save prompt remained after dismissal")
            XCTFail("Dismiss the iOS password-save sheet before interacting with the Creator workspace.")
            return
        }
        let boardDestination = app.buttons["creator-destination-board"]
        XCTAssertTrue(boardDestination.waitForExistence(timeout: 10))
        guard boardDestination.isHittable else {
            attachScreenshot(of: app, named: "Creator Board dock action is not hittable")
            XCTFail("Board should be tappable after sign-in. Enabled: \(boardDestination.isEnabled), frame: \(boardDestination.frame).")
            return
        }
        boardDestination.tap()
        let boardTitle = app.descendants(matching: .any)["creator-board.title"]
        guard boardTitle.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Creator Board did not open after selecting Board")
            let visibleState = app.descendants(matching: .any).allElementsBoundByIndex
                .filter { $0.exists }
                .map { "\($0.elementType.rawValue): \($0.identifier) — \($0.label) [\($0.frame)]" }
                .filter { !$0.hasSuffix(" —  [") }
                .suffix(70)
                .joined(separator: " | ")
            XCTFail("The Board destination should open from the Creator dock. UI: \(visibleState)")
            return
        }

        let campaignButton = app.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", campaignTitle)
        ).firstMatch
        XCTAssertTrue(campaignButton.waitForExistence(timeout: 30),
                      "The published Staging campaign should appear on Creator Board.")
        let boardScrollView = app.scrollViews["creator-board-scroll-view"]
        XCTAssertTrue(boardScrollView.waitForExistence(timeout: 5))
        for _ in 0..<10 where !campaignButton.isHittable {
            boardScrollView.swipeUp()
        }
        guard campaignButton.isHittable else {
            attachScreenshot(of: app, named: "Accepted Creator Board action is not hittable")
            XCTFail(
                "The matching campaign action should be reachable above the floating Creator dock. "
                    + "Button label: \(campaignButton.label); enabled: \(campaignButton.isEnabled); "
                    + "hittable: \(campaignButton.isHittable); frame: \(campaignButton.frame)."
            )
            return
        }
        campaignButton.tap()
        attachScreenshot(of: app, named: "Staging public UGC campaign entry")
        XCTAssertTrue(app.staticTexts["campaign.detail.title"].waitForExistence(timeout: 15),
                      "Opening a matching campaign must reach its detail before application or status routing.")

        // When this QA fixture has already been reviewed, the application
        // receipt lives on campaign detail. Do not open a second application
        // just because the review sheet has no receipt of its own.
        let existingDetailReceipt = app.descendants(matching: .any)["campaign.detail.receipt"]
        if existingDetailReceipt.waitForExistence(timeout: 20) {
            XCTAssertTrue(existingDetailReceipt.label.localizedCaseInsensitiveContains("Accepted"),
                          "The controlled QA application should be accepted before verifying its deal handoff. "
                              + "Detail receipt: \(existingDetailReceipt.label)")
            XCTAssertTrue(app.staticTexts["Your application was accepted."].waitForExistence(timeout: 10),
                          "The accepted state should include an explicit explanation.")
            let openDeals = app.buttons["campaign.detail.open-deals"]
            XCTAssertTrue(openDeals.waitForExistence(timeout: 10),
                          "An accepted campaign application should link directly to private Deals.")
            openDeals.tap()
            attachScreenshot(of: app, named: "Accepted application deals handoff")

            let acceptedDeal = app.staticTexts[campaignTitle]
            XCTAssertTrue(acceptedDeal.waitForExistence(timeout: 30),
                          "The accepted application should appear as the exact campaign in Creator Deals.")
            let contractStatus = app.buttons.matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ AND label BEGINSWITH[c] %@",
                    campaignTitle,
                    "Check contract status"
                )
            ).firstMatch
            XCTAssertTrue(contractStatus.waitForExistence(timeout: 15),
                          "The unsigned draft deal should expose its contract-status route.")
            contractStatus.tap()
            XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 20),
                          "The private deal workspace should open from the accepted application.")
            XCTAssertTrue(app.staticTexts[campaignTitle].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Campaign brief version 2"].waitForExistence(timeout: 15),
                          "The private deal must display the immutable published brief version it accepted.")
            XCTAssertTrue(app.staticTexts["Contract being prepared"].waitForExistence(timeout: 15),
                          "The unsigned Staging deal must remain in contract preparation.")
            verifyAcceptedCreatorDealSnapshotTerms(in: app)
            XCTAssertFalse(app.staticTexts["Completion & payment"].exists,
                           "Payment actions must remain unavailable before a signed agreement and due obligation.")
            if verifyPaymentRecords {
                verifyUnsignedCreatorDealPaymentRecords(in: app)
            } else {
                verifyBrandDealMessageIfRequested(in: app, campaignTitle: campaignTitle)
            }
            attachScreenshot(of: app, named: "Creator accepted UGC application and private unsigned deal")
            return
        }

        guard allowSubmission else {
            XCTFail("The pinned Staging brief did not return its existing accepted application receipt.")
            return
        }
        let startApplication = app.buttons["campaign.detail.apply"]
        if startApplication.waitForExistence(timeout: 5) {
            startApplication.tap()
        }

        let receipt = app.descendants(matching: .any)["campaign.application.receipt"]
        if !receipt.waitForExistence(timeout: 5) {
            let review = app.buttons["campaign.application.review"]
            guard review.waitForExistence(timeout: 25) else {
                attachScreenshot(of: app, named: "Public campaign application action unavailable")
                XCTFail("Opening an eligible public UGC brief should present the Creator application form. "
                            + "UI tree: \(app.debugDescription)")
                return
            }
            review.tap()

            let submit = app.buttons["campaign.application.submit"]
            XCTAssertTrue(submit.waitForExistence(timeout: 15),
                          "The application review sheet should expose its explicit submit action.")
            XCTAssertTrue(submit.isEnabled,
                          "The synthetic UGC application should be submittable without external social accounts.")
            submit.tap()
            XCTAssertTrue(receipt.waitForExistence(timeout: 40),
                          "Submitting should produce a confirmed application receipt in Staging.")
        }

        let submittedState = receipt.descendants(matching: .staticText).matching(
            NSPredicate(format: "label CONTAINS[c] %@ OR label CONTAINS[c] %@", "Submitted", "under review")
        ).firstMatch
        let acceptedState = receipt.descendants(matching: .staticText).matching(
            NSPredicate(format: "label ==[c] %@", "Accepted")
        ).firstMatch
        let brandDealMessageExpected = ProcessInfo.processInfo.environment[
            "COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE"
        ] == "YES"
        if brandDealMessageExpected {
            XCTAssertTrue(
                acceptedState.waitForExistence(timeout: 30),
                "Brand-message acceptance requires the Creator application to be accepted; a submitted or pending receipt is not enough."
            )
        }
        if acceptedState.waitForExistence(timeout: 5) {
            XCTAssertTrue(
                receipt.staticTexts["Your application was accepted."].waitForExistence(timeout: 10),
                "An accepted receipt should explain the decision before opening the private deal."
            )
            let openDeals = app.buttons["campaign.application.open-deals"]
            XCTAssertTrue(openDeals.waitForExistence(timeout: 10),
                          "An accepted application should link to the Creator's private Deals workspace.")
            openDeals.tap()

            let acceptedDeal = app.staticTexts[campaignTitle]
            XCTAssertTrue(acceptedDeal.waitForExistence(timeout: 30),
                          "The accepted application should appear as the exact campaign in Creator Deals.")
            let contractStatus = app.buttons.matching(
                NSPredicate(
                    format: "label CONTAINS[c] %@ AND label BEGINSWITH[c] %@",
                    campaignTitle,
                    "Check contract status"
                )
            ).firstMatch
            XCTAssertTrue(contractStatus.waitForExistence(timeout: 15),
                          "The unsigned draft deal should expose its contract-status route.")
            contractStatus.tap()
            XCTAssertTrue(app.buttons["Back to my deals"].waitForExistence(timeout: 20),
                          "The private deal workspace should open from the accepted application.")
            XCTAssertTrue(app.staticTexts[campaignTitle].waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Campaign brief version 2"].waitForExistence(timeout: 15),
                          "The private deal must display the immutable published brief version it accepted.")
            XCTAssertTrue(app.staticTexts["Contract being prepared"].waitForExistence(timeout: 15),
                          "The unsigned Staging deal must remain in contract preparation.")
            verifyAcceptedCreatorDealSnapshotTerms(in: app)
            XCTAssertFalse(app.staticTexts["Completion & payment"].exists,
                           "Payment actions must remain unavailable before a signed agreement and due obligation.")
            verifyBrandDealMessageIfRequested(in: app, campaignTitle: campaignTitle)
            attachScreenshot(of: app, named: "Creator accepted UGC application and private unsigned deal")
            return
        }

        XCTAssertTrue(submittedState.waitForExistence(timeout: 15),
                      "The persisted receipt should show the application is submitted, under review, or accepted.")
        attachScreenshot(of: app, named: "Creator public UGC application receipt in Staging")
    }

    @MainActor
    private func verifyUnsignedCreatorDealPaymentRecords(in app: XCUIApplication) {
        let panel = app.descendants(matching: .any).matching(identifier: "deal.payment.records").firstMatch
        guard panel.waitForExistence(timeout: 15) else {
            attachScreenshot(of: app, named: "Creator Payment records panel unavailable")
            XCTFail("The pinned accepted deal must open the read-only Payment records panel.")
            return
        }
        let refresh = app.buttons["Refresh records"]
        let workspaceScroll = app.scrollViews.firstMatch
        if workspaceScroll.exists {
            for _ in 0..<5 {
                if refresh.isHittable && refresh.frame.maxY + 12 < workspaceScroll.frame.maxY { break }
                workspaceScroll.swipeUp()
            }
        }
        let unsignedMessage = "Payment records appear after both parties sign the agreement."
        let unsignedState = app.staticTexts.matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "deal.payment.records.unsigned", unsignedMessage
        )).firstMatch
        guard unsignedState.waitForExistence(timeout: 25) else {
            attachScreenshot(of: app, named: "Creator unsigned deal Payment records did not load")
            XCTFail("Payment records must read the unsigned state from the server for the pinned accepted deal.")
            return
        }
        XCTAssertEqual(unsignedState.label, unsignedMessage)
        guard refresh.isHittable, refresh.isEnabled else {
            attachScreenshot(of: app, named: "Creator Payment records refresh unavailable")
            XCTFail("The existing unsigned deal must expose a reachable read-only Refresh records action.")
            return
        }
        refresh.tap()
        let refreshed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: refresh
        )
        guard XCTWaiter.wait(for: [refreshed], timeout: 20) == .completed, unsignedState.exists else {
            attachScreenshot(of: app, named: "Creator Payment records refresh did not restore unsigned state")
            XCTFail("Refreshing records should confirm the same unsigned agreement state.")
            return
        }
        XCTAssertFalse(app.staticTexts["Completion & payment"].exists)
        XCTAssertFalse(app.buttons["deal.payment.collect-test"].exists)
        XCTAssertFalse(app.buttons["deal.payment.prepare-test-intent"].exists)
        attachScreenshot(of: app, named: "Creator unsigned deal Payment records after refresh")
    }

    @MainActor
    private func verifyAcceptedCreatorDealSnapshotTerms(in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Flat fee"].waitForExistence(timeout: 10),
                      "The accepted campaign snapshot should show its compensation label.")
        let flatFeeAmount = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "125.00")
        ).firstMatch
        XCTAssertTrue(flatFeeAmount.waitForExistence(timeout: 10),
                      "The accepted UGC snapshot should render its $125.00 USD flat fee.")
        XCTAssertTrue(app.staticTexts["UGC requirements"].waitForExistence(timeout: 10),
                      "The accepted campaign snapshot should decode its UGC detail object.")
        let usageTerms = app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "Staging-only usage")
        ).firstMatch
        XCTAssertTrue(usageTerms.waitForExistence(timeout: 10),
                      "The accepted UGC snapshot should render its pinned usage terms.")
    }

    @MainActor
    private func verifyBrandDealMessageIfRequested(
        in app: XCUIApplication,
        campaignTitle: String
    ) {
        guard ProcessInfo.processInfo.environment["COSIGN_STAGING_QA_EXPECT_BRAND_DEAL_MESSAGE"] == "YES" else {
            return
        }
        let conversation = app.buttons["Open conversation with Cosign QA Studio"]
        XCTAssertTrue(conversation.waitForExistence(timeout: 15),
                      "The accepted QA deal should expose its private conversation to the Creator.")
        conversation.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))
        let conversationCampaign = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS[c] %@", campaignTitle)
        ).firstMatch
        XCTAssertTrue(conversationCampaign.waitForExistence(timeout: 10),
                      "The Creator conversation must remain scoped to the accepted UGC campaign.")
        XCTAssertTrue(
            app.staticTexts["Cosign Staging QA: Brand-to-Creator delivery check"].waitForExistence(timeout: 30),
            "The Brand's accepted-deal message must load from the same private Staging history."
        )
    }

    @MainActor
    func testStagingCreatorProfileEditorVisualCheck() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set the Staging Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The profile visual check must use the Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The confirmed Staging Creator should reach the Desk before profile capture.")
        let editProfile = app.buttons["Edit Creator profile"]
        XCTAssertTrue(editProfile.waitForExistence(timeout: 10))
        editProfile.tap()
        attachScreenshot(of: app, named: "Creator Profile Editor Before Profile Load")

        let signatureTitle = app.staticTexts["Creative signature"]
        XCTAssertTrue(signatureTitle.waitForExistence(timeout: 15),
                      "The Creator profile editor should load its signature choices.")
        let profileScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !signatureTitle.isHittable {
            profileScroll.swipeUp()
        }
        let informative = app.buttons["Creative signature: Informative"]
        for _ in 0..<8 where !informative.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(informative.waitForExistence(timeout: 5),
                      "The Informative signature option should be available.")
        XCTAssertLessThanOrEqual(informative.frame.height, 50,
                                 "The Informative choice should stay on one line in its chip.")
        attachScreenshot(of: app, named: "Staging Creator Creative Signature Chip Layout")

        // Open the bug-report route without submitting anything. Keep it last
        // because the workspace hides native
        // navigation bars and this route currently owns its own page heading.
        let supportSettingsScroll = app.scrollViews.firstMatch
        let accountAndAppHeader = app.staticTexts["creator-profile.account-and-app"]
        for _ in 0..<16 where !accountAndAppHeader.isHittable {
            supportSettingsScroll.swipeUp()
        }
        XCTAssertTrue(accountAndAppHeader.isHittable,
                      "Account and app settings should be reachable in the Creator profile editor.")
        accountAndAppHeader.tap()

        let accountData = app.buttons["creator-profile.account-data"]
        for _ in 0..<12 where !accountData.isHittable {
            supportSettingsScroll.swipeUp()
        }
        let accountSettingsDock = app.buttons["creator-destination-deals"]
        for _ in 0..<8 where accountData.frame.maxY >= accountSettingsDock.frame.minY {
            supportSettingsScroll.swipeUp()
        }
        XCTAssertTrue(accountData.isHittable,
                      "Account & data should be reachable from Creator profile settings.")
        accountData.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10),
                      "The profile settings entry should open the account lifecycle screen.")
        XCTAssertTrue(app.staticTexts["Signed in as"].waitForExistence(timeout: 10),
                      "The account lifecycle route should load the current signed-in identity.")
        let returnToProfile = app.navigationBars.buttons.firstMatch
        XCTAssertTrue(returnToProfile.waitForExistence(timeout: 5))
        returnToProfile.tap()
        XCTAssertTrue(accountAndAppHeader.waitForExistence(timeout: 5),
                      "Returning from Account & data should preserve the profile settings route.")

        let reportIssue = app.buttons["creator-profile.report-issue"]
        let reportIssueDock = app.buttons["creator-destination-deals"]
        for _ in 0..<8 where !reportIssue.isHittable {
            supportSettingsScroll.swipeUp()
        }
        XCTAssertTrue(reportIssue.isHittable,
                      "Report an issue should be available after expanding Account and app.")
        for _ in 0..<8 where reportIssue.frame.maxY >= reportIssueDock.frame.minY {
            supportSettingsScroll.swipeUp()
        }
        XCTAssertLessThan(
            reportIssue.frame.maxY,
            reportIssueDock.frame.minY,
            "The Report an issue row must sit fully above the floating dock before tapping."
        )
        reportIssue.tap()

        let bugReportHeading = app.staticTexts["Report a bug"]
        guard bugReportHeading.waitForExistence(timeout: 10) else {
            XCTFail("Report an issue did not open the Report a bug page.")
            return
        }
        let bugReportDetails = app.descendants(matching: .any)["Bug report details"]
        let supportUnavailable = app.staticTexts["In-app support cases aren’t available yet."]
        XCTAssertTrue(supportUnavailable.waitForExistence(timeout: 10),
                      "The disabled Staging support feature should show its explicit unavailable state.")
        XCTAssertFalse(app.links["Email support"].exists,
                       "Support must not launch outbound email before acceptance.")
        XCTAssertTrue(app.staticTexts[
            "Email and push support are off while setup and acceptance are pending. Your message hasn’t been sent."
        ].exists, "The unavailable state should explain that no message was sent.")
        XCTAssertFalse(bugReportDetails.exists,
                       "The disabled Staging support feature must not expose a submit form.")
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator Bug Report")

    }

    @MainActor
    func testStagingCreatorProfileEditCanSaveAndRestoreCreativeSignature() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set the Staging Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Profile save acceptance must use the synthetic Creator QA account.")
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "Profile save acceptance must never use a personal or Production identity.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45))

        let editProfile = app.buttons["Edit Creator profile"]
        XCTAssertTrue(editProfile.waitForExistence(timeout: 10))
        editProfile.tap()
        let profileScroll = app.scrollViews.firstMatch
        let signatureTitle = app.staticTexts["Creative signature"]
        for _ in 0..<12 where !signatureTitle.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(signatureTitle.isHittable,
                      "The editable Creative signature should be reachable in profile settings.")

        let signatureTraits = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Creative signature:")
        )
        let unselectedTraits = signatureTraits.matching(
            NSPredicate(format: "value == %@", "Not selected")
        )
        for _ in 0..<12 where unselectedTraits.count == 0 {
            profileScroll.swipeUp()
        }
        XCTAssertGreaterThan(unselectedTraits.count, 0,
                             "The published QA profile should have an available signature trait to add.")
        let candidate = unselectedTraits.firstMatch
        for _ in 0..<10 where !candidate.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(candidate.isHittable,
                      "A signature trait should be reachable above the workspace dock.")
        let candidateLabel = candidate.label

        // If an assertion interrupts the edit after its first successful save,
        // return the synthetic public profile to its original trait selection.
        addTeardownBlock {
            let backToDesk = app.buttons["creator-profile.back"]
            if !backToDesk.waitForExistence(timeout: 1) {
                let reopenEditor = app.buttons["Edit Creator profile"]
                if reopenEditor.waitForExistence(timeout: 3) {
                    reopenEditor.tap()
                }
            }
            guard backToDesk.waitForExistence(timeout: 3) else { return }
            let cleanupScroll = app.scrollViews.firstMatch
            let cleanupTrait = app.buttons.matching(
                NSPredicate(format: "label == %@", candidateLabel)
            ).firstMatch
            for _ in 0..<14 where !cleanupTrait.isHittable {
                cleanupScroll.swipeUp()
            }
            guard cleanupTrait.exists,
                  (cleanupTrait.value as? String) == "Selected" else { return }
            cleanupTrait.tap()
            let cleanupSave = app.buttons["creator-profile.save"]
            for _ in 0..<12 where !cleanupSave.isHittable {
                cleanupScroll.swipeUp()
            }
            guard cleanupSave.isHittable else { return }
            cleanupSave.tap()
            let cleanupSaved = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: cleanupSave
            )
            _ = XCTWaiter.wait(for: [cleanupSaved], timeout: 30)
        }

        candidate.tap()
        // XCUITest can retain the chip's prior accessibilityValue through the
        // current SwiftUI transaction; the Save control is the dirty-state
        // signal, and reopening the editor below verifies the server readback.
        let firstSave = app.buttons["creator-profile.save"]
        for _ in 0..<12 where !firstSave.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(firstSave.isHittable,
                      "The profile save action should be reachable after editing a trait.")
        firstSave.tap()
        let firstSaveFinished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: firstSave
        )
        XCTAssertEqual(XCTWaiter.wait(for: [firstSaveFinished], timeout: 30), .completed,
                       "A successful save should clear the unsaved profile action.")

        let backToDesk = app.buttons["creator-profile.back"]
        for _ in 0..<12 where !backToDesk.isHittable {
            profileScroll.swipeDown()
        }
        XCTAssertTrue(backToDesk.isHittable)
        backToDesk.tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))
        XCTAssertTrue(editProfile.waitForExistence(timeout: 5))
        editProfile.tap()

        let persistedTrait = app.buttons.matching(
            NSPredicate(format: "label == %@", candidateLabel)
        ).firstMatch
        for _ in 0..<14 where !persistedTrait.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(persistedTrait.waitForExistence(timeout: 10))
        XCTAssertEqual(persistedTrait.value as? String, "Selected",
                       "Reopening the editor should read the saved trait from Staging.")

        persistedTrait.tap()
        let restoreSave = app.buttons["creator-profile.save"]
        for _ in 0..<12 where !restoreSave.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(restoreSave.isHittable)
        restoreSave.tap()
        let restoreFinished = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: restoreSave
        )
        XCTAssertEqual(XCTWaiter.wait(for: [restoreFinished], timeout: 30), .completed,
                       "Restoring the original trait should save successfully.")

        for _ in 0..<12 where !backToDesk.isHittable {
            profileScroll.swipeDown()
        }
        XCTAssertTrue(backToDesk.isHittable)
        backToDesk.tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 10))
        editProfile.tap()
        let restoredTrait = app.buttons.matching(
            NSPredicate(format: "label == %@", candidateLabel)
        ).firstMatch
        for _ in 0..<14 where !restoredTrait.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(restoredTrait.waitForExistence(timeout: 10))
        XCTAssertEqual(restoredTrait.value as? String, "Not selected",
                       "The QA profile should return to its original saved trait selection.")
    }

    @MainActor
    func testStagingCreatorCanPreviewPublishedProfileWithoutEditing() throws {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set the Staging Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "The public-profile check must use the Creator QA account.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"]
        app.launch()

        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)

        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()

        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The confirmed Staging Creator should reach Desk before opening Profile.")
        let editProfile = app.buttons["Edit Creator profile"]
        XCTAssertTrue(editProfile.waitForExistence(timeout: 10))
        editProfile.tap()

        let preview = app.buttons["Preview public profile"]
        let profileScroll = app.scrollViews.firstMatch
        for _ in 0..<14 where !preview.isHittable {
            profileScroll.swipeUp()
        }
        XCTAssertTrue(preview.waitForExistence(timeout: 15),
                      "The saved Creator profile should offer a read-only public preview.")
        XCTAssertTrue(preview.isEnabled,
                      "The public preview should be available for a completed, saved profile.")
        preview.tap()

        let publicProfileKind = app.descendants(matching: .any).matching(
            NSPredicate(format: "label ==[c] %@", "Public Creator profile")
        ).firstMatch
        guard publicProfileKind.waitForExistence(timeout: 25) else {
            let visibleLabels = app.descendants(matching: .any).allElementsBoundByIndex
                .filter(\.exists)
                .map { "\($0.elementType.rawValue): \($0.label)" }
                .joined(separator: " | ")
            XCTFail("The public route should load the published Creator identity. Visible elements: \(visibleLabels)")
            return
        }
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].exists,
                      "The public page should show the published display name.")
        let publicHandle = app.staticTexts.matching(
            NSPredicate(format: "label BEGINSWITH %@", "@")
        ).firstMatch
        XCTAssertTrue(publicHandle.exists,
                      "The public page should show the published handle.")
        let sharePublicProfile = app.buttons["profile.share-link"]
        XCTAssertTrue(sharePublicProfile.waitForExistence(timeout: 5),
                      "The published-profile route should expose its accessible Share action.")
        XCTAssertTrue(sharePublicProfile.isHittable,
                      "The Share action should remain available in the public-profile header.")
    }

    @MainActor
    private func waitForCreatorFriendList(
        _ app: XCUIApplication, emptyHeading: String, profileLink: XCUIElement
    ) -> Bool? {
        // Empty-state cards combine their title and supporting copy into one
        // accessibility element, so match the visible title prefix.
        let emptyState = app.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", emptyHeading)
        ).firstMatch
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            if profileLink.exists { return true }
            if emptyState.exists { return false }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return nil
    }

    @MainActor
    private func waitForCircleDirectory(_ app: XCUIApplication) -> Bool {
        let expectedStates: [XCUIElement] = [
            app.staticTexts.matching(
                NSPredicate(format: "label BEGINSWITH %@", "No circles to show yet.")
            ).firstMatch,
            app.staticTexts.matching(
                NSPredicate(format: "label CONTAINS[c] %@", "Circle access and invitations could not load.")
            ).firstMatch,
            app.buttons["Open Circle"],
            app.buttons["Join Circle"],
            app.buttons["Accept invitation"],
        ]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if expectedStates.contains(where: \.exists) { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    @MainActor
    private func captureCreatorDestination(_ app: XCUIApplication, name: String, heading: String) -> Bool {
        let destination = app.buttons["creator-destination-\(name.lowercased())"]
        guard destination.waitForExistence(timeout: 5), destination.isHittable else {
            XCTFail("Missing or unavailable \(name) destination.")
            return false
        }
        destination.tap()
        let pageHeading = app.descendants(matching: .any)[heading]
        guard pageHeading.waitForExistence(timeout: 15) else {
            let visibleLabels = app.descendants(matching: .any).allElementsBoundByIndex
                .filter(\.exists)
                .map { "\($0.elementType.rawValue): \($0.identifier) — \($0.label)" }
                .filter { !$0.hasSuffix(" — ") }
                .joined(separator: " | ")
            XCTFail("\(name) did not open. Visible state: \(visibleLabels)")
            if app.exists { attachScreenshot(of: app, named: "Failed Creator \(name) Route") }
            return false
        }
        if name == "Board" {
            let campaignCard = app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "creator-board.campaign-")
            ).firstMatch
            guard campaignCard.waitForExistence(timeout: 20) else {
                XCTFail("The Creator Board opened but the known Staging campaign never finished loading.")
                if app.exists { attachScreenshot(of: app, named: "Failed Creator Board Load") }
                return false
            }
            XCTAssertFalse(
                app.descendants(matching: .any)["creator-board.loading"].exists,
                "Capture the Board after its real campaign state replaces the loading skeleton."
            )
        }
        if name == "Deals" {
            // QA deal ownership changes between isolated Staging fixtures;
            // assert the stage action without assuming a particular Brand name.
            let existingStagingDeal = app.buttons.matching(
                NSPredicate(format: "label BEGINSWITH %@", "Check contract status for ")
            ).firstMatch
            guard existingStagingDeal.waitForExistence(timeout: 15) else {
                XCTFail("Deals opened, but the known Staging QA deal did not finish loading.")
                if app.exists { attachScreenshot(of: app, named: "Failed Creator Deals Load") }
                return false
            }
        }
        Thread.sleep(forTimeInterval: 0.8)
        attachScreenshot(of: app, named: "Staging Creator \(name)")
        return true
    }

    @MainActor
    private func attachScreenshot(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func attachAccessibilityTree(of app: XCUIApplication, named name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func dismissSystemSavePasswordPromptIfPresent(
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
                // On some Simulator builds the sheet omits its buttons from
                // accessibility. The left dismissal control is “Not Now”;
                // never tap the Save control on the right.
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

    @MainActor
    private func signInFriendDeliveryCreator(
        _ email: String, password: String, in app: XCUIApplication, launch: Bool
    ) {
        if launch {
            app.launchArguments = ["-cosign.resetIntroForUITests"]
            app.launch()
            XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
            app.buttons["Continue"].tap()
        } else {
            XCTAssertTrue(app.staticTexts.matching(
                identifier: "authScreenTitle"
            ).firstMatch.waitForExistence(timeout: 10))
        }
        continueWithEmailWhenNeeded(in: app)
        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(password)
        app.buttons["Sign in"].tap()
        let creatorDesk = app.staticTexts["Creator Desk"]
        let realtimeDesk = app.staticTexts["Cosign QA Realtime"]
        let requesterDesk = app.staticTexts["Cosign QA Creator"]
        let accountState = app.staticTexts.matching(
            NSPredicate(format: "label IN %@", [
                "Experience", "Choose your role", "Public profile", "Your profile"
            ])
        ).firstMatch
        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline
            && !creatorDesk.exists && !realtimeDesk.exists
            && !requesterDesk.exists && !accountState.exists {
            Thread.sleep(forTimeInterval: 0.2)
        }
        let appPasswordPrompt = app.buttons["Not Now"]
        if appPasswordPrompt.waitForExistence(timeout: 2) { appPasswordPrompt.tap() }
    }

    @MainActor
    private func signOutFriendDeliveryCreator(in app: XCUIApplication) {
        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 10),
                      "The synthetic Creator should expose the Office route before signing out.")
        if office.isHittable { office.tap() }
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 15))
        let accountData = app.buttons["creator-office.account-data"]
        XCTAssertTrue(accountData.waitForExistence(timeout: 10))
        let officeScroll = app.scrollViews.firstMatch
        for _ in 0..<12 where !accountData.isHittable { officeScroll.swipeUp() }
        XCTAssertTrue(accountData.isHittable)
        accountData.tap()
        XCTAssertTrue(app.navigationBars["Account and data"].waitForExistence(timeout: 10))
        let signOut = app.buttons.matching(
            NSPredicate(format: "label == %@", "Sign out")
        ).firstMatch
        let scroll = app.scrollViews.firstMatch
        for _ in 0..<10 where !signOut.isHittable { scroll.swipeUp() }
        XCTAssertTrue(signOut.isHittable)
        signOut.tap()
        XCTAssertTrue(app.staticTexts.matching(
            NSPredicate(format: "label CONTAINS %@", "Changes not yet saved on this screen may be lost.")
        ).firstMatch.waitForExistence(timeout: 5))
        let signOutActions = app.buttons.matching(
            NSPredicate(format: "label == %@", "Sign out")
        ).allElementsBoundByIndex
        guard let confirm = signOutActions.last(where: \.isHittable) else {
            XCTFail("The sign-out confirmation should be visible for the synthetic Creator.")
            return
        }
        confirm.tap()
        XCTAssertTrue(app.staticTexts.matching(
            identifier: "authScreenTitle"
        ).firstMatch.waitForExistence(timeout: 15),
                      "Signing out must clear the prior Creator before signing into the other fixture.")
    }

    private func stagingFriendDeliveryCredentials() -> (
        requesterEmail: String, requesterPassword: String,
        recipientEmail: String, recipientPassword: String
    )? {
        let process = ProcessInfo.processInfo
        guard let path = process.environment["COSIGN_QA_FRIEND_CREDENTIALS_FILE"],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int,
              permissions & 0o077 == 0,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let decoded = try? JSONDecoder().decode(StagingQAFriendDeliveryCredentialsFile.self, from: data),
              !decoded.requesterPassword.isEmpty, !decoded.recipientPassword.isEmpty,
              stagingQAEmail(decoded.requesterEmail, matches: "creator"),
              stagingQAEmail(decoded.recipientEmail, matches: "creator-realtime-recipient"),
              decoded.requesterEmail.lowercased() != decoded.recipientEmail.lowercased() else {
            return nil
        }
        return (
            decoded.requesterEmail, decoded.requesterPassword,
            decoded.recipientEmail, decoded.recipientPassword
        )
    }

    @MainActor
    private func openStagingCreatorAnalyticsSettings(additionalLaunchArguments: [String] = []) throws -> (
        app: XCUIApplication,
        navigation: XCUIElement,
        consent: XCUIElement,
        save: XCUIElement,
        preferenceScroll: XCUIElement,
        originalConsent: Bool
    ) {
        guard let credentials = stagingQACredentials(account: "creator") else {
            throw XCTSkip("Set staging-only Creator QA credentials to run this check.")
        }
        XCTAssertTrue(credentials.email.lowercased().hasPrefix("creator.qa."),
                      "Analytics acceptance must use the synthetic Creator QA account.")
        XCTAssertTrue(credentials.email.lowercased().hasSuffix("@example.test"),
                      "Analytics acceptance must never use a personal or Production identity.")

        let app = XCUIApplication()
        app.launchArguments = ["-cosign.resetIntroForUITests"] + additionalLaunchArguments
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 10))
        app.buttons["Continue"].tap()
        continueWithEmailWhenNeeded(in: app)

        let emailField = app.textFields["Email address"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["Password"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["Sign in"].tap()
        XCTAssertTrue(app.staticTexts["Cosign QA Creator"].waitForExistence(timeout: 45),
                      "The synthetic Creator should reach Desk before analytics settings open.")
        let appPasswordPrompt = app.buttons["Not Now"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let springboardPasswordPrompt = springboard.buttons["Not Now"]
        // The first iOS save-password sheet can arrive well after the Desk
        // becomes visible. Keep polling before touching Office controls.
        let passwordPromptDeadline = Date().addingTimeInterval(60)
        var passwordPromptFound = false
        while Date() < passwordPromptDeadline {
            if springboardPasswordPrompt.exists {
                springboardPasswordPrompt.tap()
                passwordPromptFound = true
                break
            }
            if appPasswordPrompt.exists {
                appPasswordPrompt.tap()
                passwordPromptFound = true
                break
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        if passwordPromptFound {
            let springboardPromptDismissed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: springboardPasswordPrompt
            )
            let springboardDismissal = XCTWaiter.wait(
                for: [springboardPromptDismissed], timeout: 5
            )
            if springboardDismissal != .completed && appPasswordPrompt.exists {
                appPasswordPrompt.tap()
            }
            let appPromptDismissed = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false"),
                object: appPasswordPrompt
            )
            XCTAssertEqual(
                XCTWaiter.wait(for: [appPromptDismissed], timeout: 10),
                .completed,
                "Dismiss the iOS password-save sheet before opening Usage analytics."
            )
            XCTAssertFalse(springboardPasswordPrompt.exists,
                           "The system password-save sheet should be closed before opening Usage analytics.")
        }

        let office = app.buttons["creator-destination-office"]
        XCTAssertTrue(office.waitForExistence(timeout: 15) && office.isHittable)
        office.tap()
        XCTAssertTrue(waitForWorkspaceRoute("Office", in: app, timeout: 20))
        let analyticsEntry = app.buttons["creator-usage-analytics-entry"]
        let officeScroll = app.scrollViews.firstMatch
        let dockDeals = app.buttons["creator-destination-deals"]
        for _ in 0..<16 where !analyticsEntry.isHittable
            || analyticsEntry.frame.maxY >= dockDeals.frame.minY {
            officeScroll.swipeUp()
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(analyticsEntry.waitForExistence(timeout: 10) && analyticsEntry.isHittable)
        for _ in 0..<5 where analyticsEntry.frame.maxY >= dockDeals.frame.minY {
            officeScroll.swipeUp()
        }
        analyticsEntry.tap()
        let navigation = app.navigationBars["Usage analytics"]
        XCTAssertTrue(navigation.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Limited workspace activity"].waitForExistence(timeout: 20),
                      "The saved Staging preference must load before analytics events are emitted.")

        let consent = app.descendants(matching: .any)["product-analytics-consent"]
        let save = app.buttons["product-analytics-save"]
        let preferenceScroll = app.scrollViews.firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout: 10))
        let originalConsent = try XCTUnwrap(
            stagingCreatorAnalyticsConsentValue(consent),
            "The saved analytics preference must expose a readable consent value."
        )
        return (app, navigation, consent, save, preferenceScroll, originalConsent)
    }

    @MainActor
    private func stagingCreatorAnalyticsConsentValue(_ consent: XCUIElement) -> Bool? {
        guard let value = (consent.value as? String)?.lowercased() else { return nil }
        if ["1", "on", "true"].contains(value) { return true }
        if ["0", "off", "false"].contains(value) { return false }
        return nil
    }

    @MainActor
    private func saveStagingCreatorAnalyticsConsent(
        _ value: Bool,
        settings: (
            app: XCUIApplication,
            navigation: XCUIElement,
            consent: XCUIElement,
            save: XCUIElement,
            preferenceScroll: XCUIElement,
            originalConsent: Bool
        )
    ) -> Bool {
        guard stagingCreatorAnalyticsConsentValue(settings.consent) != nil else { return false }
        if stagingCreatorAnalyticsConsentValue(settings.consent) != value {
            settings.consent.tap()
        }
        let toggleDeadline = Date().addingTimeInterval(10)
        while Date() < toggleDeadline
            && stagingCreatorAnalyticsConsentValue(settings.consent) != value {
            Thread.sleep(forTimeInterval: 0.2)
        }
        guard stagingCreatorAnalyticsConsentValue(settings.consent) == value else { return false }

        let dock = settings.app.buttons["creator-destination-office"]
        for _ in 0..<16 where !settings.save.isHittable
            || settings.save.frame.maxY >= dock.frame.minY {
            settings.preferenceScroll.swipeUp()
        }
        guard settings.save.waitForExistence(timeout: 10)
            && settings.save.isHittable && settings.save.isEnabled
            && settings.save.frame.maxY < dock.frame.minY else { return false }
        settings.save.tap()
        let confirmation = settings.app.staticTexts[
            value
                ? "Usage analytics is on. You can turn it off here at any time."
                : "Usage analytics is off, and events stored for your account were removed."
        ]
        let saveDeadline = Date().addingTimeInterval(20)
        while Date() < saveDeadline
            && (stagingCreatorAnalyticsConsentValue(settings.consent) != value
                || settings.save.isEnabled || !confirmation.exists) {
            Thread.sleep(forTimeInterval: 0.2)
        }
        return stagingCreatorAnalyticsConsentValue(settings.consent) == value
            && !settings.save.isEnabled && confirmation.exists
    }

    @MainActor
    private func continueWithEmailWhenNeeded(in app: XCUIApplication) {
        let emailField = app.textFields["authEmailField"]
        if emailField.waitForExistence(timeout: 5) { return }
        let emailChoice = app.buttons["authContinueWithEmailButton"]
        guard emailChoice.waitForExistence(timeout: 10) else {
            attachScreenshot(of: app, named: "Email sign-in choice did not appear")
            XCTFail("Email entry or Continue with email should appear after onboarding. Visible labels: "
                        + app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
                        + "\nUI tree: \(app.debugDescription)")
            return
        }
        XCTAssertTrue(emailChoice.isEnabled,
                      "Continue with email should stay enabled when account access is configured.")
        XCTAssertTrue(emailChoice.isHittable,
                      "Continue with email should have a tappable control in the signed-out viewport.")
        emailChoice.tap()
        let emailFormOpened = emailField.waitForExistence(timeout: 10)
        if !emailFormOpened {
            attachScreenshot(of: app, named: "Email form did not open after Continue with email")
            let visibleFields = app.textFields.allElementsBoundByIndex
                .map { "\($0.identifier)=\($0.label)" }
                .joined(separator: " | ")
            let visibleButtons = app.buttons.allElementsBoundByIndex
                .map { "\($0.identifier)=\($0.label)" }
                .suffix(24)
                .joined(separator: " | ")
            XCTFail("Choosing email sign-in should reveal the email field. Text fields: \(visibleFields). "
                        + "Buttons: \(visibleButtons). Enabled: \(emailChoice.isEnabled), "
                        + "hittable: \(emailChoice.isHittable), frame: \(emailChoice.frame). "
                        + "UI tree: \(app.debugDescription)")
        }
        XCTAssertTrue(emailFormOpened,
                      "Choosing email sign-in should reveal the email field.")
    }

    private func stagingQACredentials(account: String? = nil) -> (email: String, password: String)? {
        if ["creator-realtime-recipient", "creator-realtime-setup"].contains(account ?? ""),
           let credentials = credentialsFromRealtimeRecipientFixture(),
           stagingQAEmail(credentials.email, matches: "creator-realtime-recipient") {
            return credentials
        }

        let process = ProcessInfo.processInfo

        // Prefer an ephemeral, permission-restricted file when the runner can’t
        // deliver TestAction environment variables to the XCTest process. Only
        // its path is passed through the scheme; credentials stay out of argv.
        let filePrefix = "--cosign-qa-credentials-file="
        let argumentPath = process.arguments.first(where: { $0.hasPrefix(filePrefix) })
            .map { String($0.dropFirst(filePrefix.count)) }
        if let path = process.environment["COSIGN_QA_CREDENTIALS_FILE"] ?? argumentPath {
            if let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
               let decoded = try? JSONDecoder().decode(StagingQACredentialsFile.self, from: data),
               !decoded.email.isEmpty, !decoded.password.isEmpty,
               stagingQAEmail(decoded.email, matches: account) {
                return (decoded.email, decoded.password)
            }
        }

        let email = process.environment["COSIGN_QA_EMAIL"]
            ?? process.arguments.first(where: { $0.hasPrefix("--cosign-qa-email=") })
                .map { String($0.dropFirst("--cosign-qa-email=".count)) }
        let password = process.environment["COSIGN_QA_PASSWORD"]
            ?? process.arguments.first(where: { $0.hasPrefix("--cosign-qa-password=") })
                .map { String($0.dropFirst("--cosign-qa-password=".count)) }
        if let email, let password, !email.isEmpty, !password.isEmpty,
           stagingQAEmail(email, matches: account) {
            return (email, password)
        }
        return credentialsFromLocalStagingEnvironment(account: account)
    }

    private func credentialsFromRealtimeRecipientFixture() -> (email: String, password: String)? {
        let sourceURL = URL(fileURLWithPath: #filePath)
        let repositoryURL = (0..<4).reduce(sourceURL) { url, _ in
            url.deletingLastPathComponent()
        }
        let fixtureURL = repositoryURL
            .appendingPathComponent(".qa-local", isDirectory: true)
            .appendingPathComponent("cosign-realtime-qa.json", isDirectory: false)

        guard let attributes = try? FileManager.default.attributesOfItem(atPath: fixtureURL.path),
              let permissions = attributes[.posixPermissions] as? Int,
              permissions & 0o077 == 0,
              let data = try? Data(contentsOf: fixtureURL),
              let decoded = try? JSONDecoder().decode(StagingQACredentialsFile.self, from: data),
              !decoded.email.isEmpty, !decoded.password.isEmpty else {
            return nil
        }
        return (decoded.email, decoded.password)
    }

    private func stagingQAEmail(_ email: String, matches account: String?) -> Bool {
        let normalized = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch account {
        case "creator", "creator-referral", "creator-friend-delivery":
            return normalized.hasPrefix("creator.qa.") && normalized.hasSuffix("@example.test")
        case "creator-realtime-recipient", "creator-realtime-setup":
            return normalized == "creator.realtime.qa@example.test"
        case "creator-clear-deletion":
            let parts = normalized.split(separator: "@", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[1] == "example.test" else { return false }
            let localPart = String(parts[0])
            return localPart.contains("clear") && localPart.contains("delet")
        default:
            return true
        }
    }

    private func credentialsFromLocalStagingEnvironment(account: String? = nil) -> (email: String, password: String)? {
        let sourceURL = URL(fileURLWithPath: #filePath)
        let sourceRepositoryURL = (0..<4).reduce(sourceURL) { url, _ in
            url.deletingLastPathComponent()
        }
        let workingRepositoryURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let environmentURLs = [sourceRepositoryURL, workingRepositoryURL].map {
            $0.appendingPathComponent("web", isDirectory: true)
                .appendingPathComponent(".env.development.local")
        }

        let emailVariable: String
        let passwordVariable: String
        switch account {
        case "creator", "creator-referral":
            emailVariable = "COSIGN_STAGING_CREATOR_QA_EMAIL"
            passwordVariable = "COSIGN_STAGING_CREATOR_QA_PASSWORD"
        case "creator-clear-deletion":
            emailVariable = "COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_EMAIL"
            passwordVariable = "COSIGN_STAGING_CREATOR_CLEAR_DELETION_QA_PASSWORD"
        default:
            emailVariable = "COSIGN_STAGING_QA_EMAIL"
            passwordVariable = "COSIGN_STAGING_QA_PASSWORD"
        }
        let required = [
            "NEXT_PUBLIC_SUPABASE_URL",
            emailVariable,
            passwordVariable,
        ]
        for environmentURL in environmentURLs {
            guard let contents = try? String(contentsOf: environmentURL, encoding: .utf8) else {
                continue
            }

            var values: [String: String] = [:]
            var hasDuplicate = false
            for rawLine in contents.split(whereSeparator: { $0.isNewline }) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("#"), let equals = line.firstIndex(of: "=") else {
                    continue
                }
                let name = String(line[..<equals]).trimmingCharacters(in: .whitespaces)
                guard required.contains(name) else { continue }
                guard values[name] == nil else {
                    hasDuplicate = true
                    continue
                }
                var value = String(line[line.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
                if value.count >= 2, let first = value.first, (first == "'" || first == "\""), value.last == first {
                    value.removeFirst()
                    value.removeLast()
                } else if let comment = value.range(of: " #") {
                    value = String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces)
                }
                values[name] = value
            }

            guard !hasDuplicate,
                  values["NEXT_PUBLIC_SUPABASE_URL"] == "https://uezrfdruqotvwzlzglqi.supabase.co",
                  let email = values[emailVariable], stagingQAEmail(email, matches: account),
                  let password = values[passwordVariable], !password.isEmpty else {
                continue
            }
            return (email, password)
        }
        return nil
    }
}

private struct StagingQACredentialsFile: Decodable, Sendable {
    let email: String
    let password: String
    let deletionPublishableKey: String?
}

private final class StagingDeletionRequestIDBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: UUID?

    func set(_ requestID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        value = requestID
    }

    func get() -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private struct StagingDeletionSession: Sendable {
    struct Snapshot: Decodable {
        struct Request: Decodable {
            let request_id: UUID
            let status: String
            let scheduled_at: String?
            let cancellation_deadline_at: String?
        }

        struct PolicyCheck: Decodable {
            let gate: String
        }

        let request: Request?
        let deletion_execution_enabled: Bool
        let policy_approved: Bool
        let outstanding_checks: [PolicyCheck]

        var erasureIsLocked: Bool {
            !deletion_execution_enabled && !policy_approved &&
                outstanding_checks.contains { $0.gate == "deletion_cancellation_duration" }
        }
    }

    private struct Authentication: Decodable {
        struct Account: Decodable { let email: String }
        let access_token: String
        let user: Account
    }

    private enum FixtureError: Error {
        case invalidConfiguration
        case wrongAccount
        case unexpectedResponse(Int)
    }

    private let publishableKey: String
    private let accessToken: String

    static func signIn(_ credentials: StagingQACredentialsFile) async throws -> Self {
        guard credentials.email.lowercased().hasSuffix("@example.test"),
              let key = credentials.deletionPublishableKey, key.hasPrefix("sb_publishable_") else {
            throw FixtureError.invalidConfiguration
        }
        let response: Authentication = try await post(
            "/auth/v1/token?grant_type=password", key: key,
            body: ["email": credentials.email, "password": credentials.password]
        )
        guard response.user.email.caseInsensitiveCompare(credentials.email) == .orderedSame else {
            throw FixtureError.wrongAccount
        }
        return Self(publishableKey: key, accessToken: response.access_token)
    }

    func readStatus() async throws -> Snapshot {
        try await Self.post("/rest/v1/rpc/get_my_account_deletion_status",
                            key: publishableKey, token: accessToken, body: [:])
    }

    func request(_ id: UUID) async throws -> Snapshot {
        try await Self.post("/rest/v1/rpc/request_my_account_deletion",
                            key: publishableKey, token: accessToken, body: ["p_request_id": id.uuidString])
    }

    func cancel(_ id: UUID) async throws -> Snapshot {
        try await Self.post("/rest/v1/rpc/cancel_my_account_deletion",
                            key: publishableKey, token: accessToken, body: ["p_request_id": id.uuidString])
    }

    private static func post<Response: Decodable>(
        _ path: String, key: String, token: String? = nil, body: [String: String]
    ) async throws -> Response {
        let url = URL(string: "https://uezrfdruqotvwzlzglqi.supabase.co" + path)!
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(body)
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await URLSession.shared.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(statusCode) else { throw FixtureError.unexpectedResponse(statusCode) }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

private struct StagingQAFriendDeliveryCredentialsFile: Decodable {
    let requesterEmail: String
    let requesterPassword: String
    let recipientEmail: String
    let recipientPassword: String

    enum CodingKeys: String, CodingKey {
        case requesterEmail = "requester_email"
        case requesterPassword = "requester_password"
        case recipientEmail = "recipient_email"
        case recipientPassword = "recipient_password"
    }
}

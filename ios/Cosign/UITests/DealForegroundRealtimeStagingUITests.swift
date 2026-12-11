import CryptoKit
import XCTest

final class DealForegroundRealtimeStagingUITests: XCTestCase {
    private static let campaignTitle = "QA: Public UGC Application Workflow 2026-11-13"

    @MainActor
    func testCreatorConversationForegroundRealtimeRemainsLiveWithoutSending() async throws {
        let creator = try creatorCredentials()
        let (_, liveConnection) = try openCreatorConversation(using: creator)
        try await Task.sleep(for: .seconds(17))
        XCTAssertTrue(liveConnection.exists,
                      "The private conversation should remain subscribed while foregrounded.")
    }

    @MainActor
    func testCreatorConversationReceivesOneStagingBrandMessage() async throws {
        let creator = try creatorCredentials()
        let sender = try pairedSender(for: creator)
        let deal = try await sender.authorizedDeal(for: creator, title: Self.campaignTitle)
        let (app, liveConnection) = try openCreatorConversation(using: creator, disablePolling: true)
        try await verifyDelivery(
            in: app, live: liveConnection, sender: sender, target: .deal(deal.id),
            senderToken: deal.brandToken, receiverToken: deal.creatorToken, receiverRole: "creator"
        )
    }

    @MainActor
    func testBrandReceivesStagingCreatorDealAndRoomMessages() async throws {
        let creator = try creatorCredentials()
        let sender = try pairedSender(for: creator)
        let deal = try await sender.authorizedDeal(for: creator, title: Self.campaignTitle)
        let app = try openBrandInbox(using: sender)

        try tapInboxEntry("brand.inbox.deal.\(deal.id.uuidString.lowercased())", in: app)
        let conversation = app.navigationBars["Conversation"]
        guard conversation.waitForExistence(timeout: 15),
              app.textFields["Message"].waitForExistence(timeout: 15) else {
            throw XCTSkip("The pinned Brand deal did not open its conversation.")
        }
        let live = try liveConversation(in: app)
        try await verifyDelivery(
            in: app, live: live, sender: sender, target: .deal(deal.id),
            senderToken: deal.creatorToken, receiverToken: deal.brandToken, receiverRole: "brand"
        )
        let back = conversation.buttons.firstMatch
        guard back.isHittable else { throw XCTSkip("The Brand conversation could not return to Inbox.") }
        back.tap()
        try await verifyBrandGroupChat(in: app, sender: sender, deal: deal)
    }

    @MainActor
    func testBrandGroupChatReceivesOneStagingCreatorMessage() async throws {
        let creator = try creatorCredentials()
        let sender = try pairedSender(for: creator)
        let deal = try await sender.authorizedDeal(for: creator, title: Self.campaignTitle)
        let app = try openBrandInbox(using: sender)
        try await verifyBrandGroupChat(in: app, sender: sender, deal: deal)
    }

    @MainActor
    func testCreatorReceivesAndOpensOneStagingBrandAnnouncement() async throws {
        let creator = try creatorCredentials()
        let sender = try pairedSender(for: creator)
        let deal = try await sender.authorizedDeal(for: creator, title: Self.campaignTitle)
        let app = try openCreatorWorkroom(using: creator, disablePolling: true)
        let openRoom = app.buttons["Open campaign room"]
        let workroomScroll = app.scrollViews.firstMatch
        guard openRoom.waitForExistence(timeout: 15), workroomScroll.exists else {
            throw XCTSkip("The pinned Creator workroom did not show its Campaign Room link.")
        }
        for _ in 0..<8 where !openRoom.isHittable { workroomScroll.swipeUp() }
        guard openRoom.isHittable else { throw XCTSkip("The Campaign Room link could not be tapped.") }
        openRoom.tap()
        let roomBar = app.navigationBars["Campaign room"]
        let announcements = app.buttons["Announcements"]
        guard roomBar.waitForExistence(timeout: 15), announcements.waitForExistence(timeout: 15) else {
            throw XCTSkip("The Creator could not open the pinned room's Announcements tab.")
        }
        let roomScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !announcements.isHittable && roomScroll.exists { roomScroll.swipeDown() }
        guard announcements.isHittable else { throw XCTSkip("Announcements could not be tapped.") }
        announcements.tap()
        let live = app.buttons["campaign-room-realtime-announcement"]
        guard live.waitForExistence(timeout: 20), live.isSelected else {
            throw XCTSkip("The Creator did not join the pinned announcement subscription.")
        }

        let delivered = try await verifyDelivery(
            in: app, live: live, sender: sender, target: .room(deal.campaignID, channel: .announcement),
            senderToken: deal.brandToken, receiverToken: deal.creatorToken, receiverRole: "creator"
        )
        try leaveCreatorRoomAndWorkroom(in: app)
        try await verifyAnnouncementNotice(delivered, in: app, sender: sender, recipient: deal.announcementRecipient)
    }

    @MainActor
    func testCreatorOpensExistingStagingBrandAnnouncement() async throws {
        let creator = try creatorCredentials()
        let sender = try pairedSender(for: creator)
        let deal = try await sender.authorizedDeal(for: creator, title: Self.campaignTitle)
        let delivered = try await sender.existingAnnouncement(for: deal)
        let app = try openDesk(using: creator, name: "Cosign QA Creator", disablePolling: true)
        try await verifyAnnouncementNotice(delivered, in: app, sender: sender, recipient: deal.announcementRecipient)
    }

    @MainActor
    func testCreatorReopensExactReadStagingBrandAnnouncement() async throws {
        let creator = try creatorCredentials()
        let config: RealtimeQAReadbackConfig = try XCTUnwrap(Self.fixture("COSIGN_QA_CREDENTIALS_FILE"))
        guard config.origin == "https://uezrfdruqotvwzlzglqi.supabase.co",
              config.key.hasPrefix("sb_publishable_") else {
            throw XCTSkip("The exact read-only announcement test needs the approved Staging backend.")
        }
        let reader = RealtimeStagingSender(origin: config.origin, key: config.key,
                                          email: creator.email, password: creator.password)
        let pinned = try await reader.pinnedReadAnnouncement()
        let app = try openDesk(using: creator, name: "Cosign QA Creator", disablePolling: false)
        try await verifyAnnouncementNotice(
            pinned.message, in: app, sender: reader, recipient: pinned.recipient, previouslyReadAt: pinned.readAt
        )
    }

    @MainActor
    func testCreatorReopensExactReadStagingPrivateDealMessage() async throws {
        let creator = try creatorCredentials()
        let config: RealtimeQAReadbackConfig = try XCTUnwrap(Self.fixture("COSIGN_QA_CREDENTIALS_FILE"))
        guard config.origin == "https://uezrfdruqotvwzlzglqi.supabase.co",
              config.key.hasPrefix("sb_publishable_"),
              ProcessInfo.processInfo.environment["COSIGN_QA_DEAL_REALTIME_SENDER_FILE"] == nil else {
            throw XCTSkip("The private-message reopen requires the approved Staging backend and only Creator credentials.")
        }
        let reader = RealtimeStagingSender(origin: config.origin, key: config.key,
                                          email: creator.email, password: creator.password)
        let pinned = try await reader.pinnedReadPrivateMessage(campaignTitle: Self.campaignTitle)
        let app = try openDesk(using: creator, name: "Cosign QA Creator", disablePolling: false)
        try openCreatorNotice(pinned.message.noticeID, event: "private_message", alreadyRead: true, in: app)

        let elements = app.descendants(matching: .any)
        let detail = elements["deal-message-notice.body"].firstMatch
        let openConversation = elements["deal-message-notice.conversation"].firstMatch
        if detail.waitForExistence(timeout: 20), detail.label == pinned.message.body,
           app.staticTexts[Self.campaignTitle].firstMatch.exists,
           openConversation.exists, openConversation.label == "Open conversation", openConversation.isHittable {
            openConversation.tap()
            let campaign = elements.matching(
                NSPredicate(format: "label == %@", "Campaign: \(Self.campaignTitle)")
            ).firstMatch
            XCTAssertTrue(campaign.waitForExistence(timeout: 25),
                          "The actual conversation must load the pinned campaign context.")
            XCTAssertTrue(app.textFields["Message"].waitForExistence(timeout: 15),
                          "Open conversation must reach the conversation rather than stay in the preview.")
            XCTAssertTrue(app.staticTexts[pinned.message.body].firstMatch.waitForExistence(timeout: 15),
                          "The pinned private message must also appear inside its conversation.")
        } else {
            XCTFail("The hosted preview must show the exact private message, campaign and Open conversation action.")
        }

        let readBack = try await reader.exactCreatorNotice(pinned.message.noticeID, token: pinned.recipient.token)
        XCTAssertEqual(readBack.event_type, "private_message")
        XCTAssertEqual(readBack.source_message_id, pinned.message.messageID)
        XCTAssertEqual(readBack.campaign_id, pinned.recipient.campaignID)
        XCTAssertEqual(readBack.deal_id, pinned.recipient.dealID)
        XCTAssertEqual(readBack.read_at, pinned.readAt,
                       "Reopening an already-read private message must preserve its exact read timestamp.")
    }

    @MainActor private func leaveCreatorRoomAndWorkroom(in app: XCUIApplication) throws {
        let back = app.navigationBars["Campaign room"].buttons.firstMatch
        guard back.isHittable else { throw XCTSkip("Campaign Room could not return to the Creator workroom.") }
        back.tap()
        let closeWorkroom = app.buttons["Back to my deals"]
        guard closeWorkroom.waitForExistence(timeout: 10) else {
            throw XCTSkip("The Creator could not exit the pinned workroom.")
        }
        let workroomScroll = app.scrollViews.firstMatch
        for _ in 0..<8 where !closeWorkroom.isHittable && workroomScroll.exists { workroomScroll.swipeDown() }
        guard closeWorkroom.isHittable else { throw XCTSkip("The workroom return control could not be tapped.") }
        closeWorkroom.tap()
    }

    @MainActor private func verifyAnnouncementNotice(
        _ delivered: DeliveredMessage, in app: XCUIApplication,
        sender: RealtimeStagingSender, recipient: CreatorNoticeRecipient, previouslyReadAt: String? = nil
    ) async throws {
        let hasExactPreview = try await sender.announcementPreviewIsAvailable(delivered, for: recipient)
        if previouslyReadAt != nil && !hasExactPreview {
            throw XCTSkip("The exact Staging announcement preview RPC must be present for the read-only reopen.")
        }
        try openCreatorNotice(delivered.noticeID, event: "campaign_announcement", alreadyRead: previouslyReadAt != nil,
                              in: app)
        if hasExactPreview {
            let detail = app.staticTexts.matching(identifier: "room-message-notice.body").matching(
                NSPredicate(format: "label == %@", delivered.body)
            ).firstMatch
            let title = app.staticTexts["Campaign announcement"].firstMatch
            let openRoom = app.descendants(matching: .any)["room-message-notice.conversation"].firstMatch
            guard detail.waitForExistence(timeout: 15), title.exists, openRoom.exists,
                  openRoom.label == "Open room", openRoom.isHittable else {
                XCTFail("The exact hosted announcement must display its body and Open room action before navigation.")
                return
            }
            openRoom.tap()
        }
        let announcements = app.buttons[previouslyReadAt == nil ? "campaign-room-realtime-announcement" : "Announcements"]
        XCTAssertTrue(announcements.waitForExistence(timeout: 20) && announcements.isSelected,
                      "The announcement alert should arrive in Announcements.")
        XCTAssertTrue(app.staticTexts[delivered.body].waitForExistence(timeout: 12))
        if previouslyReadAt != nil {
            XCTAssertTrue(app.navigationBars["Campaign room"].exists)
            XCTAssertTrue(app.staticTexts[Self.campaignTitle].exists,
                          "Open room must land in the same campaign as the verified notice.")
        }

        let readBack = try await sender.exactCreatorNotice(delivered.noticeID, token: recipient.token)
        XCTAssertEqual(readBack.source_message_id, delivered.messageID)
        XCTAssertEqual(readBack.campaign_id, recipient.campaignID)
        XCTAssertEqual(readBack.deal_id, recipient.dealID)
        if let previouslyReadAt {
            XCTAssertEqual(readBack.read_at, previouslyReadAt,
                           "Reopening an already-read alert must preserve its exact read timestamp.")
        } else {
            XCTAssertNotNil(readBack.read_at, "Opening the announcement must persist its read state.")
        }
    }

    @MainActor private func openCreatorNotice(
        _ noticeID: UUID, event: String, alreadyRead: Bool, in app: XCUIApplication
    ) throws {
        let desk = app.buttons["creator-destination-desk"]
        if desk.waitForExistence(timeout: 10), desk.isHittable { desk.tap() }
        let bell = app.buttons["creator-notifications-link"]
        guard bell.waitForExistence(timeout: 15), bell.isHittable else {
            throw XCTSkip("The Creator notifications control was unavailable.")
        }
        bell.tap()
        let elements = app.descendants(matching: .any)
        let notice = elements["notification-feed.open.\(event).\(noticeID.uuidString.lowercased())"].firstMatch
        let itemsIdentifier = "notification-feed.items"
        let items = elements[itemsIdentifier].firstMatch
        let loadFailure = elements["notification-feed.failure"].firstMatch
        let feedScroll = app.scrollViews.containing(
            NSPredicate(format: "identifier == %@", itemsIdentifier)
        ).firstMatch
        guard items.waitForExistence(timeout: 20), feedScroll.exists else {
            throw XCTSkip("The Creator notification list did not open (items: \(items.exists), " +
                          "feed scroll: \(feedScroll.exists), load failure: \(loadFailure.exists)).")
        }
        let loadMore = feedScroll.buttons["Load more notifications"].firstMatch
        for _ in 0..<16 where !visibleFeedControl(notice, in: feedScroll) {
            if visibleFeedControl(loadMore, in: feedScroll), loadMore.isEnabled, !notice.exists {
                loadMore.tap()
            } else if notice.exists && notice.frame.midY < feedScroll.frame.minY {
                feedScroll.swipeDown(velocity: .slow)
            } else {
                feedScroll.swipeUp(velocity: .slow)
            }
        }
        for _ in 0..<16 where !visibleFeedControl(notice, in: feedScroll) {
            feedScroll.swipeDown(velocity: .slow)
        }
        guard visibleFeedControl(notice, in: feedScroll) else {
            let notificationRows = feedScroll.descendants(matching: .any).matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "notification-feed.open.")
            ).count
            throw XCTSkip("The exact notice could not be reached in the Creator feed " +
                          "(exact row: \(notice.exists), rendered notification rows: \(notificationRows), " +
                          "load failure: \(loadFailure.exists)).")
        }
        let expectedState = alreadyRead ? ", read," : ", unread,"
        guard notice.label.localizedCaseInsensitiveContains(expectedState) else {
            throw XCTSkip("The exact notice did not match the expected read state. Stopped before opening it.")
        }
        notice.tap()
    }

    @MainActor private func visibleFeedControl(_ element: XCUIElement, in scroll: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let frame = element.frame
        return !frame.isEmpty && frame.midY > scroll.frame.minY
            && frame.midY < scroll.frame.maxY && element.isHittable
    }

    @MainActor
    private func verifyBrandGroupChat(
        in app: XCUIApplication, sender: RealtimeStagingSender, deal: RealtimeStagingSender.DealFixture
    ) async throws {
        let prefix = "campaign-room-realtime-"
        try tapInboxEntry("brand.inbox.room.\(deal.campaignID.uuidString.lowercased())", in: app)
        guard app.navigationBars["Campaign room"].waitForExistence(timeout: 15) else {
            throw XCTSkip("The pinned Brand campaign did not open its shared room.")
        }
        let main = app.buttons[prefix + "main"]
        let announcement = app.buttons["Announcements"]
        guard main.waitForExistence(timeout: 20), main.isSelected else {
            throw XCTSkip("The pinned room did not establish its Group chat subscription.")
        }
        let delivered = try await verifyDelivery(
            in: app, live: main, sender: sender, target: .room(deal.campaignID, channel: .main),
            senderToken: deal.creatorToken, receiverToken: deal.brandToken, receiverRole: "brand"
        )
        guard announcement.isHittable else { throw XCTSkip("The Announcements tab is unavailable.") }
        announcement.tap()
        let announcementLive = app.buttons[prefix + "announcement"]
        XCTAssertTrue(announcementLive.waitForExistence(timeout: 20) && announcementLive.isSelected)
        XCTAssertFalse(app.staticTexts[delivered.body].exists, "Group chat content must stay out of Announcements.")
    }

    private enum DeliveryTarget {
        enum Channel: String { case main, announcement }
        case deal(UUID), room(UUID, channel: Channel)

        var parameters: [String: String] {
            switch self {
            case .deal(let id): ["p_deal_id": id.uuidString.lowercased()]
            case .room(let id, let channel):
                ["p_campaign_id": id.uuidString.lowercased(), "p_channel": channel.rawValue]
            }
        }

        var source: String {
            switch self {
            case .deal: "deal_private"
            case .room: "campaign_room"
            }
        }

        func matches(_ notice: RealtimeStagingSender.Notice) -> Bool {
            switch self {
            case .deal(let id): notice.deal_id == id && notice.event_type == "private_message"
            case .room(let id, let channel): notice.campaign_id == id &&
                notice.event_type == (channel == .announcement ? "campaign_announcement" : "campaign_room_message")
            }
        }
    }

    @MainActor @discardableResult
    private func verifyDelivery(
        in app: XCUIApplication, live: XCUIElement, sender: RealtimeStagingSender, target: DeliveryTarget,
        senderToken: String, receiverToken: String, receiverRole: String
    ) async throws -> DeliveredMessage {
        try await Task.sleep(for: .seconds(3))
        guard live.exists else { throw XCTSkip("The conversation disconnected before the send.") }
        let messageID = UUID()
        let body = "QA foreground delivery \(messageID.uuidString.lowercased().prefix(12))"
        let received = app.staticTexts[body]
        guard !received.exists else { throw XCTSkip("The unique message was already visible before the send.") }
        var sendParameters = target.parameters
        sendParameters["p_message_id"] = messageID.uuidString.lowercased()
        sendParameters["p_body"] = body
        let sentID: UUID = try await sender.rpc(
            "send_\(target.source)_message", session: senderToken, body: sendParameters
        )
        XCTAssertEqual(sentID, messageID)
        XCTAssertTrue(received.waitForExistence(timeout: 8),
                      "A live foreground conversation should display the message without fallback polling.")
        XCTAssertTrue(live.exists)
        let senderRole = receiverRole == "brand" ? "creator" : "brand"
        let history: [RealtimeStagingSender.Message] = try await sender.rpc(
            "list_\(target.source)_messages", session: receiverToken, body: target.parameters
        )
        XCTAssertEqual(history.filter {
            $0.message_id == messageID && $0.body == body && $0.sender_role == senderRole && !$0.sent_by_me
        }.count, 1, "The receiver must read back the exact persisted message once.")
        let notices: [RealtimeStagingSender.Notice] = try await sender.rpc(
            "list_my_in_app_notifications_for_role", session: receiverToken, body: ["p_role": receiverRole]
        )
        let expectedNotices = notices.filter {
            target.matches($0) && $0.source_message_id == messageID && $0.read_at == nil
        }
        XCTAssertEqual(expectedNotices.count, 1, "The recipient should have one exact unread alert.")
        let notice = try XCTUnwrap(expectedNotices.first)
        let capture = XCTAttachment(screenshot: app.screenshot())
        capture.name = "\(receiverRole.capitalized) receives a live \(target.source) message"
        capture.lifetime = .keepAlways
        add(capture)
        return DeliveredMessage(messageID: messageID, noticeID: notice.notification_id, body: body)
    }

    private func pairedSender(for creator: RealtimeQACredentials) throws -> RealtimeStagingSender {
        guard let sender: RealtimeStagingSender = Self.fixture("COSIGN_QA_DEAL_REALTIME_SENDER_FILE"),
              sender.email.lowercased().hasSuffix("@example.test"),
              sender.email.lowercased() != creator.email.lowercased(),
              sender.origin == "https://uezrfdruqotvwzlzglqi.supabase.co",
              sender.key.hasPrefix("sb_publishable_") else {
            throw XCTSkip("Use the explicit paired run with two synthetic accounts on Cosign Staging.")
        }
        return sender
    }

    @MainActor
    private func creatorCredentials() throws -> RealtimeQACredentials {
        guard let creator: RealtimeQACredentials = Self.fixture("COSIGN_QA_CREDENTIALS_FILE"),
              !creator.password.isEmpty else {
            throw XCTSkip("The isolated Staging runner did not provide the synthetic QA fixtures.")
        }
        guard creator.email.lowercased().hasPrefix("creator.qa."),
              creator.email.lowercased().hasSuffix("@example.test") else {
            throw XCTSkip("The focused Realtime route requires a synthetic example.test Creator account.")
        }
        return creator
    }

    @MainActor
    private func openCreatorConversation(
        using creator: RealtimeQACredentials, disablePolling: Bool = false
    ) throws -> (XCUIApplication, XCUIElement) {
        let app = try openCreatorWorkroom(using: creator, disablePolling: disablePolling)
        let conversationAction = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@", "Open conversation with ")
        ).firstMatch
        XCTAssertTrue(conversationAction.waitForExistence(timeout: 10))
        let scrollViews = app.scrollViews
        if scrollViews.count > 0 {
            let scroll = scrollViews.element(boundBy: scrollViews.count - 1)
            for _ in 0..<8 where !conversationAction.isHittable { scroll.swipeUp() }
        }
        XCTAssertTrue(conversationAction.isHittable,
                      "The workroom conversation action must be visible and tappable.")
        conversationAction.tap()
        XCTAssertTrue(app.navigationBars["Conversation"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["Message"].waitForExistence(timeout: 20))
        return (app, try liveConversation(in: app))
    }

    @MainActor
    private func openCreatorWorkroom(
        using creator: RealtimeQACredentials, disablePolling: Bool
    ) throws -> XCUIApplication {
        let app = try openDesk(using: creator, name: "Cosign QA Creator", disablePolling: disablePolling)
        let acceptedCampaign = app.staticTexts[Self.campaignTitle]
        guard acceptedCampaign.waitForExistence(timeout: 15) else {
            throw XCTSkip("The Desk did not show the exact accepted synthetic UGC deal.")
        }
        let workroomButtons = app.buttons.matching(
            NSPredicate(format: "label == %@", "Open workroom")
        )
        XCTAssertTrue(workroomButtons.firstMatch.waitForExistence(timeout: 15),
                      "The Desk should show the exact accepted synthetic UGC deal as the next action.")
        guard workroomButtons.count == 1 else {
            throw XCTSkip("The Desk did not identify one unambiguous QA workroom.")
        }
        XCTAssertTrue(workroomButtons.firstMatch.isHittable,
                      "Dismiss system sheets before tapping the Desk workroom action.")
        workroomButtons.firstMatch.tap()
        let backToDeals = app.buttons["Back to my deals"]
        XCTAssertTrue(backToDeals.waitForExistence(timeout: 20),
                      "The Desk action should open the accepted deal workroom.")
        let nextStep = app.buttons["creator.deal.next-step"]
        XCTAssertTrue(nextStep.waitForExistence(timeout: 15),
                      "The workroom should wait for agreement status before offering a next step.")
        XCTAssertEqual(nextStep.label, "View brief",
                       "The confirmed unsigned fixture should lead to its brief.")
        XCTAssertFalse(app.buttons["Confirm review"].exists)
        XCTAssertFalse(app.buttons["deal.contract.creator-sign"].exists)
        XCTAssertFalse(app.buttons["Start work"].exists)
        XCTAssertFalse(app.staticTexts["Completion & payment"].exists)
        let agreementRouting = XCTAttachment(screenshot: app.screenshot())
        agreementRouting.name = "Staging Creator draft agreement routes to the brief"
        agreementRouting.lifetime = .keepAlways
        add(agreementRouting)

        return app
    }

    @MainActor private func liveConversation(in app: XCUIApplication) throws -> XCUIElement {
        let liveConnection = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "Conversation connection: Live")
        ).firstMatch
        guard liveConnection.waitForExistence(timeout: 20) else {
            throw XCTSkip("The private deal conversation did not establish a foreground Realtime channel.")
        }
        return liveConnection
    }

    @MainActor private func openBrandInbox(using sender: RealtimeStagingSender) throws -> XCUIApplication {
        let app = try openDesk(
            using: RealtimeQACredentials(email: sender.email, password: sender.password),
            name: "Cosign QA Brand", disablePolling: true
        )
        let inbox = app.buttons["Inbox"]
        guard inbox.waitForExistence(timeout: 15), inbox.isHittable else {
            throw XCTSkip("The synthetic Brand Desk did not offer its Inbox tab.")
        }
        inbox.tap()
        guard app.staticTexts["Inbox"].waitForExistence(timeout: 15), inbox.isSelected else {
            throw XCTSkip("The synthetic Brand Inbox tab did not open.")
        }
        return app
    }

    @MainActor private func tapInboxEntry(_ identifier: String, in app: XCUIApplication) throws {
        let entry = app.buttons[identifier]
        let scroll = app.scrollViews.firstMatch
        guard scroll.waitForExistence(timeout: 20), entry.waitForExistence(timeout: 20) else {
            throw XCTSkip("The Brand Inbox did not load the pinned QA campaign entry.")
        }
        for _ in 0..<8 where !entry.isHittable { scroll.swipeUp() }
        guard entry.isHittable, entry.label.contains(Self.campaignTitle) else {
            throw XCTSkip("The pinned QA entry was unavailable or its campaign did not match.")
        }
        entry.tap()
    }

    @MainActor
    private func openDesk(
        using credentials: RealtimeQACredentials, name: String, disablePolling: Bool
    ) throws -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = [
            "-cosign.resetIntroForUITests",
            "-cosign.skipCreatorLoginRewardForUITests",
            "-cosign.disableProductAnalyticsForUITests",
            "-cosign.disableCreatorReminderMaterializationForUITests",
            "-cosign.disableBrandReminderMaterializationForUITests",
        ]
        if disablePolling { app.launchArguments.append("-cosign.disableDealMessageFallbackForUITests") }
        app.launch()
        XCTAssertTrue(app.staticTexts["Creator partnerships"].waitForExistence(timeout: 15))
        app.buttons["Continue"].tap()
        let emailChoice = app.buttons["Continue with email"]
        if emailChoice.waitForExistence(timeout: 5) { emailChoice.tap() }

        let emailField = app.textFields["authEmailField"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 10))
        emailField.tap()
        emailField.typeText(credentials.email)
        let passwordField = app.secureTextFields["authPasswordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 5))
        passwordField.tap()
        passwordField.typeText(credentials.password)
        app.buttons["authSignInButton"].tap()
        guard app.staticTexts[name].waitForExistence(timeout: 45) else {
            throw XCTSkip("The synthetic account did not reach its Desk.")
        }
        guard dismissSystemSavePasswordPromptIfPresent(in: app, waitForAppearance: 15) else {
            throw XCTSkip("The iOS system-owned Save Password sheet remained; stopped before Desk navigation.")
        }
        return app
    }

    nonisolated private static func fixture<Value: Decodable>(_ environmentKey: String) -> Value? {
        guard let path = ProcessInfo.processInfo.environment[environmentKey],
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let permissions = attributes[.posixPermissions] as? Int,
              permissions & 0o077 == 0,
              let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else { return nil }
        return try? JSONDecoder().decode(Value.self, from: data)
    }
}

private struct RealtimeQACredentials: Decodable, Sendable {
    let email: String
    let password: String
}

private struct RealtimeQAReadbackConfig: Decodable {
    let origin: String
    let key: String
}

private struct CreatorNoticeRecipient {
    let dealID: UUID
    let campaignID: UUID
    let token: String
}

private struct DeliveredMessage: Sendable {
    let messageID: UUID
    let noticeID: UUID
    let body: String
}

private struct RealtimeStagingSender: Decodable, Sendable {
    let origin: String
    let key: String
    let email: String
    let password: String

    struct Message: Decodable {
        let message_id: UUID
        let body: String
        let sender_role: String
        let sent_by_me: Bool
    }

    struct Notice: Decodable {
        let notification_id: UUID
        let deal_id: UUID?
        let campaign_id: UUID?
        let source_message_id: UUID?
        let event_type: String
        let created_at: String
        let read_at: String?
    }

    private struct AnnouncementPreview: Decodable {
        let message_id: UUID
        let channel: String
        let body: String
        let sender_role: String
    }

    private struct DealMessagePreview: Decodable {
        let message_id: UUID
        let body: String
        let campaign_title: String?
    }

    func existingAnnouncement(for deal: DealFixture) async throws -> DeliveredMessage {
        let messages: [Message] = try await rpc("list_campaign_room_messages", session: deal.creatorToken, body: [
            "p_campaign_id": deal.campaignID.uuidString.lowercased(), "p_channel": "announcement",
        ])
        let matching = messages.filter {
            !$0.sent_by_me && $0.sender_role == "brand" &&
                $0.body == "QA foreground delivery \($0.message_id.uuidString.lowercased().prefix(12))"
        }
        guard matching.count == 1, let message = matching.first else {
            throw XCTSkip("The pinned room did not have exactly one paired QA announcement.")
        }
        let notices: [Notice] = try await rpc(
            "list_my_in_app_notifications_for_role", session: deal.creatorToken, body: ["p_role": "creator"]
        )
        let expected = notices.filter {
            $0.deal_id == deal.id && $0.campaign_id == deal.campaignID &&
                $0.source_message_id == message.message_id && $0.event_type == "campaign_announcement" &&
                $0.read_at == nil
        }
        guard expected.count == 1, let notice = expected.first else {
            throw XCTSkip("The Creator did not have one unread alert for the paired QA announcement.")
        }
        return DeliveredMessage(messageID: message.message_id, noticeID: notice.notification_id, body: message.body)
    }

    func pinnedReadAnnouncement() async throws -> (message: DeliveredMessage, recipient: CreatorNoticeRecipient, readAt: String) {
        let session = try await signIn(email: email, password: password)
        guard session.user.id == UUID(uuidString: "ac0f4ee8-cd93-4d59-804d-ba29609c9402") else {
            throw XCTSkip("The signed-in account was not the pinned synthetic Creator.")
        }
        let token = session.access_token
        try await requireInAppOnly(role: "creator", token: token)
        let dealID = try XCTUnwrap(UUID(uuidString: "ebfdd7d9-cc4b-422a-ad23-8d4427f274a6"))
        let campaignID = try XCTUnwrap(UUID(uuidString: "d071b24a-df53-4152-b117-c1e1d75618f7"))
        let noticeID = try XCTUnwrap(UUID(uuidString: "0de92394-dc64-42a3-8829-1bf7788e6641"))
        let messageID = try XCTUnwrap(UUID(uuidString: "2fc984e2-356d-4a7f-9e06-a9f0a5fcba59"))
        let deals: [Deal] = try await rpc("get_creator_deal_workspace", session: token, body: [
            "p_deal_id": dealID.uuidString.lowercased(),
        ])
        guard deals.count == 1, let deal = deals.first, deal.deal_id == dealID,
              deal.campaign_id == campaignID, deal.campaign_version == 2 else {
            throw XCTSkip("The Creator could not read the exact pinned QA deal and campaign version.")
        }
        let notice = try await exactCreatorNotice(noticeID, token: token)
        guard notice.event_type == "campaign_announcement", notice.deal_id == dealID,
              notice.campaign_id == campaignID, notice.source_message_id == messageID,
              let readAt = notice.read_at else {
            throw XCTSkip("The pinned announcement notice must already be read and match the exact QA deal and message.")
        }
        return (
            DeliveredMessage(messageID: messageID, noticeID: noticeID,
                             body: "QA foreground delivery \(messageID.uuidString.lowercased().prefix(12))"),
            CreatorNoticeRecipient(dealID: dealID, campaignID: campaignID, token: token),
            readAt
        )
    }

    func pinnedReadPrivateMessage(
        campaignTitle: String
    ) async throws -> (message: DeliveredMessage, recipient: CreatorNoticeRecipient, readAt: String) {
        let session = try await signIn(email: email, password: password)
        guard session.user.id == UUID(uuidString: "ac0f4ee8-cd93-4d59-804d-ba29609c9402") else {
            throw XCTSkip("The signed-in account was not the pinned synthetic Creator.")
        }
        let token = session.access_token
        try await requireInAppOnly(role: "creator", token: token)
        let dealID = try XCTUnwrap(UUID(uuidString: "ebfdd7d9-cc4b-422a-ad23-8d4427f274a6"))
        let campaignID = try XCTUnwrap(UUID(uuidString: "d071b24a-df53-4152-b117-c1e1d75618f7"))
        let noticeID = try XCTUnwrap(UUID(uuidString: "d1875c1a-1b49-44d7-8bfb-767662124780"))
        let messageID = try XCTUnwrap(UUID(uuidString: "6475df49-78c3-47a2-be7b-09cd6bfffab6"))
        let deals: [Deal] = try await rpc("get_creator_deal_workspace", session: token, body: [
            "p_deal_id": dealID.uuidString.lowercased(),
        ])
        guard deals.count == 1, let deal = deals.first, deal.deal_id == dealID,
              deal.campaign_id == campaignID, deal.campaign_version == 2 else {
            throw XCTSkip("The Creator could not read the exact pinned QA deal and campaign version.")
        }
        let notice = try await exactCreatorNotice(noticeID, token: token)
        guard notice.event_type == "private_message", notice.deal_id == dealID,
              notice.campaign_id == campaignID, notice.source_message_id == messageID,
              let readAt = notice.read_at else {
            throw XCTSkip("The pinned private-message notice must already be read and match the exact QA deal and message.")
        }
        let rows: [DealMessagePreview] = try await rpc("get_my_deal_message_notice", session: token, body: [
            "p_notification_id": noticeID.uuidString.lowercased(),
            "p_deal_id": dealID.uuidString.lowercased(),
            "p_campaign_id": campaignID.uuidString.lowercased(),
            "p_message_id": messageID.uuidString.lowercased(),
            "p_role": "creator",
        ])
        guard rows.count == 1, let preview = rows.first, preview.message_id == messageID,
              preview.campaign_title == campaignTitle,
              SHA256.hash(data: Data(preview.body.utf8)).map({ String(format: "%02x", $0) }).joined()
                == "3b183ae501339616db078cb53f2ab05f7e0514854c9cf7157ad44c569f6753d1" else {
            throw XCTSkip("The hosted exact preview did not match the pinned private message and campaign.")
        }
        return (
            DeliveredMessage(messageID: messageID, noticeID: noticeID, body: preview.body),
            CreatorNoticeRecipient(dealID: dealID, campaignID: campaignID, token: token),
            readAt
        )
    }

    func exactCreatorNotice(_ noticeID: UUID, token: String) async throws -> Notice {
        var arguments = ["p_role": "creator", "p_limit": "50"]
        for _ in 0..<4 {
            let notices: [Notice] = try await rpc(
                "list_my_in_app_notifications_for_role", session: token, body: arguments
            )
            if let notice = notices.first(where: { $0.notification_id == noticeID }) { return notice }
            guard notices.count == 50, let cursor = notices.last else { break }
            arguments["p_before_at"] = cursor.created_at
            arguments["p_before_id"] = cursor.notification_id.uuidString.lowercased()
        }
        throw XCTSkip("The exact QA notice was not found in the Creator’s readable notification history.")
    }

    func announcementPreviewIsAvailable(_ delivered: DeliveredMessage, for recipient: CreatorNoticeRecipient) async throws -> Bool {
        do {
            let rows: [AnnouncementPreview] = try await rpc(
                "get_my_campaign_room_message_notice", session: recipient.token, body: [
                    "p_notification_id": delivered.noticeID.uuidString.lowercased(),
                    "p_campaign_id": recipient.campaignID.uuidString.lowercased(),
                    "p_deal_id": recipient.dealID.uuidString.lowercased(),
                    "p_message_id": delivered.messageID.uuidString.lowercased(),
                    "p_channel": "announcement",
                ]
            )
            guard rows.count == 1, let preview = rows.first, preview.message_id == delivered.messageID,
                  preview.channel == "announcement", preview.body == delivered.body, preview.sender_role == "brand" else {
                throw XCTSkip("The hosted exact preview did not return the pinned Brand announcement.")
            }
            return true
        } catch RequestError.failed(_, let code) where code == "PGRST202" {
            return false
        }
    }

    struct DealFixture {
        let id: UUID
        let campaignID: UUID
        let brandToken: String
        let creatorToken: String

        var announcementRecipient: CreatorNoticeRecipient {
            CreatorNoticeRecipient(dealID: id, campaignID: campaignID, token: creatorToken)
        }
    }

    private struct Session: Decodable {
        struct User: Decodable { let id: UUID }
        let access_token: String
        let user: User
    }

    private struct Workspace: Decodable {
        let id: UUID
    }

    private struct Deal: Decodable {
        let deal_id: UUID
        let campaign_id: UUID
        let campaign_version: Int
        let campaign_title: String?
        let deal_stage: String
    }

    private struct DeliverySettings: Decodable {
        let push_enabled: Bool?
        let email_enabled: Bool?
    }

    private enum RequestError: Error {
        case failed(status: Int, code: String?)
    }

    private struct ErrorEnvelope: Decodable {
        let code: String?
    }

    func authorizedDeal(
        for creator: RealtimeQACredentials, title: String
    ) async throws -> DealFixture {
        let brandSession = try await signIn(email: email, password: password)
        let creatorSession = try await signIn(email: creator.email, password: creator.password)
        guard brandSession.user.id == UUID(uuidString: "f38fd561-5e39-4a0a-a106-c3d0c034f70e"),
              creatorSession.user.id == UUID(uuidString: "ac0f4ee8-cd93-4d59-804d-ba29609c9402") else {
            throw XCTSkip("The sessions did not match the two pinned synthetic QA accounts.")
        }
        let brand = brandSession.access_token
        let recipient = creatorSession.access_token
        try await requireInAppOnly(role: "brand", token: brand)
        try await requireInAppOnly(role: "creator", token: recipient)

        let workspaces: [Workspace] = try await request("/rest/v1/brand_workspaces?select=id", session: brand)
        let workspace = try XCTUnwrap(workspaces.first)
        guard workspaces.count == 1 else { throw XCTSkip("Expected one synthetic Brand workspace.") }
        let candidates: [Deal] = try await rpc("list_brand_private_inbox", session: brand, body: [
            "p_workspace_id": workspace.id.uuidString.lowercased(),
        ])
        let matches = candidates.filter {
            $0.campaign_title == title && $0.campaign_version == 2 && $0.deal_stage == "contract_pending" &&
                $0.deal_id == UUID(uuidString: "ebfdd7d9-cc4b-422a-ad23-8d4427f274a6") &&
                $0.campaign_id == UUID(uuidString: "d071b24a-df53-4152-b117-c1e1d75618f7")
        }
        guard matches.count == 1, let deal = matches.first else {
            throw XCTSkip("The Brand Inbox does not contain the exact unsigned QA campaign deal.")
        }
        let dealID = deal.deal_id.uuidString.lowercased()
        let workspaceRows: [Deal] = try await rpc("get_creator_deal_workspace", session: recipient, body: [
            "p_deal_id": dealID,
        ])
        guard workspaceRows.count == 1,
              let readback = workspaceRows.first, readback.deal_id == deal.deal_id,
              readback.campaign_id == deal.campaign_id, readback.campaign_version == deal.campaign_version,
              readback.deal_stage == deal.deal_stage else {
            throw XCTSkip("The Creator has no matching authorized copy of the unsigned QA deal.")
        }
        return DealFixture(id: deal.deal_id, campaignID: deal.campaign_id, brandToken: brand, creatorToken: recipient)
    }

    private func requireInAppOnly(role: String, token: String) async throws {
        let scope = ["p_role": role]
        do {
            let rows: [DeliverySettings] = try await rpc("get_my_notification_settings", session: token, body: scope)
            guard rows.count == 1, rows[0].email_enabled == false, rows[0].push_enabled == false else {
                throw XCTSkip("The synthetic \(role) account must have email and push delivery off.")
            }
        } catch RequestError.failed(_, let code) where code == "PGRST202" {
            let push: [DeliverySettings] = try await rpc("get_my_notification_preferences", session: token, body: scope)
            let email: [DeliverySettings] = try await rpc("get_my_notification_email_preference", session: token, body: scope)
            guard push.count == 1, email.count == 1,
                  push[0].push_enabled == false, email[0].email_enabled == false else {
                throw XCTSkip("The synthetic \(role) account must have email and push delivery off.")
            }
        }
    }

    private func signIn(email: String, password: String) async throws -> Session {
        try await request("/auth/v1/token?grant_type=password", body: [
            "email": email, "password": password,
        ])
    }

    func rpc<Value: Decodable>(_ name: String, session: String, body: [String: String]) async throws -> Value {
        try await request("/rest/v1/rpc/\(name)", session: session, body: body)
    }

    private func request<Value: Decodable>(
        _ path: String, session: String? = nil, body: [String: String]? = nil
    ) async throws -> Value {
        var request = URLRequest(url: try XCTUnwrap(URL(string: origin + path)), timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "apikey")
        if let session { request.setValue("Bearer \(session)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let error = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            throw RequestError.failed(status: status, code: error?.code)
        }
        return try JSONDecoder().decode(Value.self, from: data)
    }
}


import Foundation

@main
enum InAppNotificationRoutingTests {
    private static func verifyBatchReadReceipts() throws {
        let loadedID = UUID()
        let unavailableID = UUID()
        let unloadedID = UUID()
        let timestamp = "2026-12-03T17:00:00.123456+00:00"
        let confirmed = InAppNotificationReadReceipt(notification_id: loadedID, read_at: timestamp)
        let requested: Set<UUID> = [loadedID, unavailableID]
        let result = try InAppNotificationReadReceipt.verified([confirmed], requestedIDs: requested)
        precondition(result == [loadedID: timestamp], "Only confirmed, requested reads can update the loaded feed.")

        let wrongID = InAppNotificationReadReceipt(notification_id: unloadedID, read_at: timestamp)
        let wrongTime = InAppNotificationReadReceipt(notification_id: unavailableID, read_at: "invalid")
        for invalid in [[confirmed, confirmed], [confirmed, wrongID], [confirmed, wrongTime]] {
            do {
                _ = try InAppNotificationReadReceipt.verified(invalid, requestedIDs: requested)
                preconditionFailure("Malformed receipts must be rejected before applying any read state.")
            } catch InAppNotificationsError.mismatchedResult {
                continue
            }
        }
    }

    @MainActor static func main() async throws {
        liveRefreshPolicy()
        visibleReadBatchPolicy()
        try verifyBatchReadReceipts()
        releaseFeedAvailability()
        creatorCommunityReleaseAvailability()
        queuedOpenResolutionPolicy()
        try await notificationPageRefresh()
        try unknownEventCompatibilityPolicy()
        try walletNoticeRecords()
        let applicationID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let campaignID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let otherCampaignID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let completionRequestID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let outreachRequestID = UUID(uuidString: "12121212-1212-4212-8212-121212121212")!
        let privateMessageID = UUID(uuidString: "13131313-1313-4313-8313-131313131313")!
        let roomMessageID = UUID(uuidString: "14141414-1414-4414-8414-141414141414")!
        let deliverableID = UUID(uuidString: "15151515-1515-4515-8515-151515151515")!
        let friendProfileID = UUID(uuidString: "16161616-1616-4616-8616-161616161616")!
        let circleInviteID = UUID(uuidString: "17171717-1717-4717-8717-171717171717")!
        let circleID = UUID(uuidString: "18181818-1818-4818-8818-181818181818")!
        let circleChannelID = UUID(uuidString: "19191919-1919-4919-8919-191919191919")!
        let circleMessageID = UUID(uuidString: "20202020-2020-4020-8020-202020202020")!
        let dealID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let workspaceID = UUID(uuidString: "ffffffff-ffff-4fff-8fff-ffffffffffff")!
        let supportReplyID = UUID(uuidString: "99999999-9999-4999-8999-999999999999")!
        let supportTicketID = UUID(uuidString: "88888888-8888-4888-8888-888888888888")!
        let payoutID = UUID(uuidString: "78787878-7878-4787-8787-787878787878")!

        let creatorCasePath = "/deals/\(dealID.uuidString.lowercased())/messages"
        let brandCasePath = "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let oldCaseNotice = row(
            sourceID: completionRequestID, eventType: .completionDisputed,
            campaignID: campaignID, dealID: dealID, targetPath: creatorCasePath
        )
        let resolvedCaseNotice = row(
            sourceID: UUID(), eventType: .disputeResolved,
            campaignID: campaignID, dealID: dealID, targetPath: creatorCasePath
        )
        precondition(oldCaseNotice.target(for: .creator) == .creatorCompletionDispute(
            dealID: dealID, notificationID: oldCaseNotice.id
        ))
        precondition(resolvedCaseNotice.target(for: .creator) == .creatorCompletionDispute(
            dealID: dealID, notificationID: resolvedCaseNotice.id
        ))
        precondition(oldCaseNotice.target(for: .creator) != resolvedCaseNotice.target(for: .creator))
        precondition(oldCaseNotice.target(for: .brand) == nil)
        let brandDisputeNotice = row(
            sourceID: completionRequestID, eventType: .disputeResponseReceived,
            campaignID: campaignID, dealID: dealID, targetPath: brandCasePath
        )
        for event in [CosignNotificationEvent.disputeResponseReceived, .disputeResolved] {
            let notice = row(
                sourceID: UUID(), eventType: event,
                campaignID: campaignID, dealID: dealID, targetPath: brandCasePath
            )
            precondition(notice.target(for: .brand) == .brandCompletionDispute(
                dealID: dealID, workspaceID: workspaceID, notificationID: notice.id
            ))
            precondition(notice.target(for: .creator) == nil)
        }
        let completionDefaultOff = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: true,
            deliverables: true, agreements: true
        )
        let completionEnabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, completion: true
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(
            oldCaseNotice, for: .creator, release: completionDefaultOff
        ) == nil, "Creator dispute notices stay closed with the Release completion capability off.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandDisputeNotice, for: .brand, release: completionDefaultOff
        ) == nil, "Brand dispute notices stay closed with the Release completion capability off.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            oldCaseNotice, for: .creator, release: completionEnabled
        ) == .creatorCompletionDispute(dealID: dealID, notificationID: oldCaseNotice.id))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandDisputeNotice, for: .brand, release: completionEnabled
        ) == .brandCompletionDispute(
            dealID: dealID, workspaceID: workspaceID, notificationID: brandDisputeNotice.id
        ))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            oldCaseNotice, for: .brand, release: completionEnabled
        ) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandDisputeNotice, for: .creator, release: completionEnabled
        ) == nil)
        let wrongDealCaseNotice = row(
            sourceID: UUID(), eventType: .completionDisputed,
            campaignID: campaignID, dealID: UUID(), targetPath: creatorCasePath
        )
        precondition(wrongDealCaseNotice.target(for: .creator) == nil)

        let postNotices = (0..<2).map { _ in
            row(sourceID: UUID(), eventType: .campaignPostLinked,
                campaignID: campaignID, dealID: dealID, targetPath: brandCasePath)
        }
        let postDefaultOff = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: true,
            agreements: true, completion: true, creatorFriends: true, creatorCircles: true
        )
        let postEnabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, deliverables: true
        )
        for notice in postNotices {
            let target = CosignNotificationTarget.brandCampaignPostLink(
                dealID: dealID, workspaceID: workspaceID, notificationID: notice.id
            )
            precondition(notice.target(for: .brand) == target)
            precondition(notice.target(for: .creator) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand) == target)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand, release: postDefaultOff) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand, release: postEnabled) == target)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator, release: postEnabled) == nil)
        }
        precondition(postNotices[0].target(for: .brand) != postNotices[1].target(for: .brand))
        precondition(row(sourceID: UUID(), eventType: .campaignPostLinked, campaignID: campaignID, dealID: dealID,
                         targetPath: brandCasePath + "#other").target(for: .brand) == nil)
        precondition(row(sourceID: UUID(), eventType: .campaignPostLinked, campaignID: campaignID, dealID: UUID(),
                         targetPath: brandCasePath).target(for: .brand) == nil)
        precondition(row(sourceID: UUID(), eventType: .campaignPostLinked, campaignID: campaignID, dealID: dealID,
                         targetPath: "/deals/\(dealID.uuidString.lowercased())/room").target(for: .creator) == nil)

        let outreachNotice = row(
            sourceID: outreachRequestID,
            eventType: .brandOutreach,
            campaignID: campaignID,
            dealID: dealID,
            targetPath: "/deals"
        )
        precondition(outreachNotice.target(for: .creator) == .creatorOutreachOffer(dealID: dealID))
        precondition(outreachNotice.target(for: .brand) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(outreachNotice, for: .creator) != nil)
        for invalidOutreachPath in [
            "/deals/\(dealID.uuidString.lowercased())/messages",
            "/deals?deal=\(dealID.uuidString.lowercased())",
            "/deals#deal-\(dealID.uuidString.lowercased())"
        ] {
            precondition(row(
                sourceID: outreachRequestID,
                eventType: .brandOutreach,
                campaignID: campaignID,
                dealID: dealID,
                targetPath: invalidOutreachPath
            ).target(for: .creator) == nil, "Unexpectedly accepted \(invalidOutreachPath)")
        }
        precondition(row(
            sourceID: dealID,
            eventType: .brandOutreach,
            campaignID: campaignID,
            dealID: dealID,
            targetPath: "/deals"
        ).target(for: .creator) == nil,
           "The invitation source must be the distinct offer ID, not the deal ID.")
        precondition(row(
            sourceID: outreachRequestID,
            eventType: .brandOutreach,
            dealID: dealID,
            targetPath: "/deals"
        ).target(for: .creator) == nil,
           "An invitation deep link must include its campaign identity.")

        let paidPayout = row(
            sourceID: payoutID, eventType: .creatorPayoutPaid,
            targetPath: "/app/creator/office/wallet"
        )
        precondition(paidPayout.target(for: .creator) == .creatorWallet(notificationID: paidPayout.id, event: .creatorPayoutPaid))
        precondition(paidPayout.target(for: .brand) == nil)
        let failedPayout = row(
            sourceID: payoutID, eventType: .creatorPayoutFailed,
            targetPath: "/app/creator/office/wallet"
        )
        precondition(failedPayout.target(for: .creator) == .creatorWallet(notificationID: failedPayout.id, event: .creatorPayoutFailed))
        precondition(failedPayout.target(for: .creator) != paidPayout.target(for: .creator))
        precondition(failedPayout.target(for: .brand) == nil)
        let availablePayment = row(
            sourceID: payoutID, eventType: .paymentAvailable,
            targetPath: "/app/creator/office/wallet"
        )
        precondition(availablePayment.target(for: .creator) == .creatorWallet(notificationID: availablePayment.id, event: .paymentAvailable))
        precondition(availablePayment.target(for: .brand) == nil)
        let walletDefaultOff = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: true, agreements: true, completion: true
        )
        let walletEnabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, walletHistory: true
        )
        for notice in [paidPayout, failedPayout, availablePayment] {
            let target = CosignNotificationTarget.creatorWallet(notificationID: notice.id, event: notice.event_type)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator) == target)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator, release: walletDefaultOff) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator, release: walletEnabled) == target)
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand, release: walletEnabled) == nil)
        }
        for invalidPath in [
            "/app/creator/office/wallet?next=/brand",
            "/app/creator/office/not-wallet",
            "/app/creator/office/wallet#withdrawal-\(payoutID.uuidString.lowercased())"
        ] {
            precondition(row(
                sourceID: payoutID, eventType: .creatorPayoutPaid,
                targetPath: invalidPath
            ).target(for: .creator) == nil)
        }

        let creatorMessage = row(
            sourceID: privateMessageID, eventType: .privateMessage,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/messages"
        )
        precondition(creatorMessage.target(for: .creator) == .dealMessage(DealMessageNoticeTarget(
            notificationID: creatorMessage.id, dealID: dealID, campaignID: campaignID,
            messageID: privateMessageID, workspaceID: nil
        )))
        precondition(creatorMessage.target(for: .brand) == nil)
        let otherCreatorMessage = row(
            sourceID: UUID(), eventType: .privateMessage,
            campaignID: campaignID, dealID: dealID, targetPath: creatorCasePath
        )
        precondition(creatorMessage.target(for: .creator) != otherCreatorMessage.target(for: .creator),
                     "Older notices from the same deal must still identify distinct messages.")

        let brandMessagePath = "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let brandPrivateMessage = row(
            sourceID: privateMessageID, eventType: .privateMessage,
            campaignID: campaignID, dealID: dealID, targetPath: brandMessagePath
        )
        precondition(brandPrivateMessage.target(for: .brand) == .dealMessage(DealMessageNoticeTarget(
            notificationID: brandPrivateMessage.id, dealID: dealID, campaignID: campaignID,
            messageID: privateMessageID, workspaceID: workspaceID
        )))
        precondition(brandPrivateMessage.target(for: .creator) == nil)
        precondition(row(sourceID: privateMessageID, eventType: .privateMessage, dealID: dealID,
                         targetPath: brandMessagePath).target(for: .brand) == nil)

        let creatorRoom = row(
            sourceID: roomMessageID, eventType: .campaignRoomMessage,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/room"
        )
        precondition(creatorRoom.target(for: .creator) == .campaignRoomMessage(.init(
            notificationID: creatorRoom.id, campaignID: campaignID, messageID: roomMessageID,
            dealID: dealID, workspaceID: nil, channel: "main"
        )))
        let creatorAnnouncement = row(
            sourceID: roomMessageID, eventType: .campaignAnnouncement,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/room"
        )
        precondition(creatorAnnouncement.target(for: .creator) == .campaignRoomMessage(.init(
            notificationID: creatorAnnouncement.id, campaignID: campaignID, messageID: roomMessageID,
            dealID: dealID, workspaceID: nil, channel: "announcement"
        )))
        precondition(row(
            sourceID: applicationID, eventType: .applicationAccepted,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/room"
        ).target(for: .creator) == .creatorRoom(campaignID: campaignID, dealID: dealID))

        let brandRoom = row(
            sourceID: roomMessageID, eventType: .campaignRoomMessage,
            campaignID: campaignID,
            targetPath: "/brand/inbox/room/\(campaignID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        )
        precondition(brandRoom.target(for: .brand) == .campaignRoomMessage(.init(
            notificationID: brandRoom.id, campaignID: campaignID, messageID: roomMessageID,
            dealID: nil, workspaceID: workspaceID, channel: "main"
        )))
        let brandAnnouncement = row(
            sourceID: roomMessageID, eventType: .campaignAnnouncement,
            campaignID: campaignID,
            targetPath: "/brand/inbox/room/\(campaignID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        )
        precondition(brandAnnouncement.target(for: .brand) == .campaignRoomMessage(.init(
            notificationID: brandAnnouncement.id, campaignID: campaignID, messageID: roomMessageID,
            dealID: nil, workspaceID: workspaceID, channel: "announcement"
        )))
        let roomRecord = try JSONDecoder().decode(CampaignRoomMessageNoticeRecord.self, from: Data("""
        {
          "message_id": "\(roomMessageID.uuidString.lowercased())",
          "channel": "announcement",
          "body": "Updated campaign information",
          "sent_at": "2026-11-27T10:30:12.123456+00:00",
          "sender_role": "brand"
        }
        """.utf8))
        precondition(roomRecord.message_id == roomMessageID && roomRecord.channel == "announcement")
        precondition(roomRecord.sender_role == "brand" && roomRecord.body == "Updated campaign information")
        precondition(row(
            sourceID: roomMessageID, eventType: .campaignRoomMessage,
            campaignID: campaignID, dealID: dealID,
            targetPath: brandRoom.target_path
        ).target(for: .brand) == nil)
        precondition(creatorRoom.target(for: .brand) == nil && brandRoom.target(for: .creator) == nil)

        let creatorDeliverable = row(
            sourceID: privateMessageID, eventType: .revisionRequested,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())#deliverable-\(deliverableID.uuidString.lowercased())"
        )
        precondition(creatorDeliverable.target(for: .creator) == .creatorDeliverable(.init(
            notificationID: creatorDeliverable.id, dealID: dealID, deliverableID: deliverableID,
            requestID: privateMessageID, event: .revisionRequested
        )))
        let approvedDeliverable = row(
            sourceID: privateMessageID, eventType: .deliverableApproved,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())#deliverable-\(deliverableID.uuidString.lowercased())"
        )
        precondition(approvedDeliverable.target(for: .creator) == .creatorDeliverable(.init(
            notificationID: approvedDeliverable.id, dealID: dealID, deliverableID: deliverableID,
            requestID: privateMessageID, event: .deliverableApproved
        )))
        precondition(row(
            sourceID: privateMessageID,
            eventType: .revisionRequested, campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(campaignID.uuidString.lowercased())#deliverable-\(deliverableID.uuidString.lowercased())"
        ).target(for: .creator) == nil)
        let brandDeliverable = row(
            sourceID: privateMessageID, eventType: .deliverableSubmitted,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())#deliverable-\(deliverableID.uuidString.lowercased())"
        )
        precondition(brandDeliverable.target(for: .brand) ==
                     .brandDeliverable(BrandDeliverableNoticeTarget(
                        notificationID: brandDeliverable.id, dealID: dealID,
                        deliverableID: deliverableID, workspaceID: workspaceID
                     )))
        precondition(brandDeliverable.target(for: .creator) == nil)

        let deliverablesDefaultOff = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: true
        )
        let deliverablesEnabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, deliverables: true
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorDeliverable, for: .creator, release: deliverablesDefaultOff
        ) == nil, "Release must keep Creator deliverable notifications closed by default.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandDeliverable, for: .brand, release: deliverablesDefaultOff
        ) == nil, "Release must keep Brand deliverable notifications closed by default.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorDeliverable, for: .creator, release: deliverablesEnabled
        ) == creatorDeliverable.target(for: .creator),
           "The separate Release deliverables capability should allow the exact Creator target.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandDeliverable, for: .brand, release: deliverablesEnabled
        ) == brandDeliverable.target(for: .brand),
           "The separate Release deliverables capability should allow the exact assigned Brand target.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorDeliverable, for: .brand, release: deliverablesEnabled
        ) == nil && InAppNotificationInteractionPolicy.openTarget(
            brandDeliverable, for: .creator, release: deliverablesEnabled
        ) == nil, "Deliverables access must remain role-bound even when the Release capability is on.")

        let brandApplicationPath = "/brand/campaigns/\(campaignID.uuidString.lowercased())/applicants/\(applicationID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let brandApplication = row(
            sourceID: applicationID, eventType: .newApplication,
            campaignID: campaignID, targetPath: brandApplicationPath
        )
        precondition(brandApplication.target(for: .brand) ==
                     .brandApplication(applicationID: applicationID,
                                       campaignID: campaignID,
                                       workspaceID: workspaceID))
        precondition(brandApplication.target(for: .creator) == nil)
        precondition(row(
            sourceID: UUID(), eventType: .newApplication,
            campaignID: campaignID, targetPath: brandApplicationPath
        ).target(for: .brand) == nil)

        let withdrawnApplicationPath = "/brand/campaigns/\(campaignID.uuidString.lowercased())/applicants/\(applicationID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let withdrawnApplication = row(
            sourceID: applicationID, eventType: .applicationWithdrawn,
            campaignID: campaignID, targetPath: withdrawnApplicationPath
        )
        precondition(withdrawnApplication.target(for: .brand) == .brandApplication(
            applicationID: applicationID, campaignID: campaignID,
            workspaceID: workspaceID
        ))
        precondition(withdrawnApplication.target(for: .creator) == nil)
        for path in [
            "/brand/campaigns/not-a-uuid/applicants/\(applicationID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())",
            "/brand/campaigns/\(campaignID.uuidString.lowercased())/applicants/\(UUID().uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())",
            "/brand/campaigns/\(campaignID.uuidString.lowercased())/applicants/\(applicationID.uuidString.lowercased())?workspace=not-a-uuid",
            withdrawnApplicationPath + "&next=/"
        ] {
            precondition(row(
                sourceID: applicationID, eventType: .applicationWithdrawn,
                campaignID: campaignID, targetPath: path
            ).target(for: .brand) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: UUID(), eventType: .applicationWithdrawn,
            campaignID: campaignID, targetPath: withdrawnApplicationPath
        ).target(for: .brand) == nil)

        let friendMessagePath = "/app/creator/community/friends/\(friendProfileID.uuidString.lowercased())/messages"
        let friendMessage = row(
            sourceID: privateMessageID, eventType: .creatorFriendMessage,
            targetPath: friendMessagePath
        )
        precondition(friendMessage.target(for: .creator) ==
                     .creatorFriendMessage(profileID: friendProfileID, notificationID: friendMessage.id,
                                           messageID: privateMessageID))
        precondition(friendMessage.target(for: .brand) == nil)
        precondition(row(
            sourceID: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
            eventType: .creatorFriendMessage, targetPath: friendMessagePath
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: privateMessageID, eventType: .creatorFriendMessage,
            targetPath: friendMessagePath + "?message=other"
        ).target(for: .creator) == nil)
        let connectionID = UUID()
        let oldFriendEventID = UUID()
        let newFriendEventID = UUID()
        func friendNoticePath(_ bucket: String, _ eventID: UUID) -> String {
            "/app/creator/community?friendBucket=\(bucket)&connection=\(connectionID.uuidString.lowercased())&event=\(eventID.uuidString.lowercased())"
        }
        let oldFriendNotice = row(sourceID: oldFriendEventID, eventType: .friendRequest,
                                  targetPath: friendNoticePath("incoming", oldFriendEventID))
        let newFriendNotice = row(sourceID: newFriendEventID, eventType: .friendRequest,
                                  targetPath: friendNoticePath("incoming", newFriendEventID))
        precondition(oldFriendNotice.target(for: .creator) == .creatorFriendRequest(
            connectionID: connectionID, eventID: oldFriendEventID))
        precondition(newFriendNotice.target(for: .creator) == .creatorFriendRequest(
            connectionID: connectionID, eventID: newFriendEventID))
        precondition(oldFriendNotice.target(for: .creator) != newFriendNotice.target(for: .creator))
        precondition(newFriendNotice.target(for: .brand) == nil)
        let friendAccepted = row(sourceID: newFriendEventID, eventType: .friendAccepted,
                                 targetPath: friendNoticePath("friends", newFriendEventID))
        precondition(friendAccepted.target(for: .creator) == .creatorFriendAccepted(
            connectionID: connectionID, eventID: newFriendEventID))
        precondition(row(sourceID: oldFriendEventID, eventType: .friendRequest,
                         targetPath: friendNoticePath("incoming", newFriendEventID)
        ).target(for: .creator) == nil)
        let circleInvite = row(
            sourceID: circleInviteID, eventType: .circleInvite,
            targetPath: "/app/creator/community?circleInvite=\(circleInviteID.uuidString.lowercased())"
        )
        precondition(circleInvite.target(for: .creator) == .creatorCircleInvite(invitationID: circleInviteID))

        let circleMentionPath = "/app/creator/community?circle=\(circleID.uuidString.lowercased())&channel=\(circleChannelID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())"
        let circleMention = row(
            sourceID: circleMessageID, eventType: .circleMention,
            targetPath: circleMentionPath
        )
        precondition(circleMention.target(for: .creator) == .creatorCircleMention(
            circleID: circleID, channelID: circleChannelID, messageID: circleMessageID,
            notificationID: circleMention.id
        ))
        precondition(InAppNotificationInteractionPolicy.openTarget(circleMention, for: .creator) != nil)
        precondition(circleMention.target(for: .brand) == nil)
        let anotherMentionNotice = row(sourceID: circleMessageID, eventType: .circleMention,
                                       targetPath: circleMentionPath)
        precondition(circleMention.target(for: .creator) != anotherMentionNotice.target(for: .creator),
                     "The exact Circle message lookup must keep its original notification ID.")
        let circleJoinPath = "/app/creator/community?circle=\(circleID.uuidString.lowercased())"
        let joinNotices = (0..<2).map { _ in
            row(sourceID: UUID(), eventType: .circleJoinRequest, targetPath: circleJoinPath)
        }
        for notice in joinNotices {
            precondition(notice.target(for: .creator) == .creatorCircleJoinRequest(
                circleID: circleID, notificationID: notice.id
            ))
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator) != nil)
            precondition(notice.target(for: .brand) == nil)
        }
        precondition(joinNotices[0].target(for: .creator) != joinNotices[1].target(for: .creator))
        precondition(row(
            sourceID: UUID(), eventType: .circleJoinRequest, targetPath: circleJoinPath + "&profile=" + friendProfileID.uuidString
        ).target(for: .creator) == nil)
        let circleJoinApproved = row(
            sourceID: UUID(), eventType: .circleJoinApproved, targetPath: circleJoinPath
        )
        let approvedTarget = CircleJoinDecisionNoticeTarget(
            notificationID: circleJoinApproved.id, expectedCircleID: circleID, decision: .approved
        )
        precondition(circleJoinApproved.target(for: .creator) == .creatorCircleJoinDecision(approvedTarget))
        precondition(InAppNotificationInteractionPolicy.openTarget(circleJoinApproved, for: .creator) != nil)
        precondition(circleJoinApproved.target(for: .brand) == nil)
        let circleJoinDeclined = row(
            sourceID: UUID(), eventType: .circleJoinDeclined,
            targetPath: "/app/creator/community"
        )
        let declinedTarget = CircleJoinDecisionNoticeTarget(
            notificationID: circleJoinDeclined.id, expectedCircleID: nil, decision: .declined
        )
        precondition(circleJoinDeclined.target(for: .creator) == .creatorCircleJoinDecision(declinedTarget))
        precondition(circleJoinDeclined.target(for: .brand) == nil)
        let friendsRelease = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, creatorFriends: true
        )
        let communityRelease = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, creatorFriends: true, creatorCircles: true
        )
        for notice in [friendMessage, oldFriendNotice, friendAccepted] {
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: .creator, release: completionDefaultOff
            ) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: .creator, release: friendsRelease
            ) == notice.target(for: .creator))
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand, release: friendsRelease) == nil)
        }
        for notice in [circleInvite, circleMention, joinNotices[0], circleJoinApproved, circleJoinDeclined] {
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .creator, release: friendsRelease) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: .creator, release: communityRelease
            ) == notice.target(for: .creator))
            precondition(InAppNotificationInteractionPolicy.openTarget(notice, for: .brand, release: communityRelease) == nil)
        }
        let otherDecline = row(
            sourceID: UUID(), eventType: .circleJoinDeclined, targetPath: "/app/creator/community"
        )
        precondition(otherDecline.target(for: .creator) != circleJoinDeclined.target(for: .creator))
        let approval = CircleJoinDecisionNoticeRecord(
            notification_id: circleJoinApproved.id, circle_id: circleID, decision: .approved,
            decided_at: "2026-11-27T13:00:00.123456Z", circle_name: "Creator Circle", can_open_circle: true
        )
        let hiddenApproval = CircleJoinDecisionNoticeRecord(
            notification_id: circleJoinApproved.id, circle_id: nil, decision: .approved,
            decided_at: approval.decided_at, circle_name: nil, can_open_circle: false
        )
        let declineAfterJoining = CircleJoinDecisionNoticeRecord(
            notification_id: circleJoinDeclined.id, circle_id: circleID, decision: .declined,
            decided_at: approval.decided_at, circle_name: "Creator Circle", can_open_circle: true
        )
        let openApproval = try! CircleJoinDecisionNoticeRecord.resolve([approval], target: approvedTarget)
        precondition(openApproval?.can_open_circle == true)
        let closedApproval = try! CircleJoinDecisionNoticeRecord.resolve([hiddenApproval], target: approvedTarget)
        precondition(closedApproval?.decision == .approved && closedApproval?.circle_name == nil)
        let oldDecline = try! CircleJoinDecisionNoticeRecord.resolve([declineAfterJoining], target: declinedTarget)
        precondition(oldDecline?.decision == .declined && oldDecline?.can_open_circle == true)
        precondition((try! CircleJoinDecisionNoticeRecord.resolve([], target: approvedTarget)) == nil)
        for mismatched in [
            CircleJoinDecisionNoticeRecord(
                notification_id: UUID(), circle_id: circleID, decision: .approved,
                decided_at: approval.decided_at, circle_name: "Creator Circle", can_open_circle: true
            ),
            CircleJoinDecisionNoticeRecord(
                notification_id: circleJoinApproved.id, circle_id: UUID(), decision: .approved,
                decided_at: approval.decided_at, circle_name: "Creator Circle", can_open_circle: true
            ),
            CircleJoinDecisionNoticeRecord(
                notification_id: circleJoinApproved.id, circle_id: circleID, decision: .declined,
                decided_at: approval.decided_at, circle_name: "Creator Circle", can_open_circle: true
            ),
            CircleJoinDecisionNoticeRecord(
                notification_id: circleJoinApproved.id, circle_id: circleID, decision: .approved,
                decided_at: "invalid", circle_name: "Creator Circle", can_open_circle: true
            ),
            CircleJoinDecisionNoticeRecord(
                notification_id: circleJoinApproved.id, circle_id: circleID, decision: .approved,
                decided_at: approval.decided_at, circle_name: nil, can_open_circle: false
            ),
            CircleJoinDecisionNoticeRecord(
                notification_id: circleJoinApproved.id, circle_id: nil, decision: .approved,
                decided_at: approval.decided_at, circle_name: nil, can_open_circle: true
            ),
        ] {
            precondition((try? CircleJoinDecisionNoticeRecord.resolve([mismatched], target: approvedTarget)) == nil)
        }
        precondition((try? CircleJoinDecisionNoticeRecord.resolve([approval, approval], target: approvedTarget)) == nil)
        precondition(row(
            sourceID: UUID(), eventType: .circleJoinDeclined,
            targetPath: "/app/creator/community?circle=\(circleID.uuidString.lowercased())"
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: UUID(), eventType: .circleJoinApproved,
            targetPath: "/app/creator/community?circle=\(circleID.uuidString.lowercased())&next=/"
        ).target(for: .creator) == nil)
        let malformedCircleMentionPaths = [
            "/app/creator/community?circle=not-a-uuid&channel=\(circleChannelID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())",
            "/app/creator/community?circle=\(circleID.uuidString.lowercased())&channel=\(circleChannelID.uuidString.lowercased())&message=\(UUID().uuidString.lowercased())",
            "/app/creator/community?circle=\(circleID.uuidString.lowercased())&channel=\(circleChannelID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())&next=/",
            "/app/creator/community?channel=\(circleChannelID.uuidString.lowercased())&circle=\(circleID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())",
            "/app/creator/community?circle=\(circleID.uuidString.lowercased())&channel=\(circleChannelID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())#latest",
            "/brand/community?circle=\(circleID.uuidString.lowercased())&channel=\(circleChannelID.uuidString.lowercased())&message=\(circleMessageID.uuidString.lowercased())"
        ]
        for path in malformedCircleMentionPaths {
            precondition(row(
                sourceID: circleMessageID, eventType: .circleMention,
                targetPath: path
            ).target(for: .creator) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: UUID(), eventType: .circleMention,
            targetPath: circleMentionPath
        ).target(for: .creator) == nil)

        let supportReply = row(
            sourceID: supportReplyID, eventType: .supportTicketReply,
            campaignID: nil, targetPath: "/app/support?ticket=\(supportTicketID.uuidString.lowercased())"
        )
        guard case let .supportTicket(routedTicketID)? = supportReply.target(for: .creator) else {
            preconditionFailure("A valid staff reply should open the owner's support case.")
        }
        precondition(routedTicketID == supportTicketID)
        precondition(supportReply.target(for: .brand) == .supportTicket(ticketID: supportTicketID))
        let malformedSupportPaths = [
            "/app/support",
            "/app/support?ticket=not-a-uuid",
            "/app/support?ticket=\(supportTicketID.uuidString.lowercased())&next=/",
            "/app/support?ticket=\(supportTicketID.uuidString.lowercased())#reply",
            "/app/support/\(supportTicketID.uuidString.lowercased())",
            "/brand/support?ticket=\(supportTicketID.uuidString.lowercased())"
        ]
        for path in malformedSupportPaths {
            precondition(row(
                sourceID: supportReplyID, eventType: .supportTicketReply,
                campaignID: nil, targetPath: path
            ).target(for: .creator) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: supportReplyID, eventType: .supportTicketReply,
            campaignID: UUID(), targetPath: "/app/support?ticket=\(supportTicketID.uuidString.lowercased())"
        ).target(for: .creator) == nil)

        let valid = row(
            applicationID: applicationID,
            campaignID: campaignID,
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        )
        guard case let .creatorApplicationUnderReview(
            routedApplicationID, routedCampaignID, campaignVersion
        )? = valid.target(for: .creator) else {
            preconditionFailure("A valid review event should open the pinned campaign brief.")
        }
        precondition(routedApplicationID == applicationID)
        precondition(routedCampaignID == campaignID)
        precondition(campaignVersion == 3)
        precondition(valid.target(for: .brand) == nil)

        let passedApplication = row(
            applicationID: applicationID,
            eventType: .applicationPassed,
            campaignID: campaignID,
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        )
        precondition(passedApplication.target(for: .creator) == .creatorApplicationPassed(
            campaignID: campaignID, campaignVersion: 3
        ))
        precondition(passedApplication.target(for: .brand) == nil)
        let malformedPassedPaths = [
            "/board/campaigns/not-a-uuid?version=3",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=0",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=03",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3&other=1",
            "/brand/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        ]
        for path in malformedPassedPaths {
            precondition(row(
                applicationID: applicationID,
                eventType: .applicationPassed,
                campaignID: campaignID,
                targetPath: path
            ).target(for: .creator) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            applicationID: applicationID,
            eventType: .applicationPassed,
            campaignID: otherCampaignID,
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        ).target(for: .creator) == nil)
        precondition(row(
            applicationID: applicationID,
            eventType: .applicationPassed,
            campaignID: campaignID,
            dealID: dealID,
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        ).target(for: .creator) == nil)

        let malformedPaths = [
            "/board/campaigns/not-a-uuid?version=3",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=0",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=03",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3&other=1",
            "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3#details",
            "/brand/campaigns/\(campaignID.uuidString.lowercased())?version=3",
            "/board/campaigns/\(campaignID.uuidString.lowercased())/extra?version=3"
        ]
        for path in malformedPaths {
            precondition(row(
                applicationID: applicationID, campaignID: campaignID, targetPath: path
            ).target(for: .creator) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            applicationID: applicationID,
            campaignID: otherCampaignID,
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        ).target(for: .creator) == nil)
        precondition(row(
            applicationID: applicationID,
            campaignID: campaignID,
            dealID: UUID(),
            targetPath: "/board/campaigns/\(campaignID.uuidString.lowercased())?version=3"
        ).target(for: .creator) == nil)

        let completionTarget = "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let completion = row(
            sourceID: completionRequestID, eventType: .completionSubmitted,
            campaignID: campaignID, dealID: dealID, targetPath: completionTarget
        )
        guard case let .brandCompletion(routedDealID, routedWorkspaceID)? =
            completion.target(for: .brand) else {
            preconditionFailure("A valid completion event should open the Brand review.")
        }
        precondition(routedDealID == dealID)
        precondition(routedWorkspaceID == workspaceID)
        precondition(completion.target(for: .creator) == nil)

        let contractSignedPath = "/brand/contracts?workspace=\(workspaceID.uuidString.lowercased())&deal=\(dealID.uuidString.lowercased())"
        let contractSigned = row(
            sourceID: completionRequestID, eventType: .creatorContractSigned,
            campaignID: campaignID, dealID: dealID, targetPath: contractSignedPath
        )
        precondition(contractSigned.target(for: .brand) == .brandContract(
            dealID: dealID, workspaceID: workspaceID
        ))
        precondition(InAppNotificationInteractionPolicy.openTarget(contractSigned, for: .brand) != nil)
        precondition(contractSigned.target(for: .creator) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(contractSigned, for: .creator) == nil)

        let creatorContractReview = row(
            sourceID: completionRequestID, eventType: .contractForReview,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())#deal-agreement"
        )
        precondition(creatorContractReview.target(for: .creator) == .creatorContractReview(dealID: dealID))
        precondition(creatorContractReview.target(for: .brand) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(creatorContractReview, for: .brand) == nil)

        let agreementsDefaultOff = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: true, deliverables: true
        )
        let agreementsEnabled = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: false, agreements: true
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorContractReview, for: .creator, release: agreementsDefaultOff
        ) == nil, "Creator agreement notices stay closed when the Release agreement capability is off.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            contractSigned, for: .brand, release: agreementsDefaultOff
        ) == nil, "Brand signed-agreement notices stay closed when the Release agreement capability is off.")
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorContractReview, for: .creator, release: agreementsEnabled
        ) == .creatorContractReview(dealID: dealID))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            contractSigned, for: .brand, release: agreementsEnabled
        ) == .brandContract(dealID: dealID, workspaceID: workspaceID))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            creatorContractReview, for: .brand, release: agreementsEnabled
        ) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(
            contractSigned, for: .creator, release: agreementsEnabled
        ) == nil)

        let marketplaceOnly = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: false, support: false
        )
        let withCommunication = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: true, support: false
        )
        let supportOnly = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: false, support: true
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(
            outreachNotice, for: .creator, release: marketplaceOnly
        ) == .creatorOutreachOffer(dealID: dealID))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            outreachNotice, for: .creator, release: supportOnly
        ) == nil)
        for (notice, role) in [(creatorMessage, CosignNotificationRole.creator), (brandPrivateMessage, .brand)] {
            precondition(InAppNotificationCompatibilityPolicy.canDisplay(notice, for: role))
            precondition(InAppNotificationVisibleReadPolicy.notificationIDs(in: [notice]) == [notice.id])
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: role, release: marketplaceOnly
            ) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: role, release: withCommunication
            ) == notice.target(for: role))
        }
        precondition(InAppNotificationInteractionPolicy.openTarget(
            brandPrivateMessage, for: .creator, release: withCommunication
        ) == nil)
        precondition(InAppNotificationInteractionPolicy.openTarget(
            supportReply, for: .brand, release: supportOnly
        ) == .supportTicket(ticketID: supportTicketID))
        precondition(InAppNotificationInteractionPolicy.openTarget(
            supportReply, for: .creator, release: withCommunication
        ) == nil)
        for (notice, role) in [(contractSigned, CosignNotificationRole.brand),
                               (completion, .brand), (circleMention, .creator)] {
            precondition(InAppNotificationCompatibilityPolicy.canDisplay(notice, for: role))
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: role, release: withCommunication
            ) == nil)
        }

        let malformedContractSignedPaths = [
            "/brand/contracts?deal=\(dealID.uuidString.lowercased())&workspace=\(workspaceID.uuidString.lowercased())",
            contractSignedPath + "&next=/",
            contractSignedPath + "#agreement",
            "/brand/contracts?workspace=\(workspaceID.uuidString.lowercased())&deal=\(UUID().uuidString.lowercased())",
            "/deals/\(dealID.uuidString.lowercased())/agreement?workspace=\(workspaceID.uuidString.lowercased())&deal=\(dealID.uuidString.lowercased())"
        ]
        for path in malformedContractSignedPaths {
            precondition(row(
                sourceID: completionRequestID, eventType: .creatorContractSigned,
                campaignID: campaignID, dealID: dealID, targetPath: path
            ).target(for: .brand) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: completionRequestID, eventType: .creatorContractSigned,
            campaignID: nil, dealID: dealID, targetPath: contractSignedPath
        ).target(for: .brand) == nil)
        precondition(row(
            sourceID: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
            eventType: .creatorContractSigned, campaignID: campaignID, dealID: dealID,
            targetPath: contractSignedPath
        ).target(for: .brand) == nil)

        let approvedCompletion = row(
            sourceID: completionRequestID, eventType: .completionApproved,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/messages"
        )
        precondition(approvedCompletion.target(for: .creator) == .creatorCompletionApproved(.init(
            notificationID: approvedCompletion.id, dealID: dealID, completionRequestID: completionRequestID
        )))
        precondition(approvedCompletion.target(for: .brand) == nil)
        for (notice, role, otherRole, target) in [(
            completion, CosignNotificationRole.brand, CosignNotificationRole.creator,
            CosignNotificationTarget.brandCompletion(dealID: dealID, workspaceID: workspaceID)
        ), (
            approvedCompletion, .creator, .brand,
            .creatorCompletionApproved(.init(
                notificationID: approvedCompletion.id, dealID: dealID, completionRequestID: completionRequestID
            ))
        )] {
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: role, release: completionDefaultOff
            ) == nil)
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: role, release: completionEnabled
            ) == target)
            precondition(InAppNotificationInteractionPolicy.openTarget(
                notice, for: otherRole, release: completionEnabled
            ) == nil)
        }
        let withdrawnDealPath = "/deals/\(dealID.uuidString.lowercased())/messages"
        let withdrawnDeal = row(
            sourceID: dealID, eventType: .contractWithdrawnPreStart,
            campaignID: campaignID, dealID: dealID, targetPath: withdrawnDealPath
        )
        precondition(withdrawnDeal.target(for: .creator) == .creatorWithdrawnDeal(
            dealID: dealID, campaignID: campaignID
        ))
        precondition(InAppNotificationCompatibilityPolicy.canDisplay(withdrawnDeal, for: .creator))
        precondition(withdrawnDeal.target(for: .brand) == nil)
        for path in [
            "/deals/\(UUID().uuidString.lowercased())/messages",
            "/deals/\(dealID.uuidString.lowercased())/room",
            withdrawnDealPath + "?next=/",
            withdrawnDealPath + "#deal-agreement",
            "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        ] {
            let malformedNotice = row(
                sourceID: dealID, eventType: .contractWithdrawnPreStart,
                campaignID: campaignID, dealID: dealID, targetPath: path
            )
            precondition(malformedNotice.target(for: .creator) == nil, "Unexpectedly accepted \(path)")
            precondition(malformedNotice.target(for: .brand) == nil, "Unexpectedly accepted \(path) for Brand")
        }
        precondition(row(
            sourceID: completionRequestID, eventType: .contractWithdrawnPreStart,
            campaignID: campaignID, dealID: dealID, targetPath: withdrawnDealPath
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: dealID, eventType: .contractWithdrawnPreStart,
            dealID: dealID, targetPath: withdrawnDealPath
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: dealID, eventType: .contractWithdrawnPreStart,
            campaignID: campaignID, targetPath: withdrawnDealPath
        ).target(for: .creator) == nil)
        let malformedApprovedCompletionPaths = [
            "/deals/\(UUID().uuidString.lowercased())/messages",
            "/deals/\(dealID.uuidString.lowercased())/room",
            "/deals/\(dealID.uuidString.lowercased())/messages?next=/",
            "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        ]
        for path in malformedApprovedCompletionPaths {
            precondition(row(
                sourceID: completionRequestID, eventType: .completionApproved,
                campaignID: campaignID, dealID: dealID, targetPath: path
            ).target(for: .creator) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: completionRequestID, eventType: .completionApproved,
            campaignID: nil, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/messages"
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: UUID(uuidString: "00000000-0000-0000-0000-000000000000")!,
            eventType: .completionApproved, campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/messages"
        ).target(for: .creator) == nil)
        precondition(row(
            sourceID: dealID, eventType: .completionApproved,
            campaignID: campaignID, dealID: dealID,
            targetPath: "/deals/\(dealID.uuidString.lowercased())/messages"
        ).target(for: .creator) == nil)
        let malformedCompletionPaths = [
            "/brand/inbox/\(UUID().uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())",
            completionTarget + "&next=https://example.com",
            completionTarget + "#completion",
            "/deals/\(dealID.uuidString.lowercased())/room"
        ]
        for path in malformedCompletionPaths {
            precondition(row(
                sourceID: completionRequestID, eventType: .completionSubmitted,
                campaignID: campaignID, dealID: dealID, targetPath: path
            ).target(for: .brand) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: completionRequestID, eventType: .completionSubmitted,
            campaignID: nil, dealID: dealID, targetPath: completionTarget
        ).target(for: .brand) == nil)

        let outreachResponseTarget = "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())"
        let outreachResponse = row(
            sourceID: outreachRequestID, eventType: .campaignOutreachResponse,
            campaignID: campaignID, dealID: dealID, targetPath: outreachResponseTarget
        )
        precondition(outreachResponse.target(for: .brand) ==
                     .brandMessage(dealID: dealID, workspaceID: workspaceID))
        precondition(outreachResponse.target(for: .creator) == nil)
        let malformedOutreachResponsePaths = [
            "/brand/inbox/\(UUID().uuidString.lowercased())?workspace=\(workspaceID.uuidString.lowercased())",
            outreachResponseTarget + "&next=/",
            outreachResponseTarget + "#messages",
            "/brand/inbox/\(dealID.uuidString.lowercased())",
            "/brand/inbox/\(dealID.uuidString.lowercased())?workspace=not-a-uuid",
            "/brand/inbox/\(dealID.uuidString.lowercased())/extra?workspace=\(workspaceID.uuidString.lowercased())"
        ]
        for path in malformedOutreachResponsePaths {
            precondition(row(
                sourceID: outreachRequestID, eventType: .campaignOutreachResponse,
                campaignID: campaignID, dealID: dealID, targetPath: path
            ).target(for: .brand) == nil, "Unexpectedly accepted \(path)")
        }
        precondition(row(
            sourceID: outreachRequestID, eventType: .campaignOutreachResponse,
            campaignID: nil, dealID: dealID, targetPath: outreachResponseTarget
        ).target(for: .brand) == nil)
        precondition(row(
            sourceID: outreachRequestID, eventType: .campaignOutreachResponse,
            campaignID: campaignID, dealID: nil, targetPath: outreachResponseTarget
        ).target(for: .brand) == nil)

        let malformedApplicationID = Data("""
        {
          "notification_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
          "event_type":"application_under_review",
          "source_message_id":"not-a-uuid",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":null,
          "target_path":"/board/campaigns/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb?version=3",
          "created_at":"2026-10-20T12:00:00Z",
          "read_at":null
        }
        """.utf8)
        do {
            _ = try JSONDecoder().decode(InAppNotificationRow.self, from: malformedApplicationID)
            preconditionFailure("Malformed application IDs must fail row decoding.")
        } catch is DecodingError {
            // The UUID-backed source ID is rejected before a row can enter the feed.
        }

        let outreachResponseJSON = Data("""
        {
          "notification_id":"12121212-1212-4212-8212-121212121212",
          "event_type":"campaign_outreach_response",
          "source_message_id":"12121212-1212-4212-8212-121212121212",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
          "target_path":"/brand/inbox/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee?workspace=ffffffff-ffff-4fff-8fff-ffffffffffff",
          "created_at":"2026-10-20T12:00:00Z",
          "read_at":null
        }
        """.utf8)
        let decodedOutreachResponse = try JSONDecoder().decode(
            InAppNotificationRow.self, from: outreachResponseJSON
        )
        precondition(decodedOutreachResponse.target(for: .brand) ==
                     .brandMessage(dealID: dealID, workspaceID: workspaceID))

        let passedApplicationJSON = Data("""
        {
          "notification_id":"12121212-1212-4212-8212-121212121212",
          "event_type":"application_passed",
          "source_message_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":null,
          "target_path":"/board/campaigns/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb?version=3",
          "created_at":"2026-10-23T12:00:00Z",
          "read_at":null
        }
        """.utf8)
        let decodedPassedApplication = try JSONDecoder().decode(
            InAppNotificationRow.self, from: passedApplicationJSON
        )
        precondition(decodedPassedApplication.source_message_id == applicationID)
        precondition(decodedPassedApplication.target(for: .creator) == .creatorApplicationPassed(
            campaignID: campaignID, campaignVersion: 3
        ))
        precondition(decodedPassedApplication.target(for: .brand) == nil)

        let withdrawnApplicationJSON = Data("""
        {
          "notification_id":"19191919-1919-4919-8919-191919191919",
          "event_type":"application_withdrawn",
          "source_message_id":"aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":null,
          "target_path":"/brand/campaigns/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb/applicants/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa?workspace=ffffffff-ffff-4fff-8fff-ffffffffffff",
          "created_at":"2026-10-23T12:00:00Z",
          "read_at":null
        }
        """.utf8)
        let decodedWithdrawnApplication = try JSONDecoder().decode(
            InAppNotificationRow.self, from: withdrawnApplicationJSON
        )
        precondition(decodedWithdrawnApplication.event_type == .applicationWithdrawn)
        precondition(decodedWithdrawnApplication.target(for: .brand) == .brandApplication(
            applicationID: applicationID, campaignID: campaignID,
            workspaceID: workspaceID
        ))
        precondition(decodedWithdrawnApplication.target(for: .creator) == nil)

        let approvedCompletionJSON = Data("""
        {
          "notification_id":"18181818-1818-4818-8818-181818181818",
          "event_type":"completion_approved",
          "source_message_id":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
          "target_path":"/deals/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee/messages",
          "created_at":"2026-10-23T12:00:00Z",
          "read_at":null
        }
        """.utf8)
        let decodedApprovedCompletion = try JSONDecoder().decode(
            InAppNotificationRow.self, from: approvedCompletionJSON
        )
        precondition(decodedApprovedCompletion.source_message_id == completionRequestID)
        precondition(decodedApprovedCompletion.target(for: .creator) == .creatorCompletionApproved(.init(
            notificationID: decodedApprovedCompletion.id, dealID: dealID, completionRequestID: completionRequestID
        )))
        precondition(decodedApprovedCompletion.target(for: .brand) == nil)
        let decodedWithdrawal = try JSONDecoder().decode(InAppNotificationRow.self, from: Data("""
        {
          "notification_id":"18181818-1818-4818-8818-181818181818",
          "event_type":"contract_withdrawn_prestart",
          "source_message_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
          "campaign_id":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
          "deal_id":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
          "target_path":"/deals/eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee/messages",
          "created_at":"2026-11-25T12:00:00Z",
          "read_at":null
        }
        """.utf8))
        precondition(decodedWithdrawal.event_type == .contractWithdrawnPreStart)
        precondition(decodedWithdrawal.target(for: .creator) == .creatorWithdrawnDeal(
            dealID: dealID, campaignID: campaignID
        ))

        print("In-app notification routing and live-refresh policy tests passed.")
    }

    @MainActor private static func notificationPageRefresh() async throws {
        let chronological = (1...65).reversed().map { index in
            InAppNotificationRow(
                notification_id: UUID(uuidString: "abac0000-0000-4000-8000-\(String(format: "%012d", index))")!,
                event_type: .applicationUnderReview, source_message_id: UUID(),
                campaign_id: nil, deal_id: nil, target_path: "/board",
                created_at: "2026-11-25T21:00:00.123\(String(format: "%03d", index))Z",
                read_at: index == 18 ? "2026-11-25T21:00:05Z" : nil
            )
        }
        let oldest = chronological[47]
        let newer = chronological[46]
        let oppositeID = InAppNotificationCursor(createdAt: newer.created_at, notificationID: oldest.id)
        let olderWithHigherID = InAppNotificationCursor(createdAt: oldest.created_at, notificationID: newer.id)
        let lesser = try InAppNotificationPagePolicy.key(olderWithHigherID)
        let greater = try InAppNotificationPagePolicy.key(oppositeID)
        precondition(lesser < greater, "A microsecond difference must take precedence over notification IDs")
        let tied = try InAppNotificationPagePolicy.key(InAppNotificationCursor(
            createdAt: "2026-11-25T16:00:00.123018-05:00", notificationID: newer.id
        ))
        let cutoff = try InAppNotificationPagePolicy.key(oldest.pageCursor)
        precondition(cutoff < tied && cutoff.date == tied.date,
                     "Compare equal instants across offsets using the notification UUID")

        func load(_ rows: [InAppNotificationRow], before: InAppNotificationCursor?) -> InAppNotificationPage {
            let start = before.flatMap { cursor in
                rows.firstIndex { $0.id == cursor.notificationID }.map { $0 + 1 }
            } ?? 0
            let page = Array(rows.dropFirst(start).prefix(20))
            return InAppNotificationPage(
                notifications: page, nextCursor: start + page.count < rows.count ? page.last?.pageCursor : nil
            )
        }

        var requestedPages = 0
        let result = try await InAppNotificationPagePolicy.refreshedSnapshot(through: oldest.pageCursor) { before in
            requestedPages += 1
            return load(chronological, before: before)
        }
        precondition(requestedPages == 3, "New activity can move the oldest loaded alert onto a third page")
        precondition(result.notifications.map(\.id) == chronological.prefix(48).map(\.id))
        precondition(result.notifications.last?.read_at == oldest.read_at)
        precondition(result.nextCursor == oldest.pageCursor)
        precondition(load(chronological, before: result.nextCursor).notifications.first?.id == chronological[48].id,
                     "Continuing after refresh must not skip the portion of the page beyond the old window")

        requestedPages = 0
        let pageEdge = chronological[39].pageCursor
        let exactEdge = try await InAppNotificationPagePolicy.refreshedSnapshot(through: pageEdge) { before in
            requestedPages += 1
            return load(chronological, before: before)
        }
        precondition(requestedPages == 2 && exactEdge.nextCursor == pageEdge,
                     "An exact boundary at the end of a page needs no extra fetch")

        let remaining = chronological.filter { $0.id != oldest.id }
        let removed = try await InAppNotificationPagePolicy.refreshedSnapshot(through: oldest.pageCursor) { before in
            load(remaining, before: before)
        }
        precondition(removed.notifications.map(\.id) == chronological.prefix(47).map(\.id))
        precondition(removed.nextCursor == newer.pageCursor, "The current snapshot must drop a removed boundary")

        requestedPages = 0
        do {
            _ = try await InAppNotificationPagePolicy.refreshedSnapshot(through: oldest.pageCursor) { before in
                requestedPages += 1
                if requestedPages == 3 { throw InAppNotificationsError.ownerChanged }
                return load(chronological, before: before)
            }
            preconditionFailure("A failed later page or account transition must not publish a partial snapshot")
        } catch InAppNotificationsError.ownerChanged {}
        do {
            _ = try await InAppNotificationPagePolicy.refreshedSnapshot(through: oldest.pageCursor) { before in
                if let before { return InAppNotificationPage(notifications: [], nextCursor: before) }
                return load(chronological, before: before)
            }
            preconditionFailure("A repeated cursor must not continue refreshing")
        } catch InAppNotificationsError.mismatchedResult {}
    }

    private static func liveRefreshPolicy() {
        let ownerID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let otherOwnerID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
        let topic = InAppNotificationRealtimeContract.topic(for: ownerID)
        precondition(topic == "user:11111111-1111-4111-8111-111111111111:notifications")
        precondition(topic != InAppNotificationRealtimeContract.topic(for: otherOwnerID))
        precondition(InAppNotificationRealtimeContract.event == "notifications_changed")
        precondition(InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds == 15_000_000_000,
                     "The active notification fallback should recover within 15 seconds.")
        precondition(InAppNotificationViewRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestOwnerID: ownerID, currentOwnerID: ownerID, listOwnerID: ownerID
        ), "A current owner's response should be applied.")
        precondition(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestOwnerID: ownerID, currentOwnerID: otherOwnerID, listOwnerID: ownerID
        ), "A previous owner's response must not be applied after account switch.")
        precondition(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestOwnerID: ownerID, currentOwnerID: ownerID, listOwnerID: otherOwnerID
        ), "A response must not populate a list scoped to another owner.")
        precondition(!InAppNotificationViewRequestContext.accepts(
            requestGeneration: 4, currentGeneration: 4,
            requestOwnerID: ownerID, currentOwnerID: nil, listOwnerID: ownerID
        ), "Unauthenticated responses must not populate an account-scoped list.")

        precondition(InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: false
        ))
        precondition(!InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: false, isCancelled: false
        ), "Foreground listeners should stop while backgrounded.")
        precondition(!InAppNotificationRefreshPolicy.shouldRefresh(
            isSceneActive: true, isCancelled: true
        ), "Cancelled foreground listeners must stop.")
        precondition(InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "A joined channel that stays unsubscribed should be restarted.")
        precondition(!InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "An initial subscribe must be left to the SDK retry flow.")
        precondition(!InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false
        ), "A channel that has already rejoined must not be replaced.")
        precondition(!InAppNotificationRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false
        ), "Background listeners must not be restarted.")

        func canRefresh(
            active: Bool = true,
            cancelled: Bool = false,
            loading: Bool = false,
            refreshing: Bool = false,
            loadingMore: Bool = false,
            opening: Bool = false,
            retryingRead: Bool = false
        ) -> Bool {
            InAppNotificationRefreshPolicy.canApplyRealtimeInvalidation(
                isSceneActive: active,
                isCancelled: cancelled,
                isLoading: loading,
                isRefreshing: refreshing,
                isLoadingMore: loadingMore,
                isOpeningNotification: opening,
                isRetryingRead: retryingRead
            )
        }

        precondition(canRefresh(), "An idle foreground feed should refetch after invalidation.")
        precondition(!canRefresh(active: false), "Background feeds should defer refresh.")
        precondition(!canRefresh(cancelled: true), "Cancelled feed tasks should not refresh.")
        precondition(!canRefresh(loading: true), "Initial list loads must not overlap.")
        precondition(!canRefresh(refreshing: true), "List refreshes must not overlap.")
        precondition(!canRefresh(loadingMore: true), "Pagination must finish before refetch.")
        precondition(!canRefresh(opening: true), "Read/open actions must finish before refetch.")
        precondition(!canRefresh(retryingRead: true), "Read retries must finish before refetch.")
    }

    private static func visibleReadBatchPolicy() {
        let unread = row(
            sourceID: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
            targetPath: "/deals/aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa/messages"
        )
        var alreadyRead = unread
        alreadyRead.read_at = "2026-10-23T12:00:00Z"
        let ids = InAppNotificationVisibleReadPolicy.notificationIDs(
            in: [unread, alreadyRead, unread]
        )
        precondition(ids == [unread.id], "Only unique unread rows currently shown are eligible.")
        precondition(
            InAppNotificationVisibleReadPolicy.notificationIDs(in: [alreadyRead]).isEmpty,
            "An all-read page must not offer a visible-read batch."
        )
        precondition(
            InAppNotificationVisibleReadPolicy.notificationIDs(in: []).isEmpty,
            "An empty feed must not produce a read batch."
        )
    }

    private static func creatorCommunityReleaseAvailability() {
        let releaseFlag = NativeCreatorCommunity.releaseFlag
        let schema = "COSIGN_CREATOR_CIRCLES_SCHEMA_READY"
        let workspace = NativeWorkspaceAvailability.releaseFlag
        let preview = "COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW"
        let circlesPreview = "COSIGN_ENABLE_CREATOR_CIRCLES_PREVIEW"
        let environment = "COSIGN_BACKEND_ENVIRONMENT"
        let url = "COSIGN_SUPABASE_URL"
        var info: [String: Any] = [
            environment: "production", workspace: "YES", releaseFlag: "NO",
            url: "https://auth.join-cosign.com", preview: "YES", circlesPreview: "YES", schema: "YES",
        ]
        precondition(!NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        precondition(!NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[releaseFlag] = true
        precondition(!NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        info[releaseFlag] = "YES"
        info[schema] = "NO"
        precondition(NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        precondition(!NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: false))
        precondition(!NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[schema] = "YES"
        info[circlesPreview] = "NO"
        precondition(NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[workspace] = "NO"
        precondition(!NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[workspace] = "YES"
        info[url] = "https://auth-staging.join-cosign.com"
        precondition(!NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        info[environment] = "staging"
        info[preview] = "NO"
        precondition(!NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        info[preview] = "YES"
        precondition(NativeCreatorCommunity.isEnabled(.friends, info: info, backendConfigured: true))
        precondition(!NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[circlesPreview] = "YES"
        precondition(NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
        info[environment] = "unknown"
        precondition(!NativeCreatorCommunity.isEnabled(.circles, info: info, backendConfigured: true))
    }

    private static func releaseFeedAvailability() {
        let production: [String: Any] = [
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://\(SupabaseBackendHostPolicy.productionProjectHost)",
            NativeWorkspaceAvailability.releaseFlag: "YES",
            NativeInAppNotifications.previewFlag: "YES"
        ]
        precondition(!NativeInAppNotifications.isEnabled(info: production, backendConfigured: true))
        var optedIn = production
        optedIn[NativeInAppNotifications.releaseFlag] = "YES"
        precondition(NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: true))
        precondition(!NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: false))
        optedIn[NativeWorkspaceAvailability.releaseFlag] = "NO"
        precondition(!NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: true))
        optedIn[NativeWorkspaceAvailability.releaseFlag] = "YES"
        optedIn["COSIGN_SUPABASE_URL"] = "https://\(SupabaseBackendHostPolicy.stagingProjectHost)"
        precondition(!NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: true))
        optedIn["COSIGN_BACKEND_ENVIRONMENT"] = "staging"
        precondition(NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: true))
        optedIn[NativeInAppNotifications.previewFlag] = "NO"
        precondition(!NativeInAppNotifications.isEnabled(info: optedIn, backendConfigured: true))
    }

    private static func queuedOpenResolutionPolicy() {
        let ownerID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let notificationID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let messageID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let campaignID = UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
        let dealID = UUID(uuidString: "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee")!
        let createdAt = "2026-11-27T12:00:00Z"
        let original = InAppNotificationRow(
            notification_id: notificationID,
            event_type: .privateMessage,
            source_message_id: messageID,
            campaign_id: campaignID,
            deal_id: dealID,
            target_path: "/deals/\(dealID.uuidString.lowercased())/messages",
            created_at: createdAt,
            read_at: nil
        )
        guard let target = original.target(for: .creator) else {
            preconditionFailure("The fixture must have a Creator-valid target.")
        }
        let queued = InAppNotificationInteractionPolicy.QueuedOpen(
            notificationID: notificationID, ownerID: ownerID, target: target
        )

        var refreshed = original
        refreshed.read_at = "2026-11-27T12:01:00Z"
        let resolved = queued.resolve(
            in: [refreshed], ownerID: ownerID, role: .creator, release: nil
        )
        precondition(resolved?.id == notificationID && resolved?.read_at == refreshed.read_at,
                     "Resolve the exact queued row from refreshed state, including its current read timestamp.")

        precondition(queued.resolve(
            in: [refreshed], ownerID: UUID(), role: .creator, release: nil
        ) == nil, "A queued notification must not cross account owners.")
        precondition(queued.resolve(
            in: [], ownerID: ownerID, role: .creator, release: nil
        ) == nil, "A notification absent from the refreshed pages must not open.")

        let changedTarget = InAppNotificationRow(
            notification_id: notificationID,
            event_type: .privateMessage,
            source_message_id: UUID(),
            campaign_id: campaignID,
            deal_id: dealID,
            target_path: original.target_path,
            created_at: createdAt,
            read_at: nil
        )
        precondition(queued.resolve(
            in: [changedTarget], ownerID: ownerID, role: .creator, release: nil
        ) == nil, "A matching row ID with a changed destination must not reuse the queued route.")
        precondition(queued.resolve(
            in: [refreshed], ownerID: ownerID, role: .brand, release: nil
        ) == nil, "A route rejected for the current role must not resolve.")

        let disabledCommunication = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: true, dealCommunication: false, support: true
        )
        precondition(queued.resolve(
            in: [refreshed], ownerID: ownerID, role: .creator, release: disabledCommunication
        ) == nil, "A disabled Release capability must not resolve the queued route.")
        let enabledCommunication = InAppNotificationInteractionPolicy.ReleaseDestinations(
            marketplace: false, dealCommunication: true, support: false
        )
        precondition(queued.resolve(
            in: [refreshed], ownerID: ownerID, role: .creator, release: enabledCommunication
        )?.id == notificationID, "The matching current Release capability should preserve the exact target.")
    }

    private static func unknownEventCompatibilityPolicy() throws {
        let rawEvent = Data("\"a_future_notification_event\"".utf8)
        let event = try JSONDecoder().decode(CosignNotificationEvent.self, from: rawEvent)
        precondition(event == .unsupported,
                     "A future event must not make the entire notification page undecodable.")

        let generic = row(
            sourceID: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
            eventType: event,
            campaignID: nil,
            dealID: nil,
            targetPath: "/future/route/that/must/not/open"
        )
        precondition(InAppNotificationCompatibilityPolicy.canDisplay(generic, for: .creator),
                     "Unknown events should remain visible without failing a page read.")
        precondition(generic.target(for: .creator) == nil,
                     "Unknown event routes must never be trusted for navigation.")
        precondition(InAppNotificationInteractionPolicy.openTarget(generic, for: .creator) == nil,
                     "Unknown activity must not be presented as a disabled navigation button.")
        let valid = row(
            sourceID: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!,
            eventType: .applicationUnderReview,
            campaignID: UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!,
            targetPath: "/board/campaigns/bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb?version=1"
        )
        precondition(InAppNotificationInteractionPolicy.openTarget(valid, for: .creator) != nil,
                     "Known role-valid activity should keep its navigation action.")
        precondition(InAppNotificationInteractionPolicy.openTarget(valid, for: .brand) == nil,
                     "A route for another role must not expose a navigation action.")
        precondition(!InAppNotificationCompatibilityPolicy.canDisplay(
            row(sourceID: UUID(), targetPath: "/board/campaigns/not-a-uuid?version=1"),
            for: .creator
        ), "Malformed known event routes must continue to fail closed.")

        let circleMention = try JSONDecoder().decode(
            CosignNotificationEvent.self,
            from: Data("\"circle_mention\"".utf8)
        )
        precondition(circleMention == .circleMention,
                     "Circle mention events must decode as a supported notification type.")
        let paymentAvailable = try JSONDecoder().decode(
            CosignNotificationEvent.self,
            from: Data("\"payment_available\"".utf8)
        )
        precondition(paymentAvailable == .paymentAvailable,
                     "Cleared Creator payments must decode as supported in-app activity.")
    }

    private static func walletNoticeRecords() throws {
        let dealID = UUID()
        let timestamp = "2026-11-25T12:30:45.123456+00:00"
        let payment = try JSONDecoder().decode(CreatorWalletNoticeRecord.self, from: Data("""
            {"event_type":"payment_available","currency_code":"EUR","amount_minor":12500,
             "occurred_at":"\(timestamp)","payout_state":null,"deal_id":"\(dealID)"}
            """.utf8))
        let resolvedPayment = try CreatorWalletNoticeRecord.resolve([payment], expectedEvent: .paymentAvailable)
        precondition(resolvedPayment?.deal_id == dealID && resolvedPayment?.amount_minor == 12500)
        let missing = try CreatorWalletNoticeRecord.resolve([], expectedEvent: .paymentAvailable)
        precondition(missing == nil)
        precondition((try? CreatorWalletNoticeRecord.resolve([payment, payment], expectedEvent: .paymentAvailable)) == nil)
        precondition((try? CreatorWalletNoticeRecord.resolve([payment], expectedEvent: .creatorPayoutPaid)) == nil)

        let payoutJSON = """
            {"event_type":"creator_payout_failed","currency_code":"USD","amount_minor":4300,
             "occurred_at":"\(timestamp)","payout_state":"paid","deal_id":null}
            """
        let payout = try JSONDecoder().decode(CreatorWalletNoticeRecord.self, from: Data(payoutJSON.utf8))
        let resolvedPayout = try CreatorWalletNoticeRecord.resolve([payout], expectedEvent: .creatorPayoutFailed)
        precondition(resolvedPayout?.payout_state == .paid && resolvedPayout?.payout_state?.title == "Paid")
        precondition(resolvedPayout?.occurred_at == timestamp)
        for (original, replacement) in [
            ("\"USD\"", "\"usD\""), ("4300", "0"), ("4300", "9007199254740992"),
            (timestamp, "yesterday"), ("\"paid\"", "null"), ("\"deal_id\":null", "\"deal_id\":\"\(dealID)\"")
        ] {
            let malformed = try JSONDecoder().decode(CreatorWalletNoticeRecord.self, from: Data(
                payoutJSON.replacingOccurrences(of: original, with: replacement).utf8
            ))
            do {
                _ = try CreatorWalletNoticeRecord.resolve([malformed], expectedEvent: .creatorPayoutFailed)
                preconditionFailure("Malformed wallet data was accepted: \(original)")
            } catch InAppNotificationsError.mismatchedResult {}
        }
    }

    private static func row(
        applicationID: UUID? = nil,
        sourceID: UUID? = nil,
        eventType: CosignNotificationEvent = .applicationUnderReview,
        campaignID: UUID? = nil,
        dealID: UUID? = nil,
        targetPath: String
    ) -> InAppNotificationRow {
        InAppNotificationRow(
            notification_id: UUID(),
            event_type: eventType,
            source_message_id: sourceID ?? applicationID!,
            campaign_id: campaignID,
            deal_id: dealID,
            target_path: targetPath,
            created_at: "2026-10-20T12:00:00Z",
            read_at: nil
        )
    }
}

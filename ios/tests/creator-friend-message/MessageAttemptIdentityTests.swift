import Foundation

private struct LegacyFriendMessageReportTarget: Codable {
    let ownerID: UUID
    let threadID: UUID
    let messageID: UUID
}

private struct LegacyFriendMessageReportAttempt: Codable {
    let target: LegacyFriendMessageReportTarget
    let requestID: UUID
    let reason: ContentSafetyReportReason
    let details: String
}

@main
enum MessageAttemptIdentityTests {
    static func main() async throws {
        try await FriendConversationHistoryTests.run()
        let profileID = UUID()
        let threadID = UUID()
        let attempt = CreatorFriendMessageAttempt(
            profileID: profileID,
            threadID: threadID,
            messageID: UUID(),
            body: "Retry this exact message"
        )
        let reportedMessageID = UUID()
        let reportTarget = ContentSafetyReportTarget(
            kind: .friendMessage, ownerID: profileID,
            contextID: threadID, messageID: reportedMessageID
        )
        let reportRequestID = UUID()
        let reportDetails = String(repeating: "👨‍👩‍👧‍👦", count: 150)
            + String(repeating: "x", count: 150)
        precondition(reportDetails.unicodeScalars.count == 1_200,
                     "Report input limits are measured in Unicode scalars, not grapheme clusters.")
        let reportAttempt = ContentSafetyReportAttempt(
            target: reportTarget, requestID: reportRequestID,
            reason: .unsafeContent, details: reportDetails
        )
        let decodedReport = (try? JSONEncoder().encode(reportAttempt))
            .flatMap { try? JSONDecoder().decode(ContentSafetyReportAttempt.self, from: $0) }
        precondition(reportAttempt.isValid && reportAttempt.target == reportTarget
                     && reportAttempt.requestID == reportRequestID && decodedReport == reportAttempt,
                     "A saved report preserves its exact owner, thread, message, request, and details.")
        verifyReportPayload(reportAttempt)

        let friendTargetJSON = (try? JSONEncoder().encode(reportTarget))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        precondition(Set(friendTargetJSON.keys) == Set(["ownerID", "messageID", "threadID"]),
                     "Friend target encoding must preserve the old threadID schema without kind/contextID.")
        let legacyAttempt = LegacyFriendMessageReportAttempt(
            target: LegacyFriendMessageReportTarget(
                ownerID: profileID, threadID: threadID, messageID: reportedMessageID
            ),
            requestID: reportRequestID, reason: .unsafeContent, details: "Legacy saved report"
        )
        let legacyData = try! JSONEncoder().encode(legacyAttempt)
        let decodedLegacy = try? JSONDecoder().decode(ContentSafetyReportAttempt.self, from: legacyData)
        precondition(decodedLegacy?.target == reportTarget && decodedLegacy?.requestID == reportRequestID
                     && decodedLegacy?.reason == .unsafeContent
                     && decodedLegacy?.details == "Legacy saved report",
                     "A previously saved Friend report must decode through the shared target model.")

        let dealTarget = ContentSafetyReportTarget(
            kind: .dealMessage, ownerID: profileID,
            contextID: threadID, messageID: reportedMessageID
        )
        let campaignTarget = ContentSafetyReportTarget(
            kind: .campaignMessage, ownerID: profileID,
            contextID: threadID, messageID: reportedMessageID
        )
        precondition(reportTarget != dealTarget && dealTarget != campaignTarget,
                     "Friend, Deal, and campaign-room reports stay distinct for the same UUIDs.")
        for (target, expectedKind) in [(dealTarget, "deal_message"), (campaignTarget, "campaign_message")] {
            let data = try! JSONEncoder().encode(target)
            let object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            precondition(Set(object.keys) == Set(["kind", "ownerID", "contextID", "messageID"])
                         && object["kind"] as? String == expectedKind,
                         "Non-Friend targets must encode their kind and context explicitly.")
            precondition((try! JSONDecoder().decode(ContentSafetyReportTarget.self, from: data)) == target,
                         "The previously persisted Deal and Campaign Room target schema must stay readable.")
            verifyReportPayload(ContentSafetyReportAttempt(target: target, requestID: reportRequestID,
                                                           reason: .unsafeContent, details: "Synthetic chat report"))
        }

        precondition(!ContentSafetyReportAttempt(
            target: reportTarget, requestID: reportRequestID,
            reason: .harassment, details: " \(String(repeating: "x", count: 1_200)) "
        ).isValid, "Whitespace padding cannot bypass the trimmed 1,200-scalar limit.")
        precondition(!ContentSafetyReportAttempt(
            target: reportTarget, requestID: reportRequestID,
            reason: .spam, details: ""
        ).isValid, "A report requires at least one trimmed Unicode scalar.")
        precondition(!ContentSafetyReportAttempt(
            target: reportTarget, requestID: reportRequestID,
            reason: .impersonation, details: String(repeating: "x", count: 1_201)
        ).isValid, "A report cannot exceed 1,200 Unicode scalars.")

        verifyPublicReportTargets(ownerID: profileID, contentID: reportedMessageID, contextID: threadID)

        let composed = CreatorFriendMessageAttempt(
            profileID: profileID, threadID: threadID, messageID: attempt.messageID, body: "caf\u{00E9}"
        )
        let decomposed = CreatorFriendMessageAttempt(
            profileID: profileID, threadID: threadID, messageID: attempt.messageID, body: "cafe\u{0301}"
        )
        precondition(composed != decomposed && composed.hasSameBody(as: "caf\u{00E9}"),
                     "Send recovery must match the original UTF-8 body without substituting equivalent text.")

        let requestID = UUID()
        let nextRequestID = UUID()
        precondition(CreatorFriendThreadResultPolicy.accepts(
            requestedProfileID: profileID,
            returnedProfileID: profileID,
            connectionVersion: 1
        ), "A valid thread must belong to the Creator whose profile opened it.")
        precondition(!CreatorFriendThreadResultPolicy.accepts(
            requestedProfileID: profileID,
            returnedProfileID: UUID(),
            connectionVersion: 1
        ), "A thread returned for another Creator must not be presented in this conversation.")
        precondition(!CreatorFriendThreadResultPolicy.accepts(
            requestedProfileID: profileID,
            returnedProfileID: profileID,
            connectionVersion: 0
        ), "A thread must still carry an accepted friendship version.")
        precondition(CreatorFriendConversationAccessPolicy.shouldClearPrivateHistory(
            errorCode: "42501", errorMessage: "creator_friend_thread_unavailable"
        ), "The server's explicit friendship-revoked response must clear cached private history.")
        precondition(CreatorFriendConversationAccessPolicy.shouldClearPrivateHistory(
            errorCode: "42501", errorMessage: "creator_account_unavailable"
        ), "A confirmed unavailable Creator account must also clear cached private history.")
        precondition(!CreatorFriendConversationAccessPolicy.shouldClearPrivateHistory(
            errorCode: "42501", errorMessage: "insufficient_privilege"
        ), "Unrelated authorization failures should remain retryable without misreporting a friendship change.")
        precondition(!CreatorFriendConversationAccessPolicy.shouldClearPrivateHistory(
            errorCode: "28000", errorMessage: "creator_friend_thread_unavailable"
        ), "Authentication failures must not be mistaken for friendship revocation.")
        precondition(CreatorFriendConversationRealtimePolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ), "The active conversation listens for private owner-scoped events.")
        precondition(!CreatorFriendConversationRealtimePolicy.canApplyInvalidation(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isRefreshing: false, isLoadingMore: false, isSending: true
        ), "Message invalidation waits while sending; access revalidation uses its separate stream.")
        precondition(CreatorFriendConversationRealtimePolicy.shouldQueueInvalidation(
            isSceneActive: true, isCancelled: false, hasConversation: true
        ), "Busy message refreshes can fall back to a queued latest-history read.")
        precondition(CreatorFriendConversationRealtimePolicy.shouldReconnect(
            isSceneActive: true, isCancelled: false,
            authenticatedOwnerID: profileID, expectedOwnerID: profileID, displayedOwnerID: profileID
        ), "The private event topic reconnects only for the displayed authenticated owner.")
        precondition(!CreatorFriendConversationRealtimePolicy.shouldReconnect(
            isSceneActive: true, isCancelled: false,
            authenticatedOwnerID: UUID(), expectedOwnerID: profileID, displayedOwnerID: profileID
        ), "A stale actor cannot reconnect to another owner's private event topic.")
        precondition(CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: profileID, activeOwnerID: profileID
        ), "A mutation should dispatch for the Creator who initiated it.")
        precondition(!CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: profileID, activeOwnerID: UUID()
        ), "A message must not dispatch under a different signed-in Creator.")
        precondition(!CreatorFriendMutationOwnerPolicy.mayDispatch(
            expectedOwnerID: profileID, activeOwnerID: nil
        ), "A message must not dispatch after sign-out.")
        precondition(CreatorFriendConversationComposerPolicy.canEditDraft(
            ownerIsVerified: true,
            hasPendingAttempt: false,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "An authenticated Creator can draft while message history loads.")
        precondition(!CreatorFriendConversationComposerPolicy.canEditDraft(
            ownerIsVerified: false,
            hasPendingAttempt: false,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "An unauthenticated visitor cannot create a private conversation draft.")
        precondition(CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            threadIsLoaded: true,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "A verified Creator can send after the thread is authorized and loaded.")
        precondition(!CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            threadIsLoaded: false,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "Drafting during the first history load must not dispatch before an authorized thread exists.")
        precondition(!CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            threadIsLoaded: true,
            isSending: false,
            recoveryBlocked: true,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "An unresolved saved send must block a second message until it is recovered.")
        precondition(CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            threadIsLoaded: true,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "A verified Creator can still send to the loaded thread while its history refreshes or retries.")
        precondition(CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            conversationIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A transient history-read failure can retry the exact pinned message attempt.")
        precondition(!CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: false,
            conversationIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A stale or changed account must never submit a saved message.")
        precondition(!CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            conversationIsCurrent: false,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A saved attempt must never cross into another conversation.")
        precondition(!CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            conversationIsCurrent: true,
            authorizationWasRejected: true,
            recoveryStateWasInvalid: false
        ), "An authorization failure must stop recovery before the send RPC.")
        precondition(!CreatorFriendConversationRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            conversationIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: true
        ), "An invalid or mismatched recovery result must stop the pinned retry.")
        precondition(!CreatorFriendConversationComposerPolicy.canSend(
            ownerIsVerified: false,
            threadIsLoaded: true,
            isSending: false,
            recoveryBlocked: false,
            safetyActionPending: false,
            safetyRecoveryBlocked: false
        ), "A loaded thread must not send after its owner is signed out.")
        precondition(!CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
            isInitialSession: true,
            loadedOwnerID: profileID,
            nextOwnerID: nil
        ), "The initial auth snapshot should not clear a conversation mid-load.")
        precondition(!CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
            isInitialSession: false,
            loadedOwnerID: profileID,
            nextOwnerID: profileID
        ), "Refreshing the same owner's session should preserve their conversation.")
        precondition(CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
            isInitialSession: false,
            loadedOwnerID: profileID,
            nextOwnerID: UUID()
        ), "Switching accounts must clear the previous owner's private conversation.")
        precondition(CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
            isInitialSession: false,
            loadedOwnerID: profileID,
            nextOwnerID: nil
        ), "Signing out must clear the previous owner's private conversation.")
        precondition(CreatorFriendConversationAuthChangePolicy.shouldClearPrivateState(
            isInitialSession: false,
            loadedOwnerID: nil,
            nextOwnerID: profileID
        ), "A newly authenticated owner must start with fresh conversation state.")

        precondition(
            CreatorFriendConversationRequestContext.accepts(
                requestID: requestID,
                activeRequestID: requestID,
                ownerID: profileID,
                currentOwnerID: profileID
            ),
            "A request should apply only to its active owner context."
        )
        precondition(
            !CreatorFriendConversationRequestContext.accepts(
                requestID: requestID,
                activeRequestID: nextRequestID,
                ownerID: profileID,
                currentOwnerID: profileID
            ),
            "A late request must not update a newer conversation load."
        )
        precondition(
            !CreatorFriendConversationRequestContext.accepts(
                requestID: requestID,
                activeRequestID: requestID,
                ownerID: profileID,
                currentOwnerID: UUID()
            ),
            "A request must not update another signed-in account’s conversation."
        )

        precondition(
            CreatorFriendConversationAccessibility.olderMessagesLabel(isLoading: false, failed: false) ==
                "Load older messages"
        )
        precondition(
            CreatorFriendConversationAccessibility.olderMessagesLabel(isLoading: true, failed: false) ==
                "Loading older messages"
        )
        precondition(
            CreatorFriendConversationAccessibility.olderMessagesLabel(isLoading: false, failed: true) ==
                "Retry loading older messages"
        )
        precondition(
            CreatorFriendConversationAccessibility.sendLabel(isSending: true, hasSavedAttempt: true) ==
                "Sending message"
        )
        precondition(
            CreatorFriendConversationAccessibility.sendLabel(isSending: false, hasSavedAttempt: true) ==
                "Retry same message"
        )

        precondition(
            attempt.belongs(to: profileID, threadID: threadID),
            "A retry should remain available in its original Creator conversation."
        )
        precondition(
            !attempt.belongs(to: UUID(), threadID: threadID),
            "A message retry must not be offered in another Creator conversation."
        )
        precondition(
            !attempt.belongs(to: profileID, threadID: UUID()),
            "A message retry must not be sent to a different thread for the same Creator."
        )

        print("Creator friend message owner, account-context, accessibility, and public safety report tests passed.")
    }

    private static func verifyPublicReportTargets(ownerID: UUID, contentID: UUID, contextID: UUID) {
        let profile = ContentSafetyReportTarget(ownerID: ownerID, profileID: contentID)
        let campaign = ContentSafetyReportTarget(ownerID: ownerID, campaignID: contentID, publishedVersion: 3)
        let newerCampaign = ContentSafetyReportTarget(ownerID: ownerID, campaignID: contentID, publishedVersion: 4)
        let requestID = UUID()
        func attempt(_ target: ContentSafetyReportTarget) -> ContentSafetyReportAttempt {
            ContentSafetyReportAttempt(target: target, requestID: requestID, reason: .unsafeContent,
                                       details: "Synthetic public report")
        }
        precondition(profile.kind == .profile && profile.contentID == contentID && profile.contextID == nil && profile.version == nil)
        precondition(campaign.kind == .campaign && campaign.contentID == contentID && campaign.contextID == nil && campaign.version == 3)
        precondition(attempt(profile) != attempt(campaign) && attempt(campaign) != attempt(newerCampaign),
                     "Report recovery must distinguish content kind and exact published campaign version.")
        precondition(attempt(profile) != attempt(ContentSafetyReportTarget(ownerID: UUID(), profileID: contentID)),
                     "A profile report must remain bound to the original signed-in reporter.")
        precondition(!attempt(ContentSafetyReportTarget(ownerID: ownerID, campaignID: contentID, publishedVersion: 0)).isValid,
                     "A draft or missing version must never be sent as a public campaign report.")

        for target in [profile, campaign] {
            let data = try! JSONEncoder().encode(target)
            let object = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            let keys = target.kind == .profile ? ["kind", "ownerID", "contentID"] : ["kind", "ownerID", "contentID", "version"]
            precondition(Set(object.keys) == Set(keys), "Public targets must use contentID and include version only for campaigns.")
            precondition(object["kind"] as? String == target.kind.rawValue && (object["version"] as? Int) == target.version)
            precondition(UUID(uuidString: object["contentID"] as? String ?? "") == contentID)
            let storedAttempt = attempt(target)
            let savedData = try! JSONEncoder().encode(storedAttempt)
            precondition(storedAttempt.isValid && (try! JSONDecoder().decode(ContentSafetyReportAttempt.self, from: savedData)) == storedAttempt,
                         "A saved public report must round-trip its exact owner, content, version, category and request ID.")
            verifyReportPayload(storedAttempt)
        }

        let base: [String: Any] = ["ownerID": ownerID.uuidString, "contentID": contentID.uuidString]
        let invalid: [[String: Any]] = [
            ["kind": "campaign"],
            ["kind": "campaign", "version": 0],
            ["kind": "campaign", "version": -2],
            ["kind": "campaign", "version": Int(Int32.max) + 1],
            ["kind": "profile", "version": 3],
            ["kind": "profile", "contextID": contextID.uuidString],
            ["kind": "campaign", "version": 3, "contextID": contextID.uuidString],
            ["kind": "profile", "contentID": "not-a-uuid"],
        ]
        for fields in invalid {
            let data = try! JSONSerialization.data(withJSONObject: base.merging(fields) { _, override in override })
            if let target = try? JSONDecoder().decode(ContentSafetyReportTarget.self, from: data) {
                precondition(!attempt(target).isValid, "Malformed public targets must fail before creating a report.")
            }
        }
    }

    private static func verifyReportPayload(_ attempt: ContentSafetyReportAttempt) {
        let data = try! JSONEncoder().encode(ContentSafetyReportSubmitParameters(attempt: attempt))
        let payload = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        precondition(Set(payload.keys) == Set([
            "p_kind", "p_content_id", "p_context_id", "p_version", "p_category", "p_details", "p_request_id",
        ]), "Report RPC dispatch must send the exact argument signature, including nulls.")
        precondition(payload["p_kind"] as? String == attempt.target.kind.rawValue)
        precondition(UUID(uuidString: payload["p_content_id"] as? String ?? "") == attempt.target.contentID)
        precondition(UUID(uuidString: payload["p_request_id"] as? String ?? "") == attempt.requestID)
        precondition(payload["p_category"] as? String == attempt.reason.rawValue)
        precondition(payload["p_details"] as? String == attempt.details)
        if let contextID = attempt.target.contextID {
            precondition(UUID(uuidString: payload["p_context_id"] as? String ?? "") == contextID)
        } else {
            precondition(payload["p_context_id"] is NSNull, "Public profile and campaign reports require an explicit null context.")
        }
        if let version = attempt.target.version {
            precondition(payload["p_version"] as? Int == version, "A campaign report must send its original published version.")
        } else {
            precondition(payload["p_version"] is NSNull, "Message and profile reports require an explicit null version.")
        }
    }
}

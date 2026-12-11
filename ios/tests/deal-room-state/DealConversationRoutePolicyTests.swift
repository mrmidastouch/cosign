import Foundation

@main
struct DealConversationRoutePolicyTests {
    static func main() {
        let qaCampaignTitle = "QA: Public UGC Application Workflow 2026-11-12"
        precondition(
            DealConversationCampaignTitlePresentation.displayTitle(qaCampaignTitle) ==
                "QA: Public UGC Application Workflow 2026\u{2011}11\u{2011}12",
            "An ISO campaign date should wrap as one readable chunk at accessibility sizes"
        )
        let accessibilityParts = DealConversationCampaignTitlePresentation
            .accessibilityDateParts(qaCampaignTitle)
        precondition(
            accessibilityParts?.campaign == "QA: Public UGC Application Workflow"
                && accessibilityParts?.date == "2026\u{2011}11\u{2011}12",
            "Accessibility layout should separate the ISO date so its final digit cannot wrap alone"
        )
        let nextCampaignParts = DealConversationCampaignTitlePresentation
            .accessibilityDateParts("QA: Public UGC Application Workflow 2026-11-13")
        precondition(nextCampaignParts?.date == "2026\u{2011}11\u{2011}13",
                     "The November 13 campaign date should remain an indivisible display value")
        let nonDateHyphenatedTitle = "Creator-first UGC campaign"
        precondition(
            DealConversationCampaignTitlePresentation.displayTitle(nonDateHyphenatedTitle) ==
                nonDateHyphenatedTitle,
            "Ordinary hyphenated titles should keep their natural wrap points"
        )
        precondition(
            DealConversationCampaignTitlePresentation.accessibilityDateParts(nonDateHyphenatedTitle) == nil,
            "Campaign titles without a trailing ISO date should keep the original presentation"
        )

        let firstDeal = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let secondDeal = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let sentMessage = DealMessageAttempt(dealID: firstDeal, messageID: secondDeal, body: "Café")
        precondition(sentMessage.matchesDraft("  Café\n"), "Clear the draft used by the confirmed send")
        precondition(!sentMessage.matchesDraft("Café tomorrow"), "Preserve a distinct locally saved draft")
        precondition(!sentMessage.matchesDraft("Cafe\u{0301}"), "Preserve a draft with different stored bytes")

        precondition(DealConversationRoutePolicy.needsReset(
            activeDealID: nil, nextDealID: firstDeal
        ), "A first route must initialize its deal scope")
        precondition(!DealConversationRoutePolicy.needsReset(
            activeDealID: firstDeal, nextDealID: firstDeal
        ), "Refreshing the same deal must preserve its route state")
        precondition(DealConversationRoutePolicy.needsReset(
            activeDealID: firstDeal, nextDealID: secondDeal
        ), "Switching deals must clear the prior room state")

        precondition(DealConversationScrollFollowPolicy.shouldFollowLatest(
            isInitialLoad: true, isAccessibilitySize: false, isNearBottom: false
        ), "A standard-size conversation keeps its existing initial scroll to the latest message")
        precondition(!DealConversationScrollFollowPolicy.shouldFollowLatest(
            isInitialLoad: true, isAccessibilitySize: true, isNearBottom: false
        ), "Accessibility initial load keeps the deal summary at the top")
        precondition(DealConversationScrollFollowPolicy.shouldFollowLatest(
            isInitialLoad: false, isAccessibilitySize: false, isNearBottom: true
        ), "A reader near the bottom follows a newly received message")
        precondition(!DealConversationScrollFollowPolicy.shouldFollowLatest(
            isInitialLoad: false, isAccessibilitySize: false, isNearBottom: false
        ), "A reader reviewing older messages stays at that position when a message arrives")
        precondition(!DealConversationScrollFollowPolicy.shouldFollowLatest(
            isInitialLoad: false, isAccessibilitySize: true, isNearBottom: false
        ), "Accessibility readers away from the latest message also keep their position")

        precondition(DealConversationRoutePolicy.accepts(
            requestedDealID: secondDeal,
            activeDealID: secondDeal,
            requestGeneration: 8,
            activeGeneration: 8
        ), "A current request for the active deal must apply")
        precondition(!DealConversationRoutePolicy.accepts(
            requestedDealID: firstDeal,
            activeDealID: secondDeal,
            requestGeneration: 8,
            activeGeneration: 8
        ), "An old deal response must not overwrite the newly opened room")
        precondition(!DealConversationRoutePolicy.accepts(
            requestedDealID: secondDeal,
            activeDealID: secondDeal,
            requestGeneration: 7,
            activeGeneration: 8
        ), "An older refresh or send for the same deal must not apply")
        precondition(DealConversationRoutePolicy.acceptsOwner(
            expectedOwnerID: firstDeal, currentOwnerID: firstDeal
        ), "A response may apply only while the authenticated owner still matches")
        precondition(!DealConversationRoutePolicy.acceptsOwner(
            expectedOwnerID: firstDeal, currentOwnerID: secondDeal
        ), "An account switch during a read or send must invalidate its response")
        precondition(!DealConversationRoutePolicy.acceptsOwner(
            expectedOwnerID: firstDeal, currentOwnerID: nil
        ), "An unverified session must not retain private conversation content")

        precondition(DealMessageRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            dealIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A transient history-read failure can retry the exact pinned deal message")
        precondition(!DealMessageRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: false,
            dealIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A retry must not submit after the signed-in owner changes")
        precondition(!DealMessageRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            dealIsCurrent: false,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: false
        ), "A retry must not cross into another deal")
        precondition(!DealMessageRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            dealIsCurrent: true,
            authorizationWasRejected: true,
            recoveryStateWasInvalid: false
        ), "Authorization failures must stop a pinned deal-message retry")
        precondition(!DealMessageRetryPolicy.mayFallbackToPinnedSend(
            ownerIsCurrent: true,
            dealIsCurrent: true,
            authorizationWasRejected: false,
            recoveryStateWasInvalid: true
        ), "Invalid or mismatched recovery state must not be treated as a transient read failure")

        precondition(DealConversationComposerPolicy.canEditDraft(
            ownerIsVerified: true,
            hasPendingAttempt: false,
            isSending: false,
            isReadOnly: false,
            recoveryBlocked: false
        ), "A verified owner can draft while message history is loading")
        precondition(!DealConversationComposerPolicy.canEditDraft(
            ownerIsVerified: false,
            hasPendingAttempt: false,
            isSending: false,
            isReadOnly: false,
            recoveryBlocked: false
        ), "A draft cannot be edited until its owner is verified")
        precondition(!DealConversationComposerPolicy.canEditDraft(
            ownerIsVerified: true,
            hasPendingAttempt: true,
            isSending: false,
            isReadOnly: false,
            recoveryBlocked: false
        ), "A pending message keeps its exact body fixed for retry")
        precondition(DealConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            hasLoadedConversation: true,
            isLoading: false,
            failed: false,
            isSending: false,
            recoveryBlocked: false
        ), "A verified loaded conversation can send")
        precondition(!DealConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            hasLoadedConversation: false,
            isLoading: true,
            failed: false,
            isSending: false,
            recoveryBlocked: false
        ), "Drafting is allowed during loading but sending is not")
        precondition(!DealConversationComposerPolicy.canSend(
            ownerIsVerified: true,
            hasLoadedConversation: false,
            isLoading: false,
            failed: true,
            isSending: false,
            recoveryBlocked: false
        ), "A failed history read cannot send an unverified message")
        precondition(DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: true, draft: "A message"
        ), "A ready conversation can submit a nonempty message within the limit")
        precondition(DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: true,
            draft: String(repeating: "a", count: DealConversationComposerPolicy.maximumMessageUnicodeScalars)
        ), "A message at the Unicode-scalar limit remains sendable")
        precondition(!DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: true, draft: String(repeating: "a", count: 4_001)
        ), "An over-limit draft must be disabled")
        precondition(!DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: true, draft: "  \n"
        ), "Whitespace-only text must not enable Send")
        precondition(!DealConversationComposerPolicy.canSubmitDraft(
            conversationCanSend: false, draft: "A message"
        ), "A nonempty draft stays disabled until the conversation is ready")

        precondition(DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ), "An active, current conversation must listen for changes")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ), "An inactive scene must stop listening")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ), "A cancelled route must stop listening")
        precondition(DealConversationRealtimeRefreshPolicy.realtimeReconnectGraceNanoseconds ==
                     5_000_000_000,
                     "Give the socket a short grace period before replacing a stale channel")
        precondition(DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "A joined channel that remains unsubscribed must be restarted")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: false, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: false
        ), "An initial subscription failure must stay on the normal retry path")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: false,
            isSceneActive: true, isCancelled: false
        ), "A channel that rejoined during the grace period must not be replaced")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: false, isCancelled: false
        ), "Backgrounded conversations must not restart their listener")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRecoverUnsubscribedRealtimeChannel(
            hasSubscribed: true, isStillUnsubscribed: true,
            isSceneActive: true, isCancelled: true
        ), "Cancelled conversations must not restart their listener")
        precondition(DealConversationRealtimeRefreshPolicy.isLoadedOwner(
            ownerID: firstDeal, loadedUserID: firstDeal
        ), "Realtime may subscribe only after its authenticated owner is loaded")
        precondition(!DealConversationRealtimeRefreshPolicy.isLoadedOwner(
            ownerID: firstDeal, loadedUserID: secondDeal
        ), "A stale account must not subscribe to the new account's room context")
        precondition(!DealConversationRealtimeRefreshPolicy.isLoadedOwner(
            ownerID: firstDeal, loadedUserID: nil
        ), "Realtime must wait until the authenticated owner's deal data is loaded")
        precondition(DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(
            expectedDealID: firstDeal,
            activeDealID: firstDeal,
            expectedOwnerID: secondDeal,
            loadedOwnerID: secondDeal,
            isSceneActive: true,
            isCancelled: false
        ), "An active subscribed room may refresh for its current owner and deal")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(
            expectedDealID: firstDeal,
            activeDealID: secondDeal,
            expectedOwnerID: secondDeal,
            loadedOwnerID: secondDeal,
            isSceneActive: true,
            isCancelled: false
        ), "A fallback read must not refresh a different deal")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(
            expectedDealID: firstDeal,
            activeDealID: firstDeal,
            expectedOwnerID: secondDeal,
            loadedOwnerID: firstDeal,
            isSceneActive: true,
            isCancelled: false
        ), "A fallback read must not refresh another owner's loaded room")
        precondition(!DealConversationRealtimeRefreshPolicy.shouldRunFallbackRefresh(
            expectedDealID: firstDeal,
            activeDealID: firstDeal,
            expectedOwnerID: secondDeal,
            loadedOwnerID: secondDeal,
            isSceneActive: false,
            isCancelled: false
        ), "Backgrounded conversations must not poll for missed invalidations")
        precondition(DealConversationRealtimeRefreshPolicy.messageRefreshFallbackNanoseconds ==
                     15_000_000_000,
                     "The visible-room recovery fallback should resume within 15 seconds")
        precondition(DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: false
        ), "A current idle conversation may refresh after an invalidation")
        precondition(!DealConversationRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false,
            isLoading: false, isLoadingMore: false, isSending: true
        ), "A live refresh must not interrupt the pinned send attempt")

        let attemptID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let attempt = DealMessageAttempt(
            dealID: firstDeal, messageID: attemptID, body: "Review the first draft"
        )
        let loadedMessageIDs: Set<UUID> = [UUID(uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!]
        precondition(DealMessageAttemptPresentationPolicy.shouldShowLocalEcho(
            pendingMessageID: attempt.messageID,
            loadedMessageIDs: loadedMessageIDs
        ), "A pending message must remain visible while its server row is absent")
        precondition(!DealMessageAttemptPresentationPolicy.shouldShowLocalEcho(
            pendingMessageID: attempt.messageID,
            loadedMessageIDs: loadedMessageIDs.union([attempt.messageID])
        ), "A loaded server message must replace its local echo instead of appearing twice")
        precondition(!DealMessageAttemptPresentationPolicy.shouldShowLocalEcho(
            pendingMessageID: nil, loadedMessageIDs: loadedMessageIDs
        ), "A cleared attempt must not leave an optimistic message behind")
        precondition(DealMessageAttemptPresentationPolicy.deliveryStatus(
            isSending: true, isConfirmed: false, isRejected: false
        ) == "Sending", "The local echo must expose its in-flight state")
        precondition(DealMessageAttemptPresentationPolicy.deliveryStatus(
            isSending: false, isConfirmed: false, isRejected: false
        ) == "Not confirmed", "An ambiguous failure must not look like a delivered message")
        precondition(DealMessageAttemptPresentationPolicy.deliveryStatus(
            isSending: false, isConfirmed: true, isRejected: false
        ) == "Sent", "The confirmed state must be represented truthfully")
        precondition(DealMessageAttemptPresentationPolicy.deliveryStatus(
            isSending: false, isConfirmed: false, isRejected: true
        ) == "Not sent", "A rejected message must not look delivered")

        let retryAttempt = attempt
        precondition(retryAttempt == attempt && retryAttempt.messageID == attemptID &&
            retryAttempt.body == "Review the first draft",
            "A same-message retry must retain its original ID and body")
        precondition(retryAttempt != DealMessageAttempt(
            dealID: firstDeal, messageID: attemptID, body: "Changed after failure"
        ), "A retry must not silently replace the original message body")

        let linkMessage = "Review https://example.com/work, then (https://example.com/a_(b))."
            + " Credentials are unsafe: https://creator:secret@example.com/private."
            + " Plain HTTP stays text: http://example.com/work."
        let links = DealMessageLinkPolicy.safeLinks(in: linkMessage)
        let source = linkMessage as NSString
        precondition(links.count == 2, "Only safe HTTPS links should become tappable")
        precondition(source.substring(with: links[0].range) == "https://example.com/work",
                     "Sentence punctuation should remain outside the link")
        precondition(source.substring(with: links[1].range) == "https://example.com/a_(b)",
                     "Balanced parentheses in a URL path must remain part of the link")
        precondition(links[0].url.scheme == "https" && links[1].url.scheme == "https",
                     "Chat links should require HTTPS")
        let unmatchedCloserMessage = "See https://example.com/work)"
        precondition(DealMessageLinkPolicy.safeLinks(in: unmatchedCloserMessage).first.map {
            (unmatchedCloserMessage as NSString).substring(with: $0.range)
                == "https://example.com/work"
        } == true,
            "An unmatched closing parenthesis should remain sentence punctuation")
        precondition(DealMessageLinkPolicy.safeLinks(
            in: "nothttps://example.com/work"
        ).isEmpty, "An embedded URL-looking string should not become a link")
        precondition(DealMessageLinkPolicy.safeLinks(
            in: String(repeating: "x", count: 4_001) + " https://example.com/work"
        ).isEmpty, "Oversized message content should not be scanned for links")

        print("Deal conversation composer, retry, and route policies passed")
    }
}

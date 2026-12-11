import Foundation

@main
enum ProductAnalyticsRouteTests {
    static func main() {
        collectionAvailability()
        precondition(
            ProductAnalyticsNestedRoutePolicy.dealConversation(isCreator: true)
                == .creatorDealMessages,
            "Creator conversations must use the Creator route category."
        )
        precondition(
            ProductAnalyticsNestedRoutePolicy.dealConversation(isCreator: false)
                == .brandDealMessages,
            "Brand conversations must use the Brand route category."
        )
        precondition(
            ProductAnalyticsNestedRoutePolicy.campaignRoom(isBrand: false)
                == .creatorCampaignRoom,
            "Creator campaign rooms must use the Creator route category."
        )
        precondition(
            ProductAnalyticsNestedRoutePolicy.campaignRoom(isBrand: true)
                == .brandCampaignRoom,
            "Brand campaign rooms must use the Brand route category."
        )
        let analyticsOwner = UUID()
        precondition(ProductAnalyticsOwnerPolicy.canDispatch(
            expectedActorID: analyticsOwner,
            authenticatedActorID: analyticsOwner
        ), "A consent-enabled event may dispatch for its intended account.")
        precondition(!ProductAnalyticsOwnerPolicy.canDispatch(
            expectedActorID: analyticsOwner,
            authenticatedActorID: UUID()
        ), "A stale route event must not dispatch for a different account.")
        precondition(!ProductAnalyticsOwnerPolicy.canApplyResponse(
            requestActorID: analyticsOwner,
            activeActorID: nil
        ), "Signed-out preference responses must not update cached consent.")
        precondition(!ProductAnalyticsOwnerPolicy.canApplyResponse(
            requestActorID: analyticsOwner,
            activeActorID: UUID()
        ), "An owner-switched preference response must not update cached consent.")
        precondition(ProductAnalyticsOwnerPolicy.canApplyResponse(
            requestActorID: analyticsOwner,
            activeActorID: analyticsOwner
        ), "The same owner may apply a confirmed preference response.")
        precondition(
            ProductAnalyticsPreferenceRefreshPolicy.localDraft(
                currentValue: false,
                savedValue: true,
                remoteValue: true,
                hasPendingAttempt: false
            ) == false,
            "A Realtime refresh must preserve a locally changed, unsaved toggle."
        )
        precondition(
            ProductAnalyticsPreferenceRefreshPolicy.shouldReplaceUnsubscribedChannel(
                hasSubscribed: true,
                isStillUnsubscribed: true,
                isSceneActive: true,
                isCancelled: false
            ),
            "A stale private preference channel should be replaced while its screen is active."
        )
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "Initial subscription failure must not trigger stale-channel recovery.")
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false
        ), "Backgrounded screens must not reconnect preference channels.")
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true
        ), "Cancelled listeners must not restart preference channels.")
        precondition(
            ProductAnalyticsPreferenceRefreshPolicy.localDraft(
                currentValue: true,
                savedValue: true,
                remoteValue: false,
                hasPendingAttempt: false
            ) == false,
            "A clean preference view must adopt the newly saved remote value."
        )
        precondition(
            ProductAnalyticsPreferenceRefreshPolicy.localDraft(
                currentValue: true,
                savedValue: false,
                remoteValue: false,
                hasPendingAttempt: true
            ) == true,
            "An uncertain save must keep its original choice available for reconciliation."
        )
        precondition(ProductAnalyticsPreferenceRefreshPolicy.validatesSaveReceipt(
            attemptedValue: false,
            expectedVersion: 4,
            receiptValue: false,
            receiptVersion: 5
        ), "The exact save call must return the requested next version and value.")
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.validatesSaveReceipt(
            attemptedValue: false,
            expectedVersion: 4,
            receiptValue: false,
            receiptVersion: 6
        ), "A later version cannot be this request's receipt.")
        precondition(ProductAnalyticsPreferenceRefreshPolicy.acceptsCurrentPreference(
            receiptValue: true, receiptVersion: 5, currentValue: false, currentVersion: 6
        ), "Once a replay confirms the older opt-in, show the newer opt-out.")
        precondition(ProductAnalyticsPreferenceRefreshPolicy.acceptsCurrentPreference(
            receiptValue: false, receiptVersion: 5, currentValue: false, currentVersion: 5
        ), "A current read may match the confirmed preference exactly.")
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.acceptsCurrentPreference(
            receiptValue: true, receiptVersion: 5, currentValue: false, currentVersion: 5
        ), "Conflicting values for a single version must not be trusted.")
        precondition(!ProductAnalyticsPreferenceRefreshPolicy.acceptsCurrentPreference(
            receiptValue: true, receiptVersion: 5, currentValue: true, currentVersion: 4
        ), "A stale read must not replace a newer receipt.")
        let realtimeOwner = UUID(uuidString: "AAAAAAAA-0000-4000-8000-000000000001")!
        precondition(
            ProductAnalyticsRealtimeContract.topic(for: realtimeOwner)
                == "user:aaaaaaaa-0000-4000-8000-000000000001:product-analytics",
            "Analytics consent invalidations must use a normalized owner-private topic."
        )
        precondition(
            ProductAnalyticsRealtimeContract.event == "product_analytics_preference_changed",
            "The preference listener must use the database's bounded invalidation event."
        )
        precondition(ProductAnalyticsRouteKey.creatorDealDetail.rawValue == "creator_deal_detail")
        precondition(ProductAnalyticsRouteKey.creatorBoard.rawValue == "creator_board")
        precondition(ProductAnalyticsRouteKey.creatorDeals.rawValue == "creator_deals")
        precondition(ProductAnalyticsRouteKey.creatorCommunity.rawValue == "creator_community")
        precondition(ProductAnalyticsRouteKey.creatorTraining.rawValue == "creator_training")
        precondition(ProductAnalyticsRouteKey.creatorFriendProfile.rawValue == "creator_friend_profile")
        precondition(
            ProductAnalyticsRouteKey.creatorFriendSharedAnalytics.rawValue
                == "creator_friend_shared_analytics",
            "Shared Creator analytics must have its own bounded route category."
        )
        precondition(ProductAnalyticsRouteKey.creatorFriendMessages.rawValue == "creator_friend_messages")
        precondition(ProductAnalyticsRouteKey.creatorDailyFeatured.rawValue == "creator_daily_featured")
        precondition(ProductAnalyticsRouteKey.creatorPublicProfile.rawValue == "creator_public_profile")
        precondition(ProductAnalyticsRouteKey.creatorReferrals.rawValue == "creator_referrals")
        precondition(ProductAnalyticsRouteKey.creatorCalendar.rawValue == "creator_calendar")
        precondition(ProductAnalyticsRouteKey.creatorWallet.rawValue == "creator_wallet")
        precondition(ProductAnalyticsRouteKey.creatorPerformance.rawValue == "creator_performance")
        precondition(ProductAnalyticsRouteKey.creatorRankPath.rawValue == "creator_rank_path")
        precondition(ProductAnalyticsRouteKey.creatorQuests.rawValue == "creator_quests")
        precondition(ProductAnalyticsRouteKey.creatorUsageAnalytics.rawValue == "creator_usage_analytics")
        precondition(ProductAnalyticsRouteKey.creatorProfileSettings.rawValue == "creator_profile_settings")
        precondition(ProductAnalyticsRouteKey.creatorSocialAccounts.rawValue == "creator_social_accounts")
        precondition(ProductAnalyticsRouteKey.brandDesk.rawValue == "brand_desk")
        precondition(ProductAnalyticsRouteKey.brandCampaigns.rawValue == "brand_campaigns")
        precondition(ProductAnalyticsRouteKey.brandCampaignEditor.rawValue == "brand_campaign_editor")
        precondition(ProductAnalyticsRouteKey.brandApplicants.rawValue == "brand_applicants")
        precondition(ProductAnalyticsRouteKey.brandCreators.rawValue == "brand_creators")
        precondition(ProductAnalyticsRouteKey.brandInbox.rawValue == "brand_inbox")
        precondition(ProductAnalyticsRouteKey.brandDealMessages.rawValue == "brand_deal_messages")
        precondition(ProductAnalyticsRouteKey.brandCampaignRoom.rawValue == "brand_campaign_room")
        precondition(ProductAnalyticsRouteKey.brandContracts.rawValue == "brand_contracts")
        precondition(ProductAnalyticsRouteKey.brandBilling.rawValue == "brand_billing")
        precondition(ProductAnalyticsRouteKey.brandProfileSettings.rawValue == "brand_profile_settings")
        precondition(ProductAnalyticsRouteKey.brandReferrals.rawValue == "brand_referrals")
        precondition(ProductAnalyticsRouteKey.brandPublicProfile.rawValue == "brand_public_profile")
        precondition(ProductAnalyticsRouteKey.brandNotifications.rawValue == "brand_notifications")
        precondition(
            ProductAnalyticsEventName.campaignApplicationAccepted.rawValue
                == "campaign_application_accepted",
            "Native Brand acceptance must use the server-allowlisted aggregate event."
        )
        precondition(ProductAnalyticsEventName.deliverableApproved.rawValue == "deliverable_approved")
        precondition(
            ProductAnalyticsEventName.campaignRoomMessageSent.rawValue
                == "campaign_room_message_sent",
            "Native campaign-room sends must not be counted as deal-chat messages."
        )
        precondition(
            ProductAnalyticsEventName.deliverableRevisionRequested.rawValue
                == "deliverable_revision_requested"
        )
        print("Native nested analytics route policy checks passed.")
    }

    private static func collectionAvailability() {
        let flag = NativeProductAnalyticsCollection.releaseFlag
        let workspaceFlag = NativeWorkspaceAvailability.releaseFlag
        let environment = "COSIGN_BACKEND_ENVIRONMENT"
        let backendURL = "COSIGN_SUPABASE_URL"
        precondition(flag == "COSIGN_ENABLE_IOS_PRODUCT_ANALYTICS")
        var info: [String: Any] = [
            environment: "production", workspaceFlag: "YES",
            backendURL: "https://\(SupabaseBackendHostPolicy.productionProjectHost)"
        ]
        func enabled(backendConfigured: Bool = true) -> Bool {
            NativeProductAnalyticsCollection.isEnabled(info: info, backendConfigured: backendConfigured)
        }
        precondition(!enabled(), "Release analytics is off when the opt-in is missing")
        for disabledValue: Any in ["NO", "yes", true, 1] {
            info[flag] = disabledValue
            precondition(!enabled(), "Release analytics must require the exact YES string")
        }

        info[flag] = "YES"
        for host in [SupabaseBackendHostPolicy.productionProjectHost, SupabaseBackendHostPolicy.productionCustomHost] {
            info[backendURL] = "https://\(host)"
            precondition(enabled(), "Explicit opt-in should enable collection on the approved Production backends")
        }
        precondition(!enabled(backendConfigured: false))
        info[workspaceFlag] = "NO"
        precondition(!enabled(), "Collection cannot bypass the Release workspace gate")
        info[workspaceFlag] = "YES"
        for endpoint in [
            "https://\(SupabaseBackendHostPolicy.stagingProjectHost)",
            "https://\(SupabaseBackendHostPolicy.productionCustomHost).invalid",
            "http://\(SupabaseBackendHostPolicy.productionCustomHost)",
            "https://\(SupabaseBackendHostPolicy.productionCustomHost)/other-path"
        ] {
            info[backendURL] = endpoint
            precondition(!enabled(), "Analytics must not use an unapproved Production endpoint")
        }

        for previewEnvironment in ["staging", "development"] {
            info = [environment: previewEnvironment, flag: "NO"]
            precondition(enabled(), "Configured Preview keeps existing consent-based collection")
            precondition(!enabled(backendConfigured: false))
        }
        info = [flag: "YES"]
        precondition(!enabled(), "An unknown environment leaves collection off")
        print("Native analytics collection Release opt-in and Preview policy checks passed.")
    }
}

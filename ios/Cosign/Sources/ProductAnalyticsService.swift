import Foundation
import Supabase

enum ProductAnalyticsRole: String, Encodable {
    case creator
    case brand
}

enum ProductAnalyticsRouteKey: String, Encodable, Hashable {
    case creatorDesk = "creator_desk"
    case creatorBoard = "creator_board"
    case creatorCampaignDetail = "creator_campaign_detail"
    case creatorDeals = "creator_deals"
    case creatorDealDetail = "creator_deal_detail"
    case creatorDealMessages = "creator_deal_messages"
    case creatorCampaignRoom = "creator_campaign_room"
    case creatorCommunity = "creator_community"
    case creatorFriendProfile = "creator_friend_profile"
    case creatorFriendSharedAnalytics = "creator_friend_shared_analytics"
    case creatorFriendMessages = "creator_friend_messages"
    case creatorNotifications = "creator_notifications"
    case creatorOffice = "creator_office"
    case creatorDailyFeatured = "creator_daily_featured"
    case creatorPublicProfile = "creator_public_profile"
    case creatorReferrals = "creator_referrals"
    case creatorCalendar = "creator_calendar"
    case creatorWallet = "creator_wallet"
    case creatorPerformance = "creator_performance"
    case creatorRankPath = "creator_rank_path"
    case creatorQuests = "creator_quests"
    case creatorUsageAnalytics = "creator_usage_analytics"
    case creatorProfileSettings = "creator_profile_settings"
    case creatorSocialAccounts = "creator_social_accounts"
    case creatorTraining = "creator_training"
    case brandDesk = "brand_desk"
    case brandCampaigns = "brand_campaigns"
    case brandCampaignEditor = "brand_campaign_editor"
    case brandApplicants = "brand_applicants"
    case brandCreators = "brand_creators"
    case brandInbox = "brand_inbox"
    case brandDealMessages = "brand_deal_messages"
    case brandCampaignRoom = "brand_campaign_room"
    case brandContracts = "brand_contracts"
    case brandBilling = "brand_billing"
    case brandProfileSettings = "brand_profile_settings"
    case brandReferrals = "brand_referrals"
    case brandPublicProfile = "brand_public_profile"
    case brandNotifications = "brand_notifications"

    fileprivate var role: ProductAnalyticsRole {
        rawValue.hasPrefix("creator_") ? .creator : .brand
    }
}

enum ProductAnalyticsNestedRoutePolicy {
    static func dealConversation(isCreator: Bool) -> ProductAnalyticsRouteKey {
        isCreator ? .creatorDealMessages : .brandDealMessages
    }

    static func campaignRoom(isBrand: Bool) -> ProductAnalyticsRouteKey {
        isBrand ? .brandCampaignRoom : .creatorCampaignRoom
    }
}

enum ProductAnalyticsOwnerPolicy {
    static func canDispatch(expectedActorID: UUID?, authenticatedActorID: UUID) -> Bool {
        expectedActorID == nil || expectedActorID == authenticatedActorID
    }

    static func canApplyResponse(requestActorID: UUID, activeActorID: UUID?) -> Bool {
        requestActorID == activeActorID
    }
}

enum ProductAnalyticsPreferenceRefreshPolicy {
    static let realtimeReconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && isSceneActive && !isCancelled
    }

    static func localDraft(
        currentValue: Bool,
        savedValue: Bool,
        remoteValue: Bool,
        hasPendingAttempt: Bool
    ) -> Bool {
        hasPendingAttempt || currentValue != savedValue ? currentValue : remoteValue
    }

    static func validatesSaveReceipt(
        attemptedValue: Bool,
        expectedVersion: Int,
        receiptValue: Bool,
        receiptVersion: Int
    ) -> Bool {
        expectedVersion >= 0 && expectedVersion < Int.max
            && receiptVersion == expectedVersion + 1
            && receiptValue == attemptedValue
    }

    static func acceptsCurrentPreference(
        receiptValue: Bool,
        receiptVersion: Int,
        currentValue: Bool,
        currentVersion: Int
    ) -> Bool {
        currentVersion > receiptVersion
            || (currentVersion == receiptVersion && currentValue == receiptValue)
    }
}

enum ProductAnalyticsRealtimeContract {
    static let event = "product_analytics_preference_changed"

    static func topic(for ownerID: UUID) -> String {
        "user:\(ownerID.uuidString.lowercased()):product-analytics"
    }
}

enum ProductAnalyticsEventName: String, Encodable {
    case workspacePageViewed = "workspace_page_viewed"
    case campaignApplicationSubmitted = "campaign_application_submitted"
    case campaignApplicationAccepted = "campaign_application_accepted"
    case campaignPublished = "campaign_published"
    case brandOutreachSent = "brand_outreach_sent"
    case dealMessageSent = "deal_message_sent"
    case campaignRoomMessageSent = "campaign_room_message_sent"
    case creatorCircleMessageSent = "creator_circle_message_sent"
    case deliverableSubmitted = "deliverable_submitted"
    case deliverableApproved = "deliverable_approved"
    case deliverableRevisionRequested = "deliverable_revision_requested"
    case notificationOpened = "notification_opened"
    case profileSaved = "profile_saved"
}

fileprivate struct ProductAnalyticsPreferenceRecord: Decodable {
    let enabled: Bool
    let version: Int
    let updated_at: String?
}

struct ProductAnalyticsPreferenceSnapshot: Equatable {
    let actorID: UUID
    let enabled: Bool
    let version: Int
    let updated_at: String?

    fileprivate init(actorID: UUID, record: ProductAnalyticsPreferenceRecord) {
        self.actorID = actorID
        self.enabled = record.enabled
        self.version = record.version
        self.updated_at = record.updated_at
    }
}

struct ProductAnalyticsPreferenceSaveResult {
    let receiptVersion: Int
    let currentPreference: ProductAnalyticsPreferenceSnapshot
}

private struct ProductAnalyticsPreferenceSaveParameters: Encodable {
    let p_enabled: Bool
    let p_expected_version: Int
    let p_request_id: UUID
}

private struct ProductAnalyticsEventParameters: Encodable {
    let p_event_id: UUID
    let p_session_id: UUID
    let p_role: ProductAnalyticsRole
    let p_event_name: ProductAnalyticsEventName
    let p_route_key: ProductAnalyticsRouteKey
}

/// Native app usage is opt-in and limited to server-allowlisted route/action
/// categories. The process-scoped session ID contains no device or account data.
@MainActor
enum ProductAnalyticsService {
    private struct CachedPreference {
        let snapshot: ProductAnalyticsPreferenceSnapshot
        let validatedAtUptime: TimeInterval
    }

    // The server checks consent again inside the event RPC, so a remote opt-out
    // stops persistence immediately. This short cache bound also stops the app
    // from continuing to dispatch events using a stale local opt-in.
    private static let preferenceCacheMaxAge: TimeInterval = 30
    private static var preferenceCache: [UUID: CachedPreference] = [:]
    private static var sessionIDs: [UUID: UUID] = [:]
    private static var isDisabledForUITest: Bool {
#if DEBUG
        ProcessInfo.processInfo.arguments.contains("-cosign.disableProductAnalyticsForUITests")
#else
        false
#endif
    }

    /// Capture this synchronously when a route appears, then pass it back with
    /// the event so a fast account switch cannot attribute the view to the new
    /// account while the asynchronous analytics request is starting.
    static var currentAuthenticatedActorID: UUID? {
        try? CosignBackend.client.auth.currentSession?.user.id
    }

    static func invalidatePreference(actorID: UUID) {
        preferenceCache[actorID] = nil
    }

    private static func cache(_ snapshot: ProductAnalyticsPreferenceSnapshot) {
        if let previous = preferenceCache[snapshot.actorID],
           previous.snapshot.version > snapshot.version { return }
        preferenceCache[snapshot.actorID] = CachedPreference(
            snapshot: snapshot,
            validatedAtUptime: ProcessInfo.processInfo.systemUptime
        )
    }

    static func loadPreference(
        expectedActorID: UUID
    ) async throws -> ProductAnalyticsPreferenceSnapshot {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard ProductAnalyticsOwnerPolicy.canDispatch(
            expectedActorID: expectedActorID,
            authenticatedActorID: session.user.id
        ) else { throw ProductAnalyticsError.accountChanged }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [ProductAnalyticsPreferenceRecord] = try await requestClient
            .rpc("get_my_product_analytics_preference")
            .execute().value
        guard rows.count == 1, rows[0].version >= 0 else {
            throw ProductAnalyticsError.unconfirmed
        }
        let activeSession = try await authClient.auth.session
        guard ProductAnalyticsOwnerPolicy.canApplyResponse(
            requestActorID: session.user.id,
            activeActorID: activeSession.user.id
        ) else { throw ProductAnalyticsError.accountChanged }
        let snapshot = ProductAnalyticsPreferenceSnapshot(actorID: session.user.id, record: rows[0])
        cache(snapshot)
        return snapshot
    }

    static func savePreference(
        expectedActorID: UUID,
        enabled: Bool,
        expectedVersion: Int,
        requestID: UUID
    ) async throws -> ProductAnalyticsPreferenceSaveResult {
        guard expectedVersion >= 0, expectedVersion < Int.max else {
            throw ProductAnalyticsError.invalidInput
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard ProductAnalyticsOwnerPolicy.canDispatch(
            expectedActorID: expectedActorID,
            authenticatedActorID: session.user.id
        ) else { throw ProductAnalyticsError.accountChanged }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        defer { invalidatePreference(actorID: expectedActorID) }
        let receipts: [ProductAnalyticsPreferenceRecord] = try await requestClient
            .rpc("save_my_product_analytics_preference", params:
                ProductAnalyticsPreferenceSaveParameters(
                    p_enabled: enabled,
                    p_expected_version: expectedVersion,
                    p_request_id: requestID
                ))
            .execute().value
        guard receipts.count == 1,
              ProductAnalyticsPreferenceRefreshPolicy.validatesSaveReceipt(
                attemptedValue: enabled,
                expectedVersion: expectedVersion,
                receiptValue: receipts[0].enabled,
                receiptVersion: receipts[0].version
              ) else {
            throw ProductAnalyticsError.unconfirmed
        }
        // A replay can return its original receipt after another device changes the preference.
        let rows: [ProductAnalyticsPreferenceRecord] = try await requestClient
            .rpc("get_my_product_analytics_preference")
            .execute().value
        guard rows.count == 1,
              ProductAnalyticsPreferenceRefreshPolicy.acceptsCurrentPreference(
                receiptValue: receipts[0].enabled,
                receiptVersion: receipts[0].version,
                currentValue: rows[0].enabled,
                currentVersion: rows[0].version
              ) else {
            throw ProductAnalyticsError.unconfirmed
        }
        let activeSession = try await authClient.auth.session
        guard ProductAnalyticsOwnerPolicy.canApplyResponse(
            requestActorID: session.user.id,
            activeActorID: activeSession.user.id
        ) else { throw ProductAnalyticsError.accountChanged }
        return ProductAnalyticsPreferenceSaveResult(
            receiptVersion: receipts[0].version,
            currentPreference: ProductAnalyticsPreferenceSnapshot(actorID: session.user.id, record: rows[0])
        )
    }

    static func recordPageView(
        _ route: ProductAnalyticsRouteKey,
        expectedActorID: UUID
    ) async {
        await record(
            .workspacePageViewed,
            at: route,
            eventID: UUID(),
            expectedActorID: expectedActorID
        )
    }

    static func record(
        _ event: ProductAnalyticsEventName,
        at route: ProductAnalyticsRouteKey,
        eventID: UUID = UUID(),
        expectedActorID: UUID? = nil
    ) async {
        guard !isDisabledForUITest else { return }
        guard CosignBackend.productAnalyticsCollectionEnabled else { return }
        guard route.role == .creator || route.role == .brand else { return }
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let actorID = session.user.id
            guard ProductAnalyticsOwnerPolicy.canDispatch(
                expectedActorID: expectedActorID,
                authenticatedActorID: actorID
            ) else { return }
            let requestClient = try CosignBackend.client(accessToken: session.accessToken)
            let preference: ProductAnalyticsPreferenceSnapshot
            let now = ProcessInfo.processInfo.systemUptime
            if let cached = preferenceCache[actorID],
               now >= cached.validatedAtUptime,
               now - cached.validatedAtUptime <= preferenceCacheMaxAge {
                preference = cached.snapshot
            } else {
                let rows: [ProductAnalyticsPreferenceRecord] = try await requestClient
                    .rpc("get_my_product_analytics_preference")
                    .execute().value
                guard rows.count == 1, rows[0].version >= 0 else { return }
                preference = ProductAnalyticsPreferenceSnapshot(actorID: actorID, record: rows[0])
                cache(preference)
            }
            guard preference.enabled, preference.actorID == actorID else { return }
            let activeSession = try await authClient.auth.session
            guard ProductAnalyticsOwnerPolicy.canApplyResponse(
                requestActorID: actorID,
                activeActorID: activeSession.user.id
            ) else { return }
            let sessionID = sessionIDs[actorID] ?? UUID()
            sessionIDs[actorID] = sessionID
            let _: Bool = try await requestClient
                .rpc("record_my_product_analytics_event", params:
                    ProductAnalyticsEventParameters(
                        p_event_id: eventID,
                        p_session_id: sessionID,
                        p_role: route.role,
                        p_event_name: event,
                        p_route_key: route
                    ))
                .execute().value
        } catch {
            // Analytics is best-effort and must never block workspace behavior.
        }
    }
}

enum ProductAnalyticsError: LocalizedError, Equatable {
    case invalidInput
    case unconfirmed
    case accountChanged

    var errorDescription: String? {
        switch self {
        case .invalidInput: "The analytics preference is invalid."
        case .unconfirmed: "The analytics preference could not be confirmed."
        case .accountChanged: "The signed-in account changed. Reload settings before continuing."
        }
    }
}

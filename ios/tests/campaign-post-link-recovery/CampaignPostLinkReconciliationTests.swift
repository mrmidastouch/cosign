import Foundation

@main
private struct CampaignPostLinkReconciliationTests {
    static func main() async throws {
        let selectedConnection = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let otherConnection = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dealID = UUID()
        let notified = BrandDealCampaignPostNoticeTarget(platform: "youtube", provider_content_id: "QwErTy12345")
        func brandVideo(_ id: String, url videoURL: String? = nil, eligible: Bool = true) -> BrandDealCreatorPostLink {
            BrandDealCreatorPostLink(
                deal_id: dealID, tracking_eligible: eligible, provider_content_id: id,
                provider_content_url: videoURL ?? "https://www.youtube.com/watch?v=\(id)",
                published_at: "2025-06-01T12:00:00Z", linked_at: "2025-06-02T12:00:00Z",
                is_late: false, provider: "youtube"
            )
        }
        precondition(notified.matches(brandVideo("QwErTy12345"), dealID: dealID))
        precondition(!notified.matches(brandVideo("qWeRtY12345"), dealID: dealID))
        precondition(!notified.matches(brandVideo("QwErTy12345"), dealID: UUID()))
        precondition(!notified.matches(brandVideo("QwErTy12345", eligible: false), dealID: dealID))
        precondition(!notified.matches(
            brandVideo("QwErTy12345", url: "https://www.youtube.com/watch?v=qWeRtY12345"), dealID: dealID
        ))
        precondition(!BrandDealCampaignPostNoticeTarget(platform: "other", provider_content_id: "123").isValid)
        precondition(!BrandDealCampaignPostNoticeTarget(platform: "youtube", provider_content_id: "bad").isValid)
        let sameID = "12345678901"
        let tiktok = BrandDealCreatorPostLink(
            deal_id: dealID, tracking_eligible: true, provider_content_id: sameID,
            provider_content_url: "https://www.tiktok.com/@creator/video/\(sameID)",
            published_at: "2025-06-01T12:00:00Z", linked_at: "2025-06-02T12:00:00Z",
            is_late: false, provider: "tiktok"
        )
        precondition(tiktok.isValid && BrandDealCampaignPostNoticeTarget(platform: "youtube", provider_content_id: sameID).isValid)
        precondition(!BrandDealCampaignPostNoticeTarget(platform: "youtube", provider_content_id: sameID).matches(tiktok, dealID: dealID))
        try await testNotifiedPost(dealID: dealID, target: notified, exact: brandVideo("QwErTy12345"),
                                   alternate: brandVideo("qWeRtY12345"))

        precondition(!CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: "youtube", youtubePostMatchingEnabled: false
        ), "A disabled YouTube build must not create new campaign post links")
        precondition(CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: "youtube", youtubePostMatchingEnabled: true
        ), "Configured YouTube campaign matching may create links")
        precondition(CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: "tiktok", youtubePostMatchingEnabled: false
        ), "The YouTube build gate must not disable TikTok post linking")
        precondition(CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: "instagram", youtubePostMatchingEnabled: false
        ), "The YouTube build gate must not disable Instagram post linking")

        precondition(CreatorCampaignPostAccessPolicy.visibleReadInterval == .seconds(15),
            "Visible candidate status is refreshed every fifteen seconds")
        precondition(CreatorCampaignPostAccessPolicy.isDenied(
            errorCode: "42501", errorMessage: "campaign_post_tracking_unavailable"
        ),
            "The server's explicit campaign-post authorization denial clears cached candidates")
        precondition(!CreatorCampaignPostAccessPolicy.isDenied(
            errorCode: "42501", errorMessage: "insufficient_privilege"
        ),
            "Unrelated authorization failures retain the last safe candidate snapshot")
        precondition(!CreatorCampaignPostAccessPolicy.isDenied(
            errorCode: "PGRST301", errorMessage: "campaign_post_tracking_unavailable"
        ),
            "Unrelated auth/network failures retain the last safe candidate snapshot")
        precondition(CreatorCampaignPostAccessPolicy.canLink(
            hasPost: true, isLinked: false, hasPostAccess: true, isInLatestSync: true
        ), "A current unlinked candidate from the selected account may be linked")
        precondition(!CreatorCampaignPostAccessPolicy.canLink(
            hasPost: true, isLinked: true, hasPostAccess: true, isInLatestSync: true
        ), "An already linked post cannot be linked again")
        precondition(!CreatorCampaignPostAccessPolicy.canLink(
            hasPost: false, isLinked: false, hasPostAccess: true, isInLatestSync: true
        ), "A provider status row without a post cannot be linked")
        precondition(!CreatorCampaignPostAccessPolicy.canLink(
            hasPost: true, isLinked: false, hasPostAccess: false, isInLatestSync: true
        ), "A post without selected-account read permission cannot be linked")
        precondition(!CreatorCampaignPostAccessPolicy.canLink(
            hasPost: true, isLinked: false, hasPostAccess: true, isInLatestSync: false
        ), "A historical unlinked post outside the latest feed cannot be linked")

        precondition(CreatorCampaignPostLinkReconciliationPolicy.matchesServerReadback(
            expectedConnectionID: selectedConnection,
            expectedContentID: "123456789",
            readbackConnectionID: selectedConnection,
            readbackContentID: "123456789",
            isVerifiedLinked: true
        ), "The exact server-confirmed account/post pair should reconcile as success")

        precondition(!CreatorCampaignPostLinkReconciliationPolicy.matchesServerReadback(
            expectedConnectionID: selectedConnection,
            expectedContentID: "123456789",
            readbackConnectionID: otherConnection,
            readbackContentID: "123456789",
            isVerifiedLinked: true
        ), "A link from another selected account must not reconcile as success")

        precondition(!CreatorCampaignPostLinkReconciliationPolicy.matchesServerReadback(
            expectedConnectionID: selectedConnection,
            expectedContentID: "123456789",
            readbackConnectionID: selectedConnection,
            readbackContentID: "987654321",
            isVerifiedLinked: true
        ), "A different provider post must not reconcile as success")

        precondition(!CreatorCampaignPostLinkReconciliationPolicy.matchesServerReadback(
            expectedConnectionID: selectedConnection,
            expectedContentID: "123456789",
            readbackConnectionID: selectedConnection,
            readbackContentID: "123456789",
            isVerifiedLinked: false
        ), "An unlinked candidate must not reconcile as success")

        precondition(CreatorCampaignPostRefreshPolicy.shouldRefreshAutomatically(
            hasVideoListScope: true,
            connectionState: "permission_limited",
            syncState: "partial",
            lastSuccessAt: now.addingTimeInterval(-CreatorCampaignPostRefreshPolicy.freshnessWindow),
            now: now
        ), "A permission-limited account with the required feed scope should refresh when stale")

        precondition(!CreatorCampaignPostRefreshPolicy.shouldRefreshAutomatically(
            hasVideoListScope: false,
            connectionState: "permission_limited",
            syncState: "partial",
            lastSuccessAt: now.addingTimeInterval(-CreatorCampaignPostRefreshPolicy.freshnessWindow - 1),
            now: now
        ), "A stale feed must not refresh without its required scope")

        precondition(!CreatorCampaignPostRefreshPolicy.shouldRefreshAutomatically(
            hasVideoListScope: true,
            connectionState: "permission_limited",
            syncState: "syncing",
            lastSuccessAt: now.addingTimeInterval(-CreatorCampaignPostRefreshPolicy.freshnessWindow - 1),
            now: now
        ), "An in-progress feed sync must not start another refresh")

        precondition(CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp(nil),
            "A feed that has never succeeded may omit its last-success timestamp")
        precondition(CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp(
            "2027-01-15T08:00:00Z"
        ), "A parseable server-owned sync timestamp should remain readable")
        precondition(!CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp("not-a-timestamp"),
            "Malformed last-success metadata must fail closed")
        precondition(CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp(
            "2027-01-15T08:00:01Z"
        ), "A server time ahead of a device clock must not invalidate saved posts")
        precondition(CreatorCampaignPostTimestampPolicy.shouldDisplayLastSuccessTimestamp(
            "2027-01-15T08:00:00Z", now: now
        ), "A last-sync label should display a valid time that is not in the device's future")
        precondition(!CreatorCampaignPostTimestampPolicy.shouldDisplayLastSuccessTimestamp(
            "2027-01-15T08:00:01Z", now: now
        ), "A future local last-sync label should be hidden without rejecting the feed")
        precondition(!CreatorCampaignPostTimestampPolicy.shouldDisplayLastSuccessTimestamp(
            "not-a-timestamp", now: now
        ), "Malformed last-sync data should not be presented as a date")

        precondition(CreatorCampaignPostRefreshPolicy.shouldRefreshAutomatically(
            hasVideoListScope: true,
            connectionState: "connected",
            syncState: "never_synced",
            lastSuccessAt: nil,
            now: now
        ), "A never-synced eligible feed should load once")

        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "provider_not_configured"
        ) == .providerUnavailable, "A disabled Instagram sync should explain the build gate")
        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "permission_unavailable"
        ) == .instagramPermissionRequired, "Missing Instagram media permission should request read-only reconnection")
        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "reconnect_instagram"
        ) == .instagramReconnectRequired, "An expired Instagram token should offer reconnection")
        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "try_again_shortly"
        ) == .retrySoon && InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "sync_in_progress"
        ) == .retrySoon, "Rate limits and active syncs should offer a retry")
        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "instagram_posts_unavailable"
        ) == .providerSyncFailed, "Provider feed failures should preserve a retry path")
        precondition(InstagramCampaignPostSyncFailurePolicy.calendarError(
            for: "unexpected"
        ) == .invalidResponse, "Unknown provider errors should fail closed")
        precondition(
            CreatorCampaignCalendarError.instagramReconnectRequired.userMessage(
                platform: "instagram", platformName: "Instagram"
            ) == "Reconnect Instagram to restore access to recent public posts.",
            "Expired Instagram access should show a platform-specific reconnect message"
        )

        print("Campaign post-link recovery, refresh, and Instagram error policy checks passed.")
    }

    private static func testNotifiedPost(
        dealID: UUID, target: BrandDealCampaignPostNoticeTarget, exact: BrandDealCreatorPostLink, alternate: BrandDealCreatorPostLink
    ) async throws {
        let workspaceID = UUID()
        let notificationID = UUID()
        let originalOwner = UUID()
        CosignBackend.ownerID = originalOwner
        let scoped = "get_my_scoped_brand_campaign_post_notice_target"
        let legacy = "get_my_brand_campaign_post_notice_target"
        let youtube = "list_brand_deal_creator_youtube_post_links"
        func resolve(owner: UUID = originalOwner) async throws -> BrandDealCreatorPostLink? {
            try await BrandDealCreatorPostLinksService.notifiedPost(
                notificationID: notificationID, dealID: dealID, workspaceID: workspaceID, expectedUserID: owner
            )
        }
        let scopedArguments = [
            "p_notification_id": notificationID.uuidString, "p_deal_id": dealID.uuidString,
            "p_workspace_id": workspaceID.uuidString
        ]
        let legacyArguments = ["p_notification_id": notificationID.uuidString, "p_deal_id": dealID.uuidString]

        MockClient.seed([[target], [exact]])
        let verified = try await resolve()
        precondition(verified?.provider_content_id == exact.provider_content_id)
        precondition(MockClient.calls.map(\.name) == [scoped, youtube])
        precondition(MockClient.calls[0].arguments == scopedArguments)
        precondition(MockClient.calls[1].arguments == ["p_deal_id": dealID.uuidString])
        precondition(MockClient.filters == [target.provider_content_id])

        for rows in [[alternate], [exact, exact]] {
            MockClient.seed([[target], rows])
            do {
                _ = try await resolve()
                preconditionFailure("A different or ambiguous post must not open")
            } catch CreatorCampaignCalendarError.invalidResponse {}
            precondition(MockClient.calls.map(\.name) == [scoped, youtube])
        }

        MockClient.seed([[BrandDealCampaignPostNoticeTarget]()])
        let unavailable = try await resolve()
        precondition(unavailable == nil && MockClient.calls.map(\.name) == [scoped])

        let missing = PostgrestError(code: "PGRST202")
        MockClient.seed([missing])
        do {
            _ = try await resolve()
            preconditionFailure("Release must surface an unavailable scoped lookup")
        } catch let error as PostgrestError where error.code == "PGRST202" {}
        precondition(MockClient.calls.map(\.name) == [scoped])

        MockClient.seed([])
        do {
            _ = try await resolve(owner: UUID())
            preconditionFailure("The current account must match the opened notice owner")
        } catch CreatorCampaignCalendarError.accountChanged {}
        precondition(MockClient.calls.isEmpty)

        CosignBackend.isProduction = false
        MockClient.seed([missing, [target], [exact]])
        let preview = try await resolve()
        precondition(preview?.provider_content_id == exact.provider_content_id)
        precondition(MockClient.calls.map(\.name) == [scoped, legacy, youtube])
        precondition(MockClient.calls[0].arguments == scopedArguments && MockClient.calls[1].arguments == legacyArguments)

        MockClient.seed([PostgrestError(code: "42501")])
        do {
            _ = try await resolve()
            preconditionFailure("A denied read must not try the legacy lookup")
        } catch let error as PostgrestError where error.code == "42501" {}
        precondition(MockClient.calls.map(\.name) == [scoped])
        print("Brand verified-post notice scope, exact content, and Preview fallback checks passed.")
    }
}

private struct PostgrestError: Error { let code: String }

private enum CosignBackend {
    static var ownerID = UUID()
    static var isProduction = true
    static var client: MockClient { get throws { MockClient() } }

    static func client(accessToken: String) throws -> MockClient {
        precondition(accessToken == "original-session")
        return MockClient()
    }
}

private struct MockClient {
    struct Session {
        let user: User
        let accessToken = "original-session"
    }
    struct User { let id: UUID }
    struct Auth {
        var currentSession: Session? { Session(user: User(id: CosignBackend.ownerID)) }
        var session: Session { get async throws { currentSession! } }
    }
    struct Call {
        let name: String
        let arguments: [String: String]
    }
    struct Response<Value> { let value: Value }

    static var calls: [Call] = []
    static var filters: [String] = []
    static var results: [Any] = []
    let auth = Auth()

    static func seed(_ results: [Any]) {
        self.results = results
        calls = []
        filters = []
    }

    func rpc(_ name: String, params: some Encodable) -> MockClient {
        let arguments = try! JSONDecoder().decode([String: String].self, from: JSONEncoder().encode(params))
        Self.calls.append(Call(name: name, arguments: arguments))
        return self
    }

    func eq(_ key: String, value: String) -> MockClient {
        precondition(key == "provider_content_id")
        Self.filters.append(value)
        return self
    }

    func execute<Value>() async throws -> Response<Value> {
        precondition(!Self.results.isEmpty, "Unexpected lookup")
        let result = Self.results.removeFirst()
        if let error = result as? PostgrestError { throw error }
        return Response(value: result as! Value)
    }
}

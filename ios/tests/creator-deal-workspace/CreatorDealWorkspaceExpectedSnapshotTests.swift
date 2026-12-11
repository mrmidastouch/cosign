import Foundation

@main
private struct CreatorDealWorkspaceExpectedSnapshotTests {
    static func main() {
        let dealID = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
        let campaignID = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let brandID = UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!
        let acceptedAt = "2026-11-13T12:34:56.123Z"
        let workspace = CreatorDealWorkspace(
            campaign_id: campaignID,
            campaign_version: 2,
            campaign_type: .ugc,
            title: "QA creator campaign",
            deal_origin: .campaignApplication,
            accepted_at: "2026-11-13T12:34:56.123+00:00",
            brand_profile_id: brandID,
            brand_handle: "cosign-qa-studio",
            brand_display_name: "Cosign QA Studio"
        )
        let expected = CreatorDealWorkspaceExpectedSnapshot(
            campaignID: campaignID,
            campaignVersion: 2,
            campaignType: "ugc",
            title: "QA creator campaign",
            dealOrigin: "campaign_application",
            acceptedAt: acceptedAt,
            brandProfileID: brandID,
            brandHandle: "cosign-qa-studio",
            brandDisplayName: "Cosign QA Studio"
        )

        precondition(expected.matches(workspace), "Matching immutable deal identity should open.")
        precondition(
            !CreatorDealWorkspaceExpectedSnapshot(
                campaignID: dealID,
                campaignVersion: 2,
                campaignType: "ugc",
                title: "QA creator campaign",
                dealOrigin: "campaign_application",
                acceptedAt: acceptedAt,
                brandProfileID: brandID,
                brandHandle: "cosign-qa-studio",
                brandDisplayName: "Cosign QA Studio"
            ).matches(workspace),
            "A different campaign identity must fail closed."
        )
        precondition(
            !CreatorDealWorkspaceExpectedSnapshot(
                campaignID: campaignID,
                campaignVersion: 1,
                campaignType: "ugc",
                title: "QA creator campaign",
                dealOrigin: "campaign_application",
                acceptedAt: acceptedAt,
                brandProfileID: brandID,
                brandHandle: "cosign-qa-studio",
                brandDisplayName: "Cosign QA Studio"
            ).matches(workspace),
            "A stale campaign version must fail closed."
        )
        precondition(
            !CreatorDealWorkspaceExpectedSnapshot(
                campaignID: campaignID,
                campaignVersion: 2,
                campaignType: "ugc",
                title: "QA creator campaign",
                dealOrigin: "brand_outreach",
                acceptedAt: acceptedAt,
                brandProfileID: brandID,
                brandHandle: "cosign-qa-studio",
                brandDisplayName: "Cosign QA Studio"
            ).matches(workspace),
            "A mismatched deal origin must fail closed."
        )
        precondition(
            !CreatorDealWorkspaceExpectedSnapshot(
                campaignID: campaignID,
                campaignVersion: 2,
                campaignType: "ugc",
                title: "QA creator campaign",
                dealOrigin: "campaign_application",
                acceptedAt: "2026-11-13T12:34:57.123Z",
                brandProfileID: brandID,
                brandHandle: "cosign-qa-studio",
                brandDisplayName: "Cosign QA Studio"
            ).matches(workspace),
            "A different acceptance instant must fail closed."
        )
        precondition(
            !CreatorDealWorkspaceExpectedSnapshot(
                campaignID: campaignID,
                campaignVersion: 2,
                campaignType: "ugc",
                title: "QA creator campaign",
                dealOrigin: "campaign_application",
                acceptedAt: acceptedAt,
                brandProfileID: dealID,
                brandHandle: "cosign-qa-studio",
                brandDisplayName: "Cosign QA Studio"
            ).matches(workspace),
            "A mismatched Brand identity must fail closed."
        )

        print("Creator deal workspace snapshot checks passed.")
    }
}

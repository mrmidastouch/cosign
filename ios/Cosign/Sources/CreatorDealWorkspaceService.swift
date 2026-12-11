import Foundation
import Supabase

struct CreatorDealWorkspaceExample: Decodable, Identifiable {
    let position: Int
    let reference_url: String?
    let note: String?
    var id: Int { position }
}

struct CreatorDealWorkspaceImage: Decodable, Identifiable, Equatable {
    let position: Int
    let storage_path: String
    var id: Int { position }
}

struct CreatorDealDeliverable: Decodable, Identifiable {
    let id: UUID
    let title: String
    let instructions: String?
}

struct CreatorDealWorkspaceUGCDetails: Decodable {
    let posting_model: String?
    let required_platform: String?
    let usage_terms: String?
    let revision_rounds: Int?
    let creator_account_setup: String?
    let follower_minimum: Int?
    let account_age_minimum: String?
}

struct CreatorDealWorkspaceShopDetails: Decodable {
    let product_name: String?
    let shop_product_url: String?
    let product_video_url: String?
}

struct CreatorDealWorkspaceMetaAdsDetails: Decodable {
    let creative_scope: String?
    let planned_ad_budget_minor: Int64?
    let ad_budget_currency_code: String?
    let usage_terms: String?
}

struct CreatorDealWorkspace: Decodable, Identifiable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let accepted_at: String
    var deal_stage: CosignDealStage
    let deal_origin: CosignDealOrigin
    let campaign_type: CosignCampaignType
    let title: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let brand_avatar_path: String?
    let brief: String?
    let requirements: String?
    let deliverables_summary: String?
    let deliverable_items: [CreatorDealDeliverable]
    let required_two_account_platforms: [CosignSocialPlatform]?
    let rights_summary: String?
    let account_requirements: String?
    let due_at: String?
    let examples: [CreatorDealWorkspaceExample]
    let shop_images: [CreatorDealWorkspaceImage]
    let ugc_details: CreatorDealWorkspaceUGCDetails?
    let flat_pay_minor: Int64?
    let currency_code: String?
    let commission_terms: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let shop_details: CreatorDealWorkspaceShopDetails?
    let meta_ads_details: CreatorDealWorkspaceMetaAdsDetails?

    var id: UUID { deal_id }

    var campaignPostTrackingPlatform: String? {
        guard campaign_type == .ugc,
              [.signedPreStart, .inProgress, .creatorMarkedComplete, .brandDispute].contains(deal_stage),
              let details = ugc_details,
              details.creator_account_setup == "existing_account",
              details.posting_model?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                == "creator posts to an existing account",
              let platform = details.required_platform?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              CreatorCampaignPostPlatform.supported.contains(platform) else { return nil }
        return platform
    }
}

/// Identity copied from the accepted deal/deadline row used to open a workroom.
/// It lets the detail read fail closed if its pinned brief is inconsistent
/// with the exact deal the Creator selected.
struct CreatorDealWorkspaceExpectedSnapshot {
    let campaignID: UUID
    let campaignVersion: Int
    let campaignType: String?
    let title: String?
    let dealOrigin: String?
    let acceptedAt: String?
    let brandProfileID: UUID?
    let brandHandle: String?
    let brandDisplayName: String?

    init(
        campaignID: UUID,
        campaignVersion: Int,
        campaignType: String? = nil,
        title: String?,
        dealOrigin: String? = nil,
        acceptedAt: String? = nil,
        brandProfileID: UUID? = nil,
        brandHandle: String? = nil,
        brandDisplayName: String? = nil
    ) {
        self.campaignID = campaignID
        self.campaignVersion = campaignVersion
        self.campaignType = campaignType
        self.title = title
        self.dealOrigin = dealOrigin
        self.acceptedAt = acceptedAt
        self.brandProfileID = brandProfileID
        self.brandHandle = brandHandle
        self.brandDisplayName = brandDisplayName
    }

    func matches(_ workspace: CreatorDealWorkspace) -> Bool {
        campaignID == workspace.campaign_id
            && campaignVersion == workspace.campaign_version
            && (campaignType == nil || campaignType == workspace.campaign_type.rawValue)
            && title == workspace.title
            && (dealOrigin == nil || dealOrigin == workspace.deal_origin.rawValue)
            && Self.matchesTimestamp(acceptedAt, workspace.accepted_at)
            && (brandProfileID == nil || brandProfileID == workspace.brand_profile_id)
            && (brandHandle == nil || brandHandle == workspace.brand_handle)
            && (brandDisplayName == nil || brandDisplayName == workspace.brand_display_name)
    }

    private static func matchesTimestamp(_ expected: String?, _ actual: String) -> Bool {
        guard let expected else { return true }
        guard let expectedDate = timestamp(expected), let actualDate = timestamp(actual) else {
            return false
        }
        return abs(expectedDate.timeIntervalSince(actualDate)) < 0.001
    }

    private static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct CreatorDealWorkspaceMedia {
    let brandAvatarURL: URL?
    var shopImageURLs: [Int: URL]?

    static let empty = Self(brandAvatarURL: nil, shopImageURLs: nil)
}

enum CreatorDealWorkspaceError: Error {
    case invalidDeal
    case mismatchedResult
    case accountChanged
}

enum CreatorDealWorkspaceServiceOwnerPolicy {
    static func mayDispatch(expectedOwnerID: UUID, authenticatedOwnerID: UUID) -> Bool {
        expectedOwnerID == authenticatedOwnerID
    }

    static func mayApply(
        expectedOwnerID: UUID,
        requestOwnerID: UUID,
        activeOwnerID: UUID?
    ) -> Bool {
        expectedOwnerID == requestOwnerID && requestOwnerID == activeOwnerID
    }
}

private struct CreatorDealWorkspaceParameters: Encodable {
    let p_deal_id: UUID
}

enum CreatorDealWorkspaceService {
    static func load(dealID: UUID) async throws -> CreatorDealWorkspace? {
        let session = try await CosignBackend.client.auth.session
        return try await load(dealID: dealID, expectedOwnerID: session.user.id)
    }

    static func load(
        dealID: UUID,
        expectedOwnerID: UUID,
        expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot? = nil
    ) async throws -> CreatorDealWorkspace? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID,
            authenticatedOwnerID: session.user.id
        ) else {
            throw CreatorDealWorkspaceError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorDealWorkspace] = try await requestClient
            .rpc("get_creator_deal_workspace", params: CreatorDealWorkspaceParameters(
                p_deal_id: dealID
            ))
            .execute()
            .value
        let activeSession = try await authClient.auth.session
        guard CreatorDealWorkspaceServiceOwnerPolicy.mayApply(
            expectedOwnerID: expectedOwnerID,
            requestOwnerID: session.user.id,
            activeOwnerID: activeSession.user.id
        ) else {
            throw CreatorDealWorkspaceError.accountChanged
        }
        guard rows.count <= 1 else { throw CreatorDealWorkspaceError.mismatchedResult }
        guard let workspace = rows.first else { return nil }
        let imagePositions = workspace.shop_images.map(\.position)
        let examplePositions = workspace.examples.map(\.position)
        let deliverableIDs = workspace.deliverable_items.map(\.id)
        guard workspace.deal_id == dealID,
              workspace.campaign_version > 0,
              expectedSnapshot.map({ $0.matches(workspace) }) ?? true,
              validTimestamp(workspace.accepted_at),
              Set(imagePositions).count == imagePositions.count,
              Set(examplePositions).count == examplePositions.count,
              Set(deliverableIDs).count == deliverableIDs.count,
              workspace.shop_images.allSatisfy({ $0.position > 0 }),
              workspace.examples.allSatisfy({ $0.position > 0 }) else {
            throw CreatorDealWorkspaceError.mismatchedResult
        }
        return workspace
    }

    static func media(
        for workspace: CreatorDealWorkspace, expectedOwnerID: UUID
    ) async -> CreatorDealWorkspaceMedia {
        let avatarName = PublicCampaignCardsService.safeName(
            workspace.brand_avatar_path,
            bucket: "brand-public-media",
            ownerID: workspace.brand_profile_id
        )
        let avatar: URL?
        if let avatarName, let publicClient = try? CosignBackend.publicClient {
            avatar = try? await publicClient.storage.from("brand-public-media")
                .createSignedURL(path: avatarName, expiresIn: 300)
        } else {
            avatar = nil
        }

        let images = await shopImageURLs(
            for: workspace.campaign_type == .tiktokShop ? workspace.shop_images : [],
            campaignID: workspace.campaign_id, expectedOwnerID: expectedOwnerID
        )
        return CreatorDealWorkspaceMedia(brandAvatarURL: avatar, shopImageURLs: images)
    }

    // The deal RPC supplies the pinned manifest. Storage applies the Creator's
    // deal access when signing each exact object in that brief.
    static func shopImageURLs(
        for photos: [CreatorDealWorkspaceImage], campaignID: UUID, expectedOwnerID: UUID
    ) async -> [Int: URL] {
        guard !Task.isCancelled, !photos.isEmpty,
              let authClient = try? CosignBackend.client,
              let session = try? await authClient.auth.session,
              CreatorDealWorkspaceServiceOwnerPolicy.mayDispatch(
                expectedOwnerID: expectedOwnerID, authenticatedOwnerID: session.user.id
              ), let requestClient = try? CosignBackend.client(accessToken: session.accessToken) else {
            return [:]
        }
        return await signShopImages(photos, campaignID: campaignID, mayRead: {
            CreatorDealWorkspaceServiceOwnerPolicy.mayApply(
                expectedOwnerID: expectedOwnerID, requestOwnerID: session.user.id,
                activeOwnerID: authClient.auth.currentSession?.user.id
            )
        }, sign: { name in
            try? await requestClient.storage.from("campaign-shop-media")
                .createSignedURL(path: name, expiresIn: 300)
        })
    }

    static func signShopImages(
        _ photos: [CreatorDealWorkspaceImage], campaignID: UUID,
        mayRead: () -> Bool, sign: (String) async -> URL?
    ) async -> [Int: URL] {
        var urls: [Int: URL] = [:]
        for photo in photos {
            guard !Task.isCancelled, mayRead() else { return [:] }
            guard let name = PublicCampaignCardsService.safeName(
                photo.storage_path, bucket: "campaign-shop-media", ownerID: campaignID
            ) else { continue }
            let url = await sign(name)
            guard !Task.isCancelled, mayRead() else { return [:] }
            urls[photo.position] = url
        }
        return urls
    }

    static func safeHTTPSURL(_ value: String?) -> URL? {
        guard let value,
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    static func dateLabel(_ value: String) -> String? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return nil }
        return date.formatted(date: .long, time: .omitted)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        dateLabel(value) != nil
    }
}

import Foundation
import Supabase

struct CreatorDealWorkspaceExample: Decodable, Identifiable {
    let position: Int
    let reference_url: String?
    let note: String?
    var id: Int { position }
}

struct CreatorDealWorkspaceImage: Decodable, Identifiable {
    let position: Int
    let storage_path: String
    var id: Int { position }
}

struct CreatorDealDeliverable: Decodable, Identifiable {
    let id: UUID
    let title: String
    let instructions: String?
}

struct CreatorDealWorkspace: Decodable, Identifiable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let accepted_at: String
    let deal_stage: CosignDealStage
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

    var id: UUID { deal_id }
}

struct CreatorDealWorkspaceMedia {
    let brandAvatarURL: URL?
    let shopImageURLs: [URL]
}

enum CreatorDealWorkspaceError: Error {
    case invalidDeal
    case mismatchedResult
}

private struct CreatorDealWorkspaceParameters: Encodable {
    let p_deal_id: UUID
}

enum CreatorDealWorkspaceService {
    static func load(dealID: UUID) async throws -> CreatorDealWorkspace? {
        let rows: [CreatorDealWorkspace] = try await CosignBackend.client
            .rpc("get_creator_deal_workspace", params: CreatorDealWorkspaceParameters(
                p_deal_id: dealID
            ))
            .execute()
            .value
        guard rows.count <= 1 else { throw CreatorDealWorkspaceError.mismatchedResult }
        guard let workspace = rows.first else { return nil }
        guard workspace.deal_id == dealID,
              workspace.campaign_version > 0,
              validTimestamp(workspace.accepted_at),
              workspace.shop_images.allSatisfy({ $0.position > 0 }),
              workspace.examples.allSatisfy({ $0.position > 0 }) else {
            throw CreatorDealWorkspaceError.mismatchedResult
        }
        return workspace
    }

    static func media(for workspace: CreatorDealWorkspace) async -> CreatorDealWorkspaceMedia {
        guard let client = try? CosignBackend.publicClient else {
            return CreatorDealWorkspaceMedia(brandAvatarURL: nil, shopImageURLs: [])
        }
        let avatarName = PublicCampaignCardsService.safeName(
            workspace.brand_avatar_path,
            bucket: "brand-public-media",
            ownerID: workspace.brand_profile_id
        )
        let avatar: URL?
        if let avatarName {
            avatar = try? await client.storage.from("brand-public-media")
                .createSignedURL(path: avatarName, expiresIn: 300)
        } else {
            avatar = nil
        }

        let imageNames = workspace.shop_images.compactMap {
            PublicCampaignCardsService.safeName(
                $0.storage_path,
                bucket: "campaign-shop-media",
                ownerID: workspace.campaign_id
            )
        }
        var images: [URL] = []
        for name in imageNames {
            if let url = try? await client.storage.from("campaign-shop-media")
                .createSignedURL(path: name, expiresIn: 300) {
                images.append(url)
            }
        }
        return CreatorDealWorkspaceMedia(brandAvatarURL: avatar, shopImageURLs: images)
    }

    static func safeHTTPSURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme?.lowercased() == "https",
              url.host != nil else { return nil }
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

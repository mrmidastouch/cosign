import Foundation
import Supabase

struct BrandDiscoverableCreator: Decodable, Identifiable {
    let creator_profile_id: UUID
    let creator_handle: String
    let creator_display_name: String
    let creator_avatar_path: String?
    let creator_bio: String?
    let creator_experience: String
    let creator_campaign_types: [CosignCampaignType]
    let creator_niches: [String]
    let creator_signature: [String]
    let published_at: String

    var id: UUID { creator_profile_id }
}

struct BrandCreatorDiscoveryCursor {
    let publishedAt: String
    let profileID: UUID
}

struct BrandCreatorDiscoveryPage {
    let creators: [BrandDiscoverableCreator]
    let nextCursor: BrandCreatorDiscoveryCursor?
}

enum BrandCreatorDiscoveryError: Error {
    case invalidQuery
    case unconfirmedResult
}

private struct BrandCreatorDiscoveryParameters: Encodable {
    let p_workspace_id: UUID
    let p_search: String?
    let p_campaign_type: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Migration thirty-six is local-only. The service never exposes linked account
// identifiers, private workspaces, or metrics in discovery cards.
enum BrandCreatorDiscoveryService {
    static func list(
        workspaceID: UUID,
        search: String? = nil,
        campaignType: CosignCampaignType? = nil,
        before: BrandCreatorDiscoveryCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandCreatorDiscoveryPage {
        let normalizedSearch = search?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...49).contains(limit),
              normalizedSearch == nil ||
                (normalizedSearch!.count <= 80 &&
                 normalizedSearch!.rangeOfCharacter(from: .controlCharacters) == nil),
              before == nil || validDate(before!.publishedAt) else {
            throw BrandCreatorDiscoveryError.invalidQuery
        }
        let rows: [BrandDiscoverableCreator] = try await CosignBackend.client
            .rpc("list_brand_discoverable_creators", params: BrandCreatorDiscoveryParameters(
                p_workspace_id: workspaceID,
                p_search: normalizedSearch?.isEmpty == true ? nil : normalizedSearch,
                p_campaign_type: campaignType?.rawValue,
                p_before_at: before?.publishedAt,
                p_before_id: before?.profileID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            !row.creator_handle.isEmpty && !row.creator_display_name.isEmpty &&
            validDate(row.published_at)
        }) else { throw BrandCreatorDiscoveryError.unconfirmedResult }
        let pageRows = Array(rows.prefix(limit))
        let next = rows.count > limit ? pageRows.last.map {
            BrandCreatorDiscoveryCursor(
                publishedAt: $0.published_at,
                profileID: $0.creator_profile_id
            )
        } : nil
        return BrandCreatorDiscoveryPage(creators: pageRows, nextCursor: next)
    }

    static func portraitURL(for creator: BrandDiscoverableCreator) async -> URL? {
        await PublishedProfileService.avatarURL(
            profileID: creator.creator_profile_id,
            kind: .creator,
            path: creator.creator_avatar_path
        )
    }

    private static func validDate(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

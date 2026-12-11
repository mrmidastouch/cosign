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
    let creator_brief_fit_score: Int?
    let creator_brief_fit_sort_score: Int?
    let creator_brief_fit_rotation_key: String?
    let published_at: String

    var id: UUID { creator_profile_id }
}

struct BrandCreatorDiscoveryCursor {
    let publishedAt: String
    let profileID: UUID
    let fitSortScore: Int?
    let fitRotationKey: String?

    init(
        publishedAt: String,
        profileID: UUID,
        fitSortScore: Int? = nil,
        fitRotationKey: String? = nil
    ) {
        self.publishedAt = publishedAt
        self.profileID = profileID
        self.fitSortScore = fitSortScore
        self.fitRotationKey = fitRotationKey
    }
}

struct BrandCreatorDiscoveryFitRanking: Equatable {
    let campaignID: UUID
    let campaignVersion: Int

    init(campaign: CampaignSnapshot) {
        campaignID = campaign.campaign.id
        campaignVersion = campaign.version.version
    }
}

private enum BrandCreatorDiscoveryPageValidation {
    private struct Entry {
        let profileID: UUID
        let publishedAt: Date
    }

    static func isValidPage(
        rows: [(profileID: UUID, publishedAt: String)],
        before: (profileID: UUID, publishedAt: String)?
    ) -> Bool {
        guard Set(rows.map { $0.profileID }).count == rows.count else { return false }
        let entries = rows.compactMap { row -> Entry? in
            guard let publishedAt = parseDate(row.publishedAt) else { return nil }
            return Entry(profileID: row.profileID, publishedAt: publishedAt)
        }
        guard entries.count == rows.count else { return false }

        let cursor: Entry?
        if let before {
            guard let publishedAt = parseDate(before.publishedAt) else { return false }
            cursor = Entry(profileID: before.profileID, publishedAt: publishedAt)
        } else {
            cursor = nil
        }

        for index in entries.indices {
            if let cursor, !isOlder(entries[index], than: cursor) { return false }
            if index > entries.startIndex,
               !isOlder(entries[index], than: entries[entries.index(before: index)]) {
                return false
            }
        }
        return true
    }

    struct RankedCursor {
        let fitSortScore: Int
        let rotationKey: String
        let publishedAt: String
        let profileID: UUID
    }

    struct RankedEntry {
        let profileID: UUID
        let publishedAt: String
        let fitScore: Int?
        let fitSortScore: Int
        let rotationKey: String
    }

    static func isValidRankedPage(
        rows: [RankedEntry],
        before: RankedCursor?
    ) -> Bool {
        guard Set(rows.map(\.profileID)).count == rows.count else { return false }
        let entries = rows.compactMap { row -> (RankedEntry, Date)? in
            guard row.fitScore.map({ (0...100).contains($0) }) ?? true,
                  row.fitSortScore == (row.fitScore ?? -1),
                  isRotationKey(row.rotationKey),
                  let date = parseDate(row.publishedAt) else { return nil }
            return (row, date)
        }
        guard entries.count == rows.count else { return false }

        let cursor: (RankedCursor, Date)?
        if let before {
            guard (-1...100).contains(before.fitSortScore),
                  isRotationKey(before.rotationKey),
                  let date = parseDate(before.publishedAt) else { return false }
            cursor = (before, date)
        } else {
            cursor = nil
        }

        for index in entries.indices {
            let (entry, date) = entries[index]
            if let cursor, !isAfter(entry, date, cursor.0, cursor.1) { return false }
            if index > entries.startIndex {
                let previous = entries[entries.index(before: index)]
                if !isRankedBefore(previous.0, previous.1, entry, date) { return false }
            }
        }
        return true
    }

    static func isValidDate(_ value: String) -> Bool {
        parseDate(value) != nil
    }

    private static func isOlder(_ lhs: Entry, than rhs: Entry) -> Bool {
        if lhs.publishedAt != rhs.publishedAt {
            return lhs.publishedAt < rhs.publishedAt
        }
        return lhs.profileID.uuidString < rhs.profileID.uuidString
    }

    private static func isAfter(
        _ row: RankedEntry,
        _ date: Date,
        _ cursor: RankedCursor,
        _ cursorDate: Date
    ) -> Bool {
        if row.fitSortScore != cursor.fitSortScore {
            return row.fitSortScore < cursor.fitSortScore
        }
        if row.rotationKey != cursor.rotationKey {
            return row.rotationKey > cursor.rotationKey
        }
        if date != cursorDate { return date < cursorDate }
        return row.profileID.uuidString < cursor.profileID.uuidString
    }

    private static func isRankedBefore(
        _ lhs: RankedEntry,
        _ lhsDate: Date,
        _ rhs: RankedEntry,
        _ rhsDate: Date
    ) -> Bool {
        if lhs.fitSortScore != rhs.fitSortScore {
            return lhs.fitSortScore > rhs.fitSortScore
        }
        if lhs.rotationKey != rhs.rotationKey {
            return lhs.rotationKey < rhs.rotationKey
        }
        if lhsDate != rhsDate { return lhsDate > rhsDate }
        return lhs.profileID.uuidString > rhs.profileID.uuidString
    }

    private static func isRotationKey(_ value: String) -> Bool {
        value.count == 32 && value.unicodeScalars.allSatisfy {
            CharacterSet(charactersIn: "0123456789abcdef").contains($0)
        }
    }

    private static func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

struct BrandCreatorDiscoveryPage {
    let creators: [BrandDiscoverableCreator]
    let nextCursor: BrandCreatorDiscoveryCursor?
}

enum BrandCreatorDiscoveryError: Error {
    case invalidQuery
    case unconfirmedResult
    case ownerChanged
}

enum BrandCreatorDiscoveryOwnerPolicy {
    static func matches(expectedOwnerID: UUID, activeOwnerID: UUID?) -> Bool {
        activeOwnerID == expectedOwnerID
    }
}

private struct BrandCreatorDiscoveryParameters: Encodable {
    let p_workspace_id: UUID
    let p_search: String?
    let p_campaign_type: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandCreatorDiscoveryFitParameters: Encodable {
    let p_workspace_id: UUID
    let p_campaign_id: UUID
    let p_campaign_version: Int
    let p_search: String?
    let p_campaign_type: String?
    let p_before_fit_sort_score: Int?
    let p_before_fit_rotation_key: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int

    private enum CodingKeys: String, CodingKey {
        case p_workspace_id, p_campaign_id, p_campaign_version, p_search, p_campaign_type
        case p_before_fit_sort_score, p_before_fit_rotation_key, p_before_at, p_before_id, p_limit
    }

    func encode(to encoder: Encoder) throws {
        // The ranked RPC has required, nullable arguments. Omitted keys do not
        // match its PostgREST signature. The ordinary directory has defaults.
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(p_workspace_id, forKey: .p_workspace_id)
        try values.encode(p_campaign_id, forKey: .p_campaign_id)
        try values.encode(p_campaign_version, forKey: .p_campaign_version)
        try values.encode(p_search, forKey: .p_search)
        try values.encode(p_campaign_type, forKey: .p_campaign_type)
        try values.encode(p_before_fit_sort_score, forKey: .p_before_fit_sort_score)
        try values.encode(p_before_fit_rotation_key, forKey: .p_before_fit_rotation_key)
        try values.encode(p_before_at, forKey: .p_before_at)
        try values.encode(p_before_id, forKey: .p_before_id)
        try values.encode(p_limit, forKey: .p_limit)
    }
}

// Migration thirty-six is hosted. The service never exposes linked account
// identifiers, private workspaces, or metrics in discovery cards.
enum BrandCreatorDiscoveryService {
    static func isWorkspaceAccessDenied(_ error: Error) -> Bool {
        guard let postgrestError = error as? PostgrestError else { return false }
        return postgrestError.code == "42501"
    }

    static func isCampaignUnavailable(_ error: Error) -> Bool {
        guard let postgrestError = error as? PostgrestError else { return false }
        return postgrestError.code == "P0002" &&
            postgrestError.message.contains("campaign_unavailable")
    }

    static func list(
        expectedOwnerID: UUID,
        workspaceID: UUID,
        search: String? = nil,
        campaignType: CosignCampaignType? = nil,
        fitRanking: BrandCreatorDiscoveryFitRanking? = nil,
        before: BrandCreatorDiscoveryCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandCreatorDiscoveryPage {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard BrandCreatorDiscoveryOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: session.user.id
        ) else {
            throw BrandCreatorDiscoveryError.ownerChanged
        }
        let normalizedSearch = search?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...49).contains(limit),
              normalizedSearch == nil ||
                (normalizedSearch!.count <= 80 &&
                 normalizedSearch!.rangeOfCharacter(from: .controlCharacters) == nil),
              before == nil ||
                BrandCreatorDiscoveryPageValidation.isValidDate(before!.publishedAt),
              fitRanking == nil
                ? before?.fitSortScore == nil && before?.fitRotationKey == nil
                : before == nil || (before?.fitSortScore != nil && before?.fitRotationKey != nil) else {
            throw BrandCreatorDiscoveryError.invalidQuery
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [BrandDiscoverableCreator]
        if let fitRanking {
            rows = try await requestClient
                .rpc("list_brand_discoverable_creators_ranked_by_brief", params: BrandCreatorDiscoveryFitParameters(
                    p_workspace_id: workspaceID,
                    p_campaign_id: fitRanking.campaignID,
                    p_campaign_version: fitRanking.campaignVersion,
                    p_search: normalizedSearch?.isEmpty == true ? nil : normalizedSearch,
                    p_campaign_type: campaignType?.rawValue,
                    p_before_fit_sort_score: before?.fitSortScore,
                    p_before_fit_rotation_key: before?.fitRotationKey,
                    p_before_at: before?.publishedAt,
                    p_before_id: before?.profileID,
                    p_limit: limit + 1
                ))
                .execute()
                .value
        } else {
            rows = try await requestClient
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
        }
        let activeOwnerID = try? await authClient.auth.session.user.id
        guard BrandCreatorDiscoveryOwnerPolicy.matches(
            expectedOwnerID: expectedOwnerID, activeOwnerID: activeOwnerID
        ) else {
            throw BrandCreatorDiscoveryError.ownerChanged
        }
        let validPage: Bool
        if fitRanking != nil {
            let orderingRows = rows.compactMap { creator -> BrandCreatorDiscoveryPageValidation.RankedEntry? in
                guard let sortScore = creator.creator_brief_fit_sort_score,
                      let rotationKey = creator.creator_brief_fit_rotation_key else { return nil }
                return BrandCreatorDiscoveryPageValidation.RankedEntry(
                    profileID: creator.creator_profile_id,
                    publishedAt: creator.published_at,
                    fitScore: creator.creator_brief_fit_score,
                    fitSortScore: sortScore,
                    rotationKey: rotationKey
                )
            }
            let orderingCursor = before.flatMap { cursor -> BrandCreatorDiscoveryPageValidation.RankedCursor? in
                guard let fitSortScore = cursor.fitSortScore,
                      let rotationKey = cursor.fitRotationKey else { return nil }
                return BrandCreatorDiscoveryPageValidation.RankedCursor(
                    fitSortScore: fitSortScore,
                    rotationKey: rotationKey,
                    publishedAt: cursor.publishedAt,
                    profileID: cursor.profileID
                )
            }
            validPage = orderingRows.count == rows.count &&
                (before == nil || orderingCursor != nil) &&
                BrandCreatorDiscoveryPageValidation.isValidRankedPage(
                    rows: orderingRows, before: orderingCursor
                )
        } else {
            let orderingRows = rows.map {
                (profileID: $0.creator_profile_id, publishedAt: $0.published_at)
            }
            let orderingCursor = before.map {
                (profileID: $0.profileID, publishedAt: $0.publishedAt)
            }
            validPage = BrandCreatorDiscoveryPageValidation.isValidPage(
                rows: orderingRows, before: orderingCursor
            )
        }
        guard rows.count <= limit + 1,
              validPage,
              rows.allSatisfy({ row in
                  !row.creator_handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  !row.creator_display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
              }) else { throw BrandCreatorDiscoveryError.unconfirmedResult }
        let pageRows = Array(rows.prefix(limit))
        let next = rows.count > limit ? pageRows.last.map {
            BrandCreatorDiscoveryCursor(
                publishedAt: $0.published_at,
                profileID: $0.creator_profile_id,
                fitSortScore: fitRanking == nil ? nil : $0.creator_brief_fit_sort_score,
                fitRotationKey: fitRanking == nil ? nil : $0.creator_brief_fit_rotation_key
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
}

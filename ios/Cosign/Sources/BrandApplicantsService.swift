import Foundation
import Supabase

enum BrandApplicantFilter: String, Encodable, CaseIterable {
    case all
    case toReview = "to_review"
    case submitted
    case underReview = "under_review"
    case accepted
    case passed
    case withdrawnByCreator = "withdrawn_by_creator"
    case campaignClosed = "campaign_closed"
}

struct BrandApplicantAccount: Decodable {
    let position: Int
    let platform: CosignSocialPlatform
    let display_handle: String?
    let state: CosignSocialConnectionState
    let ownership_verified_at: String?
    let last_synced_at: String?
}

struct BrandApplicantRow: Decodable, Identifiable {
    let application_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let application_state: CosignApplicationState
    let pitch: String?
    let submitted_at: String
    let creator_profile_id: UUID
    let creator_handle: String?
    let creator_display_name: String?
    let creator_avatar_path: String?
    let creator_bio: String?
    let creator_experience: String?
    let creator_niches: [String]?
    let creator_signature: [String]?
    let creator_work_example_urls: [String]?
    let selected_accounts: [BrandApplicantAccount]

    var id: UUID { application_id }
}

struct BrandApplicantCursor {
    let submittedAt: String
    let applicationID: UUID
}

struct BrandApplicantPage {
    let applicants: [BrandApplicantRow]
    let nextCursor: BrandApplicantCursor?
}

enum BrandApplicantsError: Error {
    case invalidPage
    case mismatchedResult
}

private struct BrandApplicantParameters: Encodable {
    let p_campaign_id: UUID
    let p_campaign_version: Int
    let p_filter: BrandApplicantFilter
    let p_search: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

// Migration twenty-two is local-only. The RPC checks active Brand membership
// before returning a campaign's application or selected-account evidence.
enum BrandApplicantsService {
    static func list(
        campaignID: UUID,
        version: Int,
        filter: BrandApplicantFilter = .all,
        search: String = "",
        before: BrandApplicantCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandApplicantPage {
        guard version > 0, (1...49).contains(limit), search.count <= 80,
              search == search.trimmingCharacters(in: .whitespacesAndNewlines),
              !search.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw BrandApplicantsError.invalidPage
        }
        if let before, !validTimestamp(before.submittedAt) {
            throw BrandApplicantsError.invalidPage
        }
        let rows: [BrandApplicantRow] = try await CosignBackend.client
            .rpc("list_brand_applicants", params: BrandApplicantParameters(
                p_campaign_id: campaignID,
                p_campaign_version: version,
                p_filter: filter,
                p_search: search.isEmpty ? nil : search,
                p_before_at: before?.submittedAt,
                p_before_id: before?.applicationID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.campaign_id == campaignID && row.campaign_version == version &&
            validTimestamp(row.submitted_at) && row.selected_accounts.count <= 10 &&
            row.selected_accounts.allSatisfy { $0.position > 0 }
        }) else { throw BrandApplicantsError.mismatchedResult }
        let applicants = Array(rows.prefix(limit))
        let next = rows.count > limit ? applicants.last.map {
            BrandApplicantCursor(submittedAt: $0.submitted_at, applicationID: $0.application_id)
        } : nil
        return BrandApplicantPage(applicants: applicants, nextCursor: next)
    }

    static func avatarURL(for applicant: BrandApplicantRow) async -> URL? {
        guard applicant.creator_handle != nil,
              let path = applicant.creator_avatar_path else { return nil }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0] == "public-profile-media",
              UUID(uuidString: String(parts[1])) == applicant.creator_profile_id else { return nil }
        let filename = parts[2].split(separator: ".", omittingEmptySubsequences: false)
        guard filename.count == 2, UUID(uuidString: String(filename[0])) != nil,
              ["jpg", "jpeg", "png", "webp"].contains(filename[1].lowercased()) else {
            return nil
        }
        return try? await CosignBackend.client.storage
            .from("public-profile-media")
            .createSignedURL(path: String(parts[1]) + "/" + String(parts[2]), expiresIn: 300)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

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

    static let queueCases: [BrandApplicantFilter] = [
        .toReview, .all, .submitted, .underReview, .accepted, .passed,
        .withdrawnByCreator, .campaignClosed
    ]

    var title: String {
        switch self {
        case .all: "All"
        case .toReview: "To review"
        case .submitted: "Submitted"
        case .underReview: "In review"
        case .accepted: "Accepted"
        case .passed: "Passed"
        case .withdrawnByCreator: "Withdrawn"
        case .campaignClosed: "Closed"
        }
    }
}

struct BrandApplicantAccount: Decodable {
    let position: Int
    let platform: CosignSocialPlatform
    let display_handle: String?
    let provider_display_name: String?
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

struct BrandApplicantSavedDeal: Decodable {
    let id: UUID
    let application_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let brand_workspace_id: UUID

    func matches(applicationID: UUID, campaignID: UUID, version: Int, workspaceID: UUID) -> Bool {
        application_id == applicationID && campaign_id == campaignID &&
            campaign_version == version && brand_workspace_id == workspaceID
    }
}

struct BrandApplicantDeepLink {
    let applicant: BrandApplicantRow
    let campaignTitle: String
    let campaignKind: CosignCampaignType
    let ugcRequirements: BrandApplicantUGCRequirements?
}

struct BrandApplicantUGCBriefScope: Equatable {
    let ownerID: UUID
    let workspaceID: UUID
    let campaignID: UUID
    let applicationID: UUID
    let version: Int
}

struct BrandApplicantUGCRequirements {
    let title: String
    let terms: BrandApplicantUGCAccountTerms
    let requiredAccountPairs: [CosignSocialPlatform]
    let accountRequirements: String?

    var hasRequirements: Bool {
        terms.accountSetupLabel != nil || terms.follower_minimum != nil || terms.accountAgeLabel != nil
            || !requiredAccountPairs.isEmpty || accountRequirements != nil
    }
}

struct BrandApplicantUGCAccountTerms: Decodable {
    let campaign_id: UUID
    let version: Int
    let creator_account_setup: String?
    let follower_minimum: Int?
    let account_age_minimum: String?

    var accountSetupLabel: String? {
        switch creator_account_setup {
        case "new_account": "New Creator account"
        case "existing_account": "Existing Creator account"
        default: nil
        }
    }

    var accountAgeLabel: String? {
        switch account_age_minimum {
        case "none": "No minimum"
        case "3_months": "At least 3 months"
        case "6_months": "At least 6 months"
        case "1_year": "At least 1 year"
        default: nil
        }
    }

    func matches(campaignID: UUID, expectedVersion: Int) -> Bool {
        campaign_id == campaignID && version == expectedVersion && expectedVersion > 0
            && UGCCreatorAccountRequirementRules.issue(
                accountSetup: creator_account_setup ?? "",
                followerMinimum: follower_minimum.map { String($0) } ?? "",
                accountAgeMinimum: account_age_minimum ?? "",
                requireComplete: false
            ) == nil
    }
}

struct BrandPassAttempt {
    let actorID: UUID
    let applicationID: UUID
    let expectedState: CosignApplicationState
    let requestID: UUID
}

struct BrandAcceptAttempt {
    let actorID: UUID
    let applicationID: UUID
    let expectedState: CosignApplicationState
    let requestID: UUID
}

struct BrandMarkUnderReviewAttempt {
    let actorID: UUID
    let campaignID: UUID
    let workspaceID: UUID
    let applicationID: UUID
    let campaignVersion: Int
    let expectedState: CosignApplicationState
    let requestID: UUID
}

enum BrandApplicantsError: Error {
    case invalidPage
    case mismatchedResult
    case accessDenied
    case ownerChanged
    case ownerChangedAfterRequest
}

enum BrandApplicantOwnerPolicy {
    static func mayDispatch(expectedActorID: UUID, activeActorID: UUID?) -> Bool {
        expectedActorID == activeActorID
    }
}

enum BrandApplicantDisplayRules {
    static func hasAppliedSearch(_ search: String) -> Bool {
        !search.isEmpty
    }

    static func normalizedSearch(_ value: String) -> String {
        let sanitized = value.unicodeScalars.map { scalar in
            CharacterSet.controlCharacters.contains(scalar) ? " " : String(scalar)
        }.joined()
        let words = sanitized.split(whereSeparator: { $0.isWhitespace })
        return String(words.joined(separator: " ").prefix(80))
    }

    static func externalURL(_ value: String?) -> URL? {
        guard let value,
              let components = URLComponents(
                string: value.trimmingCharacters(in: .whitespacesAndNewlines)
              ),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil else {
            return nil
        }
        return components.url
    }
}

enum BrandApplicantQueueAccessibility {
    static func paginationLabel(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "Loading more applicants" }
        if failed { return "Retry loading more applicants" }
        return "Load more applicants"
    }

    static func paginationHint(isLoading: Bool, failed: Bool) -> String {
        if isLoading { return "The next applicant page is loading." }
        if failed { return "Retries the next applicant page." }
        return "Loads the next applicant page."
    }
}

enum BrandApplicantDecisionFailurePolicy {
    static func isUnderReviewRPCUnavailable(code: String?) -> Bool {
        code == "PGRST202" || code == "42883"
    }
}

private struct BrandApplicantParameters: Encodable {
    let p_campaign_id: UUID
    let p_campaign_version: Int?
    let p_filter: BrandApplicantFilter
    let p_search: String?
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct BrandApplicantDetailParameters: Encodable {
    let p_application_id: UUID
    let p_campaign_id: UUID
}

private struct BrandApplicantReviewScope: Encodable {
    let p_workspace_id: UUID
    let p_campaign_id: UUID
}

private struct BrandApplicantCampaignContext: Decodable {
    let brand_workspace_id: UUID
    let kind: CosignCampaignType
}

private struct BrandApplicantVersionContext: Decodable {
    let campaign_id: UUID
    let version: Int
    let kind: CosignCampaignType
    let title: String?
    let required_two_account_platforms: [CosignSocialPlatform]?
    let account_requirements: String?
}

private struct BrandPassParameters: Encodable {
    let p_application_id: UUID
    let p_expected_state: CosignApplicationState
    let p_request_id: UUID
}

private struct BrandAcceptanceReceiptParameters: Encodable {
    let p_application_id: UUID
    let p_campaign_id: UUID
    let p_brand_workspace_id: UUID
    let p_campaign_version: Int
    let p_expected_state: CosignApplicationState
    let p_request_id: UUID
}

private struct BrandMarkUnderReviewParameters: Encodable {
    let p_application_id: UUID
    let p_brand_workspace_id: UUID
    let p_campaign_version: Int
    let p_expected_state: CosignApplicationState
    let p_request_id: UUID
}

// The scoped-applicant migration chain checks the campaign-level review grant
// before returning application or selected-account evidence.
enum BrandApplicantsService {
    static func canReview(
        campaignID: UUID, workspaceID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Bool {
        let authClient = try CosignBackend.client
        func verifySession() throws {
            try Task.checkCancellation()
            guard expectedSession.sessionID != nil,
                  authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
                throw BrandApplicantsError.ownerChanged
            }
        }
        try verifySession()
        let session = try await authClient.auth.session
        guard EmailAuthService.recoveryIdentity(session) == expectedSession else {
            throw BrandApplicantsError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        try verifySession()
        do {
            let allowed: Bool = try await requestClient.rpc(
                "can_my_brand_review_campaign_applications",
                params: BrandApplicantReviewScope(p_workspace_id: workspaceID, p_campaign_id: campaignID)
            ).execute().value
            try verifySession()
            return allowed
        } catch let error as PostgrestError where error.code == "PGRST202" && !CosignBackend.isProduction {
            // Older Preview backends can confirm access through the existing queue.
            try verifySession()
            let context: BrandApplicantCampaignContext? = try await requestClient.from("campaigns")
                .select("brand_workspace_id,kind")
                .eq("id", value: campaignID.uuidString)
                .eq("brand_workspace_id", value: workspaceID.uuidString)
                .maybeSingle().execute().value
            try verifySession()
            guard context?.brand_workspace_id == workspaceID else { return false }
            _ = try await requestClient.rpc("list_brand_applicants", params: BrandApplicantParameters(
                p_campaign_id: campaignID, p_campaign_version: nil, p_filter: .all,
                p_search: nil, p_before_at: nil, p_before_id: nil, p_limit: 1
            )).select("application_id").execute()
            try verifySession()
            return true
        }
    }

    // Resolve the active Brand workspace through the same RLS-protected
    // campaign context used for applicant details before opening an accepted deal.
    static func workspaceID(campaignID: UUID, expectedOwnerID: UUID) async throws -> UUID {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedOwnerID
        )
        let campaign: BrandApplicantCampaignContext? = try await requestClient
            .from("campaigns")
            .select("brand_workspace_id,kind")
            .eq("id", value: campaignID.uuidString)
            .maybeSingle().execute().value
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard let campaign else { throw BrandApplicantsError.accessDenied }
        return campaign.brand_workspace_id
    }

    // Resolve one exact application and its pinned campaign title after the
    // server checks review permission for that specific campaign.
    static func get(
        applicationID: UUID, campaignID: UUID, workspaceID: UUID,
        expectedOwnerID: UUID, ugcRequirementsVersion: Int? = nil
    ) async throws -> BrandApplicantDeepLink? {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedOwnerID
        )
        let rows: [BrandApplicantRow] = try await requestClient
            .rpc("get_brand_applicant", params: BrandApplicantDetailParameters(
                p_application_id: applicationID, p_campaign_id: campaignID
            ))
            .execute().value
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count <= 1 else { throw BrandApplicantsError.mismatchedResult }
        guard let applicant = rows.first else { return nil }
        guard applicant.application_id == applicationID,
              applicant.campaign_id == campaignID,
              applicant.campaign_version > 0,
              ugcRequirementsVersion == nil || ugcRequirementsVersion == applicant.campaign_version,
              validTimestamp(applicant.submitted_at),
              applicant.selected_accounts.count <= 10,
              Set(applicant.selected_accounts.map(\.position)).count == applicant.selected_accounts.count,
              applicant.selected_accounts.allSatisfy({ $0.position > 0 }) else {
            throw BrandApplicantsError.mismatchedResult
        }
        let campaign: BrandApplicantCampaignContext? = try await requestClient
            .from("campaigns")
            .select("brand_workspace_id,kind")
            .eq("id", value: campaignID.uuidString)
            .maybeSingle().execute().value
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard let campaign else {
            // The detail RPC was authorized, but a concurrent membership
            // change can make this RLS-protected context read disappear.
            throw BrandApplicantsError.accessDenied
        }
        guard campaign.brand_workspace_id == workspaceID else {
            throw BrandApplicantsError.accessDenied
        }
        let baseVersionColumns = "campaign_id,version,kind,title"
        let versionColumns = ugcRequirementsVersion == nil
            ? baseVersionColumns
            : baseVersionColumns + ",required_two_account_platforms,account_requirements"
        let version: BrandApplicantVersionContext? = try await requestClient
            .from("campaign_versions")
            .select(versionColumns)
            .eq("campaign_id", value: campaignID.uuidString)
            .eq("version", value: String(applicant.campaign_version))
            .maybeSingle().execute().value
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard let version, version.campaign_id == campaignID, version.kind == campaign.kind,
              version.version == applicant.campaign_version else {
            throw BrandApplicantsError.mismatchedResult
        }
        let title = version.title ?? "Untitled campaign"
        let ugcRequirements: BrandApplicantUGCRequirements?
        if let ugcRequirementsVersion {
            guard version.kind == .ugc else { throw BrandApplicantsError.mismatchedResult }
            let terms: BrandApplicantUGCAccountTerms? = try await requestClient
                .from("campaign_ugc_details")
                .select("campaign_id,version,creator_account_setup,follower_minimum,account_age_minimum")
                .eq("campaign_id", value: campaignID.uuidString)
                .eq("version", value: String(ugcRequirementsVersion))
                .maybeSingle().execute().value
            try verifyOwner(
                expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
                authClient: authClient
            )
            let accountPairs = version.required_two_account_platforms ?? []
            guard let terms, terms.matches(campaignID: campaignID, expectedVersion: ugcRequirementsVersion),
                  Set(accountPairs).count == accountPairs.count else {
                throw BrandApplicantsError.mismatchedResult
            }
            let note = version.account_requirements?.trimmingCharacters(in: .whitespacesAndNewlines)
            ugcRequirements = BrandApplicantUGCRequirements(
                title: title, terms: terms, requiredAccountPairs: accountPairs,
                accountRequirements: note?.isEmpty == false ? note : nil
            )
        } else {
            ugcRequirements = nil
        }
        return BrandApplicantDeepLink(
            applicant: applicant,
            campaignTitle: title,
            campaignKind: version.kind,
            ugcRequirements: ugcRequirements
        )
    }

    static func savedDealID(
        for applicant: BrandApplicantRow, workspaceID: UUID, expectedOwnerID: UUID
    ) async throws -> UUID? {
        guard applicant.application_state == .accepted, applicant.campaign_version > 0 else {
            throw BrandApplicantsError.mismatchedResult
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedOwnerID
        )
        let deal: BrandApplicantSavedDeal? = try await requestClient
            .from("deals")
            .select("id,application_id,campaign_id,campaign_version,brand_workspace_id")
            .eq("application_id", value: applicant.application_id.uuidString)
            .eq("campaign_id", value: applicant.campaign_id.uuidString)
            .eq("campaign_version", value: applicant.campaign_version)
            .eq("brand_workspace_id", value: workspaceID.uuidString)
            .maybeSingle().execute().value
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard let deal else { return nil }
        guard deal.matches(
            applicationID: applicant.application_id, campaignID: applicant.campaign_id,
            version: applicant.campaign_version, workspaceID: workspaceID
        ) else { throw BrandApplicantsError.mismatchedResult }
        return deal.id
    }

    static func acceptanceReceipt(for attempt: BrandApplicantDecisionAttempt) async throws -> UUID? {
        guard attempt.operation == .accept, let workspaceID = attempt.workspaceID,
              let campaignVersion = attempt.campaignVersion, campaignVersion > 0,
              attempt.expectedState == .submitted || attempt.expectedState == .underReview else {
            throw BrandApplicantsError.mismatchedResult
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorID
        )
        do {
            let dealID: UUID? = try await requestClient
                .rpc("get_my_brand_application_acceptance_receipt", params: BrandAcceptanceReceiptParameters(
                    p_application_id: attempt.applicationID, p_campaign_id: attempt.campaignID,
                    p_brand_workspace_id: workspaceID, p_campaign_version: campaignVersion,
                    p_expected_state: attempt.expectedState, p_request_id: attempt.requestID
                ))
                .execute().value
            try verifyOwner(
                expectedActorID: attempt.actorID, sessionOwnerID: sessionOwnerID, authClient: authClient
            )
            return dealID
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(
                expectedActorID: attempt.actorID, sessionOwnerID: sessionOwnerID, authClient: authClient
            )
            return nil
        }
    }

    static func accept(_ attempt: BrandAcceptAttempt) async throws -> UUID {
        guard attempt.expectedState == .submitted || attempt.expectedState == .underReview else {
            throw BrandApplicantsError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorID
        )
        let dealID: UUID = try await requestClient
            .rpc("accept_campaign_application", params: BrandPassParameters(
                p_application_id: attempt.applicationID,
                p_expected_state: attempt.expectedState,
                p_request_id: attempt.requestID
            ))
            .execute()
            .value
        try verifyOwner(
            expectedActorID: attempt.actorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        return dealID
    }

    static func markUnderReview(
        _ attempt: BrandMarkUnderReviewAttempt
    ) async throws -> CosignApplicationState {
        guard attempt.expectedState == .submitted, attempt.campaignVersion > 0 else {
            throw BrandApplicantsError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorID
        )
        let state: CosignApplicationState = try await requestClient
            .rpc("mark_campaign_application_under_review", params: BrandMarkUnderReviewParameters(
                p_application_id: attempt.applicationID,
                p_brand_workspace_id: attempt.workspaceID,
                p_campaign_version: attempt.campaignVersion,
                p_expected_state: attempt.expectedState,
                p_request_id: attempt.requestID
            ))
            .execute()
            .value
        try verifyOwner(
            expectedActorID: attempt.actorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard state == .underReview else { throw BrandApplicantsError.mismatchedResult }
        return state
    }

    static func pass(_ attempt: BrandPassAttempt) async throws -> CosignApplicationState {
        guard attempt.expectedState == .submitted || attempt.expectedState == .underReview else {
            throw BrandApplicantsError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: attempt.actorID
        )
        let state: CosignApplicationState = try await requestClient
            .rpc("pass_campaign_application", params: BrandPassParameters(
                p_application_id: attempt.applicationID,
                p_expected_state: attempt.expectedState,
                p_request_id: attempt.requestID
            ))
            .execute()
            .value
        try verifyOwner(
            expectedActorID: attempt.actorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard state == .passed else { throw BrandApplicantsError.mismatchedResult }
        return state
    }

    // Pin decisions to the account that created the durable retry record. A
    // workspace member change between the view's auth check and RPC dispatch
    // must never attribute this decision to the newly active Brand account.
    private static func ownerPinnedClients(
        expectedActorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID,
            activeActorID: session.user.id
        ) else {
            throw BrandApplicantsError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID,
            activeActorID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw BrandApplicantsError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedActorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard BrandApplicantOwnerPolicy.mayDispatch(
            expectedActorID: expectedActorID,
            activeActorID: activeOwnerID
        ), activeOwnerID == sessionOwnerID else {
            // The request is already bound to the original session, so retain
            // its idempotency key and require that owner to replay for UI state.
            throw BrandApplicantsError.ownerChangedAfterRequest
        }
    }

    static func list(
        campaignID: UUID,
        expectedOwnerID: UUID,
        version: Int? = nil,
        filter: BrandApplicantFilter = .all,
        search: String = "",
        before: BrandApplicantCursor? = nil,
        limit: Int = 20
    ) async throws -> BrandApplicantPage {
        guard version.map({ $0 > 0 }) ?? true,
              (1...49).contains(limit), search.count <= 80,
              search == search.trimmingCharacters(in: .whitespacesAndNewlines),
              !search.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw BrandApplicantsError.invalidPage
        }
        if let before, !validTimestamp(before.submittedAt) {
            throw BrandApplicantsError.invalidPage
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedActorID: expectedOwnerID
        )
        let rows: [BrandApplicantRow] = try await requestClient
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
        try verifyOwner(
            expectedActorID: expectedOwnerID, sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count <= limit + 1, rows.allSatisfy({ row in
            row.campaign_id == campaignID && row.campaign_version > 0 &&
            (version == nil || row.campaign_version == version) &&
            validTimestamp(row.submitted_at) && row.selected_accounts.count <= 10 &&
            Set(row.selected_accounts.map(\.position)).count == row.selected_accounts.count &&
            row.selected_accounts.allSatisfy { $0.position > 0 } &&
            matches(row.application_state, filter: filter)
        }),
              Set(rows.map(\.application_id)).count == rows.count,
              isOrdered(rows) else { throw BrandApplicantsError.mismatchedResult }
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
        timestamp(value) != nil
    }

    private static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    static func matches(
        _ state: CosignApplicationState, filter: BrandApplicantFilter
    ) -> Bool {
        switch filter {
        case .all:
            true
        case .toReview:
            state == .submitted || state == .underReview
        case .submitted:
            state == .submitted
        case .underReview:
            state == .underReview
        case .accepted:
            state == .accepted
        case .passed:
            state == .passed
        case .withdrawnByCreator:
            state == .withdrawnByCreator
        case .campaignClosed:
            state == .campaignClosed
        }
    }

    private static func isOrdered(_ rows: [BrandApplicantRow]) -> Bool {
        guard rows.count > 1 else { return true }
        for index in 1..<rows.count {
            let previous = rows[index - 1]
            let next = rows[index]
            guard let previousDate = timestamp(previous.submitted_at),
                  let nextDate = timestamp(next.submitted_at) else { return false }
            if previousDate < nextDate { return false }
            if previousDate == nextDate,
               previous.application_id.uuidString.lowercased() <=
                next.application_id.uuidString.lowercased() {
                return false
            }
        }
        return true
    }
}

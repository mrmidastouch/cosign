import Foundation
import Security
import Supabase

enum CosignSocialPlatform: String, Codable, Hashable {
    case tiktok
    case tiktokShop = "tiktok_shop"
    case instagram
    case facebook
    case youtube
}

enum CosignSocialConnectionState: String, Codable {
    case authorizationPending = "authorization_pending"
    case connected
    case syncPending = "sync_pending"
    case healthy
    case permissionLimited = "permission_limited"
    case disconnected
    case revoked
    case providerUnavailable = "provider_unavailable"
}

struct CreatorSocialConnection: Decodable {
    let id: UUID
    let creator_user_id: UUID
    let platform: CosignSocialPlatform
    let display_handle: String?
    let provider_display_name: String?
    let state: CosignSocialConnectionState
    let ownership_verified_at: String?
    let last_synced_at: String?

    var displayIdentity: String? {
        NativeTikTokConnectionPolicy.displayIdentity(
            handle: display_handle,
            providerDisplayName: provider_display_name
        )
    }
}

enum CosignApplicationState: String, Codable {
    case submitted
    case underReview = "under_review"
    case accepted
    case passed
    case withdrawnByCreator = "withdrawn_by_creator"
    case campaignClosed = "campaign_closed"
}

struct CreatorApplicationStatus: Decodable, Equatable {
    let application_id: UUID
    let application_state: CosignApplicationState
}

struct CreatorCampaignApplicationStatus: Decodable, Equatable {
    let campaign_id: UUID
    let campaign_version: Int
    let application_id: UUID
    let application_state: CosignApplicationState
}

enum CreatorApplicationStatusPresentation {
    static func title(for state: CosignApplicationState) -> String {
        switch state {
        case .submitted: "Submitted"
        case .underReview: "Under review"
        case .accepted: "Accepted"
        case .passed: "Passed"
        case .withdrawnByCreator: "Withdrawn"
        case .campaignClosed: "Campaign closed"
        }
    }

    static func symbol(for state: CosignApplicationState) -> String {
        switch state {
        case .submitted: "paperplane.fill"
        case .underReview: "clock.fill"
        case .accepted: "checkmark.circle.fill"
        case .passed: "xmark.circle.fill"
        case .withdrawnByCreator: "arrow.uturn.backward.circle.fill"
        case .campaignClosed: "lock.fill"
        }
    }

    static func detail(for state: CosignApplicationState) -> String {
        switch state {
        case .submitted: "The Brand hasn’t started reviewing your application."
        case .underReview: "The Brand is reviewing your application."
        case .accepted: "Your application was accepted."
        case .passed: "The Brand passed on this application."
        case .withdrawnByCreator: "You withdrew this application."
        case .campaignClosed: "The campaign closed before this application was decided."
        }
    }
}

enum CampaignApplicationError: Error {
    case invalidConnectionList
    case invalidApplicationStatusRequest
    case invalidApplicationStatusResult
    case invalidApplicationWithdrawalRequest
    case invalidApplicationWithdrawalResult
    case ownerChanged
}

enum CampaignApplicationMutationOwnerPolicy {
    static func mayDispatch(expectedCreatorID: UUID, activeOwnerID: UUID?) -> Bool {
        expectedCreatorID == activeOwnerID
    }
}

struct CampaignApplicationWithdrawalAttempt: Codable, Equatable {
    let campaignID: UUID
    let applicationID: UUID
    let campaignVersion: Int
    let creatorID: UUID
    let expectedState: CosignApplicationState
    let requestID: UUID

    init(
        campaignID: UUID,
        applicationID: UUID,
        campaignVersion: Int,
        creatorID: UUID,
        expectedState: CosignApplicationState,
        requestID: UUID = UUID()
    ) {
        self.campaignID = campaignID
        self.applicationID = applicationID
        self.campaignVersion = campaignVersion
        self.creatorID = creatorID
        self.expectedState = expectedState
        self.requestID = requestID
    }

    var isValid: Bool {
        campaignVersion > 0 && CampaignApplicationWithdrawalPolicy.canWithdraw(expectedState)
    }
}

enum CampaignApplicationWithdrawalPolicy {
    static func canWithdraw(_ state: CosignApplicationState) -> Bool {
        state == .submitted || state == .underReview
    }

    static func matches(
        _ attempt: CampaignApplicationWithdrawalAttempt,
        campaignID: UUID,
        applicationID: UUID,
        campaignVersion: Int,
        creatorID: UUID
    ) -> Bool {
        attempt.isValid
            && attempt.campaignID == campaignID
            && attempt.applicationID == applicationID
            && attempt.campaignVersion == campaignVersion
            && attempt.creatorID == creatorID
    }

    static func shouldKeepPendingAttempt(
        _ attempt: CampaignApplicationWithdrawalAttempt,
        status: CreatorApplicationStatus?,
        campaignID: UUID,
        campaignVersion: Int,
        creatorID: UUID
    ) -> Bool {
        guard let status,
              matches(
                attempt,
                campaignID: campaignID,
                applicationID: status.application_id,
                campaignVersion: campaignVersion,
                creatorID: creatorID
              ) else { return false }
        return status.application_state == attempt.expectedState
    }
}

enum CampaignApplicationWithdrawalStoreError: Error {
    case unavailable
    case invalidAttempt
    case anotherAttemptPending
}

// A withdrawal's idempotency key and expected state must survive app restarts.
// The record is private to this Creator, campaign, and published version.
enum CampaignApplicationWithdrawalAttemptStore {
    private static let service = "com.cosign.campaign-application-withdrawal.v1"

    private static func query(campaignID: UUID, creatorID: UUID, version: Int) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(campaignID.uuidString.lowercased()):\(creatorID.uuidString.lowercased()):\(version)"
        ]
    }

    static func load(
        campaignID: UUID, creatorID: UUID, version: Int
    ) throws -> CampaignApplicationWithdrawalAttempt? {
        var request = query(campaignID: campaignID, creatorID: creatorID, version: version)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CampaignApplicationWithdrawalStoreError.unavailable
        }
        guard let data = result as? Data,
              let attempt = try? JSONDecoder().decode(
                CampaignApplicationWithdrawalAttempt.self, from: data
              ),
              attempt.campaignID == campaignID,
              attempt.creatorID == creatorID,
              attempt.campaignVersion == version,
              attempt.isValid else {
            throw CampaignApplicationWithdrawalStoreError.invalidAttempt
        }
        return attempt
    }

    static func save(_ attempt: CampaignApplicationWithdrawalAttempt) throws {
        guard attempt.isValid else {
            throw CampaignApplicationWithdrawalStoreError.invalidAttempt
        }
        if let saved = try load(
            campaignID: attempt.campaignID,
            creatorID: attempt.creatorID,
            version: attempt.campaignVersion
        ) {
            guard saved == attempt else {
                throw CampaignApplicationWithdrawalStoreError.anotherAttemptPending
            }
            return
        }
        guard let data = try? JSONEncoder().encode(attempt) else {
            throw CampaignApplicationWithdrawalStoreError.invalidAttempt
        }
        var item = query(
            campaignID: attempt.campaignID,
            creatorID: attempt.creatorID,
            version: attempt.campaignVersion
        )
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try load(
                campaignID: attempt.campaignID,
                creatorID: attempt.creatorID,
                version: attempt.campaignVersion
            ) == attempt else {
                throw CampaignApplicationWithdrawalStoreError.anotherAttemptPending
            }
            return
        }
        guard status == errSecSuccess else {
            throw CampaignApplicationWithdrawalStoreError.unavailable
        }
    }

    static func clear(_ attempt: CampaignApplicationWithdrawalAttempt) throws {
        if let saved = try load(
            campaignID: attempt.campaignID,
            creatorID: attempt.creatorID,
            version: attempt.campaignVersion
        ), saved != attempt {
            throw CampaignApplicationWithdrawalStoreError.anotherAttemptPending
        }
        let status = SecItemDelete(query(
            campaignID: attempt.campaignID,
            creatorID: attempt.creatorID,
            version: attempt.campaignVersion
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignApplicationWithdrawalStoreError.unavailable
        }
    }
}

struct CampaignApplicationAttempt: Codable, Equatable {
    let campaignID: UUID
    let version: Int
    let creatorID: UUID
    let accountIDs: [UUID]
    let pitch: String?
    let requestID: UUID

    var isValid: Bool {
        version > 0 && accountIDs.count <= 10
            && Set(accountIDs).count == accountIDs.count
            && (pitch?.unicodeScalars.count ?? 0) <= 1_500
            && (pitch == nil || pitch == pitch?.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

enum CampaignApplicationAttemptKey {
    static func account(campaignID: UUID, creatorID: UUID) -> String {
        "\(campaignID.uuidString.lowercased()):\(creatorID.uuidString.lowercased())"
    }
}

enum CampaignApplicationReceiptLookup {
    // A version status is only useful when no exact saved request is unresolved.
    static func initialVersion(
        savedAttempt: CampaignApplicationAttempt?,
        currentPublishedVersion: Int
    ) -> Int? {
        guard savedAttempt == nil, currentPublishedVersion > 0 else { return nil }
        return currentPublishedVersion
    }
}

enum CampaignApplicationReceiptContext {
    static func matches(
        receiptID: UUID?,
        receiptVersion: Int?,
        receiptCreatorID: UUID?,
        campaignVersion: Int,
        currentCreatorID: UUID?
    ) -> Bool {
        guard receiptID != nil, let receiptCreatorID, let currentCreatorID else {
            return false
        }
        return receiptVersion == campaignVersion && receiptCreatorID == currentCreatorID
    }

    static func needsLookup(
        currentCreatorID: UUID?, hasMatchingReceipt: Bool
    ) -> Bool {
        currentCreatorID != nil && !hasMatchingReceipt
    }
}

enum CampaignApplicationAttemptStoreError: Error {
    case unavailable
    case invalidAttempt
    case anotherAttemptPending
}

enum CampaignApplicationAttemptStore {
    private static let service = "com.cosign.campaign-application-attempt.v2"
    private static let legacyService = "com.cosign.campaign-application-attempt.v1"

    private static func key(
        campaignID: UUID, creatorID: UUID?, service: String
    ) -> [String: Any] {
        let account: String
        if service == legacyService {
            account = campaignID.uuidString.lowercased()
        } else if let creatorID {
            account = CampaignApplicationAttemptKey.account(
                campaignID: campaignID, creatorID: creatorID
            )
        } else {
            return [:]
        }
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    private static func read(
        campaignID: UUID, expectedCreatorID: UUID?, service: String
    ) throws -> CampaignApplicationAttempt? {
        var query = key(campaignID: campaignID, creatorID: expectedCreatorID, service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
        guard let data = result as? Data,
              let attempt = try? JSONDecoder().decode(CampaignApplicationAttempt.self, from: data),
              attempt.campaignID == campaignID,
              expectedCreatorID == nil || attempt.creatorID == expectedCreatorID,
              attempt.isValid else {
            throw CampaignApplicationAttemptStoreError.invalidAttempt
        }
        return attempt
    }

    static func load(
        campaignID: UUID, creatorID: UUID
    ) throws -> CampaignApplicationAttempt? {
        let current = try read(
            campaignID: campaignID, expectedCreatorID: creatorID, service: service
        )
        let legacy = try read(
            campaignID: campaignID, expectedCreatorID: nil, service: legacyService
        )
        if let current {
            if let legacy, legacy.creatorID == creatorID {
                guard legacy == current else {
                    throw CampaignApplicationAttemptStoreError.anotherAttemptPending
                }
                try deleteLegacy(campaignID: campaignID, creatorID: creatorID)
            }
            return current
        }

        // Migrate only the signed-in Creator's old campaign-only request. An
        // unresolved request from another local account must not block them.
        guard let legacy else { return nil }
        guard legacy.creatorID == creatorID else { return nil }
        try saveCurrent(legacy)
        try deleteLegacy(campaignID: campaignID, creatorID: creatorID)
        return legacy
    }

    private static func deleteLegacy(campaignID: UUID, creatorID: UUID) throws {
        let legacyKey = key(
            campaignID: campaignID, creatorID: creatorID, service: legacyService
        )
        let status = SecItemDelete(legacyKey as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
    }

    private static func saveCurrent(_ attempt: CampaignApplicationAttempt) throws {
        guard let data = try? JSONEncoder().encode(attempt) else {
            throw CampaignApplicationAttemptStoreError.invalidAttempt
        }
        var item = key(
            campaignID: attempt.campaignID, creatorID: attempt.creatorID, service: service
        )
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try read(
                campaignID: attempt.campaignID,
                expectedCreatorID: attempt.creatorID,
                service: service
            ) == attempt else {
                throw CampaignApplicationAttemptStoreError.anotherAttemptPending
            }
            return
        }
        guard status == errSecSuccess else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
    }

    static func save(_ attempt: CampaignApplicationAttempt) throws {
        guard attempt.isValid else {
            throw CampaignApplicationAttemptStoreError.invalidAttempt
        }
        if let existing = try load(
            campaignID: attempt.campaignID, creatorID: attempt.creatorID
        ) {
            guard existing == attempt else {
                throw CampaignApplicationAttemptStoreError.anotherAttemptPending
            }
            return
        }
        try saveCurrent(attempt)
    }

    static func clear(_ attempt: CampaignApplicationAttempt) throws {
        if let existing = try load(
            campaignID: attempt.campaignID, creatorID: attempt.creatorID
        ), existing != attempt {
            throw CampaignApplicationAttemptStoreError.anotherAttemptPending
        }
        let itemKey = key(
            campaignID: attempt.campaignID, creatorID: attempt.creatorID, service: service
        )
        let status = SecItemDelete(itemKey as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
    }
}

/// Editable application content is kept separately from a submitted attempt.
/// Drafts are scoped to the authenticated Creator and exact published version;
/// they never contain a request ID and cannot be replayed as a submission.
struct CampaignApplicationDraft: Codable, Equatable {
    let campaignID: UUID
    let version: Int
    let creatorID: UUID
    let accountIDs: [UUID]
    let pitch: String

    var isValid: Bool {
        version > 0 && accountIDs.count <= 10
            && Set(accountIDs).count == accountIDs.count
            && pitch.unicodeScalars.count <= 1_500
    }

    var isEmpty: Bool {
        accountIDs.isEmpty && pitch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

enum CampaignApplicationDraftStore {
    private static let service = "com.cosign.campaign-application-draft.v1"

    private static func query(campaignID: UUID, creatorID: UUID, version: Int) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(campaignID.uuidString.lowercased()):\(creatorID.uuidString.lowercased()):\(version)"
        ]
    }

    static func load(
        campaignID: UUID, creatorID: UUID, version: Int
    ) throws -> CampaignApplicationDraft? {
        var request = query(campaignID: campaignID, creatorID: creatorID, version: version)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
        guard let data = result as? Data,
              let draft = try? JSONDecoder().decode(CampaignApplicationDraft.self, from: data),
              draft.campaignID == campaignID,
              draft.creatorID == creatorID,
              draft.version == version,
              draft.isValid else {
            _ = SecItemDelete(query(campaignID: campaignID, creatorID: creatorID,
                                    version: version) as CFDictionary)
            return nil
        }
        return draft
    }

    static func save(_ draft: CampaignApplicationDraft) throws {
        guard draft.isValid else {
            throw CampaignApplicationAttemptStoreError.invalidAttempt
        }
        let key = query(
            campaignID: draft.campaignID,
            creatorID: draft.creatorID,
            version: draft.version
        )
        if draft.isEmpty {
            let status = SecItemDelete(key as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw CampaignApplicationAttemptStoreError.unavailable
            }
            return
        }
        guard let data = try? JSONEncoder().encode(draft) else {
            throw CampaignApplicationAttemptStoreError.invalidAttempt
        }
        let update = SecItemUpdate(
            key as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if update == errSecSuccess { return }
        guard update == errSecItemNotFound else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
        var item = key
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        item[kSecValueData as String] = data
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let retry = SecItemUpdate(
                key as CFDictionary,
                [kSecValueData as String: data] as CFDictionary
            )
            guard retry == errSecSuccess else {
                throw CampaignApplicationAttemptStoreError.unavailable
            }
            return
        }
        guard status == errSecSuccess else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
    }

    static func clear(campaignID: UUID, creatorID: UUID, version: Int) throws {
        let status = SecItemDelete(
            query(campaignID: campaignID, creatorID: creatorID, version: version) as CFDictionary
        )
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CampaignApplicationAttemptStoreError.unavailable
        }
    }
}

private struct SubmitCampaignApplicationParameters: Encodable {
    let p_campaign_id: UUID
    let p_expected_published_version: Int
    let p_selected_connection_ids: [UUID]
    let p_pitch: String
    let p_request_id: UUID
}

private struct CreatorApplicationStatusParameters: Encodable {
    let p_campaign_id: UUID
    let p_campaign_version: Int
}

private struct CreatorApplicationStatusesParameters: Encodable {
    let p_campaign_ids: [UUID]
    let p_campaign_versions: [Int]
}

private struct WithdrawCampaignApplicationParameters: Encodable {
    let p_application_id: UUID
    let p_campaign_version: Int
    let p_expected_state: CosignApplicationState
    let p_request_id: UUID
}

enum CampaignApplicationService {
    static func listCreatorConnections(
        creatorUserID: UUID
    ) async throws -> [CreatorSocialConnection] {
        let (authClient, client, sessionOwnerID) = try await ownerPinnedClients(
            expectedCreatorID: creatorUserID
        )
        let rows: [CreatorSocialConnection]
        do {
            rows = try await client
                .from("creator_social_connections")
                .select("id,creator_user_id,platform,display_handle,provider_display_name,state,ownership_verified_at,last_synced_at")
                .eq("creator_user_id", value: creatorUserID.uuidString)
                .order("created_at")
                .execute()
                .value
        } catch let error as PostgrestError where ["42703", "PGRST204"].contains(error.code) {
            // Keep account refresh working while a staged migration is rolling
            // out; provider_display_name is additive and nullable.
            rows = try await client
                .from("creator_social_connections")
                .select("id,creator_user_id,platform,display_handle,state,ownership_verified_at,last_synced_at")
                .eq("creator_user_id", value: creatorUserID.uuidString)
                .order("created_at")
                .execute()
                .value
        }
        try verifyOwner(
            expectedCreatorID: creatorUserID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy({ $0.creator_user_id == creatorUserID }) else {
            throw CampaignApplicationError.invalidConnectionList
        }
        return rows
    }

    // requestID and all fields must stay unchanged on an unknown-result retry.
    // Only provider-verified records may be selected when the brief requires
    // a deal account; a typed handle is never treated as one.
    static func submit(
        campaignID: UUID,
        expectedPublishedVersion: Int,
        selectedConnectionIDs: [UUID],
        pitch: String?,
        requestID: UUID,
        expectedCreatorID: UUID
    ) async throws -> UUID {
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedCreatorID: expectedCreatorID
        )
        let confirmedID: UUID = try await requestClient
            .rpc("submit_campaign_application",
                 params: SubmitCampaignApplicationParameters(
                    p_campaign_id: campaignID,
                    p_expected_published_version: expectedPublishedVersion,
                    p_selected_connection_ids: selectedConnectionIDs,
                    // PostgREST requires every non-defaulted named argument.
                    // The SQL function normalizes an empty pitch to NULL.
                    p_pitch: pitch ?? "",
                    p_request_id: requestID
                 ))
            .execute()
            .value
        try verifyOwner(
            expectedCreatorID: expectedCreatorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        Task {
            await ProductAnalyticsService.record(
                .campaignApplicationSubmitted,
                at: .creatorCampaignDetail,
                eventID: requestID,
                expectedActorID: expectedCreatorID
            )
        }
        return confirmedID
    }

    // The RPC checks auth.uid() against the application owner and locks the
    // campaign version and prior state. Reuse the same request ID after any
    // result that the client cannot confirm.
    static func withdraw(
        _ attempt: CampaignApplicationWithdrawalAttempt,
        expectedCreatorID: UUID
    ) async throws -> CosignApplicationState {
        guard attempt.isValid, attempt.creatorID == expectedCreatorID else {
            throw CampaignApplicationError.invalidApplicationWithdrawalRequest
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedCreatorID: expectedCreatorID
        )
        let result: CosignApplicationState = try await requestClient
            .rpc("withdraw_campaign_application",
                 params: WithdrawCampaignApplicationParameters(
                    p_application_id: attempt.applicationID,
                    p_campaign_version: attempt.campaignVersion,
                    p_expected_state: attempt.expectedState,
                    p_request_id: attempt.requestID
                 ))
            .execute()
            .value
        try verifyOwner(
            expectedCreatorID: expectedCreatorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard result == .withdrawnByCreator else {
            throw CampaignApplicationError.invalidApplicationWithdrawalResult
        }
        return result
    }

    private static func ownerPinnedClients(
        expectedCreatorID: UUID
    ) async throws -> (auth: SupabaseClient, request: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: expectedCreatorID, activeOwnerID: session.user.id
        ) else {
            throw CampaignApplicationError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: expectedCreatorID,
            activeOwnerID: activeOwnerID
        ), activeOwnerID == session.user.id else {
            throw CampaignApplicationError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        expectedCreatorID: UUID,
        sessionOwnerID: UUID,
        authClient: SupabaseClient
    ) throws {
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard CampaignApplicationMutationOwnerPolicy.mayDispatch(
            expectedCreatorID: expectedCreatorID,
            activeOwnerID: activeOwnerID
        ), activeOwnerID == sessionOwnerID else {
            throw CampaignApplicationError.ownerChanged
        }
    }

    // Owner-scoped status lookup. The RPC returns zero or one row and exposes
    // no other Creator's application data.
    static func submissionReceipt(
        for attempt: CampaignApplicationAttempt
    ) async throws -> CreatorApplicationStatus? {
        guard attempt.isValid else {
            throw CampaignApplicationError.invalidApplicationStatusRequest
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedCreatorID: attempt.creatorID
        )
        let rows: [CreatorApplicationStatus]
        do {
            rows = try await requestClient
                .rpc("get_my_creator_application_submission_receipt",
                     params: SubmitCampaignApplicationParameters(
                        p_campaign_id: attempt.campaignID,
                        p_expected_published_version: attempt.version,
                        p_selected_connection_ids: attempt.accountIDs,
                        p_pitch: attempt.pitch ?? "",
                        p_request_id: attempt.requestID
                     ))
                .execute()
                .value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(
                expectedCreatorID: attempt.creatorID,
                sessionOwnerID: sessionOwnerID, authClient: authClient
            )
            return nil
        }
        try verifyOwner(
            expectedCreatorID: attempt.creatorID,
            sessionOwnerID: sessionOwnerID, authClient: authClient
        )
        guard rows.count <= 1 else {
            throw CampaignApplicationError.invalidApplicationStatusResult
        }
        return rows.first
    }

    static func applicationStatus(
        campaignID: UUID,
        campaignVersion: Int,
        expectedCreatorID: UUID
    ) async throws -> CreatorApplicationStatus? {
        guard campaignVersion > 0 else {
            throw CampaignApplicationError.invalidApplicationStatusRequest
        }
        let (authClient, requestClient, sessionOwnerID) = try await ownerPinnedClients(
            expectedCreatorID: expectedCreatorID
        )
        let rows: [CreatorApplicationStatus] = try await requestClient
            .rpc("get_creator_application_status",
                 params: CreatorApplicationStatusParameters(
                    p_campaign_id: campaignID,
                    p_campaign_version: campaignVersion
                 ))
            .execute()
            .value
        try verifyOwner(
            expectedCreatorID: expectedCreatorID,
            sessionOwnerID: sessionOwnerID,
            authClient: authClient
        )
        guard rows.count <= 1 else {
            throw CampaignApplicationError.invalidApplicationStatusResult
        }
        return rows.first
    }

    /// Workspace summary reads must stay bound to the Creator that opened the
    /// route. The access-token client prevents a concurrent session switch
    /// from redirecting the private application-status lookup.
    static func applicationStatuses(
        for cards: [PublicCampaignCard],
        expectedOwnerID: UUID
    ) async throws -> [CreatorCampaignApplicationStatus] {
        guard !cards.isEmpty,
              cards.count <= 50,
              cards.allSatisfy({ $0.published_version > 0 }),
              Set(cards.map(\.campaign_id)).count == cards.count else {
            throw CampaignApplicationError.invalidApplicationStatusRequest
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CampaignApplicationError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorCampaignApplicationStatus] = try await requestClient
            .rpc("get_creator_application_statuses",
                 params: CreatorApplicationStatusesParameters(
                    p_campaign_ids: cards.map(\.campaign_id),
                    p_campaign_versions: cards.map(\.published_version)
                 ))
            .execute()
            .value
        let activeOwnerID = authClient.auth.currentSession?.user.id
        guard activeOwnerID == expectedOwnerID else {
            throw CampaignApplicationError.ownerChanged
        }
        let requested = Dictionary(uniqueKeysWithValues: cards.map {
            ($0.campaign_id, $0.published_version)
        })
        guard rows.count <= cards.count,
              Set(rows.map(\.campaign_id)).count == rows.count,
              rows.allSatisfy({ requested[$0.campaign_id] == $0.campaign_version }) else {
            throw CampaignApplicationError.invalidApplicationStatusResult
        }
        return rows
    }
}

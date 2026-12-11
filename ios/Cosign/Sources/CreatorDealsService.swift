import Foundation
import Supabase
import Security

enum CosignDealStage: String, Decodable {
    case acceptedOrOutreach = "accepted_or_outreach"
    case contractPending = "contract_pending"
    case signedPreStart = "signed_pre_start"
    case inProgress = "in_progress"
    case creatorMarkedComplete = "creator_marked_complete"
    case brandDispute = "brand_dispute"
    case approved
    case paymentDue = "payment_due"
    case paymentInProgress = "payment_in_progress"
    case completed
    case readOnlyArchive = "read_only_archive"
}

enum CosignDealOrigin: String, Decodable {
    case campaignApplication = "campaign_application"
    case brandOutreach = "brand_outreach"
}

enum CreatorOutreachOfferState: String, Decodable, Encodable {
    case created
    case sent
    case opened
    case negotiating
    case contractReady = "contract_ready"
    case withdrawnPreStart = "withdrawn_pre_start"
    case acceptedSigned = "accepted_signed"

    var acceptsCreatorResponse: Bool {
        switch self {
        case .sent, .opened, .negotiating, .contractReady: true
        case .created, .withdrawnPreStart, .acceptedSigned: false
        }
    }
}

enum CreatorOutreachResponse: String, Decodable, Encodable {
    case pending
    case accepted
    case declined
    case expired

    func isRecordedTerminal(offerState: CreatorOutreachOfferState?) -> Bool {
        switch self {
        case .accepted, .declined: true
        // A dated-out but unanswered offer can also be displayed as expired.
        case .expired: offerState == .withdrawnPreStart
        case .pending: false
        }
    }
}

struct CreatorDealCard: Decodable, Identifiable {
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
    var outreach_offer_state: CreatorOutreachOfferState?
    var creator_response: CreatorOutreachResponse?
    var outreach_expires_at: String?

    var id: UUID { deal_id }
}

struct CreatorDealCursor: Equatable {
    let acceptedAt: String
    let dealID: UUID
}

struct CreatorDealPage {
    let deals: [CreatorDealCard]
    let nextCursor: CreatorDealCursor?

    var oldestDealCursor: CreatorDealCursor? {
        deals.last.map { CreatorDealCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id) }
    }
}

enum CreatorDealsError: Error {
    case invalidPage
    case mismatchedResult
    case accountChanged
    case unavailable
}

enum CreatorDealPageRules {
    static func timestamp(_ value: String) -> Date? {
        (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    static func isStrictlyDescending(
        previousAcceptedAt: Date,
        previousDealID: UUID,
        nextAcceptedAt: Date,
        nextDealID: UUID
    ) -> Bool {
        if previousAcceptedAt != nextAcceptedAt {
            return previousAcceptedAt > nextAcceptedAt
        }
        return previousDealID.uuidString.lowercased() > nextDealID.uuidString.lowercased()
    }

    static func precedesCursor(
        acceptedAt: Date,
        dealID: UUID,
        cursorAcceptedAt: Date,
        cursorDealID: UUID
    ) -> Bool {
        acceptedAt < cursorAcceptedAt ||
            (acceptedAt == cursorAcceptedAt &&
             dealID.uuidString.lowercased() < cursorDealID.uuidString.lowercased())
    }
}

extension CreatorDealPageRules {
    @MainActor static func refreshedSnapshot(
        through boundary: CreatorDealCursor?,
        fetchPage: @MainActor (CreatorDealCursor?) async throws -> CreatorDealPage
    ) async throws -> CreatorDealPage {
        try Task.checkCancellation()
        let first = try await fetchPage(nil)
        var deals = first.deals
        var cursor = first.nextCursor
        var seen = Set(deals.map(\.deal_id))

        while let boundary, let before = cursor, try isOlder(boundary, than: before) {
            try Task.checkCancellation()
            let page = try await fetchPage(before)
            guard page.nextCursor != before,
                  page.deals.allSatisfy({ seen.insert($0.deal_id).inserted }) else {
                throw CreatorDealsError.mismatchedResult
            }
            deals.append(contentsOf: page.deals)
            cursor = page.nextCursor
        }
        try Task.checkCancellation()
        return CreatorDealPage(deals: deals, nextCursor: cursor)
    }

    private static func isOlder(_ cursor: CreatorDealCursor, than other: CreatorDealCursor) throws -> Bool {
        guard let acceptedAt = timestamp(cursor.acceptedAt),
              let otherAcceptedAt = timestamp(other.acceptedAt) else {
            throw CreatorDealsError.invalidPage
        }
        return precedesCursor(
            acceptedAt: acceptedAt, dealID: cursor.dealID,
            cursorAcceptedAt: otherAcceptedAt, cursorDealID: other.dealID
        )
    }
}

enum CreatorOutreachResponseAction: String, Codable {
    case accept
    case decline
}

struct CreatorOutreachResponseAttempt: Codable, Equatable {
    let dealID: UUID
    let expectedState: CreatorOutreachOfferState
    let action: CreatorOutreachResponseAction
    let requestID: UUID

    func acceptsResult(_ response: CreatorOutreachResponse) -> Bool {
        switch action {
        case .accept: response == .accepted || response == .expired
        case .decline: response == .declined || response == .expired
        }
    }
}

struct CreatorOutreachResponseResult: Decodable {
    let deal_id: UUID
    let creator_response: CreatorOutreachResponse
}

struct CreatorOutreachResponseReceipt: Decodable {
    let request_id: UUID
    let deal_id: UUID
    let expected_state: CreatorOutreachOfferState
    let action: CreatorOutreachResponseAction
    let creator_response: CreatorOutreachResponse

    func matches(_ attempt: CreatorOutreachResponseAttempt) -> Bool {
        request_id == attempt.requestID && deal_id == attempt.dealID
            && expected_state == attempt.expectedState && action == attempt.action
            && attempt.acceptsResult(creator_response)
    }
}

enum CreatorOutreachResponseReceiptLookup {
    case confirmed(CreatorOutreachResponse)
    case unrecorded
    case backendUnavailable
}

enum CreatorOutreachResponseError: Error, Equatable {
    case invalidAttempt
    case unavailable
    case stale
    case mismatchedResult
    case retryable
    case accountChanged

    var userMessage: String {
        switch self {
        case .invalidAttempt:
            "This invitation can’t be updated right now. Refresh and try again."
        case .unavailable:
            "This invitation is no longer available. Refresh to see its current status."
        case .stale:
            "This invitation changed while you were viewing it. Refresh to see its current status."
        case .mismatchedResult:
            "Cosign couldn’t confirm the response. Retry the same action to check its status."
        case .retryable:
            "Cosign couldn’t confirm the response. Retry the same action to check its status."
        case .accountChanged:
            "Sign in with the account that owns this invitation, then retry the same response."
        }
    }

    var shouldDiscardAttempt: Bool {
        switch self {
        case .invalidAttempt, .unavailable, .stale: true
        case .mismatchedResult, .retryable, .accountChanged: false
        }
    }

    static func mapped(_ error: Error) -> CreatorOutreachResponseError {
        guard let error = error as? PostgrestError else { return .retryable }
        return switch error.code {
        case "22023": .invalidAttempt
        case "42501", "28000": .unavailable
        case "23505", "P0001": .stale
        default: .retryable
        }
    }
}

enum CreatorOutreachResponseOwnerPolicy {
    static func mayDispatch(expectedOwnerID: UUID, requestOwnerID: UUID?) -> Bool {
        expectedOwnerID == requestOwnerID
    }

    static func mayApply(
        expectedOwnerID: UUID,
        requestOwnerID: UUID,
        activeOwnerID: UUID?
    ) -> Bool {
        expectedOwnerID == requestOwnerID && requestOwnerID == activeOwnerID
    }
}

private struct CreatorDealParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct CreatorDealByIDParameters: Encodable {
    let p_deal_id: UUID
}

private struct CreatorOutreachResponseParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_state: CreatorOutreachOfferState
    let p_action: CreatorOutreachResponseAction
    let p_request_id: UUID
}

private struct CreatorOutreachResponseReceiptParameters: Encodable {
    let p_expected_actor_id: UUID
    let p_deal_id: UUID
    let p_expected_state: CreatorOutreachOfferState
    let p_action: CreatorOutreachResponseAction
    let p_request_id: UUID
}

// Migration twenty-six is hosted. The server returns accepted deals for
// auth.uid() without exposing Brand-only contract drafts or applications.
enum CreatorDealsService {
    static func list(
        before: CreatorDealCursor? = nil,
        limit: Int = 20,
        expectedOwnerID: UUID? = nil
    ) async throws -> CreatorDealPage {
        guard (1...49).contains(limit) else {
            throw CreatorDealsError.invalidPage
        }
        if let before, !validTimestamp(before.acceptedAt) {
            throw CreatorDealsError.invalidPage
        }
        let authClient = try CosignBackend.client
        let requestClient: SupabaseClient
        if let expectedOwnerID {
            let session = try await authClient.auth.session
            guard session.user.id == expectedOwnerID else {
                throw CreatorDealsError.accountChanged
            }
            requestClient = try CosignBackend.client(accessToken: session.accessToken)
        } else {
            requestClient = authClient
        }
        let rows: [CreatorDealCard] = try await requestClient
            .rpc("list_creator_deal_cards", params: CreatorDealParameters(
                p_before_at: before?.acceptedAt,
                p_before_id: before?.dealID,
                p_limit: limit + 1
            ))
            .execute()
            .value
        let rowsAreOrdered = zip(rows, rows.dropFirst()).allSatisfy { previous, next in
            guard let previousDate = CreatorDealPageRules.timestamp(previous.accepted_at),
                  let nextDate = CreatorDealPageRules.timestamp(next.accepted_at) else {
                return false
            }
            return CreatorDealPageRules.isStrictlyDescending(
                previousAcceptedAt: previousDate,
                previousDealID: previous.deal_id,
                nextAcceptedAt: nextDate,
                nextDealID: next.deal_id
            )
        }
        let rowsPrecedeCursor = before.map { cursor in
            guard let cursorDate = CreatorDealPageRules.timestamp(cursor.acceptedAt) else {
                return false
            }
            return rows.allSatisfy { row in
                guard let rowDate = CreatorDealPageRules.timestamp(row.accepted_at) else {
                    return false
                }
                return CreatorDealPageRules.precedesCursor(
                    acceptedAt: rowDate,
                    dealID: row.deal_id,
                    cursorAcceptedAt: cursorDate,
                    cursorDealID: cursor.dealID
                )
            }
        } ?? true
        guard rows.count <= limit + 1,
              Set(rows.map(\.deal_id)).count == rows.count,
              rowsAreOrdered,
              rowsPrecedeCursor,
              rows.allSatisfy({ row in
                  row.campaign_version > 0 && validTimestamp(row.accepted_at) &&
                      (row.deal_origin == .brandOutreach
                       ? row.outreach_offer_state != nil && row.creator_response != nil
                       : row.outreach_offer_state == nil && row.creator_response == nil &&
                           row.outreach_expires_at == nil)
              }) else { throw CreatorDealsError.mismatchedResult }
        let deals = Array(rows.prefix(limit))
        let next = rows.count > limit ? deals.last.map {
            CreatorDealCursor(acceptedAt: $0.accepted_at, dealID: $0.deal_id)
        } : nil
        let page = CreatorDealPage(deals: deals, nextCursor: next)
        if let expectedOwnerID,
           try await authClient.auth.session.user.id != expectedOwnerID {
            throw CreatorDealsError.accountChanged
        }
        return page
    }

    static func card(
        dealID: UUID,
        expectedOwnerID: UUID
    ) async throws -> CreatorDealCard {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorDealsError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorDealCard] = try await requestClient
            .rpc("get_creator_deal_card", params: CreatorDealByIDParameters(
                p_deal_id: dealID
            ))
            .execute()
            .value
        guard try await authClient.auth.session.user.id == expectedOwnerID else {
            throw CreatorDealsError.accountChanged
        }
        guard rows.count == 1, let card = rows.first,
              card.deal_id == dealID,
              card.campaign_version > 0,
              validTimestamp(card.accepted_at),
              (card.deal_origin == .brandOutreach
               ? card.outreach_offer_state != nil && card.creator_response != nil
               : card.outreach_offer_state == nil && card.creator_response == nil &&
                   card.outreach_expires_at == nil) else {
            throw CreatorDealsError.unavailable
        }
        return card
    }

    static func brandAvatarURL(for card: CreatorDealCard) async -> URL? {
        guard let path = PublicCampaignCardsService.safeName(
            card.brand_avatar_path,
            bucket: "brand-public-media",
            ownerID: card.brand_profile_id
        ) else { return nil }
        return try? await CosignBackend.client.storage
            .from("brand-public-media")
            .createSignedURL(path: path, expiresIn: 300)
    }

    static func respondToOutreach(
        _ attempt: CreatorOutreachResponseAttempt,
        expectedOwnerID: UUID
    ) async throws -> CreatorOutreachResponseResult {
        guard attempt.expectedState.acceptsCreatorResponse else {
            throw CreatorOutreachResponseError.invalidAttempt
        }
        let authClient = try CosignBackend.client
        guard let session = try? await authClient.auth.session,
              CreatorOutreachResponseOwnerPolicy.mayDispatch(
                expectedOwnerID: expectedOwnerID,
                requestOwnerID: session.user.id
              ) else {
            throw CreatorOutreachResponseError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard CreatorOutreachResponseOwnerPolicy.mayDispatch(
            expectedOwnerID: expectedOwnerID,
            requestOwnerID: try? await authClient.auth.session.user.id
        ) else {
            throw CreatorOutreachResponseError.accountChanged
        }
        let rows: [CreatorOutreachResponseResult]
        do {
            rows = try await requestClient
                .rpc("respond_to_campaign_outreach_offer", params: CreatorOutreachResponseParameters(
                    p_deal_id: attempt.dealID,
                    p_expected_state: attempt.expectedState,
                    p_action: attempt.action,
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
        } catch {
            throw CreatorOutreachResponseError.mapped(error)
        }
        guard CreatorOutreachResponseOwnerPolicy.mayApply(
            expectedOwnerID: expectedOwnerID,
            requestOwnerID: session.user.id,
            activeOwnerID: try? await authClient.auth.session.user.id
        ) else {
            throw CreatorOutreachResponseError.accountChanged
        }
        guard rows.count == 1, let result = rows.first,
              result.deal_id == attempt.dealID else {
            throw CreatorOutreachResponseError.mismatchedResult
        }
        guard attempt.acceptsResult(result.creator_response) else {
            throw CreatorOutreachResponseError.mismatchedResult
        }
        return result
    }

    static func checkOutreachResponse(
        _ attempt: CreatorOutreachResponseAttempt, expectedOwnerID: UUID
    ) async throws -> CreatorOutreachResponseReceiptLookup {
        guard attempt.expectedState.acceptsCreatorResponse else {
            throw CreatorOutreachResponseError.invalidAttempt
        }
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID,
              authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorOutreachResponseError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let rows: [CreatorOutreachResponseReceipt]
        do {
            rows = try await requestClient
                .rpc("get_my_creator_outreach_response_receipt", params: CreatorOutreachResponseReceiptParameters(
                    p_expected_actor_id: expectedOwnerID,
                    p_deal_id: attempt.dealID,
                    p_expected_state: attempt.expectedState,
                    p_action: attempt.action,
                    p_request_id: attempt.requestID
                ))
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
                throw CreatorOutreachResponseError.accountChanged
            }
            return .backendUnavailable
        }
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorOutreachResponseError.accountChanged
        }
        guard !rows.isEmpty else { return .unrecorded }
        guard rows.count == 1, let receipt = rows.first, receipt.matches(attempt) else {
            throw CreatorOutreachResponseError.mismatchedResult
        }
        return .confirmed(receipt.creator_response)
    }

    private static func validTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil ||
            ISO8601DateFormatter().date(from: value) != nil
    }
}

enum CreatorOutreachResponseAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// Preserve the same request UUID after an uncertain response, including across
// app launches. The attempt is scoped to the signed-in Creator in Keychain.
@MainActor
enum CreatorOutreachResponseAttemptStore {
    private static let service = "com.cosign.creator-outreach-response-attempts"

    private static func account(userID: UUID) -> String {
        userID.uuidString.lowercased()
    }

    private static func query(userID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account(userID: userID)
        ]
    }

    static func load(userID: UUID) throws -> [UUID: CreatorOutreachResponseAttempt] {
        var request = query(userID: userID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess else {
            throw CreatorOutreachResponseAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempts = try? JSONDecoder().decode(
                [CreatorOutreachResponseAttempt].self, from: data
              ), attempts.allSatisfy({ $0.expectedState.acceptsCreatorResponse }) else {
            throw CreatorOutreachResponseAttemptStoreError.invalidSavedAttempt
        }
        var byDeal: [UUID: CreatorOutreachResponseAttempt] = [:]
        for attempt in attempts {
            guard byDeal[attempt.dealID] == nil else {
                throw CreatorOutreachResponseAttemptStoreError.invalidSavedAttempt
            }
            byDeal[attempt.dealID] = attempt
        }
        return byDeal
    }

    static func save(
        _ attempt: CreatorOutreachResponseAttempt, userID: UUID
    ) throws {
        guard attempt.expectedState.acceptsCreatorResponse else {
            throw CreatorOutreachResponseAttemptStoreError.invalidSavedAttempt
        }
        var attempts = try load(userID: userID)
        if let saved = attempts[attempt.dealID], saved != attempt {
            throw CreatorOutreachResponseAttemptStoreError.invalidSavedAttempt
        }
        attempts[attempt.dealID] = attempt
        let data = try JSONEncoder().encode(Array(attempts.values))
        let base = query(userID: userID)
        let updateStatus = SecItemUpdate(
            base as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else {
            throw CreatorOutreachResponseAttemptStoreError.unavailable(updateStatus)
        }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(add as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw CreatorOutreachResponseAttemptStoreError.unavailable(addStatus)
        }
    }

    @discardableResult
    static func clear(_ attempt: CreatorOutreachResponseAttempt, userID: UUID) throws -> Bool {
        var attempts = try load(userID: userID)
        guard attempts[attempt.dealID] == attempt else { return false }
        attempts[attempt.dealID] = nil
        let base = query(userID: userID)
        if attempts.isEmpty {
            let status = SecItemDelete(base as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw CreatorOutreachResponseAttemptStoreError.unavailable(status)
            }
            return true
        }
        let data = try JSONEncoder().encode(Array(attempts.values))
        let status = SecItemUpdate(
            base as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        guard status == errSecSuccess else {
            throw CreatorOutreachResponseAttemptStoreError.unavailable(status)
        }
        return true
    }
}

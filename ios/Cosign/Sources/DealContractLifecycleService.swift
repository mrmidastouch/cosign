import Foundation
import CryptoKit
import Security
import Supabase

enum DealContractLifecycleState: String, Decodable {
    case draftGenerated = "draft_generated"
    case brandReview = "brand_review"
    case sent
    case creatorReview = "creator_review"
    case negotiating
    case superseded
    case signed
    case withdrawnPreStart = "withdrawn_pre_start"
    case voided
    case completedArchive = "completed_archive"
}

struct BrandPreStartWithdrawalState: Decodable, Equatable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: DealContractLifecycleState
    let state_token: String?
    let withdrawn: Bool

    var isAgreement: Bool {
        [.sent, .creatorReview, .negotiating, .signed].contains(contract_state)
    }

    var isValid: Bool {
        guard (1...Int(Int32.max)).contains(contract_version),
              [.draftGenerated, .brandReview, .sent, .creatorReview, .negotiating, .signed]
                .contains(contract_state) else { return false }
        if withdrawn { return state_token == nil }
        guard let state_token, Self.validToken(state_token) else { return false }
        return state_token.split(separator: ":")[1] == contract_state.rawValue
    }

    static func validToken(_ token: String) -> Bool {
        guard token.utf8.count <= 128,
              token.range(of: #"\A[a-z_]+(?::[a-z_]+){1,3}\z"#, options: .regularExpression) != nil
        else { return false }
        let parts = token.split(separator: ":")
        switch parts[0] {
        case "signed_pre_start": return parts[1] == "signed"
        case "accepted_or_outreach", "contract_pending": return parts[1] != "signed"
        default: return false
        }
    }
}

struct BrandPreStartWithdrawalAttempt: Codable, Equatable {
    let actorID: UUID
    let workspaceID: UUID
    let dealID: UUID
    let version: Int
    let stateToken: String
    let requestID: UUID

    var isValid: Bool {
        (1...Int(Int32.max)).contains(version) && BrandPreStartWithdrawalState.validToken(stateToken)
    }

    func matches(_ snapshot: BrandPreStartWithdrawalState) -> Bool {
        snapshot.deal_id == dealID && snapshot.contract_version == version
            && snapshot.state_token == stateToken && !snapshot.withdrawn
    }
}

enum BrandPreStartWithdrawalAttemptStore {
    private static func query(actorID: UUID, workspaceID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cosign.brand-pre-start-withdrawal",
            kSecAttrAccount as String: [actorID, workspaceID, dealID]
                .map { $0.uuidString.lowercased() }.joined(separator: ":")
        ]
    }

    static func load(actorID: UUID, workspaceID: UUID, dealID: UUID) throws -> BrandPreStartWithdrawalAttempt? {
        var request = query(actorID: actorID, workspaceID: workspaceID, dealID: dealID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw DealContractLifecycleAttemptStoreError.unavailable(status) }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(BrandPreStartWithdrawalAttempt.self, from: data),
              attempt.isValid, attempt.actorID == actorID,
              attempt.workspaceID == workspaceID, attempt.dealID == dealID else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: BrandPreStartWithdrawalAttempt) throws {
        guard attempt.isValid else { throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt }
        var request = query(actorID: attempt.actorID, workspaceID: attempt.workspaceID, dealID: attempt.dealID)
        request[kSecValueData as String] = try JSONEncoder().encode(attempt)
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(request as CFDictionary, nil)
        if status == errSecDuplicateItem,
           try load(actorID: attempt.actorID, workspaceID: attempt.workspaceID, dealID: attempt.dealID) == attempt {
            return
        }
        guard status == errSecSuccess else { throw DealContractLifecycleAttemptStoreError.unavailable(status) }
    }

    static func clear(_ attempt: BrandPreStartWithdrawalAttempt) throws {
        guard let saved = try load(
            actorID: attempt.actorID, workspaceID: attempt.workspaceID, dealID: attempt.dealID
        ) else { return }
        guard saved == attempt else { throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(query(
            actorID: attempt.actorID, workspaceID: attempt.workspaceID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealContractLifecycleAttemptStoreError.unavailable(status)
        }
    }
}

enum DealContractSignatureKind: String, Codable, Sendable {
    case typedName = "typed_name"
    case initials

    var label: String {
        switch self {
        case .typedName: "Type your name"
        case .initials: "Enter your initials"
        }
    }
}

struct DealContractDraftTerms: Decodable {
    let payment_schedule: String?
    let payment_installments: [BrandContractInstallmentTerm]?
    let additional_terms: String?
}

struct DealContractCategoryDetails: Decodable {
    let product_name: String?
    let shop_product_url: String?
    let product_video_url: String?
    let posting_model: String?
    let required_platform: String?
    let usage_terms: String?
    let revision_rounds: Int?
    let creative_scope: String?
    let planned_ad_budget_minor: Int64?
    let ad_budget_currency_code: String?
    let creator_account_setup: String?
    let follower_minimum: Int?
    let account_age_minimum: String?
}

struct DealContractExample: Decodable, Identifiable {
    let position: Int
    let reference_url: String?
    let note: String?

    var id: Int { position }
}

struct DealContractShopImage: Decodable, Identifiable {
    let position: Int
    let storage_path: String

    var id: Int { position }
}

struct DealContractSelectedAccount: Decodable, Identifiable {
    let position: Int
    let platform: String
    let display_handle: String?

    var id: Int { position }
}

struct DealContractCommercialTerms: Decodable {
    let campaign_id: UUID?
    let campaign_version: Int?
    let kind: String?
    let title: String?
    let brief: String?
    let requirements: String?
    let flat_pay_minor: Int64?
    let currency_code: String?
    let commission_terms: String?
    let deliverables_summary: String?
    let rights_summary: String?
    let account_requirements: String?
    let product_terms: String?
    let reimbursement_terms: String?
    let due_at: String?
    let category_details: DealContractCategoryDetails?
    let examples: [DealContractExample]?
    let shop_images: [DealContractShopImage]?
    let selected_accounts: [DealContractSelectedAccount]?
    let draft_terms: DealContractDraftTerms?
}

enum DealContractCampaignSnapshotMediaService {
    static func shopImageURLs(
        images: [DealContractShopImage]?,
        campaignID: UUID?
    ) async -> [URL] {
        guard let campaignID,
              let images, !images.isEmpty,
              let client = try? CosignBackend.publicClient else { return [] }

        let paths = images.compactMap {
            PublicCampaignCardsService.safeName(
                $0.storage_path,
                bucket: "campaign-shop-media",
                ownerID: campaignID
            )
        }
        var urls: [URL] = []
        for path in paths {
            if let url = try? await client.storage.from("campaign-shop-media")
                .createSignedURL(path: path, expiresIn: 300) {
                urls.append(url)
            }
        }
        return urls
    }
}

struct DealContractLifecycleStatus: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: DealContractLifecycleState
    let deal_stage: CosignDealStage
    let lifecycle_enabled: Bool
    let blocker_code: String?
    let can_send: Bool
    let can_review: Bool
    let can_sign: Bool
    let can_start: Bool
    let commercial_terms: DealContractCommercialTerms?
    let legal_template_version: String?
    let legal_template: String?
    let legal_template_sha256: String?
    let signing_policy_version: String?
    let consent_statement: String?
    let consent_statement_sha256: String?
    let signature_kind: DealContractSignatureKind?
    let retention_policy_version: String?
    let terms_sha256: String?
}

struct DealContractSignatureReview: Equatable {
    private enum Purpose: Equatable { case creatorSign, brandSend }

    private let purpose: Purpose
    let dealID: UUID
    let contractVersion: Int
    let policyVersion: String
    let termsSHA256: String
    let templateVersion: String?
    let templateSHA256: String
    let consentSHA256: String
    let retentionVersion: String?
    let signatureKind: DealContractSignatureKind

    init?(status: DealContractLifecycleStatus) {
        self.init(status: status, purpose: .creatorSign)
    }

    init?(brandDraft status: DealContractLifecycleStatus) {
        self.init(status: status, purpose: .brandSend)
    }

    private init?(status: DealContractLifecycleStatus, purpose: Purpose) {
        let allowed = switch purpose {
        case .creatorSign: status.contract_state == .creatorReview && status.can_sign
        case .brandSend: status.contract_state == .draftGenerated && status.can_send
        }
        guard allowed,
              let policyVersion = status.signing_policy_version, !policyVersion.isEmpty,
              let termsSHA256 = status.terms_sha256, let templateSHA256 = status.legal_template_sha256,
              let consentSHA256 = status.consent_statement_sha256, status.consent_statement != nil,
              let signatureKind = status.signature_kind else { return nil }
        self.purpose = purpose
        dealID = status.deal_id
        contractVersion = status.contract_version
        self.policyVersion = policyVersion
        self.termsSHA256 = termsSHA256
        templateVersion = status.legal_template_version
        self.templateSHA256 = templateSHA256
        self.consentSHA256 = consentSHA256
        retentionVersion = status.retention_policy_version
        self.signatureKind = signatureKind
    }
}

struct DealContractSignatureDraft {
    private var review: DealContractSignatureReview?
    var signature = ""
    var consentAccepted = false

    mutating func refresh(for current: DealContractSignatureReview?) {
        guard review != current else { return }
        review = current
        clearInput()
    }

    mutating func clearInput() {
        signature = ""
        consentAccepted = false
    }

    func confirmedSignature(for current: DealContractSignatureReview) -> String? {
        guard review == current, consentAccepted else { return nil }
        let value = signature.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.unicodeScalars.count <= 120 else { return nil }
        return value
    }
}

enum DealContractCampaignSnapshotIntegrityPolicy {
    static func requiresCampaignSnapshot(for state: DealContractLifecycleState) -> Bool {
        switch state {
        case .sent, .creatorReview, .signed, .completedArchive:
            true
        case .draftGenerated, .brandReview, .negotiating, .superseded,
             .withdrawnPreStart, .voided:
            false
        }
    }

    static func matches(
        expectedCampaignID: UUID,
        expectedCampaignVersion: Int,
        expectedCampaignKind: CosignCampaignType,
        terms: DealContractCommercialTerms?
    ) -> Bool {
        guard expectedCampaignVersion > 0,
              let terms,
              let campaignID = terms.campaign_id,
              let campaignVersion = terms.campaign_version,
              let kind = terms.kind?.trimmingCharacters(in: .whitespacesAndNewlines),
              !kind.isEmpty else { return false }

        return campaignID == expectedCampaignID
            && campaignVersion == expectedCampaignVersion
            && kind == expectedCampaignKind.rawValue
    }

    /// Brand contract cards and lifecycle status come from separate RPCs. The
    /// card is anchored to the deal's pinned campaign version, so compare its
    /// scope fields with the immutable contract snapshot before allowing a
    /// Brand signature to enter circulation.
    static func matchesBrandCard(
        card: BrandContractCard,
        identity: BrandContractCampaignIdentity,
        terms: DealContractCommercialTerms?
    ) -> Bool {
        guard let terms,
              identity.deal_id == card.deal_id,
              identity.campaign_id == terms.campaign_id,
              let campaignVersion = terms.campaign_version,
              campaignVersion == identity.campaign_version,
              let kind = terms.kind?.trimmingCharacters(in: .whitespacesAndNewlines),
              !kind.isEmpty,
              let title = terms.title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return false }

        return identity.isValid
            && identity.campaign_kind == card.campaign_kind
            && kind == identity.campaign_kind.rawValue
            && terms.title == card.campaign_title
            && terms.flat_pay_minor == card.flat_pay_minor
            && terms.currency_code == card.currency_code
            && terms.commission_terms == card.commission_terms
            && terms.deliverables_summary == card.deliverables_summary
            && sameInstant(terms.due_at, card.due_at)
    }

    private static func sameInstant(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let left = fractional.date(from: lhs) ?? ISO8601DateFormatter().date(from: lhs),
              let right = fractional.date(from: rhs) ?? ISO8601DateFormatter().date(from: rhs) else {
            return false
        }
        return left == right
    }
}

struct DealContractLifecycleResult: Decodable {
    let deal_id: UUID
    let contract_version: Int
    let contract_state: DealContractLifecycleState
    let deal_stage: CosignDealStage
    let policy_version: String
    let signed_at: String?
    let terms_sha256: String?
}

enum DealContractLifecycleAction: String, Codable, Sendable {
    case review
    case sign
    case start
}

struct DealContractLifecycleAttempt: Codable, Equatable, Sendable {
    let actorUserID: UUID
    let dealID: UUID
    let contractVersion: Int
    let policyVersion: String
    let requestID: UUID
    let action: DealContractLifecycleAction
    let termsSHA256: String?
    let templateSHA256: String?
    let signatureKind: DealContractSignatureKind?
    let signatureValue: String?
    let consentAccepted: Bool

    var isValid: Bool {
        guard !isZero(actorUserID), !isZero(dealID), !isZero(requestID),
              contractVersion > 0,
              !policyVersion.isEmpty, policyVersion.unicodeScalars.count <= 80,
              policyVersion == policyVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        switch action {
        case .review, .start:
            return termsSHA256 == nil && templateSHA256 == nil
                && signatureKind == nil && signatureValue == nil
                && !consentAccepted
        case .sign:
            guard let termsSHA256, DealContractLifecycleService.isHash(termsSHA256),
                  let templateSHA256, DealContractLifecycleService.isHash(templateSHA256),
                  signatureKind != nil, let signatureValue, consentAccepted else { return false }
            return !signatureValue.isEmpty
                && signatureValue == signatureValue.trimmingCharacters(in: .whitespacesAndNewlines)
                && signatureValue.unicodeScalars.count <= 120
        }
    }

    private func isZero(_ id: UUID) -> Bool {
        id.uuidString == "00000000-0000-0000-0000-000000000000"
    }
}

struct DealContractBrandSendAttempt: Codable, Equatable, Sendable {
    let actorUserID: UUID
    let dealID: UUID
    let contractVersion: Int
    let policyVersion: String
    let termsSHA256: String
    let signatureKind: DealContractSignatureKind
    let signatureValue: String
    let consentAccepted: Bool
    let requestID: UUID

    func matches(_ status: DealContractLifecycleStatus) -> Bool {
        !isZero(actorUserID) && !isZero(dealID) && !isZero(requestID)
            && dealID == status.deal_id
            && contractVersion == status.contract_version
            && policyVersion == status.signing_policy_version
            && termsSHA256 == status.terms_sha256
            && signatureKind == status.signature_kind
            && status.can_send
    }

    var isValid: Bool {
        !isZero(actorUserID) && !isZero(dealID) && !isZero(requestID)
            && contractVersion > 0 && !policyVersion.isEmpty
            && DealContractLifecycleService.isHash(termsSHA256)
            && !signatureValue.isEmpty
            && signatureValue == signatureValue.trimmingCharacters(in: .whitespacesAndNewlines)
            && signatureValue.unicodeScalars.count <= 120 && consentAccepted
    }

    private func isZero(_ id: UUID) -> Bool {
        id.uuidString == "00000000-0000-0000-0000-000000000000"
    }
}

enum DealContractLifecycleAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

enum DealContractLifecycleAttemptClearPolicy {
    static func mayDelete<Attempt: Equatable>(
        saved: Attempt?, matching expected: Attempt
    ) -> Bool {
        saved == expected
    }
}

// The exact Creator action is device-only so a view or app restart can replay
// an uncertain request without changing its signature, consent, or request ID.
enum DealContractLifecycleAttemptStore {
    private static let service = "com.cosign.deal-contract-lifecycle-attempt"

    private static func baseQuery(userID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        ]
    }

    static func load(userID: UUID, dealID: UUID) throws -> DealContractLifecycleAttempt? {
        var query = baseQuery(userID: userID, dealID: dealID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealContractLifecycleAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(DealContractLifecycleAttempt.self, from: data),
              attempt.actorUserID == userID, attempt.dealID == dealID,
              attempt.isValid else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: DealContractLifecycleAttempt, userID: UUID) throws {
        guard attempt.actorUserID == userID, attempt.isValid else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID, dealID: attempt.dealID) {
            guard saved == attempt else {
                throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        let data = try JSONEncoder().encode(attempt)
        var add = baseQuery(userID: userID, dealID: attempt.dealID)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard let saved = try load(userID: userID, dealID: attempt.dealID), saved == attempt else {
                throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard status == errSecSuccess else {
            throw DealContractLifecycleAttemptStoreError.unavailable(status)
        }
    }

    static func clear(_ attempt: DealContractLifecycleAttempt) throws {
        guard attempt.isValid else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        guard let saved = try load(userID: attempt.actorUserID, dealID: attempt.dealID) else {
            return
        }
        guard DealContractLifecycleAttemptClearPolicy.mayDelete(saved: saved, matching: attempt) else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(
            userID: attempt.actorUserID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealContractLifecycleAttemptStoreError.unavailable(status)
        }
    }

    static func discardUnrecoverable(userID: UUID, dealID: UUID) throws {
        let savedAttempt: DealContractLifecycleAttempt?
        do {
            savedAttempt = try load(userID: userID, dealID: dealID)
        } catch let error as DealContractLifecycleAttemptStoreError {
            switch error {
            case .invalidSavedAttempt:
                savedAttempt = nil
            case .unavailable:
                throw error
            }
        }
        guard savedAttempt == nil else {
            throw DealContractLifecycleAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(baseQuery(userID: userID, dealID: dealID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealContractLifecycleAttemptStoreError.unavailable(status)
        }
    }
}

enum DealContractBrandSendAttemptStoreError: Error {
    case unavailable(OSStatus)
    case invalidSavedAttempt
}

// The Brand's exact signature is kept only while a send is unresolved. This
// device-only Keychain record lets a retry reuse the original idempotency key.
enum DealContractBrandSendAttemptStore {
    private static let service = "com.cosign.brand-contract-send-attempt"

    private static func query(userID: UUID, dealID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String:
                "\(userID.uuidString.lowercased()):\(dealID.uuidString.lowercased())"
        ]
    }

    static func load(userID: UUID, dealID: UUID) throws -> DealContractBrandSendAttempt? {
        var request = query(userID: userID, dealID: dealID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw DealContractBrandSendAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(DealContractBrandSendAttempt.self, from: data),
              attempt.actorUserID == userID,
              attempt.dealID == dealID,
              attempt.isValid else {
            throw DealContractBrandSendAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: DealContractBrandSendAttempt, userID: UUID) throws {
        guard attempt.actorUserID == userID, attempt.isValid else {
            throw DealContractBrandSendAttemptStoreError.invalidSavedAttempt
        }
        if let saved = try load(userID: userID, dealID: attempt.dealID) {
            guard saved == attempt else {
                throw DealContractBrandSendAttemptStoreError.invalidSavedAttempt
            }
            return
        }

        let data = try JSONEncoder().encode(attempt)
        var add = query(userID: userID, dealID: attempt.dealID)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard let saved = try load(userID: userID, dealID: attempt.dealID), saved == attempt else {
                throw DealContractBrandSendAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard status == errSecSuccess else {
            throw DealContractBrandSendAttemptStoreError.unavailable(status)
        }
    }

    static func clear(_ attempt: DealContractBrandSendAttempt) throws {
        guard let saved = try load(userID: attempt.actorUserID, dealID: attempt.dealID) else { return }
        guard saved == attempt else {
            throw DealContractBrandSendAttemptStoreError.invalidSavedAttempt
        }
        let status = SecItemDelete(query(
            userID: attempt.actorUserID, dealID: attempt.dealID
        ) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw DealContractBrandSendAttemptStoreError.unavailable(status)
        }
    }
}

enum DealContractLifecycleError: Error, Equatable {
    case invalidRequest
    case unavailable
    case spendPermissionRequired
    case legalApprovalRequired
    case stale
    case conflict
    case mismatchedResult
    case retryable
    case actorChanged

    var userMessage: String {
        switch self {
        case .invalidRequest: "This contract action is not available."
        case .unavailable: "This deal is no longer available."
        case .spendPermissionRequired:
            "Ask the workspace owner for spend access on this campaign before sending its agreement."
        case .legalApprovalRequired:
            "Cosign’s contract policy is still awaiting legal approval. You can continue once it’s approved."
        case .stale: "This contract changed. Refresh the deal and try again."
        case .conflict: "This action conflicts with a previous request."
        case .mismatchedResult, .retryable: "The action could not be confirmed. Retry the same action to check its result."
        case .actorChanged: "Sign in to the account that started this agreement action."
        }
    }

    static func mapped(_ error: Error) -> DealContractLifecycleError {
        if let error = error as? DealContractLifecycleError { return error }
        guard let error = error as? PostgrestError else { return .retryable }
        if error.code == "55000", error.message.contains("legal_approval_required") {
            return .legalApprovalRequired
        }
        if error.code == "42501", error.message.contains("brand_spend_permission_required") {
            return .spendPermissionRequired
        }
        return switch error.code {
        case "22023": .invalidRequest
        case "42501", "28000": .unavailable
        case "40001": .stale
        case "23505": .conflict
        default: .retryable
        }
    }
}

enum DealContractLifecycleActorPolicy {
    static func accepts(expectedActorID: UUID?, currentActorID: UUID?) -> Bool {
        guard let expectedActorID else { return false }
        return expectedActorID == currentActorID
    }
}

enum DealContractLifecycleRefreshPolicy {
    static func shouldRefreshOnForeground(
        wasActive: Bool,
        isActive: Bool,
        isLoading: Bool,
        isBusy: Bool
    ) -> Bool {
        !wasActive && isActive && !isLoading && !isBusy
    }
}

private struct DealContractLifecycleStatusParameters: Encodable {
    let p_deal_id: UUID
}

private struct DealContractLifecycleReceiptParameters: Encodable {
    let p_operation: String
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_policy_version: String
    let p_request_id: UUID
    let p_expected_terms_sha256: String?
    let p_expected_template_sha256: String?
    let p_signature_kind: String?
    let p_signature_value: String?
    let p_consent_accepted: Bool?
}

private struct BrandPreStartWithdrawalStatusParameters: Encodable {
    let p_workspace_id: UUID
    let p_deal_id: UUID
}

private struct BrandPreStartWithdrawalParameters: Encodable {
    let p_workspace_id: UUID
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_state: String
    let p_request_id: UUID
}

private struct DealContractSendParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_policy_version: String
    let p_expected_terms_sha256: String
    let p_signature_kind: String
    let p_signature_value: String
    let p_consent_accepted: Bool
    let p_request_id: UUID
}

private struct DealContractReviewParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_policy_version: String
    let p_request_id: UUID
}

private struct DealContractSignParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_policy_version: String
    let p_expected_terms_sha256: String
    let p_expected_template_sha256: String
    let p_signature_kind: String
    let p_signature_value: String
    let p_consent_accepted: Bool
    let p_request_id: UUID
}

private struct DealContractStartParameters: Encodable {
    let p_deal_id: UUID
    let p_expected_contract_version: Int
    let p_expected_policy_version: String
    let p_expected_stage: String
    let p_request_id: UUID
}

private enum DealContractLifecycleResultExpectation {
    case sent
    case reviewed
    case signed(termsSHA256: String)
    case started

    func accepts(_ result: DealContractLifecycleResult) -> Bool {
        switch self {
        case .sent:
            return result.contract_state == .sent
                && [.acceptedOrOutreach, .contractPending].contains(result.deal_stage)
        case .reviewed:
            return result.contract_state == .creatorReview
                && [.acceptedOrOutreach, .contractPending].contains(result.deal_stage)
        case .signed(let termsSHA256):
            return result.contract_state == .signed
                && result.deal_stage == .signedPreStart
                && result.terms_sha256 == termsSHA256
                && result.signed_at.map(isTimestamp) == true
        case .started:
            return result.contract_state == .signed && result.deal_stage == .inProgress
        }
    }

    private func isTimestamp(_ value: String) -> Bool {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil || ISO8601DateFormatter().date(from: value) != nil
    }
}

enum DealContractLifecycleService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
        let sessionID: UUID?
    }

    static func authenticatedActorID() async throws -> UUID {
        try await CosignBackend.client.auth.session.user.id
    }

    static func preStartWithdrawalStatus(
        workspaceID: UUID, dealID: UUID, expectedActorUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> BrandPreStartWithdrawalState? {
        let context = try await requestContext(expectedActorUserID: expectedActorUserID)
        try verifyActiveSession(context, expectedSession: expectedSession)
        let rows: [BrandPreStartWithdrawalState]
        do {
            rows = try await context.requestClient
                .rpc("get_brand_pre_start_withdrawal", params: BrandPreStartWithdrawalStatusParameters(
                    p_workspace_id: workspaceID, p_deal_id: dealID
                )).execute().value
        } catch {
            try verifyActiveSession(context, expectedSession: expectedSession)
            throw error
        }
        try verifyActiveSession(context, expectedSession: expectedSession)
        guard rows.count <= 1, rows.allSatisfy({ $0.deal_id == dealID && $0.isValid }) else {
            throw DealContractLifecycleError.mismatchedResult
        }
        return rows.first
    }

    static func withdrawBeforeStart(
        _ attempt: BrandPreStartWithdrawalAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws {
        guard attempt.isValid else { throw DealContractLifecycleError.invalidRequest }
        let context = try await requestContext(expectedActorUserID: attempt.actorID)
        try verifyActiveSession(context, expectedSession: expectedSession)
        let result: DealContractLifecycleState
        do {
            result = try await context.requestClient
                .rpc("withdraw_brand_pre_start_agreement", params: BrandPreStartWithdrawalParameters(
                    p_workspace_id: attempt.workspaceID, p_deal_id: attempt.dealID,
                    p_expected_contract_version: attempt.version, p_expected_state: attempt.stateToken,
                    p_request_id: attempt.requestID
                )).execute().value
        } catch {
            try verifyActiveSession(context, expectedSession: expectedSession)
            throw error
        }
        try verifyActiveSession(context, expectedSession: expectedSession)
        guard result == .withdrawnPreStart else { throw DealContractLifecycleError.mismatchedResult }
    }

    static func status(
        dealID: UUID, expectedActorUserID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealContractLifecycleStatus {
        do {
            let context = try await requestContext(expectedActorUserID: expectedActorUserID)
            try await verifyActiveOwner(context, expectedActorUserID: expectedActorUserID)
            try verifyActiveSession(context, expectedSession: expectedSession)
            let rows: [DealContractLifecycleStatus] = try await context.requestClient
                .rpc("get_deal_contract_lifecycle_status", params:
                    DealContractLifecycleStatusParameters(p_deal_id: dealID))
                .execute().value
            try await verifyActiveOwner(context, expectedActorUserID: expectedActorUserID)
            try verifyActiveSession(context, expectedSession: expectedSession)
            guard rows.count == 1, let row = rows.first,
                  row.deal_id == dealID, row.contract_version > 0,
                  hashMatches(row.legal_template, row.legal_template_sha256),
                  hashMatches(row.consent_statement, row.consent_statement_sha256),
                  (row.terms_sha256.map(isHash) ?? true),
                  (!row.can_review || row.signing_policy_version != nil),
                  (!row.can_sign || (row.signing_policy_version != nil
                    && row.signature_kind != nil && row.consent_statement != nil
                    && row.terms_sha256 != nil)),
                  (!row.can_start || (row.signing_policy_version != nil
                    && row.contract_state == .signed
                    && row.deal_stage == .signedPreStart)) else {
                throw DealContractLifecycleError.mismatchedResult
            }
            return row
        } catch {
            throw DealContractLifecycleError.mapped(error)
        }
    }

    static func hasReceipt(
        for attempt: DealContractLifecycleAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Bool {
        guard attempt.isValid else { throw DealContractLifecycleError.invalidRequest }
        return try await hasReceipt(DealContractLifecycleReceiptParameters(
            p_operation: attempt.action.rawValue,
            p_deal_id: attempt.dealID,
            p_expected_contract_version: attempt.contractVersion,
            p_expected_policy_version: attempt.policyVersion,
            p_request_id: attempt.requestID,
            p_expected_terms_sha256: attempt.termsSHA256,
            p_expected_template_sha256: attempt.templateSHA256,
            p_signature_kind: attempt.signatureKind?.rawValue,
            p_signature_value: attempt.signatureValue,
            p_consent_accepted: attempt.action == .sign ? attempt.consentAccepted : nil
        ), actorUserID: attempt.actorUserID, expectedSession: expectedSession)
    }

    static func hasReceipt(
        for attempt: DealContractBrandSendAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Bool {
        guard attempt.isValid else { throw DealContractLifecycleError.invalidRequest }
        return try await hasReceipt(DealContractLifecycleReceiptParameters(
            p_operation: "send",
            p_deal_id: attempt.dealID,
            p_expected_contract_version: attempt.contractVersion,
            p_expected_policy_version: attempt.policyVersion,
            p_request_id: attempt.requestID,
            p_expected_terms_sha256: attempt.termsSHA256,
            p_expected_template_sha256: nil,
            p_signature_kind: attempt.signatureKind.rawValue,
            p_signature_value: attempt.signatureValue,
            p_consent_accepted: attempt.consentAccepted
        ), actorUserID: attempt.actorUserID, expectedSession: expectedSession)
    }

    private static func hasReceipt(
        _ parameters: DealContractLifecycleReceiptParameters,
        actorUserID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> Bool {
        let context = try await requestContext(expectedActorUserID: actorUserID)
        try await verifyActiveOwner(context, expectedActorUserID: actorUserID)
        try verifyActiveSession(context, expectedSession: expectedSession)
        let confirmed: Bool
        do {
            confirmed = try await context.requestClient
                .rpc("get_my_deal_contract_lifecycle_receipt", params: parameters)
                .execute().value
        } catch {
            try verifyActiveSession(context, expectedSession: expectedSession)
            throw error
        }
        try await verifyActiveOwner(context, expectedActorUserID: actorUserID)
        try verifyActiveSession(context, expectedSession: expectedSession)
        return confirmed
    }

    static func perform(
        _ attempt: DealContractLifecycleAttempt, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealContractLifecycleResult {
        guard attempt.isValid else { throw DealContractLifecycleError.invalidRequest }
        switch attempt.action {
        case .review:
            return try await markReviewed(
                actorUserID: attempt.actorUserID, dealID: attempt.dealID,
                expectedVersion: attempt.contractVersion,
                policyVersion: attempt.policyVersion, requestID: attempt.requestID,
                expectedSession: expectedSession
            )
        case .sign:
            guard let termsHash = attempt.termsSHA256,
                  let templateHash = attempt.templateSHA256,
                  let kind = attempt.signatureKind,
                  let value = attempt.signatureValue else {
                throw DealContractLifecycleError.invalidRequest
            }
            return try await sign(
                actorUserID: attempt.actorUserID, dealID: attempt.dealID,
                expectedVersion: attempt.contractVersion,
                policyVersion: attempt.policyVersion, termsSHA256: termsHash,
                templateSHA256: templateHash, signatureKind: kind,
                signatureValue: value, consentAccepted: attempt.consentAccepted,
                requestID: attempt.requestID, expectedSession: expectedSession
            )
        case .start:
            return try await start(
                actorUserID: attempt.actorUserID, dealID: attempt.dealID,
                expectedVersion: attempt.contractVersion,
                policyVersion: attempt.policyVersion, requestID: attempt.requestID,
                expectedSession: expectedSession
            )
        }
    }

    static func send(
        actorUserID: UUID, dealID: UUID, expectedVersion: Int, policyVersion: String,
        termsSHA256: String, signatureKind: DealContractSignatureKind,
        signatureValue: String, consentAccepted: Bool, requestID: UUID,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealContractLifecycleResult {
        let signature = signatureValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard expectedVersion > 0, !policyVersion.isEmpty, isHash(termsSHA256),
              !signature.isEmpty, signature.unicodeScalars.count <= 120,
              consentAccepted else {
            throw DealContractLifecycleError.invalidRequest
        }
        return try await run("send_and_sign_deal_contract_for_creator_review",
            parameters: DealContractSendParameters(
                p_deal_id: dealID, p_expected_contract_version: expectedVersion,
                p_expected_policy_version: policyVersion,
                p_expected_terms_sha256: termsSHA256,
                p_signature_kind: signatureKind.rawValue,
                p_signature_value: signature,
                p_consent_accepted: true,
                p_request_id: requestID
            ), dealID: dealID, version: expectedVersion,
            policyVersion: policyVersion, actorUserID: actorUserID,
            expectation: .sent, expectedSession: expectedSession)
    }

    private static func markReviewed(
        actorUserID: UUID, dealID: UUID, expectedVersion: Int, policyVersion: String,
        requestID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealContractLifecycleResult {
        guard expectedVersion > 0, !policyVersion.isEmpty else {
            throw DealContractLifecycleError.invalidRequest
        }
        return try await run("mark_creator_deal_contract_reviewed",
            parameters: DealContractReviewParameters(
                p_deal_id: dealID, p_expected_contract_version: expectedVersion,
                p_expected_policy_version: policyVersion, p_request_id: requestID
            ), dealID: dealID, version: expectedVersion,
            policyVersion: policyVersion, actorUserID: actorUserID,
            expectation: .reviewed, expectedSession: expectedSession)
    }

    private static func sign(
        actorUserID: UUID, dealID: UUID, expectedVersion: Int, policyVersion: String,
        termsSHA256: String, templateSHA256: String,
        signatureKind: DealContractSignatureKind, signatureValue: String,
        consentAccepted: Bool, requestID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealContractLifecycleResult {
        let signature = signatureValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard expectedVersion > 0, !policyVersion.isEmpty, isHash(termsSHA256),
              isHash(templateSHA256), !signature.isEmpty,
              signature.unicodeScalars.count <= 120, consentAccepted else {
            throw DealContractLifecycleError.invalidRequest
        }
        return try await run("sign_current_deal_contract",
            parameters: DealContractSignParameters(
                p_deal_id: dealID, p_expected_contract_version: expectedVersion,
                p_expected_policy_version: policyVersion,
                p_expected_terms_sha256: termsSHA256,
                p_expected_template_sha256: templateSHA256,
                p_signature_kind: signatureKind.rawValue,
                p_signature_value: signature,
                p_consent_accepted: true,
                p_request_id: requestID
            ), dealID: dealID, version: expectedVersion,
            policyVersion: policyVersion, actorUserID: actorUserID,
            expectation: .signed(termsSHA256: termsSHA256), expectedSession: expectedSession)
    }

    private static func start(
        actorUserID: UUID, dealID: UUID, expectedVersion: Int, policyVersion: String,
        requestID: UUID, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> DealContractLifecycleResult {
        guard expectedVersion > 0, !policyVersion.isEmpty else {
            throw DealContractLifecycleError.invalidRequest
        }
        return try await run("start_signed_deal",
            parameters: DealContractStartParameters(
                p_deal_id: dealID, p_expected_contract_version: expectedVersion,
                p_expected_policy_version: policyVersion,
                p_expected_stage: "signed_pre_start", p_request_id: requestID
            ), dealID: dealID, version: expectedVersion,
            policyVersion: policyVersion, actorUserID: actorUserID,
            expectation: .started, expectedSession: expectedSession)
    }

    private static func run<Parameters: Encodable>(
        _ function: String, parameters: Parameters, dealID: UUID, version: Int,
        policyVersion: String, actorUserID: UUID,
        expectation: DealContractLifecycleResultExpectation,
        expectedSession: EmailRecoverySessionPolicy.Identity? = nil
    ) async throws -> DealContractLifecycleResult {
        do {
            let context = try await requestContext(expectedActorUserID: actorUserID)
            try await verifyActiveOwner(context, expectedActorUserID: actorUserID)
            try verifyActiveSession(context, expectedSession: expectedSession)
            let rows: [DealContractLifecycleResult]
            do {
                rows = try await context.requestClient.rpc(function, params: parameters).execute().value
            } catch {
                try verifyActiveSession(context, expectedSession: expectedSession)
                throw error
            }
            try await verifyActiveOwner(context, expectedActorUserID: actorUserID)
            try verifyActiveSession(context, expectedSession: expectedSession)
            guard rows.count == 1, let result = rows.first,
                  result.deal_id == dealID, result.contract_version == version,
                  result.policy_version == policyVersion,
                  expectation.accepts(result) else {
                throw DealContractLifecycleError.mismatchedResult
            }
            return result
        } catch {
            throw DealContractLifecycleError.mapped(error)
        }
    }

    private static func requestContext(
        expectedActorUserID: UUID
    ) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard !session.accessToken.isEmpty, session.user.id == expectedActorUserID else {
            throw DealContractLifecycleError.actorChanged
        }
        return RequestContext(
            authClient: authClient,
            requestClient: try CosignBackend.client(accessToken: session.accessToken),
            ownerID: session.user.id,
            sessionID: EmailAuthService.recoveryIdentity(session).sessionID
        )
    }

    private static func verifyActiveOwner(
        _ context: RequestContext, expectedActorUserID: UUID
    ) async throws {
        let activeOwnerID = context.authClient.auth.currentSession?.user.id
        guard
              DealContractLifecycleActorPolicy.accepts(
                expectedActorID: expectedActorUserID, currentActorID: activeOwnerID
              ),
              activeOwnerID == context.ownerID else {
            throw DealContractLifecycleError.actorChanged
        }
    }

    private static func verifyActiveSession(
        _ context: RequestContext, expectedSession: EmailRecoverySessionPolicy.Identity?
    ) throws {
        guard let expectedSession else { return }
        guard !Task.isCancelled, context.ownerID == expectedSession.ownerID,
              let sessionID = expectedSession.sessionID, context.sessionID == sessionID,
              context.authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
            throw DealContractLifecycleError.actorChanged
        }
    }

    fileprivate static func isHash(_ value: String) -> Bool {
        value.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }

    private static func hashMatches(_ content: String?, _ hash: String?) -> Bool {
        guard let content else { return hash == nil }
        guard let hash, isHash(hash) else { return false }
        let digest = SHA256.hash(data: Data(content.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return digest == hash
    }
}

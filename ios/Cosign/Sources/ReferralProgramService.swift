import Foundation
import Supabase

struct ReferralProgramDashboard: Decodable, Equatable {
    struct Summary: Decodable, Equatable {
        let signups: Int
        let qualified: Int
        let pending: [String: Int64]
        let available: [String: Int64]
        let claimed: [String: Int64]
        let balance: [String: Int64]
    }

    struct Invite: Decodable, Equatable, Identifiable {
        let display_name: String
        let role: String?
        let status: String
        let attributed_at: String
        let qualified_at: String?

        let id: UUID
        var isValid: Bool {
            !display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && display_name.count <= 120
                && (role == nil || ["creator", "brand"].contains(role!))
                && ["signed_up", "qualified"].contains(status)
                && ReferralProgramDashboard.timestamp(attributed_at)
                && (qualified_at == nil || ReferralProgramDashboard.timestamp(qualified_at!))
        }
    }

    struct Reward: Decodable, Equatable, Identifiable {
        let id: UUID
        let type: String
        let currency: String
        let amount_minor: Int64
        let reversed_amount_minor: Int64?
        let net_amount_minor: Int64?
        let status: String
        let eligible_at: String
        let created_at: String

        var remainingAmountMinor: Int64 {
            max(0, net_amount_minor ?? (amount_minor - (reversed_amount_minor ?? 0)))
        }

        var displayStatus: String {
            if (reversed_amount_minor ?? 0) > 0 {
                return remainingAmountMinor == 0 ? "Reversed" : "Adjusted · \(status.capitalized)"
            }
            return status.capitalized
        }

        var isValid: Bool {
            Self.allowedTypes.contains(type)
                && currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
                && amount_minor > 0
                && (reversed_amount_minor == nil
                    || (reversed_amount_minor! >= 0 && reversed_amount_minor! <= amount_minor))
                && (net_amount_minor == nil
                    || (net_amount_minor! >= 0 && net_amount_minor! <= amount_minor))
                && (reversed_amount_minor == nil || net_amount_minor == nil
                    || net_amount_minor! == amount_minor - reversed_amount_minor!)
                && ["pending", "available", "claimed", "reversed"].contains(status)
                && ReferralProgramDashboard.timestamp(eligible_at)
                && ReferralProgramDashboard.timestamp(created_at)
        }

        private static let allowedTypes: Set<String> = [
            "transaction_commission", "creator_earnings_100", "creator_earnings_1000",
            "creator_earnings_5000", "brand_first_paid_campaign", "brand_creator_payouts_10000",
            "creator_subscription_share", "brand_subscription_share",
            "subscription_month_6", "subscription_month_12"
        ]
    }

    let code: String
    let program_enabled: Bool
    let referral_access_enabled: Bool
    let launch_at: String?
    let refund_dispute_window_days: Int?
    let subscription_rewards_enabled: Bool
    let summary: Summary
    let rewards: [Reward]
    let referrals: [Invite]

    var isValid: Bool {
        code.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil
            && (launch_at == nil || Self.timestamp(launch_at!))
            && (refund_dispute_window_days == nil || (1...365).contains(refund_dispute_window_days!))
            && summary.signups >= 0 && summary.qualified >= 0
            && summary.qualified <= summary.signups
            && Self.validAmounts(summary.pending)
            && Self.validAmounts(summary.available)
            && Self.validAmounts(summary.claimed)
            && Self.validBalances(summary.balance)
            && (!referral_access_enabled || program_enabled)
            && rewards.count <= 30 && rewards.allSatisfy(\.isValid)
            && referrals.count <= 50 && referrals.allSatisfy(\.isValid)
            && (!program_enabled || (launch_at != nil && refund_dispute_window_days != nil))
    }

    private static func validAmounts(_ values: [String: Int64]) -> Bool {
        values.count <= 20 && values.allSatisfy { key, value in
            key.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil && value >= 0
        }
    }

    private static func validBalances(_ values: [String: Int64]) -> Bool {
        values.count <= 20 && values.allSatisfy { key, value in
            key.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
                && value >= -9_007_199_254_740_991
                && value <= 9_007_199_254_740_991
        }
    }

    fileprivate static func timestamp(_ value: String) -> Bool {
        let plain = ISO8601DateFormatter()
        if plain.date(from: value) != nil { return true }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) != nil
    }
}

struct ReferralProgramClaim: Decodable {
    let claim_id: UUID
    let amount_minor: Int64
    let currency_code: String
}

struct ReferralClaimReceipt: Decodable {
    let request_id: UUID
    let claim_id: UUID
    let amount_minor: Int64
    let currency_code: String

    func matches(_ pending: [String: UUID]) -> Bool {
        pending[currency_code] == request_id && (1...9_007_199_254_740_991).contains(amount_minor)
    }
}

enum ReferralClaimRequestStore {
    static func pending(ownerID: UUID, defaults: UserDefaults = .standard) -> [String: UUID] {
        let prefix = keyPrefix(ownerID)
        var requests: [String: UUID] = [:]
        for (key, value) in defaults.dictionaryRepresentation() where key.hasPrefix(prefix) {
            let currency = String(key.dropFirst(prefix.count))
            if currency.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
               let encoded = value as? String, let requestID = UUID(uuidString: encoded) {
                requests[currency] = requestID
            }
        }
        return requests
    }

    static func retain(ownerID: UUID, currency: String, defaults: UserDefaults = .standard) -> UUID {
        let key = keyPrefix(ownerID) + currency
        if let encoded = defaults.string(forKey: key), let existing = UUID(uuidString: encoded) {
            return existing
        }
        let requestID = UUID()
        defaults.set(requestID.uuidString, forKey: key)
        return requestID
    }

    static func clear(
        ownerID: UUID, currency: String, requestID: UUID, defaults: UserDefaults = .standard
    ) {
        let key = keyPrefix(ownerID) + currency
        guard let encoded = defaults.string(forKey: key), UUID(uuidString: encoded) == requestID else { return }
        defaults.removeObject(forKey: key)
    }

    private static func keyPrefix(_ ownerID: UUID) -> String {
        "cosign.referral.claim.\(ownerID.uuidString)."
    }
}

private struct ReferralSignupAttributionParameters: Encodable {
    let p_code: String
}

private struct PendingReferralSignupAttribution: Equatable {
    let code: String
    let capturedAt: Date
}

/// Keeps an OAuth attribution attempt only when the network/server request
/// failed before returning a definitive eligibility result. The key includes
/// the authenticated owner, so a shared device never retries one person's
/// referral against another person's account.
private enum ReferralSignupAttributionRetryStore {
    private static let keyPrefix = "cosign.referral-attribution-retry.v1."
    private static let lifetime: TimeInterval = 7 * 24 * 60 * 60

    static func save(code: String, ownerID: UUID, capturedAt: Date) {
        guard code.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              capturedAt.timeIntervalSince1970.isFinite else { return }
        UserDefaults.standard.set(
            "\(code)|\(capturedAt.timeIntervalSince1970)",
            forKey: key(for: ownerID)
        )
    }

    static func load(ownerID: UUID, now: Date = .now) -> PendingReferralSignupAttribution? {
        let defaults = UserDefaults.standard
        let storageKey = key(for: ownerID)
        guard let value = defaults.string(forKey: storageKey) else { return nil }
        let parts = value.split(separator: "|", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let capturedTimestamp = TimeInterval(String(parts[1])),
              capturedTimestamp.isFinite,
              String(parts[0]).range(
                of: "^[A-Z0-9]{10}$", options: .regularExpression
              ) != nil else {
            defaults.removeObject(forKey: storageKey)
            return nil
        }

        let capturedAt = Date(timeIntervalSince1970: capturedTimestamp)
        let age = now.timeIntervalSince(capturedAt)
        guard age >= 0, age <= lifetime else {
            defaults.removeObject(forKey: storageKey)
            return nil
        }
        return PendingReferralSignupAttribution(code: String(parts[0]), capturedAt: capturedAt)
    }

    static func clear(ownerID: UUID) {
        UserDefaults.standard.removeObject(forKey: key(for: ownerID))
    }

    private static func key(for ownerID: UUID) -> String {
        keyPrefix + ownerID.uuidString.lowercased()
    }
}

/// Best-effort attribution for a newly authenticated Apple/Google or email
/// account. The server accepts only a verified, newly created account and
/// enforces the launch gate, self-referral rules, and one-time attribution.
enum NativeReferralSignupAttribution {
    static func hasPendingRetry(ownerID: UUID, now: Date = .now) -> Bool {
        ReferralSignupAttributionRetryStore.load(ownerID: ownerID, now: now) != nil
    }

    static func recordIfEligible(
        code: String?,
        session: Session,
        capturedAt: Date = .now
    ) async {
        guard let code = NativeReferralSignupIntent.normalizedCode(code) else { return }
        do {
            let client = try CosignBackend.client(accessToken: session.accessToken)
            let _: Bool = try await client
                .rpc("attribute_referral_from_signup", params: ReferralSignupAttributionParameters(
                    p_code: code
                ))
                .execute().value
            // Both an accepted attribution and a definitive server-side
            // ineligibility response complete this attempt. Only transport or
            // server errors retain the code for a later same-owner retry.
            ReferralSignupAttributionRetryStore.clear(ownerID: session.user.id)
        } catch {
            ReferralSignupAttributionRetryStore.save(
                code: code,
                ownerID: session.user.id,
                capturedAt: capturedAt
            )
        }
    }

    static func retryPending(session: Session, now: Date = .now) async {
        guard let pending = ReferralSignupAttributionRetryStore.load(
            ownerID: session.user.id,
            now: now
        ) else { return }
        await recordIfEligible(
            code: pending.code,
            session: session,
            capturedAt: pending.capturedAt
        )
    }
}

enum ReferralProgramDashboardLoadFailure: Equatable {
    case accountChanged
    case unavailable

    var title: String {
        switch self {
        case .accountChanged: "Your account changed."
        case .unavailable: "Referral dashboard couldn’t load."
        }
    }

    var detail: String {
        switch self {
        case .accountChanged: "Sign in again, then reload your referral dashboard."
        case .unavailable: "Check your connection and try again."
        }
    }
}

enum ReferralProgramCachedDashboardRefreshState: Equatable {
    case none
    case refreshing
    case retryableFailure

    static func resolve(
        hasCachedDashboard: Bool,
        isLoading: Bool,
        errorMessage: String?
    ) -> Self {
        guard hasCachedDashboard else { return .none }
        if isLoading { return .refreshing }
        return errorMessage == nil ? .none : .retryableFailure
    }
}

enum ReferralProgramLinkPolicy {
    static func signupURL(code: String, siteOrigin: String?) -> URL? {
        guard code.range(of: "^[A-Z0-9]{10}$", options: .regularExpression) != nil,
              let siteOrigin,
              let origin = URLComponents(string: siteOrigin.trimmingCharacters(in: .whitespacesAndNewlines)),
              origin.scheme?.lowercased() == "https",
              let host = origin.host, !host.isEmpty,
              origin.user == nil, origin.password == nil,
              origin.path.isEmpty || origin.path == "/",
              origin.query == nil, origin.fragment == nil else {
            return nil
        }

        var destination = origin
        destination.path = "/auth"
        destination.queryItems = [
            URLQueryItem(name: "mode", value: "signup"),
            URLQueryItem(name: "ref", value: code),
        ]
        return destination.url
    }
}

enum ReferralProgramServiceError: LocalizedError {
    case ownerChanged
    case invalidDashboard
    case invalidClaim

    var errorDescription: String? {
        switch self {
        case .ownerChanged: "The signed-in account changed. Reload your referral dashboard."
        case .invalidDashboard: "The referral dashboard could not be confirmed. Try again."
        case .invalidClaim: "The claimed balance could not be confirmed. Refresh and check the balance."
        }
    }
}

enum ReferralClaimGate: Error, Equatable {
    case programUnavailable
    case accessDisabled

    init?(code: String?, message: String) {
        switch (code, message) {
        case ("55000", "referral_program_not_available"): self = .programUnavailable
        case ("42501", "referral_access_disabled"): self = .accessDisabled
        default: return nil
        }
    }

    var message: String {
        switch self {
        case .programUnavailable: "Referral claims are currently unavailable. Refresh to check the program’s status."
        case .accessDisabled: "Referral claims are disabled for this account. Refresh to check your access."
        }
    }
}

private struct ReferralClaimParameters: Encodable {
    let p_request_id: UUID
    let p_currency_code: String
}

private struct ReferralClaimReceiptParameters: Encodable {
    let p_request_ids: [UUID]
}

enum ReferralProgramService {
    static func load(expectedOwnerID: UUID) async throws -> ReferralProgramDashboard {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let dashboard: ReferralProgramDashboard = try await context.requestClient
            .rpc("get_referral_dashboard")
            .execute()
            .value
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard dashboard.isValid else { throw ReferralProgramServiceError.invalidDashboard }
        return dashboard
    }

    static func claim(
        currencyCode: String,
        expectedOwnerID: UUID
    ) async throws -> ReferralClaimReceipt {
        guard currencyCode.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil else {
            throw ReferralProgramServiceError.invalidClaim
        }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let requestID = ReferralClaimRequestStore.retain(ownerID: expectedOwnerID, currency: currencyCode)
        let rows: [ReferralProgramClaim]
        do {
            rows = try await context.requestClient
                .rpc("claim_referral_rewards", params: ReferralClaimParameters(
                    p_request_id: requestID,
                    p_currency_code: currencyCode
                ))
                .execute()
                .value
        } catch let error as PostgrestError {
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            if let gate = ReferralClaimGate(code: error.code, message: error.message) { throw gate }
            throw error
        }
        try verifyOwner(context, expectedOwnerID: expectedOwnerID)
        guard rows.count == 1, let claim = rows.first else { throw ReferralProgramServiceError.invalidClaim }
        let receipt = ReferralClaimReceipt(
            request_id: requestID, claim_id: claim.claim_id, amount_minor: claim.amount_minor,
            currency_code: claim.currency_code
        )
        guard receipt.matches([currencyCode: requestID]) else { throw ReferralProgramServiceError.invalidClaim }
        return receipt
    }

    static func recoverClaims(expectedOwnerID: UUID) async throws -> [ReferralClaimReceipt] {
        let pending = ReferralClaimRequestStore.pending(ownerID: expectedOwnerID)
        guard !pending.isEmpty else { return [] }
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let requestIDs = Array(Set(pending.values))
        var confirmed: [ReferralClaimReceipt] = []
        for start in stride(from: 0, to: requestIDs.count, by: 20) {
            let batch = Array(requestIDs[start..<min(start + 20, requestIDs.count)])
            let receipts: [ReferralClaimReceipt] = try await context.requestClient
                .rpc("get_my_referral_claim_receipts", params: ReferralClaimReceiptParameters(p_request_ids: batch))
                .execute().value
            try verifyOwner(context, expectedOwnerID: expectedOwnerID)
            guard Set(receipts.map(\.request_id)).count == receipts.count,
                  receipts.allSatisfy({ batch.contains($0.request_id) && $0.matches(pending) }) else {
                throw ReferralProgramServiceError.invalidClaim
            }
            confirmed.append(contentsOf: receipts)
        }
        return confirmed
    }

    private static func requestContext(
        expectedOwnerID: UUID
    ) async throws -> (authClient: SupabaseClient, requestClient: SupabaseClient, ownerID: UUID) {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID,
              authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw ReferralProgramServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw ReferralProgramServiceError.ownerChanged
        }
        return (authClient, requestClient, session.user.id)
    }

    private static func verifyOwner(
        _ context: (authClient: SupabaseClient, requestClient: SupabaseClient, ownerID: UUID),
        expectedOwnerID: UUID
    ) throws {
        guard context.ownerID == expectedOwnerID,
              context.authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw ReferralProgramServiceError.ownerChanged
        }
    }
}

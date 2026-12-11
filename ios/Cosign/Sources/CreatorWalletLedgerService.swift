import Foundation
import Security
import Supabase

struct CreatorWalletLedgerBalance: Decodable, Identifiable, Equatable {
    let currency_code: String
    let balance_minor: Int64

    var id: String { currency_code }
}

struct CreatorWalletTestBalance: Decodable {
    let currency_code: String
    let amount_minor: Int64

    static func ledgerBalances(from rows: [Self]) throws -> [CreatorWalletLedgerBalance] {
        guard rows.allSatisfy({
            $0.amount_minor >= 0 && $0.currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        }), Set(rows.map(\.currency_code)).count == rows.count else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return rows.map { CreatorWalletLedgerBalance(currency_code: $0.currency_code, balance_minor: $0.amount_minor) }
    }
}

struct CreatorWalletLedgerEntry: Decodable, Identifiable, Equatable {
    let entry_id: UUID
    let currency_code: String
    let amount_minor: Int64
    let entry_type: String
    let deal_id: UUID?
    let created_at: String

    var id: UUID { entry_id }

    var title: String {
        Self.title(for: entry_type)
    }

    static func title(for entryType: String) -> String {
        switch entryType {
        case "referral_claim": "Referral reward claimed"
        case "referral_reversal": "Referral reward adjustment"
        case "creator_payment": "Campaign payment"
        case "creator_payment_reversal": "Campaign payment adjustment"
        case "creator_withdrawal": "Withdrawal"
        case "adjustment": "Balance adjustment"
        default: "Balance activity"
        }
    }
}

struct CreatorWalletOverview: Decodable, Identifiable, Equatable {
    let currency_code: String
    let balance_minor: Int64
    let reserved_minor: Int64
    let available_minor: Int64
    let lifetime_campaign_minor: Int64
    let awaiting_funding_minor: Int64
    let clearing_minor: Int64

    var id: String { currency_code }
    var recordedBalance: CreatorWalletLedgerBalance {
        CreatorWalletLedgerBalance(currency_code: currency_code, balance_minor: balance_minor)
    }

    var isValid: Bool {
        let maximum = PaymentLifecycle.maximumSafeMinorUnits
        return currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
            && (-maximum...maximum).contains(balance_minor)
            && [reserved_minor, available_minor, lifetime_campaign_minor, awaiting_funding_minor, clearing_minor]
                .allSatisfy { (0...maximum).contains($0) }
            && available_minor <= max(balance_minor, 0)
    }
}

enum CreatorWalletHistory: String, CaseIterable, Identifiable {
    case transactions
    case withdrawals

    var id: Self { self }
    var title: String { self == .transactions ? "Transactions" : "Withdrawals" }
}

struct CreatorWalletActivityCursor: Equatable {
    let occurredAt: String
    let entryID: UUID
}

struct CreatorWalletActivity: Decodable, Identifiable {
    let entry_id: UUID
    let occurred_at: String
    let currency_code: String
    let amount_minor: Int64
    let entry_type: String?
    let deal_id: UUID?
    let campaign_title: String?
    let payout_state: String?
    let payout_amount_minor: Int64?
    let cosign_fee_minor: Int64?
    let stripe_fee_minor: Int64?
    let provider_error_code: String?
    let status_at: String?

    var id: UUID { entry_id }
    var title: String {
        if let entry_type { return CreatorWalletLedgerEntry.title(for: entry_type) }
        return switch payout_state {
        case "processing": "Withdrawal processing"
        case "pending": "Withdrawal pending"
        case "paid": "Withdrawal paid"
        case "failed": "Withdrawal failed"
        case "cancelled": "Withdrawal cancelled"
        default: "Withdrawal requested"
        }
    }

    func isValid(for history: CreatorWalletHistory) -> Bool {
        let maximum = PaymentLifecycle.maximumSafeMinorUnits
        guard currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
              DealPaymentTimestamp.date(from: occurred_at) != nil,
              amount_minor != 0, (-maximum...maximum).contains(amount_minor) else { return false }
        switch history {
        case .transactions:
            return ["referral_claim", "referral_reversal", "creator_payment",
                    "creator_payment_reversal", "creator_withdrawal", "adjustment"].contains(entry_type ?? "")
                && (campaign_title == nil || deal_id != nil)
                && payout_state == nil && payout_amount_minor == nil && cosign_fee_minor == nil
                && stripe_fee_minor == nil && provider_error_code == nil && status_at == nil
        case .withdrawals:
            guard entry_type == nil, deal_id == nil, campaign_title == nil, amount_minor > 0,
                  ["not_started", "processing", "pending", "paid", "failed", "cancelled"].contains(payout_state ?? ""),
                  let payout = payout_amount_minor, let cosignFee = cosign_fee_minor, let stripeFee = stripe_fee_minor,
                  cosignFee >= 0, cosignFee <= amount_minor,
                  stripeFee >= 0, stripeFee <= amount_minor - cosignFee,
                  payout > 0, payout == amount_minor - cosignFee - stripeFee else { return false }
            return (provider_error_code.map {
                ["provider_rejected", "payout_destination_needs_update", "provider_unavailable"].contains($0)
            } ?? true) && (status_at.map { DealPaymentTimestamp.date(from: $0) != nil } ?? true)
        }
    }
}

struct CreatorWalletActivityPage {
    static let size = 20
    let rows: [CreatorWalletActivity]
    let cursor: CreatorWalletActivityCursor?

    init(rows: [CreatorWalletActivity], history: CreatorWalletHistory, before: CreatorWalletActivityCursor?) throws {
        guard rows.count <= Self.size + 1, Set(rows.map(\.entry_id)).count == rows.count,
              rows.allSatisfy({ $0.isValid(for: history) && $0.entry_id != before?.entryID }) else {
            throw CreatorWalletLedgerServiceError.invalidSnapshot
        }
        self.rows = Array(rows.prefix(Self.size))
        cursor = rows.count > Self.size ? self.rows.last.map {
            CreatorWalletActivityCursor(occurredAt: $0.occurred_at, entryID: $0.entry_id)
        } : nil
    }
}

private struct CreatorWalletActivityParameters: Encodable {
    let p_history: String
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct AccountDeletionWithdrawalHoldsParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

struct CreatorWalletLifetimeCampaignEarning: Decodable, Identifiable, Equatable {
    let currency_code: String
    let amount_minor: Int64

    var id: String { currency_code }
}

struct CreatorWalletLedgerSnapshot: Decodable, Equatable {
    let balances: [CreatorWalletLedgerBalance]
    let entries: [CreatorWalletLedgerEntry]
    // Optional for safe decoding while Staging rolls forward to the additive
    // wallet snapshot migration.
    let lifetime_campaign_earnings: [CreatorWalletLifetimeCampaignEarning]?

    func isValid() -> Bool {
        let currencyPattern = try? NSRegularExpression(pattern: "^[A-Z]{3}$")
        let knownEntryTypes: Set<String> = [
            "referral_claim", "referral_reversal", "creator_payment",
            "creator_payment_reversal", "creator_withdrawal", "adjustment"
        ]
        guard balances.count <= 20,
              Set(balances.map(\.currency_code)).count == balances.count,
              entries.count <= 40,
              Set(entries.map(\.entry_id)).count == entries.count,
              (lifetime_campaign_earnings?.count ?? 0) <= 20,
              Set((lifetime_campaign_earnings ?? []).map(\.currency_code)).count
                == (lifetime_campaign_earnings ?? []).count else { return false }
        for balance in balances {
            let range = NSRange(balance.currency_code.startIndex..., in: balance.currency_code)
            guard currencyPattern?.firstMatch(in: balance.currency_code, range: range) != nil,
                  balance.balance_minor >= -9_007_199_254_740_991,
                  balance.balance_minor <= 9_007_199_254_740_991 else { return false }
        }
        for entry in entries {
            let range = NSRange(entry.currency_code.startIndex..., in: entry.currency_code)
            guard currencyPattern?.firstMatch(in: entry.currency_code, range: range) != nil,
                  knownEntryTypes.contains(entry.entry_type),
                  entry.amount_minor != 0,
                  entry.amount_minor >= -9_007_199_254_740_991,
                  entry.amount_minor <= 9_007_199_254_740_991,
                  DealPaymentTimestamp.date(from: entry.created_at) != nil else { return false }
        }
        for earning in lifetime_campaign_earnings ?? [] {
            let range = NSRange(earning.currency_code.startIndex..., in: earning.currency_code)
            guard currencyPattern?.firstMatch(in: earning.currency_code, range: range) != nil,
                  earning.amount_minor >= 0,
                  earning.amount_minor <= 9_007_199_254_740_991 else { return false }
        }
        return true
    }
}

enum CreatorWalletLedgerServiceError: LocalizedError {
    case ownerChanged
    case invalidSnapshot

    var errorDescription: String? {
        switch self {
        case .ownerChanged: "The signed-in account changed. Reload your wallet."
        case .invalidSnapshot: "The recorded balance could not be confirmed. Refresh your wallet."
        }
    }
}

enum CreatorWalletLedgerService {
    private struct RequestContext {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> RequestContext {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorWalletLedgerServiceError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorWalletLedgerServiceError.ownerChanged
        }
        return RequestContext(authClient: authClient, requestClient: requestClient, ownerID: expectedOwnerID)
    }

    private static func verifyOwner(_ context: RequestContext) throws {
        guard context.authClient.auth.currentSession?.user.id == context.ownerID else {
            throw CreatorWalletLedgerServiceError.ownerChanged
        }
    }

    static func load(expectedOwnerID: UUID) async throws -> CreatorWalletLedgerSnapshot {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let snapshot: CreatorWalletLedgerSnapshot = try await context.requestClient
            .rpc("get_my_creator_wallet_snapshot")
            .execute()
            .value
        try verifyOwner(context)
        guard snapshot.isValid() else {
            throw CreatorWalletLedgerServiceError.invalidSnapshot
        }
        return snapshot
    }

    static func overview(expectedOwnerID: UUID) async throws -> [CreatorWalletOverview]? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorWalletOverview]
        do {
            rows = try await context.requestClient.rpc("get_my_creator_wallet_overview").execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try verifyOwner(context)
            return nil
        }
        try verifyOwner(context)
        guard rows.allSatisfy(\.isValid), Set(rows.map(\.currency_code)).count == rows.count else {
            throw CreatorWalletLedgerServiceError.invalidSnapshot
        }
        return rows
    }

    static func activity(
        history: CreatorWalletHistory, before: CreatorWalletActivityCursor?, expectedOwnerID: UUID
    ) async throws -> CreatorWalletActivityPage {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorWalletActivity] = try await context.requestClient
            .rpc("list_my_creator_wallet_activity", params: CreatorWalletActivityParameters(
                p_history: history.rawValue, p_before_at: before?.occurredAt,
                p_before_id: before?.entryID, p_limit: CreatorWalletActivityPage.size + 1
            )).execute().value
        try verifyOwner(context)
        return try CreatorWalletActivityPage(rows: rows, history: history, before: before)
    }

    static func deletionWithdrawalHolds(
        before: CreatorWalletActivityCursor?, expectedOwnerID: UUID
    ) async throws -> CreatorWalletActivityPage {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let rows: [CreatorWalletActivity] = try await context.requestClient
            .rpc("list_my_account_deletion_withdrawal_holds", params: AccountDeletionWithdrawalHoldsParameters(
                p_before_at: before?.occurredAt, p_before_id: before?.entryID,
                p_limit: CreatorWalletActivityPage.size + 1
            )).execute().value
        try verifyOwner(context)
        let keys = rows.compactMap { row in
            CreatorDealPageRules.timestamp(row.occurred_at).map { ($0, row.entry_id.uuidString) }
        }
        guard keys.count == rows.count, zip(keys, keys.dropFirst()).allSatisfy({ $0.0 > $0.1 }),
              rows.allSatisfy({ ["not_started", "processing", "pending", "failed"].contains($0.payout_state ?? "") })
        else { throw CreatorWalletLedgerServiceError.invalidSnapshot }
        if let before {
            guard let boundary = CreatorDealPageRules.timestamp(before.occurredAt),
                  keys.allSatisfy({ $0 < (boundary, before.entryID.uuidString) }) else {
                throw CreatorWalletLedgerServiceError.invalidSnapshot
            }
        }
        return try CreatorWalletActivityPage(rows: rows, history: .withdrawals, before: before)
    }
}

struct CreatorWalletWithdrawalQuote: Codable, Equatable {
    let quote_id: UUID
    let wallet_id: UUID
    let wallet_version: Int64
    let currency_code: String
    let amount_minor: Int64
    let cosign_fee_minor: Int64
    let stripe_fee_minor: Int64
    let payout_amount_minor: Int64
    let available_balance_minor: Int64
    let minimum_amount_minor: Int64
    let fee_schedule_reference: String
    let expires_at: String
    let provider_mode: String?

    var providerMode: CreatorStripeConnectMode? {
        CreatorStripeConnectMode(rawValue: provider_mode ?? "test")
    }

    var isValid: Bool {
        let currency = currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
        guard providerMode != nil, currency, wallet_version > 0, wallet_version <= Int64(Int.max), amount_minor > 0,
              amount_minor <= PaymentLifecycle.maximumSafeMinorUnits,
              available_balance_minor >= amount_minor,
              available_balance_minor <= PaymentLifecycle.maximumSafeMinorUnits,
              minimum_amount_minor > 0,
              minimum_amount_minor <= PaymentLifecycle.maximumSafeMinorUnits,
              cosign_fee_minor >= 0, cosign_fee_minor <= amount_minor,
              stripe_fee_minor >= 0,
              payout_amount_minor > 0,
              payout_amount_minor <= PaymentLifecycle.maximumSafeMinorUnits,
              fee_schedule_reference == fee_schedule_reference.trimmingCharacters(in: .whitespacesAndNewlines),
              fee_schedule_reference.count >= 4,
              fee_schedule_reference.count <= 200,
              DealPaymentTimestamp.date(from: expires_at) != nil else { return false }
        return stripe_fee_minor <= amount_minor - cosign_fee_minor
            && payout_amount_minor == amount_minor - cosign_fee_minor - stripe_fee_minor
    }

    var lifecycleQuote: PaymentLifecycle.WithdrawalQuote {
        PaymentLifecycle.WithdrawalQuote(
            quoteID: quote_id.uuidString,
            walletID: wallet_id.uuidString,
            walletVersion: Int(wallet_version),
            amount: .init(amountMinor: amount_minor, currencyCode: currency_code),
            cosignFee: .init(amountMinor: cosign_fee_minor, currencyCode: currency_code),
            processorFee: .init(amountMinor: stripe_fee_minor, currencyCode: currency_code),
            payoutAmount: .init(amountMinor: payout_amount_minor, currencyCode: currency_code),
            expiresAt: expires_at
        )
    }
}

struct CreatorWalletWithdrawalRecord: Decodable, Identifiable, Equatable {
    let withdrawal_id: UUID
    let request_id: UUID
    let quote_id: UUID
    let currency_code: String
    let amount_minor: Int64
    let cosign_fee_minor: Int64
    let stripe_fee_minor: Int64
    let payout_amount_minor: Int64
    let status: String
    let payout_state: String?
    let provider_error_code: String?
    let requested_at: String
    let cancelled_at: String?
    let paid_at: String?
    let provider_mode: String?
    let requires_review: Bool?
    let payment_dispute_hold: Bool?

    var id: UUID { withdrawal_id }
    var providerMode: CreatorStripeConnectMode? {
        CreatorStripeConnectMode(rawValue: provider_mode ?? "test")
    }

    func matches(_ attempt: CreatorWalletWithdrawalAttempt) -> Bool {
        let quote = attempt.quote
        return isValid && quote.isValid && providerMode == quote.providerMode
            && request_id == attempt.requestID && quote_id == quote.quote_id
            && currency_code == quote.currency_code && amount_minor == quote.amount_minor
            && cosign_fee_minor == quote.cosign_fee_minor && stripe_fee_minor == quote.stripe_fee_minor
            && payout_amount_minor == quote.payout_amount_minor
    }
    var effectivePayoutState: String {
        payout_state ?? (status == "cancelled" ? "cancelled" : status == "paid" ? "paid" : "not_started")
    }
    var needsLivePayoutReview: Bool { providerMode == .live && requires_review == true }
    var isHeldForPaymentDispute: Bool {
        providerMode == .live && payment_dispute_hold == true && status == "requested"
            && ["not_started", "processing"].contains(effectivePayoutState)
    }
    var isValid: Bool {
        let payoutStates: Set<String> = ["not_started", "processing", "pending", "failed", "paid", "cancelled"]
        let statusIsValid = ["requested", "cancelled", "paid"].contains(status)
        let errorCodeIsValid = provider_error_code.map {
            ["provider_rejected", "payout_destination_needs_update", "provider_unavailable"].contains($0)
        } ?? true
        let stateMatchesStatus = (status == "cancelled" && effectivePayoutState == "cancelled")
            || (status == "paid" && effectivePayoutState == "paid")
            || (status == "requested" && ["not_started", "processing", "pending", "failed"].contains(effectivePayoutState))
        guard providerMode != nil, statusIsValid, payoutStates.contains(effectivePayoutState),
              stateMatchesStatus, errorCodeIsValid,
              requires_review != true || (needsLivePayoutReview && ["processing", "failed", "paid"].contains(effectivePayoutState)),
              payment_dispute_hold != true || isHeldForPaymentDispute,
              currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil,
              amount_minor > 0,
              amount_minor <= PaymentLifecycle.maximumSafeMinorUnits,
              cosign_fee_minor >= 0,
              cosign_fee_minor <= amount_minor,
              stripe_fee_minor >= 0,
              stripe_fee_minor <= amount_minor - cosign_fee_minor,
              payout_amount_minor > 0,
              payout_amount_minor == amount_minor - cosign_fee_minor - stripe_fee_minor,
              DealPaymentTimestamp.date(from: requested_at) != nil,
              (cancelled_at.map { DealPaymentTimestamp.date(from: $0) != nil } ?? true),
              (paid_at.map { DealPaymentTimestamp.date(from: $0) != nil } ?? true),
              ((status == "cancelled") == (cancelled_at != nil)),
              ((status == "paid") == (paid_at != nil)) else { return false }
        return true
    }
}

struct CreatorWalletWithdrawalAttempt: Codable, Equatable {
    let ownerID: UUID
    let requestID: UUID
    let quote: CreatorWalletWithdrawalQuote

    var parameters: CreatorWalletWithdrawalRequestParameters {
        .init(p_quote_id: quote.quote_id, p_request_id: requestID)
    }
}

private struct CreatorWalletWithdrawalProcessParameters: Encodable {
    let request_id: UUID
    let retry_failed: Bool
}

struct CreatorWalletWithdrawalProcessResponse: Decodable, Equatable {
    let ok: Bool
    let request_id: UUID
    let status: String
    let payout_state: String
    let amount_minor: Int64
    let payout_amount_minor: Int64
    let currency_code: String

    func isValid(for withdrawal: CreatorWalletWithdrawalRecord) -> Bool {
        PaymentLifecycle.isValidWalletPayoutProcessResponse(
            .init(
                ok: ok,
                requestID: request_id.uuidString,
                status: status,
                payoutState: payout_state,
                amount: .init(amountMinor: amount_minor, currencyCode: currency_code),
                payoutAmount: .init(amountMinor: payout_amount_minor, currencyCode: currency_code)
            ),
            expectedRequestID: withdrawal.request_id.uuidString,
            expectedAmount: .init(amountMinor: withdrawal.amount_minor, currencyCode: withdrawal.currency_code),
            expectedPayoutAmount: .init(
                amountMinor: withdrawal.payout_amount_minor,
                currencyCode: withdrawal.currency_code
            )
        )
    }
}

private struct CreatorWalletWithdrawalQuoteParameters: Encodable {
    let p_amount_minor: Int64
    let p_currency_code: String
}

struct CreatorWalletWithdrawalRequestParameters: Encodable {
    let p_quote_id: UUID
    let p_request_id: UUID
}

private struct CreatorWalletWithdrawalIDParameters: Encodable {
    let p_request_id: UUID
}

private struct CreatorWalletWithdrawalRequestContext {
    let authClient: SupabaseClient
    let requestClient: SupabaseClient
    let ownerID: UUID
    let sessionIdentity: EmailRecoverySessionPolicy.Identity

    var currentSessionIdentity: EmailRecoverySessionPolicy.Identity? {
        guard let session = authClient.auth.currentSession else { return nil }
        return EmailRecoverySessionPolicy.identity(ownerID: session.user.id, accessToken: session.accessToken)
    }
}

enum CreatorWalletWithdrawalError: LocalizedError {
    case unavailable
    case payoutSetupRequired
    case ownerChanged
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unavailable:
            "Withdrawal requests aren’t available in this build."
        case .payoutSetupRequired:
            "Complete Stripe payout setup before requesting a withdrawal."
        case .ownerChanged:
            "The signed-in account changed. Reload Wallet before continuing."
        case .invalidResponse:
            "Cosign couldn’t confirm the withdrawal details. Refresh Wallet before continuing."
        }
    }
}

enum CreatorWalletWithdrawalBuildGate {
    static func isEnabled(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> Bool {
        mode(info: info) != nil
    }

    static func mode(info: [String: Any] = Bundle.main.infoDictionary ?? [:]) -> CreatorStripeConnectMode? {
        if info["COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS"] as? String == "YES",
           CreatorStripeConnectBuildGate.mode(info: info) == .live {
            return .live
        }
        guard info["COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW"] as? String == "YES",
              info["COSIGN_BACKEND_ENVIRONMENT"] as? String == "staging",
              info["CFBundleIdentifier"] as? String == "com.join-cosign.ios",
              let rawURL = info["COSIGN_SUPABASE_URL"] as? String,
              let components = URLComponents(string: rawURL),
              components.scheme == "https",
              let host = components.host,
              SupabaseBackendHostPolicy.isStagingHost(host),
              components.user == nil,
              components.password == nil,
              components.port == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil,
              components.fragment == nil,
              CreatorStripeConnectBuildGate.mode(info: info) == .test else { return nil }
        return .test
    }
}

enum CreatorWalletWithdrawalOperation {
    case quote, request, receipt, list, cancel

    func rpcName(for mode: CreatorStripeConnectMode) -> String {
        let wallet = mode == .live ? "creator_wallet_live" : "creator_wallet"
        return switch self {
        case .quote: "quote_my_\(wallet)_withdrawal"
        case .request: "request_my_\(wallet)_withdrawal"
        case .receipt: "get_my_\(wallet)_withdrawal_receipt"
        case .list: "get_my_\(wallet)_withdrawals"
        case .cancel: "cancel_my_\(wallet)_withdrawal"
        }
    }
}

enum CreatorWalletWithdrawalService {
    static func quote(
        amountMinor: Int64,
        currencyCode: String,
        expectedOwnerID: UUID
    ) async throws -> CreatorWalletWithdrawalQuote {
        guard let mode = CreatorWalletWithdrawalBuildGate.mode() else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: expectedOwnerID)
        if mode == .live {
            let status = try await CreatorStripeConnectService.status(expectedOwnerID: expectedOwnerID)
            try verifyOwner(context)
            try Task.checkCancellation()
            guard status.state == "verified" else {
                throw CreatorWalletWithdrawalError.payoutSetupRequired
            }
        }
        let quote: CreatorWalletWithdrawalQuote = try await context.requestClient
            .rpc(CreatorWalletWithdrawalOperation.quote.rpcName(for: mode), params: CreatorWalletWithdrawalQuoteParameters(
                p_amount_minor: amountMinor,
                p_currency_code: currencyCode
            ))
            .execute()
            .value
        try verifyOwner(context)
        guard quote.isValid, quote.providerMode == mode,
              quote.amount_minor == amountMinor,
              quote.currency_code == currencyCode else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return quote
    }

    static func request(_ attempt: CreatorWalletWithdrawalAttempt) async throws -> CreatorWalletWithdrawalRecord {
        guard let mode = CreatorWalletWithdrawalBuildGate.mode() else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        guard attempt.quote.isValid, attempt.quote.providerMode == mode else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: attempt.ownerID)
        let record: CreatorWalletWithdrawalRecord = try await context.requestClient
            .rpc(CreatorWalletWithdrawalOperation.request.rpcName(for: mode), params: attempt.parameters)
            .execute()
            .value
        try verifyOwner(context)
        guard record.matches(attempt) else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return record
    }

    static func receipt(for attempt: CreatorWalletWithdrawalAttempt) async throws -> CreatorWalletWithdrawalRecord? {
        guard let mode = CreatorWalletWithdrawalBuildGate.mode() else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        guard attempt.quote.isValid, attempt.quote.providerMode == mode else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: attempt.ownerID)
        let record: CreatorWalletWithdrawalRecord?
        do {
            record = try await context.requestClient
                .rpc(CreatorWalletWithdrawalOperation.receipt.rpcName(for: mode), params: CreatorWalletWithdrawalIDParameters(
                    p_request_id: attempt.requestID
                ))
                .execute()
                .value
        } catch let error as PostgrestError where mode == .test && error.code == "PGRST202" {
            try verifyOwner(context)
            record = try await load(expectedOwnerID: attempt.ownerID)
                .first { $0.request_id == attempt.requestID }
        }
        try verifyOwner(context)
        guard let record else { return nil }
        guard record.matches(attempt) else { throw CreatorWalletWithdrawalError.invalidResponse }
        return record
    }

    static func cancel(
        requestID: UUID,
        expectedOwnerID: UUID
    ) async throws -> CreatorWalletWithdrawalRecord {
        guard let mode = CreatorWalletWithdrawalBuildGate.mode() else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: expectedOwnerID)
        let record: CreatorWalletWithdrawalRecord = try await context.requestClient
            .rpc(CreatorWalletWithdrawalOperation.cancel.rpcName(for: mode), params: CreatorWalletWithdrawalIDParameters(
                p_request_id: requestID
            ))
            .execute()
            .value
        try verifyOwner(context)
        guard record.isValid, record.providerMode == mode, record.request_id == requestID,
              mode == .test || record.status == "cancelled" else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return record
    }

    static func load(expectedOwnerID: UUID) async throws -> [CreatorWalletWithdrawalRecord] {
        guard let mode = CreatorWalletWithdrawalBuildGate.mode() else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: expectedOwnerID)
        let records: [CreatorWalletWithdrawalRecord] = try await context.requestClient
            .rpc(CreatorWalletWithdrawalOperation.list.rpcName(for: mode))
            .execute()
            .value
        try verifyOwner(context)
        guard records.count <= 20, records.allSatisfy({ $0.isValid && $0.providerMode == mode }),
              Set(records.map(\.withdrawal_id)).count == records.count,
              Set(records.map(\.request_id)).count == records.count else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return records
    }

    static func loadTestBalances(
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> [CreatorWalletLedgerBalance] {
        guard CreatorWalletWithdrawalBuildGate.mode() == .test else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: expectedSession.ownerID)
        guard expectedSession.sessionID != nil, context.sessionIdentity == expectedSession,
              context.currentSessionIdentity == expectedSession else {
            throw CreatorWalletWithdrawalError.ownerChanged
        }
        let rows: [CreatorWalletTestBalance] = try await context.requestClient
            .rpc("get_my_creator_wallet_test_balances")
            .execute()
            .value
        try Task.checkCancellation()
        try verifyOwner(context)
        guard context.currentSessionIdentity == expectedSession else { throw CreatorWalletWithdrawalError.ownerChanged }
        return try CreatorWalletTestBalance.ledgerBalances(from: rows)
    }

    static func process(
        requestID: UUID,
        retryFailed: Bool = false,
        expectedOwnerID: UUID
    ) async throws -> CreatorWalletWithdrawalProcessResponse {
        guard CreatorWalletWithdrawalBuildGate.mode() == .test else {
            throw CreatorWalletWithdrawalError.unavailable
        }
        let context = try await authenticatedRequestContext(expectedOwnerID: expectedOwnerID)
        let records: [CreatorWalletWithdrawalRecord] = try await context.requestClient
            .rpc("get_my_creator_wallet_withdrawals")
            .execute()
            .value
        try verifyOwner(context)
        guard records.count <= 20, records.allSatisfy({ $0.isValid && $0.providerMode == .test }),
              Set(records.map(\.withdrawal_id)).count == records.count,
              Set(records.map(\.request_id)).count == records.count,
              let withdrawal = records.first(where: { $0.request_id == requestID }),
              withdrawal.status == "requested" || withdrawal.status == "paid" else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        let response: CreatorWalletWithdrawalProcessResponse = try await context.requestClient.functions.invoke(
            "stripe-test-creator-withdrawal",
            options: .init(body: CreatorWalletWithdrawalProcessParameters(
                request_id: requestID,
                retry_failed: retryFailed
            ))
        )
        try verifyOwner(context)
        guard response.isValid(for: withdrawal) else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return response
    }

    private static func authenticatedRequestContext(
        expectedOwnerID: UUID
    ) async throws -> CreatorWalletWithdrawalRequestContext {
        let authClient = try CosignBackend.client
        guard let session = try? await authClient.auth.session,
              session.user.id == expectedOwnerID else {
            throw CreatorWalletWithdrawalError.ownerChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorWalletWithdrawalError.ownerChanged
        }
        return CreatorWalletWithdrawalRequestContext(
            authClient: authClient,
            requestClient: requestClient,
            ownerID: expectedOwnerID,
            sessionIdentity: EmailRecoverySessionPolicy.identity(ownerID: expectedOwnerID, accessToken: session.accessToken)
        )
    }

    private static func verifyOwner(_ context: CreatorWalletWithdrawalRequestContext) throws {
        guard let currentOwnerID = context.authClient.auth.currentSession?.user.id,
              context.ownerID == currentOwnerID else {
            throw CreatorWalletWithdrawalError.ownerChanged
        }
    }
}

@MainActor
enum CreatorWalletWithdrawalAttemptStore {
    private static let service = "com.cosign.creator-wallet.withdrawal-attempt"

    static func makeAttempt(ownerID: UUID, quote: CreatorWalletWithdrawalQuote) -> CreatorWalletWithdrawalAttempt {
        let legacyID = quote.providerMode == .test
            ? UserDefaults.standard.string(forKey: legacyKey(ownerID, quoteID: quote.quote_id))
                .flatMap(UUID.init(uuidString:))
            : nil
        return CreatorWalletWithdrawalAttempt(ownerID: ownerID, requestID: legacyID ?? UUID(), quote: quote)
    }

    static func load(ownerID: UUID, mode: CreatorStripeConnectMode) throws -> CreatorWalletWithdrawalAttempt? {
        var query = key(ownerID, mode: mode)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let attempt = try? JSONDecoder().decode(CreatorWalletWithdrawalAttempt.self, from: data),
              attempt.ownerID == ownerID, attempt.quote.isValid, attempt.quote.providerMode == mode else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        return attempt
    }

    static func save(_ attempt: CreatorWalletWithdrawalAttempt) throws {
        guard attempt.quote.isValid, let mode = attempt.quote.providerMode else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        var item = key(attempt.ownerID, mode: mode)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem, try load(ownerID: attempt.ownerID, mode: mode) == attempt { return }
        guard status == errSecSuccess else { throw CreatorWalletWithdrawalError.invalidResponse }
    }

    static func clear(_ attempt: CreatorWalletWithdrawalAttempt) throws {
        guard let mode = attempt.quote.providerMode else { throw CreatorWalletWithdrawalError.invalidResponse }
        guard let stored = try load(ownerID: attempt.ownerID, mode: mode) else { return }
        guard stored == attempt else { throw CreatorWalletWithdrawalError.invalidResponse }
        let status = SecItemDelete(key(attempt.ownerID, mode: mode) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw CreatorWalletWithdrawalError.invalidResponse
        }
        let legacy = legacyKey(attempt.ownerID, quoteID: attempt.quote.quote_id)
        if mode == .test, UserDefaults.standard.string(forKey: legacy) == attempt.requestID.uuidString {
            UserDefaults.standard.removeObject(forKey: legacy)
        }
    }

    private static func key(_ ownerID: UUID, mode: CreatorStripeConnectMode) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: mode == .live ? service + ".live" : service,
         kSecAttrAccount as String: ownerID.uuidString.lowercased()]
    }

    private static func legacyKey(_ ownerID: UUID, quoteID: UUID) -> String {
        "cosign.creator-wallet.withdrawal-request.\(ownerID.uuidString).\(quoteID.uuidString)"
    }
}

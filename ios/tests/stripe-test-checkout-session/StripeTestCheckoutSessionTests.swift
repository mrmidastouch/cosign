import Foundation

struct Session: Sendable {
    struct User: Sendable { let id: UUID }

    let user: User
    let accessToken: String

    init(ownerID: UUID, sessionID: UUID?, revision: Int = 1) {
        user = User(id: ownerID)
        var claims: [String: String] = ["revision": String(revision)]
        claims["session_id"] = sessionID?.uuidString
        let encoded = try! JSONEncoder().encode(claims)
        let payload = encoded.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        accessToken = "fixture.\(payload).fixture"
    }
}

enum AuthError: Error { case sessionMissing }
enum FunctionsError: Error { case httpError(code: Int, data: Data) }
enum FixtureError: Error { case unexpectedRequest }

struct MockRequest {
    let name: String
    let bearerToken: String?
    let fields: [String: String]
}

final class MockSupabase: @unchecked Sendable {
    // Each fixture runs serially. Hooks run in the awaiting request's own task
    // to move auth state at the exact creation or reply boundary under test.
    static let shared = MockSupabase()

    var active: Session?
    var requests: [MockRequest] = []
    var nextReply: Result<Data, FunctionsError>?
    var afterClientCreation: (() -> Void)?
    var beforeReply: (() -> Void)?

    func reset(to active: Session?) {
        self.active = active
        requests = []
        nextReply = nil
        afterClientCreation = nil
        beforeReply = nil
    }

    func send(_ request: MockRequest) async throws -> Data {
        requests.append(request)
        await Task.yield()
        beforeReply?()
        beforeReply = nil
        guard let nextReply else { throw FixtureError.unexpectedRequest }
        return try nextReply.get()
    }
}

struct MockAuth {
    var currentSession: Session? { MockSupabase.shared.active }

    var session: Session {
        get async throws {
            guard let currentSession else { throw AuthError.sessionMissing }
            return currentSession
        }
    }
}

struct MockReply {
    let data: Data

    var value: StripeTestCheckoutStatus {
        get throws { try JSONDecoder().decode(StripeTestCheckoutStatus.self, from: data) }
    }
}

struct MockRPC {
    let request: MockRequest

    func execute() async throws -> MockReply {
        MockReply(data: try await MockSupabase.shared.send(request))
    }
}

struct MockFunctions {
    struct Options {
        let body: Data

        init<Body: Encodable>(body: Body) {
            self.body = try! JSONEncoder().encode(body)
        }
    }

    let bearerToken: String?

    func invoke<Response: Decodable>(_ name: String, options: Options) async throws -> Response {
        let fields = try JSONDecoder().decode([String: String].self, from: options.body)
        let request = MockRequest(name: name, bearerToken: bearerToken, fields: fields)
        return try await JSONDecoder().decode(Response.self, from: MockSupabase.shared.send(request))
    }
}

struct SupabaseClient {
    let bearerToken: String?

    var auth: MockAuth { MockAuth() }
    var functions: MockFunctions { MockFunctions(bearerToken: bearerToken) }

    func rpc<Params: Encodable>(_ name: String, params: Params) throws -> MockRPC {
        let data = try JSONEncoder().encode(params)
        let fields = try JSONDecoder().decode([String: String].self, from: data)
        return MockRPC(request: MockRequest(name: name, bearerToken: bearerToken, fields: fields))
    }
}

enum CosignBackend {
    static var client: SupabaseClient {
        get throws { SupabaseClient(bearerToken: nil) }
    }

    static func client(accessToken: String) throws -> SupabaseClient {
        MockSupabase.shared.afterClientCreation?()
        return SupabaseClient(bearerToken: accessToken)
    }
}

@main
enum StripeTestCheckoutSessionTests {
    private static let ownerID = UUID()
    private static let sessionID = UUID()
    private static let dealID = UUID()
    private static let obligationID = UUID()
    private static let quoteID = UUID()
    private static let paymentIntentID = "pi_CosignFixture"
    private static let auth = Session(ownerID: ownerID, sessionID: sessionID)
    private static let rotated = Session(ownerID: ownerID, sessionID: sessionID, revision: 2)
    private static let replacement = Session(ownerID: ownerID, sessionID: UUID())
    private static let identity = EmailAuthService.recoveryIdentity(auth)

    static func main() async throws {
        if CommandLine.arguments.contains("--prepare-only") {
            try await acceptsLegacyPrepareWithoutCollection()
            print("Legacy Stripe Test preparation remains available with collection disabled.")
            return
        }
        precondition(DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled)
        try await acceptsSecretFreeReviewAndExactCheckout()
        try await resumesOnlyTheSavedAttempt()
        try await rejectsChangedQuotesAndInvalidCredentials()
        try await rejectsBeforeDispatch()
        try await rejectsReplacedOrClearedSessionBeforeReply()
        try await acceptsSameSessionTokenRefresh()
        print("Stripe Test checkout checks passed for secret-free review, exact collection and session-bound recovery.")
    }

    private static func acceptsLegacyPrepareWithoutCollection() async throws {
        precondition(DealPaymentsService.stripeTestPaymentIntentPreviewEnabled)
        precondition(!DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled)
        let fixture = MockSupabase.shared
        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        let prepared = try await DealPaymentsService.prepareStripeTestPaymentIntent(
            obligationID: obligationID, expectedOwnerID: ownerID,
            expectedAmountMinor: 12_500, expectedCurrencyCode: "USD"
        )
        precondition(prepared.quote_id == quoteID && fixture.requests.count == 1)
        precondition(fixture.requests[0].fields == prepareFields())

        fixture.reset(to: auth)
        do {
            _ = try await prepare()
            preconditionFailure("A checkout review reached Edge while collection was disabled.")
        } catch DealPaymentsServiceError.testPaymentUnavailable {}
        do {
            _ = try await collect(reviewedQuote: prepared)
            preconditionFailure("Preparation alone opened collection while collection was disabled.")
        } catch DealPaymentsServiceError.testPaymentUnavailable {}
        precondition(fixture.requests.isEmpty)
    }

    private static func acceptsSecretFreeReviewAndExactCheckout() async throws {
        let fixture = MockSupabase.shared
        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        let reviewed = try await prepare()
        precondition(reviewed.isValid(obligationID: obligationID, amountMinor: 12_500, currencyCode: "USD"))
        precondition(reviewed.status == "requires_payment_method")
        precondition(!Mirror(reflecting: reviewed).children.contains { ["client_secret", "publishable_key"].contains($0.label ?? "") })
        precondition(fixture.requests.count == 1 && fixture.requests[0].bearerToken == auth.accessToken)
        precondition(fixture.requests[0].name == "stripe-test-payment-intent")
        precondition(fixture.requests[0].fields == prepareFields())

        // The immutable review is secret-free. A later SDK session can need additional authentication.
        fixture.nextReply = .success(try collectionBody(overrides: [
            "status": "requires_action", "client_secret": paymentIntentID + "_secret_Rotated",
            "publishable_key": "pk_test_Rotated",
        ]))
        let checkout = try await collect(reviewedQuote: reviewed)
        precondition(checkout.status == "requires_action" && checkout.matchesReviewedQuote(reviewed))
        precondition(fixture.requests.count == 2 && fixture.requests[1].bearerToken == auth.accessToken)
        precondition(fixture.requests[1].name == "stripe-test-payment-intent")
        precondition(fixture.requests[1].fields == [
            "obligation_id": obligationID.uuidString.lowercased(), "action": "collect",
            "expected_quote_id": quoteID.uuidString.lowercased(), "expected_payment_intent_id": paymentIntentID,
        ])
        fixture.nextReply = .success(try JSONEncoder().encode("verified"))
        let attempt = StripeTestCheckoutAttempt(dealID: dealID, session: checkout)
        let status = try await receipt(attempt)
        precondition(status == .verified)
        let read = fixture.requests[2]
        precondition(read.name == "get_my_stripe_test_checkout_status" && read.bearerToken == auth.accessToken)
        precondition(read.fields == [
            "p_deal_id": dealID.uuidString, "p_obligation_id": obligationID.uuidString,
            "p_quote_id": quoteID.uuidString, "p_payment_intent_id": paymentIntentID,
        ])

        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        let prepareOnly = try await DealPaymentsService.prepareStripeTestPaymentIntent(
            obligationID: obligationID, expectedOwnerID: ownerID,
            expectedAmountMinor: 12_500, expectedCurrencyCode: "USD"
        )
        precondition(prepareOnly == reviewed && fixture.requests.count == 1)
        precondition(fixture.requests[0].fields == prepareFields(), "Prepare-only callers should keep their existing request shape.")
    }

    private static func resumesOnlyTheSavedAttempt() async throws {
        let fixture = MockSupabase.shared
        let attempt = try makeAttempt()
        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        let reviewed = try await prepare(savedAttempt: attempt)
        precondition(fixture.requests.count == 1 && fixture.requests[0].fields == prepareFields(savedAttempt: attempt))
        precondition(reviewed.quote_id == attempt.quoteID && reviewed.payment_intent_id == attempt.paymentIntentID)
        fixture.nextReply = .success(try collectionBody())
        let checkout = try await collect(reviewedQuote: reviewed)
        precondition(StripeTestCheckoutAttempt(dealID: dealID, session: checkout) == attempt)

        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody(overrides: ["quote_id": UUID().uuidString]))
        do {
            _ = try await prepare(savedAttempt: attempt)
            preconditionFailure("Recovery replaced the saved quote instead of reusing it.")
        } catch DealPaymentsServiceError.testPaymentNeedsReconciliation {}
        precondition(fixture.requests.count == 1)

        let otherCheckout = try JSONDecoder().decode(
            StripeTestPaymentCollectionSession.self, from: collectionBody(overrides: ["obligation_id": UUID().uuidString])
        )
        fixture.reset(to: auth)
        do {
            _ = try await prepare(savedAttempt: StripeTestCheckoutAttempt(dealID: dealID, session: otherCheckout))
            preconditionFailure("A saved checkout for another obligation reached preparation.")
        } catch DealPaymentsServiceError.invalidRequest {}
        precondition(fixture.requests.isEmpty)
    }

    private static func rejectsChangedQuotesAndInvalidCredentials() async throws {
        let fixture = MockSupabase.shared
        let reviewed = try makeReviewedQuote()
        let replacements: [[String: Any]] = [
            ["quote_id": UUID().uuidString],
            ["payment_intent_id": "pi_Different", "client_secret": "pi_Different_secret_Fixture"],
            ["cosign_fee_minor": 501, "stripe_processing_fee_minor": 99],
        ]
        for changed in replacements {
            fixture.reset(to: auth)
            fixture.nextReply = .success(try collectionBody(overrides: changed))
            do {
                _ = try await collect(reviewedQuote: reviewed)
                preconditionFailure("The service accepted a checkout that differed from the exact review.")
            } catch DealPaymentsServiceError.testPaymentReviewChanged {}
            precondition(fixture.requests.count == 1)
        }

        fixture.reset(to: auth)
        fixture.nextReply = .success(try collectionBody(overrides: ["publishable_key": "pk_live_Fixture"]))
        do {
            _ = try await collect(reviewedQuote: reviewed)
            preconditionFailure("The service accepted a non-Test credential for the reviewed checkout.")
        } catch DealPaymentsServiceError.mismatchedResult {}

        fixture.reset(to: auth)
        let unreviewable = try makeReviewedQuote(overrides: ["status": "processing"])
        do {
            _ = try await collect(reviewedQuote: unreviewable)
            preconditionFailure("An invalid review reached collection dispatch.")
        } catch DealPaymentsServiceError.invalidRequest {}
        precondition(fixture.requests.isEmpty)
    }

    private static func rejectsBeforeDispatch() async throws {
        let fixture = MockSupabase.shared
        let attempt = try makeAttempt()

        fixture.reset(to: auth)
        fixture.afterClientCreation = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await collect() }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: auth)
        fixture.afterClientCreation = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await prepare(savedAttempt: attempt) }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: auth)
        fixture.afterClientCreation = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await receipt(attempt) }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: Session(ownerID: ownerID, sessionID: nil))
        await expectOwnerChanged { _ = try await collect() }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: auth)
        await expectOwnerChanged { _ = try await receipt(attempt, expected: .init(ownerID: ownerID, sessionID: nil)) }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: Session(ownerID: UUID(), sessionID: UUID()))
        await expectOwnerChanged { _ = try await collect() }
        precondition(fixture.requests.isEmpty)

        fixture.reset(to: nil)
        do {
            _ = try await receipt(attempt)
            preconditionFailure("A signed-out receipt unexpectedly reached RPC.")
        } catch AuthError.sessionMissing {
            precondition(fixture.requests.isEmpty)
        }
    }

    private static func rejectsReplacedOrClearedSessionBeforeReply() async throws {
        let fixture = MockSupabase.shared
        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        fixture.beforeReply = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await prepare() }
        precondition(fixture.requests.count == 1 && fixture.requests[0].bearerToken == auth.accessToken)

        fixture.reset(to: auth)
        fixture.nextReply = .success(try collectionBody())
        fixture.beforeReply = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await collect() }
        precondition(fixture.requests.count == 1 && fixture.requests[0].bearerToken == auth.accessToken)

        let attempt = try makeAttempt()
        fixture.reset(to: auth)
        fixture.nextReply = .success(try JSONEncoder().encode("verified"))
        fixture.beforeReply = { fixture.active = replacement }
        await expectOwnerChanged { _ = try await receipt(attempt) }
        precondition(fixture.requests.count == 1 && fixture.requests[0].bearerToken == auth.accessToken)

        fixture.reset(to: auth)
        fixture.nextReply = .failure(.httpError(
            code: 403, data: Data(#"{"error":"brand_business_verification_required"}"#.utf8)
        ))
        fixture.beforeReply = { fixture.active = nil }
        await expectOwnerChanged { _ = try await collect() }
        precondition(fixture.requests.count == 1)
    }

    private static func acceptsSameSessionTokenRefresh() async throws {
        let fixture = MockSupabase.shared
        precondition(rotated.accessToken != auth.accessToken && EmailAuthService.recoveryIdentity(rotated) == identity)

        fixture.reset(to: auth)
        fixture.nextReply = .success(try reviewBody())
        fixture.afterClientCreation = { fixture.active = rotated }
        let refreshedReview = try await prepare()
        precondition(refreshedReview.quote_id == quoteID && fixture.requests[0].bearerToken == auth.accessToken)

        fixture.reset(to: auth)
        fixture.nextReply = .success(try collectionBody())
        fixture.afterClientCreation = { fixture.active = rotated }
        let quote = try await collect()
        precondition(quote.quote_id == quoteID && fixture.requests[0].bearerToken == auth.accessToken)

        fixture.reset(to: auth)
        fixture.nextReply = .success(try JSONEncoder().encode("unverified"))
        fixture.beforeReply = { fixture.active = rotated }
        let status = try await receipt(StripeTestCheckoutAttempt(dealID: dealID, session: quote))
        precondition(status == .unverified && fixture.requests[0].bearerToken == auth.accessToken)
    }

    private static func prepare(savedAttempt: StripeTestCheckoutAttempt? = nil) async throws -> StripeTestPaymentIntentReceipt {
        try await DealPaymentsService.prepareStripeTestPaymentIntent(
            obligationID: obligationID, expectedOwnerID: ownerID, expectedAmountMinor: 12_500,
            expectedCurrencyCode: "USD", reviewSession: identity, savedAttempt: savedAttempt
        )
    }

    private static func collect(reviewedQuote: StripeTestPaymentIntentReceipt? = nil) async throws -> StripeTestPaymentCollectionSession {
        let review = try reviewedQuote ?? makeReviewedQuote()
        return try await DealPaymentsService.collectStripeTestPayment(
            obligationID: obligationID, expectedSession: identity, expectedAmountMinor: 12_500,
            expectedCurrencyCode: "USD", reviewedQuote: review
        )
    }

    private static func receipt(
        _ attempt: StripeTestCheckoutAttempt, expected: EmailRecoverySessionPolicy.Identity = identity
    ) async throws -> StripeTestCheckoutStatus {
        try await DealPaymentsService.stripeTestCheckoutStatus(attempt, expectedSession: expected)
    }

    private static func makeAttempt() throws -> StripeTestCheckoutAttempt {
        let quote = try JSONDecoder().decode(StripeTestPaymentCollectionSession.self, from: collectionBody())
        return StripeTestCheckoutAttempt(dealID: dealID, session: quote)
    }

    private static func makeReviewedQuote(overrides: [String: Any] = [:]) throws -> StripeTestPaymentIntentReceipt {
        try JSONDecoder().decode(StripeTestPaymentIntentReceipt.self, from: reviewBody(overrides: overrides))
    }

    private static func prepareFields(savedAttempt: StripeTestCheckoutAttempt? = nil) -> [String: String] {
        var fields = ["obligation_id": obligationID.uuidString.lowercased()]
        fields["expected_quote_id"] = savedAttempt?.quoteID.uuidString.lowercased()
        fields["expected_payment_intent_id"] = savedAttempt?.paymentIntentID
        return fields
    }

    private static func reviewFields() -> [String: Any] {
        [
            "ok": true, "mode": "test", "obligation_id": obligationID.uuidString,
            "payment_intent_id": paymentIntentID, "quote_id": quoteID.uuidString,
            "status": "requires_payment_method", "amount_minor": 12_500, "cosign_fee_minor": 500,
            "stripe_processing_fee_minor": 100, "brand_total_minor": 13_100,
            "fee_schedule_reference": "fixture-usd", "currency_code": "USD",
        ]
    }

    private static func reviewBody(overrides: [String: Any] = [:]) throws -> Data {
        try JSONSerialization.data(withJSONObject: reviewFields().merging(overrides) { _, value in value })
    }

    private static func collectionBody(overrides: [String: Any] = [:]) throws -> Data {
        var fields = reviewFields()
        fields["client_secret"] = paymentIntentID + "_secret_Fixture"
        fields["publishable_key"] = "pk_test_Fixture"
        return try JSONSerialization.data(withJSONObject: fields.merging(overrides) { _, value in value })
    }

    private static func expectOwnerChanged(_ work: () async throws -> Void) async {
        do {
            try await work()
            preconditionFailure("A stale checkout session unexpectedly completed.")
        } catch DealPaymentsServiceError.ownerChanged {
            return
        } catch {
            preconditionFailure("Expected ownerChanged from the session guard.")
        }
    }
}

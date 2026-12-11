import Foundation

struct Bundle {
    nonisolated(unsafe) static var main = Bundle(infoDictionary: nil, bundleIdentifier: nil)

    let infoDictionary: [String: Any]?
    let bundleIdentifier: String?

    func object(forInfoDictionaryKey key: String) -> Any? { infoDictionary?[key] }
}

@MainActor enum StripeAPI {
    static var callbacks: [URL] = []
    static var didHandle = true

    static func handleURLCallback(with url: URL) -> Bool {
        callbacks.append(url)
        return didHandle
    }
}

struct STPAPIClient {
    let publishableKey: String
}

struct PaymentSheet {
    struct Configuration {
        var apiClient: STPAPIClient?
        var merchantDisplayName = ""
        var returnURL: String?
        var allowsDelayedPaymentMethods = true
    }

    let paymentIntentClientSecret: String
    let configuration: Configuration
}

enum PaymentSheetResult { case completed, canceled, failed }

typealias OSStatus = Int32
typealias CFTypeRef = Any
typealias CFDictionary = [String: Any]

let kSecClass = "class"
let kSecClassGenericPassword = "password"
let kSecAttrService = "service"
let kSecAttrAccount = "account"
let kSecAttrSynchronizable = "synchronizable"
let kSecReturnData = "returnData"
let kSecMatchLimit = "limit"
let kSecMatchLimitOne = "one"
let kSecValueData = "data"
let kSecAttrAccessible = "accessible"
let kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly = "afterFirstUnlockThisDeviceOnly"
let errSecSuccess: OSStatus = 0
let errSecDuplicateItem: OSStatus = -25299
let errSecItemNotFound: OSStatus = -25300

@MainActor private var mockKeychain: [String: Data] = [:]

private func key(_ query: CFDictionary) -> String {
    "\(query[kSecAttrService] as! String)|\(query[kSecAttrAccount] as! String)"
}

@MainActor
func SecItemCopyMatching(_ query: CFDictionary, _ item: inout CFTypeRef?) -> OSStatus {
    item = mockKeychain[key(query)]
    return item == nil ? errSecItemNotFound : errSecSuccess
}

@MainActor
func SecItemAdd(_ query: CFDictionary, _ result: CFTypeRef?) -> OSStatus {
    let namespacedKey = key(query)
    guard mockKeychain[namespacedKey] == nil else { return errSecDuplicateItem }
    precondition(query[kSecAttrAccessible] as? String == kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    precondition(query[kSecAttrSynchronizable] as? Bool == false)
    mockKeychain[namespacedKey] = query[kSecValueData] as? Data
    return errSecSuccess
}

@MainActor
func SecItemDelete(_ query: CFDictionary) -> OSStatus {
    mockKeychain.removeValue(forKey: key(query)) == nil ? errSecItemNotFound : errSecSuccess
}

@main
enum StripeLivePaymentSheetTests {
    @MainActor
    static func main() throws {
        checkAvailability()
        checkCallbacks()
        checkRuntimeDispatch()
        try checkTestSheetPreparation()
        try checkCredentialsAndStorage()
        print("Stripe Test and Live PaymentSheet routing, SDK configuration, and exact Live Keychain checks passed.")
    }

    private static func checkAvailability() {
        let live: [String: Any] = [
            "CFBundleIdentifier": "com.join-cosign.ios",
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_BACKEND_ENVIRONMENT": "production",
            "COSIGN_SUPABASE_URL": "https://hecmarjdbxnconcipnxp.supabase.co",
            "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT": "YES",
        ]
        precondition(StripeLiveCheckoutAvailability.isEnabled(info: live))
        for (key, value) in [
            ("COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT", "NO"),
            ("COSIGN_ENABLE_IOS_WORKSPACES", "NO"),
            ("CFBundleIdentifier", "com.join-cosign.test"),
            ("COSIGN_BACKEND_ENVIRONMENT", "staging"),
            ("COSIGN_SUPABASE_URL", "https://uezrfdruqotvwzlzglqi.supabase.co"),
            ("COSIGN_SUPABASE_URL", "https://hecmarjdbxnconcipnxp.supabase.co/other"),
        ] {
            var configuration = live
            configuration[key] = value
            precondition(!StripeLiveCheckoutAvailability.isEnabled(info: configuration))
        }
    }

    private static func checkCallbacks() {
        let scheme = "com.join-cosign.ios"
        typealias Route = StripePaymentSheetReturnRoute
        precondition(Route.enabled(testCheckout: true, liveCheckout: false) == .stagingTest)
        precondition(Route.enabled(testCheckout: false, liveCheckout: true) == .live)
        precondition(Route.enabled(testCheckout: false, liveCheckout: false) == nil)
        precondition(Route.enabled(testCheckout: true, liveCheckout: true) == nil)

        let endpoints: [(route: Route, path: String)] = [
            (.stagingTest, "test-payment-return"),
            (.live, "payment-return"),
        ]
        for (route, path) in endpoints {
            let endpoint = route.callbackURL(bundleIdentifier: scheme, registeredSchemes: [scheme])!
            precondition(endpoint.absoluteString == "com.join-cosign.ios://stripe-checkout/\(path)")
            precondition(route.callbackURL(bundleIdentifier: scheme, registeredSchemes: []) == nil)
            precondition(route.callbackURL(bundleIdentifier: scheme, registeredSchemes: ["different.app"]) == nil)
            precondition(route.callbackURL(bundleIdentifier: "test.app", registeredSchemes: [scheme]) == nil)
            precondition(route.callbackURL(bundleIdentifier: nil, registeredSchemes: [scheme]) == nil)
            precondition(Route.matches(endpoint, expected: endpoint))
            let withProviderQuery = URL(string: endpoint.absoluteString + "?redirect_status=succeeded")!
            precondition(Route.matches(withProviderQuery, expected: endpoint))

            let other = endpoints.first { $0.route != route }!.path
            let escapedPath = path.replacingOccurrences(of: "-return", with: "%2Dreturn")
            for raw in [
                "https://stripe-checkout/\(path)",
                "com.join-cosign.ios://stripe-payout/setup-return",
                "com.join-cosign.ios://stripe-checkout/\(other)?redirect_status=succeeded",
                "com.join-cosign.ios://stripe-checkout/\(path)/other",
                "com.join-cosign.ios://stripe-checkout/\(escapedPath)",
                "com.join-cosign.ios://stripe-checkout:443/\(path)",
                "com.join-cosign.ios://user:password@stripe-checkout/\(path)",
                "com.join-cosign.ios://stripe-checkout/\(path)#fragment",
                "com.join-cosign.ios://stripe-checkout.example/\(path)",
                "cosign://stripe-checkout/\(path)",
            ] {
                precondition(!Route.matches(URL(string: raw)!, expected: endpoint), raw)
            }
        }
    }

    private static func configureBundle(
        testCheckout: Bool, liveCheckout: Bool, production: Bool = false,
        hasRegisteredScheme: Bool = true
    ) {
        let scheme = "com.join-cosign.ios"
        Bundle.main = Bundle(infoDictionary: [
            "CFBundleIdentifier": scheme,
            "CFBundleURLTypes": [["CFBundleURLSchemes": hasRegisteredScheme ? [scheme] : []]],
            "COSIGN_ENABLE_IOS_WORKSPACES": "YES",
            "COSIGN_BACKEND_ENVIRONMENT": production ? "production" : "staging",
            "COSIGN_SUPABASE_URL": production ? "https://hecmarjdbxnconcipnxp.supabase.co"
                : "https://uezrfdruqotvwzlzglqi.supabase.co",
            "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT": liveCheckout ? "YES" : "NO",
            "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW": testCheckout ? "YES" : "NO",
        ], bundleIdentifier: scheme)
    }

    @MainActor
    private static func checkRuntimeDispatch() {
        let testURL = URL(string: "com.join-cosign.ios://stripe-checkout/test-payment-return?redirect_status=succeeded")!
        let liveURL = URL(string: "com.join-cosign.ios://stripe-checkout/payment-return?redirect_status=succeeded")!

        configureBundle(testCheckout: false, liveCheckout: false)
        precondition(!StripePaymentSheetReturn.handle(testURL) && !StripePaymentSheetReturn.handle(liveURL))
        precondition(StripeAPI.callbacks.isEmpty)

        configureBundle(testCheckout: true, liveCheckout: true)
        precondition(StripePaymentSheetReturn.callbackURL(for: .live) == nil)
        precondition(!StripePaymentSheetReturn.handle(liveURL))
        precondition(StripePaymentSheetReturn.handle(testURL))
        precondition(StripeAPI.callbacks == [testURL])

        configureBundle(testCheckout: true, liveCheckout: true, production: true)
        precondition(StripePaymentSheetReturn.callbackURL(for: .stagingTest) == nil)
        precondition(!StripePaymentSheetReturn.handle(testURL))
        StripeAPI.didHandle = false
        precondition(!StripePaymentSheetReturn.handle(liveURL))
        precondition(StripeAPI.callbacks == [testURL, liveURL], "Return the Stripe SDK's own handled result.")

        configureBundle(testCheckout: true, liveCheckout: false, hasRegisteredScheme: false)
        precondition(StripePaymentSheetReturn.callbackURL(for: .stagingTest) == nil)
        precondition(!StripePaymentSheetReturn.handle(testURL))
        precondition(StripeAPI.callbacks == [testURL, liveURL])
    }

    @MainActor
    private static func checkTestSheetPreparation() throws {
        let obligationID = UUID()
        let quoteID = UUID()
        func session(mode: String = "test", key: String = "pk_test_Fixture", secret: String = "pi_ExactIntent_secret_Fixture") throws -> StripeTestPaymentCollectionSession {
            try JSONDecoder().decode(StripeTestPaymentCollectionSession.self, from: Data("""
            {"ok":true,"mode":"\(mode)","obligation_id":"\(obligationID)","payment_intent_id":"pi_ExactIntent",
             "quote_id":"\(quoteID)","status":"requires_payment_method","amount_minor":10000,"cosign_fee_minor":150,
             "stripe_processing_fee_minor":50,"brand_total_minor":10200,"fee_schedule_reference":"verified-fees",
             "currency_code":"USD","publishable_key":"\(key)","client_secret":"\(secret)"}
            """.utf8))
        }
        let exact = try session()
        precondition(exact.isValid(obligationID: obligationID, amountMinor: 10000, currencyCode: "USD"))

        configureBundle(testCheckout: false, liveCheckout: true, production: true)
        let wrongRoute = TestPaymentSheetPresentation(session: exact)
        wrongRoute.prepareSheet()
        precondition(wrongRoute.preparedSheet == nil && !wrongRoute.isPresented && wrongRoute.outcomes == [.failed])

        configureBundle(testCheckout: true, liveCheckout: false)
        let active = TestPaymentSheetPresentation(session: exact)
        active.prepareSheet()
        let prepared = active.preparedSheet!
        precondition(prepared.sheet.configuration.returnURL == "com.join-cosign.ios://stripe-checkout/test-payment-return")
        precondition(prepared.sheet.configuration.apiClient?.publishableKey == exact.publishable_key)
        precondition(prepared.sheet.paymentIntentClientSecret == exact.client_secret)
        precondition(!prepared.sheet.configuration.allowsDelayedPaymentMethods)
        active.prepareSheet()
        precondition(active.preparedSheet?.id == prepared.id, "A duplicate request must preserve the active SDK sheet.")
        active.finish(.completed, presentationID: UUID())
        precondition(active.isPresented && active.outcomes.isEmpty, "An old completion must leave the current sheet alone.")
        active.finish(.completed, presentationID: prepared.id)
        precondition(!active.isPresented && active.preparedSheet == nil && active.outcomes == [.completed])

        let rejected = [nil, try session(mode: "live"), try session(key: "pk_live_Fixture"),
                        try session(secret: "pi_OtherIntent_secret_Fixture")]
        for candidate in rejected {
            let invalid = TestPaymentSheetPresentation(session: candidate)
            invalid.prepareSheet()
            precondition(invalid.preparedSheet == nil && !invalid.isPresented && invalid.outcomes == [.failed])
        }
    }

    @MainActor
    private static func checkCredentialsAndStorage() throws {
        let dealID = UUID()
        let ownerID = UUID()
        let otherOwner = UUID()
        let obligationID = UUID()
        let quoteID = UUID()
        let intent = "pi_ExactIntent"
        func session(mode: String = "live", key: String = "pk_live_Fixture", secret: String = "pi_ExactIntent_secret_Fixture") throws -> StripeLivePaymentCollectionSession {
            try JSONDecoder().decode(StripeLivePaymentCollectionSession.self, from: Data("""
            {"ok":true,"mode":"\(mode)","obligation_id":"\(obligationID)","payment_intent_id":"\(intent)",
             "quote_id":"\(quoteID)","status":"requires_payment_method","amount_minor":10000,"cosign_fee_minor":150,
             "stripe_processing_fee_minor":50,"brand_total_minor":10200,"fee_schedule_reference":"verified-fees",
             "currency_code":"USD","publishable_key":"\(key)","client_secret":"\(secret)"}
            """.utf8))
        }
        let valid = try session()
        precondition(valid.isValid)
        let testMode = try session(mode: "test")
        let testKey = try session(key: "pk_test_Fixture")
        let otherIntent = try session(secret: "pi_OtherIntent_secret_Fixture")
        precondition(!testMode.isValid && !testKey.isValid && !otherIntent.isValid)
        let attempt = StripeLiveCheckoutAttempt(dealID: dealID, contractVersion: 2, quote: valid.quote)

        try StripeLiveCheckoutAttemptStore.save(attempt, ownerID: ownerID)
        try StripeLiveCheckoutAttemptStore.save(attempt, ownerID: ownerID)
        precondition(mockKeychain.count == 1)
        let namespacedKey = "com.cosign.live-stripe-checkout-attempt|\(ownerID.uuidString):\(dealID.uuidString)"
        let stored = mockKeychain[namespacedKey]!
        let payload = String(decoding: stored, as: UTF8.self)
        precondition(!payload.contains("client_secret") && !payload.contains("publishable_key"))
        precondition(!payload.contains(valid.client_secret) && !payload.contains(valid.publishable_key))
        precondition(payload.contains("brand_total_minor") && payload.contains(quoteID.uuidString))

        let exact = try StripeLiveCheckoutAttemptStore.load(dealID: dealID, ownerID: ownerID)
        let wrongScope = try StripeLiveCheckoutAttemptStore.load(dealID: dealID, ownerID: otherOwner)
        precondition(exact == attempt && wrongScope == nil)
        try StripeLiveCheckoutAttemptStore.clear(attempt, ownerID: otherOwner)
        precondition(mockKeychain[namespacedKey] == stored)

        let otherAttempt = StripeLiveCheckoutAttempt(dealID: dealID, contractVersion: 3, quote: valid.quote)
        do {
            try StripeLiveCheckoutAttemptStore.save(otherAttempt, ownerID: ownerID)
            preconditionFailure("A mismatched checkout must never replace a saved attempt")
        } catch StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt {}
        do {
            try StripeLiveCheckoutAttemptStore.clear(otherAttempt, ownerID: ownerID)
            preconditionFailure("A mismatched checkout must never clear a saved attempt")
        } catch StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt {}
        precondition(mockKeychain[namespacedKey] == stored)

        let stagingKey = "com.cosign.staging-stripe-checkout-attempt|\(ownerID.uuidString):\(dealID.uuidString)"
        mockKeychain[stagingKey] = Data("legacy Test attempt".utf8)
        try StripeLiveCheckoutAttemptStore.clear(attempt, ownerID: ownerID)
        precondition(mockKeychain[namespacedKey] == nil && mockKeychain[stagingKey] != nil)
    }
}

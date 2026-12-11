import SwiftUI
import Security
import StripePaymentSheet
import StripePayments

/// Provider-neutral result exposed to the deal screen. Stripe's SDK types and
/// publishable/client-secret handling stay inside this adapter.
enum PaymentCollectionSheetOutcome {
    case completed
    case cancelled
    case failed
}

/// Presents one validated Staging-only checkout session. The short-lived
/// credentials remain in memory for the lifetime of this view and are cleared
/// as soon as the sheet closes.
struct StripeTestPaymentSheetAdapter: View {
    let session: StripeTestPaymentCollectionSession?
    @Binding var isPresented: Bool
    let onCompletion: @MainActor (PaymentCollectionSheetOutcome) -> Void

    private struct PreparedSheet {
        let id = UUID()
        let sheet: PaymentSheet
    }

    @State private var preparedSheet: PreparedSheet?
    @State private var sdkSheetPresented = false

    var body: some View {
        Group {
            if let preparedSheet {
                Color.clear
                    .paymentSheet(
                        isPresented: Binding(
                            get: { self.preparedSheet?.id == preparedSheet.id && sdkSheetPresented },
                            set: { value in
                                if self.preparedSheet?.id == preparedSheet.id {
                                    sdkSheetPresented = value
                                }
                            }
                        ),
                        paymentSheet: preparedSheet.sheet,
                        onCompletion: { finish($0, presentationID: preparedSheet.id) }
                    )
                    .id(preparedSheet.id)
                    .task(id: preparedSheet.id) { @MainActor in
                        await Task.yield()
                        guard !Task.isCancelled, isPresented,
                              self.preparedSheet?.id == preparedSheet.id else { return }
                        sdkSheetPresented = true
                    }
            } else {
                Color.clear
            }
        }
        .onChange(of: isPresented, initial: true) { _, requested in
            if requested {
                prepareSheet()
            } else {
                sdkSheetPresented = false
                preparedSheet = nil
            }
        }
    }

    @MainActor
    private func prepareSheet() {
        guard preparedSheet == nil else { return }
        guard let session, let returnURL = StripePaymentSheetReturn.callbackURL(for: .stagingTest),
              session.mode == "test",
              session.publishable_key.range(
                of: "^pk_test_[A-Za-z0-9]+$", options: .regularExpression
              ) != nil,
              session.payment_intent_id.range(
                of: "^pi_[A-Za-z0-9]+$", options: .regularExpression
              ) != nil,
              session.client_secret.range(
                of: "^\(session.payment_intent_id)_secret_[A-Za-z0-9_]+$",
                options: .regularExpression
              ) != nil,
              session.status == "requires_payment_method" || session.status == "requires_action",
              session.amount_minor > 0,
              session.currency_code.range(
                of: "^[A-Z]{3}$", options: .regularExpression
              ) != nil else {
            isPresented = false
            onCompletion(.failed)
            return
        }

        var configuration = PaymentSheet.Configuration()
        configuration.apiClient = STPAPIClient(publishableKey: session.publishable_key)
        configuration.merchantDisplayName = "Cosign Staging"
        configuration.returnURL = returnURL.absoluteString
        configuration.allowsDelayedPaymentMethods = false
        preparedSheet = PreparedSheet(sheet: PaymentSheet(
            paymentIntentClientSecret: session.client_secret,
            configuration: configuration
        ))
    }

    @MainActor
    private func finish(_ result: PaymentSheetResult, presentationID: UUID) {
        guard preparedSheet?.id == presentationID, isPresented else { return }
        sdkSheetPresented = false
        preparedSheet = nil
        isPresented = false

        switch result {
        case .completed:
            onCompletion(.completed)
        case .canceled:
            onCompletion(.cancelled)
        case .failed:
            onCompletion(.failed)
        }
    }
}

enum StripePaymentSheetReturnRoute {
    case stagingTest, live

    static func enabled(testCheckout: Bool, liveCheckout: Bool) -> Self? {
        switch (testCheckout, liveCheckout) {
        case (true, false): .stagingTest
        case (false, true): .live
        case (false, false), (true, true): nil
        }
    }

    func callbackURL(bundleIdentifier: String?, registeredSchemes: [String]) -> URL? {
        let path = self == .stagingTest ? "test-payment-return" : "payment-return"
        guard bundleIdentifier == "com.join-cosign.ios",
              let endpoint = URL(string: "com.join-cosign.ios://stripe-checkout/\(path)"),
              NativeAuthCallbackURL.schemeIsRegistered(endpoint, registeredSchemes: registeredSchemes) else {
            return nil
        }
        return endpoint
    }

    static func matches(_ incoming: URL, expected: URL) -> Bool {
        guard let components = URLComponents(url: incoming, resolvingAgainstBaseURL: false) else {
            return false
        }
        return components.scheme == expected.scheme
            && components.percentEncodedHost == expected.host
            && components.percentEncodedPath == expected.path
            && components.user == nil && components.password == nil
            && components.port == nil && components.fragment == nil
    }
}

enum StripePaymentSheetReturn {
    private static var enabledRoute: StripePaymentSheetReturnRoute? {
        StripePaymentSheetReturnRoute.enabled(
            testCheckout: DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled,
            liveCheckout: StripeLiveCheckoutAvailability.isEnabled
        )
    }

    static func callbackURL(for route: StripePaymentSheetReturnRoute) -> URL? {
        guard enabledRoute == route else { return nil }
        let registeredURLTypes = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        let schemes = registeredURLTypes?.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] } ?? []
        return route.callbackURL(
            bundleIdentifier: Bundle.main.bundleIdentifier,
            registeredSchemes: schemes
        )
    }

    @MainActor
    static func handle(_ url: URL) -> Bool {
        guard let route = enabledRoute, let callbackURL = callbackURL(for: route),
              StripePaymentSheetReturnRoute.matches(url, expected: callbackURL) else { return false }
        return StripeAPI.handleURLCallback(with: url)
    }
}

/// Presents one validated Live collection session using its own Stripe client.
struct StripeLivePaymentSheetAdapter: View {
    let session: StripeLivePaymentCollectionSession?
    @Binding var isPresented: Bool
    let onCompletion: @MainActor (PaymentCollectionSheetOutcome) -> Void

    private struct PreparedSheet {
        let id = UUID()
        let sheet: PaymentSheet
    }

    private enum PresentationRequest: Equatable {
        case idle
        case unavailable
        case ready(publishableKey: String, clientSecret: String, returnURL: URL)
    }

    @State private var preparedSheet: PreparedSheet?
    @State private var sdkSheetPresented = false

    private var presentationRequest: PresentationRequest {
        guard isPresented else { return .idle }
        guard StripeLiveCheckoutAvailability.isEnabled,
              let session, session.isValid,
              let callbackURL = StripePaymentSheetReturn.callbackURL(for: .live) else {
            return .unavailable
        }
        return .ready(
            publishableKey: session.publishable_key,
            clientSecret: session.client_secret,
            returnURL: callbackURL
        )
    }

    var body: some View {
        Group {
            if let preparedSheet {
                Color.clear
                    .paymentSheet(
                        isPresented: Binding(
                            get: { self.preparedSheet?.id == preparedSheet.id && sdkSheetPresented },
                            set: { value in
                                if self.preparedSheet?.id == preparedSheet.id {
                                    sdkSheetPresented = value
                                }
                            }
                        ),
                        paymentSheet: preparedSheet.sheet,
                        onCompletion: { finish($0, presentationID: preparedSheet.id) }
                    )
                    .id(preparedSheet.id)
                    .task(id: preparedSheet.id) { @MainActor in
                        // The SDK presenter must be mounted before its binding changes to true.
                        await Task.yield()
                        guard !Task.isCancelled, isPresented,
                              self.preparedSheet?.id == preparedSheet.id else { return }
                        sdkSheetPresented = true
                    }
            } else {
                Color.clear
            }
        }
        .onChange(of: presentationRequest, initial: true) { _, request in
            updateSheet(for: request)
        }
    }

    @MainActor
    private func updateSheet(for request: PresentationRequest) {
        switch request {
        case .idle:
            sdkSheetPresented = false
            preparedSheet = nil
        case .unavailable:
            sdkSheetPresented = false
            preparedSheet = nil
            isPresented = false
            onCompletion(.failed)
        case let .ready(publishableKey, clientSecret, returnURL):
            // A changed credential pair during presentation must never replace the active sheet.
            guard preparedSheet == nil else {
                sdkSheetPresented = false
                preparedSheet = nil
                isPresented = false
                onCompletion(.failed)
                return
            }
            var configuration = PaymentSheet.Configuration()
            configuration.apiClient = STPAPIClient(publishableKey: publishableKey)
            configuration.merchantDisplayName = "Cosign"
            configuration.returnURL = returnURL.absoluteString
            configuration.allowsDelayedPaymentMethods = false
            configuration.link.display = .never
            preparedSheet = PreparedSheet(sheet: PaymentSheet(
                paymentIntentClientSecret: clientSecret,
                configuration: configuration
            ))
        }
    }

    @MainActor
    private func finish(_ result: PaymentSheetResult, presentationID: UUID) {
        guard preparedSheet?.id == presentationID, isPresented else { return }
        sdkSheetPresented = false
        preparedSheet = nil
        isPresented = false
        switch result {
        case .completed: onCompletion(.completed)
        case .canceled: onCompletion(.cancelled)
        case .failed: onCompletion(.failed)
        }
    }
}

enum StripeLiveCheckoutAttemptStoreError: Error {
    case invalidSavedAttempt
    case unavailable(OSStatus)
}

/// Holds only the validated attempt and reviewed quote for an exact owner and deal.
@MainActor
enum StripeLiveCheckoutAttemptStore {
    private static func query(dealID: UUID, ownerID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.cosign.live-stripe-checkout-attempt",
            kSecAttrAccount as String: "\(ownerID.uuidString):\(dealID.uuidString)",
            kSecAttrSynchronizable as String: false
        ]
    }

    static func load(dealID: UUID, ownerID: UUID) throws -> StripeLiveCheckoutAttempt? {
        var request = query(dealID: dealID, ownerID: ownerID)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else {
            throw StripeLiveCheckoutAttemptStoreError.unavailable(status)
        }
        guard let data = item as? Data,
              let attempt = try? JSONDecoder().decode(StripeLiveCheckoutAttempt.self, from: data),
              attempt.dealID == dealID, attempt.isValid else {
            throw StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt
        }
        return attempt
    }

    static func save(_ attempt: StripeLiveCheckoutAttempt, ownerID: UUID) throws {
        guard attempt.isValid else { throw StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt }
        var item = query(dealID: attempt.dealID, ownerID: ownerID)
        item[kSecValueData as String] = try JSONEncoder().encode(attempt)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
            guard try load(dealID: attempt.dealID, ownerID: ownerID) == attempt else {
                throw StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt
            }
            return
        }
        guard status == errSecSuccess else { throw StripeLiveCheckoutAttemptStoreError.unavailable(status) }
    }

    static func clear(_ attempt: StripeLiveCheckoutAttempt, ownerID: UUID) throws {
        guard let saved = try load(dealID: attempt.dealID, ownerID: ownerID) else { return }
        guard saved == attempt else { throw StripeLiveCheckoutAttemptStoreError.invalidSavedAttempt }
        let status = SecItemDelete(query(dealID: attempt.dealID, ownerID: ownerID) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw StripeLiveCheckoutAttemptStoreError.unavailable(status)
        }
    }
}

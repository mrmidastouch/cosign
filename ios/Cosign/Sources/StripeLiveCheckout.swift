import SwiftUI

enum StripeLiveCheckoutAvailability {
    static var isEnabled: Bool {
        isEnabled(info: Bundle.main.infoDictionary ?? [:])
    }

    static func isEnabled(info: [String: Any]) -> Bool {
        let flag = info["COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT"]
        return (flag as? String == "YES" || flag as? Bool == true)
            && info["CFBundleIdentifier"] as? String == "com.join-cosign.ios"
            && NativeWorkspaceAvailability.productionEnabled(info: info, backendConfigured: true)
    }
}

struct StripeLiveCheckoutScope: Equatable, Hashable {
    let dealID: UUID
    let ownerID: UUID
    let sessionID: UUID

    func matches(_ identity: EmailRecoverySessionPolicy.Identity?) -> Bool {
        identity?.ownerID == ownerID && identity?.sessionID == sessionID
    }
}

struct StripeLiveCheckoutTarget: Equatable {
    let obligationID: UUID
    let contractVersion: Int
    let paymentVersion: Int
    let amountMinor: Int64
    let currencyCode: String
    let installmentSequence: Int
    let installmentCount: Int

    init?(preflight: DealPaymentPreflight, cycle: DealPaymentCycle) {
        guard let obligationID = preflight.obligation_id, let contractVersion = preflight.contract_version,
              let paymentVersion = preflight.payment_version, let amountMinor = preflight.amount_minor,
              let currencyCode = preflight.currency_code,
              DealPaymentCycleObligationPolicy.matches(cycle, preflight: preflight),
              cycle.cycle_state == .paymentDue, cycle.amount_minor == amountMinor, cycle.currency_code == currencyCode,
              preflight.funding_status == .notReceived, preflight.submission_status == .notReported
        else { return nil }
        self.obligationID = obligationID
        self.contractVersion = contractVersion
        self.paymentVersion = paymentVersion
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.installmentSequence = cycle.installment_sequence
        self.installmentCount = cycle.installment_count
    }

    func matches(_ current: DealPaymentPreflight, dealID: UUID) -> Bool {
        current.deal_id == dealID && current.obligation_id == obligationID
            && current.contract_version == contractVersion && current.payment_version == paymentVersion
            && current.amount_minor == amountMinor && current.currency_code == currencyCode
            && current.funding_status == .notReceived && current.submission_status == .notReported
    }
}

struct StripeLivePaymentQuote: Codable, Equatable {
    let ok: Bool
    let mode: String
    let obligation_id: UUID
    let payment_intent_id: String
    let quote_id: UUID
    let status: String
    let amount_minor: Int64
    let cosign_fee_minor: Int64
    let stripe_processing_fee_minor: Int64
    let brand_total_minor: Int64
    let fee_schedule_reference: String
    let currency_code: String

    var isValid: Bool {
        ok && mode == "live"
            && payment_intent_id.range(of: "^pi_[A-Za-z0-9]+$", options: .regularExpression) != nil
            && ["requires_payment_method", "requires_action"].contains(status)
            && currency_code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil
            && isValidBrandPaymentQuote(
                creatorAmountMinor: amount_minor,
                cosignFeeMinor: cosign_fee_minor,
                stripeProcessingFeeMinor: stripe_processing_fee_minor,
                brandTotalMinor: brand_total_minor,
                feeScheduleReference: fee_schedule_reference
            )
    }

    func matches(_ target: StripeLiveCheckoutTarget) -> Bool {
        isValid && obligation_id == target.obligationID
            && amount_minor == target.amountMinor && currency_code == target.currencyCode
    }

    func matchesReviewedQuote(_ reviewed: Self) -> Bool {
        isValid && reviewed.isValid && obligation_id == reviewed.obligation_id
            && quote_id == reviewed.quote_id && payment_intent_id == reviewed.payment_intent_id
            && amount_minor == reviewed.amount_minor && currency_code == reviewed.currency_code
            && cosign_fee_minor == reviewed.cosign_fee_minor
            && stripe_processing_fee_minor == reviewed.stripe_processing_fee_minor
            && brand_total_minor == reviewed.brand_total_minor
            && fee_schedule_reference == reviewed.fee_schedule_reference
    }
}

/// Kept in memory just long enough to display the Stripe sheet.
struct StripeLivePaymentCollectionSession: Decodable {
    let quote: StripeLivePaymentQuote
    let client_secret: String
    let publishable_key: String

    var payment_intent_id: String { quote.payment_intent_id }

    var isValid: Bool {
        quote.isValid
            && publishable_key.range(of: "^pk_live_[A-Za-z0-9]+$", options: .regularExpression) != nil
            && client_secret.range(
                of: "^\(payment_intent_id)_secret_[A-Za-z0-9_]+$", options: .regularExpression
            ) != nil
    }

    private enum CodingKeys: String, CodingKey { case client_secret, publishable_key }

    init(from decoder: Decoder) throws {
        quote = try StripeLivePaymentQuote(from: decoder)
        let credentials = try decoder.container(keyedBy: CodingKeys.self)
        client_secret = try credentials.decode(String.self, forKey: .client_secret)
        publishable_key = try credentials.decode(String.self, forKey: .publishable_key)
    }
}

/// This receipt lookup uses the quote that was reviewed before the sheet.
/// Payment credentials and Auth tokens are excluded.
struct StripeLiveCheckoutAttempt: Codable, Equatable {
    let dealID: UUID
    let contractVersion: Int
    let quote: StripeLivePaymentQuote

    var obligationID: UUID { quote.obligation_id }
    var quoteID: UUID { quote.quote_id }
    var paymentIntentID: String { quote.payment_intent_id }
    var isValid: Bool { contractVersion > 0 && quote.isValid }

    func matches(_ target: StripeLiveCheckoutTarget, dealID: UUID) -> Bool {
        isValid && self.dealID == dealID
            && contractVersion == target.contractVersion && quote.matches(target)
    }
}

enum StripeLiveCheckoutStatus: String, Decodable {
    case unverified
    case captured
    case cleared
    case reversed
    case closed

    var message: String {
        switch self {
        case .unverified: "Cosign is waiting for Stripe to verify the payment. Check its status before trying again."
        case .captured: "Payment received. Stripe is clearing the funds."
        case .cleared: "Stripe confirmed that the funds cleared."
        case .reversed: "Stripe confirmed that the payment was returned."
        case .closed: "This checkout is closed. Review the deal’s payment status."
        }
    }
}

enum StripeLiveCheckoutError: Error {
    case verificationRequired
    case spendingAccessRequired
    case reviewChanged
    case unavailable
    case reconciliationRequired
}

struct StripeLiveCheckoutView: View {
    let scope: StripeLiveCheckoutScope
    let target: StripeLiveCheckoutTarget?
    let onVerificationRequired: @MainActor () -> Void
    let onPaymentStatusChanged: @MainActor () async -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    private struct Operation: Equatable {
        let id = UUID()
        let isReviewAction: Bool
    }

    @State private var operation: Operation?
    @State private var loaded = false
    @State private var storageUnavailable = false
    @State private var feedback: String?
    @State private var outstanding: StripeLiveCheckoutAttempt?
    @State private var outstandingStatus: StripeLiveCheckoutStatus?
    @State private var reviewedQuote: StripeLivePaymentQuote?
    @State private var sheetSession: StripeLivePaymentCollectionSession?
    @State private var sheetID: UUID?
    @State private var isPresenting = false

    private var active: Bool {
        StripeLiveCheckoutAvailability.isEnabled && scope.matches(EmailAuthService.activeRecoveryIdentity)
    }

    private var resumeAvailable: Bool {
        guard let target else { return false }
        if let outstanding {
            return outstandingStatus == .unverified && outstanding.matches(target, dealID: scope.dealID)
        }
        return true
    }

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let reviewedQuote, !isPresenting {
                paymentReview(reviewedQuote)
            } else if loaded, !storageUnavailable, resumeAvailable, !isPresenting {
                Button(outstanding == nil ? "Review card payment" : "Review saved payment") {
                    Task { await openReview() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(operation != nil || !active || scenePhase != .active)
                .accessibilityIdentifier("deal.payment.live.review")
            }
            if (outstanding != nil || storageUnavailable), !isPresenting {
                Button("Check payment status") { Task { await restore() } }
                    .buttonStyle(.bordered)
                    .disabled(operation != nil || !active || scenePhase != .active)
                    .accessibilityIdentifier("deal.payment.live.check")
            }
            if operation != nil { ProgressView().controlSize(.small) }
            if let feedback {
                Text(feedback)
                    .font(.footnote)
                    .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("deal.payment.live.status")
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .tint(CosignTheme.selectionAccent(isDark: dark))
        .overlay {
            if let sheetID, let sheetSession {
                StripeLivePaymentSheetAdapter(
                    session: sheetSession,
                    isPresented: Binding(
                        get: { self.sheetID == sheetID && isPresenting },
                        set: { if self.sheetID == sheetID { isPresenting = $0 } }
                    ),
                    onCompletion: { finishSheet($0, id: sheetID) }
                )
                .id(sheetID)
            }
        }
        .task(id: scope) { await restore() }
        .onChange(of: target) { _, _ in
            if operation?.isReviewAction == true { operation = nil }
            if sheetID == nil { reviewedQuote = nil }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background && sheetID == nil {
                if operation?.isReviewAction == true { operation = nil }
                reviewedQuote = nil
            } else if phase == .active, sheetID == nil && (outstanding != nil || !loaded) {
                Task { await restore() }
            }
        }
        .onDisappear {
            operation = nil
            clearSheet()
        }
    }

    private func paymentReview(_ quote: StripeLivePaymentQuote) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if let target, target.installmentCount > 1 {
                Text("Payment \(target.installmentSequence) of \(target.installmentCount)")
                    .font(.footnote.weight(.semibold))
            }
            amountRow("Creator payment", quote.amount_minor, currency: quote.currency_code)
            amountRow("Cosign fee", quote.cosign_fee_minor, currency: quote.currency_code)
            amountRow("Card processing", quote.stripe_processing_fee_minor, currency: quote.currency_code)
            amountRow("Total", quote.brand_total_minor, currency: quote.currency_code)
                .fontWeight(.semibold)
            Button("Continue to card payment") { Task { await continueCheckout() } }
                .buttonStyle(.borderedProminent)
                .disabled(operation != nil || !active || scenePhase != .active)
                .accessibilityIdentifier("deal.payment.live.continue")
            Button("Cancel review") { reviewedQuote = nil }
                .buttonStyle(.bordered)
                .disabled(operation != nil)
        }
    }

    private func amountRow(_ title: String, _ minor: Int64, currency: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Text(DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency))
            }
        }
        .font(.footnote)
        .accessibilityElement(children: .combine)
    }

    private func canApply(_ request: Operation) -> Bool {
        !Task.isCancelled && active && operation == request && scenePhase == .active
    }

    @MainActor
    private func openReview() async {
        guard operation == nil, active, scenePhase == .active, resumeAvailable, let target else { return }
        let request = Operation(isReviewAction: true)
        operation = request
        defer { if operation == request { operation = nil } }
        feedback = nil
        do {
            if let outstanding {
                guard outstanding.matches(target, dealID: scope.dealID) else { return }
                reviewedQuote = outstanding.quote
                return
            }
            let quote = try await DealPaymentsService.prepareStripeLiveCheckout(scope: scope, target: target)
            guard canApply(request) else { return }
            reviewedQuote = quote
        } catch {
            guard canApply(request) else { return }
            handle(error)
        }
    }

    @MainActor
    private func continueCheckout() async {
        guard operation == nil, active, scenePhase == .active,
              let target, let quote = reviewedQuote, quote.matches(target), resumeAvailable else { return }
        let attempt = StripeLiveCheckoutAttempt(dealID: scope.dealID, contractVersion: target.contractVersion, quote: quote)
        guard outstanding == nil || outstanding == attempt else { return }
        let request = Operation(isReviewAction: true)
        operation = request
        defer { if operation == request { operation = nil } }
        feedback = nil
        do {
            let session = try await DealPaymentsService.collectStripeLiveCheckout(
                scope: scope, target: target, reviewed: quote
            )
            guard canApply(request) else { return }
            let status = try await DealPaymentsService.stripeLiveCheckoutStatus(attempt, scope: scope)
            guard canApply(request) else { return }
            guard status == .unverified else {
                reviewedQuote = nil
                try await showStatus(status, attempt: attempt, request: request)
                return
            }
            try StripeLiveCheckoutAttemptStore.save(attempt, ownerID: scope.ownerID)
            outstanding = attempt
            outstandingStatus = status
            reviewedQuote = nil
            sheetSession = session
            sheetID = UUID()
            isPresenting = true
        } catch {
            guard canApply(request) else { return }
            reviewedQuote = nil
            handle(error)
        }
    }

    @MainActor
    private func finishSheet(_ result: PaymentCollectionSheetOutcome, id: UUID) {
        guard active, sheetID == id else { return }
        clearSheet()
        feedback = switch result {
        case .completed: "Checking Stripe’s confirmation."
        case .cancelled: "Card checkout was closed. Check the saved payment to see its status."
        case .failed: "Cosign couldn’t confirm the card checkout. Check the saved payment."
        }
        Task { await restore(poll: result == .completed) }
    }

    private func clearSheet() {
        isPresenting = false
        sheetSession = nil
        sheetID = nil
        reviewedQuote = nil
    }

    @MainActor
    private func restore(poll: Bool = false) async {
        guard operation == nil, active, scenePhase == .active, sheetID == nil else { return }
        let request = Operation(isReviewAction: false)
        operation = request
        defer { if operation == request { operation = nil } }
        loaded = true
        do {
            outstanding = try StripeLiveCheckoutAttemptStore.load(dealID: scope.dealID, ownerID: scope.ownerID)
            storageUnavailable = false
        } catch {
            outstanding = nil
            storageUnavailable = true
            feedback = "Cosign couldn’t read the saved payment. Check its status before starting another checkout."
            return
        }
        outstandingStatus = nil
        guard let outstanding else { return }
        reviewedQuote = nil
        do {
            for delay in poll ? [0, 1, 2, 4] : [0] {
                if delay > 0 { try await Task.sleep(for: .seconds(delay)) }
                guard canApply(request) else { return }
                let status = try await DealPaymentsService.stripeLiveCheckoutStatus(outstanding, scope: scope)
                guard canApply(request) else { return }
                try await showStatus(status, attempt: outstanding, request: request)
                if status != .unverified { return }
            }
        } catch {
            guard canApply(request) else { return }
            feedback = "Cosign couldn’t verify the saved payment. Check its status before starting another checkout."
        }
    }

    @MainActor
    private func showStatus(
        _ status: StripeLiveCheckoutStatus, attempt: StripeLiveCheckoutAttempt, request: Operation
    ) async throws {
        guard canApply(request) else { return }
        feedback = status.message
        outstandingStatus = status
        if status != .unverified {
            if outstanding == attempt {
                try StripeLiveCheckoutAttemptStore.clear(attempt, ownerID: scope.ownerID)
                outstanding = nil
            }
            await onPaymentStatusChanged()
        }
    }

    private func handle(_ error: Error) {
        switch error {
        case StripeLiveCheckoutError.verificationRequired:
            feedback = "Complete Brand business verification before paying."
            onVerificationRequired()
        case StripeLiveCheckoutError.spendingAccessRequired:
            feedback = "Your campaign role does not have permission to make this payment."
        case StripeLiveCheckoutError.reviewChanged:
            feedback = "The payment changed. Refresh its status and review the current amount."
        case StripeLiveCheckoutError.reconciliationRequired:
            feedback = "This payment needs review. Check its status before trying again."
        default:
            feedback = "Card checkout is unavailable. Check payment status before trying again."
        }
    }
}

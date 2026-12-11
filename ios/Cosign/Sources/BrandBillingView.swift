import SwiftUI
import Supabase
import Security

enum BrandBillingAvailability {
    static var previewReady: Bool {
        !CosignBackend.isProduction && flag("COSIGN_ENABLE_BRAND_BILLING_PREVIEW")
            && flag("COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }

    static var verificationStatusReady: Bool {
        CosignBackend.deskEnabled(previewFlag: "COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }

    static var billingSurface: BrandBillingSurface? {
        if CosignBackend.brandBillingRecordsEnabled { return .paymentRecords }
        if previewReady { return .billingPreview }
        return nil
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}

enum BrandBillingSurface {
    case billingPreview
    case paymentRecords
    case verificationStatus
    case verificationPreview

    var verificationOnly: Bool { self == .verificationStatus || self == .verificationPreview }
    var supportsSandboxIntake: Bool { self == .billingPreview || self == .verificationPreview }
    var supportsLiveIntake: Bool { self == .paymentRecords || self == .verificationStatus }
    var title: String { verificationOnly ? "Business verification" : "Billing" }
}

struct BrandBillingScope: Hashable, Identifiable {
    let workspaceID: UUID
    let ownerID: UUID
    let sessionID: UUID?
    var id: Self { self }

    init(workspaceID: UUID, ownerID: UUID, sessionID: UUID? = nil) {
        self.workspaceID = workspaceID
        self.ownerID = ownerID
        self.sessionID = sessionID
    }

    func accepts(
        requestID: UUID, activeRequestID: UUID?, activeScope: Self?, isCancelled: Bool
    ) -> Bool {
        !isCancelled && requestID == activeRequestID && self == activeScope
    }
}

@MainActor
private enum BrandBusinessVerificationAttemptStore {
    enum StorageError: Error { case unavailable }

    static func loadOrCreate(for scope: BrandBillingScope) throws -> UUID {
        if let saved = try load(for: scope) { return saved }
        let requestID = UUID()
        var item = query(for: scope)
        item[kSecValueData as String] = Data(requestID.uuidString.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem, let saved = try load(for: scope) { return saved }
        guard status == errSecSuccess else { throw StorageError.unavailable }
        return requestID
    }

    static func complete(_ requestID: UUID, for scope: BrandBillingScope) throws -> Bool {
        guard try load(for: scope) == requestID else { return false }
        let status = SecItemDelete(query(for: scope) as CFDictionary)
        guard status == errSecSuccess else { throw StorageError.unavailable }
        return true
    }

    private static func load(for scope: BrandBillingScope) throws -> UUID? {
        var request = query(for: scope)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = String(data: data, encoding: .utf8),
              let requestID = UUID(uuidString: value) else { throw StorageError.unavailable }
        return requestID
    }

    private static func query(for scope: BrandBillingScope) -> [String: Any] {
        let service = scope.sessionID == nil
            ? "com.cosign.staging-brand-verification-attempt"
            : "com.cosign.production-brand-verification-attempt"
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: "\(scope.ownerID.uuidString):\(scope.workspaceID.uuidString)"]
    }
}

enum BrandBusinessVerificationRefreshPolicy {
    static let intervalNanoseconds: UInt64 = 15_000_000_000

    static func shouldPoll(status: String?) -> Bool {
        status == "pending" || status == "under_review"
    }

    static func canResume(status: String?, serverAllowsStart: Bool) -> Bool {
        guard serverAllowsStart else { return false }
        return status == "not_started" || status == "pending"
            || status == "action_required" || status == "rejected"
    }
}

struct BrandBillingView: View {
    let workspaceID: UUID
    let expectedOwnerID: UUID?
    let surface: BrandBillingSurface
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var supportPresented = false
    @State private var obligationSummary: [BrandPaymentObligationSummary]?
    @State private var businessVerification: BrandBusinessVerificationStatus?
    @State private var summaryState: SummaryLoadState = .loading
    @State private var businessVerificationState: SummaryLoadState = .loading
    @State private var loadedScope: BrandBillingScope?
    @State private var observedOwnerID: UUID?
    @State private var isVisible = false
    @State private var summaryReadID: UUID?
    @State private var verificationReadID: UUID?
    @State private var verificationStartID: UUID?
    @State private var businessVerificationActionMessage: String?

    private enum SummaryLoadState: Equatable {
        case loading
        case ready
        case failed
    }

    init(workspaceID: UUID, expectedOwnerID: UUID?, surface: BrandBillingSurface = .billingPreview) {
        self.workspaceID = workspaceID
        self.expectedOwnerID = expectedOwnerID
        self.surface = surface
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }

    private var billingScope: BrandBillingScope? {
        guard isVisible, let expectedOwnerID, expectedOwnerID == observedOwnerID,
              (try? CosignBackend.client.auth.currentSession?.user.id) == expectedOwnerID else { return nil }
        if CosignBackend.isProduction {
            guard let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == expectedOwnerID,
                  let sessionID = identity.sessionID else { return nil }
            return BrandBillingScope(workspaceID: workspaceID, ownerID: expectedOwnerID, sessionID: sessionID)
        }
        return BrandBillingScope(workspaceID: workspaceID, ownerID: expectedOwnerID)
    }

    private var foregroundScope: BrandBillingScope? {
        scenePhase == .active ? billingScope : nil
    }

    private var pendingReviewScope: BrandBillingScope? {
        guard let scope = foregroundScope, loadedScope == scope,
              BrandBusinessVerificationRefreshPolicy.shouldPoll(status: businessVerification?.status)
        else { return nil }
        return scope
    }

    private var startingBusinessVerification: Bool { verificationStartID != nil }

    private var verificationActionTitle: String {
        switch businessVerification?.status {
        case "not_started": "Verify business"
        case "rejected": "Try verification again"
        default: "Continue verification"
        }
    }

    private func visibleState(_ state: SummaryLoadState) -> SummaryLoadState {
        guard let scope = billingScope else { return .failed }
        return loadedScope == scope ? state : .loading
    }

    private var stagingTestCheckoutEnabled: Bool {
        DealPaymentsService.stripeTestPaymentCollectionPreviewEnabled
    }

    private var stagingTestCheckoutDetail: String {
        if stagingTestCheckoutEnabled {
            return "Stripe Test checkout is available only from an eligible signed deal after required verification. It can’t charge a live card or move live funds."
        }
        return "Test checkout is off for this build. When enabled, it is available only from an eligible signed deal using Stripe Test mode. Live payments remain off."
    }

    var body: some View {
        switch surface {
        case .billingPreview where BrandBillingAvailability.previewReady,
             .verificationPreview where BrandBillingAvailability.previewReady,
             .paymentRecords where CosignBackend.brandBillingRecordsEnabled,
             .verificationStatus where BrandBillingAvailability.verificationStatusReady:
            billingContent
        default:
            ContentUnavailableView("\(surface.title) unavailable", systemImage: "creditcard")
        }
    }

    private var billingContent: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        closeButton
                        Spacer()
                        if !dynamicTypeSize.isAccessibilitySize { wordmark }
                    }
                    if dynamicTypeSize.isAccessibilitySize { wordmark.padding(.top, 7) }
                    CosignWorkspacePageHeading(title: surface.title, detail: nil, isDark: dark)
                        .padding(.top, 20).padding(.bottom, 18)
                    switch surface {
                    case .billingPreview:
                        billingOverview
                    case .paymentRecords:
                        businessVerificationSection
                        obligationSummarySection.padding(.top, 16)
                    case .verificationStatus, .verificationPreview:
                        businessVerificationSection
                    }

                    contactSupportAction.padding(.top, 10)
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, dynamicTypeSize.isAccessibilitySize ? 12 : 16)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .refreshable {
                if let scope = foregroundScope { await reloadBillingStatus(scope: scope) }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            isVisible = true
            guard surface == .billingPreview, let expectedOwnerID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandBilling, expectedActorID: expectedOwnerID) }
        }
        .onDisappear {
            isVisible = false
            resetBillingStatus()
        }
        .task { await watchBillingOwner() }
        .task(id: foregroundScope) {
            if let scope = foregroundScope { await reloadBillingStatus(scope: scope) }
        }
        .task(id: pendingReviewScope) {
            if let scope = pendingReviewScope { await watchPendingReview(scope: scope) }
        }
        .task(id: verificationStartID) {
            guard let requestID = verificationStartID else { return }
            await startBusinessVerification(requestID: requestID)
        }
        .sheet(isPresented: $supportPresented) {
            NavigationStack {
                SupportTicketsView(appearance: .system)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { supportPresented = false }
                                .frame(minHeight: 44)
                        }
                    }
            }
            .presentationDetents([.large])
        }
    }

    @ViewBuilder private var contactSupportAction: some View {
        Button { supportPresented = true } label: {
            supportActionLabel(
                title: "Contact support",
                icon: "questionmark.circle",
                trailingIcon: "chevron.right"
            )
        }
        .buttonStyle(.plain)
        .accessibilityHint("View Cosign’s in-app support status")
    }

    private var billingOverview: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Payment options")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(muted)
                .padding(.bottom, 3)

            billingStatusSection(
                title: "Live payments",
                status: "Off",
                detail: "Live card charges, transfers, and payouts remain disabled until acceptance and the Owner’s release call."
            )
            .padding(.vertical, 11)
            sectionDivider
            businessVerificationSection
                .padding(.vertical, 11)
            sectionDivider
            billingStatusSection(
                title: "Deal records",
                status: "Per deal",
                detail: "Open a deal’s Payment section to review its signed obligation and payment history. Older transfer reports remain unverified."
            )
            .padding(.vertical, 11)
            sectionDivider
            billingStatusSection(
                title: "Staging test checkout",
                status: stagingTestCheckoutEnabled ? "Available in Staging" : "Off for this build",
                detail: stagingTestCheckoutDetail
            )
            .padding(.vertical, 11)
            sectionDivider
            billingStatusSection(
                title: "Plans",
                status: "Not offered",
                detail: "Cosign does not offer subscription plans."
            )
            .padding(.vertical, 11)
            sectionDivider

            VStack(alignment: .leading, spacing: 0) {
                Text("Payment records")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 5)
                billingRecordRow(
                    title: "Signed obligation",
                    detail: "Each signed contract sets a supported flat fee or installment schedule. Commission terms may be recorded in the agreement, but Cosign doesn’t calculate or pay commissions.",
                    identifier: "billing.payment.obligation"
                )
                .padding(.vertical, 9)
                sectionDivider
                billingRecordRow(
                    title: "Historical transfer reports",
                    detail: "Older reports are kept for the deal record. They don’t confirm receipt and can’t be newly submitted.",
                    identifier: "billing.payment.brand-report"
                )
                .padding(.vertical, 9)
                sectionDivider
                billingRecordRow(
                    title: "Payment history",
                    detail: "The deal’s Creator and Brand workspace owner can view event labels and timestamps.",
                    identifier: "billing.payment.history"
                )
                .padding(.vertical, 9)
                sectionDivider
                billingRecordRow(
                    title: "Provider-confirmed receipt",
                    detail: "A payment provider must confirm that the Creator received the funds.",
                    identifier: "billing.payment.verified-receipt"
                )
                .padding(.vertical, 9)
            }
            .padding(.top, 12)

            obligationSummarySection
                .padding(.top, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var obligationSummarySection: some View {
        let summaryState = visibleState(self.summaryState)
        return VStack(alignment: .leading, spacing: 10) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 4) {
                        obligationSectionTitle
                        if summaryState == .failed { obligationRetryButton }
                    }
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        obligationSectionTitle
                        Spacer(minLength: 8)
                        if summaryState == .failed { obligationRetryButton }
                    }
                }
            }

            Text("Signed amounts without confirmed receipt, plus any funds reported returned.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            switch summaryState {
            case .loading:
                HStack(spacing: 9) {
                    ProgressView().controlSize(.small)
                    Text("Loading workspace totals…")
                        .font(.footnote)
                        .foregroundStyle(muted)
                }
                .accessibilityIdentifier("billing.obligations.loading")
            case .failed:
                Text(surface == .billingPreview
                     ? "Workspace totals aren’t available right now. Individual deal records remain available."
                     : "Workspace totals couldn’t load. Try again or check your workspace permissions.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("billing.obligations.error")
            case .ready:
                if let obligationSummary, obligationSummary.isEmpty {
                    Text("No signed obligations are currently awaiting receipt confirmation.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("billing.obligations.empty")
                } else {
                    ForEach(obligationSummary ?? []) { row in
                        obligationSummaryRow(row)
                        sectionDivider
                    }
                }
            }

            Text(surface == .billingPreview
                 ? "This overview is read-only. Live payment collection and payouts remain off. Staging Test checkout may be available from an eligible signed deal; don’t arrange payment outside Cosign."
                 : "This overview shows recorded obligations and returns. Payment collection and payouts are unavailable here.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .padding(.top, 12)
        .overlay(alignment: .top) { sectionDivider }
    }

    @ViewBuilder
    private var businessVerificationSection: some View {
        let sectionTitle = surface.verificationOnly ? "Status" : "Business verification"
        switch visibleState(businessVerificationState) {
        case .loading:
            billingStatusSection(
                title: sectionTitle,
                status: "Checking",
                detail: "Checking the provider-confirmed workspace status."
            )
        case .failed:
            VStack(alignment: .leading, spacing: 9) {
                billingStatusHeading(sectionTitle, status: "Unavailable")
                Text("The verification status couldn’t be confirmed. Brand payments remain unavailable.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let scope = foregroundScope {
                    Button("Retry status check") {
                        Task { await loadBusinessVerificationStatus(scope: scope) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityHint("Check the provider-confirmed business verification status again")
                    .accessibilityIdentifier("billing.business-verification.retry")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .ready:
            VStack(alignment: .leading, spacing: 9) {
                if let businessVerification {
                    switch businessVerification.status {
                    case "verified":
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Verified",
                            detail: "The payment provider has confirmed this Brand workspace."
                        )
                    case "pending":
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Pending",
                            detail: "Verification has started. Complete the provider steps and check your status here."
                        )
                    case "action_required":
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Action required",
                            detail: "The provider needs more information before this Brand can pay."
                        )
                    case "under_review":
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Under review",
                            detail: "Payment remains unavailable while the provider reviews the business."
                        )
                    case "rejected":
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Not verified",
                            detail: "The provider couldn’t verify this business. Contact support for help."
                        )
                    default:
                        billingStatusSection(
                            title: sectionTitle,
                            status: "Not started",
                            detail: "Provider verification is required before a Brand can pay for a campaign."
                        )
                    }
                } else {
                    billingStatusSection(
                        title: sectionTitle,
                        status: "Not started",
                        detail: "Provider verification is required before a Brand can pay for a campaign."
                    )
                }

                if shouldOfferBusinessVerification {
                    Button {
                        guard verificationStartID == nil else { return }
                        verificationStartID = UUID()
                    } label: {
                        HStack(spacing: 8) {
                            if startingBusinessVerification { ProgressView().tint(dark ? .white : CosignTheme.appearanceAccent) }
                            Text(verificationActionTitle)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        .frame(minHeight: 44)
                    }
                    .disabled(startingBusinessVerification || verificationReadID != nil)
                    .accessibilityIdentifier("billing.business-verification.start")
                }

                if let scope = foregroundScope,
                   surface != .billingPreview ||
                   ["pending", "under_review", "action_required"].contains(businessVerification?.status ?? "") {
                    Button(verificationReadID == nil ? "Check status" : "Checking status…") {
                        Task { await loadBusinessVerificationStatus(scope: scope) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                    .frame(minHeight: 44, alignment: .leading)
                    .disabled(verificationReadID != nil || startingBusinessVerification)
                    .accessibilityIdentifier("billing.business-verification.check-status")
                }

                if let businessVerificationActionMessage {
                    Text(businessVerificationActionMessage)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("billing.business-verification.message")
                }
            }
        }
    }

    private var obligationSectionTitle: some View {
        Text("Workspace obligations")
            .font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var obligationRetryButton: some View {
        Button("Retry") {
            if let scope = foregroundScope { Task { await loadObligationSummary(scope: scope) } }
        }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
            .frame(
                minWidth: 44,
                maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : nil,
                minHeight: 44,
                alignment: .leading
            )
            .contentShape(Rectangle())
            .accessibilityIdentifier("billing.obligations.retry")
    }

    private var shouldOfferBusinessVerification: Bool {
        let sandboxAvailable = surface.supportsSandboxIntake && BrandBillingAvailability.previewReady
            && DealPaymentsService.brandBusinessVerificationPreviewEnabled
        let liveAvailable = surface.supportsLiveIntake && BrandBillingAvailability.verificationStatusReady
            && DealPaymentsService.brandBusinessVerificationLiveEnabled
        guard let scope = foregroundScope, loadedScope == scope, businessVerificationState == .ready,
              scope.sessionID == nil ? sandboxAvailable : liveAvailable else { return false }
        return BrandBusinessVerificationRefreshPolicy.canResume(
            status: businessVerification?.status,
            serverAllowsStart: businessVerification?.can_start == true
        )
    }

    @MainActor
    private func startBusinessVerification(requestID: UUID) async {
        defer {
            if verificationStartID == requestID { verificationStartID = nil }
        }
        guard verificationStartID == requestID, shouldOfferBusinessVerification,
              verificationReadID == nil, let scope = foregroundScope else { return }
        businessVerificationActionMessage = nil

        let providerRequestID: UUID
        do {
            providerRequestID = try BrandBusinessVerificationAttemptStore.loadOrCreate(for: scope)
        } catch {
            businessVerificationActionMessage = "The verification request couldn’t be saved. Try again."
            return
        }
        do {
            let receipt = try await DealPaymentsService.startBrandBusinessVerification(
                workspaceID: scope.workspaceID,
                expectedOwnerID: scope.ownerID,
                requestID: providerRequestID
            )
            guard acceptsVerificationStart(requestID, scope: scope), foregroundScope == scope else { return }
            // A later tap must request a fresh one-time link after this handoff.
            guard try BrandBusinessVerificationAttemptStore.complete(providerRequestID, for: scope) else { return }
            let linkDeclined: Bool
            if let hostedURL = receipt.hostedURL {
                let opened: Bool = await withCheckedContinuation { continuation in
                    openURL(hostedURL) { accepted in
                        continuation.resume(returning: accepted)
                    }
                }
                linkDeclined = !opened
            } else {
                linkDeclined = false
            }
            guard acceptsVerificationStart(requestID, scope: scope) else { return }
            await loadBusinessVerificationStatus(scope: scope)
            guard acceptsVerificationStart(requestID, scope: scope) else { return }
            if linkDeclined && businessVerification?.status != "verified" {
                businessVerificationActionMessage = "The verification link couldn’t be opened. Check your status or try again."
            }
        } catch is BrandBusinessVerificationAttemptStore.StorageError {
            guard acceptsVerificationStart(requestID, scope: scope) else { return }
            businessVerificationActionMessage = "The verification request couldn’t be saved. Try again."
        } catch {
            guard acceptsVerificationStart(requestID, scope: scope) else { return }
            let serviceError = error as? DealPaymentsServiceError
            switch serviceError {
            case .brandWorkspaceOwnerRequired:
                businessVerificationActionMessage = "Only a Brand workspace owner can start verification."
            case .businessVerificationNotConfigured:
                businessVerificationActionMessage = "Verification setup is still being finished. Payments remain unavailable until it’s ready."
            case .businessVerificationUnavailable:
                businessVerificationActionMessage = "Business verification isn’t available in this build."
            case .businessVerificationRejected, .businessVerificationAttemptSuperseded,
                 .businessVerificationRestartRequired:
                do {
                    _ = try BrandBusinessVerificationAttemptStore.complete(providerRequestID, for: scope)
                } catch {
                    businessVerificationActionMessage = "The verification request couldn’t be saved. Try again."
                    return
                }
                await loadBusinessVerificationStatus(scope: scope)
                guard acceptsVerificationStart(requestID, scope: scope) else { return }
                if serviceError == .businessVerificationRejected,
                   businessVerification?.status != "rejected", businessVerification?.status != "verified" {
                    businessVerificationActionMessage = "The provider couldn’t verify this business. Contact support for help."
                } else if serviceError != .businessVerificationRejected,
                          BrandBusinessVerificationRefreshPolicy.canResume(
                            status: businessVerification?.status,
                            serverAllowsStart: businessVerification?.can_start == true
                          ) {
                    businessVerificationActionMessage = "This verification link is no longer available. Try again for a new link."
                }
            default:
                await loadBusinessVerificationStatus(scope: scope)
                guard acceptsVerificationStart(requestID, scope: scope) else { return }
                if businessVerification?.status != "verified" && businessVerification?.status != "under_review" {
                    businessVerificationActionMessage = "The verification link couldn’t be confirmed. Check your status or try again."
                }
            }
        }
    }

    private func acceptsVerificationStart(_ requestID: UUID, scope: BrandBillingScope) -> Bool {
        loadedScope == scope && scope.accepts(
            requestID: requestID, activeRequestID: verificationStartID,
            activeScope: billingScope, isCancelled: Task.isCancelled
        )
    }

    private func obligationSummaryRow(_ row: BrandPaymentObligationSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(row.currency_code)
                .font(.caption.weight(.semibold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
            obligationAmountLine(
                "Awaiting receipt",
                amount: formatMinorAmount(
                    row.awaiting_receipt_amount_minor,
                    currencyCode: row.currency_code
                )
            )
            Text("\(row.awaiting_receipt_count) \(row.awaiting_receipt_count == 1 ? "obligation" : "obligations")")
                .font(.caption)
                .foregroundStyle(muted)
            if row.returned_count > 0 {
                obligationAmountLine(
                    "Returned to Brand · \(row.returned_count)",
                    amount: formatMinorAmount(
                        row.returned_amount_minor,
                        currencyCode: row.currency_code
                    )
                )
            }
        }
        .padding(.vertical, 9)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("billing.obligations.\(row.currency_code.lowercased())")
    }

    private func obligationAmountLine(_ title: String, amount: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(amount)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .font(.subheadline)
                        .foregroundStyle(ink)
                    Spacer(minLength: 8)
                    Text(amount)
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(ink)
                }
            }
        }
    }

    private func formatMinorAmount(_ minorUnits: String, currencyCode: String) -> String {
        let digits = DealPaymentCurrencyPresentation.fractionDigits(currencyCode: currencyCode) ?? 2
        let exponent = Int16(-digits)
        let minorValue = NSDecimalNumber(string: minorUnits)
        if minorValue != .notANumber {
            let amount = minorValue.multiplying(byPowerOf10: exponent)
            let formatter = NumberFormatter()
            formatter.numberStyle = .currencyISOCode
            formatter.currencyCode = currencyCode
            formatter.maximumFractionDigits = digits
            formatter.minimumFractionDigits = digits
            if let formatted = formatter.string(from: amount) { return formatted }
        }

        let padded = String(repeating: "0", count: max(0, digits + 1 - minorUnits.count)) + minorUnits
        guard digits > 0 else { return "\(currencyCode) \(padded)" }
        return "\(currencyCode) \(padded.dropLast(digits)).\(padded.suffix(digits))"
    }

    @MainActor
    private func resetBillingStatus() {
        loadedScope = nil
        obligationSummary = nil
        businessVerification = nil
        summaryState = .loading
        businessVerificationState = .loading
        summaryReadID = nil
        verificationReadID = nil
        verificationStartID = nil
        businessVerificationActionMessage = nil
    }

    @MainActor
    private func watchBillingOwner() async {
        guard let client = try? CosignBackend.client else { return }
        observedOwnerID = client.auth.currentSession?.user.id
        for await (_, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            guard session?.user.id != observedOwnerID else { continue }
            resetBillingStatus()
            observedOwnerID = session?.user.id
        }
    }

    @MainActor
    private func reloadBillingStatus(scope: BrandBillingScope) async {
        guard !Task.isCancelled, foregroundScope == scope else { return }
        if loadedScope != scope {
            resetBillingStatus()
            loadedScope = scope
        }
        if surface.verificationOnly {
            await loadBusinessVerificationStatus(scope: scope)
            return
        }
        async let summary: Void = loadObligationSummary(scope: scope)
        async let verification: Void = loadBusinessVerificationStatus(scope: scope)
        _ = await (summary, verification)
    }

    @MainActor
    private func loadObligationSummary(scope: BrandBillingScope) async {
        guard !Task.isCancelled, foregroundScope == scope, loadedScope == scope else { return }
        let request = UUID()
        summaryReadID = request
        summaryState = .loading
        do {
            let rows = try await DealPaymentsService.brandPaymentObligationSummary(
                workspaceID: scope.workspaceID,
                expectedOwnerID: scope.ownerID
            )
            guard scope.accepts(requestID: request, activeRequestID: summaryReadID,
                                activeScope: foregroundScope, isCancelled: Task.isCancelled) else { return }
            obligationSummary = rows
            summaryState = .ready
        } catch {
            guard scope.accepts(requestID: request, activeRequestID: summaryReadID,
                                activeScope: foregroundScope, isCancelled: Task.isCancelled) else { return }
            obligationSummary = nil
            summaryState = .failed
        }
    }

    @MainActor
    private func watchPendingReview(scope: BrandBillingScope) async {
        while !Task.isCancelled, pendingReviewScope == scope {
            do {
                try await Task.sleep(nanoseconds: BrandBusinessVerificationRefreshPolicy.intervalNanoseconds)
            } catch { return }
            guard pendingReviewScope == scope else { return }
            if verificationReadID == nil, verificationStartID == nil {
                await loadBusinessVerificationStatus(scope: scope)
            }
        }
    }

    @MainActor
    private func loadBusinessVerificationStatus(scope: BrandBillingScope) async {
        guard !Task.isCancelled, foregroundScope == scope, loadedScope == scope else { return }
        let request = UUID()
        verificationReadID = request
        defer {
            if verificationReadID == request { verificationReadID = nil }
        }
        if businessVerificationState != .ready {
            businessVerificationState = .loading
        }
        do {
            let status = try await DealPaymentsService.brandBusinessVerificationStatus(
                workspaceID: scope.workspaceID,
                expectedOwnerID: scope.ownerID
            )
            guard scope.accepts(requestID: request, activeRequestID: verificationReadID,
                                activeScope: foregroundScope, isCancelled: Task.isCancelled) else { return }
            if status.status != businessVerification?.status { businessVerificationActionMessage = nil }
            businessVerification = status
            businessVerificationState = .ready
        } catch {
            guard scope.accepts(requestID: request, activeRequestID: verificationReadID,
                                activeScope: foregroundScope, isCancelled: Task.isCancelled) else { return }
            businessVerificationState = .failed
        }
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func billingStatusSection(
        title: String,
        status: String,
        detail: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            billingStatusHeading(title, status: status)

            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func billingRecordRow(
        title: String,
        detail: String,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func billingStatusHeading(_ title: String, status: String) -> some View {
        let usesAccessibilityLayout = dynamicTypeSize.isAccessibilitySize

        if usesAccessibilityLayout {
            VStack(alignment: .leading, spacing: 7) {
                statusTitle(title)
                statusCapsule(status)
            }
        } else {
            HStack(spacing: 10) {
                statusTitle(title)
                Spacer(minLength: 8)
                statusCapsule(status)
            }
        }
    }

    private func statusTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.semibold))
            .foregroundStyle(ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func statusCapsule(_ status: String) -> some View {
        let capsule = Capsule()
        let accent = dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent

        return Text(status)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if dark {
                    if #available(iOS 26.0, *) {
                        capsule.glassEffect(.regular.tint(accent.opacity(0.14)), in: capsule)
                    } else {
                        capsule.fill(.ultraThinMaterial)
                            .overlay(capsule.fill(CosignTheme.darkSurface.opacity(0.58)))
                    }
                } else {
                    capsule.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay(capsule.strokeBorder(accent.opacity(dark ? 0.28 : 0.2), lineWidth: 0.8))
            .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)
            .accessibilityLabel(status)
    }

    private func supportActionLabel(title: String, icon: String, trailingIcon: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
        return HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .frame(width: 38, height: 38)
                .background(CosignTheme.selectionSurface(isDark: dark),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Spacer(minLength: 8)
            Image(systemName: trailingIcon)
                .font(.caption.weight(.bold))
                .foregroundStyle(muted)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .background {
            if dark {
                if #available(iOS 26.0, *) {
                    shape.glassEffect(.regular.interactive(), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(CosignTheme.darkSurface.opacity(0.78)))
                }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay(shape.strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1))
        .contentShape(shape)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Label("Close", systemImage: "xmark")
                .font(.subheadline.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(surface.verificationOnly ? "Close business verification" : "Close billing")
    }

    private var wordmark: some View {
        CosignWordmarkArtwork(isDark: dark, width: 104)
    }

}

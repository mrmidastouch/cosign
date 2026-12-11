import SwiftUI
import Supabase

enum DealContractLifecycleRealtimeRefreshPolicy {
    static let invalidationDebounceNanoseconds: UInt64 = 300_000_000
    static let reconnectGraceNanoseconds: UInt64 = 5_000_000_000

    static func shouldListen(isSceneActive: Bool, isCancelled: Bool) -> Bool {
        isSceneActive && !isCancelled
    }

    static func canRefresh(
        isSceneActive: Bool,
        isCancelled: Bool,
        isLoading: Bool,
        isBusy: Bool
    ) -> Bool {
        shouldListen(isSceneActive: isSceneActive, isCancelled: isCancelled) &&
            !isLoading && !isBusy
    }

    static func acceptsOwner(expectedOwnerID: UUID, currentOwnerID: UUID?) -> Bool {
        expectedOwnerID == currentOwnerID
    }

    static func shouldReplaceUnsubscribedChannel(
        hasSubscribed: Bool,
        isStillUnsubscribed: Bool,
        isSceneActive: Bool,
        isCancelled: Bool
    ) -> Bool {
        hasSubscribed && isStillUnsubscribed && isSceneActive && !isCancelled
    }
}

/// Read-only campaign fields copied into the deal when the Brand accepts the
/// application. Keeping this view shared makes the same pinned scope visible
/// to both parties without turning campaign fields into editable legal terms.
struct DealContractCampaignSnapshotView: View {
    private struct ExampleLink: Identifiable {
        let example: DealContractExample
        let url: URL
        var id: Int { example.id }
    }

    private struct ProductLink: Identifiable {
        let title: String
        let url: URL
        var id: String { title }
    }

    let terms: DealContractCommercialTerms
    let title: String
    let ink: Color
    let muted: Color
    let accent: Color
    @State private var shopImageURLs: [URL] = []
    @State private var shopImagesLoading = false
    @State private var shopImagesFailed = false

    private var shopImageLoadKey: String {
        let campaignID = terms.campaign_id?.uuidString ?? "unknown"
        let paths = (terms.shop_images ?? []).map { "\($0.position):\($0.storage_path)" }
            .joined(separator: "|")
        return "\(campaignID)|\(paths)"
    }

    private var rows: [(String, String)] {
        let category = terms.category_details
        var result: [(String, String)] = []
        append("Campaign brief", terms.brief, to: &result)
        append("Requirements", terms.requirements, to: &result)
        append("Usage rights", terms.rights_summary, to: &result)
        append("Account requirements", terms.account_requirements, to: &result)
        append("Product terms", terms.product_terms, to: &result)
        append("Reimbursement", terms.reimbursement_terms, to: &result)
        append("Product", category?.product_name, to: &result)
        append("Posting model", category?.posting_model, to: &result)
        append("Required platform", category?.required_platform, to: &result)
        append("Category usage terms", category?.usage_terms, to: &result)
        append("Creative scope", category?.creative_scope, to: &result)
        append("Creator account", creatorAccountSetupLabel(category?.creator_account_setup), to: &result)
        if let followers = category?.follower_minimum, followers >= 0 {
            result.append(("Minimum followers", NumberFormatter.localizedString(
                from: NSNumber(value: followers), number: .decimal
            )))
        }
        append("Minimum account age", accountAgeLabel(category?.account_age_minimum), to: &result)
        if let revisions = category?.revision_rounds {
            result.append(("Revision rounds", String(revisions)))
        }
        if let budget = category?.planned_ad_budget_minor,
           budget >= 0,
           let currency = category?.ad_budget_currency_code,
           let amount = Self.formatMinorAmount(budget, currencyCode: currency) {
            result.append(("Planned ad budget", amount))
        }
        return result
    }

    private var selectedAccounts: [DealContractSelectedAccount] {
        (terms.selected_accounts ?? []).filter { account in
            clean(account.platform) != nil || clean(account.display_handle) != nil
        }
    }

    private var examples: [ExampleLink] {
        (terms.examples ?? []).compactMap { example in
            guard let url = secureHTTPSURL(example.reference_url) else { return nil }
            return ExampleLink(example: example, url: url)
        }
    }

    private var productLinks: [ProductLink] {
        guard let category = terms.category_details else { return [] }
        let references: [(String, String?)] = [
            ("Shop product", category.shop_product_url),
            ("Product video", category.product_video_url)
        ]
        return references.compactMap { item in
            let (title, value) = item
            guard let url = secureHTTPSURL(value) else { return nil }
            return ProductLink(title: title, url: url)
        }
    }

    private var hasSnapshot: Bool {
        !rows.isEmpty || !selectedAccounts.isEmpty || !productLinks.isEmpty || !examples.isEmpty
            || !(terms.shop_images ?? []).isEmpty
            || (terms.examples ?? []).contains(where: { clean($0.note) != nil })
    }

    var body: some View {
        if hasSnapshot {
            VStack(alignment: .leading, spacing: 9) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)

                ForEach(rows.indices, id: \.self) { index in
                    snapshotRow(rows[index].0, value: rows[index].1)
                }

                shopImagesSection

                if !selectedAccounts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Selected social accounts")
                            .font(.caption)
                            .foregroundStyle(muted)
                        ForEach(selectedAccounts) { account in
                            Text(selectedAccountLabel(account))
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) { snapshotRule }
                }

                if !productLinks.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Product references")
                            .font(.caption)
                            .foregroundStyle(muted)
                        ForEach(productLinks) { item in
                            Link(destination: item.url) {
                                Label(item.title, systemImage: "arrow.up.right")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(accent)
                                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) { snapshotRule }
                }

                if !examples.isEmpty || (terms.examples ?? []).contains(where: { clean($0.note) != nil }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Campaign examples")
                            .font(.caption)
                            .foregroundStyle(muted)
                        ForEach(examples) { item in
                            let example = item.example
                            let url = item.url
                            Link(destination: url) {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "arrow.up.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(accent)
                                        .padding(.top, 2)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(clean(example.note) ?? (url.host ?? "Open campaign example"))
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(ink)
                                        if clean(example.note) != nil {
                                            Text(url.host ?? "External link")
                                                .font(.caption)
                                                .foregroundStyle(muted)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach((terms.examples ?? []).filter { clean($0.reference_url) == nil && clean($0.note) != nil }) { example in
                            Text(clean(example.note) ?? "")
                                .font(.subheadline)
                                .foregroundStyle(ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 5)
                    .overlay(alignment: .bottom) { snapshotRule }
                }
            }
            .padding(.top, 2)
            .accessibilityIdentifier("deal-contract-campaign-snapshot")
            .task(id: shopImageLoadKey) { await loadShopImages() }
        }
    }

    @ViewBuilder
    private var shopImagesSection: some View {
        if let images = terms.shop_images, !images.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                Text("Product images · \(images.count)")
                    .font(.caption)
                    .foregroundStyle(muted)

                if !shopImageURLs.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 9) {
                            ForEach(Array(shopImageURLs.enumerated()), id: \.offset) { index, url in
                                AsyncImage(url: url) { phase in
                                    switch phase {
                                    case .empty:
                                        imagePlaceholder(isLoading: true)
                                            .accessibilityLabel(
                                                "Loading campaign product image \(index + 1) of \(images.count)"
                                            )
                                    case .success(let image):
                                        image.resizable().scaledToFill()
                                            .accessibilityLabel(
                                                "Campaign product image \(index + 1) of \(images.count)"
                                            )
                                    case .failure:
                                        Button {
                                            Task { await loadShopImages() }
                                        } label: {
                                            imagePlaceholder(isLoading: false)
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel(
                                            "Retry loading campaign product image \(index + 1)"
                                        )
                                    @unknown default:
                                        imagePlaceholder(isLoading: false)
                                            .accessibilityLabel(
                                                "Campaign product image \(index + 1) unavailable"
                                            )
                                    }
                                }
                                .frame(width: 112, height: 112)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityIdentifier("deal-contract-campaign-image-\(index + 1)")
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .accessibilityIdentifier("deal-contract-campaign-images")
                    if shopImageURLs.count < images.count {
                        Text("Some campaign images could not be loaded.")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                } else if shopImagesLoading {
                    ProgressView("Loading product images…")
                        .font(.caption)
                        .tint(accent)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if shopImagesFailed {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Product images are unavailable right now.")
                            .font(.caption)
                            .foregroundStyle(muted)
                        Button("Try again") {
                            Task { await loadShopImages() }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                    }
                } else {
                    Text("These images are referenced from the original campaign listing.")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 5)
            .overlay(alignment: .bottom) { snapshotRule }
            .accessibilityElement(children: .contain)
        }
    }

    @ViewBuilder
    private func imagePlaceholder(isLoading: Bool) -> some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(muted.opacity(0.08))
            .overlay {
                if isLoading {
                    ProgressView().tint(accent)
                } else {
                    Image(systemName: "photo")
                        .foregroundStyle(muted)
                        .accessibilityHidden(true)
                }
            }
    }

    @MainActor
    private func loadShopImages() async {
        guard let images = terms.shop_images, !images.isEmpty,
              terms.campaign_id != nil else {
            shopImageURLs = []
            shopImagesLoading = false
            shopImagesFailed = false
            return
        }
        shopImagesLoading = true
        shopImagesFailed = false
        let urls = await DealContractCampaignSnapshotMediaService.shopImageURLs(
            images: images,
            campaignID: terms.campaign_id
        )
        guard !Task.isCancelled else { return }
        shopImageURLs = urls
        shopImagesLoading = false
        shopImagesFailed = urls.isEmpty
    }

    private func snapshotRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption).foregroundStyle(muted)
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { snapshotRule }
    }

    private var snapshotRule: some View {
        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.7)
    }

    private func append(_ label: String, _ value: String?, to rows: inout [(String, String)]) {
        guard let value = clean(value) else { return }
        rows.append((label, value))
    }

    private func creatorAccountSetupLabel(_ value: String?) -> String? {
        switch value {
        case "new_account": "Creator makes a new account for this campaign"
        case "existing_account": "Creator uses an existing account"
        default: nil
        }
    }

    private func accountAgeLabel(_ value: String?) -> String? {
        switch value {
        case "none": "No minimum"
        case "3_months": "At least 3 months"
        case "6_months": "At least 6 months"
        case "1_year": "At least 1 year"
        default: nil
        }
    }

    private func selectedAccountLabel(_ account: DealContractSelectedAccount) -> String {
        let platform: String
        switch account.platform.lowercased() {
        case "tiktok": platform = "TikTok"
        case "tiktok_shop": platform = "TikTok Shop"
        case "instagram": platform = "Instagram"
        case "facebook": platform = "Facebook"
        case "youtube": platform = "YouTube"
        default: platform = account.platform.replacingOccurrences(of: "_", with: " ").capitalized
        }
        let handle = clean(account.display_handle) ?? "Connected account"
        return "\(handle) · \(platform)"
    }

    private func clean(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func secureHTTPSURL(_ value: String?) -> URL? {
        guard let raw = clean(value),
              let components = URLComponents(string: raw),
              components.scheme?.lowercased() == "https",
              let host = components.host, !host.isEmpty,
              components.user == nil,
              components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private static func formatMinorAmount(_ amount: Int64, currencyCode: String) -> String? {
        guard let digits = CosignCurrencyRules.fractionDigits(for: currencyCode) else { return nil }
        var divisor = Decimal(1)
        for _ in 0..<digits { divisor *= 10 }
        guard divisor != 0 else { return nil }
        let decimalAmount = Decimal(amount) / divisor
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode.uppercased()
        formatter.maximumFractionDigits = digits
        formatter.minimumFractionDigits = digits
        return formatter.string(from: NSDecimalNumber(decimal: decimalAmount))
    }
}

enum CreatorDealAgreementStep: Equatable {
    case preparing, review, sign, start, details, checking

    static func resolve(
        stage: CosignDealStage,
        verifiedState: DealContractLifecycleState?,
        availableAction: DealContractLifecycleAction?,
        hasVisiblePanel: Bool
    ) -> Self? {
        guard stage == .acceptedOrOutreach || stage == .contractPending || stage == .signedPreStart else {
            return nil
        }
        if hasVisiblePanel {
            return switch availableAction {
            case .review?: .review
            case .sign?: .sign
            case .start?: .start
            case nil: .details
            }
        }
        if stage == .acceptedOrOutreach { return nil }
        if stage == .contractPending && (verifiedState == .draftGenerated || verifiedState == .brandReview) {
            return .preparing
        }
        return .checking
    }

    var progressTitle: String {
        switch self {
        case .preparing: "Waiting for the agreement"
        case .review: "Agreement ready for review"
        case .sign: "Agreement ready to sign"
        case .start: "Ready to start"
        case .details, .checking: "Agreement"
        }
    }
}

struct DealContractLifecycleView<Header: View>: View {
    let dealID: UUID
    let stage: CosignDealStage
    let expectedCampaignID: UUID
    let expectedCampaignVersion: Int
    let expectedCampaignKind: CosignCampaignType
    let onStageChange: (CosignDealStage) -> Void
    var onPanelReady: (@MainActor () async -> Void)? = nil
    @ViewBuilder let header: (CreatorDealAgreementStep?) -> Header

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var status: DealContractLifecycleStatus?
    @State private var statusNeedsRefresh = true
    @State private var campaignSnapshotMismatch = false
    @State private var installmentDeliverableTitles: [UUID: String] = [:]
    @State private var loading = false
    @State private var busyRequestID: UUID?
    @State private var busyDealID: UUID?
    @State private var failure: String?
    @State private var signatureDraft = DealContractSignatureDraft()
    @State private var actorUserID: UUID?
    @State private var loadedActorSession: EmailRecoverySessionPolicy.Identity?
    @State private var loadedDealID: UUID?
    @State private var refreshGeneration = 0
    @State private var savedAttempt: DealContractLifecycleAttempt?
    @State private var attemptRecoveryBlocked = false
    @State private var showingDiscardConfirmation = false
    @State private var notice: String?
    @State private var identityRevision = 0
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var realtimeTaskKey: String {
        "\(dealID.uuidString):\(identityRevision):\(scenePhase == .active ? "active" : "inactive"):\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var busy: Bool { busyRequestID != nil }
    private var loadedUserID: UUID? { loadedActorSession?.ownerID }
    private var loadedOwnerContextIsCurrent: Bool {
        guard let loadedActorSession, loadedActorSession.sessionID != nil else { return false }
        return loadedDealID == dealID && actorUserID == loadedActorSession.ownerID
            && EmailAuthService.activeRecoveryIdentity == loadedActorSession
    }
    private var displayedStatus: DealContractLifecycleStatus? {
        guard loadedOwnerContextIsCurrent, let status, status.deal_id == dealID else { return nil }
        return status
    }
    private var currentSignatureReview: DealContractSignatureReview? {
        guard !statusNeedsRefresh, !campaignSnapshotMismatch, installmentTermsAreConfirmed else { return nil }
        return displayedStatus.flatMap(DealContractSignatureReview.init(status:))
    }
    private var installmentTermsAreConfirmed: Bool {
        guard let status = displayedStatus,
              let draftTerms = status.commercial_terms?.draft_terms else { return true }
        let installments = draftTerms.payment_installments ?? []
        guard !installments.isEmpty || draftTerms.payment_schedule != nil else { return true }
        guard let rawSchedule = draftTerms.payment_schedule,
              let schedule = BrandContractPaymentSchedule(rawValue: rawSchedule) else {
            return false
        }
        if schedule == .onCompletion { return installments.isEmpty }
        guard !installments.isEmpty else { return false }
        return BrandContractInstallmentPlanRules.isValid(
            installments,
            schedule: schedule,
            totalMinor: status.commercial_terms?.flat_pay_minor,
            availableDeliverableIDs: Set(installmentDeliverableTitles.keys)
        )
    }
    private var isVisible: Bool {
        guard let status = displayedStatus else {
            let contractStage = stage == .acceptedOrOutreach || stage == .contractPending
                || stage == .signedPreStart
            return contractStage && (loading || failure != nil)
        }
        return status.contract_state == .sent || status.contract_state == .creatorReview
            || status.contract_state == .signed || status.contract_state == .completedArchive
            || status.contract_state == .withdrawnPreStart
            || status.can_start || (stage == .signedPreStart && !status.lifecycle_enabled)
    }

    private var creatorAgreementStep: CreatorDealAgreementStep? {
        let verified = statusNeedsRefresh || loading ? nil : displayedStatus
        return CreatorDealAgreementStep.resolve(
            stage: stage,
            verifiedState: verified?.contract_state,
            availableAction: verified.flatMap(availableAction),
            hasVisiblePanel: isVisible
        )
    }

    private var canNavigateToAgreement: Bool {
        isVisible && !loading && (displayedStatus != nil || failure != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header(creatorAgreementStep)
            if isVisible {
                panel
                    .id(CreatorDealWorkspaceInitialSection.agreement.scrollTargetID)
                    .task(id: canNavigateToAgreement) {
                        guard canNavigateToAgreement else { return }
                        await onPanelReady?()
                    }
            }
        }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
        .onChange(of: loading) { _, isLoading in
            if !isLoading { Task { await flushPendingRealtimeRefresh() } }
        }
        .onChange(of: busy) { _, isBusy in
            if !isBusy { Task { await flushPendingRealtimeRefresh() } }
        }
        .onDisappear {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        .confirmationDialog(
            "Discard this saved agreement action?",
            isPresented: $showingDiscardConfirmation,
            titleVisibility: .visible
        ) {
            Button("Discard saved action", role: .destructive) { discardSavedAttempt() }
            Button("Keep action", role: .cancel) { }
        } message: {
            Text("It may already have completed. The agreement will refresh before another action is available.")
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 13) {
            panelHeader

            if loading && displayedStatus == nil {
                ProgressView("Loading agreement…")
                    .font(.footnote)
                    .tint(accent)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if loading {
                Label("Refreshing agreement status…", systemImage: "arrow.clockwise")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let failure {
                VStack(alignment: .leading, spacing: 7) {
                    Label(failure, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        .fixedSize(horizontal: false, vertical: true)
                    if displayedStatus != nil {
                        Text("Actions are paused until status refreshes.")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    Button {
                        Task { await refresh() }
                    } label: {
                        Label("Refresh status", systemImage: "arrow.clockwise")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .tint(accent)
                    .disabled(loading || busy)
                }
                .accessibilityElement(children: .contain)
            }
            if campaignSnapshotMismatch {
                Label(
                    "This agreement doesn’t match the campaign version attached to this deal. Review, signing, and work start are paused.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deal.contract.campaign-snapshot-mismatch")
                .accessibilityElement(children: .combine)
            }
            if !statusNeedsRefresh, displayedStatus != nil,
               !installmentTermsAreConfirmed {
                Label(
                    "The installment plan doesn’t match this deal’s deliverables. Refresh the agreement and contact the Brand before continuing.",
                    systemImage: "exclamationmark.triangle"
                )
                .font(.footnote)
                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("deal.contract.installment-deliverables-mismatch")
                .accessibilityElement(children: .combine)
            }
            if let notice {
                Label(notice, systemImage: "checkmark.circle")
                    .font(.footnote)
                    .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            }
            if statusNeedsRefresh && displayedStatus != nil {
                Label("Refresh to confirm the current agreement before continuing.",
                      systemImage: "arrow.clockwise")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
            } else if attemptRecoveryBlocked {
                recoveryPanel("A saved agreement action couldn’t be restored.")
            } else if let savedAttempt, let status, !canRetry(savedAttempt, with: status) {
                recoveryPanel(recoveryMessage(for: status))
            }
            if let status = displayedStatus, !statusNeedsRefresh,
               !campaignSnapshotMismatch {
                if canShowActions(with: status) {
                    contractActions(status)
                }
            }
            if busy, busyDealID != dealID {
                ProgressView("Finishing the previous agreement action…")
                    .font(.footnote)
                    .tint(accent)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(workspaceGlassSurface())
    }

    @ViewBuilder private var panelHeader: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                agreementHeading
                if let status = displayedStatus {
                    contractStatusPill(status)
                        .fixedSize(horizontal: false, vertical: true)
                    refreshStatusButton
                }
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                agreementHeading
                Spacer()
                if let status = displayedStatus {
                    refreshStatusButton
                    contractStatusPill(status)
                }
            }
        }
    }

    private var agreementHeading: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Agreement")
                .font(.system(.title3, design: .rounded, weight: .bold))
                .tracking(-0.35)
                .foregroundStyle(ink)
            if let status = displayedStatus {
                Text("Version \(status.contract_version)")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
            }
        }
    }

    private var refreshStatusButton: some View {
        Button {
            Task { await refresh() }
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .background(accent.opacity(dark ? 0.18 : 0.09), in: Circle())
        .accessibilityLabel("Refresh agreement status")
        .accessibilityHint("Checks the latest status before agreement actions are available.")
        .disabled(loading || busy)
    }

    @ViewBuilder private func contractActions(_ status: DealContractLifecycleStatus) -> some View {
        switch status.contract_state {
        case .sent:
            terms(status)
            if let document = status.legal_template {
                documentView(document, title: "Read agreement", initiallyExpanded: true)
            }
            if status.can_review {
                actionButton(savedAttempt?.action == .review ? "Retry review" : "Confirm review",
                             busyLabel: "Saving…") {
                    await markReviewed(status)
                }
                .accessibilityHint("Confirms that you reviewed the current agreement text.")
                .disabled(availableAction(status) != .review)
                if savedAttempt?.action == .review {
                    clearAttemptButton
                }
            } else {
                unavailableNotice(status, action: "Review")
            }
        case .creatorReview:
            terms(status)
            if let document = status.legal_template {
                documentView(document, title: "Agreement text", initiallyExpanded: true)
            }
            if let review = DealContractSignatureReview(status: status),
               let consent = status.consent_statement {
                let kind = review.signatureKind
                VStack(alignment: .leading, spacing: 10) {
                    Text(kind.label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    TextField(kind == .initials ? "Initials" : "Full name", text:
                        signatureInput(for: review, \.signature))
                        .textContentType(kind == .initials ? nil : .name)
                        .textInputAutocapitalization(kind == .initials ? .characters : .words)
                        .autocorrectionDisabled()
                        .accessibilityLabel(kind == .initials ? "Your initials" : "Your full name")
                        .accessibilityHint("Enter the name used for this agreement.")
                        .accessibilityIdentifier("deal.contract.creator-signature")
                        .padding(.horizontal, 12)
                        .frame(minHeight: 46)
                        .background(dark ? CosignTheme.darkSurface : CosignTheme.surface,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1))
                    Toggle(isOn: signatureInput(for: review, \.consentAccepted)) {
                        Text(consent)
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .tint(accent)
                    .accessibilityIdentifier("deal.contract.creator-consent")
                    if savedAttempt?.action == .sign {
                        Text("Re-enter the same signature and accept the statement to retry.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        clearAttemptButton
                    }
                    actionButton(savedAttempt?.action == .sign ? "Retry signature" : "Sign agreement",
                                 busyLabel: "Signing…") {
                        await sign(status, review: review)
                    }
                    .disabled(availableAction(status) != .sign
                        || signatureDraft.confirmedSignature(for: review) == nil
                        || (savedAttempt?.action == .sign
                            && savedAttempt?.signatureValue != signatureDraft.confirmedSignature(for: review)))
                    .accessibilityIdentifier("deal.contract.creator-sign")
                }
            } else {
                unavailableNotice(status, action: "Signing")
            }
        case .signed:
            terms(status)
            if let document = status.legal_template {
                documentView(document, title: "Signed agreement")
            }
            signedCopy(status)
            if status.can_start {
                actionButton(savedAttempt?.action == .start ? "Retry start" : "Start work",
                             busyLabel: "Starting…") {
                    await start(status)
                }.disabled(availableAction(status) != .start)
                if savedAttempt?.action == .start {
                    clearAttemptButton
                }
            } else if status.deal_stage == .signedPreStart {
                unavailableNotice(status, action: "Starting work")
            }
        case .completedArchive:
            terms(status)
            if let document = status.legal_template {
                documentView(document, title: "Archived agreement")
            }
            signedCopy(status)
            mutedLine("Work complete. Agreement archived.")
        case .withdrawnPreStart:
            mutedLine("This agreement was withdrawn before work started.")
            if status.commercial_terms != nil && status.terms_sha256 != nil {
                signedCopy(status)
            }
        case .draftGenerated, .brandReview, .negotiating, .superseded, .voided:
            EmptyView()
        }
    }

    @ViewBuilder private func signedCopy(_ status: DealContractLifecycleStatus) -> some View {
        if let loadedUserID {
            SignedDealContractCopyView(
                dealID: dealID, expectedVersion: status.contract_version, expectedOwnerID: loadedUserID
            )
        }
    }

    private func terms(_ status: DealContractLifecycleStatus) -> some View {
        let commercialTerms = status.commercial_terms
        let draftTerms = commercialTerms?.draft_terms
        let schedule = draftTerms?.payment_schedule
            .flatMap(BrandContractPaymentSchedule.init(rawValue:))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Commercial terms")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            termRow("Compensation", value: amount(commercialTerms))
            termRow("Commission", value: commercialTerms?.commission_terms ?? "None listed")
            termRow("Deliverables", value: commercialTerms?.deliverables_summary ?? "See campaign brief")
            termRow("Payment schedule",
                    value: schedule?.title ?? "See agreement")
            if let installments = draftTerms?.payment_installments,
               !installments.isEmpty {
                installmentTerms(
                    installments,
                    schedule: schedule,
                    commercialTerms: commercialTerms,
                    deliverableTitles: installmentDeliverableTitles
                )
            }
            if let extra = draftTerms?.additional_terms,
               !extra.isEmpty {
                termRow("Additional notes", value: extra)
            }
            if let campaignTerms = commercialTerms {
                DealContractCampaignSnapshotView(
                    terms: campaignTerms,
                    title: "Campaign scope",
                    ink: ink,
                    muted: muted,
                    accent: accent
                )
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder private func installmentTerms(
        _ installments: [BrandContractInstallmentTerm],
        schedule: BrandContractPaymentSchedule?,
        commercialTerms: DealContractCommercialTerms?,
        deliverableTitles: [UUID: String]
    ) -> some View {
        if BrandContractInstallmentPlanRules.isValid(
            installments,
            schedule: schedule,
            totalMinor: commercialTerms?.flat_pay_minor,
            availableDeliverableIDs: Set(deliverableTitles.keys)
        ), let currencyCode = commercialTerms?.currency_code {
            VStack(alignment: .leading, spacing: 0) {
                Text("Payment amounts and dates")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                    .padding(.bottom, 3)
                ForEach(installments) { installment in
                    let paymentTitle = "Payment \(installment.sequence) · \(installmentDueDate(installment.due_on))"
                    let amount = DealPaymentCurrencyPresentation.amount(
                        installment.amount_minor,
                        currencyCode: currencyCode
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        installmentPaymentRow(title: paymentTitle, amount: amount)
                        Text("Covers: " + installment.deliverable_ids.compactMap {
                            deliverableTitles[$0]
                        }.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(dark ? Color.white.opacity(0.08) : CosignTheme.softBorder)
                            .frame(height: 0.7)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } else {
            termRow("Installment terms", value: "These saved payment details could not be confirmed. Refresh the agreement before signing.")
        }
    }

    @ViewBuilder private func installmentPaymentRow(title: String, amount: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(amount)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text(amount)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(ink)
            }
        }
    }

    private func installmentDueDate(_ value: String) -> String {
        guard let date = BrandContractInstallmentPlanRules.parseDate(value) else {
            return "Date unavailable"
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func termRow(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(muted)
            Text(value).font(.subheadline.weight(.medium)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) {
            Rectangle().fill(dark ? Color.white.opacity(0.09) : CosignTheme.softBorder)
                .frame(height: 0.7)
        }
    }

    private func documentView(
        _ document: String, title: String, initiallyExpanded: Bool = false
    ) -> some View {
        DealContractDocumentDisclosure(
            document: document,
            title: title,
            initiallyExpanded: initiallyExpanded,
            accent: accent,
            muted: muted,
            isDark: dark
        )
    }

    private func contractStatusPill(_ status: DealContractLifecycleStatus) -> some View {
        let title: String
        let symbol: String
        switch status.contract_state {
        case .sent:
            title = status.can_review ? "Awaiting your review" : "Review paused"
            symbol = "doc.text.magnifyingglass"
        case .creatorReview:
            title = status.can_sign ? "Ready to sign" : "Signing paused"
            symbol = "pencil.tip.crop.circle"
        case .signed:
            title = "Signed"
            symbol = "checkmark.seal.fill"
        case .completedArchive:
            title = "Complete"
            symbol = "archivebox.fill"
        case .draftGenerated, .brandReview:
            title = "Draft"
            symbol = "doc.text"
        case .negotiating:
            title = "In discussion"
            symbol = "bubble.left.and.bubble.right"
        case .superseded:
            title = "Replaced"
            symbol = "arrow.triangle.2.circlepath"
        case .withdrawnPreStart:
            title = "Withdrawn"
            symbol = "arrow.uturn.backward"
        case .voided:
            title = "Voided"
            symbol = "xmark.seal"
        }
        return Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(accent.opacity(dark ? 0.2 : 0.1), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Contract status: \(title)")
            .accessibilityIdentifier("deal.contract.status")
    }

    private func unavailableNotice(_ status: DealContractLifecycleStatus,
                                   action: String) -> some View {
        let message: String
        switch status.blocker_code {
        case "legal_approval_required":
            message = "Cosign’s contract policy is still awaiting legal approval. You can continue once it’s approved."
        case "agreement_not_sent":
            message = "The Brand hasn’t sent this agreement yet."
        case "lifecycle_transition_unavailable":
            message = "This agreement can no longer move forward."
        case "draft_terms_incomplete":
            message = "The terms need an update before this agreement can continue."
        case "brand_spend_permission_required":
            message = "Ask the workspace owner for spend access on this campaign to send its agreement."
        default:
            if !status.lifecycle_enabled {
                message = "Agreement actions are currently paused."
            } else {
                message = "\(action) isn’t available for this agreement right now."
            }
        }
        return Label(message, systemImage: "lock.circle")
            .font(.footnote.weight(.medium))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CosignTheme.selectionSurface(isDark: dark),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
    }

    private func mutedLine(_ value: String) -> some View {
        Text(value).font(.footnote).foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func actionButton(
        _ title: String, busyLabel: String, action: @escaping () async -> Void
    ) -> some View {
        let actionIsRunning = busy && busyDealID == dealID
        return Button {
            Task { await action() }
        } label: {
            HStack(spacing: 8) {
                if actionIsRunning { ProgressView().controlSize(.small).tint(.white) }
                Text(actionIsRunning ? busyLabel : title)
                    .font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .foregroundStyle(.white)
            .background(accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(busy || loading || statusNeedsRefresh || !installmentTermsAreConfirmed)
    }

    private func canRetry(
        _ attempt: DealContractLifecycleAttempt,
        with current: DealContractLifecycleStatus
    ) -> Bool {
        guard attempt.dealID == current.deal_id,
              attempt.contractVersion == current.contract_version,
              attempt.policyVersion == current.signing_policy_version else { return false }
        switch attempt.action {
        case .review:
            return current.contract_state == .sent && current.can_review
        case .sign:
            return current.contract_state == .creatorReview && current.can_sign
                && attempt.termsSHA256 == current.terms_sha256
                && attempt.templateSHA256 == current.legal_template_sha256
                && attempt.signatureKind == current.signature_kind
        case .start:
            return current.contract_state == .signed && current.can_start
                && current.deal_stage == .signedPreStart
        }
    }

    private func actionBlocked(
        for action: DealContractLifecycleAction,
        status: DealContractLifecycleStatus
    ) -> Bool {
        if !loadedOwnerContextIsCurrent || attemptRecoveryBlocked
            || statusNeedsRefresh || campaignSnapshotMismatch || !installmentTermsAreConfirmed
            || loading || busy { return true }
        guard let savedAttempt else { return false }
        return savedAttempt.action != action || !canRetry(savedAttempt, with: status)
    }

    private func canShowActions(with status: DealContractLifecycleStatus) -> Bool {
        guard loadedOwnerContextIsCurrent,
              !attemptRecoveryBlocked, !statusNeedsRefresh,
              !campaignSnapshotMismatch, !loading else { return false }
        guard let savedAttempt else { return true }
        return canRetry(savedAttempt, with: status)
    }

    private func availableAction(_ status: DealContractLifecycleStatus) -> DealContractLifecycleAction? {
        guard canShowActions(with: status) else { return nil }
        let action: DealContractLifecycleAction
        switch status.contract_state {
        case .sent where status.can_review:
            action = .review
        case .creatorReview where DealContractSignatureReview(status: status) != nil:
            action = .sign
        case .signed where status.can_start:
            action = .start
        default:
            return nil
        }
        return actionBlocked(for: action, status: status) ? nil : action
    }

    private var clearAttemptButton: some View {
        Button("Clear saved action", role: .destructive) {
            showingDiscardConfirmation = true
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(muted)
        .frame(minHeight: 44)
    }

    private func recoveryPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(message)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Clear saved action", role: .destructive) {
                showingDiscardConfirmation = true
            }
            .font(.footnote.weight(.semibold))
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(CosignTheme.selectionSurface(isDark: dark),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func recoveryMessage(for status: DealContractLifecycleStatus) -> String {
        if status.blocker_code == "legal_approval_required" {
            return "Cosign’s contract policy is still awaiting legal approval. Retry this action once it’s approved."
        }
        return "This agreement changed. Refresh to check your saved action, or clear it to continue."
    }

    @MainActor private func refresh() async {
        refreshGeneration += 1
        let request = refreshGeneration
        let requestedDealID = dealID
        if loadedDealID != dealID { resetLoadedAgreement() }
        loading = true
        statusNeedsRefresh = true
        campaignSnapshotMismatch = false
        failure = nil
        var requestSession: EmailRecoverySessionPolicy.Identity?
        do {
            let actorID = try await DealContractLifecycleService.authenticatedActorID()
            guard request == refreshGeneration, requestedDealID == dealID else { return }
            guard let active = EmailAuthService.activeRecoveryIdentity,
                  active.ownerID == actorID, active.sessionID != nil else {
                throw DealContractLifecycleError.actorChanged
            }
            requestSession = active
            if let loadedActorSession, loadedActorSession != active { resetLoadedAgreement() }
            actorUserID = actorID
            do {
                savedAttempt = try DealContractLifecycleAttemptStore.load(
                    userID: actorID, dealID: dealID
                )
                attemptRecoveryBlocked = false
            } catch {
                savedAttempt = nil
                attemptRecoveryBlocked = true
            }
            let updated = try await DealContractLifecycleService.status(
                dealID: requestedDealID, expectedActorUserID: actorID, expectedSession: active
            )
            var updatedDeliverableTitles: [UUID: String] = [:]
            if let draftTerms = updated.commercial_terms?.draft_terms {
                let hasInstallmentTerms = !(draftTerms.payment_installments ?? []).isEmpty
                    || (draftTerms.payment_schedule != nil
                        && draftTerms.payment_schedule != BrandContractPaymentSchedule.onCompletion.rawValue)
                if hasInstallmentTerms {
                    let deliverables = try await DealDeliverablesService.listTitles(
                        dealID: requestedDealID,
                        expectedUserID: actorID
                    )
                    updatedDeliverableTitles = Dictionary(
                        uniqueKeysWithValues: deliverables.map { ($0.deliverable_id, $0.title) }
                    )
                }
            }
            guard request == refreshGeneration, requestedDealID == dealID,
                  EmailAuthService.activeRecoveryIdentity == active else { return }
            status = updated
            installmentDeliverableTitles = updatedDeliverableTitles
            statusNeedsRefresh = false
            loadedDealID = dealID
            loadedActorSession = active
            campaignSnapshotMismatch = DealContractCampaignSnapshotIntegrityPolicy
                .requiresCampaignSnapshot(for: updated.contract_state)
                && !DealContractCampaignSnapshotIntegrityPolicy.matches(
                    expectedCampaignID: expectedCampaignID,
                    expectedCampaignVersion: expectedCampaignVersion,
                    expectedCampaignKind: expectedCampaignKind,
                    terms: updated.commercial_terms
                )
            signatureDraft.refresh(for: currentSignatureReview)
            if !campaignSnapshotMismatch, let attempt = savedAttempt,
               !canRetry(attempt, with: updated) {
                let confirmed = (try? await DealContractLifecycleService.hasReceipt(for: attempt, expectedSession: active)) == true
                guard request == refreshGeneration, requestedDealID == dealID,
                      EmailAuthService.activeRecoveryIdentity == active else { return }
                if confirmed, savedAttempt == attempt {
                    let message = confirmationMessage(for: attempt)
                    notice = clearSavedAttempt(attempt) ? message
                        : "\(message) Refresh to clear the saved action."
                }
            }
            if !campaignSnapshotMismatch, updated.deal_stage != stage {
                onStageChange(updated.deal_stage)
            }
        } catch {
            guard request == refreshGeneration, requestedDealID == dealID else { return }
            if let requestSession, requestSession != EmailAuthService.activeRecoveryIdentity { return }
            let lifecycleError = DealContractLifecycleError.mapped(error)
            statusNeedsRefresh = true
            if lifecycleError != .retryable { resetLoadedAgreement() }
            failure = statusFailureMessage(for: lifecycleError)
        }
        if request == refreshGeneration, requestedDealID == dealID {
            loading = false
        }
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        guard DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        await refresh()
        while DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            guard let ownerID = loadedUserID, loadedDealID == dealID else {
                guard await waitForRealtimeRetry() else { return }
                await refresh()
                continue
            }

            do {
                let client = try CosignBackend.client
                let authenticatedOwnerID = client.auth.currentSession?.user.id
                guard DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                    expectedOwnerID: ownerID,
                    currentOwnerID: authenticatedOwnerID
                ), loadedUserID == ownerID else {
                    await refresh()
                    continue
                }

                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.dealContractEvent
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let currentOwnerID = client.auth.currentSession?.user.id
                                guard DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                                    expectedOwnerID: ownerID,
                                    currentOwnerID: currentOwnerID
                                ), loadedUserID == ownerID, loadedDealID == dealID else {
                                    await refresh()
                                    break
                                }
                                scheduleRealtimeRefresh()
                            } else {
                                hasSubscribed = true
                            }
                            continue
                        }

                        guard case .unsubscribed = status, hasSubscribed else { continue }
                        do {
                            try await Task.sleep(
                                nanoseconds: DealContractLifecycleRealtimeRefreshPolicy
                                    .reconnectGraceNanoseconds
                            )
                        } catch {
                            return
                        }
                        let stillUnsubscribed: Bool
                        if case .unsubscribed = channel.status {
                            stillUnsubscribed = true
                        } else {
                            stillUnsubscribed = false
                        }
                        guard DealContractLifecycleRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ), loadedUserID == ownerID, loadedDealID == dealID else { continue }
                        let currentOwnerID = client.auth.currentSession?.user.id
                        guard DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                            expectedOwnerID: ownerID,
                            currentOwnerID: currentOwnerID
                        ) else { break }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                var fallbackTask: Task<Void, Never>?
                do {
                    try await channel.subscribeWithError()
                    let currentOwnerID = client.auth.currentSession?.user.id
                    guard DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ), DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                        expectedOwnerID: ownerID,
                        currentOwnerID: currentOwnerID
                    ), loadedUserID == ownerID else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    fallbackTask = Task { @MainActor in
                        while DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) {
                            do {
                                try await Task.sleep(
                                    nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
                                )
                            } catch {
                                return
                            }
                            guard DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { return }
                            let activeOwnerID = client.auth.currentSession?.user.id
                            guard DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                                expectedOwnerID: ownerID,
                                currentOwnerID: activeOwnerID
                            ), loadedUserID == ownerID else {
                                await refresh()
                                return
                            }
                            scheduleRealtimeRefresh()
                        }
                    }

                    // Recheck after subscribing to close the fetch/subscribe race.
                    await refresh()
                    for await _ in updates {
                        guard DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        let activeOwnerID = client.auth.currentSession?.user.id
                        guard DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
                            expectedOwnerID: ownerID,
                            currentOwnerID: activeOwnerID
                        ), loadedUserID == ownerID else {
                            await refresh()
                            break
                        }
                        scheduleRealtimeRefresh()
                    }
                } catch {
                    // Foreground refresh and the active fallback cover a dropped channel.
                }
                fallbackTask?.cancel()
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication or Realtime can recover on the next retry.
            }

            guard await waitForRealtimeRetry() else { return }
            await refresh()
        }
    }

    @MainActor private func scheduleRealtimeRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: DealContractLifecycleRealtimeRefreshPolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            realtimeDebounceTask = nil
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              DealContractLifecycleRealtimeRefreshPolicy.canRefresh(
                  isSceneActive: scenePhase == .active,
                  isCancelled: Task.isCancelled,
                  isLoading: loading,
                  isBusy: busy
              ) else { return }
        realtimeRefreshPending = false
        await refresh()
    }

    @MainActor private func waitForRealtimeRetry() async -> Bool {
        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
        } catch {
            return false
        }
        return DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        var observedSession = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let active = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
            guard active != observedSession else { continue }
            observedSession = active

            refreshGeneration += 1
            resetLoadedAgreement()
            failure = active == nil
                ? "Sign in to view this agreement."
                : nil
            loading = active != nil
            realtimeConnectionGeneration += 1
            identityRevision += 1

            if active != nil {
                await refresh()
            }
        }
    }

    private func resetLoadedAgreement() {
        status = nil
        statusNeedsRefresh = true
        campaignSnapshotMismatch = false
        installmentDeliverableTitles = [:]
        actorUserID = nil
        loadedActorSession = nil
        loadedDealID = nil
        savedAttempt = nil
        attemptRecoveryBlocked = false
        signatureDraft = DealContractSignatureDraft()
        busyRequestID = nil
        busyDealID = nil
        showingDiscardConfirmation = false
        notice = nil
    }

    private func signatureInput<Value>(
        for review: DealContractSignatureReview,
        _ keyPath: WritableKeyPath<DealContractSignatureDraft, Value>
    ) -> Binding<Value> {
        Binding(
            get: { signatureDraft[keyPath: keyPath] },
            set: { value in
                guard currentSignatureReview == review else { return }
                signatureDraft[keyPath: keyPath] = value
            }
        )
    }

    @MainActor private func markReviewed(_ current: DealContractLifecycleStatus) async {
        guard loadedOwnerContextIsCurrent else { await refresh(); return }
        guard let attempt = attemptFor(.review, current: current) else { return }
        await run(attempt)
    }

    @MainActor private func sign(
        _ current: DealContractLifecycleStatus,
        review: DealContractSignatureReview
    ) async {
        guard loadedOwnerContextIsCurrent else { await refresh(); return }
        guard currentSignatureReview == review,
              let signature = signatureDraft.confirmedSignature(for: review) else { return }
        guard let attempt = attemptFor(
            .sign, current: current, signatureKind: review.signatureKind, signatureValue: signature
        ) else { return }
        await run(attempt)
    }

    @MainActor private func start(_ current: DealContractLifecycleStatus) async {
        guard loadedOwnerContextIsCurrent else { await refresh(); return }
        guard let attempt = attemptFor(.start, current: current) else { return }
        await run(attempt)
    }

    @MainActor private func attemptFor(
        _ action: DealContractLifecycleAction,
        current: DealContractLifecycleStatus,
        signatureKind: DealContractSignatureKind? = nil,
        signatureValue: String? = nil
    ) -> DealContractLifecycleAttempt? {
        guard loadedOwnerContextIsCurrent,
              current.deal_id == dealID,
              let displayed = displayedStatus, displayed.contract_version == current.contract_version,
              displayed.contract_state == current.contract_state,
              displayed.signing_policy_version == current.signing_policy_version,
              !attemptRecoveryBlocked, !statusNeedsRefresh,
              !campaignSnapshotMismatch, installmentTermsAreConfirmed, !loading, !busy,
              let actorUserID,
              let policy = current.signing_policy_version else {
            failure = "This agreement action is unavailable. Refresh and try again."
            return nil
        }
        if let savedAttempt {
            guard savedAttempt.action == action, canRetry(savedAttempt, with: current) else {
                failure = "A saved agreement action must be checked or cleared first."
                return nil
            }
            if action == .sign && (
                savedAttempt.signatureValue != signatureValue
                    || savedAttempt.signatureKind != signatureKind
            ) {
                failure = "Re-enter the same signature to retry the saved action."
                return nil
            }
            return savedAttempt
        }

        let attempt = DealContractLifecycleAttempt(
            actorUserID: actorUserID,
            dealID: dealID,
            contractVersion: current.contract_version,
            policyVersion: policy,
            requestID: UUID(),
            action: action,
            termsSHA256: action == .sign ? current.terms_sha256 : nil,
            templateSHA256: action == .sign ? current.legal_template_sha256 : nil,
            signatureKind: action == .sign ? signatureKind : nil,
            signatureValue: action == .sign ? signatureValue : nil,
            consentAccepted: action == .sign
        )
        do {
            try DealContractLifecycleAttemptStore.save(attempt, userID: actorUserID)
            savedAttempt = attempt
            notice = nil
            failure = nil
            return attempt
        } catch {
            failure = "The agreement action couldn’t be saved for retry. Try again."
            return nil
        }
    }

    @MainActor private func run(_ attempt: DealContractLifecycleAttempt) async {
        guard !busy, !campaignSnapshotMismatch, installmentTermsAreConfirmed,
              savedAttempt == attempt, attempt.dealID == dealID,
              actorUserID == attempt.actorUserID else { return }
        guard loadedOwnerContextIsCurrent, let session = loadedActorSession else { await refresh(); return }
        let request = UUID()
        busyRequestID = request
        busyDealID = attempt.dealID
        failure = nil
        notice = nil
        defer {
            if busyRequestID == request {
                busyRequestID = nil
                busyDealID = nil
            }
        }
        do {
            _ = try await DealContractLifecycleService.perform(attempt, expectedSession: session)
            guard isCurrentContext(for: attempt), loadedActorSession == session else { return }
            _ = clearSavedAttempt(attempt)
            signatureDraft.clearInput()
            await refresh()
            guard isCurrentContext(for: attempt), loadedActorSession == session else { return }
            let message = confirmationMessage(for: attempt)
            notice = savedAttempt == nil
                ? message
                : "\(message) Refresh to clear the saved action."
        } catch {
            guard isCurrentContext(for: attempt), loadedActorSession == session else { return }
            let lifecycleError = DealContractLifecycleError.mapped(error)
            if isDefinitive(lifecycleError) {
                _ = clearSavedAttempt(attempt)
            }
            failure = lifecycleError.userMessage
            await refresh()
            guard isCurrentContext(for: attempt), loadedActorSession == session else { return }
            if lifecycleError == .legalApprovalRequired,
               displayedStatus?.blocker_code == "legal_approval_required" {
                // The refreshed status already carries the actionable legal
                // blocker. Avoid showing a second generic request-failure row.
                failure = nil
                notice = nil
                return
            }
            if notice != nil {
                failure = nil
            } else if !isDefinitive(lifecycleError), savedAttempt == attempt {
                failure = "The saved action couldn’t be confirmed yet."
            } else if failure == nil {
                failure = lifecycleError.userMessage
            }
        }
    }

    @MainActor private func discardSavedAttempt() {
        guard loadedOwnerContextIsCurrent, let actorUserID else { return }
        let cleared: Bool
        if let savedAttempt {
            cleared = clearSavedAttempt(savedAttempt)
        } else {
            cleared = clearUnrecoverableSavedAttempt(userID: actorUserID, dealID: dealID)
        }
        guard cleared else {
            failure = "The saved action couldn’t be cleared. Try again."
            return
        }
        signatureDraft.clearInput()
        failure = nil
        notice = nil
        Task { await refresh() }
    }

    @MainActor private func clearSavedAttempt(_ attempt: DealContractLifecycleAttempt) -> Bool {
        do {
            try DealContractLifecycleAttemptStore.clear(attempt)
            if isCurrentContext(for: attempt), savedAttempt == attempt {
                savedAttempt = nil
                attemptRecoveryBlocked = false
            }
            return true
        } catch {
            return false
        }
    }

    @MainActor private func clearUnrecoverableSavedAttempt(userID: UUID, dealID: UUID) -> Bool {
        do {
            try DealContractLifecycleAttemptStore.discardUnrecoverable(
                userID: userID, dealID: dealID
            )
            if self.dealID == dealID && actorUserID == userID {
                savedAttempt = nil
                attemptRecoveryBlocked = false
            }
            return true
        } catch {
            return false
        }
    }

    private func isCurrentContext(for attempt: DealContractLifecycleAttempt) -> Bool {
        loadedOwnerContextIsCurrent && dealID == attempt.dealID && actorUserID == attempt.actorUserID
    }

    private func statusFailureMessage(for error: DealContractLifecycleError) -> String {
        switch error {
        case .actorChanged:
            "Sign in to the account that has access to this agreement."
        case .unavailable:
            "This agreement is no longer available."
        case .spendPermissionRequired:
            "Ask the workspace owner for spend access on this campaign before sending its agreement."
        case .retryable:
            "Agreement status couldn’t be refreshed."
        case .legalApprovalRequired:
            "Cosign’s contract policy is still awaiting legal approval. You can continue once it’s approved."
        case .stale, .conflict, .invalidRequest, .mismatchedResult:
            "Agreement status couldn’t be confirmed. Refresh and try again."
        }
    }

    private func isDefinitive(_ error: DealContractLifecycleError) -> Bool {
        switch error {
        case .invalidRequest, .legalApprovalRequired, .stale, .conflict:
            true
        case .mismatchedResult, .retryable, .actorChanged, .unavailable, .spendPermissionRequired:
            false
        }
    }

    private func confirmationMessage(for attempt: DealContractLifecycleAttempt) -> String {
        switch attempt.action {
        case .review: "Review recorded for agreement version \(attempt.contractVersion)."
        case .sign: "Signature confirmed for agreement version \(attempt.contractVersion)."
        case .start: "Work start confirmed for agreement version \(attempt.contractVersion)."
        }
    }

    private func amount(_ terms: DealContractCommercialTerms?) -> String {
        guard let minor = terms?.flat_pay_minor,
              let currency = terms?.currency_code else { return "See agreement terms" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        let value = Decimal(minor) / Decimal(100)
        return formatter.string(from: NSDecimalNumber(decimal: value))
            ?? "See agreement terms"
    }

    @ViewBuilder private func workspaceGlassSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        if dark {
            shape.fill(CosignTheme.darkSurface)
                .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.1)) }
                .overlay { shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1) }
        } else {
            shape.fill(CosignTheme.contentGlassWash)
                .overlay { shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1) }
        }
    }

}

private struct DealContractDocumentDisclosure: View {
    let document: String
    let title: String
    let accent: Color
    let muted: Color
    let isDark: Bool
    @State private var isExpanded: Bool

    init(
        document: String,
        title: String,
        initiallyExpanded: Bool,
        accent: Color,
        muted: Color,
        isDark: Bool
    ) {
        self.document = document
        self.title = title
        self.accent = accent
        self.muted = muted
        self.isDark = isDark
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    var body: some View {
        DisclosureGroup(title, isExpanded: $isExpanded) {
            ScrollView {
                Text(document)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .frame(maxHeight: 280)
        }
        .font(.subheadline.weight(.semibold))
        .tint(accent)
        .padding(12)
        .background(CosignTheme.selectionSurface(isDark: isDark),
                    in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }
}

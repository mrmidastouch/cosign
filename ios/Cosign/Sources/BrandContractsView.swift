import SwiftUI
import Supabase

private func brandContractsActiveOwnerID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}

@MainActor private func monitorBrandContractAccess(
    workspaceID: UUID,
    dealID: UUID,
    ownerID: UUID,
    onLoss: (BrandContractAccessLoss) -> Void
) async {
    while !Task.isCancelled && brandContractsActiveOwnerID() == ownerID {
        do {
            let card = try await BrandContractsService.get(
                workspaceID: workspaceID, dealID: dealID, expectedActorID: ownerID
            )
            guard !Task.isCancelled, brandContractsActiveOwnerID() == ownerID else { return }
            if card == nil {
                onLoss(.agreement)
                return
            }
        } catch {
            guard !Task.isCancelled, brandContractsActiveOwnerID() == ownerID else { return }
            if let loss = BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) {
                onLoss(loss)
                return
            }
        }

        do {
            try await Task.sleep(
                nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds
            )
        } catch { return }
    }
}

struct BrandContractsView: View {
    private struct OpenAgreement: Identifiable {
        let dealID: UUID
        let workspaceID: UUID
        let ownerID: UUID

        var id: UUID { dealID }
    }

    let workspaceID: UUID
    let brandName: String
    let initialDealID: UUID?
    let usesWorkspaceDock: Bool
    let onOpenDesk: (() -> Void)?
    let onOpenCampaigns: (() -> Void)?
    let onOpenCreators: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        initialDealID: UUID? = nil,
        usesWorkspaceDock: Bool = false,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.initialDealID = initialDealID
        self.usesWorkspaceDock = usesWorkspaceDock
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenCreators = onOpenCreators
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @Environment(\.scenePhase) private var scenePhase
    @State private var contracts: [BrandContractCard] = []
    @State private var cursor: BrandContractCursor?
    @State private var loadedWorkspaceID: UUID?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var focusedDealID: UUID?
    @State private var handledInitialDealID: UUID?
    @State private var editingCard: BrandContractCard?
    @State private var openAgreement: OpenAgreement?
    @State private var templateDraft: BrandContractTemplate?
    @State private var templateToApply: BrandContractTemplate?
    @State private var billingScope: BrandBillingScope?
    @State private var contractAuthOwnerID: UUID?
    @State private var contractListOwnerID: UUID?
    @State private var contractIdentityRevision = 0
    @State private var realtimeConnectionGeneration = 0
    @State private var realtimeRefreshPending = false
    @State private var realtimeDebounceTask: Task<Void, Never>?

    private var realtimeTaskKey: String {
        "\(workspaceID.uuidString)-\(scenePhase == .active ? "active" : "inactive")-\(realtimeConnectionGeneration)"
    }
    private var hasOpenDraftEditor: Bool { editingCard != nil || templateDraft != nil }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var campaignReady: Bool { CosignBackend.marketplaceEnabled(.brandCampaigns) }
    private var creatorsReady: Bool { CosignBackend.marketplaceEnabled(.brandCreators) }
    private var inboxReady: Bool { CosignBackend.dealCommunicationEnabled(.brandInbox) }
    private var currentListOwnerID: UUID? {
        guard loadedWorkspaceID == workspaceID, let ownerID = contractListOwnerID,
              brandContractsActiveOwnerID() == ownerID else { return nil }
        return ownerID
    }

    var body: some View {
        if CosignBackend.isProduction && !CosignBackend.dealAgreementsEnabled {
            ContentUnavailableView("Contracts unavailable", systemImage: "doc.text")
        } else {
            contractLibrary
        }
    }

    private var contractLibrary: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if !workspaceHeaderIsPresented {
                        if dynamicTypeSize.isAccessibilitySize {
                            VStack(alignment: .leading, spacing: 8) {
                                CosignWordmarkArtwork(isDark: dark, width: 126)
                                Text(brandName)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            HStack {
                                CosignWordmarkArtwork(isDark: dark, width: 126)
                                Spacer()
                                Text(brandName).font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: 44)
                        }
                        contractsHero
                    }
                    let billingSurface = BrandBillingAvailability.billingSurface
                    if let billingSurface, let contractAuthOwnerID {
                        Button {
                            guard brandContractsActiveOwnerID() == contractAuthOwnerID else { return }
                            billingScope = BrandBillingScope(workspaceID: workspaceID, ownerID: contractAuthOwnerID)
                        } label: {
                            Label(billingSurface == .billingPreview ? "Billing & plan" : "Billing", systemImage: "creditcard")
                                .font(.subheadline.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered).tint(CosignTheme.purple)
                        .sheet(item: $billingScope) { scope in
                            if scope.workspaceID == workspaceID, scope.ownerID == contractAuthOwnerID {
                                BrandBillingView(
                                    workspaceID: scope.workspaceID, expectedOwnerID: scope.ownerID, surface: billingSurface
                                )
                            }
                        }
                        .padding(.top, workspaceHeaderIsPresented ? 18 : 0)
                    }
                    content.padding(.top,
                                    workspaceHeaderIsPresented && billingSurface == nil ? 18 : 0)
                    BrandContractTemplateLibrary(
                        workspaceID: workspaceID,
                        expectedActorID: contractListOwnerID
                    ) { template in
                        templateToApply = template
                    }
                    .id(contractIdentityRevision)
                    .padding(.top, 4)
                    if let templateToApply, currentListOwnerID != nil {
                        templateDraftPicker(templateToApply).padding(.top, 14)
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 20).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
            .refreshable { await refresh() }
            .onChange(of: focusedDealID) { _, dealID in
                guard let dealID else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(dealID, anchor: .center)
                }
            }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !usesWorkspaceDock {
                navigationBar
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.brandContracts, expectedActorID: analyticsOwnerID) }
        }
        .task(id: realtimeTaskKey) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
        .onDisappear {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        .sheet(item: $openAgreement) { agreement in
            if agreement.workspaceID == workspaceID, agreement.ownerID == currentListOwnerID {
                BrandAcceptedContractHandoffView(
                    dealID: agreement.dealID, workspaceID: agreement.workspaceID,
                    expectedOwnerID: agreement.ownerID
                )
            }
        }
        .sheet(item: $editingCard, onDismiss: {
            Task { await flushPendingRealtimeRefresh() }
        }) { card in
            if let ownerID = currentListOwnerID {
                BrandContractDraftEditor(
                    workspaceID: workspaceID,
                    card: card,
                    template: templateDraft,
                    expectedActorID: ownerID
                ) { dealID in
                    await reloadCard(dealID)
                } onSaved: {
                    await refresh()
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .task(id: "\(workspaceID)-\(card.deal_id)-\(ownerID)-\(scenePhase == .active)") {
                    guard scenePhase == .active else { return }
                    await monitorBrandContractAccess(
                        workspaceID: workspaceID, dealID: card.deal_id, ownerID: ownerID
                    ) { loss in
                        guard currentListOwnerID == ownerID, editingCard?.deal_id == card.deal_id else { return }
                        switch loss {
                        case .agreement:
                            clearAgreementAfterAccessLoss(card.deal_id)
                        case .workspace:
                            clearContractsAfterAccessDenial()
                        }
                    }
                }
                .onDisappear { templateDraft = nil }
            }
        }
    }

    private var contractsHero: some View {
        CosignWorkspacePageHeading(
            title: "Contracts",
            detail: "Agreements for accepted campaigns and outreach.",
            isDark: dark
        )
        .padding(.vertical, 3)
    }

    @ViewBuilder private var content: some View {
        let hasVisibleContracts = currentListOwnerID != nil && !contracts.isEmpty
        if loading && !hasVisibleContracts {
            statePanel("Loading contracts…")
        } else if failed && !hasVisibleContracts {
            VStack(spacing: 10) {
                statePanel("Contracts couldn’t load. Retry to check accepted work.", systemImage: "exclamationmark.triangle")
                retryButton
            }
        } else if !hasVisibleContracts {
            emptyPanel(
                title: "No visible agreements yet",
                detail: "Accepted campaign agreements appear here when this account can view their terms."
            )
        } else {
            acceptedWorkList
        }
    }

    private var acceptedWorkList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if loading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Refreshing contracts…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            } else if failed {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Label("Couldn’t refresh contracts.", systemImage: "exclamationmark.triangle")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        Text("Showing the last loaded statuses. They may be out of date.")
                            .font(.caption)
                            .foregroundStyle(muted)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                    Spacer(minLength: 4)
                    Button("Retry") { Task { await refresh() } }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .tint(CosignTheme.purple)
                        .disabled(loading)
                        .frame(
                            minWidth: dynamicTypeSize.isAccessibilitySize ? 44 : 0,
                            minHeight: dynamicTypeSize.isAccessibilitySize ? 44 : 0
                        )
                        .contentShape(Rectangle())
                    .accessibilityLabel("Retry contract refresh")
                        .accessibilityHint("Reloads accepted contracts and their latest agreement statuses.")
                }
                .padding(.vertical, 3)
                .accessibilityElement(children: .contain)
            }

            HStack(alignment: .firstTextBaseline) {
                Text("Accepted work")
                    .font(.system(.title2, design: .rounded, weight: .bold))
                    .tracking(-0.4)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
            }

            LazyVStack(spacing: 0) {
                ForEach(contracts.indices, id: \.self) { index in
                    contractRow(contracts[index])
                        .id(contracts[index].deal_id)
                    if index < contracts.count - 1 {
                        Rectangle()
                            .fill(dark ? Color.white.opacity(0.09) : CosignTheme.softBorder)
                            .frame(height: 1)
                            .padding(.leading, 16)
                            .accessibilityHidden(true)
                    }
                }

                if cursor != nil {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        HStack(spacing: 8) {
                            if loadingMore { ProgressView().controlSize(.small) }
                            Text(loadingMore ? "Loading…" : moreFailed ? "Retry loading contracts" : "Load more")
                            if !loadingMore { Image(systemName: moreFailed ? "arrow.clockwise" : "arrow.down") }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .disabled(loadingMore || loading)
                    .accessibilityHint(moreFailed ? "Retry loading the next page of contracts." : "Load the next page of accepted contracts.")
                }
            }
            .padding(.horizontal, 15)
            .background {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                if dark {
                    shape.fill(CosignTheme.darkSurface.opacity(0.62))
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
                if dark {
                    shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
                } else {
                    shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Accepted campaign work")
            .accessibilityValue("\(contracts.count) contracts")
        }
    }

    private func contractRow(_ contract: BrandContractCard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            contractRowMetadata(contract)

            VStack(alignment: .leading, spacing: 2) {
                Text(nonempty(contract.campaign_title) ?? (typeLabel(contract.campaign_kind) + " partnership"))
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .tracking(-0.35)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(contract.creator_display_name) · @\(contract.creator_handle)")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if contract.isEditableDraft {
                editDraftButton(contract)
            } else if let ownerID = currentListOwnerID {
                openAgreementButton(contract)
                if openAgreement?.dealID != contract.deal_id {
                    BrandSavedSendReceipt(dealID: contract.deal_id, actorID: ownerID)
                        .id(ownerID)
                }
            }

            if let summary = signedWorkSummary(contract) {
                signedWorkSummaryRow(summary)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(compensation(contract))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Campaign compensation. \(compensation(contract)). Cosign does not process campaign payments yet.")
                    Spacer(minLength: 6)
                    scheduleAndDeadline(contract)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(compensation(contract))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Campaign compensation. \(compensation(contract)). Cosign does not process campaign payments yet.")
                    scheduleAndDeadline(contract)
                }
            }

        }
        .padding(.vertical, 13)
        .background {
            if contract.deal_id == initialDealID {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(CosignTheme.selectionAccent(isDark: dark).opacity(dark ? 0.11 : 0.07))
                    .padding(.horizontal, -8)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func contractRowMetadata(_ contract: BrandContractCard) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    contractCampaignTypeLabel(contract)
                    contractStatusBadge(contract)
                }
            } else {
                HStack(spacing: 8) {
                    contractCampaignTypeLabel(contract)
                    Spacer(minLength: 6)
                    contractStatusBadge(contract)
                }
            }
        }
    }

    private func contractCampaignTypeLabel(_ contract: BrandContractCard) -> some View {
        Text(typeLabel(contract.campaign_kind).uppercased())
            .font(.caption2.weight(.bold))
            .tracking(1.15)
            .foregroundStyle(typeTint(contract.campaign_kind))
            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("Campaign type, \(typeLabel(contract.campaign_kind))")
    }

    private func contractStatusBadge(_ contract: BrandContractCard) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(stateTint(contract.contract_state))
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(contract.contract_state.brandListTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(stateTint(contract.contract_state).opacity(dark ? 0.16 : 0.10), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Agreement status")
        .accessibilityValue(contract.contract_state.brandDisplayTitle)
        .accessibilityHint(contract.contract_state.brandAccessibilityHint)
    }

    private struct SignedWorkSummary {
        let title: String
        let detail: String?
        let systemImage: String
        let tint: Color
    }

    private func signedWorkSummary(_ contract: BrandContractCard) -> SignedWorkSummary? {
        guard contract.contract_state == .signed else { return nil }

        switch contract.deal_stage {
        case .acceptedOrOutreach, .contractPending:
            return nil
        case .signedPreStart:
            return SignedWorkSummary(
                title: "Waiting for Creator to start",
                detail: nil,
                systemImage: "clock",
                tint: muted
            )
        case .inProgress:
            return SignedWorkSummary(
                title: "Creator work in progress",
                detail: nil,
                systemImage: "circle.lefthalf.filled",
                tint: CosignTheme.selectionAccent(isDark: dark)
            )
        case .creatorMarkedComplete:
            return SignedWorkSummary(
                title: "Submitted work is ready for review",
                detail: "Review the Creator’s submission.",
                systemImage: "checkmark.circle",
                tint: dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
            )
        case .brandDispute:
            return SignedWorkSummary(
                title: "Delivery review in progress",
                detail: nil,
                systemImage: "arrow.triangle.2.circlepath",
                tint: dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
            )
        case .approved:
            return SignedWorkSummary(
                title: "Work approved",
                detail: "The Brand can record the signed payment obligation next. Payment status shows whether checkout is available; keep payment in Cosign.",
                systemImage: "checkmark.circle.fill",
                tint: Color(red: 0.19, green: 0.52, blue: 0.38)
            )
        case .paymentDue:
            return SignedWorkSummary(
                title: "Payment due",
                detail: "Review the signed obligation in Payment status. Checkout is available only when that exact obligation is eligible; keep payment in Cosign.",
                systemImage: "creditcard",
                tint: dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
            )
        case .paymentInProgress:
            return SignedWorkSummary(
                title: "Payment marked in progress",
                detail: "This older payment status isn’t verified by Cosign. New payments must use Cosign checkout.",
                systemImage: "arrow.left.arrow.right",
                tint: CosignTheme.selectionAccent(isDark: dark)
            )
        case .completed:
            return SignedWorkSummary(
                title: "Deal complete",
                detail: "Cosign does not verify campaign payment transfers.",
                systemImage: "checkmark.seal",
                tint: Color(red: 0.19, green: 0.52, blue: 0.38)
            )
        case .readOnlyArchive:
            return SignedWorkSummary(
                title: "Archived",
                detail: nil,
                systemImage: "archivebox",
                tint: muted
            )
        }
    }

    private func signedWorkSummaryRow(_ summary: SignedWorkSummary) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: summary.systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(summary.tint)
                .frame(width: 17, alignment: .leading)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(summary.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(summary.tint)
                if let detail = summary.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func scheduleAndDeadline(_ contract: BrandContractCard) -> some View {
        HStack(spacing: 8) {
            if let schedule = contract.payment_schedule {
                Text(schedule.title)
            }
            if contract.payment_schedule != nil { Text("·").accessibilityHidden(true) }
            Text("Due \(deadline(contract.due_at))")
        }
        .font(.caption)
        .foregroundStyle(muted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func editDraftButton(_ contract: BrandContractCard) -> some View {
        Button {
            guard currentListOwnerID != nil else { return }
            templateDraft = nil
            editingCard = contract
        } label: {
            HStack(spacing: 6) {
                Text("Review draft")
                Image(systemName: "arrow.right")
                    .font(.caption.weight(.bold))
                    .accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Review private draft for \(contract.creator_display_name)")
        .accessibilityHint("This unsent draft is visible only to the Brand workspace.")
        .accessibilityIdentifier("brand.contract.review-draft.\(contract.deal_id.uuidString.lowercased())")
    }

    private func openAgreementButton(_ contract: BrandContractCard) -> some View {
        Button {
            guard let ownerID = currentListOwnerID else { return }
            openAgreement = OpenAgreement(dealID: contract.deal_id, workspaceID: workspaceID, ownerID: ownerID)
        } label: {
            Label("View agreement", systemImage: "arrow.right")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View agreement for \(contract.creator_display_name)")
        .accessibilityIdentifier("brand.contract.view.\(contract.deal_id.uuidString.lowercased())")
    }

    private var navigationBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                LazyVGrid(columns: accessibilityNavigationColumns, spacing: 6) {
                    navigationItems(accessibilityGrid: true)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Brand destinations")
            } else {
                HStack(spacing: 1) { navigationItems(accessibilityGrid: false) }
            }
        }
        .cosignFloatingNavigationSurface(isDark: dark)
    }

    private var accessibilityNavigationColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: 3)
    }

    @ViewBuilder private func navigationItems(accessibilityGrid: Bool) -> some View {
        if let onOpenDesk {
            Button(action: onOpenDesk) {
                navItem("Desk", glyph: "desk", accessibilityGrid: accessibilityGrid)
            }
            .buttonStyle(.plain)
        } else {
            navItem("Desk", glyph: "desk", disabled: true, accessibilityGrid: accessibilityGrid)
        }
        navigationItem("Campaigns", glyph: "campaigns", ready: campaignReady,
                       action: onOpenCampaigns, accessibilityGrid: accessibilityGrid) {
            BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
        }
        navigationItem("Creators", glyph: "creators", ready: creatorsReady,
                       action: onOpenCreators, accessibilityGrid: accessibilityGrid) {
            BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
        }
        navItem("Contracts", glyph: "contracts", selected: true, accessibilityGrid: accessibilityGrid)
        navigationItem("Inbox", glyph: "inbox", ready: inboxReady,
                       action: onOpenInbox, accessibilityGrid: accessibilityGrid) {
            BrandPrivateInboxView(workspaceID: workspaceID, brandName: brandName)
        }
    }

    @ViewBuilder private func navigationItem<Destination: View>(
        _ title: String, glyph: String, ready: Bool, action: (() -> Void)?,
        accessibilityGrid: Bool,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) { navItem(title, glyph: glyph, accessibilityGrid: accessibilityGrid) }.buttonStyle(.plain)
        } else if ready {
            NavigationLink(destination: destination()) {
                navItem(title, glyph: glyph, accessibilityGrid: accessibilityGrid)
            }.buttonStyle(.plain)
        } else {
            navItem(title, glyph: glyph, disabled: true, accessibilityGrid: accessibilityGrid)
        }
    }

    private func navItem(_ title: String, glyph: String,
                         selected: Bool = false, disabled: Bool = false,
                         accessibilityGrid: Bool = false) -> some View {
        CosignWorkspaceNavigationTab(title: title, glyph: glyph, selected: selected,
                                     disabled: disabled, isDark: dark, accessibilityGrid: accessibilityGrid)
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
            .frame(minHeight: 44)
            .accessibilityHint("Retry loading accepted work and agreement statuses.")
    }

    private func templateDraftPicker(_ template: BrandContractTemplate) -> some View {
        let eligible = contracts.filter {
            $0.isEditableDraft && $0.campaign_kind == template.campaign_kind
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Apply \(template.name)")
                        .font(.headline).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Choose an unsent draft. Only its schedule and notes will change.")
                        .font(.caption).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Cancel") { templateToApply = nil }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
            }
            if eligible.isEmpty {
                statePanel("No editable \(typeLabel(template.campaign_kind)) drafts are available.")
            } else {
                VStack(spacing: 0) {
                    ForEach(eligible.indices, id: \.self) { index in
                        let contract = eligible[index]
                        Button {
                            templateDraft = template
                            editingCard = contract
                            templateToApply = nil
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(nonempty(contract.campaign_title)
                                        ?? (typeLabel(contract.campaign_kind) + " partnership"))
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("\(contract.creator_display_name) · @\(contract.creator_handle)")
                                        .font(.caption).foregroundStyle(muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 5)
                                Image(systemName: "arrow.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                    .accessibilityHidden(true)
                            }
                            .frame(maxWidth: .infinity, minHeight: 58)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Review this private draft with the template schedule and notes copied in. Nothing is saved yet.")
                        if index < eligible.count - 1 {
                            Rectangle()
                                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                .frame(height: 1)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            if cursor != nil {
                Button(loadingMore ? "Loading…" : moreFailed ? "Retry loading work" : "Load more work") {
                    Task { await loadMore() }
                }
                .buttonStyle(.plain).foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .disabled(loadingMore).frame(minHeight: 44)
            }
        }
        .padding(.vertical, 15)
        .overlay(alignment: .top) { sectionRule }
        .overlay(alignment: .bottom) { sectionRule }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apply reusable terms")
    }

    private func refresh() async {
        generation += 1
        var request = generation
        let requestedWorkspaceID = workspaceID
        if loadedWorkspaceID != workspaceID {
            contracts = []
            cursor = nil
            loadedWorkspaceID = nil
            openAgreement = nil
            billingScope = nil
        }
        loading = true
        failed = false
        loadingMore = false
        moreFailed = false
        var requestOwnerID: UUID?
        do {
            guard let ownerID = brandContractsActiveOwnerID() else {
                throw BrandContractsError.ownerChanged
            }
            guard request == generation, requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            if BrandContractAuthContextPolicy.shouldReset(
                previousOwnerID: contractAuthOwnerID,
                nextOwnerID: ownerID
            ) {
                contractAuthOwnerID = ownerID
                resetForIdentityChange()
                request = generation
            }
            requestOwnerID = ownerID
            contractListOwnerID = ownerID
            let page = try await BrandContractsService.list(
                workspaceID: workspaceID, expectedActorID: ownerID
            )
            guard await acceptsListResponse(
                ownerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) else {
                _ = await reconcileOwnerAfterRejectedRequest(
                    expectedOwnerID: ownerID,
                    workspaceID: requestedWorkspaceID,
                    request: request
                )
                return
            }
            var loadedContracts = page.contracts
            var nextCursor = page.nextCursor
            if let initialDealID,
               handledInitialDealID != initialDealID,
               !loadedContracts.contains(where: { $0.deal_id == initialDealID }) {
                // The inbox link is scoped to this deal. Follow the same
                // owner-scoped list cursor until that exact row is loaded.
                while let currentCursor = nextCursor {
                    let nextPage = try await BrandContractsService.list(
                        workspaceID: workspaceID, expectedActorID: ownerID,
                        before: currentCursor
                    )
                    guard await acceptsListResponse(
                        ownerID: ownerID,
                        workspaceID: requestedWorkspaceID,
                        request: request
                    ) else {
                        _ = await reconcileOwnerAfterRejectedRequest(
                            expectedOwnerID: ownerID,
                            workspaceID: requestedWorkspaceID,
                            request: request
                        )
                        return
                    }
                    let existing = Set(loadedContracts.map(\.deal_id))
                    loadedContracts.append(contentsOf: nextPage.contracts.filter {
                        !existing.contains($0.deal_id)
                    })
                    nextCursor = nextPage.nextCursor
                    if loadedContracts.contains(where: { $0.deal_id == initialDealID }) {
                        break
                    }
                }
            }
            contracts = loadedContracts
            cursor = nextCursor
            loadedWorkspaceID = workspaceID
            if let initialDealID,
               handledInitialDealID != initialDealID,
               let linkedContract = loadedContracts.first(where: { $0.deal_id == initialDealID }) {
                handledInitialDealID = initialDealID
                focusedDealID = initialDealID
                if linkedContract.isEditableDraft { editingCard = linkedContract }
            }
            loading = false
            await flushPendingRealtimeRefresh()
        } catch {
            guard request == generation, requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            if await reconcileOwnerAfterRejectedRequest(
                expectedOwnerID: requestOwnerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) { return }
            if BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) == .workspace {
                clearContractsAfterAccessDenial()
                return
            }
            loading = false
            failed = true
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func acceptsListResponse(
        ownerID: UUID,
        workspaceID requestedWorkspaceID: UUID,
        request: Int
    ) async -> Bool {
        guard BrandContractRealtimeRefreshPolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: contractAuthOwnerID,
            listOwnerID: contractListOwnerID,
            expectedWorkspaceID: requestedWorkspaceID,
            currentWorkspaceID: workspaceID,
            requestGeneration: request,
            currentGeneration: generation,
            isCancelled: Task.isCancelled
        ), let currentOwnerID = brandContractsActiveOwnerID() else {
            return false
        }
        return currentOwnerID == ownerID && request == generation &&
            requestedWorkspaceID == workspaceID
    }

    @MainActor private func reconcileOwnerAfterRejectedRequest(
        expectedOwnerID: UUID?,
        workspaceID requestedWorkspaceID: UUID,
        request: Int
    ) async -> Bool {
        guard request == generation, requestedWorkspaceID == workspaceID,
              !Task.isCancelled else { return false }
        let currentOwnerID = brandContractsActiveOwnerID()
        guard request == generation, requestedWorkspaceID == workspaceID,
              !Task.isCancelled else { return false }
        guard currentOwnerID != expectedOwnerID ||
              currentOwnerID != contractAuthOwnerID ||
              currentOwnerID != contractListOwnerID else { return false }
        contractAuthOwnerID = currentOwnerID
        resetForIdentityChange()
        await refresh()
        return true
    }

    @MainActor private func refreshWhileActive() async {
        defer {
            realtimeDebounceTask?.cancel()
            realtimeDebounceTask = nil
            realtimeRefreshPending = false
        }
        guard BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) else { return }

        if !hasOpenDraftEditor { await refresh() }
        while BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        ) {
            guard let ownerID = contractListOwnerID else {
                guard await waitForRealtimeRetry() else { return }
                await refresh()
                continue
            }

            do {
                let client = try CosignBackend.client
                let currentOwnerID = client.auth.currentSession?.user.id
                guard currentOwnerID == ownerID,
                      ownerID == contractAuthOwnerID,
                      !Task.isCancelled else {
                    if !hasOpenDraftEditor { await refresh() }
                    continue
                }

                let channel = client.channel(
                    InAppNotificationRealtimeContract.topic(for: ownerID)
                ) { config in
                    config.isPrivate = true
                }
                let updates = channel.broadcastStream(
                    event: InAppNotificationRealtimeContract.event
                )
                let reconnects = channel.statusChange
                let reconnectTask = Task { @MainActor in
                    var hasSubscribed = false
                    for await status in reconnects {
                        guard BrandContractRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        if case .subscribed = status {
                            if hasSubscribed {
                                let authenticatedOwnerID = client.auth.currentSession?.user.id
                                guard authenticatedOwnerID == ownerID,
                                      contractAuthOwnerID == ownerID,
                                      contractListOwnerID == ownerID else {
                                    if !hasOpenDraftEditor { await refresh() }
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
                                nanoseconds: BrandContractRealtimeRefreshPolicy.reconnectGraceNanoseconds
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
                        guard BrandContractRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
                            hasSubscribed: hasSubscribed,
                            isStillUnsubscribed: stillUnsubscribed,
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ), contractAuthOwnerID == ownerID,
                           contractListOwnerID == ownerID,
                           let currentOwnerID = client.auth.currentSession?.user.id,
                           currentOwnerID == ownerID else { continue }

                        await client.removeChannel(channel)
                        realtimeConnectionGeneration += 1
                        return
                    }
                }

                var fallbackTask: Task<Void, Never>?
                do {
                    try await channel.subscribeWithError()
                    guard BrandContractRealtimeRefreshPolicy.shouldListen(
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ), client.auth.currentSession?.user.id == ownerID,
                       contractAuthOwnerID == ownerID else {
                        reconnectTask.cancel()
                        await client.removeChannel(channel)
                        return
                    }

                    fallbackTask = Task { @MainActor in
                        while BrandContractRealtimeRefreshPolicy.shouldListen(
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
                            guard BrandContractRealtimeRefreshPolicy.shouldListen(
                                isSceneActive: scenePhase == .active,
                                isCancelled: Task.isCancelled
                            ) else { return }
                            let authenticatedOwnerID = client.auth.currentSession?.user.id
                            guard authenticatedOwnerID == ownerID,
                                  contractAuthOwnerID == ownerID else {
                                if !hasOpenDraftEditor { await refresh() }
                                return
                            }
                            scheduleRealtimeRefresh()
                        }
                    }

                    // Re-read after joining so a change between the initial
                    // list request and the private owner channel cannot be lost.
                    if !hasOpenDraftEditor { await refresh() }

                    for await _ in updates {
                        guard BrandContractRealtimeRefreshPolicy.shouldListen(
                            isSceneActive: scenePhase == .active,
                            isCancelled: Task.isCancelled
                        ) else { break }
                        let authenticatedOwnerID = client.auth.currentSession?.user.id
                        guard authenticatedOwnerID == ownerID,
                              contractAuthOwnerID == ownerID else {
                            if !hasOpenDraftEditor { await refresh() }
                            break
                        }
                        scheduleRealtimeRefresh()
                    }
                } catch {
                    // Pull-to-refresh and the periodic fallback keep contracts
                    // current when Realtime is unavailable.
                }
                fallbackTask?.cancel()
                reconnectTask.cancel()
                await client.removeChannel(channel)
            } catch {
                // Authentication and Realtime can recover without a restart.
            }

            guard await waitForRealtimeRetry() else { return }
            if !hasOpenDraftEditor { await refresh() }
        }
    }

    @MainActor private func scheduleRealtimeRefresh() {
        realtimeRefreshPending = true
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = Task { @MainActor in
            do {
                try await Task.sleep(
                    nanoseconds: BrandContractRealtimeRefreshPolicy.invalidationDebounceNanoseconds
                )
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await flushPendingRealtimeRefresh()
        }
    }

    @MainActor private func flushPendingRealtimeRefresh() async {
        guard realtimeRefreshPending,
              BrandContractRealtimeRefreshPolicy.canRefresh(
                  isSceneActive: scenePhase == .active,
                  isCancelled: Task.isCancelled,
                  isLoading: loading,
                  isLoadingMore: loadingMore,
                  hasOpenDraftEditor: hasOpenDraftEditor
              ) else { return }
        realtimeRefreshPending = false
        realtimeDebounceTask = nil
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
        return BrandContractRealtimeRefreshPolicy.shouldListen(
            isSceneActive: scenePhase == .active,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        contractAuthOwnerID = client.auth.currentSession?.user.id

        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            if event == .initialSession {
                let previousOwnerID = contractAuthOwnerID
                if BrandContractAuthContextPolicy.shouldReset(
                    previousOwnerID: previousOwnerID,
                    nextOwnerID: nextOwnerID
                ) {
                    contractAuthOwnerID = nextOwnerID
                    resetForIdentityChange()
                    await refresh()
                } else {
                    contractAuthOwnerID = nextOwnerID
                }
                continue
            }
            guard BrandContractAuthContextPolicy.shouldReset(
                previousOwnerID: contractAuthOwnerID,
                nextOwnerID: nextOwnerID
            ) else { continue }
            contractAuthOwnerID = nextOwnerID
            resetForIdentityChange()
            await refresh()
        }
    }

    @MainActor private func resetForIdentityChange() {
        generation += 1
        contractListOwnerID = nil
        realtimeConnectionGeneration += 1
        realtimeDebounceTask?.cancel()
        realtimeDebounceTask = nil
        realtimeRefreshPending = false
        clearPrivateContracts()
        loading = true
        failed = false
    }

    @MainActor private func clearContractsAfterAccessDenial() {
        generation += 1
        realtimeRefreshPending = false
        clearPrivateContracts()
        loading = false
        failed = true
    }

    @MainActor private func clearAgreementAfterAccessLoss(_ dealID: UUID) {
        guard editingCard?.deal_id == dealID else { return }
        generation += 1
        loading = false
        loadingMore = false
        contracts.removeAll { $0.deal_id == dealID }
        if focusedDealID == dealID { focusedDealID = nil }
        realtimeRefreshPending = true
        editingCard = nil
        templateDraft = nil
    }

    @MainActor private func clearPrivateContracts() {
        contractIdentityRevision += 1
        contracts = []
        cursor = nil
        loadedWorkspaceID = nil
        loadingMore = false
        moreFailed = false
        focusedDealID = nil
        handledInitialDealID = nil
        editingCard = nil
        openAgreement = nil
        templateDraft = nil
        templateToApply = nil
        billingScope = nil
    }

    private func reloadCard(_ dealID: UUID) async -> BrandContractCard? {
        let request = generation
        guard let ownerID = contractListOwnerID else { return nil }
        let requestedWorkspaceID = workspaceID
        do {
            guard brandContractsActiveOwnerID() == ownerID else {
                await refresh()
                return nil
            }
            let page = try await BrandContractsService.list(
                workspaceID: requestedWorkspaceID, expectedActorID: ownerID
            )
            guard await acceptsListResponse(
                ownerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) else {
                if request == generation { await refresh() }
                return nil
            }
            var refreshedContracts = page.contracts
            var nextCursor = page.nextCursor
            while !refreshedContracts.contains(where: { $0.deal_id == dealID }),
                  let currentCursor = nextCursor {
                let nextPage = try await BrandContractsService.list(
                    workspaceID: requestedWorkspaceID, expectedActorID: ownerID,
                    before: currentCursor
                )
                guard await acceptsListResponse(
                    ownerID: ownerID,
                    workspaceID: requestedWorkspaceID,
                    request: request
                ) else {
                    if request == generation { await refresh() }
                    return nil
                }
                let existing = Set(refreshedContracts.map(\.deal_id))
                refreshedContracts.append(contentsOf: nextPage.contracts.filter {
                    !existing.contains($0.deal_id)
                })
                nextCursor = nextPage.nextCursor
            }
            guard await acceptsListResponse(
                ownerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) else {
                if request == generation { await refresh() }
                return nil
            }
            contracts = refreshedContracts
            cursor = nextCursor
            loadedWorkspaceID = requestedWorkspaceID
            failed = false
            loading = false
            let visibleCard = refreshedContracts.first { $0.deal_id == dealID }
            if visibleCard == nil { clearAgreementAfterAccessLoss(dealID) }
            return visibleCard
        } catch {
            guard request == generation, requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return nil }
            if await reconcileOwnerAfterRejectedRequest(
                expectedOwnerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) { return nil }
            if BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) == .workspace {
                clearContractsAfterAccessDenial()
                return nil
            }
            failed = true
            loading = false
            return nil
        }
    }

    private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        let request = generation
        guard let ownerID = contractListOwnerID else { return }
        let requestedWorkspaceID = workspaceID
        loadingMore = true
        moreFailed = false
        do {
            let currentOwnerID = brandContractsActiveOwnerID()
            guard request == generation else { return }
            guard currentOwnerID == ownerID else {
                loadingMore = false
                await refresh()
                return
            }
            let page = try await BrandContractsService.list(
                workspaceID: workspaceID, expectedActorID: ownerID, before: cursor
            )
            let acceptsResponse = await acceptsListResponse(
                ownerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            )
            guard request == generation else { return }
            guard acceptsResponse else {
                loadingMore = false
                await refresh()
                return
            }
            let existing = Set(contracts.map(\.deal_id))
            contracts.append(contentsOf: page.contracts.filter { !existing.contains($0.deal_id) })
            self.cursor = page.nextCursor
        } catch {
            guard request == generation else { return }
            if await reconcileOwnerAfterRejectedRequest(
                expectedOwnerID: ownerID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) { return }
            if BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) == .workspace {
                clearContractsAfterAccessDenial()
                return
            }
            moreFailed = true
        }
        guard request == generation else { return }
        loadingMore = false
        await flushPendingRealtimeRefresh()
    }

    private func statePanel(_ message: String, systemImage: String? = nil) -> some View {
        VStack(spacing: 9) {
            if message.localizedCaseInsensitiveContains("loading") {
                ProgressView().tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: systemImage ?? "doc.text.magnifyingglass")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(systemImage == nil
                        ? (dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                        : (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk))
                    .accessibilityHidden(true)
            }
            Text(message).font(.subheadline.weight(.medium)).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
        .cosignBrandCard(isDark: dark, padding: 16, cornerRadius: 18)
        .accessibilityElement(children: .combine)
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(spacing: 9) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                .accessibilityHidden(true)
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.subheadline).foregroundStyle(muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if campaignReady {
                emptyNextAction("View campaigns", action: onOpenCampaigns) {
                    BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
                }
            } else if creatorsReady {
                emptyNextAction("Browse creators", action: onOpenCreators) {
                    BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .cosignBrandCard(isDark: dark, padding: 22, cornerRadius: 19)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func emptyNextAction<Destination: View>(
        _ title: String, action: (() -> Void)?,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) {
                Label(title, systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        } else {
            NavigationLink(destination: destination()) {
                Label(title, systemImage: "arrow.up.right")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        }
    }

    private func compensation(_ contract: BrandContractCard) -> String {
        var values: [String] = []
        values.append(contract.flat_pay_minor.map {
            "Flat fee " + formatMoney($0, currency: contract.currency_code)
        } ?? "Amount not set on the campaign")
        if let commission = nonempty(contract.commission_terms) { values.append(commission) }
        return values.joined(separator: " · ")
    }

    private func formatMoney(_ minor: Int64, currency: String?) -> String {
        guard let currency, currency.count == 3 else { return "Amount unavailable" }
        return DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)
    }

    private func deadline(_ value: String?) -> String {
        guard let value, let date = parseDate(value) else { return "not set" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func parseDate(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func typeTint(_ type: CosignCampaignType) -> Color {
        switch type {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    private var sectionRule: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private func stateTint(_ state: BrandContractState) -> Color {
        switch state {
        case .draftGenerated, .brandReview:
            dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent
        case .sent, .creatorReview, .negotiating:
            Color(red: 0.24, green: 0.45, blue: 0.69)
        case .signed, .completedArchive:
            Color(red: 0.19, green: 0.52, blue: 0.38)
        case .superseded, .withdrawnPreStart, .voided:
            muted
        }
    }

}

// Opens the exact draft created by the accept-application RPC. The list RPC
// remains responsible for workspace authorization and returns only real deals.
struct BrandAcceptedContractHandoffView: View {
    let dealID: UUID
    let workspaceID: UUID
    var expectedOwnerID: UUID? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var card: BrandContractCard?
    @State private var cardWorkspaceID: UUID?
    @State private var loading = true
    @State private var unavailable = false
    @State private var loadGeneration = 0
    @State private var contractAuthOwnerID: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var requestContextID: String {
        "\(workspaceID.uuidString):\(dealID.uuidString):\(expectedOwnerID?.uuidString ?? "")"
    }
    private var activeHandoffOwnerID: UUID? {
        let ownerID = brandContractsActiveOwnerID()
        return expectedOwnerID == nil || expectedOwnerID == ownerID ? ownerID : nil
    }
    private var currentCard: BrandContractCard? {
        guard cardWorkspaceID == workspaceID, card?.deal_id == dealID, let ownerID = activeHandoffOwnerID,
              contractAuthOwnerID == ownerID else { return nil }
        return card
    }

    var body: some View {
        Group {
            if let card = currentCard, card.isEditableDraft, agreementToolsReady {
                BrandContractDraftEditor(
                    workspaceID: workspaceID,
                    card: card,
                    template: nil,
                    expectedActorID: contractAuthOwnerID,
                    onReload: { requestedDealID in
                        await reloadCard(requestedDealID)
                    },
                    onSaved: {
                        await refresh()
                    }
                )
            } else {
                statusView
            }
        }
        .task(id: requestContextID) {
            await refresh()
        }
        .task(id: "\(requestContextID)-\(loadGeneration)-\(currentCard != nil)-\(scenePhase == .active)") {
            guard scenePhase == .active, currentCard != nil, let ownerID = contractAuthOwnerID else { return }
            let request = loadGeneration
            await monitorBrandContractAccess(workspaceID: workspaceID, dealID: dealID, ownerID: ownerID) { _ in
                guard request == loadGeneration, contractAuthOwnerID == ownerID else { return }
                hideUnavailableAgreement()
            }
        }
        .task { await watchAuthChanges() }
    }

    private var statusView: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    if loading {
                        ProgressView("Opening draft terms…")
                            .tint(CosignTheme.selectionAccent(isDark: dark))
                            .frame(maxWidth: .infinity, minHeight: 150)
                    } else {
                        if let card = currentCard {
                            Text("Agreement status")
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                            Label(card.contract_state.brandDisplayTitle,
                                  systemImage: card.contract_state == .signed
                                    ? "checkmark.seal.fill" : "doc.text")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier("brand.accepted-handoff.contract-status")
                            Text(CosignBackend.isProduction
                                 ? "This deal is saved with the accepted application."
                                 : currentDealStatusMessage(for: card))
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            if CosignBackend.dealPaymentRecordsEnabled, let actorID = contractAuthOwnerID {
                                DealPaymentRecordsView(dealID: card.deal_id, expectedOwnerID: actorID)
                            }
                            if agreementToolsReady, let actorID = contractAuthOwnerID,
                               activeHandoffOwnerID == actorID {
                                BrandSavedSendReceipt(dealID: card.deal_id, actorID: actorID)
                                    .id(actorID)
                                if card.hasSignedCopy {
                                    SignedDealContractCopyView(
                                        dealID: card.deal_id, expectedVersion: card.contract_version,
                                        expectedOwnerID: actorID
                                    )
                                }
                            }
                            if CosignBackend.dealCommunicationEnabled(.brandInbox),
                               let actorID = contractAuthOwnerID,
                               (try? CosignBackend.client.auth.currentSession?.user.id) == actorID {
                                NavigationLink {
                                    DealConversationView(
                                        dealID: card.deal_id,
                                        counterpartyName: card.creator_display_name,
                                        campaignTitle: card.campaign_title ?? "Campaign",
                                        deliverablesRole: .brand,
                                        contractWorkspaceID: workspaceID
                                    )
                                } label: {
                                    Label("Message creator", systemImage: "bubble.left.and.bubble.right")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("brand.accepted-handoff.conversation")
                            }
                            if CosignBackend.isProduction, DealDeliverablesView.isEnabled(for: .brand),
                               let actorID = contractAuthOwnerID,
                               (try? CosignBackend.client.auth.currentSession?.user.id) == actorID {
                                NavigationLink {
                                    DealDeliverablesView(
                                        dealID: card.deal_id, role: .brand, standalone: true,
                                        dealStage: CosignDealStage(rawValue: card.deal_stage.rawValue)
                                    )
                                } label: {
                                    Label("View deliverables", systemImage: "checklist")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("brand.accepted-handoff.deliverables")
                            }
                        } else {
                            Text(unavailable ? "Draft terms unavailable" : "Draft terms couldn’t load")
                                .font(.system(.title3, design: .rounded, weight: .bold))
                                .foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                            Text(unavailable
                                 ? "Saved terms aren’t available for this deal with your current workspace access."
                                 : "Try again to open the saved terms.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            Button(unavailable ? "Reload deal status" : "Try again") {
                                Task { await refresh() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(CosignTheme.selectionAccent(isDark: dark))
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .accessibilityIdentifier("brand.accepted-handoff.retry")
                        }
                        if DealCompletionDisputeAvailability.participantReady,
                           let actorID = contractAuthOwnerID, activeHandoffOwnerID == actorID {
                            let stage = currentCard.flatMap { CosignDealStage(rawValue: $0.deal_stage.rawValue) }
                            if stage.map(DealCompletionWorkspaceView.isRelevant) ?? true {
                                DealCompletionWorkspaceView(
                                    dealID: dealID, workspaceID: workspaceID, expectedOwnerID: actorID,
                                    observedStage: stage
                                )
                            }
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background { CosignWorkspaceBackground(isDark: dark) }
            .navigationTitle(CosignBackend.isProduction || currentCard?.isEditableDraft == false
                             ? "Deal status" : "Draft terms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Done") { dismiss() }.frame(minWidth: 44, minHeight: 44)
                }
            }
        }
    }

    private var agreementToolsReady: Bool {
        !CosignBackend.isProduction || CosignBackend.dealAgreementsEnabled
    }

    @MainActor private func refresh() async {
        loadGeneration += 1
        var request = loadGeneration
        let requestedDealID = dealID
        let requestedWorkspaceID = workspaceID
        card = nil
        cardWorkspaceID = nil
        loading = true
        unavailable = false
        var requestedOwnerID: UUID?
        do {
            guard let ownerID = activeHandoffOwnerID else {
                throw BrandContractsError.ownerChanged
            }
            guard request == loadGeneration,
                  requestedDealID == dealID,
                  requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            requestedOwnerID = ownerID
            if BrandContractAuthContextPolicy.shouldReset(
                previousOwnerID: contractAuthOwnerID,
                nextOwnerID: ownerID
            ) {
                contractAuthOwnerID = ownerID
                resetForIdentityChange()
                request = loadGeneration
            } else {
                contractAuthOwnerID = ownerID
            }
            let found = try await BrandContractsService.get(
                workspaceID: requestedWorkspaceID,
                dealID: requestedDealID,
                expectedActorID: ownerID
            )
            guard await acceptsHandoffResponse(
                ownerID: ownerID,
                dealID: requestedDealID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) else {
                _ = await reconcileOwnerAfterRejectedResponse(
                    expectedOwnerID: ownerID,
                    dealID: requestedDealID,
                    workspaceID: requestedWorkspaceID,
                    request: request
                )
                return
            }
            guard let found else {
                hideUnavailableAgreement()
                return
            }
            cardWorkspaceID = requestedWorkspaceID
            card = found
            unavailable = !found.isEditableDraft
        } catch {
            guard request == loadGeneration,
                  requestedDealID == dealID,
                  requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return }
            if await reconcileOwnerAfterRejectedResponse(
                expectedOwnerID: requestedOwnerID,
                dealID: requestedDealID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) { return }
            card = nil
            unavailable = BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) != nil
        }
        guard request == loadGeneration,
              requestedDealID == dealID,
              requestedWorkspaceID == workspaceID,
              !Task.isCancelled else { return }
        loading = false
    }

    @MainActor private func acceptsHandoffResponse(
        ownerID: UUID,
        dealID requestedDealID: UUID,
        workspaceID requestedWorkspaceID: UUID,
        request: Int
    ) async -> Bool {
        guard BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: contractAuthOwnerID,
            expectedDealID: requestedDealID,
            currentDealID: dealID,
            expectedWorkspaceID: requestedWorkspaceID,
            currentWorkspaceID: workspaceID,
            requestGeneration: request,
            currentGeneration: loadGeneration,
            isCancelled: Task.isCancelled
        ), let authenticatedOwnerID = activeHandoffOwnerID else {
            return false
        }
        return BrandContractHandoffResponsePolicy.acceptsResponse(
            expectedOwnerID: ownerID,
            currentOwnerID: authenticatedOwnerID,
            expectedDealID: requestedDealID,
            currentDealID: dealID,
            expectedWorkspaceID: requestedWorkspaceID,
            currentWorkspaceID: workspaceID,
            requestGeneration: request,
            currentGeneration: loadGeneration,
            isCancelled: Task.isCancelled
        )
    }

    @MainActor private func reconcileOwnerAfterRejectedResponse(
        expectedOwnerID: UUID?,
        dealID requestedDealID: UUID,
        workspaceID requestedWorkspaceID: UUID,
        request: Int
    ) async -> Bool {
        guard request == loadGeneration,
              requestedDealID == dealID,
              requestedWorkspaceID == workspaceID,
              !Task.isCancelled else { return false }
        let currentOwnerID = activeHandoffOwnerID
        guard request == loadGeneration,
              requestedDealID == dealID,
              requestedWorkspaceID == workspaceID,
              !Task.isCancelled else { return false }
        guard currentOwnerID != expectedOwnerID || currentOwnerID != contractAuthOwnerID else {
            return false
        }
        contractAuthOwnerID = currentOwnerID
        resetForIdentityChange()
        if currentOwnerID == nil {
            loading = false
        } else {
            await refresh()
        }
        return true
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        contractAuthOwnerID = activeHandoffOwnerID

        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let ownerID = session?.user.id
            let nextOwnerID = expectedOwnerID == nil || expectedOwnerID == ownerID ? ownerID : nil
            if event == .initialSession {
                let previousOwnerID = contractAuthOwnerID
                if BrandContractAuthContextPolicy.shouldReset(
                    previousOwnerID: previousOwnerID,
                    nextOwnerID: nextOwnerID
                ) {
                    contractAuthOwnerID = nextOwnerID
                    resetForIdentityChange()
                    await refresh()
                } else {
                    contractAuthOwnerID = nextOwnerID
                }
                continue
            }
            guard BrandContractAuthContextPolicy.shouldReset(
                previousOwnerID: contractAuthOwnerID,
                nextOwnerID: nextOwnerID
            ) else { continue }
            contractAuthOwnerID = nextOwnerID
            resetForIdentityChange()
            await refresh()
        }
    }

    @MainActor private func resetForIdentityChange() {
        loadGeneration += 1
        card = nil
        cardWorkspaceID = nil
        unavailable = false
        loading = true
    }

    @MainActor private func hideUnavailableAgreement() {
        loadGeneration += 1
        card = nil
        cardWorkspaceID = nil
        unavailable = true
        loading = false
    }

    @MainActor private func reloadCard(_ requestedDealID: UUID) async -> BrandContractCard? {
        guard requestedDealID == dealID else { return nil }
        var request = loadGeneration
        let requestedWorkspaceID = workspaceID
        var requestedOwnerID: UUID?
        do {
            guard let ownerID = activeHandoffOwnerID else {
                throw BrandContractsError.ownerChanged
            }
            guard request == loadGeneration,
                  requestedDealID == dealID,
                  requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return nil }
            requestedOwnerID = ownerID
            if BrandContractAuthContextPolicy.shouldReset(
                previousOwnerID: contractAuthOwnerID,
                nextOwnerID: ownerID
            ) {
                contractAuthOwnerID = ownerID
                resetForIdentityChange()
                request = loadGeneration
            } else {
                contractAuthOwnerID = ownerID
            }
            let found = try await BrandContractsService.get(
                workspaceID: requestedWorkspaceID,
                dealID: requestedDealID,
                expectedActorID: ownerID
            )
            guard await acceptsHandoffResponse(
                ownerID: ownerID,
                dealID: requestedDealID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) else {
                _ = await reconcileOwnerAfterRejectedResponse(
                    expectedOwnerID: ownerID,
                    dealID: requestedDealID,
                    workspaceID: requestedWorkspaceID,
                    request: request
                )
                return nil
            }
            guard let found else {
                hideUnavailableAgreement()
                return nil
            }
            cardWorkspaceID = requestedWorkspaceID
            card = found
            unavailable = !found.isEditableDraft
            return found
        } catch {
            guard request == loadGeneration,
                  requestedDealID == dealID,
                  requestedWorkspaceID == workspaceID,
                  !Task.isCancelled else { return nil }
            if await reconcileOwnerAfterRejectedResponse(
                expectedOwnerID: requestedOwnerID,
                dealID: requestedDealID,
                workspaceID: requestedWorkspaceID,
                request: request
            ) { return nil }
            if BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) != nil {
                hideUnavailableAgreement()
            }
            return nil
        }
    }

    private func currentDealStatusMessage(for card: BrandContractCard) -> String {
        if let paymentDisclosure = card.deal_stage.paymentDisclosure {
            return "\(paymentDisclosure.title). \(paymentDisclosure.detail)"
        }
        switch card.deal_stage {
        case .acceptedOrOutreach, .contractPending:
            return card.contract_state == .signed
                ? "The agreement is signed."
                : "No signed agreement is active."
        case .signedPreStart:
            return "The agreement is signed. The Creator hasn’t started work yet."
        case .inProgress:
            return "The agreement is signed. Work is in progress."
        case .creatorMarkedComplete:
            return "Submitted work is waiting for Brand review."
        case .brandDispute:
            return "Delivery review is in progress."
        case .approved:
            return "Work approved. The Brand can record the signed payment obligation next. Payment status shows whether checkout is available; keep payment in Cosign."
        case .paymentDue:
            return "Payment is due under the signed terms. Check Payment status for checkout eligibility; keep payment in Cosign."
        case .paymentInProgress:
            return "Payment is marked in progress. Cosign cannot verify the transfer."
        case .completed:
            return "Deal complete. Cosign does not verify whether the campaign payment was transferred."
        case .readOnlyArchive:
            return "This deal is archived."
        }
    }
}

private struct BrandSavedSendReceipt: View {
    let dealID: UUID
    let actorID: UUID

    @State private var attempt: DealContractBrandSendAttempt?
    @State private var checking = false
    @State private var message: String?

    private var isCurrentOwner: Bool {
        brandContractsActiveOwnerID() == actorID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let message {
                Text(message)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if attempt != nil {
                Button(checking ? "Checking…" : "Check saved send") {
                    Task { await checkReceipt() }
                }
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(checking)
            }
        }
        .task(id: dealID) {
            guard isCurrentOwner else { return }
            attempt = try? DealContractBrandSendAttemptStore.load(userID: actorID, dealID: dealID)
            await checkReceipt()
        }
    }

    private func checkReceipt() async {
        guard !checking, isCurrentOwner, let attempt,
              let session = EmailAuthService.activeRecoveryIdentity,
              session.ownerID == actorID, session.sessionID != nil else { return }
        checking = true
        defer { checking = false }
        let confirmed = try? await DealContractLifecycleService.hasReceipt(for: attempt, expectedSession: session)
        guard !Task.isCancelled, self.attempt == attempt, EmailAuthService.activeRecoveryIdentity == session else {
            return
        }
        switch confirmed {
        case true?:
            do {
                try DealContractBrandSendAttemptStore.clear(attempt)
                self.attempt = nil
                message = "Agreement sent."
            } catch {
                message = "Agreement sent. Check again to clear the saved send."
            }
        case false?:
            message = "Cosign has no receipt for this saved send."
        case nil:
            message = "The saved send couldn’t be confirmed yet."
        }
    }
}

private struct BrandContractDraftEditor: View {
    let workspaceID: UUID
    let card: BrandContractCard
    let template: BrandContractTemplate?
    let expectedActorID: UUID?
    let onReload: (UUID) async -> BrandContractCard?
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var baseVersion: Int
    @State private var schedule: BrandContractPaymentSchedule?
    @State private var installmentCount = 2
    @State private var firstInstallmentDate = Calendar.current.date(
        byAdding: .day, value: 7, to: .now
    ) ?? .now
    @State private var installmentAmountInputs: [String] = []
    @State private var installmentDeliverableSelections: [[UUID]] = []
    @State private var dealDeliverables: [DealDeliverable] = []
    @State private var dealDeliverablesFailed = false
    @State private var savedPaymentInstallments: [BrandContractInstallmentTerm] = []
    @State private var paymentPlanLoaded = false
    @State private var additionalTerms: String
    @State private var savedSchedule: BrandContractPaymentSchedule?
    @State private var savedAdditionalTerms: String
    @State private var pendingAttempt: BrandContractDraftAttempt?
    @State private var draftSaveRecoveryBlocked = false
    @State private var saving = false
    @State private var lifecycleStatus: DealContractLifecycleStatus?
    @State private var lifecycleLoading = true
    @State private var lifecycleError: String?
    @State private var lifecycleActorUserID: UUID?
    @State private var lifecycleActorSession: EmailRecoverySessionPolicy.Identity?
    @State private var lifecycleRequest = 0
    @State private var campaignSnapshotMismatch = false
    @State private var brandSendAttempt: DealContractBrandSendAttempt?
    @State private var confirmingClearSavedSend = false
    @State private var sending = false
    @State private var signatureDraft = DealContractSignatureDraft()
    @State private var locked = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var confirmDiscardChanges = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var surface: AnyShapeStyle {
        dark ? AnyShapeStyle(CosignTheme.darkSurface) : AnyShapeStyle(CosignTheme.contentGlassWash)
    }
    private var hasLocalDraftEdits: Bool {
        schedule != savedSchedule ||
            (paymentPlanLoaded && paymentInstallments != savedPaymentInstallments) ||
            additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines) != savedAdditionalTerms
    }
    private var hasUnsavedDraftTerms: Bool { pendingAttempt != nil || hasLocalDraftEdits }
    private var paymentInstallments: [BrandContractInstallmentTerm] {
        BrandContractInstallmentPlanRules.makeDueDates(
            schedule: schedule,
            count: installmentCount,
            firstDueDate: firstInstallmentDate
        ).enumerated().map { index, date in
            BrandContractInstallmentTerm(
                sequence: index + 1,
                amount_minor: index < installmentAmountInputs.count
                    ? (BrandContractInstallmentPlanRules.amountMinor(
                        from: installmentAmountInputs[index], currencyCode: card.currency_code
                    ) ?? 0)
                    : 0,
                due_on: date,
                deliverable_ids: index < installmentDeliverableSelections.count
                    ? installmentDeliverableSelections[index] : []
            )
        }
    }
    private var paymentPlanIsValid: Bool {
        guard let schedule else { return false }
        if schedule == .onCompletion { return true }
        return BrandContractInstallmentPlanRules.isValid(
            paymentInstallments,
            schedule: schedule,
            totalMinor: card.flat_pay_minor,
            availableDeliverableIDs: Set(dealDeliverables.map(\.deliverable_id))
        )
    }
    private var installmentDateCanBeSaved: Bool {
        schedule == .onCompletion || BrandContractInstallmentPlanRules.canSaveFirstDueDate(firstInstallmentDate)
    }
    private var draftPlanCanBeSaved: Bool {
        pendingAttempt != nil || (paymentPlanIsValid && installmentDateCanBeSaved)
    }
    private var draftWriteContextIsCurrent: Bool {
        guard card.isEditableDraft, paymentPlanLoaded, !lifecycleLoading,
              !locked, !saving, !sending, !draftSaveRecoveryBlocked,
              let expectedActorID, lifecycleActorUserID == expectedActorID,
              brandContractsActiveOwnerID() == expectedActorID,
              let status = lifecycleStatus, status.contract_state == .draftGenerated,
              status.blocker_code != "brand_spend_permission_required" else { return false }
        return true
    }
    private var canEditDraftTerms: Bool {
        draftWriteContextIsCurrent && pendingAttempt == nil && !campaignSnapshotMismatch
            && lifecycleStatus?.contract_version == baseVersion
    }
    private var canSaveDraftTerms: Bool {
        draftWriteContextIsCurrent && (pendingAttempt != nil || canEditDraftTerms)
            && schedule != nil && additionalTerms.unicodeScalars.count <= 5000 && draftPlanCanBeSaved
    }
    private var paymentReadiness: BrandContractPaymentReadiness {
        BrandContractPaymentReadiness.evaluate(
            schedule: schedule,
            flatPayMinor: card.flat_pay_minor,
            currencyCode: card.currency_code,
            commissionTerms: card.commission_terms
        )
    }
    private var paymentReadinessTitle: String {
        switch paymentReadiness {
        case .chooseSchedule: "Schedule needed"
        case .commissionUnsupported: "Commission not tracked"
        case .flatFeeRequired: "Flat fee required"
        case .currencyRequired: "Currency required"
        case .compatible: "Eligible after approval"
        }
    }
    private var canSendCurrentDraft: Bool {
        guard card.isEditableDraft, !lifecycleLoading, !saving, !sending, !locked,
              !draftSaveRecoveryBlocked,
              let review = currentBrandSignatureReview, let status = lifecycleStatus,
              brandSendAttempt?.matches(status) != false,
              let signature = signatureDraft.confirmedSignature(for: review) else {
            return false
        }
        return paymentReadiness.isCompatible
            && paymentPlanIsValid
            && (brandSendAttempt == nil || brandSendAttempt?.signatureValue == signature)
    }

    private var currentBrandSignatureReview: DealContractSignatureReview? {
        guard let session = lifecycleActorSession, isCurrentSigningSession(session),
              !campaignSnapshotMismatch, !hasUnsavedDraftTerms,
              let status = lifecycleStatus, status.contract_version == baseVersion else { return nil }
        return DealContractSignatureReview(brandDraft: status)
    }

    private func isCurrentSigningSession(_ session: EmailRecoverySessionPolicy.Identity) -> Bool {
        session.sessionID != nil && session.ownerID == expectedActorID
            && EmailAuthService.activeRecoveryIdentity == session
    }

    private func signatureInput<Value>(
        for review: DealContractSignatureReview, session: EmailRecoverySessionPolicy.Identity,
        _ keyPath: WritableKeyPath<DealContractSignatureDraft, Value>
    ) -> Binding<Value> {
        Binding(
            get: { signatureDraft[keyPath: keyPath] },
            set: { value in
                guard !lifecycleLoading, !sending, lifecycleActorSession == session,
                      currentBrandSignatureReview == review else { return }
                signatureDraft.refresh(for: review)
                signatureDraft[keyPath: keyPath] = value
            }
        )
    }

    init(workspaceID: UUID, card: BrandContractCard, template: BrandContractTemplate? = nil,
         expectedActorID: UUID?,
         onReload: @escaping (UUID) async -> BrandContractCard?,
         onSaved: @escaping () async -> Void) {
        self.workspaceID = workspaceID
        let compatibleTemplate = template.flatMap {
            $0.campaign_kind == card.campaign_kind ? $0 : nil
        }
        self.card = card
        self.template = compatibleTemplate
        self.expectedActorID = expectedActorID
        self.onReload = onReload
        self.onSaved = onSaved
        _baseVersion = State(initialValue: card.contract_version)
        _schedule = State(initialValue: compatibleTemplate?.payment_schedule ?? card.payment_schedule)
        _additionalTerms = State(initialValue:
            compatibleTemplate?.additional_terms ?? card.additional_terms ?? "")
        _savedSchedule = State(initialValue: card.payment_schedule)
        _savedAdditionalTerms = State(initialValue:
            card.additional_terms?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        _notice = State(initialValue: compatibleTemplate == nil ? nil :
            "Template values copied. Review and save this private draft to keep the changes.")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    draftHeader

                    if let lifecycleStatus, let lifecycleActorUserID,
                       lifecycleStatus.contract_state == .signed
                        || lifecycleStatus.contract_state == .completedArchive {
                        SignedDealContractCopyView(
                            dealID: card.deal_id, expectedVersion: lifecycleStatus.contract_version,
                            expectedOwnerID: lifecycleActorUserID
                        )
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Accepted campaign terms")
                            .font(.system(.title3, design: .rounded, weight: .bold))
                            .tracking(-0.25)
                            .foregroundStyle(ink)
                            .padding(.bottom, 7)
                            .accessibilityAddTraits(.isHeader)
                        termRow("Campaign fee", value: card.flat_pay_minor.map {
                            amount($0, currency: card.currency_code)
                        } ?? "Not set on the campaign")
                        termRow("Commission", value: card.commission_terms ?? "Not set on the campaign")
                        termRow("Videos and deliverables", value: card.deliverables_summary ?? "Not set on the campaign")
                        termRow("Term", value: "Due " + dueDate(card.due_at))
                    }
                    .padding(.vertical, 14)
                    .overlay(alignment: .top) { sectionRule }
                    .overlay(alignment: .bottom) { sectionRule }

                    if CosignBackend.dealPaymentRecordsEnabled, let expectedActorID,
                       brandContractsActiveOwnerID() == expectedActorID {
                        DealPaymentRecordsView(dealID: card.deal_id, expectedOwnerID: expectedActorID)
                    }

                    if let campaignTerms = lifecycleStatus?.commercial_terms {
                        DealContractCampaignSnapshotView(
                            terms: campaignTerms,
                            title: "Scope copied from the campaign listing",
                            ink: ink,
                            muted: muted,
                            accent: accent
                        )
                        .padding(.vertical, 14)
                        .overlay(alignment: .top) { sectionRule }
                        .overlay(alignment: .bottom) { sectionRule }
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("Draft terms")
                            .font(.system(.title3, design: .rounded, weight: .bold))
                            .tracking(-0.25)
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("You can edit the payment schedule, its installments, and additional notes.")
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, 2)
                        Text("Payment schedule")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Picker("Payment schedule", selection: draftInputBinding($schedule)) {
                            Text("Choose a schedule").tag(nil as BrandContractPaymentSchedule?)
                            ForEach(BrandContractPaymentSchedule.allCases) { option in
                                Text(option.title).tag(Optional(option))
                            }
                        }
                        .pickerStyle(.menu)
                        .disabled(!canEditDraftTerms)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).frame(minHeight: 48)
                        .background(surface, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                            dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                        ))
                        if let schedule, schedule != .onCompletion {
                            installmentPlanEditor(schedule)
                        }
                        paymentReadinessDisclosure
                        if schedule == nil {
                            Text("Choose a schedule to save this draft.")
                                .font(.caption)
                                .foregroundStyle(muted)
                        }
                        Text("Anything else the Creator should know")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            .padding(.top, 5)
                        TextEditor(text: draftInputBinding($additionalTerms))
                            .frame(minHeight: 120).scrollContentBackground(.hidden)
                            .padding(7).background(surface, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                                dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                            ))
                            .disabled(!canEditDraftTerms)
                            .accessibilityLabel("Anything else the Creator should know")
                        Text("\(additionalTerms.unicodeScalars.count)/5000 characters")
                            .font(.caption2)
                            .foregroundStyle(additionalTerms.unicodeScalars.count > 5000
                                ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                : muted)
                        if additionalTerms.unicodeScalars.count > 5000 {
                            Text("Additional notes must be 5,000 characters or fewer.")
                                .font(.caption)
                                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 14)
                    .overlay(alignment: .top) { sectionRule }
                    .overlay(alignment: .bottom) { sectionRule }

                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.footnote.weight(.medium)).foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isStaticText)
                    }
                    if let notice {
                        Label(notice, systemImage: notice.hasPrefix("Saved as version")
                            ? "checkmark.circle.fill" : "info.circle")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let attempt = brandSendAttempt, let status = lifecycleStatus,
                       !attempt.matches(status) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Refresh to check the saved send, or clear it to continue.")
                                .font(.footnote)
                                .foregroundStyle(muted)
                            Button("Check saved send") {
                                Task { await refreshLifecycleStatus() }
                            }
                            .frame(minHeight: 44)
                            Button("Clear saved send", role: .destructive) {
                                confirmingClearSavedSend = true
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(lifecycleLoading || sending)
                    } else if let review = currentBrandSignatureReview, let session = lifecycleActorSession,
                       let consent = lifecycleStatus?.consent_statement {
                        let signatureKind = review.signatureKind
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Sign this agreement")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text(brandSendAttempt == nil
                                 ? "Signing records your signature with these exact terms and sends them to the Creator for review."
                                 : "Signature delivery is unconfirmed. Enter the original signature and accept the consent again to retry.")
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            TextField(signatureKind == .initials ? "Initials" : "Full name",
                                      text: signatureInput(for: review, session: session, \.signature))
                                .textContentType(signatureKind == .initials ? nil : .name)
                                .textInputAutocapitalization(signatureKind == .initials ? .characters : .words)
                                .autocorrectionDisabled()
                                .disabled(lifecycleLoading || sending)
                                .accessibilityLabel(signatureKind == .initials ? "Brand signer initials" : "Brand signer full name")
                                .accessibilityIdentifier("brand.contract.signature")
                                .padding(.horizontal, 12)
                                .frame(minHeight: 46)
                                .background(dark ? CosignTheme.darkSurface : CosignTheme.surface,
                                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(
                                    dark ? Color.white.opacity(0.18) : CosignTheme.softBorder, lineWidth: 1
                                ))
                            Toggle(isOn: signatureInput(for: review, session: session, \.consentAccepted)) {
                                Text(consent).font(.footnote).foregroundStyle(muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .disabled(lifecycleLoading || sending)
                            .tint(accent)
                            .accessibilityIdentifier("brand.contract.consent")
                        }
                        .padding(13)
                        .background(dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
                            dark ? Color.white.opacity(0.12) : CosignTheme.softBorder, lineWidth: 1
                        ))
                    }
                    if dynamicTypeSize.isAccessibilitySize {
                        draftActions
                    }
                }
                .padding(18).frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background { CosignWorkspaceBackground(isDark: dark) }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if !dynamicTypeSize.isAccessibilitySize {
                    draftActionDock
                }
            }
            .navigationTitle("Contract draft")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        if pendingAttempt != nil {
                            dismiss()
                        } else if hasLocalDraftEdits {
                            confirmDiscardChanges = true
                        } else {
                            dismiss()
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                        .disabled(saving || sending)
                    .accessibilityHint(pendingAttempt != nil
                        ? "Keeps the draft save available for retry."
                        : hasLocalDraftEdits
                        ? "Asks before discarding unsaved draft changes."
                        : "Closes this draft.")
                }
            }
            .interactiveDismissDisabled((hasLocalDraftEdits && pendingAttempt == nil) || saving || sending)
            .confirmationDialog(
                "Discard unsaved changes?",
                isPresented: $confirmDiscardChanges,
                titleVisibility: .visible
            ) {
                Button("Discard changes", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("Your draft changes haven’t been saved.")
            }
            .confirmationDialog("Clear saved send?", isPresented: $confirmingClearSavedSend) {
                Button("Clear saved send", role: .destructive) {
                    guard let attempt = brandSendAttempt,
                          attempt.actorUserID == lifecycleActorUserID,
                          let session = lifecycleActorSession, isCurrentSigningSession(session)
                    else { return }
                    do {
                        try DealContractBrandSendAttemptStore.clear(attempt)
                        brandSendAttempt = nil
                        signatureDraft.clearInput()
                    } catch {
                        errorMessage = "The saved send couldn’t be cleared. Try again."
                    }
                }
            } message: {
                Text("This removes the saved request from this device. Any send recorded by Cosign remains in the agreement history.")
            }
            .task(id: card.deal_id) { await refreshLifecycleStatus() }
            .task { await watchSigningSession() }
            .onChange(of: hasUnsavedDraftTerms) { _, hasChanges in
                if hasChanges { signatureDraft.clearInput() }
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active, !saving, !sending else { return }
                Task { await refreshLifecycleStatus() }
            }
        }
    }

    private func installmentPlanEditor(_ schedule: BrandContractPaymentSchedule) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Payment plan")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Stepper(value: installmentCountBinding, in: 2...BrandContractInstallmentPlanRules.maximumInstallments) {
                Text("\(installmentCount) payments")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(ink)
            }
            .disabled(!canEditDraftTerms)
            DatePicker(
                "First payment date",
                selection: draftInputBinding($firstInstallmentDate),
                in: BrandContractInstallmentPlanRules.datePickerMinimum(
                    savedFirstDueDate: savedPaymentInstallments.first.flatMap {
                        BrandContractInstallmentPlanRules.parseDate($0.due_on)
                    }
                )...,
                displayedComponents: .date
            )
            .font(.subheadline)
            .disabled(!canEditDraftTerms)
            VStack(spacing: 0) {
                ForEach(paymentInstallments) { installment in
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            installmentHeading(installment)
                            HStack(spacing: 8) {
                                installmentAmountInput(installment)
                                    .frame(maxWidth: .infinity)
                                Text(card.currency_code ?? "")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(muted)
                            }
                        }
                        .padding(.vertical, 3)
                    } else {
                        HStack(spacing: 12) {
                            installmentHeading(installment)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            installmentAmountInput(installment)
                                .frame(width: 104)
                            Text(card.currency_code ?? "")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(muted)
                        }
                        .padding(.vertical, 3)
                    }
                    deliverableCyclePicker(for: installment)
                    if installment.sequence < paymentInstallments.count {
                        Rectangle()
                            .fill(dark ? Color.white.opacity(0.08) : CosignTheme.lavenderWash)
                            .frame(height: 1)
                    }
                }
            }
            .padding(.horizontal, 11)
            .background(surface, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
            ))
            Text("Payments repeat \(schedule.title.lowercased()). Enter each amount; their total must match the campaign fee.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("Assign the work covered by each payment. A cycle becomes payable only after the Brand approves its assigned deliverables.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Allocated")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                Spacer()
                Text(amount(allocatedInstallmentTotal, currency: card.currency_code)
                    + " / " + amount(card.flat_pay_minor ?? 0, currency: card.currency_code))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(allocatedInstallmentTotal == card.flat_pay_minor
                        ? ink : CosignTheme.errorColor(isDark: dark))
            }
            .accessibilityElement(children: .combine)
            if !paymentPlanIsValid {
                Text(installmentPlanValidationMessage)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CosignTheme.errorColor(isDark: dark))
                    .fixedSize(horizontal: false, vertical: true)
            } else if !installmentDateCanBeSaved && pendingAttempt == nil {
                Text("Choose a first payment date on or after \(dueDate(BrandContractInstallmentPlanRules.firstDueDateMinimum())) before saving changes.")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(CosignTheme.errorColor(isDark: dark))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(
            dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface,
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .accessibilityElement(children: .contain)
    }

    private func installmentHeading(_ installment: BrandContractInstallmentTerm) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Payment \(installment.sequence)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(ink)
            Text(dueDate(installment.due_on))
                .font(.caption2)
                .foregroundStyle(muted)
        }
    }

    private func installmentAmountInput(_ installment: BrandContractInstallmentTerm) -> some View {
        TextField("0.00", text: installmentAmountBinding(for: installment.sequence - 1))
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .frame(minHeight: 44)
            .disabled(!canEditDraftTerms)
            .accessibilityLabel("Amount for payment \(installment.sequence)")
    }

    private func draftInputBinding<Value>(_ input: Binding<Value>) -> Binding<Value> {
        Binding(
            get: { input.wrappedValue },
            set: { value in
                guard canEditDraftTerms else { return }
                input.wrappedValue = value
            }
        )
    }

    private var installmentCountBinding: Binding<Int> {
        Binding(
            get: { installmentCount },
            set: { newCount in
                guard canEditDraftTerms else { return }
                installmentCount = newCount
                if installmentAmountInputs.count > newCount {
                    installmentAmountInputs = Array(installmentAmountInputs.prefix(newCount))
                } else if installmentAmountInputs.count < newCount {
                    installmentAmountInputs.append(contentsOf:
                        repeatElement("", count: newCount - installmentAmountInputs.count)
                    )
                }
                if installmentDeliverableSelections.count > newCount {
                    installmentDeliverableSelections = Array(installmentDeliverableSelections.prefix(newCount))
                } else if installmentDeliverableSelections.count < newCount {
                    installmentDeliverableSelections.append(contentsOf:
                        repeatElement([], count: newCount - installmentDeliverableSelections.count)
                    )
                }
            }
        )
    }

    private var installmentPlanValidationMessage: String {
        if dealDeliverablesFailed {
            return "Campaign deliverables couldn’t load. Refresh this agreement before assigning payment cycles."
        }
        if dealDeliverables.isEmpty {
            return "This campaign has no pinned deliverables to assign to payment cycles. Use On completion instead."
        }
        let available = Set(dealDeliverables.map(\.deliverable_id))
        let assigned = Set(paymentInstallments.flatMap(\.deliverable_ids))
        if !available.isSubset(of: assigned) {
            return "Assign every campaign deliverable to at least one payment cycle. A deliverable may be split across cycles."
        }
        if paymentInstallments.contains(where: { $0.deliverable_ids.isEmpty }) {
            return "Assign at least one deliverable to each payment cycle."
        }
        return "Enter valid amounts for every payment and make the total equal the campaign fee."
    }

    private func deliverableCyclePicker(for installment: BrandContractInstallmentTerm) -> some View {
        let selectedIDs = Set(installment.deliverable_ids)
        let selectedTitles = dealDeliverables
            .filter { selectedIDs.contains($0.deliverable_id) }
            .sorted { $0.item_position < $1.item_position }
            .map(\.title)
        return Menu {
            ForEach(dealDeliverables) { item in
                Button {
                    toggleDeliverable(item.deliverable_id, in: installment.sequence - 1)
                } label: {
                    Label(
                        item.title,
                        systemImage: selectedIDs.contains(item.deliverable_id)
                            ? "checkmark.circle.fill" : "circle"
                    )
                }
                .disabled(!canEditDraftTerms)
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checklist")
                    .accessibilityHidden(true)
                Text(selectedTitles.isEmpty
                     ? "Choose approved work for this payment"
                     : selectedTitles.joined(separator: ", "))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(selectedTitles.isEmpty ? muted : ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .background(dark ? CosignTheme.darkSurface : CosignTheme.contentGlassWash,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(CosignTheme.contentBorderStyle(isDark: dark), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .disabled(dealDeliverables.isEmpty || !canEditDraftTerms)
        .accessibilityLabel("Work assigned to payment \(installment.sequence)")
        .accessibilityValue(selectedTitles.isEmpty ? "No work assigned" : selectedTitles.joined(separator: ", "))
        .accessibilityHint("Select one or more pinned campaign deliverables. Every deliverable must be assigned to a payment cycle.")
    }

    private func toggleDeliverable(_ deliverableID: UUID, in index: Int) {
        guard canEditDraftTerms, index >= 0, index < installmentCount else { return }
        if installmentDeliverableSelections.count < installmentCount {
            installmentDeliverableSelections.append(contentsOf:
                repeatElement([], count: installmentCount - installmentDeliverableSelections.count)
            )
        }
        var selected = Set(installmentDeliverableSelections[index])
        if !selected.insert(deliverableID).inserted {
            selected.remove(deliverableID)
        }
        installmentDeliverableSelections[index] = selected.sorted { leftID, rightID in
            let leftPosition = dealDeliverables.first(where: { $0.deliverable_id == leftID })?.item_position ?? Int.max
            let rightPosition = dealDeliverables.first(where: { $0.deliverable_id == rightID })?.item_position ?? Int.max
            if leftPosition != rightPosition { return leftPosition < rightPosition }
            return leftID.uuidString < rightID.uuidString
        }
    }

    private func installmentAmountBinding(for index: Int) -> Binding<String> {
        Binding(
            get: { index < installmentAmountInputs.count ? installmentAmountInputs[index] : "" },
            set: { newValue in
                guard canEditDraftTerms, index >= 0, index < installmentCount else { return }
                if installmentAmountInputs.count < installmentCount {
                    installmentAmountInputs.append(contentsOf:
                        repeatElement("", count: installmentCount - installmentAmountInputs.count)
                    )
                }
                installmentAmountInputs[index] = newValue
            }
        )
    }

    private var allocatedInstallmentTotal: Int64 {
        paymentInstallments.reduce(Int64(0)) { total, installment in
            let (next, overflow) = total.addingReportingOverflow(installment.amount_minor)
            return overflow ? PaymentLifecycle.maximumSafeMinorUnits : next
        }
    }

    private var draftHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            campaignKindBadge
            HStack(spacing: 6) {
                Image(systemName: "lock.doc")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
                Text(locked
                     ? "READ-ONLY · LAST LOADED VERSION \(baseVersion)"
                     : "PRIVATE DRAFT · VERSION \(baseVersion)")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
            }
            .foregroundStyle(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
            Text(card.campaign_title ?? (card.campaign_kindLabel + " partnership"))
                .font(.system(.title2, design: .rounded, weight: .bold))
                .tracking(-0.45)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text("Draft for \(card.creator_display_name) · @\(card.creator_handle)")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Text(locked
                 ? "This view is read-only. Close and reopen to check the latest agreement status."
                 : "Only your Brand workspace can see this version.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    private var campaignKindBadge: some View {
        Text(card.campaign_kindLabel)
            .font(.caption.weight(.bold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(CosignTheme.selectionSurface(isDark: dark), in: Capsule())
    }

    private var paymentReadinessDisclosure: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: "info.circle")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(paymentReadinessTitle)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(ink)
                Text(paymentReadiness.message)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(
            (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    private var draftActions: some View {
        VStack(spacing: 8) {
            saveDraftButton
            sendContractButton
            if lifecycleLoading {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                        .accessibilityHidden(true)
                    Text("Checking agreement requirements…")
                        .font(.caption)
                        .foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
            } else if let sendAvailabilityMessage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: lifecycleStatus?.blocker_code == "legal_approval_required"
                        ? "lock.fill" : "info.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(sendAvailabilityTitle)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(ink)
                        Text(sendAvailabilityMessage)
                            .font(.caption)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .accessibilityIdentifier("brand.contract.send-availability")
                if lifecycleStatus == nil {
                    Button("Retry status check") {
                        Task { await refreshLifecycleStatus() }
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44, alignment: .leading)
                    .disabled(lifecycleLoading || saving || sending)
                    .accessibilityHint("Checks the current contract version and server approval requirements.")
                }
            }
        }
        .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
        .frame(maxWidth: .infinity)
    }

    private var draftActionDock: some View {
        draftActions
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 10)
        .padding(.bottom, 7)
        .background {
            let shape = Rectangle()
            Group {
                if dark {
                    shape.fill(.ultraThinMaterial)
                } else {
                    shape.fill(CosignTheme.contentGlassWash)
                }
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                    .frame(height: 1)
            }
            .ignoresSafeArea()
        }
    }

    private var sectionRule: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var sendAvailabilityMessage: String? {
        guard let lifecycleStatus else {
            return lifecycleError ?? "Agreement status is unavailable."
        }
        if lifecycleStatus.contract_version != baseVersion && pendingAttempt == nil {
            return "This contract changed. Close and reopen to review the current version."
        }
        if campaignSnapshotMismatch {
            return "Campaign details don’t match this agreement. Sending is paused; contact Cosign support before signing."
        }
        if lifecycleStatus.blocker_code == "brand_spend_permission_required" {
            return "Ask the workspace owner for spend access on this campaign before editing or sending its agreement."
        }
        let legalApprovalRequired = lifecycleStatus.blocker_code == "legal_approval_required"
        if pendingAttempt != nil {
            return legalApprovalRequired
                ? "Retry saving this draft. \(counselApprovalMessage)"
                : "Retry the draft save before sending it for Creator review."
        }
        if hasUnsavedDraftTerms {
            let saveMessage = schedule == nil
                ? "Choose a payment schedule and save the draft before sending."
                : "Save your draft changes before sending for Creator review."
            return legalApprovalRequired
                ? "\(saveMessage) \(counselApprovalMessage)"
                : saveMessage
        }
        if !paymentPlanIsValid {
            return legalApprovalRequired
                ? "\(installmentPlanValidationMessage) \(counselApprovalMessage)"
                : installmentPlanValidationMessage
        }
        if !lifecycleStatus.can_send {
            if legalApprovalRequired {
                return counselApprovalMessage
            }
            if lifecycleStatus.blocker_code == "draft_terms_incomplete" {
                return schedule == nil
                    ? "Choose a payment schedule before sending this draft."
                    : "The saved agreement terms are incomplete. Update and save the draft before sending."
            }
            return "Agreement sending is unavailable for this deal."
        }
        guard lifecycleStatus.signing_policy_version?.isEmpty == false,
              let termsHash = lifecycleStatus.terms_sha256,
              termsHash.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
            return "Agreement details are incomplete. Sending is unavailable."
        }
        guard card.isEditableDraft else {
            return "Only an unsent draft can be sent for Creator review."
        }
        guard paymentReadiness.isCompatible else {
            return paymentReadiness.message
        }
        return nil
    }

    private var sendAvailabilityTitle: String {
        guard let lifecycleStatus else { return "Agreement status unavailable" }
        if lifecycleStatus.contract_version != baseVersion && pendingAttempt == nil {
            return "New agreement version available"
        }
        if campaignSnapshotMismatch { return "Campaign details need review" }
        if lifecycleStatus.blocker_code == "brand_spend_permission_required" { return "Spend access required" }
        let legalApprovalRequired = lifecycleStatus.blocker_code == "legal_approval_required"
        if pendingAttempt != nil {
            return legalApprovalRequired
                ? "Draft save and legal approval required"
                : "Retry draft save"
        }
        if hasUnsavedDraftTerms {
            return legalApprovalRequired
                ? "Save changes and get legal approval"
                : "Save changes before sending"
        }
        if !paymentPlanIsValid {
            return legalApprovalRequired
                ? "Payment plan and legal approval required"
                : "Payment plan incomplete"
        }
        if legalApprovalRequired { return "Legal approval required" }
        if !lifecycleStatus.can_send,
           lifecycleStatus.blocker_code == "draft_terms_incomplete" {
            return "Draft terms incomplete"
        }
        if !lifecycleStatus.can_send { return "Sending unavailable" }
        if lifecycleStatus.signing_policy_version?.isEmpty != false
            || lifecycleStatus.terms_sha256?.range(
                of: "^[0-9a-f]{64}$", options: .regularExpression
            ) == nil {
            return "Agreement details incomplete"
        }
        if !card.isEditableDraft { return "Only an unsent draft can be sent" }
        return "Sending unavailable"
    }

    private var counselApprovalMessage: String {
        "Counsel must approve the contract template and signing policy before this draft can be sent."
    }

    private func termRow(_ title: String, value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.footnote).foregroundStyle(muted)
                    Text(value).font(.body.weight(.semibold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(alignment: .top, spacing: 14) {
                    Text(title).font(.caption).foregroundStyle(muted).frame(width: 105, alignment: .leading)
                    Text(value).font(.caption.weight(.semibold)).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(dark ? Color.white.opacity(0.08) : CosignTheme.lavenderWash)
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var saveDraftButton: some View {
        Button {
            Task { await save() }
        } label: {
            HStack {
                if saving { ProgressView().tint(.white) }
                Text(saving ? "Saving…" : pendingAttempt == nil ? "Save draft" : "Retry same save")
            }
            .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).frame(minHeight: 48)
        }
        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        .disabled(!canSaveDraftTerms)
    }

    private var sendContractButton: some View {
        let session = lifecycleActorSession
        let review = currentBrandSignatureReview
        return Button {
            guard let session, let review else { return }
            Task { await sendContract(review: review, session: session) }
        } label: {
            HStack(spacing: 8) {
                if sending { ProgressView().controlSize(.small) }
                Text(sending ? "Sending…" : brandSendAttempt == nil
                    ? "Sign and send to Creator" : "Retry signature and send")
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.bordered)
        .tint(CosignTheme.purple)
        .disabled(!canSendCurrentDraft)
        .accessibilityHint(lifecycleLoading
            ? "Wait while the server checks agreement requirements."
            : sendAvailabilityMessage ?? "Records your signature and sends this exact agreement for Creator review.")
    }

    private func refreshLifecycleStatus() async {
        lifecycleRequest += 1
        let request = lifecycleRequest
        let requestSession = EmailAuthService.activeRecoveryIdentity
        lifecycleLoading = true
        lifecycleError = nil
        lifecycleActorUserID = nil
        campaignSnapshotMismatch = false
        do {
            guard let session = requestSession, isCurrentSigningSession(session) else {
                throw DealContractLifecycleError.actorChanged
            }
            let expectedActorID = session.ownerID
            let latest = try await DealContractLifecycleService.status(
                dealID: card.deal_id,
                expectedActorUserID: expectedActorID,
                expectedSession: session
            )
            guard request == lifecycleRequest, !Task.isCancelled else { return }
            guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
            let identity = try await BrandContractsService.campaignIdentity(
                workspaceID: workspaceID,
                dealID: card.deal_id,
                expectedActorID: expectedActorID
            )
            guard request == lifecycleRequest, !Task.isCancelled else { return }
            guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
            campaignSnapshotMismatch = !DealContractCampaignSnapshotIntegrityPolicy
                .matchesBrandCard(
                    card: card,
                    identity: identity,
                    terms: latest.commercial_terms
                )
            do {
                let loadedDeliverables = try await DealDeliverablesService.list(
                    dealID: card.deal_id,
                    expectedUserID: expectedActorID
                )
                guard request == lifecycleRequest, !Task.isCancelled else { return }
                guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
                dealDeliverables = loadedDeliverables
                dealDeliverablesFailed = false
            } catch DealContractLifecycleError.actorChanged {
                throw DealContractLifecycleError.actorChanged
            } catch {
                // Deliverable lookup only gates installment assignment. Keep
                // the signed-contract status usable so the Brand can choose
                // the supported on-completion schedule or refresh and retry.
                guard request == lifecycleRequest, !Task.isCancelled else { return }
                guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
                dealDeliverables = []
                dealDeliverablesFailed = true
            }
            try restoreBrandSendAttempt(actorUserID: expectedActorID)
            if let attempt = brandSendAttempt, !attempt.matches(latest),
               (try? await DealContractLifecycleService.hasReceipt(for: attempt, expectedSession: session)) == true {
                guard request == lifecycleRequest, !Task.isCancelled else { return }
                guard isCurrentSigningSession(session) else {
                    throw DealContractLifecycleError.actorChanged
                }
                if brandSendAttempt == attempt {
                    let message = "Agreement version \(attempt.contractVersion) was sent."
                    do {
                        try DealContractBrandSendAttemptStore.clear(attempt)
                        brandSendAttempt = nil
                        notice = message
                    } catch {
                        notice = "\(message) Check again to clear the saved send."
                    }
                }
            }
            guard request == lifecycleRequest, !Task.isCancelled else { return }
            guard isCurrentSigningSession(session) else {
                throw DealContractLifecycleError.actorChanged
            }
            lifecycleActorUserID = expectedActorID
            lifecycleActorSession = session
            lifecycleStatus = latest
            if latest.contract_state != .draftGenerated
                || BrandContractDealStage(rawValue: latest.deal_stage.rawValue)?.isEditableDraft != true {
                locked = true
            }
            let serverDraftTerms = latest.commercial_terms?.draft_terms
            let loadedSchedule = serverDraftTerms?.payment_schedule
                .flatMap(BrandContractPaymentSchedule.init(rawValue:)) ?? card.payment_schedule
            let loadedInstallments = serverDraftTerms?.payment_installments ?? []
            let loadedAdditionalTerms = serverDraftTerms?.additional_terms?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let recoveredDraft = try await restoreDraftSave(
                session: session, request: request, currentVersion: latest.contract_version
            )
            guard request == lifecycleRequest, !Task.isCancelled else { return }
            guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
            if pendingAttempt == nil {
                if recoveredDraft || !hasLocalDraftEdits {
                    applyDraftInputs(schedule: loadedSchedule, installments: loadedInstallments, notes: loadedAdditionalTerms)
                }
                savedSchedule = loadedSchedule
                savedAdditionalTerms = loadedAdditionalTerms
                savedPaymentInstallments = loadedInstallments
            }
            paymentPlanLoaded = true
            if latest.contract_version != baseVersion {
                let refreshedCard = await onReload(card.deal_id)
                guard request == lifecycleRequest, !Task.isCancelled else { return }
                guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
                if let refreshedCard,
                   refreshedCard.deal_id == card.deal_id,
                   refreshedCard.contract_version == latest.contract_version {
                    // Keep ambiguous saves bound to their original idempotency key/version.
                    // Otherwise adopt the refreshed baseline while retaining any edits the
                    // Brand made in this editor, so review and a deliberate save can continue.
                    if pendingAttempt == nil {
                        if refreshedCard.isEditableDraft {
                            let hasLocalEdits = hasLocalDraftEdits
                            baseVersion = refreshedCard.contract_version
                            savedSchedule = refreshedCard.payment_schedule
                            savedAdditionalTerms = refreshedCard.additional_terms?
                                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                            if hasLocalEdits {
                                notice = "A newer version was loaded. Your edits are preserved; review and save them to continue."
                            } else {
                                schedule = savedSchedule
                                additionalTerms = savedAdditionalTerms
                                if !recoveredDraft { notice = "Loaded the latest agreement version." }
                            }
                        } else {
                            locked = true
                            errorMessage = "This agreement is no longer an editable draft. Close and reopen to review its status."
                        }
                    }
                }
            }
            signatureDraft.refresh(for: currentBrandSignatureReview)
        } catch {
            guard request == lifecycleRequest, !Task.isCancelled else { return }
            guard requestSession == EmailAuthService.activeRecoveryIdentity else { return }
            lifecycleStatus = nil
            lifecycleActorUserID = nil
            lifecycleActorSession = nil
            signatureDraft.refresh(for: nil)
            if (error as? DealContractLifecycleError) == .unavailable ||
                BrandContractAccessLoss.fromReadDenial(code: (error as? PostgrestError)?.code) != nil {
                // Confirm visibility through the contract-card scope before
                // deciding whether the editor may still show these terms.
                _ = await onReload(card.deal_id)
                guard request == lifecycleRequest, !Task.isCancelled,
                      requestSession == EmailAuthService.activeRecoveryIdentity else { return }
            }
            if error is BrandContractDraftAttemptStoreError {
                draftSaveRecoveryBlocked = true
                lifecycleError = "The saved draft request couldn’t be read from this device. Reopen the agreement and try again."
            } else if error is DealContractBrandSendAttemptStoreError {
                lifecycleError = "A pending signature couldn’t be read securely on this device. Sending is paused; reopen the agreement after device storage is available."
            } else {
                lifecycleError = lifecycleStatusFailureMessage(for: error)
            }
        }
        guard request == lifecycleRequest else { return }
        lifecycleLoading = false
    }

    private func watchSigningSession() async {
        guard let client = try? CosignBackend.client else { return }
        var observed = EmailAuthService.activeRecoveryIdentity
        for await _ in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let active = EmailAuthService.activeRecoveryIdentity
            guard observed != active else { continue }
            observed = active
            lifecycleRequest += 1
            lifecycleActorUserID = nil
            lifecycleActorSession = nil
            lifecycleStatus = nil
            brandSendAttempt = nil
            signatureDraft.refresh(for: nil)
            confirmingClearSavedSend = false
            sending = false
            lifecycleLoading = false
            if let active, isCurrentSigningSession(active), !saving {
                await refreshLifecycleStatus()
            }
        }
    }

    private func applyDraftInputs(
        schedule: BrandContractPaymentSchedule?, installments: [BrandContractInstallmentTerm], notes: String
    ) {
        self.schedule = schedule
        additionalTerms = notes
        if let first = installments.first,
           let dueDate = BrandContractInstallmentPlanRules.parseDate(first.due_on) {
            installmentCount = installments.count
            firstInstallmentDate = dueDate
            installmentAmountInputs = installments.map {
                BrandContractInstallmentPlanRules.amountInput(from: $0.amount_minor, currencyCode: card.currency_code)
            }
            installmentDeliverableSelections = installments.map(\.deliverable_ids)
        } else if installments.isEmpty {
            installmentAmountInputs = []
            installmentDeliverableSelections = []
        }
    }

    private func restoreDraftSave(
        session: EmailRecoverySessionPolicy.Identity, request: Int, currentVersion: Int
    ) async throws -> Bool {
        let actorID = session.ownerID
        let saved = try BrandContractDraftAttemptStore.load(actorID: actorID, dealID: card.deal_id)
        draftSaveRecoveryBlocked = false
        guard let saved else {
            let hadPendingSave = pendingAttempt != nil
            pendingAttempt = nil
            return hadPendingSave
        }
        if pendingAttempt != saved {
            pendingAttempt = saved
            applyDraftInputs(schedule: saved.paymentSchedule, installments: saved.paymentInstallments, notes: saved.additionalTerms)
        }
        let version = try? await BrandContractsService.savedDraftVersion(for: saved)
        guard request == lifecycleRequest, !Task.isCancelled else { return false }
        guard isCurrentSigningSession(session) else { throw DealContractLifecycleError.actorChanged }
        // A commit can land between reading the draft and reading its receipt.
        // Keep the retry until the editor can display a current snapshot.
        guard let version, version <= currentVersion, pendingAttempt == saved else { return false }
        do {
            try BrandContractDraftAttemptStore.clear(saved)
            pendingAttempt = nil
            notice = "Saved as version \(version)."
            return true
        } catch {
            notice = "Saved as version \(version). Check again to clear the saved retry."
            return false
        }
    }

    private func lifecycleStatusFailureMessage(for error: Error) -> String {
        if let postgrestError = error as? PostgrestError,
           postgrestError.code == "PGRST202",
           postgrestError.message.localizedCaseInsensitiveContains(
               "get_brand_contract_campaign_identity"
           ) {
            return "Cosign can’t verify this campaign against its agreement right now. Nothing was signed or sent. Try again."
        }
        return (error as? DealContractLifecycleError)?.userMessage
            ?? "Agreement status is unavailable."
    }

    private func sendContract(
        review: DealContractSignatureReview, session: EmailRecoverySessionPolicy.Identity
    ) async {
        guard canSendCurrentDraft, lifecycleActorSession == session, isCurrentSigningSession(session),
              let current = lifecycleStatus,
              currentBrandSignatureReview == review,
              let signature = signatureDraft.confirmedSignature(for: review) else { return }
        let actorUserID = session.ownerID
        sending = true
        errorMessage = nil
        defer {
            if isCurrentSigningSession(session) { sending = false }
        }
        let existingAttempt = brandSendAttempt?.matches(current) == true
            && brandSendAttempt?.actorUserID == actorUserID
            ? brandSendAttempt : nil
        let pending = existingAttempt ?? DealContractBrandSendAttempt(
            actorUserID: actorUserID,
            dealID: review.dealID,
            contractVersion: review.contractVersion,
            policyVersion: review.policyVersion,
            termsSHA256: review.termsSHA256,
            signatureKind: review.signatureKind,
            signatureValue: signature,
            consentAccepted: true,
            requestID: UUID()
        )
        guard pending.isValid, pending.signatureValue == signature else {
            errorMessage = DealContractLifecycleError.invalidRequest.userMessage
            return
        }
        do {
            try DealContractBrandSendAttemptStore.save(pending, userID: actorUserID)
        } catch {
            errorMessage = "The signature couldn’t be saved securely on this device, so it wasn’t sent. Try again when device storage is available."
            return
        }
        brandSendAttempt = pending
        signatureDraft.clearInput()
        do {
            let result = try await DealContractLifecycleService.send(
                actorUserID: actorUserID,
                dealID: pending.dealID,
                expectedVersion: pending.contractVersion,
                policyVersion: pending.policyVersion,
                termsSHA256: pending.termsSHA256,
                signatureKind: pending.signatureKind,
                signatureValue: pending.signatureValue,
                consentAccepted: pending.consentAccepted,
                requestID: pending.requestID,
                expectedSession: session
            )
            guard !Task.isCancelled, isCurrentSigningSession(session), brandSendAttempt == pending else { return }
            guard result.contract_state == .sent else {
                throw DealContractLifecycleError.mismatchedResult
            }
            try? DealContractBrandSendAttemptStore.clear(pending)
            brandSendAttempt = nil
            await onSaved()
            if isCurrentSigningSession(session) { dismiss() }
        } catch {
            guard !Task.isCancelled, isCurrentSigningSession(session), brandSendAttempt == pending else { return }
            let mapped = DealContractLifecycleError.mapped(error)
            if mapped == .actorChanged {
                lifecycleStatus = nil
                lifecycleActorUserID = nil
                lifecycleActorSession = nil
                signatureDraft.refresh(for: nil)
                lifecycleError = mapped.userMessage
            } else if mapped == .stale || mapped == .conflict
                || mapped == .invalidRequest || mapped == .legalApprovalRequired {
                try? DealContractBrandSendAttemptStore.clear(pending)
                brandSendAttempt = nil
                signatureDraft.clearInput()
                await refreshLifecycleStatus()
            } else {
                if mapped == .unavailable { locked = true }
                await refreshLifecycleStatus()
                guard !Task.isCancelled, isCurrentSigningSession(session) else { return }
                guard brandSendAttempt == pending else {
                    await onSaved()
                    return
                }
                if let lifecycleStatus, !pending.matches(lifecycleStatus) { return }
            }
            guard !Task.isCancelled, isCurrentSigningSession(session) else { return }
            errorMessage = mapped == .legalApprovalRequired
                ? counselApprovalMessage
                : mapped.userMessage
        }
    }

    private func restoreBrandSendAttempt(actorUserID: UUID) throws {
        let saved = try DealContractBrandSendAttemptStore.load(
            userID: actorUserID, dealID: card.deal_id
        )
        if brandSendAttempt != saved { signatureDraft.clearInput() }
        brandSendAttempt = saved
    }

    private func save() async {
        guard let expectedActorID, lifecycleActorUserID == expectedActorID,
              brandContractsActiveOwnerID() == expectedActorID else {
            errorMessage = BrandContractsError.ownerChanged.userMessage
            return
        }
        guard let schedule, canSaveDraftTerms else { return }
        saving = true
        defer { saving = false }
        errorMessage = nil
        notice = nil
        if pendingAttempt == nil {
            let attempt = BrandContractDraftAttempt(
                actorUserID: expectedActorID,
                dealID: card.deal_id,
                expectedVersion: baseVersion,
                requestID: UUID(),
                paymentSchedule: schedule,
                paymentInstallments: paymentInstallments,
                additionalTerms: additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
            )
            do {
                try BrandContractDraftAttemptStore.save(attempt)
                pendingAttempt = attempt
            } catch {
                errorMessage = "Cosign couldn’t store this draft request. Reopen the agreement and try again."
                return
            }
        }
        guard let attempt = pendingAttempt, attempt.actorUserID == expectedActorID else { return }
        do {
            let version = try await BrandContractsService.saveDraft(attempt)
            guard brandContractsActiveOwnerID() == expectedActorID, pendingAttempt == attempt else { return }
            baseVersion = version
            savedSchedule = attempt.paymentSchedule
            savedPaymentInstallments = attempt.paymentInstallments
            paymentPlanLoaded = true
            savedAdditionalTerms = attempt.additionalTerms
            do {
                try BrandContractDraftAttemptStore.clear(attempt)
                pendingAttempt = nil
                notice = "Saved as version \(version)."
            } catch {
                notice = "Saved as version \(version). Check again to clear the saved retry."
            }
            await refreshLifecycleStatus()
            await onSaved()
        } catch {
            guard brandContractsActiveOwnerID() == expectedActorID, pendingAttempt == attempt else { return }
            let mapped = BrandContractsError.mapped(error)
            if mapped.shouldDiscardAttempt {
                do {
                    try BrandContractDraftAttemptStore.clear(attempt)
                    pendingAttempt = nil
                } catch {
                    errorMessage = "The rejected draft request couldn’t be cleared. Reopen the agreement and try again."
                    return
                }
            }
            errorMessage = mapped.userMessage
            if mapped == .conflict {
                if let latest = await onReload(card.deal_id) {
                    baseVersion = latest.contract_version
                    savedSchedule = latest.payment_schedule
                    savedAdditionalTerms = latest.additional_terms?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    if latest.isEditableDraft {
                        notice = "A newer version exists. Your entries stay here; save again to apply them to it."
                        errorMessage = nil
                    } else {
                        locked = true
                        errorMessage = "This agreement is no longer an editable draft. Your entries remain here, but can’t be saved."
                    }
                }
                await refreshLifecycleStatus()
            } else if mapped == .unavailable || mapped == .notEditable {
                locked = true
                _ = await onReload(card.deal_id)
            }
        }
    }

    private func amount(_ minor: Int64, currency: String?) -> String {
        guard let currency, currency.count == 3 else { return "Amount unavailable" }
        return DealPaymentCurrencyPresentation.amount(minor, currencyCode: currency)
    }

    private func dueDate(_ value: String?) -> String {
        guard let value else { return "not set on the campaign" }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        else { return "not set on the campaign" }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func dueDate(_ value: String) -> String {
        guard let date = BrandContractInstallmentPlanRules.parseDate(value) else {
            return "date unavailable"
        }
        return dueDate(date)
    }

    private func dueDate(_ value: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: value)
    }
}

private extension BrandContractCard {
    var campaign_kindLabel: String {
        switch campaign_kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }
}

private extension CosignCampaignType {
    var contractTemplateLabel: String {
        switch self {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }
}

private struct BrandContractTemplateEditorSelection: Identifiable {
    let id: UUID
    let template: BrandContractTemplate?

    init(_ template: BrandContractTemplate?) {
        self.id = template?.template_id ?? UUID()
        self.template = template
    }
}

private struct BrandContractTemplateLibrary: View {
    let workspaceID: UUID
    let expectedActorID: UUID?
    let onUse: (BrandContractTemplate) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var templates: [BrandContractTemplate] = []
    @State private var cursor: BrandContractTemplateCursor?
    @State private var loadedWorkspaceID: UUID?
    @State private var isExpanded = false
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var editor: BrandContractTemplateEditorSelection?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var requestIdentity: String {
        workspaceID.uuidString + ":" + (expectedActorID?.uuidString ?? "signed-out")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    expandButton
                    newTemplateButton
                }
                VStack(alignment: .leading, spacing: 7) {
                    expandButton
                    newTemplateButton
                }
            }

            if isExpanded {
                Text("Only the schedule and notes are copied. Campaign pay and deliverables stay fixed.")
                    .font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)

                if loading && templates.isEmpty {
                    statePanel("Loading saved terms…")
                } else if failed && templates.isEmpty {
                    VStack(spacing: 8) {
                        statePanel("Saved terms could not load.")
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.bordered).tint(CosignTheme.purple).frame(minHeight: 44)
                    }
                } else if templates.isEmpty {
                    VStack(spacing: 4) {
                        Text("No reusable terms saved")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    }
                    .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(templates.indices, id: \.self) { index in
                            templateCard(templates[index])
                            if index < templates.count - 1 {
                                Rectangle()
                                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                    .frame(height: 1)
                                    .accessibilityHidden(true)
                            }
                        }
                        if let cursor {
                            Button(loadingMore ? "Loading templates…" :
                                   moreFailed ? "Retry templates" : "Load more templates") {
                                Task { await loadMore(after: cursor) }
                            }
                            .buttonStyle(.bordered).tint(CosignTheme.purple)
                            .disabled(loadingMore).frame(minHeight: 44)
                        }
                        if failed {
                            Button("Retry refreshing templates") { Task { await refresh() } }
                                .font(.caption.weight(.semibold)).frame(minHeight: 44)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 20)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
        }
        .task(id: requestIdentity) {
            if isExpanded { await refresh() }
        }
        .onChange(of: isExpanded) { _, expanded in
            guard expanded, loadedWorkspaceID != workspaceID else { return }
            Task { await refresh() }
        }
        .sheet(item: $editor) { selection in
            BrandContractTemplateEditor(workspaceID: workspaceID,
                                        expectedActorID: expectedActorID,
                                        template: selection.template) {
                await refresh()
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private var expandButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reusable terms")
                        .font(dynamicTypeSize.isAccessibilitySize
                            ? .title2.weight(.bold) : .system(size: 21, weight: .bold))
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text(isExpanded ? "Manage saved schedules and notes" : "Save terms to reuse in drafts")
                        .font(.caption)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Reusable terms")
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityHint("Show saved schedules and notes for contract drafts.")
    }

    private var newTemplateButton: some View {
        Button {
            editor = BrandContractTemplateEditorSelection(nil)
        } label: {
            Label(dynamicTypeSize.isAccessibilitySize ? "New reusable terms" : "New", systemImage: "plus")
                .font(.caption.weight(.semibold))
                .frame(minHeight: 44)
        }
        .buttonStyle(.bordered).tint(CosignTheme.purple)
        .disabled(expectedActorID == nil)
    }

    private func templateCard(_ template: BrandContractTemplate) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(template.name)
                    .font(.system(.title3, design: .rounded, weight: .bold))
                    .tracking(-0.25)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Text("v\(template.version)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(muted)
                    .accessibilityLabel("Version \(template.version)")
            }
            HStack(spacing: 7) {
                Text(template.campaign_kind.contractTemplateLabel.uppercased())
                    .font(.caption2.weight(.bold))
                    .tracking(0.9)
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                Text("·").foregroundStyle(muted).accessibilityHidden(true)
                Text(template.payment_schedule.title)
                    .font(.caption)
                    .foregroundStyle(muted)
            }
            if let terms = template.additional_terms, !terms.isEmpty {
                Text(terms).font(.caption).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    useTemplateButton(template)
                    editTemplateButton(template)
                }
                VStack(alignment: .leading, spacing: 2) {
                    useTemplateButton(template).frame(maxWidth: .infinity, alignment: .leading)
                    editTemplateButton(template).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
    }

    private func useTemplateButton(_ template: BrandContractTemplate) -> some View {
        Button { onUse(template) } label: {
            Label("Use in draft", systemImage: "arrow.up.right")
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
    }

    private func editTemplateButton(_ template: BrandContractTemplate) -> some View {
        Button { editor = BrandContractTemplateEditorSelection(template) } label: {
            Label("Edit", systemImage: "pencil")
                .font(.footnote.weight(.medium))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(muted)
        .disabled(expectedActorID == nil)
    }

    private func statePanel(_ message: String) -> some View {
        VStack(spacing: 7) {
            if message.localizedCaseInsensitiveContains("loading") {
                ProgressView().tint(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
                    .accessibilityHidden(true)
            }
            Text(message).font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
                .accessibilityAddTraits(.updatesFrequently)
        }
        .frame(maxWidth: .infinity, minHeight: 88)
        .cosignBrandCard(isDark: dark, padding: 13, cornerRadius: 15)
        .accessibilityElement(children: .combine)
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        if loadedWorkspaceID != workspaceID {
            templates = []
            cursor = nil
            loadedWorkspaceID = nil
        }
        loading = true
        failed = false
        loadingMore = false
        moreFailed = false
        guard let expectedActorID else {
            templates = []
            cursor = nil
            loadedWorkspaceID = nil
            loading = false
            failed = true
            return
        }
        do {
            let page = try await BrandContractsService.listTemplates(
                workspaceID: workspaceID, expectedActorID: expectedActorID
            )
            guard request == generation else { return }
            templates = page.templates
            cursor = page.nextCursor
            loadedWorkspaceID = workspaceID
        } catch {
            guard request == generation else { return }
            failed = true
        }
        loading = false
    }

    @MainActor private func loadMore(after currentCursor: BrandContractTemplateCursor) async {
        guard !loadingMore else { return }
        let request = generation
        guard let expectedActorID else {
            moreFailed = true
            return
        }
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandContractsService.listTemplates(
                workspaceID: workspaceID, expectedActorID: expectedActorID,
                before: currentCursor
            )
            guard request == generation else { return }
            let existing = Set(templates.map(\.template_id))
            templates.append(contentsOf: page.templates.filter {
                !existing.contains($0.template_id)
            })
            cursor = page.nextCursor
        } catch {
            guard request == generation else { return }
            moreFailed = true
        }
        guard request == generation else { return }
        loadingMore = false
    }
}

private struct BrandContractTemplateEditor: View {
    let workspaceID: UUID
    let expectedActorID: UUID?
    let template: BrandContractTemplate?
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var name: String
    @State private var campaignKind: CosignCampaignType
    @State private var paymentSchedule: BrandContractPaymentSchedule?
    @State private var additionalTerms: String
    @State private var pendingAttempt: BrandContractTemplateSaveAttempt?
    @State private var saving = false
    @State private var errorMessage: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: AnyShapeStyle {
        dark ? AnyShapeStyle(CosignTheme.darkSurface) : AnyShapeStyle(CosignTheme.contentGlassWash)
    }
    private var kinds: [CosignCampaignType] { [.tiktokShop, .ugc, .metaAds] }
    private var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var normalizedTerms: String {
        additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private var inputValid: Bool {
        (1...80).contains(normalizedName.unicodeScalars.count)
            && paymentSchedule != nil
            && normalizedTerms.unicodeScalars.count <= 5000
    }

    init(workspaceID: UUID, expectedActorID: UUID?, template: BrandContractTemplate?,
         onSaved: @escaping () async -> Void) {
        self.workspaceID = workspaceID
        self.expectedActorID = expectedActorID
        self.template = template
        self.onSaved = onSaved
        _name = State(initialValue: template?.name ?? "")
        _campaignKind = State(initialValue: template?.campaign_kind ?? .tiktokShop)
        _paymentSchedule = State(initialValue: template?.payment_schedule)
        _additionalTerms = State(initialValue: template?.additional_terms ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text(template == nil ? "Save reusable terms" : "Edit reusable terms")
                        .font(.system(.largeTitle, design: .rounded, weight: .bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("This stores a Brand term preference only. It does not create, send, or sign a contract.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cosignBrandCard(isDark: dark, padding: 13, cornerRadius: 15, emphasized: true)
                        .accessibilityElement(children: .combine)

                    fieldLabel("Template name")
                    TextField("Example: Monthly UGC", text: $name)
                        .textContentType(.none).textInputAutocapitalization(.sentences)
                        .padding(.horizontal, 13).frame(minHeight: 48)
                        .background(surface, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                            dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                        ))
                        .disabled(pendingAttempt != nil || saving)
                        .accessibilityLabel("Template name")
                    Text("\(normalizedName.unicodeScalars.count)/80 characters")
                        .font(.caption2).foregroundStyle(muted)

                    fieldLabel("Campaign category")
                    Picker("Campaign category", selection: $campaignKind) {
                        ForEach(kinds, id: \.rawValue) { kind in
                            Text(kind.contractTemplateLabel).tag(kind)
                        }
                    }
                    .pickerStyle(.menu).disabled(pendingAttempt != nil || saving)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .padding(.horizontal, 10).background(surface, in: RoundedRectangle(cornerRadius: 11))

                    fieldLabel("Payment schedule")
                    Picker("Payment schedule", selection: $paymentSchedule) {
                        Text("Choose a schedule").tag(nil as BrandContractPaymentSchedule?)
                        ForEach(BrandContractPaymentSchedule.allCases) { option in
                            Text(option.title).tag(Optional(option))
                        }
                    }
                    .pickerStyle(.menu).disabled(pendingAttempt != nil || saving)
                    .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                    .padding(.horizontal, 10).background(surface, in: RoundedRectangle(cornerRadius: 11))

                    fieldLabel("Extra notes")
                    TextEditor(text: $additionalTerms)
                        .frame(minHeight: 130).scrollContentBackground(.hidden)
                        .padding(7).background(surface, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                            dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                        ))
                        .disabled(pendingAttempt != nil || saving)
                        .accessibilityLabel("Extra notes for this template")
                    Text("\(additionalTerms.unicodeScalars.count)/5000 characters. These notes are copied into a private draft for review.")
                        .font(.caption2).foregroundStyle(muted)

                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: dark))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .cosignBrandCard(isDark: dark, padding: 12, cornerRadius: 13)
                            .accessibilityAddTraits(.isStaticText)
                    }
                    Button { Task { await save() } } label: {
                        HStack {
                            if saving { ProgressView().tint(.white) }
                            Text(saving ? "Saving…" : pendingAttempt == nil
                                ? "Save template" : "Retry same save")
                        }
                        .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity).frame(minHeight: 48)
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(!inputValid || saving || expectedActorID == nil).padding(.top, 4)
                }
                .padding(18).frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background { CosignWorkspaceBackground(isDark: dark) }
            .navigationTitle("Reusable terms")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.frame(minWidth: 44, minHeight: 44)
                        .disabled(pendingAttempt != nil || saving)
                }
            }
            .interactiveDismissDisabled(pendingAttempt != nil || saving)
        }
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(ink).padding(.top, 3)
    }

    private func save() async {
        guard inputValid, let paymentSchedule, !saving else { return }
        guard let expectedActorID else {
            errorMessage = BrandContractTemplateError.ownerChanged.userMessage
            return
        }
        if pendingAttempt == nil {
            pendingAttempt = BrandContractTemplateSaveAttempt(
                actorUserID: expectedActorID,
                workspaceID: workspaceID,
                templateID: template?.template_id,
                expectedVersion: template?.version ?? 0,
                requestID: UUID(),
                name: normalizedName,
                campaignKind: campaignKind,
                paymentSchedule: paymentSchedule,
                additionalTerms: normalizedTerms
            )
        }
        guard let attempt = pendingAttempt else { return }
        guard attempt.actorUserID == expectedActorID else {
            errorMessage = BrandContractTemplateError.ownerChanged.userMessage
            return
        }
        saving = true
        errorMessage = nil
        do {
            _ = try await BrandContractsService.saveTemplate(attempt)
            pendingAttempt = nil
            await onSaved()
            dismiss()
        } catch {
            let mapped = BrandContractTemplateError.mapped(error)
            if mapped.shouldDiscardAttempt { pendingAttempt = nil }
            errorMessage = mapped.userMessage
        }
        saving = false
    }
}

private extension BrandContractState {
    var brandListTitle: String {
        switch self {
        case .draftGenerated: "Unsent draft"
        case .brandReview: "Brand review"
        case .sent: "Awaiting Creator review"
        case .creatorReview: "Awaiting Creator signature"
        case .negotiating: "In discussion"
        case .superseded: "Replaced"
        case .signed: "Signed"
        case .withdrawnPreStart: "Withdrawn"
        case .voided: "Voided"
        case .completedArchive: "Archived"
        }
    }

    var brandDisplayTitle: String {
        switch self {
        case .draftGenerated: "Private draft · unsent"
        case .brandReview: "Brand review"
        case .sent: "Sent to Creator"
        case .creatorReview: "Creator reviewed · unsigned"
        case .negotiating: "In discussion"
        case .superseded: "History · replaced"
        case .signed: "Signed"
        case .withdrawnPreStart: "History · withdrawn"
        case .voided: "History · voided"
        case .completedArchive: "History · archived"
        }
    }

    var brandAccessibilityHint: String {
        switch self {
        case .draftGenerated:
            "Private and unsent. Only this Brand workspace can see it."
        case .brandReview:
            "Under Brand review. This version is read-only."
        case .sent:
            "Sent to the Creator for review. This version is unsigned and read-only."
        case .creatorReview:
            "The Creator reviewed this version. It is unsigned and read-only."
        case .negotiating:
            "In discussion. This version is read-only."
        case .superseded:
            "Historical version. A newer agreement replaced it. Read-only."
        case .signed:
            "Signed agreement. This version is read-only."
        case .withdrawnPreStart:
            "Historical version. Withdrawn before work started. Read-only."
        case .voided:
            "Historical version. Voided. Read-only."
        case .completedArchive:
            "Historical version. Archived after completion. Read-only."
        }
    }
}

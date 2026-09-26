import SwiftUI

struct BrandContractsView: View {
    let workspaceID: UUID
    let brandName: String
    let onOpenDesk: (() -> Void)?
    let onOpenCampaigns: (() -> Void)?
    let onOpenCreators: (() -> Void)?
    let onOpenInbox: (() -> Void)?

    init(
        workspaceID: UUID,
        brandName: String,
        onOpenDesk: (() -> Void)? = nil,
        onOpenCampaigns: (() -> Void)? = nil,
        onOpenCreators: (() -> Void)? = nil,
        onOpenInbox: (() -> Void)? = nil
    ) {
        self.workspaceID = workspaceID
        self.brandName = brandName
        self.onOpenDesk = onOpenDesk
        self.onOpenCampaigns = onOpenCampaigns
        self.onOpenCreators = onOpenCreators
        self.onOpenInbox = onOpenInbox
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var contracts: [BrandContractCard] = []
    @State private var cursor: BrandContractCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var editingCard: BrandContractCard?
    @State private var templateDraft: BrandContractTemplate?
    @State private var templateToApply: BrandContractTemplate?
    @State private var billingPresented = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var campaignReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW") }
    private var creatorsReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_CREATORS_PREVIEW") }
    private var inboxReady: Bool { Self.flag("COSIGN_ENABLE_BRAND_INBOX_PREVIEW") }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Image("CosignWordmark").renderingMode(dark ? .template : .original)
                            .resizable().scaledToFit().frame(width: 126).foregroundStyle(ink)
                            .accessibilityLabel("Cosign")
                        Spacer()
                        Text(brandName).font(.caption.weight(.semibold))
                            .foregroundStyle(muted).lineLimit(1)
                    }.frame(height: 44)
                    Text("Contracts")
                        .font(.system(size: 30, weight: .bold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader).padding(.top, 26)
                    Text("Review accepted work and prepare private draft terms.")
                        .font(.subheadline).foregroundStyle(muted).padding(.top, 7)
                    if BrandBillingAvailability.previewReady {
                        Button { billingPresented = true } label: {
                            Label("Billing & plan", systemImage: "creditcard")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        }
                        .buttonStyle(.bordered).tint(CosignTheme.purple).padding(.top, 14)
                        .sheet(isPresented: $billingPresented) { BrandBillingView() }
                    }
                    BrandContractTemplateLibrary(workspaceID: workspaceID) { template in
                        templateToApply = template
                    }
                    if let templateToApply {
                        templateDraftPicker(templateToApply).padding(.top, 18)
                    }
                    Text("Accepted work")
                        .font(.system(size: 22, weight: .bold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader).padding(.top, 22)
                    content.padding(.top, 22)
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 32)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { navigationBar }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: workspaceID) { await refresh() }
        .sheet(item: $editingCard) { card in
            BrandContractDraftEditor(card: card, template: templateDraft) { dealID in
                await reloadCard(dealID)
            } onSaved: {
                await refresh()
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .onDisappear { templateDraft = nil }
        }
    }

    @ViewBuilder private var content: some View {
        if loading {
            statePanel("Loading contracts…")
        } else if failed {
            VStack(spacing: 10) {
                statePanel("Contracts could not load.")
                retryButton
            }
        } else if contracts.isEmpty {
            emptyPanel(
                title: "No accepted work yet",
                detail: "Contracts appear here after a Creator accepts a campaign application or Brand outreach."
            )
        } else {
            LazyVStack(spacing: 11) {
                ForEach(contracts) { contract in contractCard(contract) }
                if cursor != nil {
                    Button {
                        Task { await loadMore() }
                    } label: {
                        if loadingMore { ProgressView().frame(maxWidth: .infinity).frame(minHeight: 46) }
                        else { Text(moreFailed ? "Retry loading more" : "Load more")
                            .frame(maxWidth: .infinity).frame(minHeight: 46) }
                    }
                    .buttonStyle(.bordered).tint(CosignTheme.purple)
                    .disabled(loadingMore).padding(.top, 5)
                }
                if moreFailed {
                    Text("More contracts could not load. Your current list is still available.")
                        .font(.caption).foregroundStyle(muted).frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func contractCard(_ contract: BrandContractCard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(typeLabel(contract.campaign_kind))
                    .font(.caption2.weight(.bold)).foregroundStyle(CosignTheme.purple)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(CosignTheme.lavenderWash, in: Capsule())
                Spacer()
                Text(contract.contract_state.title)
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
            Text(nonempty(contract.campaign_title) ?? (typeLabel(contract.campaign_kind) + " partnership"))
                .font(.headline).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
            Text("\(contract.creator_display_name) · @\(contract.creator_handle)")
                .font(.subheadline).foregroundStyle(muted)
            Text(compensation(contract))
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            if let schedule = contract.payment_schedule {
                Text("Payment schedule: \(schedule.title)")
                    .font(.caption).foregroundStyle(muted)
            }
            HStack {
                Text("Due \(deadline(contract.due_at))")
                    .font(.caption).foregroundStyle(muted)
                Spacer()
                Button(contract.isEditableDraft ? "Edit" : "Unavailable") {
                    templateDraft = nil
                    editingCard = contract
                }
                .buttonStyle(.bordered).tint(CosignTheme.purple)
                .disabled(!contract.isEditableDraft)
                .frame(minHeight: 44)
                .accessibilityLabel("\(contract.isEditableDraft ? "Edit" : "Unavailable") draft for \(contract.creator_display_name)")
            }
            Divider().overlay(dark ? Color.white.opacity(0.08) : CosignTheme.lavenderWash)
            Text("Version \(contract.contract_version)")
                .font(.caption2).foregroundStyle(muted)
        }
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var navigationBar: some View {
        HStack(spacing: 2) {
            if let onOpenDesk {
                Button(action: onOpenDesk) { navItem("Desk", icon: "house") }.buttonStyle(.plain)
            } else { navItem("Desk", icon: "house", disabled: true) }
            navigationItem("Campaigns", icon: "rectangle.stack", ready: campaignReady,
                           action: onOpenCampaigns) {
                BrandCampaignsView(workspaceID: workspaceID, brandName: brandName)
            }
            navigationItem("Creators", icon: "person.2", ready: creatorsReady,
                           action: onOpenCreators) {
                BrandCreatorDiscoveryView(workspaceID: workspaceID, brandName: brandName)
            }
            navItem("Contracts", icon: "doc.text", selected: true)
            navigationItem("Inbox", icon: "tray", ready: inboxReady,
                           action: onOpenInbox) {
                BrandPrivateInboxView(workspaceID: workspaceID, brandName: brandName)
            }
        }
        .padding(6).background(surface, in: RoundedRectangle(cornerRadius: 21))
        .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .padding(.horizontal, 10).padding(.bottom, 7)
    }

    @ViewBuilder private func navigationItem<Destination: View>(
        _ title: String, icon: String, ready: Bool, action: (() -> Void)?,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        if let action {
            Button(action: action) { navItem(title, icon: icon) }.buttonStyle(.plain)
        } else if ready {
            NavigationLink(destination: destination()) {
                navItem(title, icon: icon)
            }.buttonStyle(.plain)
        } else {
            navItem(title, icon: icon, disabled: true)
        }
    }

    private func navItem(_ title: String, icon: String,
                         selected: Bool = false, disabled: Bool = false) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 19))
            Text(title).font(.system(size: 9, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(selected ? CosignTheme.purple : muted.opacity(disabled ? 0.55 : 1))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(selected ? CosignTheme.lavenderWash : Color.clear,
                    in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(disabled ? "Not available yet" : "")
    }

    private var retryButton: some View {
        Button("Try again") { Task { await refresh() } }
            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
            .frame(minHeight: 44)
    }

    private func templateDraftPicker(_ template: BrandContractTemplate) -> some View {
        let eligible = contracts.filter {
            $0.isEditableDraft && $0.campaign_kind == template.campaign_kind
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Choose an unsent draft")
                        .font(.headline).foregroundStyle(ink)
                    Text("\(template.name) copies only its schedule and extra notes. Review and save before anything changes.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Cancel") { templateToApply = nil }
                    .frame(minHeight: 44)
            }
            if eligible.isEmpty {
                statePanel("No editable \(typeLabel(template.campaign_kind)) drafts are loaded yet.")
            } else {
                ForEach(eligible) { contract in
                    Button {
                        templateDraft = template
                        editingCard = contract
                        templateToApply = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(nonempty(contract.campaign_title)
                                ?? (typeLabel(contract.campaign_kind) + " partnership"))
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text("\(contract.creator_display_name) · @\(contract.creator_handle)")
                                .font(.caption).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .padding(.horizontal, 13)
                        .background(surface, in: RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(
                            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
                        ))
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Review the draft with reusable term values copied in; nothing is saved yet.")
                }
            }
            if cursor != nil {
                Button(moreFailed ? "Retry loading accepted work" : "Load more accepted work") {
                    Task { await loadMore() }
                }
                .buttonStyle(.bordered).tint(CosignTheme.purple)
                .disabled(loadingMore).frame(minHeight: 44)
            }
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Apply reusable terms")
    }

    private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        do {
            let page = try await BrandContractsService.list(workspaceID: workspaceID)
            guard request == generation else { return }
            contracts = page.contracts
            cursor = page.nextCursor
            loading = false
        } catch {
            guard request == generation else { return }
            loading = false
            failed = true
            contracts = []
        }
    }

    private func reloadCard(_ dealID: UUID) async -> BrandContractCard? {
        do {
            let page = try await BrandContractsService.list(workspaceID: workspaceID)
            contracts = page.contracts
            cursor = page.nextCursor
            failed = false
            loading = false
            return page.contracts.first { $0.deal_id == dealID }
        } catch {
            failed = true
            loading = false
            return nil
        }
    }

    private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandContractsService.list(
                workspaceID: workspaceID, before: cursor
            )
            let existing = Set(contracts.map(\.deal_id))
            contracts.append(contentsOf: page.contracts.filter { !existing.contains($0.deal_id) })
            self.cursor = page.nextCursor
        } catch {
            moreFailed = true
        }
        loadingMore = false
    }

    private func statePanel(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 120).multilineTextAlignment(.center)
    }

    private func emptyPanel(title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.subheadline).foregroundStyle(muted)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .padding(24).frame(maxWidth: .infinity, minHeight: 150)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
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
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = formatter.maximumFractionDigits
        let amount = NSDecimalNumber(value: minor).dividing(by:
            NSDecimalNumber(value: pow(10.0, Double(digits))))
        return formatter.string(from: amount) ?? "Amount unavailable"
    }

    private func deadline(_ value: String?) -> String {
        guard let value, let date = parseDate(value) else { return "not set on the campaign" }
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

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}

private struct BrandContractDraftEditor: View {
    let card: BrandContractCard
    let template: BrandContractTemplate?
    let onReload: (UUID) async -> BrandContractCard?
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var baseVersion: Int
    @State private var schedule: BrandContractPaymentSchedule?
    @State private var additionalTerms: String
    @State private var pendingAttempt: BrandContractDraftAttempt?
    @State private var saving = false
    @State private var locked = false
    @State private var errorMessage: String?
    @State private var notice: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    init(card: BrandContractCard, template: BrandContractTemplate? = nil,
         onReload: @escaping (UUID) async -> BrandContractCard?,
         onSaved: @escaping () async -> Void) {
        let compatibleTemplate = template.flatMap {
            $0.campaign_kind == card.campaign_kind ? $0 : nil
        }
        self.card = card
        self.template = compatibleTemplate
        self.onReload = onReload
        self.onSaved = onSaved
        _baseVersion = State(initialValue: card.contract_version)
        _schedule = State(initialValue: compatibleTemplate?.payment_schedule ?? card.payment_schedule)
        _additionalTerms = State(initialValue:
            compatibleTemplate?.additional_terms ?? card.additional_terms ?? "")
        _notice = State(initialValue: compatibleTemplate == nil ? nil :
            "Template values copied. Review and save this private draft to keep the changes.")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(card.campaign_kindLabel)
                        .font(.caption.weight(.bold)).foregroundStyle(CosignTheme.purple)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(CosignTheme.lavenderWash, in: Capsule())
                    Text(card.campaign_title ?? (card.campaign_kindLabel + " partnership"))
                        .font(.system(size: 27, weight: .bold)).foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Draft for \(card.creator_display_name) · @\(card.creator_handle)")
                        .font(.subheadline).foregroundStyle(muted)
                    Text("Unsent draft. It is not a signed contract and these terms have not been shared with the Creator.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(dark ? CosignTheme.darkInk : Color(red: 0.30, green: 0.22, blue: 0.53))
                        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                        .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 12))
                        .accessibilityElement(children: .combine)

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Terms").font(.headline).foregroundStyle(ink)
                            .padding(.bottom, 5)
                        termRow("Flat fee", value: card.flat_pay_minor.map {
                            amount($0, currency: card.currency_code)
                        } ?? "Not set on the campaign")
                        termRow("Commission", value: card.commission_terms ?? "Not set on the campaign")
                        termRow("Videos and deliverables", value: card.deliverables_summary ?? "Not set on the campaign")
                        termRow("Term", value: "Due " + dueDate(card.due_at))
                        Text("Compensation and deliverables stay pinned to the accepted campaign version.")
                            .font(.caption).foregroundStyle(muted).padding(.top, 9)
                    }
                    .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(
                        dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
                    ))

                    VStack(alignment: .leading, spacing: 9) {
                        Text("Payment schedule").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Picker("Payment schedule", selection: $schedule) {
                            Text("Choose a schedule").tag(nil as BrandContractPaymentSchedule?)
                            ForEach(BrandContractPaymentSchedule.allCases) { option in
                                Text(option.title).tag(Optional(option))
                            }
                        }
                        .pickerStyle(.menu)
                        .disabled(!card.isEditableDraft || saving || pendingAttempt != nil || locked)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12).frame(minHeight: 48)
                        .background(surface, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                            dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                        ))
                        Text("Anything else the Creator should know")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            .padding(.top, 5)
                        TextEditor(text: $additionalTerms)
                            .frame(minHeight: 120).scrollContentBackground(.hidden)
                            .padding(7).background(surface, in: RoundedRectangle(cornerRadius: 11))
                            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(
                                dark ? Color.white.opacity(0.18) : CosignTheme.lavenderWash, lineWidth: 1
                            ))
                            .disabled(!card.isEditableDraft || saving || pendingAttempt != nil || locked)
                            .accessibilityLabel("Anything else the Creator should know")
                        Text("\(additionalTerms.unicodeScalars.count)/5000 characters. Saved privately for Brand review; the Creator cannot see this draft yet.")
                            .font(.caption2).foregroundStyle(muted)
                    }

                    if let errorMessage {
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityAddTraits(.isStaticText)
                    }
                    if let notice {
                        Text(notice).font(.footnote).foregroundStyle(CosignTheme.purple)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 10))
                    }
                    HStack(spacing: 10) {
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
                        .disabled(!card.isEditableDraft || schedule == nil || saving || locked)
                        Button("Send for signature") {}
                            .font(.caption.weight(.semibold)).frame(maxWidth: .infinity).frame(minHeight: 48)
                            .buttonStyle(.bordered).disabled(true)
                    }
                    Text("Sending and signatures are unavailable until the contract template and legal review are approved.")
                        .font(.caption2).foregroundStyle(muted).multilineTextAlignment(.center)
                }
                .padding(18).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background((dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea())
            .navigationTitle("Contract draft")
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

    private func termRow(_ title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(title).font(.caption).foregroundStyle(muted).frame(width: 105, alignment: .leading)
            Text(value).font(.caption.weight(.semibold)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) {
            Rectangle().fill(dark ? Color.white.opacity(0.08) : CosignTheme.lavenderWash)
                .frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func save() async {
        guard let schedule, card.isEditableDraft, !locked else { return }
        errorMessage = nil
        notice = nil
        if pendingAttempt == nil {
            pendingAttempt = BrandContractDraftAttempt(
                dealID: card.deal_id,
                expectedVersion: baseVersion,
                requestID: UUID(),
                paymentSchedule: schedule,
                additionalTerms: additionalTerms.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }
        guard let attempt = pendingAttempt else { return }
        saving = true
        do {
            let version = try await BrandContractsService.saveDraft(attempt)
            baseVersion = version
            pendingAttempt = nil
            notice = "Draft terms saved. This draft remains private and unsent."
            await onSaved()
        } catch {
            let mapped = BrandContractsError.mapped(error)
            if mapped.shouldDiscardAttempt { pendingAttempt = nil }
            errorMessage = mapped.userMessage
            if mapped == .conflict {
                if let latest = await onReload(card.deal_id) {
                    baseVersion = latest.contract_version
                    notice = "The latest version is loaded. Your current entries remain here; save again to add them as a new draft version."
                    errorMessage = nil
                }
            } else if mapped == .unavailable || mapped == .notEditable {
                locked = true
            }
        }
        saving = false
    }

    private func amount(_ minor: Int64, currency: String?) -> String {
        guard let currency, currency.count == 3 else { return "Amount unavailable" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let digits = formatter.maximumFractionDigits
        let decimal = NSDecimalNumber(value: minor).dividing(by:
            NSDecimalNumber(value: pow(10.0, Double(digits))))
        return formatter.string(from: decimal) ?? "Amount unavailable"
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
    let onUse: (BrandContractTemplate) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var templates: [BrandContractTemplate] = []
    @State private var cursor: BrandContractTemplateCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var editor: BrandContractTemplateEditorSelection?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reusable terms")
                        .font(.system(size: 21, weight: .bold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Save schedules and extra notes for future drafts.")
                        .font(.caption).foregroundStyle(muted)
                }
                Spacer(minLength: 8)
                Button {
                    editor = BrandContractTemplateEditorSelection(nil)
                } label: {
                    Label("New", systemImage: "plus")
                        .font(.caption.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.bordered).tint(CosignTheme.purple)
            }
            Text("Applying a template copies only its schedule and extra notes into a private, unsent draft. Compensation and deliverables stay tied to accepted work.")
                .font(.caption).foregroundStyle(muted)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)

            if loading && templates.isEmpty {
                statePanel("Loading saved terms…")
            } else if failed && templates.isEmpty {
                VStack(spacing: 8) {
                    statePanel("Saved terms could not load.")
                    Button("Try again") { Task { await refresh() } }
                        .buttonStyle(.bordered).tint(CosignTheme.purple).frame(minHeight: 44)
                }
            } else if templates.isEmpty {
                VStack(spacing: 6) {
                    Text("No reusable terms saved")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text("Create a template to reuse the schedule and extra notes you commonly prepare.")
                        .font(.caption).foregroundStyle(muted).multilineTextAlignment(.center)
                }
                .padding(18).frame(maxWidth: .infinity, minHeight: 105)
                .background(surface, in: RoundedRectangle(cornerRadius: 15))
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(templates) { template in templateCard(template) }
                    if let cursor {
                        Button(moreFailed ? "Retry loading templates" : "Load more templates") {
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
        .padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .task(id: workspaceID) { await refresh() }
        .sheet(item: $editor) { selection in
            BrandContractTemplateEditor(workspaceID: workspaceID,
                                        template: selection.template) {
                await refresh()
            }
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
    }

    private func templateCard(_ template: BrandContractTemplate) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(template.campaign_kind.contractTemplateLabel)
                    .font(.caption2.weight(.bold)).foregroundStyle(CosignTheme.purple)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(CosignTheme.lavenderWash, in: Capsule())
                Spacer()
                Text("Version \(template.version)").font(.caption2).foregroundStyle(muted)
            }
            Text(template.name).font(.headline).foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("Payment schedule: \(template.payment_schedule.title)")
                .font(.caption).foregroundStyle(muted)
            if let terms = template.additional_terms, !terms.isEmpty {
                Text(terms).font(.caption).foregroundStyle(ink)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button("Use in draft") { onUse(template) }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                Button("Edit") { editor = BrandContractTemplateEditorSelection(template) }
                    .buttonStyle(.bordered).tint(CosignTheme.purple)
            }
            .frame(minHeight: 44)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                    in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private func statePanel(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 88).multilineTextAlignment(.center)
            .accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        do {
            let page = try await BrandContractsService.listTemplates(workspaceID: workspaceID)
            guard request == generation else { return }
            templates = page.templates
            cursor = page.nextCursor
        } catch {
            guard request == generation else { return }
            failed = true
        }
        loading = false
    }

    @MainActor private func loadMore(after currentCursor: BrandContractTemplateCursor) async {
        guard !loadingMore else { return }
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandContractsService.listTemplates(
                workspaceID: workspaceID, before: currentCursor
            )
            let existing = Set(templates.map(\.template_id))
            templates.append(contentsOf: page.templates.filter {
                !existing.contains($0.template_id)
            })
            cursor = page.nextCursor
        } catch {
            moreFailed = true
        }
        loadingMore = false
    }
}

private struct BrandContractTemplateEditor: View {
    let workspaceID: UUID
    let template: BrandContractTemplate?
    let onSaved: () async -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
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
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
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

    init(workspaceID: UUID, template: BrandContractTemplate?,
         onSaved: @escaping () async -> Void) {
        self.workspaceID = workspaceID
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
                        .font(.system(size: 27, weight: .bold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("This stores a Brand term preference only. It does not create, send, or sign a contract.")
                        .font(.footnote.weight(.semibold)).foregroundStyle(muted)
                        .padding(13).frame(maxWidth: .infinity, alignment: .leading)
                        .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 12))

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
                        Text(errorMessage).font(.footnote).foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12).background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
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
                    .disabled(!inputValid || saving).padding(.top, 4)
                }
                .padding(18).frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
            }
            .background((dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea())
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
        if pendingAttempt == nil {
            pendingAttempt = BrandContractTemplateSaveAttempt(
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

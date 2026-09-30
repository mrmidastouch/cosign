import SwiftUI

// REF-007/011/013/069 published brief and gated Creator application sheet.
struct PublicCampaignDetailView: View {
    let campaignID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var detail: PublicCampaignDetail?
    @State private var media = PublicCampaignDetailMedia(
        brandAvatarURL: nil, shopImageURLs: []
    )
    @State private var loading = true
    @State private var failed = false
    @State private var requestGeneration = 0
    @State private var showingApplication = false
    @State private var applicationReceipt: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        NavigationStack {
            ZStack {
                surface.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        sheetHeader
                        if loading {
                            statePanel("Loading campaign…")
                        } else if failed {
                            statePanel("Campaign couldn't load.")
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .frame(maxWidth: .infinity, minHeight: 48)
                        } else if let detail {
                            detailContent(detail)
                        } else {
                            statePanel("This campaign is no longer available.")
                        }
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18)
                    .padding(.top, 28)
                    .padding(.bottom, 25)
                }
                .scrollIndicators(.hidden)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if detail != nil && !loading && !failed {
                    applyFooter
                }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task(id: campaignID) { await refresh() }
        .sheet(isPresented: $showingApplication) {
            if let detail {
                CampaignApplicationView(detail: detail) { confirmed in
                    applicationReceipt = confirmed
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
            }
        }
    }

    private var sheetHeader: some View {
        HStack {
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(muted)
                    .frame(width: 44, height: 44)
                    .background(canvas, in: Circle())
            }
            .accessibilityLabel("Close campaign detail")
        }
    }

    private func detailContent(_ detail: PublicCampaignDetail) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            header(detail)
            if detail.campaign_type == .tiktokShop {
                shopSection(detail)
            }
            compensationSection(detail)
            textSection("The brief", detail.brief)
            textSection("Requirements", detail.requirements)
            textSection("Accounts", detail.account_requirements)
            if let required = detail.required_two_account_platforms, !required.isEmpty {
                textSection("Required verified accounts",
                    "Two distinct accounts on " + required.map(socialPlatformLabel).joined(separator: ", ") + ".")
            }
            textSection("Rights & usage", detail.rights_summary)
            if let ugc = detail.ugc { ugcSection(ugc) }
            if let meta = detail.meta_ads { metaSection(meta) }
            examplesSection(detail.examples)
            if let due = dateLabel(detail.due_at) {
                panel("Schedule") {
                    Text("Due \(due)").font(.subheadline).foregroundStyle(muted)
                }
            }
        }
    }

    private func header(_ detail: PublicCampaignDetail) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                NavigationLink {
                    PublishedProfileView(handle: detail.brand_handle)
                } label: {
                    HStack(spacing: 9) {
                        avatar(detail)
                        Text(detail.brand_display_name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 5)
                Text(typeLabel(detail.campaign_type))
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(typeAccent(detail.campaign_type))
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(typeAccent(detail.campaign_type).opacity(0.12), in: Capsule())
            }
            Text(detail.title ?? "Campaign")
                .font(.system(size: 29, weight: .bold))
                .tracking(-0.8)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(CampaignIntakePresentation.label(
                detail.application_intake, closesAt: detail.applications_close_at
            ))
                .font(.footnote).foregroundStyle(muted)
            if let close = CampaignIntakePresentation.futureDeadline(detail.applications_close_at) {
                Text("Applications close \(close.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func avatar(_ detail: PublicCampaignDetail) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let url = media.brandAvatarURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Text(String(detail.brand_display_name.prefix(1)).uppercased())
                }
            } else {
                Text(String(detail.brand_display_name.prefix(1)).uppercased())
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(Circle())
        .foregroundStyle(CosignTheme.purple)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func shopSection(_ detail: PublicCampaignDetail) -> some View {
        if let shop = detail.shop {
            panel("The product") {
                if let name = nonempty(shop.product_name) {
                    Text(name).font(.subheadline).foregroundStyle(muted)
                }
                if !media.shopImageURLs.isEmpty {
                    ScrollView(.horizontal) {
                        HStack(spacing: 9) {
                            ForEach(Array(media.shopImageURLs.enumerated()), id: \.offset) { index, url in
                                AsyncImage(url: url) { image in
                                    image.resizable().scaledToFill()
                                } placeholder: {
                                    CosignTheme.lavenderWash
                                }
                                .frame(width: 152, height: 152)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .accessibilityLabel("Product image \(index + 1)")
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
                if let url = safeExternalURL(shop.shop_product_url) {
                    Link("View product", destination: url)
                        .foregroundStyle(CosignTheme.purple)
                        .accessibilityLabel("View product, opens in browser")
                }
                if let url = safeExternalURL(shop.product_video_url) {
                    Link("View product video", destination: url)
                        .foregroundStyle(CosignTheme.purple)
                        .accessibilityLabel("View product video, opens in browser")
                }
            }
        }
    }

    private func compensationSection(_ detail: PublicCampaignDetail) -> some View {
        panel("Compensation & deliverables") {
            if let flat = money(detail.flat_pay_minor, detail.currency_code) {
                Text("\(flat) flat")
                    .font(.title3.weight(.bold)).foregroundStyle(ink)
            }
            fact("Commission", detail.commission_terms)
            fact("Product", detail.product_terms)
            fact("Reimbursement", detail.reimbursement_terms)
            fact("Deliverables overview", detail.deliverables_summary)
            if !detail.deliverable_items.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Deliverable checklist")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(Array(detail.deliverable_items.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(index + 1). \(item.title)")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            if let instructions = nonempty(item.instructions) {
                                Text(instructions).font(.footnote).foregroundStyle(muted)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if detail.flat_pay_minor == nil &&
                [detail.commission_terms, detail.product_terms,
                 detail.reimbursement_terms].allSatisfy({ nonempty($0) == nil }) {
                Text("Compensation details are not available in this brief.")
                    .font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    @ViewBuilder private func textSection(_ title: String, _ value: String?) -> some View {
        if let value = nonempty(value) {
            panel(title) {
                Text(value)
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func ugcSection(_ detail: PublicCampaignUGCDetail) -> some View {
        panel("UGC details") {
            fact("Posting model", detail.posting_model)
            fact("Platform", detail.required_platform)
            fact("Usage", detail.usage_terms)
            if let rounds = detail.revision_rounds {
                Text("Revision rounds: \(rounds)")
                    .font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    private func metaSection(_ detail: PublicCampaignMetaAdsDetail) -> some View {
        panel("Meta Ads details") {
            fact("Creative scope", detail.creative_scope)
            fact("Usage", detail.usage_terms)
            fact("Planned ad budget", money(
                detail.planned_ad_budget_minor, detail.ad_budget_currency_code
            ))
        }
    }

    @ViewBuilder private func examplesSection(_ examples: [PublicCampaignDetailExample]) -> some View {
        let safe = examples.compactMap { example -> (Int, String?, URL)? in
            guard let url = safeExternalURL(example.reference_url) else { return nil }
            return (example.position, example.note, url)
        }
        if !safe.isEmpty {
            panel("Examples") {
                ForEach(safe, id: \.0) { position, note, url in
                    VStack(alignment: .leading, spacing: 3) {
                        Link("Example \(position)", destination: url)
                            .foregroundStyle(CosignTheme.purple)
                            .accessibilityLabel("Example \(position), opens in browser")
                        if let note = nonempty(note) {
                            Text(note).font(.footnote).foregroundStyle(muted)
                        }
                    }
                }
            }
        }
    }

    private func panel<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(17)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
    }

    @ViewBuilder private func fact(_ label: String, _ value: String?) -> some View {
        if let value = nonempty(value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(ink)
                Text(value).font(.subheadline).foregroundStyle(muted)
            }
        }
    }

    private func statePanel(_ message: String) -> some View {
        Text(message)
            .font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 160)
            .background(surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private var applyFooter: some View {
        VStack(spacing: 6) {
            if applicationReceipt != nil {
                Text("Application received")
                    .font(.headline).foregroundStyle(ink)
                Text("The Brand will review your application.")
                    .font(.caption).foregroundStyle(muted)
            } else if let detail {
                let open = CampaignIntakePresentation.isOpen(
                    detail.application_intake, closesAt: detail.applications_close_at
                )
                Button("Apply to partnership") { showingApplication = true }
                    .buttonStyle(.plain)
                    .disabled(!open)
                    .font(.headline)
                    .foregroundStyle(
                        CosignTheme.primaryActionForeground(isEnabled: open, isDark: dark)
                    )
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(CosignTheme.purple.opacity(open ? 1 : 0.55), in: Capsule())
                if !open {
                    Text("Applications are closed or paused for this campaign.")
                        .font(.caption).foregroundStyle(muted)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 7)
        .background(surface)
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value),
              let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else { return nil }
        return url
    }

    private func nonempty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private func money(_ minor: Int?, _ code: String?) -> String? {
        guard let minor, minor >= 0, let code, code.count == 3 else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
        return formatter.string(from: NSNumber(value: Double(minor) / divisor))
    }

    private func dateLabel(_ value: String?) -> String? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .omitted)
    }

    private func typeLabel(_ type: CosignCampaignType) -> String {
        switch type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func socialPlatformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    private func typeAccent(_ type: CosignCampaignType) -> Color {
        switch type {
        case .tiktokShop: CosignTheme.purple
        case .ugc: Color(red: 0.61, green: 0.28, blue: 0.49)
        case .metaAds: Color(red: 0.21, green: 0.42, blue: 0.53)
        }
    }

    @MainActor private func refresh() async {
        requestGeneration += 1
        let request = requestGeneration
        loading = true
        failed = false
        detail = nil
        applicationReceipt = nil
        media = PublicCampaignDetailMedia(brandAvatarURL: nil, shopImageURLs: [])
        do {
            let loaded = try await PublicCampaignDetailService.load(campaignID: campaignID)
            guard !Task.isCancelled, request == requestGeneration else { return }
            detail = loaded
            loading = false
            if let loaded {
                let ownReceipt = try? await CampaignApplicationService.receipt(
                    campaignID: loaded.campaign_id,
                    campaignVersion: loaded.published_version
                )
                guard !Task.isCancelled, request == requestGeneration else { return }
                applicationReceipt = ownReceipt
                let signed = await PublicCampaignDetailService.media(for: loaded)
                guard !Task.isCancelled, request == requestGeneration else { return }
                media = signed
            }
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            loading = false
            failed = true
        }
    }
}

import SwiftUI

struct CreatorDealWorkspaceView: View {
    let dealID: UUID

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var workspace: CreatorDealWorkspace?
    @State private var media = CreatorDealWorkspaceMedia(brandAvatarURL: nil, shopImageURLs: [])
    @State private var loading = true
    @State private var unavailable = false
    @State private var failed = false
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if loading {
                        statePanel("Loading this deal…")
                            .accessibilityAddTraits(.updatesFrequently)
                    } else if failed {
                        VStack(spacing: 12) {
                            statePanel("This deal workspace could not load.")
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                    } else if unavailable {
                        statePanel("This deal is unavailable for this account.")
                        Button("Back to my deals") { dismiss() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 44)
                    } else if let workspace {
                        identity(workspace)
                        Text(workspace.title ?? "Campaign workspace")
                            .font(.system(size: 30, weight: .bold))
                            .tracking(-0.8).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text(stageLabel(workspace))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CosignTheme.purple)
                        Text("\(workspace.deal_origin == .brandOutreach ? "Brand outreach" : "Accepted application") · \(CreatorDealWorkspaceService.dateLabel(workspace.accepted_at) ?? "Date unavailable")")
                            .font(.caption).foregroundStyle(muted)

                        if workspace.deal_stage == .acceptedOrOutreach ||
                            workspace.deal_stage == .contractPending {
                            Text("Work begins after the contract has been reviewed and signed.")
                                .font(.footnote).foregroundStyle(ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(14)
                                .background(CosignTheme.lavenderWash,
                                            in: RoundedRectangle(cornerRadius: 13))
                        }
                        briefSection(workspace)
                        DealDeliverablesView(dealID: workspace.deal_id, role: .creator)
                        connectionSection(workspace)
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
        }
        .toolbar(.hidden, for: .navigationBar)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back to my deals")
            .foregroundStyle(CosignTheme.purple)
            Text("Creator · My deals")
                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Spacer()
        }
    }

    private func identity(_ workspace: CreatorDealWorkspace) -> some View {
        HStack(spacing: 11) {
            ZStack {
                Circle().fill(CosignTheme.lavenderWash)
                if let url = media.brandAvatarURL {
                    AsyncImage(url: url) { image in image.resizable().scaledToFill() }
                    placeholder: { Text(initial(workspace.brand_display_name)) }
                } else {
                    Text(initial(workspace.brand_display_name))
                        .font(.subheadline.weight(.bold)).foregroundStyle(CosignTheme.purple)
                }
            }
            .frame(width: 42, height: 42).clipShape(Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(workspace.brand_display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("@\(workspace.brand_handle) · \(campaignTypeLabel(workspace.campaign_type))")
                    .font(.caption).foregroundStyle(muted)
            }
        }
    }

    private func briefSection(_ workspace: CreatorDealWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Campaign brief")
                    .font(.headline).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Text("Version \(workspace.campaign_version)")
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
                    .accessibilityLabel("Campaign brief version \(workspace.campaign_version)")
            }
            if let brief = nonempty(workspace.brief) { textBlock(brief) }
            if let requirements = nonempty(workspace.requirements) {
                labeled("Requirements", value: requirements)
            }
            if let deliverables = nonempty(workspace.deliverables_summary) {
                labeled("Deliverables overview", value: deliverables)
            }
            if !workspace.deliverable_items.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Deliverable checklist")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(Array(workspace.deliverable_items.enumerated()), id: \.element.id) { index, item in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(index + 1). \(item.title)")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            if let instructions = nonempty(item.instructions) {
                                textBlock(instructions)
                            }
                        }
                    }
                }
            }
            if let rights = nonempty(workspace.rights_summary) {
                labeled("Usage and rights", value: rights)
            }
            if let accounts = nonempty(workspace.account_requirements) {
                labeled("Account requirements", value: accounts)
            }
            if let platforms = workspace.required_two_account_platforms,
               !platforms.isEmpty {
                labeled("Required verified accounts", value:
                    "Two accounts each on " + platforms.map(socialPlatformLabel).joined(separator: ", ") + ".")
            }
            if let dueAt = workspace.due_at,
               let date = CreatorDealWorkspaceService.dateLabel(dueAt) {
                labeled("Campaign due date", value: date)
            }
            ForEach(Array(media.shopImageURLs.enumerated()), id: \.offset) { index, url in
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable().scaledToFit()
                            .accessibilityLabel("Campaign product \(index + 1)")
                    case .failure:
                        VStack(alignment: .leading, spacing: 9) {
                            Label("Product image \(index + 1) couldn’t load", systemImage: "photo")
                                .font(.footnote).foregroundStyle(muted)
                            Button("Retry image") { Task { await load() } }
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(CosignTheme.purple)
                                .frame(minHeight: 44)
                        }
                        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
                        .padding(14)
                    case .empty:
                        ProgressView().frame(maxWidth: .infinity, minHeight: 112)
                    @unknown default:
                        Text("Product image unavailable")
                            .font(.footnote).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 112)
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if !workspace.examples.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    Text("Examples").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    ForEach(workspace.examples) { example in
                        VStack(alignment: .leading, spacing: 4) {
                            if let url = CreatorDealWorkspaceService.safeHTTPSURL(example.reference_url) {
                                Link("Open example \(example.position)", destination: url)
                                    .font(.footnote.weight(.semibold))
                            }
                            if let note = nonempty(example.note) { textBlock(note) }
                        }
                    }
                }
            }
            if workspace.brief == nil && workspace.requirements == nil &&
                workspace.deliverables_summary == nil && workspace.deliverable_items.isEmpty &&
                workspace.rights_summary == nil &&
                workspace.account_requirements == nil && workspace.due_at == nil &&
                workspace.examples.isEmpty {
                Text("No campaign brief details are available.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private func connectionSection(_ workspace: CreatorDealWorkspace) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Stay connected")
                .font(.headline).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_DEAL_CHAT_PREVIEW") as? String == "YES" {
                NavigationLink {
                    DealConversationView(dealID: workspace.deal_id,
                        counterpartyName: workspace.brand_display_name,
                        campaignTitle: workspace.title ?? "Campaign",
                        deliverablesRole: .creator)
                } label: {
                    Label("Open conversation", systemImage: "bubble.left.and.bubble.right")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW") as? String == "YES" {
                NavigationLink {
                    CampaignRoomView(campaignID: workspace.campaign_id,
                        workspaceID: nil, dealID: workspace.deal_id)
                } label: {
                    Label("Open campaign room", systemImage: "person.3")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            if Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_DEAL_CHAT_PREVIEW") as? String != "YES" &&
                Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW") as? String != "YES" {
                Text("Conversation and campaign room links are not enabled in this preview.")
                    .font(.footnote).foregroundStyle(muted)
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
    }

    private func statePanel(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func labeled(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            textBlock(value)
        }
    }

    private func textBlock(_ text: String) -> some View {
        Text(text).font(.footnote).foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func initial(_ value: String) -> String {
        String(value.prefix(1)).uppercased()
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private func campaignTypeLabel(_ type: CosignCampaignType) -> String {
        return switch type {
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

    private func stageLabel(_ workspace: CreatorDealWorkspace) -> String {
        if workspace.deal_origin == .brandOutreach && workspace.deal_stage == .acceptedOrOutreach {
            return "Brand reached out"
        }
        return switch workspace.deal_stage {
        case .acceptedOrOutreach: "Accepted"
        case .contractPending: "Contract being prepared"
        case .signedPreStart: "Signed · Before start"
        case .inProgress: "In progress"
        case .creatorMarkedComplete: "Awaiting Brand review"
        case .brandDispute: "Completion under review"
        case .approved: "Approved"
        case .paymentDue: "Payment due"
        case .paymentInProgress: "Payment in progress"
        case .completed: "Completed"
        case .readOnlyArchive: "Archived"
        }
    }

    @MainActor private func load() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        unavailable = false
        do {
            let result = try await CreatorDealWorkspaceService.load(dealID: dealID)
            guard request == generation else { return }
            guard let result else {
                unavailable = true
                loading = false
                return
            }
            workspace = result
            media = await CreatorDealWorkspaceService.media(for: result)
            guard request == generation else { return }
            loading = false
        } catch {
            guard request == generation else { return }
            failed = true
            loading = false
        }
    }
}

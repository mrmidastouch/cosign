import SwiftUI
import Supabase

struct BrandOutreachComposerView: View {
    let workspaceID: UUID
    let creator: BrandDiscoverableCreator

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var userID: UUID?
    @State private var campaigns: [BrandCampaignSummary] = []
    @State private var selectedCampaignID: UUID?
    @State private var message = ""
    @State private var pending: CampaignOutreachAttempt?
    @State private var dealID: UUID?
    @State private var loading = true
    @State private var failed = false
    @State private var sending = false
    @State private var recoveryBlocked = false
    @State private var notice: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var selectedCampaign: BrandCampaignSummary? {
        campaigns.first { $0.campaign_id == selectedCampaignID }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                Group {
                    if loading {
                        statePanel("Loading published campaigns…")
                    } else if failed {
                        VStack(spacing: 14) {
                            statePanel("Campaign outreach couldn't load.")
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        }
                    } else if recoveryBlocked {
                        statePanel("A saved outreach retry couldn't be restored. Reload before sending another offer.")
                    } else if let dealID {
                        sentState(dealID)
                    } else {
                        form
                    }
                }
                .frame(maxWidth: 620)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Reach out")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .task { await load() }
    }

    private var form: some View {
        Form {
            Section {
                Text(creator.creator_display_name)
                    .font(.headline).foregroundStyle(ink)
                Text("Send a private note with a published public campaign invitation. No contract is sent.")
                    .font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if campaigns.isEmpty && pending == nil {
                Section {
                    Text("No published public campaigns are available for outreach.")
                        .font(.footnote).foregroundStyle(muted)
                }
            } else {
                Section("Campaign") {
                    Picker("Published campaign", selection: $selectedCampaignID) {
                        if let pending,
                           !campaigns.contains(where: { $0.campaign_id == pending.campaignID }) {
                            Text("Original campaign")
                                .tag(Optional(pending.campaignID))
                        }
                        ForEach(campaigns) { campaign in
                            Text(campaign.title ?? campaign.latest_draft_title ?? "Published campaign")
                                .tag(Optional(campaign.campaign_id))
                        }
                    }
                    .disabled(pending != nil || sending)
                }
                Section("Private message") {
                    TextEditor(text: $message)
                        .frame(minHeight: 120)
                        .disabled(pending != nil || sending)
                        .accessibilityLabel("Private message to Creator")
                    Text("\(message.unicodeScalars.count)/4000")
                        .font(.caption).foregroundStyle(muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Section {
                    Button {
                        Task { await send(retry: pending != nil) }
                    } label: {
                        HStack {
                            Spacer()
                            if sending { ProgressView().tint(.white) }
                            Text(sending ? "Sending…" : pending != nil
                                 ? "Retry same outreach" : "Send outreach")
                                .fontWeight(.semibold)
                            Spacer()
                        }
                        .foregroundStyle(.white)
                        .frame(minHeight: 48)
                        .background(CosignTheme.purple, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .disabled(sending || recoveryBlocked || userID == nil
                        || (pending == nil && (selectedCampaign?.published_version == nil
                            || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)))
                    .listRowBackground(Color.clear)
                }
            }
            if let notice {
                Section { Text(notice).font(.footnote).foregroundStyle(muted) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
    }

    private func statePanel(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .padding(24)
            .frame(maxWidth: .infinity, minHeight: 200)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
            .padding(18)
    }

    private func sentState(_ dealID: UUID) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 31)).foregroundStyle(CosignTheme.purple)
            Text("Outreach sent")
                .font(.title2.weight(.bold)).foregroundStyle(ink)
            Text("Your invitation and private message are in a deal conversation. No contract has been sent.")
                .font(.subheadline).foregroundStyle(muted)
                .multilineTextAlignment(.center)
            NavigationLink {
                DealConversationView(
                    dealID: dealID,
                    counterpartyName: creator.creator_display_name,
                    campaignTitle: selectedCampaign?.title ?? "Campaign",
                    deliverablesRole: .brand
                )
            } label: {
                Text("Open conversation")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(CosignTheme.purple, in: RoundedRectangle(cornerRadius: 14))
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: 470)
        .background(surface, in: RoundedRectangle(cornerRadius: 22))
        .padding(18)
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        do {
            let actor = try await CosignBackend.client.auth.user()
            userID = actor.id
            do {
                pending = try CampaignOutreachAttemptStore.load(
                    userID: actor.id, workspaceID: workspaceID,
                    creatorProfileID: creator.creator_profile_id
                )
                if let pending {
                    selectedCampaignID = pending.campaignID
                    message = pending.message
                    notice = "An unconfirmed outreach is ready to retry with its original IDs."
                }
            } catch {
                recoveryBlocked = true
            }
            do {
                campaigns = try await CampaignOutreachService.publicCampaigns(
                    workspaceID: workspaceID
                )
            } catch {
                if pending == nil {
                    failed = true
                } else {
                    notice = "Campaigns couldn't refresh, but your saved offer can still be retried."
                }
            }
            if selectedCampaignID == nil {
                selectedCampaignID = campaigns.first?.campaign_id
            }
            loading = false
        } catch {
            loading = false
            failed = true
        }
    }

    @MainActor private func send(retry: Bool) async {
        guard !sending, !recoveryBlocked, let userID else { return }
        let attempt: CampaignOutreachAttempt
        if retry {
            guard let pending else { return }
            attempt = pending
        } else {
            guard pending == nil,
                  let selectedCampaign,
                  let version = selectedCampaign.published_version else { return }
            let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty, message.unicodeScalars.count <= 4000 else {
                notice = "Write an initial message of 1–4000 characters."
                return
            }
            attempt = CampaignOutreachAttempt(
                workspaceID: workspaceID,
                campaignID: selectedCampaign.campaign_id,
                campaignVersion: version,
                creatorProfileID: creator.creator_profile_id,
                requestID: UUID(), messageID: UUID(), message: body
            )
            do {
                try CampaignOutreachAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "This outreach couldn't be secured for retry. Try again."
                return
            }
            pending = attempt
        }

        sending = true
        notice = nil
        do {
            let sentDealID = try await CampaignOutreachService.send(attempt)
            try? CampaignOutreachAttemptStore.clear(
                userID: userID, workspaceID: workspaceID,
                creatorProfileID: creator.creator_profile_id
            )
            pending = nil
            dealID = sentDealID
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "28000", "55000"]
                .contains(error.code) {
                try? CampaignOutreachAttemptStore.clear(
                    userID: userID, workspaceID: workspaceID,
                    creatorProfileID: creator.creator_profile_id
                )
                pending = nil
                notice = outreachError(error.code ?? "")
            } else {
                notice = "The result is uncertain. Retry this same outreach to confirm it."
            }
        } catch {
            notice = "The result is uncertain. Retry this same outreach to confirm it."
        }
        sending = false
    }

    private func outreachError(_ code: String) -> String {
        switch code {
        case "55000": "This Creator already has active work for the campaign, or the campaign closed."
        case "42501", "28000": "The Brand workspace or Creator is no longer available."
        case "22023": "Write an initial message of 1–4000 characters."
        case "23505": "This outreach conflicts with an earlier request. Reload and check the conversation."
        default: "The outreach was rejected. Check the campaign and try again."
        }
    }
}

import SwiftUI
import Supabase

struct BrandOutreachComposerView: View {
    let workspaceID: UUID
    let creator: BrandDiscoverableCreator
    let onViewCampaigns: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var userID: UUID?
    @State private var catalog: CampaignOutreachCatalog?
    @State private var privateCampaignAccess = false
    @State private var creatorRankName: String?
    @State private var privateEligibilityUnavailable = false
    @State private var selectedCampaignID: UUID?
    @State private var message = ""
    @State private var pending: CampaignOutreachAttempt?
    @State private var dealID: UUID?
    @State private var confirmedCampaignTitle = "Original campaign"
    @State private var loading = true
    @State private var failed = false
    @State private var campaignAccessUnavailable = false
    @State private var sending = false
    @State private var checkingSavedInvitation = false
    @State private var retrySavedInvitationAvailable = false
    @State private var recoveryBlocked = false
    @State private var actorMismatch = false
    @State private var notice: String?
    @State private var showLeaveConfirmation = false
    @State private var didTrySend = false
    @State private var loadGeneration = 0
    @State private var loadedWorkspaceID: UUID?
    @State private var loadedCreatorProfileID: UUID?
    @State private var loadedActorID: UUID?
    @State private var observedAuthOwnerID: UUID?
    @State private var activeSendOperationID: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var softSurface: Color { dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface }
    private var campaigns: [CampaignOutreachCampaign] { catalog?.campaigns ?? [] }
    private var selectedCampaign: CampaignOutreachCampaign? {
        availableCampaigns.first { $0.campaign_id == selectedCampaignID }
    }
    private var availableCampaigns: [CampaignOutreachCampaign] {
        campaigns.filter { campaign in
            campaign.visibility == .public || privateCampaignAccess ||
                pending?.campaignID == campaign.campaign_id
        }
    }
    private var selectedCampaignTitle: String {
        guard let selectedCampaign else {
            return pending == nil ? "Choose a campaign" : "Original campaign"
        }
        if let pending, selectedCampaign.published_version != pending.campaignVersion {
            return "Original campaign"
        }
        let title = selectedCampaign.title ?? "Published campaign"
        return selectedCampaign.visibility == .inviteOnly ? "\(title) · Invite only" : title
    }
    private var messageLength: Int { message.unicodeScalars.count }
    private var messageTooLong: Bool {
        messageLength > CampaignOutreachComposerPolicy.maximumMessageLength
    }
    private var isWorking: Bool { sending || checkingSavedInvitation }
    private var sendActionTitle: String {
        if checkingSavedInvitation { return "Checking invitation…" }
        if sending { return "Sending…" }
        if pending != nil { return "Check saved invitation" }
        if selectedCampaign == nil { return "Choose a campaign" }
        if messageTooLong { return "Shorten the message" }
        if messageIssue != nil { return "Add a message to continue" }
        return "Send invitation"
    }
    private var messageIssue: String? {
        CampaignOutreachComposerPolicy.messageIssue(message)
    }
    private var canSubmit: Bool {
        CampaignOutreachComposerPolicy.canSubmit(
            isSending: isWorking,
            recoveryIsBlocked: recoveryBlocked,
            actorIsCurrent: userID != nil && !actorMismatch,
            hasSavedAttempt: pending != nil,
            hasPublishedCampaign: selectedCampaign != nil,
            message: message
        )
    }
    private var composerContextKey: String {
        "\(workspaceID.uuidString.lowercased()):\(creator.creator_profile_id.uuidString.lowercased())"
    }
    private var hasUnsentMessage: Bool {
        dealID == nil && pending == nil
            && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                Group {
                    if loading {
                        statePanel("Loading campaigns")
                    } else if failed {
                        VStack(spacing: 14) {
                            statePanel(campaignAccessUnavailable
                                ? "Invitation access couldn’t be confirmed for this workspace."
                                : "Campaigns couldn’t load.")
                            Button("Retry") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .accessibilityHint("Reloads published campaigns.")
                        }
                    } else if recoveryBlocked {
                        VStack(spacing: 14) {
                            statePanel("The saved invitation couldn’t be restored.")
                            Button("Reload") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .accessibilityHint("Checks the saved invitation again.")
                        }
                    } else if actorMismatch {
                        VStack(spacing: 14) {
                            statePanel("Sign in to the Brand account that started this invitation.")
                            Button("Reload") { Task { await load() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .accessibilityHint("Checks the signed-in Brand account and saved invitation.")
                        }
                    } else if let dealID {
                        sentState(dealID)
                    } else {
                        form
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .navigationTitle("Invite creator")
            .navigationBarTitleDisplayMode(.inline)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", action: requestDismiss)
                        .frame(minHeight: 44)
                        .disabled(isWorking)
                }
            }
            .interactiveDismissDisabled(isWorking || hasUnsentMessage || pending != nil)
            .confirmationDialog(
                pending == nil ? "Discard this invitation?" : "Leave this invitation?",
                isPresented: $showLeaveConfirmation,
                titleVisibility: .visible
            ) {
                Button(pending == nil ? "Discard draft" : "Leave invitation",
                       role: pending == nil ? .destructive : nil) {
                    dismiss()
                }
                Button("Keep editing", role: .cancel) { }
            } message: {
                Text(pending == nil
                     ? "Your message hasn't been sent."
                     : "You can check the saved invitation when you return.")
            }
        }
        .task(id: composerContextKey) { await load() }
        .task { await watchAuthChanges() }
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                creatorSummary
                if let notice { noticePanel(notice) }
                if catalog == nil {
                    Button("Reload invitation access") { Task { await load() } }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .disabled(isWorking)
                } else if retrySavedInvitationAvailable, pending != nil {
                    Button("Retry saved invitation") { Task { await send(retry: true) } }
                        .buttonStyle(.bordered)
                        .frame(minHeight: 44)
                        .disabled(!canSubmit)
                        .accessibilityHint("Attempts to send the same saved invitation.")
                }
                if campaigns.isEmpty && pending == nil {
                    noCampaignsPanel
                } else if availableCampaigns.isEmpty && pending == nil {
                    noEligibleCampaignPanel
                } else {
                    invitationFields
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, CosignTheme.mobileContentInset)
            .padding(.top, 18)
            .padding(.bottom, 22)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !availableCampaigns.isEmpty || pending != nil {
                sendActionDock
            }
        }
    }

    private var creatorSummary: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(creator.creator_display_name)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(creator.creator_handle)")
                .font(.subheadline)
                .foregroundStyle(muted)
            if privateCampaignAccess, let creatorRankName {
                Text("\(creatorRankName) · eligible for private invitations")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Private invitation to \(creator.creator_display_name), @\(creator.creator_handle)")
    }

    private var invitationFields: some View {
        VStack(alignment: .leading, spacing: 20) {
            campaignPanel
            messagePanel
        }
    }

    private var noCampaignsPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("No campaigns available to invite")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Only published campaigns you have permission to send invitations for appear here.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onViewCampaigns) {
                Text("Open campaigns")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.purple)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(controlSurface(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
    }

    private var noEligibleCampaignPanel: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("No campaign available for this Creator")
                .font(.headline)
                .foregroundStyle(ink)
            Text(privateEligibilityUnavailable
                 ? "Private invitations are unavailable until this Creator’s rank can be confirmed."
                 : "Invite-only campaigns are limited to Featured and Icon Creators. This Creator’s current rank doesn’t qualify.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: onViewCampaigns) {
                Text("Open campaigns")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.purple)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(controlSurface(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
    }

    private var campaignPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Campaign")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Picker(selection: $selectedCampaignID) {
                if let pending,
                   !availableCampaigns.contains(where: { $0.campaign_id == pending.campaignID }) {
                    Text("Original campaign")
                        .tag(Optional(pending.campaignID))
                }
                ForEach(availableCampaigns, id: \.campaign_id) { campaign in
                    Text((campaign.title ?? "Published campaign")
                        + (campaign.visibility == .inviteOnly ? " · Invite only" : ""))
                        .tag(Optional(campaign.campaign_id))
                }
            } label: {
                HStack(spacing: 12) {
                    Text(selectedCampaignTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                .background(controlSurface(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                    CosignTheme.controlBorder(isDark: dark), lineWidth: 1
                ))
            }
            .pickerStyle(.menu)
            .disabled(pending != nil || isWorking)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .accessibilityLabel("Campaign")
            .accessibilityValue(selectedCampaignTitle)
            Text(selectedCampaign?.visibility == .inviteOnly
                 ? "Only Featured and Icon Creators can receive invite-only campaigns."
                 : "Select a published campaign for this invitation.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var messagePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Message")
                .font(.headline)
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            ZStack(alignment: .topLeading) {
                TextEditor(text: $message)
                    .scrollContentBackground(.hidden)
                    .textInputAutocapitalization(.sentences)
                    .accessibilityLabel("Private message to \(creator.creator_display_name)")
                    .accessibilityHint("Required. Up to 4,000 characters.")
                    .accessibilityValue("\(messageLength) of 4,000 characters")
                if message.isEmpty {
                    Text("Write a message")
                        .font(.body)
                        .foregroundStyle(muted)
                        .padding(.top, 15)
                        .padding(.leading, 11)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 176)
            .padding(8)
            .background(controlSurface(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
                CosignTheme.controlBorder(isDark: dark), lineWidth: 1
            ))
            .disabled(pending != nil || isWorking)
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 5) {
                        if let messageIssue, didTrySend || messageTooLong {
                            Text(messageIssue)
                                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Required · \(messageLength)/4,000")
                            .monospacedDigit()
                            .foregroundStyle(messageTooLong
                                ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                : muted)
                            .accessibilityLabel("\(messageLength) of 4,000 characters")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if let messageIssue, didTrySend || messageTooLong {
                            Text(messageIssue)
                                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Text("Required · \(messageLength)/4,000")
                            .monospacedDigit()
                            .accessibilityLabel("\(messageLength) of 4,000 characters")
                    }
                    .foregroundStyle(messageTooLong
                        ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                        : muted)
                }
            }
            .font(.caption.weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func controlSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *), dark {
            shape.glassEffect(
                .regular.tint(CosignTheme.darkAppearanceAccent.opacity(0.1)),
                in: shape
            )
        } else {
            if dark {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(softSurface.opacity(0.42)) }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
    }

    private func noticePanel(_ notice: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: pending == nil ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                .accessibilityHidden(true)
            Text(notice)
                .font(.footnote)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var sendActionDock: some View {
        VStack(spacing: 0) {
            Text("To \(creator.creator_display_name) · \(selectedCampaignTitle)")
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("Invitation recipient \(creator.creator_display_name), campaign \(selectedCampaignTitle)")
                .padding(.bottom, 8)
            Button {
                if pending != nil {
                    Task { await checkSavedInvitation() }
                } else {
                    didTrySend = true
                    Task { await send(retry: false) }
                }
            } label: {
                HStack(spacing: 10) {
                    if isWorking {
                        ProgressView()
                            .tint(dark ? CosignTheme.ink : .white)
                            .accessibilityHidden(true)
                    }
                    Text(sendActionTitle)
                        .font(.subheadline.weight(.bold))
                }
                .foregroundStyle(dark ? CosignTheme.ink : .white)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(
                    LinearGradient(
                        colors: dark
                            ? [CosignTheme.darkAppearanceAccent, CosignTheme.darkAppearanceAccent.opacity(0.82)]
                            : [CosignTheme.purple, CosignTheme.appearanceAccent],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
                .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(
                    CosignTheme.controlBorder(isDark: dark), lineWidth: dark ? 0.5 : 0
                ))
            }
            .disabled(!canSubmit)
            .buttonStyle(.plain)
            .accessibilityLabel(checkingSavedInvitation
                ? "Checking invitation to \(creator.creator_display_name) for \(selectedCampaignTitle)"
                : sending
                ? "Sending invitation to \(creator.creator_display_name) for \(selectedCampaignTitle)"
                : pending != nil
                ? "Check saved invitation to \(creator.creator_display_name) for \(selectedCampaignTitle)"
                : "Send invitation to \(creator.creator_display_name) for \(selectedCampaignTitle)")
            .accessibilityHint(pending != nil && !sending
                ? "Checks whether the original deal was created."
                : "Sends this campaign invitation.")
        }
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 11)
        .padding(.bottom, 9)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    private func statePanel(_ text: String) -> some View {
        VStack(spacing: 13) {
            if loading {
                ProgressView()
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityLabel("Loading campaigns")
            } else {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityHidden(true)
            }
            Text(text).font(.subheadline).foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 112)
        .background(controlSurface(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 18)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func sentState(_ dealID: UUID) -> some View {
        VStack(spacing: 16) {
            Text("Invitation sent")
                .font(.system(.title2, design: .rounded, weight: .bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text("To \(creator.creator_display_name) · \(confirmedCampaignTitle)")
                .font(.subheadline).foregroundStyle(muted)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            NavigationLink {
                DealConversationView(
                    dealID: dealID,
                    counterpartyName: creator.creator_display_name,
                    campaignTitle: confirmedCampaignTitle,
                    deliverablesRole: .brand
                )
            } label: {
                Text("Open conversation")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.ink : .white)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple,
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(22)
        .frame(maxWidth: 470)
        .background(controlSurface(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(
            CosignTheme.controlBorder(isDark: dark), lineWidth: 1
        ))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(18)
    }

    @MainActor private func load() async {
        loadGeneration += 1
        let request = loadGeneration
        let requestWorkspaceID = workspaceID
        let requestCreatorID = creator.creator_profile_id
        loading = true
        failed = false
        campaignAccessUnavailable = false
        catalog = nil
        recoveryBlocked = false
        actorMismatch = false
        retrySavedInvitationAvailable = false
        notice = nil
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let actorID = session.user.id
            guard loadIsCurrent(
                request, workspaceID: requestWorkspaceID,
                creatorProfileID: requestCreatorID
            ) else { return }
            let contextChanged = (loadedWorkspaceID != nil && loadedWorkspaceID != requestWorkspaceID)
                || (loadedCreatorProfileID != nil && loadedCreatorProfileID != requestCreatorID)
                || (loadedActorID != nil && loadedActorID != actorID)
            if contextChanged {
                // Do not carry a private draft or restored request into a
                // different workspace, Creator, or Brand account.
                pending = nil
                dealID = nil
                message = ""
                selectedCampaignID = nil
                privateCampaignAccess = false
                creatorRankName = nil
                privateEligibilityUnavailable = false
                notice = nil
                didTrySend = false
                sending = false
                checkingSavedInvitation = false
                activeSendOperationID = nil
            }
            loadedWorkspaceID = requestWorkspaceID
            loadedCreatorProfileID = requestCreatorID
            loadedActorID = actorID
            observedAuthOwnerID = actorID
            userID = actorID
            do {
                pending = try CampaignOutreachAttemptStore.load(
                    userID: actorID, workspaceID: workspaceID,
                    creatorProfileID: creator.creator_profile_id
                )
                if let pending {
                    selectedCampaignID = pending.campaignID
                    message = pending.message
                    notice = "Check whether Cosign created a deal for this invitation."
                }
            } catch {
                recoveryBlocked = true
            }
            do {
                let loadedCatalog = try await CampaignOutreachService.invitationCampaigns(
                    workspaceID: requestWorkspaceID, ownerID: actorID
                )
                guard loadIsCurrent(
                    request, workspaceID: requestWorkspaceID,
                    creatorProfileID: requestCreatorID
                ), userID == actorID else { return }
                catalog = loadedCatalog
                do {
                    let eligibility = try await CampaignOutreachService.privateCampaignEligibility(
                        workspaceID: requestWorkspaceID,
                        creatorProfileID: requestCreatorID,
                        expectedOwnerID: actorID
                    )
                    guard loadIsCurrent(
                        request, workspaceID: requestWorkspaceID,
                        creatorProfileID: requestCreatorID
                    ), userID == actorID else { return }
                    privateCampaignAccess = eligibility.private_campaign_access
                    creatorRankName = eligibility.rank_name
                    privateEligibilityUnavailable = false
                } catch CampaignOutreachError.actorChanged {
                    return
                } catch {
                    guard loadIsCurrent(
                        request, workspaceID: requestWorkspaceID,
                        creatorProfileID: requestCreatorID
                    ), userID == actorID else { return }
                    privateCampaignAccess = false
                    creatorRankName = nil
                    privateEligibilityUnavailable = true
                }
            } catch CampaignOutreachError.actorChanged {
                return
            } catch {
                guard loadIsCurrent(
                    request, workspaceID: requestWorkspaceID,
                    creatorProfileID: requestCreatorID
                ), userID == actorID else { return }
                campaignAccessUnavailable = (error as? CampaignOutreachError) == .campaignAccessUnavailable
                failed = pending == nil
                if pending != nil { notice = "You can still check your saved invitation. Reload invitation access before retrying the send." }
            }
            if pending == nil, selectedCampaign == nil {
                selectedCampaignID = availableCampaigns.first?.campaign_id
            }
            loading = false
        } catch {
            guard loadIsCurrent(
                request, workspaceID: requestWorkspaceID,
                creatorProfileID: requestCreatorID
            ) else { return }
            loading = false
            failed = true
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        observedAuthOwnerID = client.auth.currentSession?.user.id

        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextOwnerID = session?.user.id
            let previousOwnerID = event == .initialSession
                ? (loadedActorID ?? observedAuthOwnerID)
                : (observedAuthOwnerID ?? loadedActorID)
            observedAuthOwnerID = nextOwnerID

            guard CampaignOutreachComposerPolicy.shouldResetForActorChange(
                previousActorID: previousOwnerID,
                nextActorID: nextOwnerID
            ) else { continue }

            resetForActorChange(nextOwnerID)
            if nextOwnerID != nil {
                await load()
            }
        }
    }

    @MainActor private func resetForActorChange(_ nextOwnerID: UUID?) {
        loadGeneration += 1
        activeSendOperationID = nil
        userID = nextOwnerID
        catalog = nil
        privateCampaignAccess = false
        creatorRankName = nil
        privateEligibilityUnavailable = false
        selectedCampaignID = nil
        message = ""
        pending = nil
        dealID = nil
        didTrySend = false
        sending = false
        checkingSavedInvitation = false
        retrySavedInvitationAvailable = false
        recoveryBlocked = false
        failed = false
        campaignAccessUnavailable = false
        loading = nextOwnerID != nil
        actorMismatch = nextOwnerID == nil
        notice = nil
    }

    @MainActor private func checkSavedInvitation() async {
        guard !isWorking, !recoveryBlocked, !actorMismatch, let pending,
              pending.actorUserID == userID,
              pending.workspaceID == workspaceID,
              pending.creatorProfileID == creator.creator_profile_id else { return }
        let operationID = UUID()
        activeSendOperationID = operationID
        checkingSavedInvitation = true
        retrySavedInvitationAvailable = false
        notice = nil
        defer {
            if activeSendOperationID == operationID {
                checkingSavedInvitation = false
                activeSendOperationID = nil
            }
        }
        do {
            let confirmedDealID = try await CampaignOutreachService.savedInvitationDealID(pending)
            guard sendIsCurrent(operationID, attempt: pending), self.pending == pending else { return }
            if let confirmedDealID {
                confirmInvitation(confirmedDealID, attempt: pending)
            } else {
                allowSavedInvitationRetry(after: "Cosign couldn’t confirm a deal.")
            }
        } catch let error as PostgrestError where error.code == "PGRST202" || error.code == "42883" {
            guard sendIsCurrent(operationID, attempt: pending), self.pending == pending else { return }
            allowSavedInvitationRetry(after: "The invitation check is unavailable.")
        } catch CampaignOutreachError.actorChanged {
            if sendIsCurrent(operationID, attempt: pending) { actorMismatch = true }
        } catch {
            guard sendIsCurrent(operationID, attempt: pending), self.pending == pending else { return }
            notice = "Couldn’t check the invitation. Try checking again."
        }
    }

    @MainActor private func allowSavedInvitationRetry(after message: String) {
        retrySavedInvitationAvailable = catalog != nil
        notice = catalog == nil
            ? "\(message) Reload invitation access before retrying the send."
            : "\(message) You can retry the same invitation."
    }

    @MainActor private func send(retry: Bool) async {
        guard !loading, !isWorking, !recoveryBlocked, !actorMismatch, let userID,
              loadedWorkspaceID == workspaceID, loadedCreatorProfileID == creator.creator_profile_id,
              let authorization = catalog?.authorization else { return }
        let attempt: CampaignOutreachAttempt
        if retry {
            guard retrySavedInvitationAvailable, let pending else { return }
            attempt = pending
        } else {
            guard pending == nil else { return }
            guard let selectedCampaign else {
                notice = "Choose an available campaign before sending."
                return
            }
            let body = message.trimmingCharacters(in: .whitespacesAndNewlines)
            guard messageIssue == nil else { return }
            attempt = CampaignOutreachAttempt(
                actorUserID: userID,
                workspaceID: workspaceID,
                campaignID: selectedCampaign.campaign_id,
                campaignVersion: selectedCampaign.published_version,
                creatorProfileID: creator.creator_profile_id,
                requestID: UUID(), messageID: UUID(), message: body
            )
            do {
                try CampaignOutreachAttemptStore.save(attempt, userID: userID)
            } catch {
                notice = "This invitation couldn’t be saved for retry. Try again."
                return
            }
            pending = attempt
        }

        guard attempt.actorUserID == userID,
              attempt.workspaceID == workspaceID,
              attempt.creatorProfileID == creator.creator_profile_id else {
            actorMismatch = true
            return
        }
        let operationID = UUID()
        activeSendOperationID = operationID
        sending = true
        retrySavedInvitationAvailable = false
        notice = nil
        defer {
            if activeSendOperationID == operationID {
                sending = false
                activeSendOperationID = nil
            }
        }
        do {
            let sentDealID = try await CampaignOutreachService.send(attempt, authorization: authorization)
            guard sendIsCurrent(operationID, attempt: attempt), pending == attempt else { return }
            confirmInvitation(sentDealID, attempt: attempt)
        } catch CampaignOutreachError.actorChanged {
            if sendIsCurrent(operationID, attempt: attempt) { actorMismatch = true }
        } catch CampaignOutreachError.campaignAccessUnavailable {
            guard sendIsCurrent(operationID, attempt: attempt), pending == attempt else { return }
            invitationAccessChanged(attempt, userID: userID, retry: retry)
        } catch let error as PostgrestError {
            guard sendIsCurrent(operationID, attempt: attempt), pending == attempt else { return }
            if error.code == "42501", error.message == "campaign_outreach_unavailable" {
                invitationAccessChanged(attempt, userID: userID, retry: retry)
                return
            }
            if ["22023", "23505", "42501", "28000", "55000"].contains(error.code) {
                let serverMessage = outreachError(error.code ?? "", message: error.message)
                if retry, ["42501", "28000"].contains(error.code) {
                    // An authorization rejection may occur before the server finds the original request.
                    notice = serverMessage
                    return
                }
                discardRejectedInvitation(attempt, userID: userID, message: serverMessage)
            } else {
                notice = "Couldn’t confirm the send. Check the saved invitation."
            }
        } catch {
            guard sendIsCurrent(operationID, attempt: attempt), pending == attempt else { return }
            notice = "Couldn’t confirm the send. Check the saved invitation."
        }
    }

    @MainActor private func invitationAccessChanged(
        _ attempt: CampaignOutreachAttempt, userID: UUID, retry: Bool
    ) {
        catalog = nil
        let message = "Invitation access changed. Reload invitation access to continue."
        if retry {
            notice = message
        } else {
            discardRejectedInvitation(attempt, userID: userID, message: message)
        }
    }

    @MainActor private func discardRejectedInvitation(
        _ attempt: CampaignOutreachAttempt, userID: UUID, message: String
    ) {
        do {
            try CampaignOutreachAttemptStore.clear(attempt, userID: userID)
            pending = nil
            notice = message
        } catch {
            notice = "\(message) The saved attempt couldn’t be cleared. Check the saved invitation before starting another."
        }
    }

    @MainActor private func confirmInvitation(_ dealID: UUID, attempt: CampaignOutreachAttempt) {
        guard let userID else { return }
        // If Keychain cleanup fails, a later check can read the same receipt again.
        try? CampaignOutreachAttemptStore.clear(attempt, userID: userID)
        if let campaign = selectedCampaign, campaign.published_version == attempt.campaignVersion {
            confirmedCampaignTitle = campaign.title ?? "Original campaign"
        } else {
            confirmedCampaignTitle = "Original campaign"
        }
        pending = nil
        self.dealID = dealID
    }

    private func loadIsCurrent(
        _ request: Int, workspaceID requestWorkspaceID: UUID,
        creatorProfileID requestCreatorID: UUID
    ) -> Bool {
        CampaignOutreachComposerPolicy.acceptsLoad(
            requestGeneration: request, currentGeneration: loadGeneration,
            requestWorkspaceID: requestWorkspaceID, currentWorkspaceID: workspaceID,
            requestCreatorID: requestCreatorID,
            currentCreatorID: creator.creator_profile_id
        )
    }

    private func sendIsCurrent(
        _ operationID: UUID, attempt: CampaignOutreachAttempt
    ) -> Bool {
        guard (try? CosignBackend.client)?.auth.currentSession?.user.id == attempt.actorUserID else {
            return false
        }
        return CampaignOutreachComposerPolicy.acceptsSend(
            operationID: operationID, activeOperationID: activeSendOperationID,
            attemptWorkspaceID: attempt.workspaceID, currentWorkspaceID: workspaceID,
            attemptCreatorID: attempt.creatorProfileID,
            currentCreatorID: creator.creator_profile_id,
            attemptActorID: attempt.actorUserID, currentActorID: userID
        )
    }

    private func outreachError(_ code: String, message: String = "") -> String {
        switch code {
        case "55000": "The Creator already has active work on this campaign, or it has closed."
        case "42501" where message == "creator_not_eligible_for_private_campaign":
            "Invite-only campaigns are limited to Featured and Icon Creators. This Creator’s rank no longer qualifies."
        case "42501", "28000": "The workspace or Creator is unavailable."
        case "22023": "Add a message between 1 and 4,000 characters."
        case "23505": "This invitation request conflicts with an existing record. You can try again."
        default: "The invitation was rejected. Check the campaign and try again."
        }
    }

    private func requestDismiss() {
        guard !isWorking else { return }
        if hasUnsentMessage || pending != nil {
            showLeaveConfirmation = true
        } else {
            dismiss()
        }
    }
}

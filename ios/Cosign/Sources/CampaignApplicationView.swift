import Foundation
import OSLog
import Supabase
import SwiftUI

private let campaignApplicationLogger = Logger(
    subsystem: Bundle.main.bundleIdentifier ?? "com.cosign.app",
    category: "campaign-application"
)

private func logCampaignApplicationFailure(_ error: Error, phase: String) {
    let nsError = error as NSError
    let type = String(describing: Swift.type(of: error))
    let code = (error as? PostgrestError)?.code ?? String(nsError.code)
    let domain = nsError.domain
    // Keep request IDs, account details, tokens, and backend response bodies out of logs.
    campaignApplicationLogger.error(
        "Application \(phase, privacy: .public) failed; error=\(type, privacy: .public) domain=\(domain, privacy: .public) code=\(code, privacy: .public)"
    )
}

enum CampaignApplicationStatusRules {
    static func requiresVerifiedAccount(accountRequired: Bool, eligibleCount: Int) -> Bool {
        accountRequired && eligibleCount == 0
    }

    static func needsStandaloneAccountRequirement(
        allowedPlatforms: Set<CosignSocialPlatform>,
        twoAccountPlatforms: [CosignSocialPlatform]
    ) -> Bool {
        !twoAccountPlatforms.contains(where: allowedPlatforms.contains)
    }
}

enum CampaignApplicationAccountRequirementPresentation {
    static func summary(selectionSummary: String?, notes: String?) -> String? {
        let selection = clean(selectionSummary)
        let notes = clean(notes)
        switch (selection, notes) {
        case (nil, nil):
            return nil
        case (let selection?, nil):
            return selection
        case (nil, let notes?):
            return notes
        case (let selection?, let notes?):
            let normalizedSelection = normalized(selection)
            if normalized(notes).contains(normalizedSelection) {
                return notes
            }
            return "\(selection). \(notes)"
        }
    }

    private static func clean(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private static func normalized(_ value: String) -> String {
        value.lowercased()
            .split { !$0.isLetter && !$0.isNumber }
            .map { token in
                switch token {
                case "one": "1"
                case "two": "2"
                case "three": "3"
                default: String(token)
                }
            }
            .joined(separator: " ")
    }
}

enum CampaignApplicationContextPolicy {
    static func identityMatches(
        requestedCampaignID: UUID,
        activeCampaignID: UUID,
        requestedPublishedVersion: Int,
        activePublishedVersion: Int,
        requestedCreatorID: UUID?,
        activeCreatorID: UUID?
    ) -> Bool {
        requestedCampaignID == activeCampaignID &&
            requestedPublishedVersion == activePublishedVersion &&
            requestedCreatorID == activeCreatorID
    }

    static func matches(
        requestGeneration: Int,
        activeGeneration: Int,
        requestedCampaignID: UUID,
        activeCampaignID: UUID,
        requestedPublishedVersion: Int,
        activePublishedVersion: Int,
        requestedCreatorID: UUID?,
        activeCreatorID: UUID?
    ) -> Bool {
        requestGeneration == activeGeneration &&
            identityMatches(
                requestedCampaignID: requestedCampaignID,
                activeCampaignID: activeCampaignID,
                requestedPublishedVersion: requestedPublishedVersion,
                activePublishedVersion: activePublishedVersion,
                requestedCreatorID: requestedCreatorID,
                activeCreatorID: activeCreatorID
            )
    }

    static func attemptBelongsToCurrentContext(
        attemptCampaignID: UUID,
        currentCampaignID: UUID,
        attemptCreatorID: UUID,
        authenticatedCreatorID: UUID?,
        currentCreatorID: UUID?
    ) -> Bool {
        attemptCampaignID == currentCampaignID &&
            attemptCreatorID == authenticatedCreatorID &&
            attemptCreatorID == currentCreatorID
    }
}

enum CampaignApplicationForegroundRefreshPolicy {
    static func shouldRefresh(
        wasActive: Bool,
        isActive: Bool,
        hasSavedSubmission: Bool,
        hasAuthenticatedCreator: Bool,
        isLoading: Bool,
        isSending: Bool
    ) -> Bool {
        !wasActive && isActive && hasSavedSubmission && hasAuthenticatedCreator
            && !isLoading && !isSending
    }
}

enum CampaignApplicationForegroundBriefPolicy {
    static func shouldRefresh(
        wasActive: Bool,
        isActive: Bool,
        hasCurrentCreator: Bool,
        hasUnresolvedApplication: Bool,
        isLoading: Bool,
        isSending: Bool,
        isAlreadyChecking: Bool
    ) -> Bool {
        !wasActive && isActive && hasCurrentCreator && !hasUnresolvedApplication
            && !isLoading && !isSending && !isAlreadyChecking
    }

    static func matchesAvailability(
        expectedCampaignID: UUID,
        latestCampaignID: UUID?,
        expectedVersion: Int,
        latestVersion: Int?,
        expectedIntake: String,
        latestIntake: String?,
        expectedClosesAt: String?,
        latestClosesAt: String?
    ) -> Bool {
        expectedCampaignID == latestCampaignID
            && expectedVersion == latestVersion
            && expectedIntake == latestIntake
            && expectedClosesAt == latestClosesAt
    }
}

enum CampaignApplicationAccountRefreshPolicy {
    static func blocksSubmission(
        refreshFailed: Bool, accountRequired: Bool, hasSelectedAccounts: Bool
    ) -> Bool {
        refreshFailed && (accountRequired || hasSelectedAccounts)
    }

    static func retainedSelectedIDs(
        _ selectedIDs: [UUID], eligibleConnectionIDs: [UUID]
    ) -> [UUID] {
        let eligible = Set(eligibleConnectionIDs)
        return selectedIDs.filter(eligible.contains)
    }
}

// A completed Creator can apply to one published version. The server owns
// account eligibility, intake, and deduplication; this sheet only prefilters.
struct CampaignApplicationView: View {
    let detail: PublicCampaignDetail
    let onReceived: (UUID, CosignApplicationState?, UUID) -> Void

    private typealias Attempt = CampaignApplicationAttempt

    private enum DraftSaveState {
        case idle
        case saving
        case saved
        case failed
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var connections: [CreatorSocialConnection] = []
    @State private var selectedIDs: [UUID] = []
    @State private var pitch = ""
    @FocusState private var pitchFocused: Bool
    @State private var showingCampaignDetails = false
    @State private var showingSocialAccounts = false
    @State private var showingApplicationReview = false
    @State private var loading = true
    @State private var loadError = false
    @State private var signInRequired = false
    @State private var resumeAccountMismatch = false
    @State private var currentCreatorID: UUID?
    @State private var authenticatedCreatorID: UUID?
    @State private var showingSignIn = false
    @State private var sending = false
    @State private var pending: Attempt?
    @State private var receipt: UUID?
    @State private var applicationState: CosignApplicationState?
    @State private var earlierSubmissionVersion: Int?
    @State private var errorMessage: String?
    @State private var campaignVersionStale = false
    @State private var campaignBriefRefreshFailed = false
    @State private var campaignConnectionsRefreshFailed = false
    @State private var checkingCampaignBrief = false
    @State private var campaignBriefRefreshGeneration = 0
    @State private var loadGeneration = 0
    @State private var submissionGeneration = 0
    @State private var draftSaveTask: Task<Void, Never>?
    @State private var draftSaveState = DraftSaveState.idle
    @State private var intakeNow = Date()
    @State private var loadedCampaignID: UUID?
    @State private var loadedPublishedVersion: Int?
    @State private var loadedCreatorID: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var loadTaskID: String {
        "\(detail.campaign_id.uuidString):\(detail.published_version)"
    }
    private var loadedContextMatches: Bool {
        loadedCampaignID == detail.campaign_id &&
            loadedPublishedVersion == detail.published_version &&
            loadedCreatorID == currentCreatorID
    }

    private var rawRequiredPlatform: String? {
        guard detail.campaign_type == .ugc,
              let value = detail.ugc?.required_platform?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }

    private var requiredPlatform: CosignSocialPlatform? {
        guard let raw = rawRequiredPlatform else { return nil }
        let normalized = raw.lowercased() == "tiktok shop" ? "tiktok_shop" : raw.lowercased()
        return CosignSocialPlatform(rawValue: normalized)
    }

    private var ruleAvailable: Bool {
        if rawRequiredPlatform != nil && requiredPlatform == nil { return false }
        switch detail.campaign_type {
        case .tiktokShop:
            return requiredTwoAccountPlatforms.allSatisfy { $0 == .tiktokShop }
        case .metaAds:
            return requiredTwoAccountPlatforms.allSatisfy { $0 == .instagram || $0 == .facebook }
        case .ugc:
            guard let requiredPlatform else { return true }
            return requiredTwoAccountPlatforms.allSatisfy { $0 == requiredPlatform }
        }
    }

    private var unavailableRuleMessage: String {
        if let rawRequiredPlatform, requiredPlatform == nil {
            return "This brief requires \(rawRequiredPlatform), which Cosign can't verify yet."
        }
        return "Cosign can't verify this brief's account requirements yet. No application was sent."
    }

    private var accountRequired: Bool {
        detail.campaign_type != .ugc || rawRequiredPlatform != nil ||
            !(detail.required_two_account_platforms ?? []).isEmpty
    }

    private var requiredTwoAccountPlatforms: [CosignSocialPlatform] {
        detail.required_two_account_platforms ?? []
    }

    private var accountRequirementSummary: String {
        var requirements = [String]()
        switch detail.campaign_type {
        case .tiktokShop:
            if CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
                allowedPlatforms: [.tiktokShop],
                twoAccountPlatforms: requiredTwoAccountPlatforms
            ) {
                requirements.append("1 verified TikTok Shop account")
            }
        case .metaAds:
            if CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
                allowedPlatforms: [.instagram, .facebook],
                twoAccountPlatforms: requiredTwoAccountPlatforms
            ) {
                requirements.append("1 verified Instagram or Facebook account")
            }
        case .ugc:
            if let rawRequiredPlatform {
                if let requiredPlatform {
                    if CampaignApplicationStatusRules.needsStandaloneAccountRequirement(
                        allowedPlatforms: [requiredPlatform],
                        twoAccountPlatforms: requiredTwoAccountPlatforms
                    ) {
                        requirements.append("1 verified \(platformLabel(requiredPlatform)) account")
                    }
                } else {
                    requirements.append("\(rawRequiredPlatform) account")
                }
            }
        }
        requirements += requiredTwoAccountPlatforms.map {
            "2 verified \(platformLabel($0)) accounts"
        }
        guard !requirements.isEmpty else { return "Optional" }
        return requirements.joined(separator: " · ") + " required"
    }

    private var structuredAccountSelectionSummary: String? {
        guard accountRequirementSummary != "Optional" else { return nil }
        return accountRequirementSummary
    }

    private var campaignAccountRequirementSummary: String? {
        CampaignApplicationAccountRequirementPresentation.summary(
            selectionSummary: structuredAccountSelectionSummary,
            notes: detail.account_requirements
        )
    }

    private var selectedAccountsCount: some View {
        Text("\(selectedIDs.count) selected")
            .font(.caption.monospacedDigit().weight(.medium))
            .foregroundStyle(muted)
            .accessibilityLabel("\(selectedIDs.count) accounts selected")
    }

    private var accountLinkingMessage: String? {
        for platform in requiredTwoAccountPlatforms {
            let available = eligibleConnections.filter { $0.platform == platform }.count
            guard available < 2 else { continue }
            if available == 0 {
                return "No verified \(platformLabel(platform)) accounts are connected; 2 are required. Connect or verify accounts in Social accounts."
            }
            return "1 of 2 verified \(platformLabel(platform)) accounts is connected. Add another in Social accounts."
        }

        guard eligibleConnections.isEmpty else { return nil }
        switch detail.campaign_type {
        case .tiktokShop:
            return "No verified TikTok Shop account is connected. Check Social accounts to connect or verify one."
        case .metaAds:
            return "No verified Instagram or Facebook account is connected. Check Social accounts to connect or verify one."
        case .ugc:
            guard let requiredPlatform else { return nil }
            return "No verified \(platformLabel(requiredPlatform)) account is connected. Check Social accounts to connect or verify one."
        }
    }

    private var accountSelectionGuidance: String? {
        let platformsWithTwoAccounts = requiredTwoAccountPlatforms.filter { platform in
            eligibleConnections.filter { $0.platform == platform }.count >= 2
        }
        let incompletePlatforms = platformsWithTwoAccounts.filter {
            selectedAccountCount(for: $0) != 2
        }
        if incompletePlatforms.count == 1, let platform = incompletePlatforms.first {
            return "Select two verified \(platformLabel(platform)) accounts (\(selectedAccountCount(for: platform))/2)."
        }
        if !incompletePlatforms.isEmpty {
            let progress = incompletePlatforms.map {
                "\(platformLabel($0)) \(selectedAccountCount(for: $0))/2"
            }.joined(separator: " · ")
            return "Select two verified accounts for each required platform: \(progress)."
        }
        guard requiredTwoAccountPlatforms.isEmpty,
              accountRequired,
              !eligibleConnections.isEmpty,
              selectedIDs.isEmpty else {
            return nil
        }
        return "Select one verified account to apply."
    }

    private var eligibleConnections: [CreatorSocialConnection] {
        connections.filter { connection in
            guard let authenticatedCreatorID,
                  connection.creator_user_id == authenticatedCreatorID,
                  NativeTikTokConnectionPolicy.isVerifiedTimestamp(connection.ownership_verified_at),
                  [.connected, .syncPending, .healthy].contains(connection.state) else {
                return false
            }
            switch detail.campaign_type {
            case .tiktokShop: return connection.platform == .tiktokShop
            case .metaAds: return connection.platform == .instagram || connection.platform == .facebook
            case .ugc:
                return requiredPlatform == nil || connection.platform == requiredPlatform
            }
        }
    }

    private var selectedConnections: [CreatorSocialConnection] {
        selectedIDs.compactMap { selectedID in
            eligibleConnections.first { $0.id == selectedID }
        }
    }

    private var canSubmit: Bool {
        canSubmit(at: intakeNow)
    }

    private func canSubmit(at now: Date) -> Bool {
        !loading && !loadError && loadedContextMatches
            && authenticatedCreatorID != nil
            && authenticatedCreatorID == currentCreatorID
            && !campaignVersionStale && !campaignBriefRefreshFailed
            && !CampaignApplicationAccountRefreshPolicy.blocksSubmission(
                refreshFailed: campaignConnectionsRefreshFailed,
                accountRequired: accountRequired,
                hasSelectedAccounts: !selectedIDs.isEmpty
            )
            && !checkingCampaignBrief && !sending && pending == nil && receipt == nil
            && ruleAvailable && !hasExceededPlatformLimit
            && missingRequiredPlatforms.isEmpty
            && (!accountRequired || !selectedIDs.isEmpty)
            && CampaignIntakePresentation.isOpen(
                detail.application_intake, closesAt: detail.applications_close_at, now: now
            )
    }

    private var isSubmitDisabled: Bool {
        sending || (pending == nil && (!canSubmit || pitchCharacterCount > 1500))
    }

    private var accountSelectionStatusShownInPanel: Bool {
        guard !campaignVersionStale, ruleAvailable,
              CampaignIntakePresentation.isOpen(
                detail.application_intake, closesAt: detail.applications_close_at, now: intakeNow
              ),
              pitchCharacterCount <= 1500, !hasExceededPlatformLimit else {
            return false
        }
        return CampaignApplicationStatusRules.requiresVerifiedAccount(
            accountRequired: accountRequired,
            eligibleCount: eligibleConnections.count
        ) || !missingRequiredPlatforms.isEmpty || (accountRequired && selectedIDs.isEmpty)
    }

    private var pitchCharacterCount: Int { pitch.unicodeScalars.count }

    private var campaignApplicationDeadline: Date? {
        CampaignIntakePresentation.futureDeadline(detail.applications_close_at, now: intakeNow)
    }

    private var campaignDueDate: Date? {
        guard let value = detail.due_at else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private var shopProductURL: URL? {
        guard detail.campaign_type == .tiktokShop else { return nil }
        return safeExternalURL(detail.shop?.shop_product_url)
    }

    private var shopProductVideoURL: URL? {
        guard detail.campaign_type == .tiktokShop else { return nil }
        return safeExternalURL(detail.shop?.product_video_url)
    }

    private var campaignFee: String? {
        guard let minor = detail.flat_pay_minor, minor >= 0,
              let code = detail.currency_code, code.count == 3 else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        let divisor = pow(10.0, Double(formatter.maximumFractionDigits))
        return formatter.string(from: NSNumber(value: Double(minor) / divisor))
    }

    private var campaignCompensationSummary: String {
        var terms = [String]()
        if let campaignFee { terms.append("Flat fee \(campaignFee)") }
        if nonempty(detail.commission_terms) != nil { terms.append("Commission terms") }
        if nonempty(detail.product_terms) != nil { terms.append("Product terms") }
        if nonempty(detail.reimbursement_terms) != nil { terms.append("Reimbursement terms") }
        return terms.isEmpty ? "Compensation not listed" : terms.joined(separator: " · ")
    }

    private var campaignUsageRights: [(label: String, value: String)] {
        let general = nonempty(detail.rights_summary)
        let ugc = nonempty(detail.ugc?.usage_terms)
        let meta = nonempty(detail.meta_ads?.usage_terms)
        var terms = [(label: String, value: String)]()
        if let general {
            terms.append(("Usage rights", general))
        }
        if let ugc, ugc != general {
            terms.append(("UGC usage", ugc))
        }
        if let meta, meta != general, meta != ugc {
            terms.append(("Meta Ads usage", meta))
        }
        return terms
    }

    private var hasCampaignDetails: Bool {
        [detail.brief, detail.requirements, detail.deliverables_summary,
         detail.rights_summary, campaignAccountRequirementSummary, detail.commission_terms,
         detail.product_terms, detail.reimbursement_terms,
         detail.ugc?.usage_terms, detail.meta_ads?.usage_terms,
         detail.shop?.product_name]
            .contains { nonempty($0) != nil }
            || !detail.deliverable_items.isEmpty
            || campaignApplicationDeadline != nil
            || campaignDueDate != nil
            || campaignFee != nil
    }

    private var campaignDetailsSummary: String {
        var facts = [campaignCompensationSummary]
        if CampaignIntakePresentation.isOpen(
            detail.application_intake, closesAt: detail.applications_close_at, now: intakeNow
        ), let date = campaignApplicationDeadline {
            facts.append("Apply by \(date.formatted(date: .abbreviated, time: .shortened))")
        } else {
            facts.append(CampaignIntakePresentation.label(
                detail.application_intake, closesAt: detail.applications_close_at, now: intakeNow
            ))
        }
        if let date = campaignDueDate {
            facts.append("Deliver by \(date.formatted(date: .abbreviated, time: .shortened))")
        }
        return facts.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
                ZStack {
                    CosignWorkspaceBackground(isDark: dark)
                    ScrollViewReader { scrollProxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                campaignHeading
                                applicationStateContent
                            }
                            .frame(maxWidth: 640, alignment: .leading)
                            .frame(maxWidth: .infinity)
                            .padding(.horizontal, CosignTheme.mobileContentInset)
                            .padding(.top, 12)
                            .padding(.bottom, 28)
                        }
                        .onChange(of: errorMessage) { _, message in
                            guard message != nil else { return }
                            withAnimation(.easeOut(duration: 0.2)) {
                                scrollProxy.scrollTo("campaign-application-error", anchor: .center)
                            }
                        }
                        .scrollIndicators(.hidden)
                        .scrollDismissesKeyboard(.interactively)
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if !loading && loadedContextMatches && !loadError && !signInRequired && receipt == nil {
                            submitFooter
                        }
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Back to campaign") { dismiss() }
                            .accessibilityHint("Returns to the campaign detail and refreshes its application status.")
                            .accessibilityIdentifier("campaign.application.back-to-campaign")
                    }
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { pitchFocused = false }
                    }
                }
                .navigationDestination(isPresented: $showingSocialAccounts) {
                    CreatorProfileAccountsView(appearance: dark ? .dark : .light)
                }
                .navigationDestination(isPresented: $showingApplicationReview) {
                    applicationReviewDestination
                }
            }
            .task(id: loadTaskID) { await load() }
            .task { await watchAuthChanges() }
            .task {
                while !Task.isCancelled {
                    do {
                        try await Task.sleep(nanoseconds: 30_000_000_000)
                    } catch {
                        return
                    }
                    intakeNow = Date()
                }
            }
            .fullScreenCover(isPresented: $showingSignIn) {
                EmailAuthPreviewView(
                    onAuthenticated: { ownerID in
                        authenticatedCreatorID = ownerID
                        showingSignIn = false
                        Task { await load() }
                    },
                    onBackToWelcome: { showingSignIn = false }
                )
            }
            .onChange(of: showingSocialAccounts) { wasShowing, isShowing in
                guard wasShowing, !isShowing else { return }
                Task { await load() }
            }
            .onChange(of: selectedIDs) { _, _ in scheduleDraftSave() }
            .onChange(of: scenePhase) { previousPhase, nextPhase in
                guard nextPhase == .active else { return }
                intakeNow = Date()
                if CampaignApplicationForegroundBriefPolicy.shouldRefresh(
                    wasActive: previousPhase == .active,
                    isActive: nextPhase == .active,
                    hasCurrentCreator: loadedContextMatches
                        && authenticatedCreatorID != nil
                        && authenticatedCreatorID == currentCreatorID,
                    hasUnresolvedApplication: receipt != nil || pending != nil,
                    isLoading: loading,
                    isSending: sending,
                    isAlreadyChecking: checkingCampaignBrief
                ) {
                    beginCampaignAvailabilityCheck()
                }
                guard CampaignApplicationForegroundRefreshPolicy.shouldRefresh(
                    wasActive: previousPhase == .active,
                    isActive: nextPhase == .active,
                    hasSavedSubmission: receipt != nil || pending != nil,
                    hasAuthenticatedCreator: loadedContextMatches
                        && authenticatedCreatorID != nil
                        && authenticatedCreatorID == currentCreatorID,
                    isLoading: loading,
                    isSending: sending
                ) else { return }
                Task { await load() }
            }
            .onDisappear {
                draftSaveTask?.cancel()
                persistDraft()
            }
    }

    private var campaignHeading: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(detail.brand_display_name)
                Text("·").accessibilityHidden(true)
                Text(campaignTypeLabel)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)

            Text(nonempty(detail.title) ?? "Campaign brief")
                .font(.system(.title2, design: .rounded, weight: .bold))
                .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.4)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var applicationStateContent: some View {
        if loading || !loadedContextMatches {
            stateCard("Checking eligibility and accounts…", loading: true)
        } else if signInRequired {
            applicationSignInCard
        } else if loadError {
            applicationLoadErrorCard
        } else if receipt != nil {
            applicationReceiptCard
        } else {
            form
        }
    }

    private var applicationSignInCard: some View {
        stateCard(pending == nil ? "Sign in to apply" : "Sign in to resume") {
            applicationSignInDetails
        }
    }

    private var applicationSignInDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(resumeAccountMismatch
                ? "Use the Cosign account that started this application."
                : pending == nil
                    ? "Apply with your Creator account."
                    : "Your selections are still here. Sign in to continue the same submission.")
                .font(.subheadline)
                .foregroundStyle(muted)

            Button(resumeAccountMismatch ? "Switch account" : pending == nil ? "Sign in" : "Sign in again") {
                showingSignIn = true
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 48)
            .buttonStyle(.borderedProminent)
            .tint(CosignTheme.selectionAccent(isDark: dark))
        }
    }

    private var applicationLoadErrorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            stateCard("Application details couldn't load.") {
                applicationLoadErrorDetails
            }
            Button { Task { await load() } } label: {
                Text("Try again")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.bordered)
            .tint(CosignTheme.selectionAccent(isDark: dark))
            .accessibilityLabel("Retry loading application details")
            .accessibilityHint("Reloads the campaign requirements and verified accounts.")
            .accessibilityIdentifier("campaign.application.load-retry")
        }
    }

    private var applicationLoadErrorDetails: some View {
        Text(errorMessage ?? "Campaign requirements and verified accounts are unavailable.")
            .font(.subheadline)
            .foregroundStyle(muted)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var applicationReceiptCard: some View {
        let status = applicationState
        return stateCard(
            status.map { CreatorApplicationStatusPresentation.title(for: $0) } ?? "Application received",
            applicationState: status
        ) {
            applicationReceiptDetails(for: status)
        }
        .accessibilityIdentifier("campaign.application.receipt")
    }

    private func applicationReceiptDetails(for status: CosignApplicationState?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(status.map { CreatorApplicationStatusPresentation.detail(for: $0) }
                 ?? "Refresh to see the current review status.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .accessibilityAddTraits(.updatesFrequently)

            if status == .accepted {
                NavigationLink {
                    NavigationStack {
                        CreatorDealsView()
                    }
                } label: {
                    Label("Open Deals", systemImage: "arrow.up.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)
                .tint(CosignTheme.selectionAccent(isDark: dark))
                .accessibilityIdentifier("campaign.application.open-deals")
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if pending != nil {
                Button("Check confirmation") {
                    Task { await load() }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(sending)
                .accessibilityLabel("Check application confirmation")
                .accessibilityHint("Checks whether the saved request was received.")
                .accessibilityIdentifier("campaign.application.retry-confirmation")
            } else {
                Button("Refresh status") { Task { await load() } }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityHint("Reloads the current application status from Cosign.")
                    .accessibilityIdentifier("campaign.application.refresh-status")
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let earlierSubmissionVersion {
                notice(
                    "Your application for brief version \(earlierSubmissionVersion) is on file.",
                    symbol: "checkmark.circle", isError: false
                )
            }
            if campaignVersionStale {
                notice(
                    "This brief changed. Close this form and review the latest version before applying.",
                    symbol: "arrow.clockwise", isError: true
                )
            } else if campaignBriefRefreshFailed {
                notice(
                    "The latest campaign details couldn’t be checked. Your draft is saved, but you can’t apply until the brief is checked.",
                    symbol: "wifi.slash", isError: true
                ) {
                    Button(checkingCampaignBrief ? "Checking campaign…" : "Check campaign again") {
                        beginCampaignAvailabilityCheck()
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(checkingCampaignBrief)
                    .accessibilityIdentifier("campaign.application.refresh-brief")
                }
            } else if campaignConnectionsRefreshFailed {
                notice(
                    "Your verified accounts couldn’t be refreshed. Your selections are saved; check again before applying with an account.",
                    symbol: "wifi.slash", isError: true
                ) {
                    Button(checkingCampaignBrief ? "Checking accounts…" : "Check accounts again") {
                        beginCampaignAvailabilityCheck()
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .disabled(checkingCampaignBrief)
                    .accessibilityIdentifier("campaign.application.refresh-accounts")
                }
            } else if checkingCampaignBrief {
                Label("Checking campaign details and verified accounts…", systemImage: "arrow.clockwise")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .accessibilityAddTraits(.updatesFrequently)
            } else if let pending {
                notice(
                    pending.version == detail.published_version
                        ? "Your application status is still unconfirmed."
                        : "Confirm the saved application for the earlier brief before applying again.",
                    symbol: "clock.arrow.circlepath", isError: false
                ) {
                    Button("Check saved application") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(sending)
                        .accessibilityIdentifier("campaign.application.check-saved")
                }
            }
            campaignDetailsDisclosure
            if !ruleAvailable {
                notice(unavailableRuleMessage, symbol: "exclamationmark.triangle.fill", isError: true)
            } else if eligibleConnections.isEmpty && !accountRequired {
                Label("Accounts are optional.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                panel("Verified accounts") {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(accountRequirementSummary)
                                .font(.caption)
                                .foregroundStyle(muted)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                            Spacer(minLength: 8)
                            selectedAccountsCount
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(accountRequirementSummary)
                                .font(.caption)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                            selectedAccountsCount
                        }
                    }
                    ForEach(eligibleConnections, id: \.id) { connection in
                        let selected = selectedIDs.contains(connection.id)
                        Button { toggle(connection.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected
                                      ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .frame(width: 23)
                                Text(platformLabel(connection.platform)
                                     + (connection.displayIdentity.map { " · \($0)" } ?? ""))
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer()
                            }
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                                    .frame(height: 1)
                                    .accessibilityHidden(true)
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(sending || pending != nil || campaignVersionStale ||
                            checkingCampaignBrief ||
                            (campaignConnectionsRefreshFailed && !selected) ||
                            (!selectedIDs.contains(connection.id)
                             && isPlatformAtLimit(connection.platform)))
                        .foregroundStyle(selected
                            ? CosignTheme.selectionAccent(isDark: dark) : ink)
                        .accessibilityLabel(platformLabel(connection.platform)
                            + (connection.displayIdentity.map { ", \($0)" } ?? " account"))
                        .accessibilityValue(selected ? "Selected" : "Not selected")
                        .accessibilityHint(selected
                            ? "Removes this account from your application"
                            : isPlatformAtLimit(connection.platform)
                                ? "This brief allows no more accounts on this platform"
                                : "Adds this verified account to your application")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    if eligibleConnections.isEmpty {
                        Label(accountLinkingMessage ?? "No verified accounts are connected.",
                              systemImage: accountRequired ? "link" : "info.circle")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    } else if let accountLinkingMessage {
                        Label(accountLinkingMessage, systemImage: "link")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                    if accountLinkingMessage != nil && pending == nil {
                        Button {
                            showingSocialAccounts = true
                        } label: {
                            Label("Manage social accounts", systemImage: "arrow.up.right")
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .disabled(sending || campaignVersionStale || pending != nil)
                        .accessibilityHint("Opens your Creator social account settings to connect or verify an account.")
                        .accessibilityIdentifier("campaign.application.manage-accounts")
                    }
                    if let accountSelectionGuidance {
                        Label(accountSelectionGuidance, systemImage: "person.2")
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            panel("Pitch") {
                HStack {
                    Text("Optional")
                        .font(.caption).foregroundStyle(muted)
                    Spacer()
                    Text("\(pitchCharacterCount) / 1,500")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(pitchCharacterCount > 1500
                            ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                        .accessibilityLabel("\(pitchCharacterCount) of 1,500 characters")
                }
                TextEditor(text: $pitch)
                    .font(.body)
                    .foregroundColor(ink)
                    .frame(minHeight: 124)
                    .scrollContentBackground(.hidden)
                    .padding(11)
                    .background(dark ? surface.opacity(0.9) : CosignTheme.softSurface,
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if pitch.isEmpty {
                            Text("Why are you a fit for this brief?")
                                .font(.body)
                                .foregroundStyle(muted.opacity(0.82))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 19)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).strokeBorder(
                        dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
                    ))
                    .focused($pitchFocused)
                    .disabled(sending || pending != nil || campaignVersionStale)
                    .accessibilityLabel("Optional application pitch")
                    .accessibilityHint("Up to 1,500 characters.")
                    .onChange(of: pitch) { _, _ in
                        errorMessage = nil
                        scheduleDraftSave()
                    }
                draftSaveFeedback
            }
            if let errorMessage {
                notice(errorMessage, symbol: "exclamationmark.triangle.fill", isError: true)
                .id("campaign-application-error")
            }
        }
    }

    private var submitFooter: some View {
        VStack(spacing: 7) {
            Text(pending == nil
                 ? "The Brand will see the accounts you select and your pitch."
                 : "Retry sends the same saved accounts and pitch.")
                .font(.caption)
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            if pending == nil, let status = nextActionStatus,
               !accountSelectionStatusShownInPanel {
                Label(status.message, systemImage: status.symbol)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(status.isError
                        ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button {
                if pending != nil {
                    Task { await submit(retry: true) }
                } else {
                    showingApplicationReview = true
                }
            } label: {
                Label(sending ? "Submitting…"
                      : pending != nil ? "Retry saved request" : "Review application",
                      systemImage: pending != nil ? "arrow.clockwise" : "doc.text.magnifyingglass")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.plain)
            .disabled(isSubmitDisabled)
            .accessibilityHint(pending != nil
                ? "Sends the same saved application request."
                : campaignVersionStale
                    ? "Close this form and review the latest campaign version before applying."
                    : nextActionStatus?.message ?? "Review your accounts and pitch before sending.")
            .accessibilityLabel(sending ? "Submitting application"
                : pending != nil ? "Retry original application"
                : "Review application")
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier(pending != nil
                ? "campaign.application.retry"
                : "campaign.application.review")
            .foregroundStyle(CosignTheme.primaryActionForeground(
                isEnabled: !isSubmitDisabled, isDark: dark
            ))
            .background(CosignTheme.purple.opacity(isSubmitDisabled ? 0.5 : 1), in: Capsule())
        }
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    private var applicationReviewDestination: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Review application")
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.5)
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Text("Check your application and the campaign terms before sending.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(detail.brand_display_name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        Text(nonempty(detail.title) ?? "Campaign brief")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(campaignTypeLabel)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(muted)
                        Text(campaignCompensationSummary)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 16)
                    .overlay(alignment: .top) { reviewDivider }
                    .overlay(alignment: .bottom) { reviewDivider }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Your application")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        if selectedConnections.isEmpty {
                            reviewDetailText("Verified accounts", value: "No accounts attached")
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Verified accounts")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                ForEach(selectedConnections, id: \.id) { connection in
                                    Label(
                                        platformLabel(connection.platform)
                                            + (connection.displayIdentity.map { " · \($0)" } ?? ""),
                                        systemImage: "checkmark.circle.fill"
                                    )
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        reviewDetailText(
                            "Pitch",
                            value: nonempty(pitch) ?? "No pitch added"
                        )
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Campaign terms")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        reviewDetailText("Brief", value: detail.brief)
                        reviewDetailText("Requirements", value: detail.requirements)
                        reviewDetailText("Account requirements", value: campaignAccountRequirementSummary)
                        reviewDetailText("Featured product", value: detail.shop?.product_name)
                        if let shopProductURL {
                            Link("View product", destination: shopProductURL)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                                .accessibilityLabel("View product, opens in browser")
                        }
                        if let shopProductVideoURL {
                            Link("View product video", destination: shopProductVideoURL)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                                .accessibilityLabel("View product video, opens in browser")
                        }
                        reviewDetailText("Deliverables", value: detail.deliverables_summary)
                        if !detail.deliverable_items.isEmpty {
                            VStack(alignment: .leading, spacing: 7) {
                                Text("Deliverable checklist")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(muted)
                                ForEach(Array(detail.deliverable_items.enumerated()), id: \.element.id) { index, item in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("\(index + 1). \(item.title)")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(ink)
                                        if let instructions = nonempty(item.instructions) {
                                            Text(instructions)
                                                .font(.subheadline)
                                                .foregroundStyle(muted)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }
                        }
                        ForEach(Array(campaignUsageRights.enumerated()), id: \.offset) { _, term in
                            reviewDetailText(term.label, value: term.value)
                        }
                        reviewDetailText("Commission", value: detail.commission_terms)
                        reviewDetailText("Product", value: detail.product_terms)
                        reviewDetailText("Reimbursement", value: detail.reimbursement_terms)
                        if let date = campaignApplicationDeadline {
                            reviewDetailText("Apply by", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if let date = campaignDueDate {
                            reviewDetailText("Deliver by", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if !hasCampaignDetails {
                            Text("No additional campaign terms are listed.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 16)
                    .overlay(alignment: .top) { reviewDivider }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            reviewFooter
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Edit application") { showingApplicationReview = false }
                    .accessibilityHint("Returns to your application so you can make changes.")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var reviewDivider: some View {
        Rectangle()
            .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var reviewFooter: some View {
        VStack(spacing: 7) {
            Text("The Brand will receive the accounts and pitch shown above.")
                .font(.caption)
                .foregroundStyle(muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await submit(retry: false) }
            } label: {
                Group {
                    if checkingCampaignBrief {
                        ProgressView("Checking application…")
                    } else {
                        Label("Send application", systemImage: "paperplane.fill")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 54)
            }
            .buttonStyle(.plain)
            .disabled(isSubmitDisabled)
            .accessibilityHint("Sends this application to the Brand for review.")
            .accessibilityIdentifier("campaign.application.submit")
            .foregroundStyle(CosignTheme.primaryActionForeground(
                isEnabled: !isSubmitDisabled, isDark: dark
            ))
            .background(CosignTheme.purple.opacity(isSubmitDisabled ? 0.5 : 1), in: Capsule())
        }
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 9)
        .padding(.bottom, 8)
        .frame(maxWidth: 680)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    @ViewBuilder
    private func reviewDetailText(_ title: String, value: String?) -> some View {
        if let value = nonempty(value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private var draftSaveFeedback: some View {
        switch draftSaveState {
        case .idle:
            EmptyView()
        case .saving:
            Label("Saving draft…", systemImage: "arrow.triangle.2.circlepath")
                .font(.caption)
                .foregroundStyle(muted)
                .accessibilityAddTraits(.updatesFrequently)
        case .saved:
            Label("Draft saved on this device", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                .accessibilityAddTraits(.updatesFrequently)
        case .failed:
            HStack(spacing: 10) {
                Label("Draft couldn’t be saved", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Retry") { scheduleDraftSave() }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityHint("Saves the current application draft on this device.")
            }
            .accessibilityAddTraits(.updatesFrequently)
        }
    }

    private var nextActionStatus: (message: String, symbol: String, isError: Bool)? {
        nextActionStatus(at: intakeNow)
    }

    private func nextActionStatus(at now: Date) -> (message: String, symbol: String, isError: Bool)? {
        if campaignVersionStale {
            return ("Review the latest brief before applying.", "arrow.clockwise", true)
        }
        guard ruleAvailable else {
            return (unavailableRuleMessage, "exclamationmark.triangle", true)
        }
        guard CampaignIntakePresentation.isOpen(
            detail.application_intake, closesAt: detail.applications_close_at, now: now
        ) else {
            return (CampaignIntakePresentation.label(
                detail.application_intake, closesAt: detail.applications_close_at, now: now
            ), "lock.fill", true)
        }
        if pitchCharacterCount > 1500 {
            return ("Shorten your pitch to 1,500 characters.", "exclamationmark.circle", true)
        }
        if hasExceededPlatformLimit {
            return ("Remove extra account selections to continue.", "exclamationmark.circle", true)
        }
        if CampaignApplicationStatusRules.requiresVerifiedAccount(
            accountRequired: accountRequired,
            eligibleCount: eligibleConnections.count
        ) {
            return (
                accountLinkingMessage ?? "Connect a verified account to apply.",
                "link",
                true
            )
        }
        if !missingRequiredPlatforms.isEmpty {
            let platforms = missingRequiredPlatforms.map(platformLabel).joined(separator: " and ")
            let message = missingRequiredPlatforms.count == 1
                ? "Select 2 verified \(platforms) accounts (\(selectedAccountCount(for: missingRequiredPlatforms[0]))/2)."
                : "Select 2 verified accounts for \(platforms)."
            return (message, "person.2", false)
        }
        if accountRequired && selectedIDs.isEmpty {
            return ("Select a verified account to apply.", "checkmark.square", false)
        }
        return nil
    }

    private var campaignDetailsDisclosure: some View {
        DisclosureGroup(isExpanded: $showingCampaignDetails) {
            VStack(alignment: .leading, spacing: 14) {
                detailText("Brief", value: detail.brief)
                detailText("Requirements", value: detail.requirements)
                if let campaignFee {
                    detailText("Fixed fee", value: campaignFee)
                }
                detailText("Commission", value: detail.commission_terms)
                detailText("Product", value: detail.product_terms)
                detailText("Featured product", value: detail.shop?.product_name)
                if let shopProductURL {
                    Link("View product", destination: shopProductURL)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel("View product, opens in browser")
                }
                if let shopProductVideoURL {
                    Link("View product video", destination: shopProductVideoURL)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                        .accessibilityLabel("View product video, opens in browser")
                }
                detailText("Reimbursement", value: detail.reimbursement_terms)
                detailText("Deliverables", value: detail.deliverables_summary)
                if !detail.deliverable_items.isEmpty {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Deliverable checklist")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(muted)
                        ForEach(Array(detail.deliverable_items.enumerated()), id: \.element.id) { index, item in
                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(index + 1). \(item.title)")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(ink)
                                if let instructions = nonempty(item.instructions) {
                                    Text(instructions)
                                        .font(.footnote)
                                        .foregroundStyle(muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                ForEach(Array(campaignUsageRights.enumerated()), id: \.offset) { _, term in
                    detailText(term.label, value: term.value)
                }
                detailText("Account requirements", value: campaignAccountRequirementSummary)
                if let date = campaignApplicationDeadline {
                    detailText("Apply by", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if let date = campaignDueDate {
                    detailText("Deliver by", value: date.formatted(date: .abbreviated, time: .shortened))
                }
                if !hasCampaignDetails {
                    Text("No additional public brief details are available.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.top, 9)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Campaign details")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text(campaignDetailsSummary)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .tint(CosignTheme.selectionAccent(isDark: dark))
        .padding(.vertical, 13)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
        }
        .accessibilityHint("Shows the brief, schedule, pay, deliverables and rights.")
    }

    @ViewBuilder
    private func detailText(_ title: String, value: String?) -> some View {
        if let value = nonempty(value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func panel<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 15)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
        }
    }

    private func stateCard<Content: View>(
        _ title: String, loading: Bool = false,
        applicationState: CosignApplicationState? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let statusColor: Color = switch applicationState {
        case .submitted, .underReview:
            CosignTheme.selectionAccent(isDark: dark)
        case .accepted:
            dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .passed, .withdrawnByCreator, .campaignClosed, nil:
            muted
        }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let applicationState {
                    Image(systemName: CreatorApplicationStatusPresentation.symbol(for: applicationState))
                        .font(.headline)
                        .foregroundStyle(statusColor)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.headline)
                    .foregroundStyle(applicationState == nil ? ink : statusColor)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
            .accessibilityAddTraits(loading || applicationState != nil ? .updatesFrequently : [])
            if loading {
                ProgressView()
                    .tint(CosignTheme.selectionAccent(isDark: dark))
                    .accessibilityLabel(title)
            }
            content()
        }
        .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
        .padding(.vertical, 12)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                .frame(height: 1)
        }
    }

    private func stateCard(
        _ title: String, loading: Bool = false,
        applicationState: CosignApplicationState? = nil
    ) -> some View {
        stateCard(title, loading: loading, applicationState: applicationState) {
            EmptyView()
        }
    }

    private func notice<Content: View>(
        _ message: String, symbol: String, isError: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let accent = isError
            ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
            : (dark ? CosignTheme.darkMuted : CosignTheme.muted)
        return VStack(alignment: .leading, spacing: 9) {
            Label(message, systemImage: symbol)
                .font(.footnote.weight(isError ? .semibold : .regular))
                .foregroundStyle(accent)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(isError ? .updatesFrequently : [])
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(isError ? 12 : 0)
        .background {
            if isError {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(accent.opacity(dark ? 0.1 : 0.075))
            }
        }
        .overlay {
            if isError {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(accent.opacity(dark ? 0.24 : 0.18), lineWidth: 1)
            }
        }
    }

    private func notice(_ message: String, symbol: String, isError: Bool) -> some View {
        notice(message, symbol: symbol, isError: isError) {
            EmptyView()
        }
    }

    private func toggle(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.removeAll { $0 == id }
        } else if selectedIDs.count >= 10 {
            errorMessage = "Choose up to ten accounts."
            return
        } else if let connection = connections.first(where: { $0.id == id }),
                  isPlatformAtLimit(connection.platform) {
            errorMessage = "This brief allows only the required number of accounts for that platform."
            return
        } else {
            selectedIDs.append(id)
        }
        errorMessage = nil
    }

    private var hasExceededPlatformLimit: Bool {
        Set(connections.map(\.platform)).contains { platform in
            selectedAccountCount(for: platform) >
                (requiredTwoAccountPlatforms.contains(platform) ? 2 : 1)
        }
    }

    private var missingRequiredPlatforms: [CosignSocialPlatform] {
        requiredTwoAccountPlatforms.filter { selectedAccountCount(for: $0) != 2 }
    }

    private func selectedAccountCount(for platform: CosignSocialPlatform) -> Int {
        selectedIDs.filter { id in
            connections.first(where: { $0.id == id })?.platform == platform
        }.count
    }

    private func isPlatformAtLimit(_ platform: CosignSocialPlatform) -> Bool {
        selectedAccountCount(for: platform) >=
            (requiredTwoAccountPlatforms.contains(platform) ? 2 : 1)
    }

    private func platformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    private var campaignTypeLabel: String {
        switch detail.campaign_type {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private func loadContextIsCurrent(
        _ request: Int,
        campaignID: UUID,
        publishedVersion: Int,
        creatorID: UUID?
    ) -> Bool {
        !Task.isCancelled && CampaignApplicationContextPolicy.matches(
            requestGeneration: request,
            activeGeneration: loadGeneration,
            requestedCampaignID: campaignID,
            activeCampaignID: detail.campaign_id,
            requestedPublishedVersion: publishedVersion,
            activePublishedVersion: detail.published_version,
            requestedCreatorID: creatorID,
            activeCreatorID: currentCreatorID
        )
    }

    private func submissionContextIsCurrent(
        request: Int,
        loadRequest: Int,
        campaignID: UUID,
        publishedVersion: Int,
        creatorID: UUID
    ) -> Bool {
        request == submissionGeneration
            && (try? CosignBackend.client.auth.currentSession?.user.id) == creatorID
            && loadContextIsCurrent(
                loadRequest,
                campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: creatorID
            )
    }

    private func applicationIdentityIsCurrent(
        campaignID: UUID,
        publishedVersion: Int,
        creatorID: UUID
    ) -> Bool {
        CampaignApplicationContextPolicy.identityMatches(
            requestedCampaignID: campaignID,
            activeCampaignID: detail.campaign_id,
            requestedPublishedVersion: publishedVersion,
            activePublishedVersion: detail.published_version,
            requestedCreatorID: creatorID,
            activeCreatorID: currentCreatorID
        )
    }

    private func scheduleDraftSave() {
        guard canPersistDraft else { return }
        draftSaveTask?.cancel()
        draftSaveState = .saving
        draftSaveTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 400_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            persistDraft()
        }
    }

    private var canPersistDraft: Bool {
        !loading && !loadError && !signInRequired && pending == nil && receipt == nil
            && loadedContextMatches && authenticatedCreatorID != nil
            && authenticatedCreatorID == currentCreatorID
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextCreatorID = session?.user.id
            guard nextCreatorID != currentCreatorID else { continue }
            currentCreatorID = nextCreatorID
            guard event != .initialSession || nextCreatorID != loadedCreatorID else { continue }
            // Do not leave the previous Creator's accounts or pitch visible in
            // the review sheet while the new identity's eligibility loads.
            showingApplicationReview = false
            // Reload so load() clears the prior Creator's draft, selected
            // accounts, and receipt before showing the new identity's state.
            draftSaveTask?.cancel()
            draftSaveTask = nil
            await load()
        }
    }

    @MainActor private func persistDraft() {
        guard canPersistDraft, let creatorID = authenticatedCreatorID else { return }
        let draft = CampaignApplicationDraft(
            campaignID: detail.campaign_id,
            version: detail.published_version,
            creatorID: creatorID,
            accountIDs: selectedIDs,
            pitch: pitch
        )
        do {
            try CampaignApplicationDraftStore.save(draft)
            draftSaveState = draft.isEmpty ? .idle : .saved
        } catch {
            draftSaveState = .failed
        }
    }

    @MainActor private func finishStaleSubmission(_ attempt: Attempt, request: Int) {
        guard request == submissionGeneration else { return }
        sending = false
        pending = attempt
        if let activeCreatorID = currentCreatorID, activeCreatorID != attempt.creatorID {
            authenticatedCreatorID = nil
            signInRequired = true
            resumeAccountMismatch = true
            errorMessage = "Sign in with the Cosign account used to start this application."
        } else if currentCreatorID == nil {
            authenticatedCreatorID = nil
            signInRequired = true
            resumeAccountMismatch = false
            errorMessage = "Your session expired. Sign in again to resume this submission."
        }
    }

    @MainActor private func retireConfirmedAttempt(_ attempt: Attempt) -> Bool {
        do {
            try CampaignApplicationAttemptStore.clear(attempt)
        } catch {
            return false
        }
        pending = nil
        if let draft = try? CampaignApplicationDraftStore.load(
            campaignID: attempt.campaignID, creatorID: attempt.creatorID, version: attempt.version
        ), draft.accountIDs == attempt.accountIDs,
           draft.pitch.trimmingCharacters(in: .whitespacesAndNewlines) == (attempt.pitch ?? "") {
            try? CampaignApplicationDraftStore.clear(
                campaignID: attempt.campaignID, creatorID: attempt.creatorID, version: attempt.version
            )
        }
        return true
    }

    @MainActor private func load(saveCurrentDraft: Bool = true) async {
        draftSaveTask?.cancel()
        if saveCurrentDraft { persistDraft() }
        if checkingCampaignBrief { campaignBriefRefreshFailed = true }
        campaignBriefRefreshGeneration += 1
        checkingCampaignBrief = false
        loadGeneration += 1
        let request = loadGeneration
        submissionGeneration += 1
        sending = false
        let campaignID = detail.campaign_id
        let publishedVersion = detail.published_version
        let creatorIDAtStart = currentCreatorID
        let contextChanged = loadedCampaignID != campaignID ||
            loadedPublishedVersion != publishedVersion || loadedCreatorID != creatorIDAtStart
        if contextChanged {
            connections = []
            selectedIDs = []
            pitch = ""
            pending = nil
            receipt = nil
            applicationState = nil
            earlierSubmissionVersion = nil
            campaignVersionStale = false
            campaignBriefRefreshFailed = false
            campaignConnectionsRefreshFailed = false
            showingCampaignDetails = false
            draftSaveState = .idle
        }
        loadedCampaignID = campaignID
        loadedPublishedVersion = publishedVersion
        loadedCreatorID = creatorIDAtStart
        loading = true
        loadError = false
        campaignConnectionsRefreshFailed = false
        draftSaveState = .idle
        signInRequired = false
        applicationState = nil
        resumeAccountMismatch = false
        authenticatedCreatorID = nil
        receipt = nil
        errorMessage = nil
        var validatedCreatorID: UUID?
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let creatorID = session.user.id
            guard !Task.isCancelled, request == loadGeneration,
                  authClient.auth.currentSession?.user.id == creatorID else { return }
            currentCreatorID = creatorID
            validatedCreatorID = creatorID
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion, creatorID: creatorID
            ) else { return }
            authenticatedCreatorID = creatorID
            loadedCreatorID = creatorID
            let savedAttempt = try CampaignApplicationAttemptStore.load(
                campaignID: campaignID, creatorID: creatorID
            )
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion, creatorID: creatorID
            ) else { return }
            pending = savedAttempt
            if let savedAttempt {
                selectedIDs = savedAttempt.accountIDs
                pitch = savedAttempt.pitch ?? ""
            }
            if let pending, pending.creatorID != creatorID {
                loading = false
                signInRequired = true
                resumeAccountMismatch = true
                return
            }
            var recovered: CreatorApplicationStatus?
            if let savedAttempt {
                recovered = try await CampaignApplicationService.submissionReceipt(for: savedAttempt)
                guard loadContextIsCurrent(
                    request, campaignID: campaignID,
                    publishedVersion: publishedVersion, creatorID: creatorID
                ) else { return }
                if recovered != nil {
                    if retireConfirmedAttempt(savedAttempt) {
                        if savedAttempt.version != publishedVersion {
                            earlierSubmissionVersion = savedAttempt.version
                            selectedIDs = []
                            pitch = ""
                        }
                    } else {
                        errorMessage = "Your application is on file. Check again to clear the saved request."
                    }
                }
            }
            let receiptVersion = CampaignApplicationReceiptLookup.initialVersion(
                savedAttempt: pending,
                currentPublishedVersion: publishedVersion
            )
            let own: CreatorApplicationStatus?
            if let recovered, savedAttempt?.version == publishedVersion {
                own = recovered
            } else if let receiptVersion {
                own = try await CampaignApplicationService.applicationStatus(
                    campaignID: campaignID,
                    campaignVersion: receiptVersion,
                    expectedCreatorID: creatorID
                )
            } else {
                own = nil
            }
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion, creatorID: creatorID
            ) else { return }
            if pending == nil, own == nil {
                if let savedDraft = try? CampaignApplicationDraftStore.load(
                    campaignID: campaignID,
                    creatorID: creatorID,
                    version: publishedVersion
                ) {
                    selectedIDs = savedDraft.accountIDs
                    pitch = savedDraft.pitch
                    draftSaveState = .saved
                }
            }
            let accounts = own == nil
                ? try await CampaignApplicationService.listCreatorConnections(
                    creatorUserID: creatorID
                ) : []
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion, creatorID: creatorID
            ) else { return }
            receipt = own?.application_id
            applicationState = own?.application_state
            // Loading an existing receipt is a return visit, not a new
            // submission. Keep the confirmation copy specific to this run.
            connections = accounts
            if pending == nil {
                let eligibleIDs = Set(eligibleConnections.map(\.id))
                selectedIDs.removeAll { !eligibleIDs.contains($0) }
            } else if receipt == nil, errorMessage == nil, let pending {
                errorMessage = pending.version == publishedVersion
                    ? "Check again or retry the same saved application."
                    : "Check or retry your saved application before applying to the new brief."
            }
            loading = false
        } catch let error as AuthError where error == .sessionMissing {
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: validatedCreatorID ?? creatorIDAtStart
            ) else { return }
            loading = false
            signInRequired = true
        } catch let error as PostgrestError where error.code == "28000" {
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: validatedCreatorID ?? creatorIDAtStart
            ) else { return }
            loading = false
            signInRequired = true
        } catch {
            guard loadContextIsCurrent(
                request, campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: validatedCreatorID ?? creatorIDAtStart
            ) else { return }
            loading = false
            loadError = true
            errorMessage = "Campaign requirements, verified accounts, or the saved request couldn't be checked."
        }
    }

    @MainActor private func beginCampaignAvailabilityCheck() {
        guard !checkingCampaignBrief, !loading, !sending,
              pending == nil, receipt == nil,
              loadedContextMatches,
              let creatorID = authenticatedCreatorID,
              currentCreatorID == creatorID else { return }

        campaignBriefRefreshGeneration += 1
        let briefRequest = campaignBriefRefreshGeneration
        let loadRequest = loadGeneration
        checkingCampaignBrief = true
        campaignBriefRefreshFailed = false
        campaignConnectionsRefreshFailed = false
        showingApplicationReview = false
        Task {
            await refreshCampaignAvailability(
                briefRequest: briefRequest,
                loadRequest: loadRequest,
                creatorID: creatorID
            )
        }
    }

    @MainActor private func refreshCampaignAvailability(
        briefRequest: Int,
        loadRequest: Int,
        creatorID: UUID
    ) async {
        let expected = detail
        defer {
            if briefRequest == campaignBriefRefreshGeneration {
                checkingCampaignBrief = false
            }
        }

        do {
            let latest = try await PublicCampaignDetailService.load(
                campaignID: expected.campaign_id
            )
            guard !Task.isCancelled, briefRequest == campaignBriefRefreshGeneration,
                  loadRequest == loadGeneration,
                  loadedContextMatches, currentCreatorID == creatorID else { return }
            guard CampaignApplicationForegroundBriefPolicy.matchesAvailability(
                expectedCampaignID: expected.campaign_id,
                latestCampaignID: latest?.campaign_id,
                expectedVersion: expected.published_version,
                latestVersion: latest?.published_version,
                expectedIntake: expected.application_intake.rawValue,
                latestIntake: latest?.application_intake.rawValue,
                expectedClosesAt: expected.applications_close_at,
                latestClosesAt: latest?.applications_close_at
            ), latest?.campaign_type == expected.campaign_type,
               latest?.ugc?.required_platform == expected.ugc?.required_platform,
               Set(latest?.required_two_account_platforms ?? []) ==
                   Set(expected.required_two_account_platforms ?? []) else {
                campaignVersionStale = true
                campaignBriefRefreshFailed = false
                campaignConnectionsRefreshFailed = false
                errorMessage = nil
                showingApplicationReview = false
                return
            }
            campaignBriefRefreshFailed = false
            do {
                let refreshedConnections = try await CampaignApplicationService.listCreatorConnections(
                    creatorUserID: creatorID
                )
                guard !Task.isCancelled, briefRequest == campaignBriefRefreshGeneration,
                      loadRequest == loadGeneration,
                      loadedContextMatches, currentCreatorID == creatorID else { return }
                connections = refreshedConnections
                selectedIDs = CampaignApplicationAccountRefreshPolicy.retainedSelectedIDs(
                    selectedIDs,
                    eligibleConnectionIDs: eligibleConnections.map(\.id)
                )
                campaignConnectionsRefreshFailed = false
            } catch {
                guard !Task.isCancelled, briefRequest == campaignBriefRefreshGeneration,
                      loadRequest == loadGeneration,
                      loadedContextMatches, currentCreatorID == creatorID else { return }
                campaignConnectionsRefreshFailed = true
            }
        } catch {
            guard !Task.isCancelled, briefRequest == campaignBriefRefreshGeneration,
                  loadRequest == loadGeneration,
                  loadedContextMatches, currentCreatorID == creatorID else { return }
            campaignBriefRefreshFailed = true
            showingApplicationReview = false
        }
    }

    @MainActor private func showConfirmedSubmission(
        applicationID: UUID, status: CosignApplicationState?,
        attempt: Attempt, publishedVersion: Int
    ) async {
        let cleared = retireConfirmedAttempt(attempt)
        if !cleared {
            errorMessage = "Your application is on file. Check again to clear the saved request."
        }
        if attempt.version == publishedVersion {
            receipt = applicationID
            applicationState = status
            onReceived(applicationID, status, attempt.creatorID)
        } else if cleared {
            earlierSubmissionVersion = attempt.version
            selectedIDs = []
            pitch = ""
            await load(saveCurrentDraft: false)
        }
    }

    @MainActor private func submit(retry: Bool) async {
        guard !sending else { return }
        let campaignID = detail.campaign_id
        let publishedVersion = detail.published_version
        let actionTime = Date()
        let loadRequest = loadGeneration
        let attempt: Attempt
        if !retry {
            guard !campaignVersionStale else { return }
            guard canSubmit(at: actionTime) else {
                if !checkingCampaignBrief { showingApplicationReview = false }
                errorMessage = nextActionStatus(at: actionTime)?.message
                    ?? "Review application requirements and try again."
                return
            }
            guard let creatorID = authenticatedCreatorID else {
                signInRequired = true
                return
            }
            let reviewedIDs = selectedIDs
            let reviewedPitch = pitch
            let wasReviewing = showingApplicationReview
            campaignBriefRefreshGeneration += 1
            let briefRequest = campaignBriefRefreshGeneration
            checkingCampaignBrief = true
            await refreshCampaignAvailability(
                briefRequest: briefRequest, loadRequest: loadRequest, creatorID: creatorID
            )
            guard !Task.isCancelled, briefRequest == campaignBriefRefreshGeneration,
                  loadContextIsCurrent(
                    loadRequest, campaignID: campaignID,
                    publishedVersion: publishedVersion, creatorID: creatorID
                  ), !wasReviewing || showingApplicationReview else { return }
            guard selectedIDs == reviewedIDs, pitch == reviewedPitch else {
                showingApplicationReview = false
                errorMessage = "Your application details changed. Review them before sending."
                return
            }
            let checkedAt = Date()
            guard canSubmit(at: checkedAt) else {
                showingApplicationReview = false
                errorMessage = nextActionStatus(at: checkedAt)?.message
                    ?? "Review application requirements and try again."
                return
            }
            let cleanPitch = pitch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleanPitch.unicodeScalars.count <= 1500 else {
                errorMessage = "Shorten your pitch to 1,500 characters."
                return
            }
            attempt = Attempt(
                campaignID: campaignID,
                version: publishedVersion,
                creatorID: creatorID,
                accountIDs: reviewedIDs,
                pitch: cleanPitch.isEmpty ? nil : cleanPitch,
                requestID: UUID()
            )
            showingApplicationReview = false
        } else if let pending {
            attempt = pending
        } else {
            return
        }
        guard CampaignApplicationContextPolicy.attemptBelongsToCurrentContext(
            attemptCampaignID: attempt.campaignID,
            currentCampaignID: campaignID,
            attemptCreatorID: attempt.creatorID,
            authenticatedCreatorID: authenticatedCreatorID,
            currentCreatorID: currentCreatorID
        ) else {
            if currentCreatorID == nil || currentCreatorID != attempt.creatorID {
                signInRequired = true
                resumeAccountMismatch = currentCreatorID != nil
                errorMessage = currentCreatorID == nil
                    ? "Your session expired. Sign in again to resume this submission."
                    : "Sign in with the Cosign account used to start this application."
            } else {
                errorMessage = "This saved request belongs to another campaign. Reload before applying."
            }
            return
        }
        submissionGeneration += 1
        let request = submissionGeneration
        guard submissionContextIsCurrent(
            request: request,
            loadRequest: loadRequest,
            campaignID: campaignID,
            publishedVersion: publishedVersion,
            creatorID: attempt.creatorID
        ) else {
            finishStaleSubmission(attempt, request: request)
            return
        }
        do {
            try CampaignApplicationAttemptStore.save(attempt)
        } catch {
            do {
                if let creatorID = authenticatedCreatorID,
                   let saved = try CampaignApplicationAttemptStore.load(
                    campaignID: campaignID, creatorID: creatorID
                   ) {
                    pending = saved
                    selectedIDs = saved.accountIDs
                    pitch = saved.pitch ?? ""
                    if saved.creatorID != authenticatedCreatorID {
                        signInRequired = true
                        resumeAccountMismatch = true
                    }
                    errorMessage = "A saved application request must be resolved before starting another."
                } else {
                    pending = nil
                    errorMessage = "This device couldn't securely save the application, so it wasn't sent."
                }
            } catch {
                pending = nil
                errorMessage = "The saved application couldn't be checked securely. Retry after reloading."
            }
            return
        }
        pending = attempt
        sending = true
        errorMessage = nil
        do {
            let confirmed = try await CampaignApplicationService.submit(
                campaignID: attempt.campaignID,
                expectedPublishedVersion: attempt.version,
                selectedConnectionIDs: attempt.accountIDs,
                pitch: attempt.pitch,
                requestID: attempt.requestID,
                expectedCreatorID: attempt.creatorID
            )
            guard submissionContextIsCurrent(
                request: request,
                loadRequest: loadRequest,
                campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: attempt.creatorID
            ) else {
                finishStaleSubmission(attempt, request: request)
                return
            }
            let current = try? await CampaignApplicationService.applicationStatus(
                campaignID: attempt.campaignID,
                campaignVersion: attempt.version,
                expectedCreatorID: attempt.creatorID
            )
            guard submissionContextIsCurrent(
                request: request, loadRequest: loadRequest, campaignID: campaignID,
                publishedVersion: publishedVersion, creatorID: attempt.creatorID
            ) else {
                finishStaleSubmission(attempt, request: request)
                return
            }
            await showConfirmedSubmission(
                applicationID: confirmed,
                status: current?.application_id == confirmed ? current?.application_state : nil,
                attempt: attempt, publishedVersion: publishedVersion
            )
        } catch let error as PostgrestError {
            logCampaignApplicationFailure(error, phase: "submit RPC")
            guard submissionContextIsCurrent(
                request: request,
                loadRequest: loadRequest,
                campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: attempt.creatorID
            ) else {
                finishStaleSubmission(attempt, request: request)
                return
            }
            if error.code == "23505" {
                do {
                    let confirmed = try await CampaignApplicationService.submissionReceipt(for: attempt)
                    guard submissionContextIsCurrent(
                        request: request,
                        loadRequest: loadRequest,
                        campaignID: campaignID,
                        publishedVersion: publishedVersion,
                        creatorID: attempt.creatorID
                    ) else {
                        finishStaleSubmission(attempt, request: request)
                        return
                    }
                    if let confirmed {
                        await showConfirmedSubmission(
                            applicationID: confirmed.application_id,
                            status: confirmed.application_state,
                            attempt: attempt, publishedVersion: publishedVersion
                        )
                    } else if ["already_applied", "application_request_conflict"].contains(error.message) {
                        await reject(attempt, message: Self.rejectionMessage(error), versionConflict: false)
                        if error.message == "already_applied", pending == nil {
                            if attempt.version != publishedVersion {
                                selectedIDs = []
                                pitch = ""
                            }
                            await load(saveCurrentDraft: false)
                        }
                    } else {
                        errorMessage = "Your saved application couldn’t be confirmed. Check its status again."
                    }
                } catch {
                    logCampaignApplicationFailure(error, phase: "saved application receipt lookup")
                    guard submissionContextIsCurrent(
                        request: request,
                        loadRequest: loadRequest,
                        campaignID: campaignID,
                        publishedVersion: publishedVersion,
                        creatorID: attempt.creatorID
                    ) else {
                        finishStaleSubmission(attempt, request: request)
                        return
                    }
                    errorMessage = "Submission status is unclear. Retry this request to check its status."
                }
            } else if ["22023", "23514", "42501", "55000", "P0001"].contains(error.code) {
                await reject(
                    attempt,
                    message: Self.rejectionMessage(error),
                    versionConflict: error.code == "P0001"
                )
                guard submissionContextIsCurrent(
                    request: request,
                    loadRequest: loadRequest,
                    campaignID: campaignID,
                    publishedVersion: publishedVersion,
                    creatorID: attempt.creatorID
                ) else {
                    finishStaleSubmission(attempt, request: request)
                    return
                }
                if ["22023", "42501"].contains(error.code), !campaignVersionStale,
                   pending == nil, receipt == nil {
                    let message = errorMessage
                    await load()
                    if applicationIdentityIsCurrent(
                        campaignID: campaignID,
                        publishedVersion: publishedVersion,
                        creatorID: attempt.creatorID
                    ) {
                        errorMessage = message
                    }
                }
            } else if error.code == "28000" {
                if submissionContextIsCurrent(
                    request: request,
                    loadRequest: loadRequest,
                    campaignID: campaignID,
                    publishedVersion: publishedVersion,
                    creatorID: attempt.creatorID
                ) {
                    signInRequired = true
                    resumeAccountMismatch = false
                    errorMessage = "Your session expired. Sign in again to resume this submission."
                } else {
                    finishStaleSubmission(attempt, request: request)
                    return
                }
            } else {
                errorMessage = "Submission status is unclear. Retry this request to check its status."
            }
        } catch let error as AuthError where error == .sessionMissing {
            if submissionContextIsCurrent(
                request: request,
                loadRequest: loadRequest,
                campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: attempt.creatorID
            ) {
                signInRequired = true
                resumeAccountMismatch = false
                errorMessage = "Your session expired. Sign in again to resume this submission."
            } else {
                finishStaleSubmission(attempt, request: request)
                return
            }
        } catch {
            logCampaignApplicationFailure(error, phase: "submit")
            guard submissionContextIsCurrent(
                request: request,
                loadRequest: loadRequest,
                campaignID: campaignID,
                publishedVersion: publishedVersion,
                creatorID: attempt.creatorID
            ) else {
                finishStaleSubmission(attempt, request: request)
                return
            }
            errorMessage = "Submission status is unclear. Retry this request to check its status."
        }
        if request == submissionGeneration { sending = false }
    }

    @MainActor private func reject(
        _ attempt: Attempt, message: String, versionConflict: Bool
    ) async {
        if versionConflict { campaignVersionStale = true }
        do {
            try CampaignApplicationAttemptStore.clear(attempt)
            pending = nil
            errorMessage = message
        } catch {
            pending = attempt
            errorMessage = "\(message) The saved request couldn't be cleared. Retry the same request to resolve it."
        }
    }

    private static func rejectionMessage(_ error: PostgrestError) -> String {
        let detail = error.message.lowercased()
        switch error.code {
        case "42501":
            if detail.contains("creator_not_ready") {
                return "Complete and publish your Creator profile before applying."
            }
            if detail.contains("application_account_unavailable") {
                return "A selected account is no longer verified. Review your account selections."
            }
            return "Your Creator profile or a selected account isn't eligible for this campaign."
        case "55000":
            return "Applications for this campaign are closed."
        case "P0001":
            return "This campaign changed. Close this form and review the latest version before applying."
        case "23505":
            if detail.contains("application_request_conflict") {
                return "This saved request conflicts with another request. Reload before applying again."
            }
            if detail.contains("already_applied") {
                return "An application already exists for this brief version."
            }
            return "An application already exists for this campaign version. Reload the campaign to check its status."
        case "22023":
            if detail.contains("application_account_required") {
                return "Select the verified account required by this brief."
            }
            if detail.contains("application_account_rule_unavailable") {
                return "Cosign can't verify this brief's account requirement yet. No application was sent."
            }
            if detail.contains("application_account_type_invalid") {
                return "The selected account platform doesn't match this brief."
            }
            if detail.contains("application_platform_account_limit_reached") {
                return "This brief allows only the required number of accounts for each platform."
            }
            if detail.contains("application_required_account_pair_missing") {
                return "Select two verified accounts for each platform required by this brief."
            }
            return "Review the verified account requirements and try again."
        default:
            return "This application couldn't be accepted. Review the campaign requirements and try again."
        }
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        guard let value, let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              let host = components.host, !host.isEmpty,
              components.user == nil, components.password == nil,
              let url = components.url else { return nil }
        return url
    }

    private func nonempty(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }
}

import SwiftUI

struct CreatorReviewStepView: View {
    let appearance: CosignAppearance
    let displayName: String
    let handle: String
    let connections: [CreatorSocialConnection]
    let draft: CreatorOnboardingDraft
    let onEditAccounts: () -> Void
    let onEditExperience: () -> Void
    let onEditNiches: () -> Void
    let onEditWork: () -> Void
    let onRefreshConnections: () async throws -> Void
    let onOpenSupport: (() -> Void)?
    let onSaveProgress: () async throws -> Void
    let onComplete: () async throws -> Void

    @State private var finishing = false
    @State private var savingProgress = false
    @State private var finishError: String?
    @State private var connectionRefreshID = 0
    @State private var checkingConnections = false
    @State private var connectionRefreshFailed = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var verifiedAccountCount: Int {
        CreatorAccountsStepPresentation.eligibleConnectionCount(connections)
    }
    private var hasVerifiedAccount: Bool {
        verifiedAccountCount > 0
    }
    private var verifiedAccountSummary: String {
        guard verifiedAccountCount > 0 else { return "Required to publish" }
        return "\(verifiedAccountCount) verified \(verifiedAccountCount == 1 ? "account" : "accounts")"
    }
    private var campaignLabels: String {
        let labels = ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"]
        return draft.campaign_types.map { labels[$0] ?? $0 }.joined(separator: ", ")
    }

    var body: some View {
        GeometryReader { geometry in
            let contentWidth = min(
                540,
                max(0, geometry.size.width - CosignTheme.mobileContentInset * 2)
            )

            ZStack {
                CosignOnboardingBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        CosignOnboardingStepHeader(
                            role: "Creator setup", step: 5, total: 5,
                            title: "Profile review",
                            titleAccessibilityIdentifier: "creator-onboarding-review-title",
                            detail: "Check your details before you finish.",
                            isDark: dark, backDisabled: finishing || savingProgress,
                            onBack: onEditWork
                        )
                        .padding(.bottom, 18)

                        VStack(spacing: 0) {
                            reviewSection("Profile & accounts", edit: onEditAccounts, disabled: finishing || savingProgress, showsDivider: false) {
                                identitySummary
                                if draft.avatar_path != nil {
                                    reviewRow("Photo", "Added")
                                }
                                reviewRow("Provider accounts", connections.isEmpty
                                          ? "None added" : "\(connections.count) on file")
                                    .accessibilityIdentifier("creator-review-provider-accounts")
                                reviewRow("Ownership verified", verifiedAccountSummary)
                                if !hasVerifiedAccount || checkingConnections || connectionRefreshFailed {
                                    connectionRefreshControl
                                }
                                if !hasVerifiedAccount, let onOpenSupport {
                                    Button("Get help with connected accounts", action: onOpenSupport)
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                        .frame(minHeight: 44, alignment: .leading)
                                        .buttonStyle(.plain)
                                        .disabled(finishing || savingProgress)
                                        .accessibilityIdentifier("creator-onboarding-verification-support")
                                }
                            }
                            reviewSection("Experience", edit: onEditExperience, disabled: finishing || savingProgress) {
                                reviewRow("Years creating", draft.experience ?? "Missing")
                                reviewRow("Campaign work", campaignLabels.isEmpty ? "Missing" : campaignLabels)
                                if let bio = draft.bio?.trimmingCharacters(in: .whitespacesAndNewlines), !bio.isEmpty {
                                    reviewRow("About you", bio)
                                }
                            }
                            reviewSection("Niches & creative style", edit: onEditNiches, disabled: finishing || savingProgress) {
                                reviewRow("Niches", draft.niches.isEmpty ? "Missing" : draft.niches.joined(separator: ", "))
                                reviewRow("Style", draft.creative_signature.isEmpty
                                          ? "Missing" : draft.creative_signature.joined(separator: ", "))
                            }
                            reviewSection("Work links", edit: onEditWork, disabled: finishing || savingProgress) {
                                if draft.work_example_urls.isEmpty {
                                    reviewRow("Examples", "None added")
                                } else {
                                    ForEach(draft.work_example_urls.indices, id: \.self) { index in
                                        reviewRow("Example \(index + 1)", draft.work_example_urls[index])
                                    }
                                }
                            }
                        }
                    }
                    .frame(width: contentWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.top, 14)
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.hidden)
                .scrollBounceBehavior(.basedOnSize)
                .safeAreaInset(edge: .bottom, spacing: 0) { finishDock(contentWidth: contentWidth) }
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
        .task(id: connectionRefreshID) {
            await refreshConnections()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !finishing && !savingProgress {
                connectionRefreshID += 1
            }
        }
    }

    private var connectionRefreshControl: some View {
        VStack(alignment: .leading, spacing: 0) {
            if connectionRefreshFailed {
                Text("Couldn’t refresh social accounts. Try again.")
                    .font(.footnote)
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button {
                connectionRefreshID += 1
            } label: {
                Label(
                    checkingConnections ? "Checking account status…" : "Refresh account status",
                    systemImage: "arrow.clockwise"
                )
                .font(.footnote.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .disabled(checkingConnections || finishing || savingProgress)
            .accessibilityIdentifier("creator-review-refresh-accounts")
        }
    }

    @MainActor
    private func refreshConnections() async {
        guard !Task.isCancelled, !finishing, !savingProgress else { return }
        let request = connectionRefreshID
        checkingConnections = true
        connectionRefreshFailed = false
        defer {
            if request == connectionRefreshID { checkingConnections = false }
        }
        do {
            try await onRefreshConnections()
        } catch {
            guard !Task.isCancelled, request == connectionRefreshID else { return }
            connectionRefreshFailed = true
        }
    }

    private var identitySummary: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(displayName)
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Text("@\(handle)")
                .font(.subheadline)
                .foregroundStyle(muted)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Creator, \(displayName), @\(handle)")
    }

    private func reviewSection<Content: View>(
        _ title: String,
        edit: @escaping () -> Void,
        disabled: Bool,
        showsDivider: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if showsDivider {
                Rectangle().fill(muted.opacity(0.14)).frame(height: 1)
                    .padding(.bottom, 13)
            }
            reviewSectionHeader(title, edit: edit, disabled: disabled)
                .padding(.bottom, 7)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, showsDivider ? 10 : 4)
    }

    @ViewBuilder private func reviewSectionHeader(
        _ title: String,
        edit: @escaping () -> Void,
        disabled: Bool
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 7) {
                sectionTitle(title)
                editButton(title, edit, disabled: disabled)
            }
        } else {
            HStack(spacing: 8) {
                sectionTitle(title)
                Spacer(minLength: 4)
                editButton(title, edit, disabled: disabled)
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).font(.headline.weight(.bold)).foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func editButton(
        _ section: String, _ action: @escaping () -> Void, disabled: Bool
    ) -> some View {
        Button("Edit", action: action)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
            .frame(minHeight: 44)
            .buttonStyle(.plain)
            .disabled(disabled)
            .accessibilityLabel("Edit \(section.lowercased())")
            .accessibilityHint("Returns to this setup section")
    }

    private func finishDock(contentWidth: CGFloat) -> some View {
        VStack(spacing: 8) {
            if !hasVerifiedAccount {
                Text("Use Edit in Profile & accounts to connect and verify a social account.")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator-onboarding-review-account-gate")
            }
            if let finishError {
                Text(finishError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button {
                Task { await finishSetup() }
            } label: {
                HStack(spacing: 9) {
                    Text(finishing ? "Finishing…" : "Finish setup")
                    if finishing { ProgressView().tint(.white).accessibilityHidden(true) }
                    else { Image(systemName: "arrow.right").accessibilityHidden(true) }
                }
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(hasVerifiedAccount ? .white : muted)
                .background(
                    hasVerifiedAccount
                        ? CosignTheme.purple
                        : (dark ? CosignTheme.darkSurface : CosignTheme.softSurface),
                    in: Capsule()
                )
                .overlay {
                    if !hasVerifiedAccount {
                        Capsule().strokeBorder(
                            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                            lineWidth: 1
                        )
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(!hasVerifiedAccount || finishing || savingProgress)
            .accessibilityIdentifier("creator-onboarding-finish-setup")
            .accessibilityHint(hasVerifiedAccount ? "Open Creator Desk." : "A verified social account is required.")
            Button {
                Task { await saveProgress() }
            } label: {
                HStack(spacing: 8) {
                    Text(savingProgress ? "Saving setup…" : "Save and open Creator Desk")
                    if savingProgress { ProgressView().tint(muted).accessibilityHidden(true) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(muted)
            }
            .buttonStyle(.plain)
            .disabled(finishing || savingProgress)
        }
        .frame(width: contentWidth)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 10).padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    @MainActor
    private func finishSetup() async {
        guard hasVerifiedAccount, !finishing, !savingProgress else { return }
        finishing = true
        finishError = nil
        do {
            try await onComplete()
            finishing = false
            finishError = nil
        } catch let error as OnboardingDraftError {
            if case .changedOrUnavailable = error {
                finishError = "Your saved profile changed. The latest details have loaded."
            } else if case .verifiedSocialConnectionRequired = error {
                finishError = CreatorAccountsStepPresentation.verifiedAccountRequirement
            } else {
                finishError = "Couldn’t finish setup. Try again."
            }
            finishing = false
        } catch let rejection as PublicProfileTextRejection {
            finishError = rejection.localizedDescription
            finishing = false
        } catch {
            finishError = "Couldn’t finish setup. Try again."
            finishing = false
        }
    }

    @MainActor
    private func saveProgress() async {
        guard !finishing, !savingProgress else { return }
        savingProgress = true
        finishError = nil
        defer { savingProgress = false }
        do {
            try await onSaveProgress()
            finishError = nil
        } catch {
            finishError = "Couldn’t save your setup. Try again."
        }
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.footnote).foregroundStyle(muted)
                    Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Text(label).font(.footnote).foregroundStyle(muted)
                        .frame(width: 110, alignment: .leading)
                    Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

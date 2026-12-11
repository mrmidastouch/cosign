import SwiftUI

struct BrandReviewStepView: View {
    private enum VerificationActivity: Equatable {
        case sending
        case refreshing
    }

    private enum VerificationFeedbackKind {
        case neutral
        case success
        case error
    }

    let appearance: CosignAppearance
    let brandName: String
    let draft: BrandOnboardingDraft
    let workEmailVerified: Bool
    let verificationActionsEnabled: Bool
    let onRequestWorkEmailVerification: () async throws -> Void
    let onRefreshWorkEmailVerification: () async throws -> Bool
    let onEditBusiness: () -> Void
    let onEditIntent: () -> Void
    let onOpenAccountData: () -> Void
    let onOpenSupport: (() -> Void)?
    let onSaveProgress: () -> Void
    let onComplete: () async throws -> Void

    @State private var finishing = false
    @State private var finishError: String?
    @State private var verificationActivity: VerificationActivity?
    @State private var verificationFeedback: String?
    @State private var verificationFeedbackKind: VerificationFeedbackKind = .neutral
    @State private var verificationLinkSent = false
    @State private var logoPreviewURL: URL?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var brandInitials: String {
        let initials = brandName
            .split(whereSeparator: \.isWhitespace)
            .prefix(2)
            .compactMap(\.first)
        return initials.isEmpty ? "B" : String(initials).uppercased()
    }

    // Completion remains gated by the existing verified-work-email requirement.
    private var canFinish: Bool { workEmailVerified && !finishing }
    private var verificationWorking: Bool { verificationActivity != nil }
    private var finishButtonIsEnabled: Bool { canFinish && !verificationWorking }
    private var verificationLinkButtonIsEnabled: Bool {
        hasWorkEmail && !verificationWorking && !finishing
    }
    private var hasWorkEmail: Bool {
        guard let workEmail = draft.work_email else { return false }
        return !workEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var campaignLabels: String {
        let labels = [
            "tiktok_shop": "TikTok Shop",
            "ugc": "UGC",
            "meta_ads": "Meta Ads"
        ]
        return draft.campaign_types.map { labels[$0] ?? $0 }.joined(separator: ", ")
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Brand setup", step: 3, total: 3,
                        title: "Review your profile",
                        titleAccessibilityIdentifier: "brand-onboarding-review-title",
                        detail: "Verify your work email to finish setup.",
                        isDark: dark, accent: accent, backDisabled: finishing,
                        onBack: onEditIntent
                    )
                    .padding(.bottom, 18)

                    VStack(spacing: 0) {
                        reviewSection("Business profile", edit: onEditBusiness, disabled: finishing, showsDivider: false) {
                            brandIdentitySummary
                            if optionalReviewValue(draft.logo_path) == nil {
                                reviewRow("Logo", "Missing")
                            }
                            workEmailReviewRow
                            if !workEmailVerified, let onOpenSupport {
                                Button("Get help with verification", action: onOpenSupport)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(accent)
                                    .frame(minHeight: 44, alignment: .leading)
                                    .buttonStyle(.plain)
                                    .disabled(finishing)
                                    .accessibilityIdentifier("brand-onboarding-verification-support")
                            }
                            if let website = optionalReviewValue(draft.website) {
                                reviewRow("Website", website)
                            }
                            reviewRow("Years in business", draft.years_in_business.map(String.init) ?? "Missing")
                            reviewRow("Industry or focus", reviewValue(draft.industry))
                            if let about = optionalReviewValue(draft.about) {
                                reviewRow("About", about)
                            }
                        }
                        reviewSection("Campaign plan", edit: onEditIntent, disabled: finishing) {
                            reviewRow("Campaign types", campaignLabels.isEmpty ? "None selected" : campaignLabels)
                            if let goal = optionalReviewValue(draft.partnership_goal) {
                                reviewRow("Campaign goal", goal)
                            }
                        }
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .safeAreaInset(edge: .bottom, spacing: 0) { actionDock }
        }
        .preferredColorScheme(dark ? .dark : .light)
        .task(id: draft.logo_path) { await loadLogoPreview() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, verificationLinkSent, !workEmailVerified else { return }
            Task { await refreshVerificationStatus() }
        }
    }

    private var brandIdentitySummary: some View {
        HStack(spacing: 12) {
            Group {
                if let logoPreviewURL {
                    AsyncImage(url: logoPreviewURL) { phase in
                        if let image = phase.image {
                            image.resizable().scaledToFill()
                        } else {
                            brandInitialsMark
                        }
                    }
                } else {
                    brandInitialsMark
                }
            }
                .frame(width: 48, height: 48)
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(accent.opacity(0.2), lineWidth: 1)
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Selected workspace")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
                Text(brandName)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Selected workspace, \(brandName)")
            .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
    }

    private var brandInitialsMark: some View {
        Text(brandInitials)
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(accent)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                LinearGradient(
                    colors: [accent.opacity(dark ? 0.22 : 0.13), CosignTheme.selectionSurface(isDark: dark)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }

    @MainActor private func loadLogoPreview() async {
        guard let path = draft.logo_path?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            logoPreviewURL = nil
            return
        }
        logoPreviewURL = try? await ProfileMediaService.previewURL(
            storagePath: path, expectedOwnerID: draft.owner_user_id
        )
    }

    private var workEmailReviewRow: some View {
        let statusColor = workEmailVerified
            ? (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
            : (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk)
        let statusText = workEmailVerified ? "Verified" : "Not verified"
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Work email")
                        .font(.footnote)
                        .foregroundStyle(muted)
                    Text(reviewValue(draft.work_email))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text(statusText)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(statusColor)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Text("Work email")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .frame(width: 110, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(reviewValue(draft.work_email))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(statusText)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(statusColor)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Work email, \(reviewValue(draft.work_email)), \(statusText)")
    }

    private func reviewSection<Content: View>(
        _ title: String,
        edit: @escaping () -> Void,
        disabled: Bool,
        showsDivider: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if showsDivider {
                Rectangle().fill(muted.opacity(0.14)).frame(height: 1)
                    .padding(.bottom, 5)
            }
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle(title)
                        editButton(edit, disabled: disabled)
                    }
                } else {
                    HStack(spacing: 10) {
                        sectionTitle(title)
                        Spacer(minLength: 4)
                        editButton(edit, disabled: disabled)
                    }
                }
            }
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, showsDivider ? 9 : 4)
    }

    @MainActor
    private func finishSetup() async {
        guard canFinish else { return }
        finishing = true
        finishError = nil
        do {
            try await onComplete()
        } catch let rejection as PublicProfileTextRejection {
            finishError = rejection.localizedDescription
            finishing = false
        } catch {
            finishError = "Couldn’t finish setup. Try again."
            finishing = false
        }
    }

    @MainActor
    private func requestVerificationLink() async {
        guard verificationActionsEnabled, hasWorkEmail, !verificationWorking, !finishing else { return }
        verificationActivity = .sending
        verificationFeedback = nil
        defer { verificationActivity = nil }
        do {
            try await onRequestWorkEmailVerification()
            verificationLinkSent = true
            verificationFeedback = "Verification link sent. Open it on this iPhone to verify your work email."
            verificationFeedbackKind = .neutral
        } catch let error as BrandWorkEmailVerificationError {
            if case .alreadyVerified = error {
                verificationFeedback = "Refresh status to confirm this email."
                verificationFeedbackKind = .neutral
            } else {
                verificationFeedback = error.localizedDescription
                verificationFeedbackKind = .error
            }
        } catch {
            verificationFeedback = (error as? LocalizedError)?.errorDescription
                ?? "Couldn’t send the verification link. Try again later."
            verificationFeedbackKind = .error
        }
    }

    @MainActor
    private func refreshVerificationStatus() async {
        guard !verificationWorking, !finishing else { return }
        verificationActivity = .refreshing
        verificationFeedback = nil
        defer { verificationActivity = nil }
        do {
            if try await onRefreshWorkEmailVerification() {
                verificationFeedback = "Email verified. Finish setup."
                verificationFeedbackKind = .success
            } else {
                verificationFeedback = "Email not verified yet. Open the link, then refresh status."
                verificationFeedbackKind = .neutral
            }
        } catch {
            verificationFeedback = "Couldn’t refresh verification status. Try again."
            verificationFeedbackKind = .error
        }
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        let needsAttention = value == "Missing" || value == "None selected"
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(muted)
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(needsAttention
                                         ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                         : ink)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .frame(width: 110, alignment: .leading)
                    Text(value)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(needsAttention
                                         ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                         : ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.vertical, 5)
    }

    private func reviewValue(_ value: String?, emptyValue: String = "Missing") -> String {
        guard let value else { return emptyValue }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? emptyValue : trimmed
    }

    private func optionalReviewValue(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private var verificationFeedbackColor: Color {
        switch verificationFeedbackKind {
        case .neutral: muted
        case .success: dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk
        case .error: dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk
        }
    }

    private var actionDock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let verificationFeedback {
                Text(verificationFeedback)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(verificationFeedbackColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if let finishError {
                Text(finishError)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if !workEmailVerified {
                if verificationActionsEnabled {
                    Group {
                        if dynamicTypeSize.isAccessibilitySize || dynamicTypeSize == .xxxLarge {
                            VStack(spacing: 8) {
                                verificationLinkButton
                                refreshVerificationButton
                            }
                        } else {
                            HStack(spacing: 8) {
                                verificationLinkButton
                                refreshVerificationButton
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Sending verification links isn’t available in this build.")
                            .font(.footnote)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        refreshVerificationButton
                    }
                }
            }

            Button {
                Task { await finishSetup() }
            } label: {
                HStack(spacing: 9) {
                    if finishing { ProgressView().tint(finishButtonIsEnabled ? .white : muted) }
                    Text(finishing ? "Finishing…" : "Finish setup")
                        .font(.headline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(finishButtonIsEnabled ? .white : ink)
                .background {
                    if finishButtonIsEnabled {
                        Capsule().fill(
                            LinearGradient(colors: [CosignTheme.purple, CosignTheme.appearanceAccent],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    } else {
                        Capsule().fill(dark ? CosignTheme.darkSurface : CosignTheme.softSurface)
                    }
                }
                .overlay {
                    Capsule().strokeBorder(
                        finishButtonIsEnabled ? Color.clear : CosignTheme.controlBorder(isDark: dark),
                        lineWidth: 1
                    )
                }
            }
            .buttonStyle(.plain)
            .disabled(!finishButtonIsEnabled)

            Button(action: onSaveProgress) {
                Text("Save and leave setup")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .foregroundStyle(muted)
            }
            .buttonStyle(.plain)
            .disabled(finishing || verificationWorking)

            Button(action: onOpenAccountData) {
                Text("Account & data")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundStyle(muted)
            }
            .buttonStyle(.plain)
            .disabled(finishing || verificationWorking)
            .accessibilityIdentifier("brand-onboarding-account-data-entry")
            .accessibilityHint("Manage your account, request a data export, or request account deletion.")
        }
        .frame(maxWidth: 540, alignment: .leading)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    private var verificationLinkButton: some View {
        Button {
            Task { await requestVerificationLink() }
        } label: {
            HStack(spacing: 8) {
                if verificationActivity == .sending {
                    ProgressView()
                        .tint(verificationLinkButtonIsEnabled ? accent : muted)
                        .accessibilityHidden(true)
                }
                Text(verificationActivity == .sending
                     ? "Sending…"
                     : (verificationLinkSent ? "Resend link" : "Send verification link"))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(verificationLinkButtonIsEnabled ? accent : muted)
            .background(
                verificationLinkButtonIsEnabled
                    ? AnyShapeStyle(accent.opacity(dark ? 0.14 : 0.08))
                    : AnyShapeStyle(dark ? CosignTheme.darkSurface : CosignTheme.softSurface),
                in: Capsule()
            )
            .overlay {
                if !verificationLinkButtonIsEnabled {
                    Capsule().strokeBorder(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(!verificationLinkButtonIsEnabled)
        .accessibilityHint("Sends a verification link to your saved work email.")
    }

    private var refreshVerificationButton: some View {
        Button {
            Task { await refreshVerificationStatus() }
        } label: {
            HStack(spacing: 8) {
                if verificationActivity == .refreshing {
                    ProgressView().tint(muted).accessibilityHidden(true)
                }
                Text(verificationActivity == .refreshing ? "Refreshing…" : "Refresh status")
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(muted)
            .background(muted.opacity(dark ? 0.1 : 0.06), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(verificationWorking || finishing)
        .accessibilityHint("Checks the server after you open the email link.")
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func editButton(_ action: @escaping () -> Void, disabled: Bool) -> some View {
        Button(action: action) {
            Label("Edit", systemImage: "pencil")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .background(accent.opacity(dark ? 0.14 : 0.08), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

import SwiftUI

struct BrandIntentStepView: View {
    let appearance: CosignAppearance
    let draft: BrandOnboardingDraft
    let onSave: (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let onSaved: (BrandOnboardingDraft) -> Void
    let onBack: (BrandOnboardingDraft) -> Void

    private static let choices = [
        (value: "tiktok_shop", label: "TikTok Shop"),
        (value: "ugc", label: "UGC"),
        (value: "meta_ads", label: "Meta Ads")
    ]

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var goalFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var focusedIssue: String?
    @StateObject private var autosave: BrandDraftAutosave
    @State private var campaignTypes: [String]
    @State private var goal: String
    @State private var issues: [String: String] = [:]
    @State private var pendingScrollField: String?
    @State private var errorMessage: String?
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        draft: BrandOnboardingDraft,
        onSave: @escaping (BrandOnboardingDraft, BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft,
        onSaved: @escaping (BrandOnboardingDraft) -> Void,
        onBack: @escaping (BrandOnboardingDraft) -> Void
    ) {
        self.appearance = appearance
        self.draft = draft
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _autosave = StateObject(wrappedValue: BrandDraftAutosave(
            draft: draft, fields: Self.initialFields(draft),
            reload: {
                try await OnboardingDraftService.loadBrand(
                    profileID: $0.profile_id, expectedOwnerID: $0.owner_user_id
                )
            },
            rebase: { fields, latest in
                BrandOnboardingDraftFields(
                    currentScreen: fields.currentScreen,
                    logoPath: latest.logo_path,
                    workEmail: latest.work_email,
                    website: latest.website,
                    phone: latest.phone,
                    yearsInBusiness: latest.years_in_business,
                    industry: latest.industry,
                    about: latest.about,
                    campaignTypes: fields.campaignTypes,
                    partnershipGoal: fields.partnershipGoal
                )
            },
            save: onSave
        ))
        _campaignTypes = State(initialValue: draft.campaign_types)
        _goal = State(initialValue: draft.partnership_goal ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private static func initialFields(_ draft: BrandOnboardingDraft) -> BrandOnboardingDraftFields {
        BrandOnboardingDraftFields(
            currentScreen: "BR-ONB-002", logoPath: draft.logo_path,
            workEmail: draft.work_email, website: draft.website, phone: draft.phone,
            yearsInBusiness: draft.years_in_business, industry: draft.industry,
            about: draft.about, campaignTypes: draft.campaign_types,
            partnershipGoal: draft.partnership_goal
        )
    }

    private func currentFields(screen: String, normalized: Bool = false) -> BrandOnboardingDraftFields {
        let success = normalized ? goal.trimmingCharacters(in: .whitespacesAndNewlines) : goal
        return BrandOnboardingDraftFields(
            currentScreen: screen, logoPath: draft.logo_path,
            workEmail: draft.work_email, website: draft.website, phone: draft.phone,
            yearsInBusiness: draft.years_in_business, industry: draft.industry,
            about: draft.about, campaignTypes: campaignTypes,
            partnershipGoal: normalized && success.isEmpty ? nil : success
        )
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Brand setup", step: 2, total: 3,
                        title: "Campaign plan",
                        detail: "Choose formats and add an optional goal.",
                        isDark: dark, accent: accent, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 0) {
                        campaignTypeSection
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1).padding(.vertical, 14)
                        successGoalSection
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 14)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) { actionDock }
            .onChange(of: pendingScrollField, initial: false) { _, field in
                guard let field else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    scrollProxy.scrollTo("brand-issue-\(field)", anchor: .center)
                }
                pendingScrollField = nil
            }
            }
        }
        .preferredColorScheme(dark ? .dark : .light)
        .onAppear {
            if draft.current_screen != "BR-ONB-002" {
                autosave.update(currentFields(screen: "BR-ONB-002"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "BR-ONB-002")) { _, fields in
            autosave.update(fields)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving…"
        case .error: "Draft not saved"
        case .conflict: "A newer draft was saved elsewhere"
        }
    }

    private var campaignTypeSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            intentSectionHeading("Campaign types")

            VStack(spacing: 0) {
                ForEach(Array(Self.choices.enumerated()), id: \.element.value) { index, choice in
                    let selected = campaignTypes.contains(choice.value)
                    Button {
                        if selected {
                            campaignTypes.removeAll { $0 == choice.value }
                        } else {
                            campaignTypes.append(choice.value)
                        }
                        issues.removeValue(forKey: "campaign_types")
                        errorMessage = nil
                    } label: {
                        campaignChoiceRow(choice, selected: selected)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel(choice.label)
                    .accessibilityIdentifier("brand-intent-campaign-type-\(choice.value)")
                    .accessibilityValue(selected ? "Selected" : "Not selected")
                    .accessibilityHint(selected
                        ? "Double tap to remove this campaign type."
                        : "Double tap to add this campaign type.")
                    .accessibilityAddTraits(selected ? .isSelected : [])

                    if index < Self.choices.count - 1 {
                        Rectangle()
                            .fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1)
                            .padding(.leading, 4)
                            .accessibilityHidden(true)
                    }
                }
            }

            if let issue = issues["campaign_types"] {
                Text(issue)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .id("brand-issue-campaign_types")
                    .accessibilityFocused($focusedIssue, equals: "campaign_types")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var successGoalSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            intentSectionHeading("Campaign goal", detail: "Optional")

            ZStack(alignment: .topLeading) {
                TextEditor(text: $goal)
                    .focused($goalFocused)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 96)
                    .font(.body)
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .accessibilityLabel("Campaign goal")
                    .accessibilityIdentifier("brand-intent-campaign-goal")
                    .accessibilityHint("Optional. Shown with campaign details.")
                    .disabled(busy)
                    .onChange(of: goal) { _, _ in errorMessage = nil }

                if goal.isEmpty {
                    Text("What should this campaign achieve?")
                        .font(.body)
                        .foregroundStyle(muted)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 17)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .background(dark ? CosignTheme.darkCanvas : CosignTheme.surface,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var actionDock: some View {
        VStack(alignment: .leading, spacing: 7) {
            if goalFocused {
                HStack {
                    Spacer(minLength: 0)
                    Button("Done") { goalFocused = false }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("brand-intent-keyboard-done")
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }

            if autosave.status != .saved {
                HStack(alignment: .center, spacing: 12) {
                    Text(saveStatusText)
                        .font(.caption)
                        .foregroundStyle(autosave.status == .error || autosave.status == .conflict
                                         ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                         : muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.updatesFrequently)
                    Spacer(minLength: 0)
                    if autosave.status == .error || autosave.status == .conflict {
                        Button(autosave.status == .conflict ? "Apply my changes" : "Retry draft save") {
                            Task { await retryDraftSave() }
                        }
                            .font(.footnote.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(busy)
                    }
                }
            }

            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 9) {
                    if busy { ProgressView().tint(.white) }
                    Text(busy ? "Saving…" : "Continue to review")
                        .font(.headline.weight(.semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.white)
                .background(
                    LinearGradient(colors: [CosignTheme.purple, CosignTheme.appearanceAccent],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .frame(maxWidth: 540, alignment: .leading)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .cosignStickyActionBarSurface(isDark: dark)
        .frame(maxWidth: .infinity)
    }

    private func intentSectionHeading(_ title: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if let detail {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(muted)
            }
        }
    }

    private func campaignChoiceRow(_ choice: (value: String, label: String), selected: Bool) -> some View {
        HStack(spacing: 12) {
            Text(choice.label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            Spacer(minLength: 8)
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(selected ? accent : muted.opacity(0.48))
            .accessibilityHidden(true)
        }
        .padding(.horizontal, 4)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .contentShape(Rectangle())
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        let fields = currentFields(screen: "BR-ONB-003", normalized: true)
        let validation = OnboardingValidation.brand(fields, screen: "BR-ONB-002")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else {
            if let field = validation.first?.field {
                pendingScrollField = field
                Task { @MainActor in
                    await Task.yield()
                    focusedIssue = field
                }
            }
            return
        }

        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "BR-ONB-003" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = autosave.status == .conflict
                ? "This draft changed elsewhere. Your selections are here; apply them over the latest version to continue."
                : "Couldn’t save. Your selections are still here. Try again."
        }
    }

    @MainActor
    private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            onBack(try await autosave.flush())
        } catch {
            errorMessage = autosave.status == .conflict
                ? "This draft changed elsewhere. Apply your selections over the latest version before leaving this step."
                : "Couldn’t save your latest changes. Retry the draft save before leaving this step."
        }
    }

    @MainActor
    private func retryDraftSave() async {
        do {
            if autosave.status == .conflict {
                _ = try await autosave.applyChangesToLatestDraft()
            } else {
                _ = try await autosave.flush()
            }
            errorMessage = nil
        } catch {
            errorMessage = autosave.status == .conflict
                ? "Your draft changed elsewhere. Apply your selections again to save them over the latest version."
                : "Couldn’t save your latest changes. Your selections are still here."
        }
    }
}

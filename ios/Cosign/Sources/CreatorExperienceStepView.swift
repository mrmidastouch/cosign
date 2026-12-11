import SwiftUI

struct CreatorExperienceStepView: View {
    let appearance: CosignAppearance
    let draft: CreatorOnboardingDraft
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: (CreatorOnboardingDraft) -> Void

    private static let experienceChoices = ["Just starting", "1–2 years", "3–5 years", "5+ years"]
    private static let campaignChoices = [
        (value: "tiktok_shop", label: "TikTok Shop"),
        (value: "ugc", label: "UGC"),
        (value: "meta_ads", label: "Meta Ads")
    ]

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var experience: String
    @State private var campaignTypes: [String]
    @State private var bio: String
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var busy = false
    @FocusState private var bioFocused: Bool
    @AccessibilityFocusState(for: .voiceOver) private var focusedIssue: String?
    @State private var pendingScrollField: String?

    init(
        appearance: CosignAppearance,
        draft: CreatorOnboardingDraft,
        onSave: @escaping (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft,
        onSaved: @escaping (CreatorOnboardingDraft) -> Void,
        onBack: @escaping (CreatorOnboardingDraft) -> Void
    ) {
        self.appearance = appearance
        self.draft = draft
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _autosave = StateObject(wrappedValue: CreatorDraftAutosave(
            draft: draft,
            fields: Self.initialFields(draft),
            reload: {
                try await OnboardingDraftService.loadCreator(
                    profileID: $0.profile_id, expectedOwnerID: $0.owner_user_id
                )
            },
            rebase: { fields, latest in
                CreatorOnboardingDraftFields(
                    currentScreen: fields.currentScreen,
                    avatarPath: latest.avatar_path,
                    experience: fields.experience,
                    campaignTypes: fields.campaignTypes,
                    bio: fields.bio,
                    niches: latest.niches,
                    creativeSignature: latest.creative_signature,
                    workExampleURLs: latest.work_example_urls
                )
            },
            save: onSave
        ))
        _experience = State(initialValue: draft.experience ?? "")
        _campaignTypes = State(initialValue: draft.campaign_types)
        _bio = State(initialValue: draft.bio ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var experienceColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 9), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private static func initialFields(_ draft: CreatorOnboardingDraft) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-002", avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    private func currentFields(screen: String, normalized: Bool = false) -> CreatorOnboardingDraftFields {
        let description = normalized ? bio.trimmingCharacters(in: .whitespacesAndNewlines) : bio
        return CreatorOnboardingDraftFields(
            currentScreen: screen, avatarPath: draft.avatar_path,
            experience: experience.isEmpty ? nil : experience,
            campaignTypes: campaignTypes,
            bio: normalized && description.isEmpty ? nil : description,
            niches: draft.niches, creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Creator setup", step: 2, total: 5,
                        title: "Experience",
                        detail: "Select experience, campaign types, and an optional introduction.",
                        isDark: dark, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Years creating").font(.headline.weight(.semibold)).foregroundStyle(ink)
                        }
                        .padding(.bottom, 10)
                        LazyVGrid(columns: experienceColumns, spacing: 9) {
                            ForEach(Self.experienceChoices, id: \.self) { value in
                                choice(value, selected: experience == value, checkbox: false) {
                                    experience = value
                                    issues.removeValue(forKey: "experience")
                                    errorMessage = nil
                                }
                            }
                        }
                        issue("experience")

                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1).padding(.vertical, 15)

                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Campaign types").font(.headline.weight(.semibold)).foregroundStyle(ink)
                                Text("Choose at least one").font(.footnote).foregroundStyle(muted)
                            }
                            Spacer(minLength: 4)
                        }
                        .padding(.bottom, 10)
                        VStack(spacing: 9) {
                            ForEach(Self.campaignChoices, id: \.value) { choice in
                                choiceRow(choice.label, value: choice.value)
                            }
                        }
                        issue("campaign_types")

                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark))
                            .frame(height: 1).padding(.vertical, 15)

                        Group {
                            if dynamicTypeSize.isAccessibilitySize {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Short introduction").font(.headline.weight(.semibold)).foregroundStyle(ink)
                                    Text("Optional").font(.footnote).foregroundStyle(muted)
                                }
                            } else {
                                HStack(spacing: 7) {
                                    Text("Short introduction").font(.headline.weight(.semibold)).foregroundStyle(ink)
                                    Text("Optional").font(.footnote).foregroundStyle(muted)
                                }
                            }
                        }
                        .padding(.bottom, 10)
                        ZStack(alignment: .topLeading) {
                            if bio.isEmpty {
                                Text("Describe your work, audience, or approach.")
                                    .font(.body).foregroundStyle(muted.opacity(0.82))
                                    .padding(.horizontal, 19).padding(.vertical, 16)
                                    .allowsHitTesting(false)
                            }
                            TextEditor(text: $bio)
                                .scrollContentBackground(.hidden)
                                .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 168 : 110)
                                .font(.body).foregroundStyle(ink)
                                .padding(.horizontal, 10).padding(.vertical, 8)
                                .focused($bioFocused)
                                .disabled(busy)
                                .accessibilityLabel("Short introduction")
                                .accessibilityHint("Optional. Describe your work, audience, or approach.")
                        }
                        .background(surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15, style: .continuous)
                                .stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 14).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: pendingScrollField, initial: false) { _, field in
                guard let field else { return }
                withAnimation(.easeInOut(duration: 0.22)) {
                    scrollProxy.scrollTo("creator-issue-\(field)", anchor: .center)
                }
                pendingScrollField = nil
            }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { continueDock }
        .preferredColorScheme(dark ? .dark : .light)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { bioFocused = false }
                    .accessibilityIdentifier("creator-experience-keyboard-done")
            }
        }
        .onAppear {
            if draft.current_screen != "CON-ONB-002" {
                autosave.update(currentFields(screen: "CON-ONB-002"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "CON-ONB-002")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private func choiceRow(_ label: String, value: String) -> some View {
        choice(label, selected: campaignTypes.contains(value), checkbox: true) {
            if campaignTypes.contains(value) {
                campaignTypes.removeAll { $0 == value }
            } else {
                campaignTypes.append(value)
            }
            issues.removeValue(forKey: "campaign_types")
            errorMessage = nil
        }
    }

    private func choice(_ title: String, selected: Bool, checkbox: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: checkbox
                      ? (selected ? "checkmark.square.fill" : "square")
                      : (selected ? "largecircle.fill.circle" : "circle"))
                    .foregroundStyle(selected ? CosignTheme.selectionAccent(isDark: dark) : muted)
                Text(title).foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? CosignTheme.selectionSurface(isDark: dark) : surface,
                        in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(selected
                            ? CosignTheme.selectionAccent(isDark: dark)
                            : CosignTheme.controlBorder(isDark: dark, light: muted.opacity(0.2)), lineWidth: 1)
            }
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func issue(_ field: String) -> some View {
        if let message = issues[field] {
            Text(message).font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: dark)).padding(.top, 8)
                .accessibilityAddTraits(.updatesFrequently)
                .id("creator-issue-\(field)")
                .accessibilityFocused($focusedIssue, equals: field)
        }
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving…"
        case .error: "Draft not saved"
        case .conflict: "Draft changed elsewhere"
        }
    }

    private var continueDock: some View {
        VStack(spacing: 9) {
            if let errorMessage {
                Text(errorMessage).font(.footnote.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            saveStatusRow
            Button { Task { await save() } } label: {
                HStack(spacing: 9) {
                    Text(busy ? "Saving…" : "Continue to niches")
                    if busy { ProgressView().tint(.white).accessibilityHidden(true) }
                    else { Image(systemName: "arrow.right").accessibilityHidden(true) }
                }
                .font(.headline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(.white)
                .background(CosignTheme.purple,
                            in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
            .buttonStyle(.plain).disabled(busy)
        }
        .frame(maxWidth: 540)
        .padding(.horizontal, CosignTheme.mobileContentInset)
        .padding(.top, 11).padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .cosignStickyActionBarSurface(isDark: dark)
    }

    @ViewBuilder private var saveStatusRow: some View {
        if autosave.status != .saved, dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 5) {
                Text(saveStatusText).font(.footnote)
                    .foregroundStyle([.error, .conflict].contains(autosave.status) ? CosignTheme.errorColor(isDark: dark) : muted)
                    .accessibilityAddTraits(.updatesFrequently)
                if autosave.status == .error || autosave.status == .conflict {
                    Button(autosave.status == .conflict ? "Apply my changes" : "Retry save") {
                        Task { await retryDraftSave() }
                    }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if autosave.status != .saved {
            HStack(spacing: 12) {
                Text(saveStatusText).font(.footnote)
                    .foregroundStyle([.error, .conflict].contains(autosave.status) ? CosignTheme.errorColor(isDark: dark) : muted)
                    .lineLimit(2).accessibilityAddTraits(.updatesFrequently)
                Spacer(minLength: 0)
                if autosave.status == .error || autosave.status == .conflict {
                    Button(autosave.status == .conflict ? "Apply my changes" : "Retry save") {
                        Task { await retryDraftSave() }
                    }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                        .disabled(busy)
                }
            }
        }
    }

    @MainActor private func save() async {
        guard !busy else { return }
        bioFocused = false
        let fields = currentFields(screen: "CON-ONB-003", normalized: true)
        let validation = OnboardingValidation.creator(fields, screen: "CON-ONB-002")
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
            guard saved.current_screen == "CON-ONB-003" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save. Try again before continuing."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
        bioFocused = false
        busy = true
        defer { busy = false }
        do { onBack(try await autosave.flush()) }
        catch { errorMessage = "Couldn’t save your changes. Retry before leaving this step." }
    }

    @MainActor private func retryDraftSave() async {
        do {
            if autosave.status == .conflict { _ = try await autosave.applyChangesToLatestDraft() }
            else { _ = try await autosave.flush() }
            errorMessage = nil
        }
        catch { errorMessage = "Save failed. Try again." }
    }
}

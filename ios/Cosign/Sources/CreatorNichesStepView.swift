import SwiftUI

struct CreatorNichesStepView: View {
    let appearance: CosignAppearance
    let draft: CreatorOnboardingDraft
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: (CreatorOnboardingDraft) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var niches: [String]
    @State private var signature: [String]
    @State private var issues: [String: String] = [:]
    @State private var limitMessage: String?
    @State private var errorMessage: String?
    @State private var busy = false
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
                    experience: latest.experience,
                    campaignTypes: latest.campaign_types,
                    bio: latest.bio,
                    niches: fields.niches,
                    creativeSignature: fields.creativeSignature,
                    workExampleURLs: latest.work_example_urls
                )
            },
            save: onSave
        ))
        _niches = State(initialValue: draft.niches)
        _signature = State(initialValue: draft.creative_signature)
    }
    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var nicheOptions: [String] {
        CreatorProfileOptions.niches + niches.filter { !CreatorProfileOptions.niches.contains($0) }
    }
    private var signatureOptions: [String] {
        CreatorProfileOptions.signatureTraits + signature.filter { !CreatorProfileOptions.signatureTraits.contains($0) }
    }
    private var choiceColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 9), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
    }

    private static func initialFields(_ draft: CreatorOnboardingDraft) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-003", avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    private func currentFields(screen: String) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: screen, avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: niches, creativeSignature: signature,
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
                        role: "Creator setup", step: 3, total: 5,
                        title: "Topics and style",
                        detail: "Select topics and creative traits.",
                        isDark: dark, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 22) {
                        selectionSection(
                            title: "Topics",
                            instruction: "Choose 1–5",
                            count: niches.count,
                            values: nicheOptions,
                            selected: { niches.contains($0) },
                            toggle: toggleNiche,
                            issueField: "niches"
                        )
                        Rectangle().fill(CosignTheme.controlBorder(isDark: dark)).frame(height: 1)
                        selectionSection(
                            title: "Creative style",
                            instruction: "Choose 3–5",
                            count: signature.count,
                            values: signatureOptions,
                            selected: { signature.contains($0) },
                            toggle: toggleSignature,
                            issueField: "creative_signature"
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .padding(.bottom, 4)
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 14).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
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
        .onAppear {
            if draft.current_screen != "CON-ONB-003" {
                autosave.update(currentFields(screen: "CON-ONB-003"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "CON-ONB-003")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private func selectionSection(
        title: String,
        instruction: String,
        count: Int,
        values: [String],
        selected: @escaping (String) -> Bool,
        toggle: @escaping (String) -> Void,
        issueField: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
                        Text(instruction).font(.footnote).foregroundStyle(muted)
                    }
                    Text("\(count) selected")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityLabel("\(count) selected")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline.weight(.semibold)).foregroundStyle(ink)
                        Text(instruction).font(.footnote).foregroundStyle(muted)
                    }
                    Spacer(minLength: 4)
                    Text("\(count) selected")
                        .font(.caption.weight(.medium).monospacedDigit())
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .padding(.top, 4)
                        .accessibilityLabel("\(count) selected")
                }
            }
            LazyVGrid(columns: choiceColumns, spacing: 8) {
                ForEach(values, id: \.self) { value in
                    choice(value, selected: selected(value)) { toggle(value) }
                }
            }
            issue(issueField)
        }
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                    .foregroundStyle(ink)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(0.84)
                    // Let standard-size labels shrink to fit the two-column
                    // phone grid. Accessibility sizes use one column and can
                    // wrap vertically without clipping.
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                        .accessibilityHidden(true)
                }
            }
            .font(.subheadline.weight(selected ? .semibold : .medium))
            .padding(.horizontal, 13)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(selected ? CosignTheme.selectionSurface(isDark: dark) : surface, in: Capsule())
            .overlay {
                Capsule()
                    .stroke(selected
                            ? CosignTheme.selectionAccent(isDark: dark)
                            : CosignTheme.controlBorder(isDark: dark, light: muted.opacity(0.17)), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityLabel(title)
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityHint(selected ? "Double tap to remove." : "Double tap to select.")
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
            if let limitMessage {
                Text(limitMessage)
                    .font(.footnote.weight(.medium)).foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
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
                    Text(busy ? "Saving…" : "Continue to work")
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

    private func toggleNiche(_ value: String) {
        if niches.contains(value) {
            niches.removeAll { $0 == value }
        } else if niches.count < 5 {
            niches.append(value)
        } else {
            limitMessage = "Maximum of 5 topics reached. Remove a topic to continue."
            return
        }
        limitMessage = nil
        issues.removeValue(forKey: "niches")
    }

    private func toggleSignature(_ value: String) {
        let result = OnboardingValidation.toggleCreativeSignatureTrait(signature, trait: value)
        if result.limitReached {
            limitMessage = "Maximum of 5 traits reached. Remove a trait to continue."
            return
        }
        signature = result.values
        limitMessage = nil
        issues.removeValue(forKey: "creative_signature")
    }

    @MainActor private func save() async {
        guard !busy else { return }
        let fields = currentFields(screen: "CON-ONB-004")
        let validation = OnboardingValidation.creator(fields, screen: "CON-ONB-003")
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
            guard saved.current_screen == "CON-ONB-004" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save. Try again before continuing."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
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

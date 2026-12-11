import SwiftUI

struct CreatorWorkStepView: View {
    let appearance: CosignAppearance
    let draft: CreatorOnboardingDraft
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: (CreatorOnboardingDraft) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var workURLs: [String]
    @State private var visibleFieldCount: Int
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var busy = false
    @FocusState private var focusedExample: Int?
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
                    niches: latest.niches,
                    creativeSignature: latest.creative_signature,
                    workExampleURLs: fields.workExampleURLs
                )
            },
            save: onSave
        ))
        _visibleFieldCount = State(initialValue: OnboardingValidation
            .initialVisibleWorkExampleFieldCount(draft.work_example_urls))
        _workURLs = State(initialValue: (0..<6).map { draft.work_example_urls.indices.contains($0)
            ? draft.work_example_urls[$0] : "" })
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var populatedWorkLinkCount: Int {
        OnboardingValidation.shareableDistinctWorkExampleCount(workURLs)
    }
    private var canContinue: Bool {
        OnboardingValidation.creator(currentFields(screen: "CON-ONB-004"), screen: "CON-ONB-004").isEmpty
    }

    private static func initialFields(_ draft: CreatorOnboardingDraft) -> CreatorOnboardingDraftFields {
        CreatorOnboardingDraftFields(
            currentScreen: "CON-ONB-004", avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: draft.work_example_urls
        )
    }

    private func currentFields(screen: String, normalized: Bool = false) -> CreatorOnboardingDraftFields {
        let examples = normalized
            ? workURLs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            : workURLs
        return CreatorOnboardingDraftFields(
            currentScreen: screen, avatarPath: draft.avatar_path,
            experience: draft.experience, campaignTypes: draft.campaign_types,
            bio: draft.bio, niches: draft.niches,
            creativeSignature: draft.creative_signature,
            workExampleURLs: examples
        )
    }

    var body: some View {
        ZStack {
            CosignOnboardingBackground(isDark: dark)
            ScrollViewReader { scrollProxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignOnboardingStepHeader(
                        role: "Creator setup", step: 4, total: 5,
                        title: "Work samples",
                        detail: "Add at least 3 public links to your work.",
                        isDark: dark, backDisabled: busy,
                        onBack: { Task { await goBack() } }
                    )
                    .padding(.bottom, 18)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Portfolio links").font(.headline.weight(.semibold)).foregroundStyle(ink)
                            Spacer(minLength: 8)
                            Text(populatedWorkLinkCount < 3
                                 ? "\(populatedWorkLinkCount) of 3"
                                 : "\(populatedWorkLinkCount) of 6")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                .accessibilityLabel("\(populatedWorkLinkCount) shareable work links added. \(max(0, 3 - populatedWorkLinkCount)) required. Up to 6 total.")
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        .padding(.bottom, 10)
                        .id("creator-work-links")
                        VStack(spacing: 0) {
                            ForEach(0..<visibleFieldCount, id: \.self) { index in
                                workField(index)
                                if index < visibleFieldCount - 1 || visibleFieldCount < 6 {
                                    Rectangle()
                                        .fill(dark ? CosignTheme.darkSoftBorder.opacity(0.5) : CosignTheme.softBorder)
                                        .frame(height: 1)
                                        .padding(.leading, workFieldContentLeadingInset)
                                        .padding(.trailing, 16)
                                        .accessibilityHidden(true)
                                }
                            }

                            if visibleFieldCount < 6 {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        visibleFieldCount += 1
                                    }
                                } label: {
                                    Label("Add optional link", systemImage: "plus")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                                        .padding(.horizontal, 18)
                                }
                                .buttonStyle(.plain)
                                .disabled(busy)
                                .accessibilityHint("Adds an optional work link.")
                            }
                        }
                        .background {
                            let shape = RoundedRectangle(cornerRadius: 21, style: .continuous)
                            if dark {
                                shape.fill(.ultraThinMaterial)
                                    .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.72)) }
                            } else {
                                shape.fill(CosignTheme.contentGlassWash)
                            }
                        }
                        .overlay {
                            RoundedRectangle(cornerRadius: 21, style: .continuous)
                                .strokeBorder(
                                    CosignTheme.controlBorder(isDark: dark, light: CosignTheme.softBorder),
                                    lineWidth: 1
                                )
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 21, style: .continuous))
                        .shadow(color: CosignTheme.purple.opacity(dark ? 0.07 : 0.035), radius: 16, x: 0, y: 7)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                    issue("work_example_urls")
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset).padding(.top, 14).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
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
                Button("Done") { focusedExample = nil }
                    .accessibilityIdentifier("creator-work-keyboard-done")
            }
        }
        .onAppear {
            if draft.current_screen != "CON-ONB-004" {
                autosave.update(currentFields(screen: "CON-ONB-004"), delay: .zero)
            }
            let savedIssues = OnboardingValidation.creator(
                Self.initialFields(draft), screen: "CON-ONB-004"
            ).filter { $0.field.hasPrefix("work_example_urls.") }
            issues = Dictionary(savedIssues.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        }
        .onChange(of: currentFields(screen: "CON-ONB-004")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onChange(of: focusedExample, initial: false) { previous, current in
            guard let previous, previous != current else { return }
            validateWorkExample(at: previous)
        }
        .onDisappear { autosave.dispose() }
    }

    private func workField(_ index: Int) -> some View {
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: dynamicTypeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
                Text("0\(index + 1)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 44 : 28, alignment: .leading)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    if index >= 3 {
                        Text("Optional")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(muted)
                    }
                    TextField(
                        "Work link",
                        text: Binding(
                            get: {
                                OnboardingValidation.isPlaceholderWorkExampleURL(workURLs[index])
                                    ? "" : workURLs[index]
                            },
                            set: { value in
                                var clearedPlaceholderIndexes: [Int] = []
                                var updatedURLs = workURLs.enumerated().map { position, savedValue in
                                    if OnboardingValidation.isPlaceholderWorkExampleURL(savedValue) {
                                        clearedPlaceholderIndexes.append(position)
                                        return ""
                                    }
                                    return savedValue
                                }
                                updatedURLs[index] = value
                                workURLs = updatedURLs
                                issues.removeValue(forKey: "work_example_urls")
                                issues.removeValue(forKey: "work_example_urls.\(index)")
                                for clearedIndex in clearedPlaceholderIndexes {
                                    issues.removeValue(forKey: "work_example_urls.\(clearedIndex)")
                                }
                                errorMessage = nil
                            }
                        ),
                        prompt: Text("Work link").foregroundStyle(muted),
                        axis: dynamicTypeSize.isAccessibilitySize ? .vertical : .horizontal
                    )
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().font(.subheadline)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2...6 : 1...1)
                    .fixedSize(horizontal: false, vertical: dynamicTypeSize.isAccessibilitySize)
                    .textContentType(.URL)
                    .submitLabel(index + 1 < visibleFieldCount ? .next : .done)
                    .focused($focusedExample, equals: index)
                    .onSubmit {
                        if index + 1 < visibleFieldCount { focusedExample = index + 1 }
                        else { focusedExample = nil }
                    }
                    .accessibilityLabel("Work link \(index + 1), \(index < 3 ? "required" : "optional")")
                    .accessibilityIdentifier("creator-work-link-\(index + 1)")
                    .frame(minHeight: 34)
                    .foregroundStyle(ink)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, index >= 3 ? 10 : 8)
            .disabled(busy)
            issue("work_example_urls.\(index)", leadingInset: workFieldContentLeadingInset)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var workFieldContentLeadingInset: CGFloat {
        18 + (dynamicTypeSize.isAccessibilitySize ? 44 : 28) + 12
    }

    @ViewBuilder private func issue(_ field: String, leadingInset: CGFloat = 0) -> some View {
        if let message = issues[field] {
            Text(issueMessage(message, for: field))
                .font(.footnote).foregroundStyle(CosignTheme.errorColor(isDark: dark)).padding(.top, 8)
                .padding(.leading, leadingInset).padding(.trailing, 18)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
                .id("creator-issue-\(field)")
                .accessibilityFocused($focusedIssue, equals: field)
        }
    }

    private func issueMessage(_ message: String, for field: String) -> String {
        if field == "work_example_urls",
           message == "Add 3–6 different shareable links to published work." {
            return "Add at least 3 different links to your work, up to 6."
        }
        if field == "work_example_urls", message == "Choose 3–6 work examples." {
            return "Add at least 3 links to your work."
        }
        if field.hasPrefix("work_example_urls."),
           message == "Use a shareable work link; example.com is a placeholder." {
            return "Replace example.com with a link to your work."
        }
        if field.hasPrefix("work_example_urls."),
           message == "Enter a valid web link starting with http:// or https://." {
            return "Enter a full web address."
        }
        return message
    }

    private func validateWorkExample(at index: Int) {
        guard workURLs.indices.contains(index) else { return }
        let field = "work_example_urls.\(index)"
        let found = OnboardingValidation.creator(
            currentFields(screen: "CON-ONB-004"), screen: "CON-ONB-004"
        ).first { $0.field == field }
        if let found { issues[field] = found.message }
        else { issues.removeValue(forKey: field) }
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
            Button {
                focusedExample = nil
                Task { await save() }
            } label: {
                HStack(spacing: 9) {
                    Text(busy ? "Saving…" : "Continue")
                    if busy { ProgressView().tint(.white).accessibilityHidden(true) }
                    else { Image(systemName: "arrow.right").accessibilityHidden(true) }
                }
                .font(.headline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(
                    canContinue
                        ? CosignTheme.primaryActionForeground(isEnabled: true, isDark: dark)
                        : (dark ? CosignTheme.darkMuted : CosignTheme.muted)
                )
                .background(
                    canContinue
                        ? CosignTheme.purple
                        : (dark ? CosignTheme.darkSurface : CosignTheme.softSurface),
                    in: RoundedRectangle(cornerRadius: 17, style: .continuous)
                )
                .overlay {
                    if !canContinue {
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(
                                dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder,
                                lineWidth: 1
                            )
                    }
                }
            }
            .buttonStyle(CreatorWorkContinueButtonStyle())
            .disabled(busy || !canContinue)
            .accessibilityHint(canContinue
                ? "Saves your work links and continues to profile review."
                : "Add 3 different valid public links to continue.")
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
        let rawFields = currentFields(screen: "CON-ONB-004")
        let validation = OnboardingValidation.creator(rawFields, screen: "CON-ONB-004")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else {
            if let field = validation.first?.field {
                pendingScrollField = field
                if field.hasPrefix("work_example_urls."),
                   let index = Int(field.split(separator: ".").last ?? ""),
                   (0..<workURLs.count).contains(index) {
                    visibleFieldCount = max(visibleFieldCount, index + 1)
                    focusedExample = index
                } else if field == "work_example_urls",
                          let index = workURLs.prefix(3).firstIndex(where: {
                              $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          }) {
                    focusedExample = index
                }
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
            autosave.update(currentFields(screen: "CON-ONB-005", normalized: true), delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-005" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save. Try again before continuing."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
        focusedExample = nil
        busy = true
        defer { busy = false }
        do { onBack(try await autosave.flush()) }
        catch { errorMessage = "Couldn’t save your links. Retry before leaving this step." }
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

private struct CreatorWorkContinueButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed && isEnabled ? 0.9 : 1)
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.99 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

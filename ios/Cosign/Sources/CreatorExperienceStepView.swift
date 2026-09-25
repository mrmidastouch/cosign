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
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var experience: String
    @State private var campaignTypes: [String]
    @State private var bio: String
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var busy = false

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
            draft: draft, fields: Self.initialFields(draft), save: onSave
        ))
        _experience = State(initialValue: draft.experience ?? "")
        _campaignTypes = State(initialValue: draft.campaign_types)
        _bio = State(initialValue: draft.bio ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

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
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { Task { await goBack() } } label: {
                        Label("Back", systemImage: "arrow.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(ink)
                    .background(surface, in: Capsule()).disabled(busy)
                    .padding(.bottom, 28)

                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable().scaledToFit().frame(width: 132)
                        .foregroundStyle(ink).accessibilityLabel("Cosign")
                        .padding(.bottom, 44)
                    Text("Creator setup · 2 of 5")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Your creator experience")
                        .font(.largeTitle.weight(.bold)).tracking(-1.1)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Choose the work you want to see on Cosign.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 12).padding(.bottom, 28)

                    Text("How long have you been creating?")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink).padding(.bottom, 11)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: 2), spacing: 9) {
                        ForEach(Self.experienceChoices, id: \.self) { value in
                            choice(value, selected: experience == value, checkbox: false) {
                                experience = value
                                issues.removeValue(forKey: "experience")
                                errorMessage = nil
                            }
                        }
                    }
                    issue("experience")

                    Text("Campaign types you want to see")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink).padding(.top, 25).padding(.bottom, 11)
                    VStack(spacing: 9) {
                        ForEach(Self.campaignChoices, id: \.value) { choice in
                            choiceRow(choice.label, value: choice.value)
                        }
                    }
                    issue("campaign_types")

                    HStack(spacing: 6) {
                        Text("About you").font(.subheadline.weight(.semibold))
                        Text("Optional").font(.caption).foregroundStyle(muted)
                    }
                    .foregroundStyle(ink).padding(.top, 25).padding(.bottom, 9)
                    TextEditor(text: $bio)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110).font(.body).foregroundStyle(ink)
                        .padding(.horizontal, 14)
                        .background(surface, in: RoundedRectangle(cornerRadius: 15))
                        .disabled(busy)

                    if let errorMessage {
                        Text(errorMessage).font(.footnote.weight(.semibold))
                            .foregroundStyle(.red).padding(.top, 16)
                    }
                    Text(saveStatusText).font(.footnote)
                        .foregroundStyle(autosave.status == .error ? Color.red : muted)
                        .accessibilityAddTraits(.updatesFrequently).padding(.top, 16)
                    if autosave.status == .error {
                        Button("Retry draft save") { Task { await retryDraftSave() } }
                            .font(.footnote.weight(.semibold)).disabled(busy).padding(.top, 8)
                    }
                    Button { Task { await save() } } label: {
                        Text(busy ? "Saving…" : "Continue")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(busy).padding(.top, 26)
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.top, 54).padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(dark ? .dark : .light)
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
                    .foregroundStyle(selected ? CosignTheme.purple : muted)
                Text(title).foregroundStyle(ink)
                Spacer(minLength: 0)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(selected ? CosignTheme.lavenderWash : surface,
                        in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13)
                    .stroke(selected ? CosignTheme.purple : muted.opacity(0.2), lineWidth: 1)
            }
        }
        .buttonStyle(.plain).disabled(busy)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func issue(_ field: String) -> some View {
        if let message = issues[field] {
            Text(message).font(.footnote).foregroundStyle(.red).padding(.top, 8)
        }
    }

    private var saveStatusText: String {
        switch autosave.status {
        case .saved: "Draft saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving draft…"
        case .error: "Draft couldn’t save. Your selections are still here."
        }
    }

    @MainActor private func save() async {
        guard !busy else { return }
        let fields = currentFields(screen: "CON-ONB-003", normalized: true)
        let validation = OnboardingValidation.creator(fields, screen: "CON-ONB-002")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-003" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your selections are still here. Retry before continuing."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { onBack(try await autosave.flush()) }
        catch { errorMessage = "Couldn’t save your latest changes. Retry the draft save before leaving this step." }
    }

    @MainActor private func retryDraftSave() async {
        do { _ = try await autosave.flush(); errorMessage = nil }
        catch { errorMessage = "Couldn’t save your latest changes. Your selections are still here." }
    }
}

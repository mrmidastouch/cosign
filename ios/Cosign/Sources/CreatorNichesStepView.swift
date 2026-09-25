import SwiftUI

struct CreatorNichesStepView: View {
    let appearance: CosignAppearance
    let draft: CreatorOnboardingDraft
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: (CreatorOnboardingDraft) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var niches: [String]
    @State private var signature: [String]
    @State private var issues: [String: String] = [:]
    @State private var limitMessage: String?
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
        _niches = State(initialValue: draft.niches)
        _signature = State(initialValue: draft.creative_signature)
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var nicheOptions: [String] {
        CreatorProfileOptions.niches + niches.filter { !CreatorProfileOptions.niches.contains($0) }
    }
    private var signatureOptions: [String] {
        CreatorProfileOptions.signatureTraits + signature.filter { !CreatorProfileOptions.signatureTraits.contains($0) }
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
                    Text("Creator setup · 3 of 5")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Your niches and signature")
                        .font(.largeTitle.weight(.bold)).tracking(-1.1)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Show brands the kinds of work and creative style you bring.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 12).padding(.bottom, 28)

                    Text("Your niches").font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("\(niches.count) of 5 selected · choose at least 1")
                        .font(.footnote).foregroundStyle(muted)
                        .padding(.top, 5).padding(.bottom, 12)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 9) {
                        ForEach(nicheOptions, id: \.self) { value in
                            choice(value, selected: niches.contains(value)) { toggleNiche(value) }
                        }
                    }
                    issue("niches")
                    GeometryReader { geometry in
                        ZStack(alignment: .leading) {
                            Capsule().fill(muted.opacity(0.2))
                            Capsule().fill(CosignTheme.purple)
                                .frame(width: geometry.size.width * CGFloat(niches.count) / 5)
                        }
                    }
                    .frame(height: 3).padding(.top, 24).padding(.bottom, 24)

                    Text("Creative Signature").font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("\(signature.count) of 5 selected · choose 3–5 traits")
                        .font(.footnote).foregroundStyle(muted)
                        .padding(.top, 5).padding(.bottom, 12)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible(), spacing: 9)], spacing: 9) {
                        ForEach(signatureOptions, id: \.self) { value in
                            choice(value, selected: signature.contains(value)) { toggleSignature(value) }
                        }
                    }
                    issue("creative_signature")
                    if let limitMessage {
                        Text(limitMessage).font(.footnote).foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently).padding(.top, 12)
                    }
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

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(ink).lineLimit(2)
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "plus.circle")
                    .foregroundStyle(selected ? CosignTheme.purple : muted)
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 13).frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(selected ? CosignTheme.lavenderWash : surface,
                        in: RoundedRectangle(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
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

    private func toggleNiche(_ value: String) {
        if niches.contains(value) {
            niches.removeAll { $0 == value }
        } else if niches.count < 5 {
            niches.append(value)
        } else {
            limitMessage = "Choose up to 5 niches."
            return
        }
        limitMessage = nil
        issues.removeValue(forKey: "niches")
    }

    private func toggleSignature(_ value: String) {
        let result = OnboardingValidation.toggleCreativeSignatureTrait(signature, trait: value)
        if result.limitReached {
            limitMessage = "Choose 3–5 Creative Signature traits. Remove one before adding another."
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
        guard validation.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-004" else { throw OnboardingDraftError.unconfirmed }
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

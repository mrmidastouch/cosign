import SwiftUI

struct CreatorWorkStepView: View {
    let appearance: CosignAppearance
    let draft: CreatorOnboardingDraft
    let onSave: (CreatorOnboardingDraft, CreatorOnboardingDraftFields) async throws -> CreatorOnboardingDraft
    let onSaved: (CreatorOnboardingDraft) -> Void
    let onBack: (CreatorOnboardingDraft) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var autosave: CreatorDraftAutosave
    @State private var workURLs: [String]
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
        _workURLs = State(initialValue: (0..<6).map { draft.work_example_urls.indices.contains($0)
            ? draft.work_example_urls[$0] : "" })
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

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
                    Text("Creator setup · 4 of 5")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Add your work")
                        .font(.largeTitle.weight(.bold)).tracking(-1.1)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Link to 3–6 examples that show what you make. Your work stays at its original source.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 12).padding(.bottom, 28)

                    HStack {
                        Text("Your reel").font(.title3.weight(.bold)).foregroundStyle(ink)
                        Spacer()
                        Text("\(workURLs.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count) of 6 links")
                            .font(.footnote).foregroundStyle(muted)
                    }
                    .padding(.bottom, 14)
                    VStack(spacing: 11) {
                        ForEach(0..<6, id: \.self) { index in
                            workCard(index)
                        }
                    }
                    issue("work_example_urls")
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
                        Text(busy ? "Saving…" : "Continue to review")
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
            if draft.current_screen != "CON-ONB-004" {
                autosave.update(currentFields(screen: "CON-ONB-004"), delay: .zero)
            }
        }
        .onChange(of: currentFields(screen: "CON-ONB-004")) { _, fields in
            autosave.update(fields)
            errorMessage = nil
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { Task { try? await autosave.flush() } }
        }
        .onDisappear { autosave.dispose() }
    }

    private func workCard(_ index: Int) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Image(systemName: "arrow.up.right")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CosignTheme.purple)
                .frame(width: 27, height: 27)
                .background(CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 8))
            HStack(spacing: 5) {
                Text("Work example \(index + 1)").font(.subheadline.weight(.semibold))
                if index >= 3 { Text("Optional").font(.caption).foregroundStyle(muted) }
            }
            .foregroundStyle(ink)
            TextField("https://", text: Binding(
                get: { workURLs[index] },
                set: { value in
                    workURLs[index] = value
                    issues.removeValue(forKey: "work_example_urls")
                    issues.removeValue(forKey: "work_example_urls.\(index)")
                    errorMessage = nil
                }
            ))
            .keyboardType(.URL).textInputAutocapitalization(.never)
            .autocorrectionDisabled().font(.subheadline)
            .padding(.horizontal, 12).frame(minHeight: 46)
            .background(surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .stroke(issues["work_example_urls.\(index)"] == nil
                            ? muted.opacity(0.2) : Color.red, lineWidth: 1)
            }
            .disabled(busy)
            issue("work_example_urls.\(index)")
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
            RoundedRectangle(cornerRadius: 16)
                .stroke(muted.opacity(0.18), lineWidth: 1)
        }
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
        case .error: "Draft couldn’t save. Your links are still here."
        }
    }

    @MainActor private func save() async {
        guard !busy else { return }
        let rawFields = currentFields(screen: "CON-ONB-004")
        let validation = OnboardingValidation.creator(rawFields, screen: "CON-ONB-004")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else { return }
        busy = true
        defer { busy = false }
        do {
            autosave.update(currentFields(screen: "CON-ONB-005", normalized: true), delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "CON-ONB-005" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your links are still here. Retry before continuing."
        }
    }

    @MainActor private func goBack() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { onBack(try await autosave.flush()) }
        catch { errorMessage = "Couldn’t save your latest links. Retry the draft save before leaving this step." }
    }

    @MainActor private func retryDraftSave() async {
        do { _ = try await autosave.flush(); errorMessage = nil }
        catch { errorMessage = "Couldn’t save your latest links. Retry again." }
    }
}

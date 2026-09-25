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
    @StateObject private var autosave: BrandDraftAutosave
    @State private var campaignTypes: [String]
    @State private var goal: String
    @State private var issues: [String: String] = [:]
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
            draft: draft, fields: Self.initialFields(draft), save: onSave
        ))
        _campaignTypes = State(initialValue: draft.campaign_types)
        _goal = State(initialValue: draft.partnership_goal ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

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
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { Task { await goBack() } } label: {
                        Label("Back", systemImage: "arrow.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ink)
                    .background(surface, in: Capsule())
                    .disabled(busy)
                    .padding(.bottom, 28)

                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 132)
                        .foregroundStyle(ink)
                        .accessibilityLabel("Cosign")
                        .padding(.bottom, 44)

                    Text("Brand setup · 2 of 3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("What kind of creator work do you need?")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose the work your Brand wants to explore. You can change this later.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 28)

                    Text("Campaign types")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .padding(.bottom, 11)
                    VStack(spacing: 9) {
                        ForEach(Self.choices, id: \.value) { choice in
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
                                HStack(spacing: 10) {
                                    Image(systemName: selected ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(selected ? CosignTheme.purple : muted)
                                    Text(choice.label).foregroundStyle(ink)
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
                            .buttonStyle(.plain)
                            .disabled(busy)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    if let issue = issues["campaign_types"] {
                        Text(issue).font(.footnote).foregroundStyle(.red).padding(.top, 8)
                    }

                    HStack(spacing: 6) {
                        Text("What would success look like?")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                        Text("Optional").font(.caption).foregroundStyle(muted)
                    }
                    .padding(.top, 24)
                    .padding(.bottom, 9)
                    TextEditor(text: $goal)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 110)
                        .font(.body)
                        .foregroundStyle(ink)
                        .padding(.horizontal, 14)
                        .background(surface, in: RoundedRectangle(cornerRadius: 15))
                        .overlay {
                            RoundedRectangle(cornerRadius: 15)
                                .stroke(dark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash, lineWidth: 1)
                        }
                        .disabled(busy)
                        .onChange(of: goal) { _, _ in errorMessage = nil }
                    Text("A short note helps creators understand what you hope to make together.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .padding(.top, 8)

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.top, 16)
                    }
                    Text(saveStatusText)
                        .font(.footnote)
                        .foregroundStyle(autosave.status == .error ? Color.red : muted)
                        .accessibilityAddTraits(.updatesFrequently)
                        .padding(.top, 10)
                    if autosave.status == .error {
                        Button("Retry draft save") { Task { await retryDraftSave() } }
                            .font(.footnote.weight(.semibold))
                            .disabled(busy)
                            .padding(.top, 8)
                    }
                    Button {
                        Task { await save() }
                    } label: {
                        Text(busy ? "Saving…" : "Continue to review")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(busy)
                    .padding(.top, 26)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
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
        case .saved: "Draft saved"
        case .unsaved: "Unsaved changes"
        case .saving: "Saving draft…"
        case .error: "Draft couldn’t save. Your selections are still here."
        }
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        let fields = currentFields(screen: "BR-ONB-003", normalized: true)
        let validation = OnboardingValidation.brand(fields, screen: "BR-ONB-002")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else { return }

        busy = true
        defer { busy = false }
        do {
            autosave.update(fields, delay: .zero)
            let saved = try await autosave.flush()
            guard saved.current_screen == "BR-ONB-003" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your selections are still here. Reload if this draft changed on another device."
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
            errorMessage = "Couldn’t save your latest changes. Retry the draft save before leaving this step."
        }
    }

    @MainActor
    private func retryDraftSave() async {
        do {
            _ = try await autosave.flush()
            errorMessage = nil
        } catch {
            errorMessage = "Couldn’t save your latest changes. Your selections are still here."
        }
    }
}

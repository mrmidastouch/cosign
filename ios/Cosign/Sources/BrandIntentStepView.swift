import SwiftUI

struct BrandIntentStepView: View {
    let appearance: CosignAppearance
    let draft: BrandOnboardingDraft
    let onSave: (BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft
    let onSaved: (BrandOnboardingDraft) -> Void
    let onBack: () -> Void

    private static let choices = [
        (value: "tiktok_shop", label: "TikTok Shop"),
        (value: "ugc", label: "UGC"),
        (value: "meta_ads", label: "Meta Ads")
    ]

    @State private var campaignTypes: [String]
    @State private var goal: String
    @State private var issues: [String: String] = [:]
    @State private var errorMessage: String?
    @State private var busy = false

    init(
        appearance: CosignAppearance,
        draft: BrandOnboardingDraft,
        onSave: @escaping (BrandOnboardingDraftFields) async throws -> BrandOnboardingDraft,
        onSaved: @escaping (BrandOnboardingDraft) -> Void,
        onBack: @escaping () -> Void
    ) {
        self.appearance = appearance
        self.draft = draft
        self.onSave = onSave
        self.onSaved = onSaved
        self.onBack = onBack
        _campaignTypes = State(initialValue: draft.campaign_types)
        _goal = State(initialValue: draft.partnership_goal ?? "")
    }

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: onBack) {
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
    }

    @MainActor
    private func save() async {
        guard !busy else { return }
        let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let fields = BrandOnboardingDraftFields(
            currentScreen: "BR-ONB-003",
            logoPath: draft.logo_path,
            workEmail: draft.work_email,
            website: draft.website,
            phone: draft.phone,
            yearsInBusiness: draft.years_in_business,
            industry: draft.industry,
            about: draft.about,
            campaignTypes: campaignTypes,
            partnershipGoal: trimmedGoal.isEmpty ? nil : trimmedGoal
        )
        let validation = OnboardingValidation.brand(fields, screen: "BR-ONB-002")
        issues = Dictionary(validation.map { ($0.field, $0.message) }, uniquingKeysWith: { first, _ in first })
        errorMessage = nil
        guard validation.isEmpty else { return }

        busy = true
        defer { busy = false }
        do {
            let saved = try await onSave(fields)
            guard saved.current_screen == "BR-ONB-003" else { throw OnboardingDraftError.unconfirmed }
            onSaved(saved)
        } catch {
            errorMessage = "Couldn’t save this step. Your selections are still here. Reload if this draft changed on another device."
        }
    }
}

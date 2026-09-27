import SwiftUI

struct OnboardingAppearanceChoiceView: View {
    let onSave: (CosignAppearance) async throws -> CosignAppearance
    let onContinue: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedAppearance: CosignAppearance
    @State private var isSaving = false
    @State private var errorMessage: String?

    // Resolve the stored choice before presenting the screen to avoid a theme flash.
    init(
        initialAppearance: CosignAppearance?,
        onSave: @escaping (CosignAppearance) async throws -> CosignAppearance,
        onContinue: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onContinue = onContinue
        _selectedAppearance = State(initialValue: initialAppearance == .dark ? .dark : .light)
    }

    private var isDark: Bool { selectedAppearance == .dark }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { isDark ? CosignTheme.darkMuted : CosignTheme.muted }

    var body: some View {
        ZStack {
            (isDark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()

            Circle()
                .fill(CosignTheme.purple.opacity(isDark ? 0.29 : 0.15))
                .frame(width: 390, height: 390)
                .blur(radius: 80)
                .offset(y: -140)
                .accessibilityHidden(true)

            ScrollView {
                VStack(spacing: 0) {
                    CosignMarkArtwork(size: 66)
                        .frame(width: 84, height: 84)
                        .background(
                            isDark ? CosignTheme.darkSurface : .white,
                            in: RoundedRectangle(cornerRadius: 25)
                        )
                        .shadow(color: CosignTheme.purple.opacity(isDark ? 0.35 : 0.14), radius: 30, y: 14)
                        .accessibilityLabel("Cosign")
                        .padding(.bottom, 28)

                    Text("Getting started · Appearance")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 12)

                    Text("Light or dark?")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)

                    Text("Choose the look that feels right for your space.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .multilineTextAlignment(.center)
                        .padding(.top, 12)
                        .padding(.bottom, 30)

                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(spacing: 12) {
                            appearanceCard(.light)
                            appearanceCard(.dark)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 12) {
                            appearanceCard(.light)
                            appearanceCard(.dark)
                        }
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(isDark ? Color(red: 1, green: 0.61, blue: 0.74) : Color(red: 0.65, green: 0.13, blue: 0.30))
                            .accessibilityAddTraits(.updatesFrequently)
                            .padding(.top, 16)
                    }

                    Button {
                        Task { await saveSelection() }
                    } label: {
                        Text(isSaving ? "Saving…" : "Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(CosignTheme.purple, in: Capsule())
                    .disabled(isSaving)
                    .padding(.top, 22)

                    Text("You can change this later in Settings.")
                        .font(.footnote)
                        .foregroundStyle(muted)
                        .padding(.top, 18)
                }
                .frame(maxWidth: 520)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 48)
                .padding(.bottom, 38)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(isDark ? .dark : .light)
    }

    private func appearanceCard(_ appearance: CosignAppearance) -> some View {
        let isSelected = selectedAppearance == appearance
        return Button {
            selectedAppearance = appearance
            errorMessage = nil
        } label: {
            VStack(spacing: 0) {
                MiniDeskPreview(isDark: appearance == .dark)
                    .frame(height: 140)
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                HStack {
                    Text(appearance == .dark ? "Dark" : "Light")
                        .font(.headline)
                        .foregroundStyle(ink)
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 18))
                        .foregroundStyle(isSelected
                                         ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                                         : muted)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 4)
                .padding(.top, 13)
                .padding(.bottom, 3)
            }
            .padding(8)
            .frame(maxWidth: .infinity)
            .background(
                isDark ? CosignTheme.darkSurface : .white,
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(isSelected
                            ? (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent)
                            : (isDark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash),
                            lineWidth: isSelected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
        .accessibilityLabel(appearance == .dark ? "Dark appearance" : "Light appearance")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
    }

    @MainActor
    private func saveSelection() async {
        guard !isSaving else { return }
        isSaving = true
        errorMessage = nil
        defer { isSaving = false }

        do {
            let confirmed = try await onSave(selectedAppearance)
            guard confirmed == selectedAppearance else { throw AppearancePreferenceError.unconfirmed }
            onContinue()
        } catch {
            errorMessage = "Couldn’t save your appearance. Try again."
        }
    }
}

private struct MiniDeskPreview: View {
    let isDark: Bool

    private var background: Color { isDark ? Color(red: 0.07, green: 0.06, blue: 0.09) : CosignTheme.canvas }
    private var ink: Color { isDark ? CosignTheme.darkInk : CosignTheme.ink }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("cosign.").font(.system(size: 10, weight: .bold))
                Spacer()
                Circle().fill(CosignTheme.purple.opacity(0.45)).frame(width: 12, height: 12)
            }
            Text("Your Desk")
                .font(.system(size: 12, weight: .bold))
                .padding(.top, 14)
            VStack(alignment: .leading, spacing: 5) {
                Capsule().fill(CosignTheme.purple.opacity(0.55)).frame(width: 88, height: 5)
                Capsule().fill(CosignTheme.purple.opacity(0.32)).frame(width: 56, height: 5)
            }
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .padding(.leading, 10)
            .background(isDark ? Color(red: 0.16, green: 0.13, blue: 0.23) : CosignTheme.lavenderWash, in: RoundedRectangle(cornerRadius: 7))
            .padding(.top, 8)
            Capsule()
                .fill(isDark ? Color.white.opacity(0.13) : CosignTheme.muted.opacity(0.15))
                .frame(width: 92, height: 7)
                .padding(.top, 9)
            Spacer(minLength: 3)
            HStack {
                Capsule().fill(CosignTheme.purple).frame(width: 18, height: 5)
                Spacer()
                Capsule().fill(ink.opacity(0.18)).frame(width: 18, height: 5)
                Spacer()
                Capsule().fill(ink.opacity(0.18)).frame(width: 18, height: 5)
            }
            .frame(height: 22)
        }
        .foregroundStyle(ink)
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .background(background)
        .accessibilityHidden(true)
    }
}

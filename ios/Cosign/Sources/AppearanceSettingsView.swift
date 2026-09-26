import SwiftUI

// Settings preview for the existing owner-scoped preference. The owning Desk
// changes theme only after the server confirms the saved value.
struct AppearanceSettingsView: View {
    var onApplied: (CosignAppearance) -> Void = { _ in }
    @State private var saved: CosignAppearance?
    @State private var selected: CosignAppearance = .system
    @State private var loading = true
    @State private var failed = false
    @State private var saving = false
    @State private var message: String?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var dark: Bool {
        selected == .dark || (selected == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button { dismiss() } label: {
                        Label("Back to settings", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(accent)
                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable().scaledToFit().frame(width: 126)
                        .foregroundStyle(ink)
                        .accessibilityLabel("Cosign")
                    Text("Appearance")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.9).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 36)
                    Text("Choose how Cosign looks on this device.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 8)
                        .padding(.bottom, 25)

                    if loading {
                        ProgressView("Loading your preference…")
                            .frame(maxWidth: .infinity, minHeight: 130)
                    } else if failed {
                        VStack(spacing: 14) {
                            Text("Your preference couldn't load.")
                                .foregroundStyle(muted)
                            Button("Try again") { Task { await load() } }
                                .buttonStyle(.borderedProminent)
                                .tint(CosignTheme.purple)
                        }
                        .frame(maxWidth: .infinity, minHeight: 130)
                    } else {
                        settingsCard
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 28)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(selected == .system ? nil :
                              selected == .dark ? .dark : .light)
        .task { await load() }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Appearance")
                .font(.subheadline.weight(.bold)).foregroundStyle(ink)
            HStack(spacing: 5) {
                choice(.light, title: "Light")
                choice(.dark, title: "Dark")
                choice(.system, title: "Device")
            }
            .padding(5)
            .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                        in: RoundedRectangle(cornerRadius: 14))
            Text("Device follows your system setting.")
                .font(.caption).foregroundStyle(muted)
            if let message {
                Text(message)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(message == "Appearance saved."
                                     ? successInk : errorInk)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Button(saving ? "Saving…" : "Save appearance") {
                Task { await save() }
            }
            .font(.subheadline.weight(.bold))
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white)
            .background(CosignTheme.purple, in: Capsule())
            .disabled(saving || selected == saved)
            .padding(.top, 4)
        }
        .padding(20)
        .background(surface, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20)
            .strokeBorder(dark ? Color.white.opacity(0.15) :
                          CosignTheme.lavenderWash, lineWidth: 1))
    }

    private func choice(_ value: CosignAppearance, title: String) -> some View {
        Button {
            selected = value
            message = nil
        } label: {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(selected == value ? accent : muted)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(selected == value ? surface : .clear,
                            in: RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .disabled(saving)
        .accessibilityAddTraits(selected == value ? .isSelected : [])
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        do {
            let value = try await AppearancePreferenceService.load()
            guard !Task.isCancelled else { return }
            saved = value
            selected = value ?? .system
            message = nil
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            loading = false
        }
    }

    @MainActor private func save() async {
        guard !saving, selected != saved else { return }
        saving = true
        message = nil
        defer { saving = false }
        do {
            let confirmed = try await AppearancePreferenceService.save(selected)
            guard confirmed == selected else {
                throw AppearancePreferenceError.unconfirmed
            }
            saved = confirmed
            onApplied(confirmed)
            message = "Appearance saved."
        } catch {
            message = "Couldn’t save your appearance. Try again."
        }
    }
}

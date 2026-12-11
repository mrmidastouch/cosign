import SwiftUI

private enum AppearanceSaveMessage: Equatable {
    case saved
    case failed
    case accountChanged

    var text: String {
        switch self {
        case .saved: "Appearance saved."
        case .failed: "Couldn’t save appearance."
        case .accountChanged: "Account changed. Latest appearance loaded."
        }
    }
}

struct AppearanceSettingsView: View {
    var onApplied: (CosignAppearance) -> Void = { _ in }
    @State private var saved: CosignAppearance?
    @State private var selected: CosignAppearance = .system
    @State private var changedBeforeLoad = false
    @State private var loadedOwnerID: UUID?
    @State private var requestGeneration = 0
    @State private var loading = true
    @State private var failed = false
    @State private var saving = false
    @State private var saveAttemptID = UUID()
    @State private var message: AppearanceSaveMessage?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var dark: Bool {
        selected == .dark || (selected == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var cardBorder: Color { CosignTheme.controlBorder(isDark: dark) }
    private var canSaveSelection: Bool {
        guard !saving, selected != saved else { return false }
        return loadedOwnerID != nil || failed || changedBeforeLoad
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    themePanel

                    if loading {
                        ProgressView("Loading appearance…")
                            .font(.subheadline)
                            .tint(accent)
                            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
                            .accessibilityAddTraits(.updatesFrequently)
                    }

                    if failed {
                        unavailablePanel
                    }

                    if let message {
                        saveFeedback(message)
                    }

                    if showsSavedConfirmation {
                        Label("Saved", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(ink)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(savedSurface, in: Capsule())
                            .overlay { Capsule().strokeBorder(cardBorder, lineWidth: 1) }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("Saved")
                            .accessibilityHint(saveButtonHint)
                            .accessibilityIdentifier("appearance-save")
                    } else {
                        Button {
                            Task { await save() }
                        } label: {
                            Text(saveButtonTitle)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(actionForeground)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(actionFill, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canSaveSelection)
                        .accessibilityIdentifier("appearance-save")
                        .accessibilityHint(saveButtonHint)
                        .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(selected == .system ? nil : selected == .dark ? .dark : .light)
        // This detail uses the native title and Back affordance; the workspace
        // shell omits its duplicate route header for this destination.
        .navigationTitle("Appearance")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task { await watchAuthChanges() }
    }

    private var themePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(alignment: .leading, spacing: 9) {
                        appearanceOption(.light)
                        appearanceOption(.dark)
                        appearanceOption(.system)
                    }
                } else {
                    HStack(spacing: 9) {
                        appearanceOption(.light)
                        appearanceOption(.dark)
                        appearanceOption(.system)
                    }
                }
            }
            .disabled(saving)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Appearance choices")
            .accessibilityIdentifier("appearance-picker")

            Text(selectedDetail)
                .font(.footnote.weight(.medium))
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("appearance-selection-detail")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func appearanceOption(_ appearance: CosignAppearance) -> some View {
        let isSelected = selected == appearance
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return Button {
            guard !saving else { return }
            selected = appearance
            if loadedOwnerID == nil { changedBeforeLoad = true }
            message = nil
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                appearancePreview(appearance)
                    .frame(height: 36)

                HStack(spacing: 5) {
                    Text(appearance.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)

                    Spacer(minLength: 0)

                    if isSelected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
            .contentShape(shape)
            .background(optionGlass(shape, selected: isSelected))
            .overlay {
                shape.strokeBorder(
                    isSelected ? accent.opacity(dark ? 0.9 : 0.78) : cardBorder.opacity(0.7),
                    lineWidth: isSelected ? 1.6 : 0.9
                )
            }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(appearance.title) appearance")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityHint("Selects the \(appearance.title.lowercased()) appearance.")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("appearance-option-\(appearance.rawValue)")
    }

    @ViewBuilder
    private func appearancePreview(_ appearance: CosignAppearance) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        Group {
            if appearance == .system {
                HStack(spacing: 0) {
                    previewHalf(isDark: false)
                    previewHalf(isDark: true)
                }
            } else {
                previewHalf(isDark: appearance == .dark)
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(cardBorder.opacity(0.8), lineWidth: 0.7) }
        .accessibilityHidden(true)
    }

    private func previewHalf(isDark: Bool) -> some View {
        let previewInk = isDark ? CosignTheme.darkInk : CosignTheme.ink
        let previewAccent = isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent

        return VStack(spacing: 4) {
            HStack(spacing: 0) {
                Circle()
                    .fill(previewAccent)
                    .frame(width: 4, height: 4)
                Spacer(minLength: 0)
                Capsule()
                    .fill(previewInk.opacity(0.42))
                    .frame(width: 14, height: 3)
            }
            Capsule()
                .fill(previewInk.opacity(0.16))
                .frame(maxWidth: .infinity)
                .frame(height: 3)
            HStack(spacing: 4) {
                Capsule()
                    .fill(previewInk.opacity(0.28))
                    .frame(maxWidth: .infinity)
                    .frame(height: 3)
                Capsule()
                    .fill(previewAccent.opacity(0.7))
                    .frame(width: 12, height: 3)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(isDark ? CosignTheme.darkSurface : CosignTheme.canvas)
    }

    @ViewBuilder
    private func optionGlass<Shape: InsettableShape>(_ shape: Shape, selected isSelected: Bool) -> some View {
        if dark {
            shape
                .fill(CosignTheme.darkSurface)
                .overlay {
                    shape.fill(CosignTheme.darkAppearanceAccent.opacity(isSelected ? 0.16 : 0.05))
                }
        } else if isSelected {
            shape.fill(CosignTheme.lightSelectionSurface)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
        }
    }

    private var selectedDetail: String {
        switch selected {
        case .light: "Light stays on."
        case .dark: "Dark stays on."
        case .system: "Matches your device setting."
        }
    }

    private var saveButtonTitle: String {
        if saving { return "Saving…" }
        if message == .failed { return "Retry save" }
        return selected == saved ? "Saved" : "Save appearance"
    }

    private var showsSavedConfirmation: Bool {
        !saving && selected == saved
    }

    private var savedSurface: Color {
        dark ? CosignTheme.darkSurface : CosignTheme.softSurface
    }

    private var saveButtonHint: String {
        if saving { return "Saving this appearance to your account." }
        if message == .failed { return "Retries saving your selected appearance." }
        return selected == saved
            ? "Your selected appearance is saved."
            : "Saves this appearance to your account."
    }

    private func saveFeedback(_ message: AppearanceSaveMessage) -> some View {
        let tint = message == .failed
            ? errorInk
            : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
        let symbol = message == .failed ? "exclamationmark.circle.fill" : "checkmark.circle.fill"

        return Label(message.text, systemImage: symbol)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(dark ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var unavailablePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Couldn’t load appearance.")
                .font(.headline)
                .foregroundStyle(ink)
            Button("Try again") { Task { await load() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityHint("Reloads your saved appearance setting.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(glassPanel(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    @ViewBuilder
    private func glassPanel<Shape: InsettableShape>(_ shape: Shape) -> some View {
        if dark {
            shape.fill(CosignTheme.darkSurface)
                .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.08)) }
                .overlay { shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1) }
                .shadow(color: accent.opacity(0.12), radius: 16, x: 0, y: 6)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
                .overlay { shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 0.9) }
                .shadow(color: accent.opacity(0.08), radius: 16, x: 0, y: 6)
        }
    }

    @MainActor private func load() async {
        requestGeneration += 1
        let request = requestGeneration
        loading = true
        failed = false
        let timeoutTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled, request == requestGeneration, loading else { return }
            loading = false
            failed = true
        }
        defer { timeoutTask.cancel() }
        do {
            let authClient = try CosignBackend.client
            guard let requestOwnerID = authClient.auth.currentSession?.user.id else {
                throw AppearancePreferenceError.ownerChanged
            }
            guard !Task.isCancelled, request == requestGeneration else { return }
            let value = try await AppearancePreferenceService.load(expectedUserID: requestOwnerID)
            let activeOwnerID = authClient.auth.currentSession?.user.id
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard AppearancePreferenceOwnerContext.mayApply(
                expectedOwnerID: requestOwnerID, activeOwnerID: activeOwnerID
            ) else {
                resetForAccountChange()
                loading = false
                failed = true
                message = .accountChanged
                return
            }
            // An absent row means the server default: follow the device.
            // Treat it as the saved baseline so opening this screen alone
            // doesn’t write a redundant preference.
            let effectiveAppearance = value ?? .system
            let userSelection = changedBeforeLoad ? selected : nil
            loadedOwnerID = requestOwnerID
            saved = effectiveAppearance
            selected = userSelection ?? effectiveAppearance
            changedBeforeLoad = false
            message = nil
            loading = false
        } catch {
            guard !Task.isCancelled, request == requestGeneration else { return }
            if let loadedOwnerID,
               !AppearancePreferenceOwnerContext.mayApply(
                    expectedOwnerID: loadedOwnerID,
                    activeOwnerID: try? CosignBackend.client.auth.currentSession?.user.id
               ) {
                resetForAccountChange()
                message = .accountChanged
            }
            failed = true
            loading = false
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let activeOwnerID = session?.user.id
            guard AppearancePreferenceOwnerContext.requiresReset(
                activeOwnerID: activeOwnerID,
                loadedOwnerID: loadedOwnerID
            ) else { continue }

            resetForAccountChange()
            message = .accountChanged
            guard activeOwnerID != nil else {
                loading = false
                failed = true
                continue
            }

            await load()
            if loadedOwnerID == activeOwnerID { message = .accountChanged }
        }
    }

    @MainActor private func resetForAccountChange() {
        requestGeneration += 1
        saveAttemptID = UUID()
        saving = false
        loadedOwnerID = nil
        saved = nil
        selected = .system
        changedBeforeLoad = false
    }

    @MainActor private func save() async {
        guard !saving, selected != saved,
              let authClient = try? CosignBackend.client,
              let expectedOwnerID = loadedOwnerID ?? authClient.auth.currentSession?.user.id else { return }
        if loadedOwnerID == nil {
            requestGeneration += 1
            loading = false
            failed = false
            loadedOwnerID = expectedOwnerID
        }
        let attemptID = UUID()
        saveAttemptID = attemptID
        saving = true
        message = nil
        defer {
            if AppearancePreferenceOwnerContext.saveAttemptMayFinish(
                requestID: attemptID,
                activeRequestID: saveAttemptID
            ) {
                saving = false
            }
        }
        do {
            let confirmed = try await AppearancePreferenceService.save(
                selected,
                expectedUserID: expectedOwnerID
            )
            let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            guard AppearancePreferenceOwnerContext.mayApply(
                expectedOwnerID: expectedOwnerID,
                activeOwnerID: activeOwnerID
            ), loadedOwnerID == expectedOwnerID else {
                if loadedOwnerID == expectedOwnerID {
                    resetForAccountChange()
                    loading = false
                    failed = true
                    message = .accountChanged
                }
                return
            }
            guard confirmed == selected else {
                throw AppearancePreferenceError.unconfirmed
            }
            saved = confirmed
            changedBeforeLoad = false
            onApplied(confirmed)
            message = .saved
        } catch {
            let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            guard loadedOwnerID == expectedOwnerID,
                  AppearancePreferenceOwnerContext.mayApply(
                    expectedOwnerID: expectedOwnerID,
                    activeOwnerID: activeOwnerID
                  ) else {
                if loadedOwnerID == expectedOwnerID {
                    resetForAccountChange()
                    loading = false
                    failed = true
                    message = .accountChanged
                }
                return
            }
            message = .failed
        }
    }
}

private extension CosignAppearance {
    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .system: "System"
        }
    }
}

import SwiftUI
import UIKit

private func notificationPreferencesActiveOwnerID() -> UUID? {
    guard let client = try? CosignBackend.client else { return nil }
    return client.auth.currentSession?.user.id
}

enum NotificationPreferencesRefreshFailureDisposition: Equatable {
    case keepCurrentOwnerAndShowRetry
    case clearPreviousOwner
    case ignoreStaleFailure

    static func resolve(
        expectedOwnerID: UUID,
        displayedOwnerID: UUID?,
        activeSessionOwnerID: UUID?
    ) -> Self {
        guard displayedOwnerID == expectedOwnerID else { return .ignoreStaleFailure }
        guard activeSessionOwnerID == expectedOwnerID else { return .clearPreviousOwner }
        return .keepCurrentOwnerAndShowRetry
    }
}

enum NotificationPreferencesPushPermissionRequestPolicy {
    static func mayBeginRequest(isInProgress: Bool) -> Bool {
        !isInProgress
    }

    static func mayApplyResult(
        expectedOwnerID: UUID,
        displayedOwnerID: UUID?,
        activeSessionOwnerID: UUID?
    ) -> Bool {
        expectedOwnerID == displayedOwnerID && expectedOwnerID == activeSessionOwnerID
    }
}

enum NotificationPreferencesLoadRequestPolicy {
    static func accepts(
        requestGeneration: Int,
        currentGeneration: Int,
        requestOwnerID: UUID,
        currentOwnerID: UUID?
    ) -> Bool {
        requestGeneration == currentGeneration && requestOwnerID == currentOwnerID
    }
}

enum NotificationPreferencesOperationRequestPolicy {
    static func mayFinish(requestID: UUID, activeRequestID: UUID?) -> Bool {
        activeRequestID == requestID
    }
}

private enum NotificationPreferencesFeedback: Equatable {
    case saved
    case updatedElsewhere
    case accountChanged
    case reloadBeforeSaving
    case saveUnconfirmed
    case saveNotStarted
    case combinedSaveUnavailable
    case pushPermissionDenied

    var text: String {
        switch self {
        case .saved:
            "Preferences saved."
        case .updatedElsewhere:
            "Updated elsewhere. Latest choices loaded."
        case .accountChanged:
            "Account changed. Latest choices loaded."
        case .reloadBeforeSaving:
            "Latest choices couldn’t be loaded. Reload before saving."
        case .saveUnconfirmed:
            "Save status is unknown. Retry this save or reload."
        case .saveNotStarted:
            "Cosign couldn’t start this save. Reload saved choices and try again."
        case .combinedSaveUnavailable:
            "This server saves email separately. Save email changes or push and category changes one at a time."
        case .pushPermissionDenied:
            "Allow Cosign notifications in iOS Settings to enable push alerts."
        }
    }

    var isError: Bool {
        self == .reloadBeforeSaving || self == .saveUnconfirmed || self == .saveNotStarted
            || self == .combinedSaveUnavailable || self == .pushPermissionDenied
    }
}

struct NotificationPreferencesView: View {
    let role: CosignNotificationRole

    private struct CategoryDefinition: Identifiable {
        let key: String
        let title: String
        var id: String { key }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.scenePhase) private var scenePhase
    @State private var saved: NotificationPreferenceSnapshot?
    @State private var combinedSaveAvailable = false
    @State private var loadedOwnerID: UUID?
    @State private var pushEnabled = false
    @State private var emailEnabled = false
    @State private var categories: [String: Bool] = [:]
    @State private var attempt: NotificationPreferenceSaveAttempt?
    @State private var loadGeneration = 0
    @State private var activeRefreshID: UUID?
    @State private var activeSaveID: UUID?
    @State private var activePermissionRequestID: UUID?
    @State private var loading = true
    @State private var refreshing = false
    @State private var failed = false
    @State private var saving = false
    @State private var permissionRequestInProgress = false
    @State private var feedback: NotificationPreferencesFeedback?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var actionFill: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var actionForeground: Color { dark ? CosignTheme.darkCanvas : .white }
    private var successInk: Color { dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk }
    private var errorInk: Color { dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk }
    private var cardBorder: Color { dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder }
    private var roleName: String { role == .creator ? "Creator" : "Brand" }
    private var disabled: Bool {
        loading || refreshing || saving || permissionRequestInProgress || attempt != nil || failed
    }
    private var stacksStatusRows: Bool {
        horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize
    }

    private var categoryDefinitions: [CategoryDefinition] {
        switch role {
        case .creator:
            return [
                CategoryDefinition(key: "campaigns", title: "Campaigns"),
                CategoryDefinition(key: "deals", title: "Deals"),
                CategoryDefinition(key: "payments", title: "Payments"),
                CategoryDefinition(key: "community", title: "Community"),
                CategoryDefinition(key: "progression", title: "Progression"),
                CategoryDefinition(key: "support", title: "Support")
            ]
        case .brand:
            return [
                CategoryDefinition(key: "campaigns", title: "Campaigns"),
                CategoryDefinition(key: "deals", title: "Deals"),
                CategoryDefinition(key: "payments", title: "Payments"),
                CategoryDefinition(key: "support", title: "Support")
            ]
        }
    }

    private var hasChanges: Bool {
        guard let saved else { return false }
        return hasPushChanges || emailEnabled != saved.email_enabled
    }

    private var hasPushChanges: Bool {
        guard let saved else { return false }
        return pushEnabled != saved.push_enabled || categoryDefinitions.contains {
            categories[$0.key] != saved.category_preferences[$0.key]
        }
    }

    private var saveButtonTitle: String {
        if saving { return "Saving…" }
        if attempt != nil { return "Retry save" }
        return hasChanges ? "Save preferences" : "No changes"
    }

    private var saveButtonEnabled: Bool {
        !saving && !refreshing && !loading &&
            !(attempt == nil && (failed || !hasChanges))
    }

    private var saveButtonHint: String {
        if saving { return "Saving your notification preferences." }
        if attempt != nil { return "Retries the same save request." }
        if hasChanges { return "Saves notification preferences for this workspace role." }
        return saved?.version == 0
            ? "You’re using the default notification preferences."
            : "Your notification preferences are saved."
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("\(roleName) preferences")
                        .font(.title2.weight(.bold)).tracking(-0.35)
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)

                    pushStatus
                    if loading {
                        ProgressView("Loading preferences…")
                            .tint(accent)
                            .frame(maxWidth: .infinity, minHeight: 100)
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.updatesFrequently)
                    } else if failed && saved == nil {
                        unavailableCard
                    } else if saved != nil {
                        settingsCards
                        if let feedback {
                            feedbackPanel(feedback)
                        }
                        Button(saveButtonTitle) {
                            Task { await save() }
                        }
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(saveButtonEnabled ? actionForeground : muted)
                        .background(
                            saveButtonEnabled
                                ? actionFill
                                : (dark ? CosignTheme.darkSoftSurface : CosignTheme.softSurface),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(
                                saveButtonEnabled ? Color.clear : cardBorder,
                                lineWidth: 1
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!saveButtonEnabled)
                        .padding(.top, 4)
                        .accessibilityIdentifier("notification-preferences-save")
                        .accessibilityHint(saveButtonHint)
                        .accessibilityAddTraits(.updatesFrequently)
                        if attempt != nil || failed {
                            Button("Reload saved choices") {
                                let discardedAttempt = attempt
                                Task { await load(discarding: discardedAttempt) }
                            }
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(accent)
                                .disabled(saving || refreshing)
                                .accessibilityHint("Discards unsaved edits and reloads the latest saved preferences.")
                                .accessibilityIdentifier("notification-preferences-reload")
                        }
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
            .refreshable { await refreshSavedChoices() }
        }
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await refreshSavedChoices() }
        }
    }

    private var pushStatus: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Delivery status")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)

            deliveryStatusRow(
                title: "In-app notifications",
                status: "Available",
                detail: "Campaign and deal updates appear here.",
                statusColor: successInk,
                symbol: "bell.fill"
            )

            Divider().overlay(cardBorder.opacity(0.7))

            deliveryStatusRow(
                title: "Email updates",
                status: "Not active",
                detail: "Email alerts aren’t being delivered yet. Your saved choice will apply once delivery is available.",
                statusColor: dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk,
                symbol: "envelope.badge"
            )

            Divider().overlay(cardBorder.opacity(0.7))

            deliveryStatusRow(
                title: "Push alerts",
                status: "Not active",
                detail: "Push alerts won’t arrive until Cosign’s delivery service is enabled. iOS permission alone doesn’t send them.",
                statusColor: dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk,
                symbol: "bell.slash.fill"
            )
        }
        .padding(16)
        .background(glassPanel(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private func deliveryStatusRow(
        title: String,
        status: String,
        detail: String,
        statusColor: Color,
        symbol: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if stacksStatusRows {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 9) {
                        channelSymbol(symbol, color: statusColor)
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                    }
                    statusBadge(status, color: statusColor)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 9) {
                        channelSymbol(symbol, color: statusColor)
                        Text(title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        statusBadge(status, color: statusColor)
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 9) {
                            channelSymbol(symbol, color: statusColor)
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                        }
                        statusBadge(status, color: statusColor)
                    }
                }
            }
            Text(detail)
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func channelSymbol(_ symbol: String, color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .semibold))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(color)
            .frame(width: 30, height: 30)
            .background(color.opacity(dark ? 0.18 : 0.11),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }

    private func statusBadge(_ title: String, color: Color) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(color.opacity(dark ? 0.16 : 0.09), in: Capsule())
    }

    private func feedbackPanel(_ feedback: NotificationPreferencesFeedback) -> some View {
        let tint = feedback.isError ? errorInk : feedback == .saved ? successInk : accent
        let symbol: String = switch feedback {
        case .saved: "checkmark.circle.fill"
        case .updatedElsewhere: "arrow.triangle.2.circlepath.circle.fill"
        case .accountChanged: "person.crop.circle.badge.checkmark"
        case .reloadBeforeSaving, .saveUnconfirmed, .saveNotStarted, .combinedSaveUnavailable:
            "exclamationmark.circle.fill"
        case .pushPermissionDenied: "bell.slash.fill"
        }
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: symbol)
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
                Text(feedback.text)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if feedback == .pushPermissionDenied {
                Button {
                    openSystemNotificationSettings()
                } label: {
                    Label("Open iOS Settings", systemImage: "arrow.up.right.square")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(accent)
                .buttonStyle(.plain)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityIdentifier("notification-preferences-open-ios-settings")
                .accessibilityHint("Opens Cosign’s notification permission settings in iOS.")
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(dark ? 0.14 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: feedback == .pushPermissionDenied ? .contain : .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor private func openSystemNotificationSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    private var settingsCards: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Choose your alerts")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)

            Toggle(isOn: $emailEnabled) {
                Text("Email updates")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ink)
            }
            .tint(accent)
            .disabled(disabled)
            .accessibilityLabel("Email updates")
            .accessibilityHint("Saves your choice for when email alerts become available. No email alerts are being sent yet.")

            Divider().overlay(cardBorder)

            Toggle(isOn: Binding(
                get: { pushEnabled },
                set: { value in Task { await setPushEnabled(value) } }
            )) {
                Text("Push alerts")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ink)
            }
            .tint(accent)
            .disabled(disabled || (!pushEnabled && !CosignBackend.pushRegistrationEnabled))
            .accessibilityLabel("Push alerts")
            .accessibilityHint(CosignBackend.pushRegistrationEnabled
                ? "Saves your choice. Push alerts also require iOS permission and Cosign push delivery."
                : "Push alerts are unavailable in this build. You can turn off an existing preference.")

            Divider().overlay(cardBorder)

            Text("Alert categories")
                .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                .padding(.bottom, 5)
            Text("Categories apply to email and push alerts when each delivery channel is available.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(categoryDefinitions) { item in
                Toggle(item.title, isOn: categoryBinding(item.key))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .tint(accent)
                    .disabled(disabled)
                    .padding(.vertical, 7)
                    .accessibilityIdentifier("notification-preferences-category-\(item.key)")
                    .accessibilityHint("Controls \(item.title.lowercased()) alerts for email and push when those channels are available.")
                }
        }
        .padding(16)
        .background(glassPanel(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    private var unavailableCard: some View {
        VStack(spacing: 13) {
            Text("Couldn’t load notification preferences.")
                .font(.subheadline.weight(.medium)).foregroundStyle(muted).multilineTextAlignment(.center)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent)
                .tint(actionFill)
                .foregroundStyle(actionForeground)
                .frame(minHeight: 44)
                .accessibilityHint("Reloads your notification preferences.")
        }
        .frame(maxWidth: .infinity, minHeight: 125)
        .padding(16)
        .background(glassPanel(RoundedRectangle(cornerRadius: 22, style: .continuous)))
    }

    @ViewBuilder private func glassPanel<Shape: InsettableShape>(_ shape: Shape) -> some View {
        if dark {
            shape.fill(CosignTheme.darkSurface)
                .overlay { shape.fill(CosignTheme.darkAppearanceAccent.opacity(0.08)) }
                .overlay { shape.strokeBorder(cardBorder, lineWidth: 1) }
                .shadow(color: accent.opacity(0.13), radius: 17, x: 0, y: 7)
        } else {
            shape.fill(CosignTheme.contentGlassWash)
                .overlay { shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1) }
        }
    }

    private func categoryBinding(_ key: String) -> Binding<Bool> {
        Binding(
            get: { categories[key] ?? false },
            set: { categories[key] = $0 }
        )
    }

    @MainActor private func load(discarding discardedAttempt: NotificationPreferenceSaveAttempt? = nil) async {
        guard !saving else { return }
        loadGeneration += 1
        let requestGeneration = loadGeneration
        loading = true
        failed = false
        feedback = nil

        let requestOwnerID = notificationPreferencesActiveOwnerID()
        guard requestGeneration == loadGeneration else { return }
        do {
            guard let requestOwnerID else { throw NotificationPreferenceError.unconfirmed }
            let (value, supportsCombinedSave) = try await NotificationPreferencesService.load(
                role: role, expectedUserID: requestOwnerID
            )
            guard !Task.isCancelled, requestGeneration == loadGeneration else { return }
            let currentOwnerID = notificationPreferencesActiveOwnerID()
            guard NotificationPreferencesLoadRequestPolicy.accepts(
                requestGeneration: requestGeneration,
                currentGeneration: loadGeneration,
                requestOwnerID: requestOwnerID,
                currentOwnerID: currentOwnerID
            ) else {
                guard requestGeneration == loadGeneration else { return }
                clearLoadedPreferences()
                loading = false
                failed = true
                feedback = .reloadBeforeSaving
                return
            }
            let store = try NotificationPreferenceSaveAttemptStore.current()
            if let discardedAttempt, discardedAttempt.ownerID == requestOwnerID, discardedAttempt.role == role.rawValue {
                try store.clear(discardedAttempt)
            }
            let pending = try store.load(ownerID: requestOwnerID, role: role.rawValue)
            loadedOwnerID = requestOwnerID
            applySavedChoices(value, combinedAvailable: supportsCombinedSave)
            attempt = pending
            if let pending {
                if value.version <= pending.expectedVersion {
                    pushEnabled = pending.pushEnabled
                    emailEnabled = pending.emailEnabled
                    categories = pending.categories
                }
                feedback = .saveUnconfirmed
            }
            loading = false
        } catch {
            guard !Task.isCancelled, requestGeneration == loadGeneration else { return }
            if let loadedOwnerID,
               notificationPreferencesActiveOwnerID() != loadedOwnerID {
                guard requestGeneration == loadGeneration else { return }
                clearLoadedPreferences()
            }
            failed = true
            feedback = .reloadBeforeSaving
            loading = false
        }
    }

    /// Refreshes server-owned preferences on foreground return and pull-to-refresh.
    /// If the user has edits in progress, keep those edits and advance only the
    /// server version they will save against.
    @MainActor private func refreshSavedChoices() async {
        guard !loading, !refreshing, !saving, attempt == nil,
              let loadedOwnerID, let previousSaved = saved else { return }

        let hadLocalChanges = hasChanges
        let localPushEnabled = pushEnabled
        let localEmailEnabled = emailEnabled
        let localCategories = categories
        let requestID = UUID()
        activeRefreshID = requestID
        refreshing = true
        defer {
            if NotificationPreferencesOperationRequestPolicy.mayFinish(
                requestID: requestID, activeRequestID: activeRefreshID
            ) {
                activeRefreshID = nil
                refreshing = false
            }
        }

        do {
            guard let requestOwnerID = notificationPreferencesActiveOwnerID() else {
                throw NotificationPreferenceError.unconfirmed
            }
            guard !Task.isCancelled, activeRefreshID == requestID else { return }
            guard requestOwnerID == loadedOwnerID else {
                guard self.loadedOwnerID == loadedOwnerID else { return }
                clearLoadedPreferences()
                await load()
                if self.loadedOwnerID == requestOwnerID { feedback = .accountChanged }
                return
            }

            let (latest, supportsCombinedSave) = try await NotificationPreferencesService.load(
                role: role, expectedUserID: requestOwnerID
            )
            guard !Task.isCancelled, activeRefreshID == requestID else { return }
            let currentOwnerID = notificationPreferencesActiveOwnerID()
            guard self.loadedOwnerID == requestOwnerID else {
                // The auth watcher may already have loaded a different
                // account. A late refresh from the previous account must not
                // clear or annotate that newer private state.
                return
            }
            guard currentOwnerID == requestOwnerID else {
                clearLoadedPreferences()
                loading = false
                failed = true
                feedback = .reloadBeforeSaving
                return
            }

            saved = latest
            combinedSaveAvailable = supportsCombinedSave
            failed = false
            if hadLocalChanges {
                pushEnabled = localPushEnabled == previousSaved.push_enabled ? latest.push_enabled : localPushEnabled
                emailEnabled = localEmailEnabled == previousSaved.email_enabled ? latest.email_enabled : localEmailEnabled
                categories = latest.category_preferences
                for (key, value) in localCategories where value != previousSaved.category_preferences[key] {
                    categories[key] = value
                }
            } else {
                pushEnabled = latest.push_enabled
                emailEnabled = latest.email_enabled
                categories = latest.category_preferences
            }
            feedback = latest.version == previousSaved.version ? nil : .updatedElsewhere
        } catch {
            guard !Task.isCancelled, activeRefreshID == requestID else { return }
            let activeSessionOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            switch NotificationPreferencesRefreshFailureDisposition.resolve(
                expectedOwnerID: loadedOwnerID,
                displayedOwnerID: self.loadedOwnerID,
                activeSessionOwnerID: activeSessionOwnerID
            ) {
            case .keepCurrentOwnerAndShowRetry:
                failed = true
                feedback = .reloadBeforeSaving
            case .clearPreviousOwner:
                clearLoadedPreferences()
                loading = false
                failed = true
                feedback = .reloadBeforeSaving
            case .ignoreStaleFailure:
                // Auth-change handling already owns the screen's newer state.
                break
            }
        }
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != loadedOwnerID else { continue }

            // Invalidate an outstanding read before clearing this account's
            // state. Its delayed response must not overwrite the next load.
            loadGeneration += 1
            clearLoadedPreferences()
            if nextOwnerID == nil {
                loading = false
                failed = true
                feedback = .reloadBeforeSaving
            } else {
                await load()
                if loadedOwnerID == nextOwnerID { feedback = .accountChanged }
            }
        }
    }

    @MainActor private func clearLoadedPreferences() {
        loadedOwnerID = nil
        saved = nil
        combinedSaveAvailable = false
        pushEnabled = false
        emailEnabled = false
        categories = [:]
        attempt = nil
        activeRefreshID = nil
        refreshing = false
        activeSaveID = nil
        saving = false
    }

    @MainActor private func applySavedChoices(_ snapshot: NotificationPreferenceSnapshot, combinedAvailable: Bool) {
        saved = snapshot
        combinedSaveAvailable = combinedAvailable
        pushEnabled = snapshot.push_enabled
        emailEnabled = snapshot.email_enabled
        categories = snapshot.category_preferences
        failed = false
        feedback = nil
    }

    @MainActor private func save() async {
        guard let current = saved, !saving, !loading, !refreshing else { return }
        guard let ownerID = notificationPreferencesActiveOwnerID() else {
            feedback = .saveUnconfirmed
            return
        }
        guard loadedOwnerID == ownerID else {
            clearLoadedPreferences()
            await load()
            if loadedOwnerID == ownerID { feedback = .accountChanged }
            return
        }
        let next: NotificationPreferenceSaveAttempt
        if let attempt {
            guard attempt.ownerID == ownerID else {
                clearLoadedPreferences()
                await load()
                if loadedOwnerID == ownerID { feedback = .accountChanged }
                return
            }
            next = attempt
        } else {
            guard hasChanges,
                  Set(categories.keys) == NotificationPreferencesService.categoryKeys(for: role) else {
                return
            }
            guard let mode = NotificationPreferenceSaveMode.select(
                combinedAvailable: combinedSaveAvailable, pushChanged: hasPushChanges,
                emailChanged: emailEnabled != current.email_enabled
            ) else {
                feedback = .combinedSaveUnavailable
                return
            }
            next = NotificationPreferenceSaveAttempt(
                ownerID: ownerID, role: role.rawValue, requestID: UUID(), mode: mode,
                expectedVersion: current.version,
                pushEnabled: pushEnabled, emailEnabled: emailEnabled, categories: categories
            )
        }
        let store: NotificationPreferenceSaveAttemptStore
        do {
            store = try NotificationPreferenceSaveAttemptStore.current()
            try store.save(next)
        } catch {
            failed = true
            feedback = .saveNotStarted
            return
        }
        attempt = next
        let executionID = UUID()
        activeSaveID = executionID
        saving = true
        feedback = nil
        defer {
            if NotificationPreferencesOperationRequestPolicy.mayFinish(
                requestID: executionID, activeRequestID: activeSaveID
            ) {
                activeSaveID = nil
                saving = false
            }
        }
        do {
            let confirmed = try await NotificationPreferencesService.save(next, role: role)
            guard notificationPreferencesActiveOwnerID() == ownerID,
                  loadedOwnerID == ownerID,
                  activeSaveID == executionID else { return }
            try store.clear(next)
            attempt = nil
            applySavedChoices(confirmed.snapshot, combinedAvailable: confirmed.combinedAvailable)
            feedback = confirmed.superseded ? .updatedElsewhere : .saved
            if next.mode != .legacyEmail { await NativePushRegistrationCoordinator.shared.reconcile() }
        } catch {
            guard activeSaveID == executionID,
                  notificationPreferencesActiveOwnerID() == ownerID,
                  loadedOwnerID == ownerID else { return }
            if NotificationPreferencesService.isStale(error) {
                do {
                    let (latest, supportsCombinedSave) = try await NotificationPreferencesService.load(
                        role: role, expectedUserID: ownerID
                    )
                    guard activeSaveID == executionID,
                          notificationPreferencesActiveOwnerID() == ownerID,
                          loadedOwnerID == ownerID else { return }
                    try store.clear(next)
                    attempt = nil
                    applySavedChoices(latest, combinedAvailable: supportsCombinedSave)
                    feedback = .updatedElsewhere
                } catch {
                    guard activeSaveID == executionID,
                          notificationPreferencesActiveOwnerID() == ownerID,
                          loadedOwnerID == ownerID else { return }
                    failed = true
                    feedback = .saveUnconfirmed
                }
            } else {
                feedback = .saveUnconfirmed
            }
        }
    }

    @MainActor private func setPushEnabled(_ enabled: Bool) async {
        guard !disabled,
              NotificationPreferencesPushPermissionRequestPolicy.mayBeginRequest(
                isInProgress: permissionRequestInProgress
              ) else { return }
        feedback = nil
        guard enabled else {
            pushEnabled = false
            return
        }

        guard CosignBackend.pushRegistrationEnabled, let expectedOwnerID = loadedOwnerID, saved != nil else { return }
        let startingOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
        guard NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
            expectedOwnerID: expectedOwnerID,
            displayedOwnerID: loadedOwnerID,
            activeSessionOwnerID: startingOwnerID
        ) else {
            // The account may have changed immediately before this tap. Avoid
            // carrying the permission request into another account's settings.
            if self.loadedOwnerID == expectedOwnerID {
                clearLoadedPreferences()
                await load()
            }
            return
        }

        permissionRequestInProgress = true
        let requestID = UUID()
        activePermissionRequestID = requestID
        defer {
            if NotificationPreferencesOperationRequestPolicy.mayFinish(
                requestID: requestID, activeRequestID: activePermissionRequestID
            ) {
                activePermissionRequestID = nil
                permissionRequestInProgress = false
            }
        }
        let permission = await NativePushRegistrationCoordinator.shared.requestPermissionFromUserAction()
        let activeOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
        guard !Task.isCancelled,
              NotificationPreferencesPushPermissionRequestPolicy.mayApplyResult(
                expectedOwnerID: expectedOwnerID,
                displayedOwnerID: loadedOwnerID,
                activeSessionOwnerID: activeOwnerID
              ) else {
            // A different account may already own the screen. Only invalidate
            // and reload if the state still belongs to the account that began
            // this request; never clear a newer account's settings.
            if loadedOwnerID == expectedOwnerID {
                clearLoadedPreferences()
                await load()
                if let activeOwnerID, self.loadedOwnerID == activeOwnerID {
                    feedback = .accountChanged
                }
            }
            return
        }
        guard permission == .allowed || permission == .provisional || permission == .temporary else {
            pushEnabled = false
            feedback = .pushPermissionDenied
            return
        }
        pushEnabled = true
    }
}

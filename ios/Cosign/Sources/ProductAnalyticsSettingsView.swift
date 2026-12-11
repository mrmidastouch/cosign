import SwiftUI
import Supabase

private struct ProductAnalyticsSaveButtonStyle: ButtonStyle {
    let isSaved: Bool
    let isDark: Bool

    func makeBody(configuration: Configuration) -> some View {
        let fill = isSaved
            ? (isDark ? CosignTheme.darkSurface : CosignTheme.softSurface)
            : (isDark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple)
        let foreground = isSaved
            ? (isDark ? CosignTheme.darkInk : CosignTheme.ink)
            : (isDark ? CosignTheme.darkCanvas : Color.white)

        configuration.label
            .font(.subheadline.weight(.bold))
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(fill, in: Capsule())
            .overlay {
                if isSaved {
                    Capsule().strokeBorder(CosignTheme.controlBorder(isDark: isDark), lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

private struct ProductAnalyticsSaveAttempt: Equatable {
    let actorID: UUID
    let enabled: Bool
    let expectedVersion: Int
    let requestID: UUID
}

struct ProductAnalyticsSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var saved: ProductAnalyticsPreferenceSnapshot?
    @State private var enabled = false
    @State private var loading = true
    @State private var loadingFailed = false
    @State private var saving = false
    @State private var attempt: ProductAnalyticsSaveAttempt?
    @State private var message: String?
    @State private var loadedOwnerID: UUID?
    @State private var loadGeneration = 0
    @State private var realtimeRefreshGeneration = 0
    @State private var realtimeConnectionGeneration = 0
    @State private var pendingPreferenceRefreshOwnerID: UUID?

    private var preferenceRefreshTaskKey: String {
        "\(scenePhase == .active ? "active" : "inactive")-\(loadedOwnerID?.uuidString ?? "signed-out")"
    }

    private var preferenceRealtimeTaskKey: String {
        "\(preferenceRefreshTaskKey)-\(realtimeConnectionGeneration)"
    }

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var border: Color { dark ? CosignTheme.darkBorder : CosignTheme.softBorder }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if loading {
                        ProgressView("Loading privacy preference…")
                            .tint(accent)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                    } else if loadingFailed {
                        informationCard(
                            title: "Usage analytics is unavailable.",
                            detail: "Your preference could not be confirmed. No usage events are sent unless the saved opt-in is verified."
                        )
                        Button("Reload preference") { Task { await reload() } }
                            .buttonStyle(.borderedProminent).tint(accent)
                            .frame(minHeight: 48)
                    } else if let saved {
                        if !CosignBackend.productAnalyticsCollectionEnabled {
                            Text("Usage collection is paused in this iOS build.")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        informationCard(
                            title: "Limited workspace activity",
                            detail: "If you opt in, Cosign records workspace areas viewed and a small set of completed actions, along with your account role and a temporary app-session ID. Staff only see grouped results from at least five accounts."
                        )
                        informationCard(
                            title: "Private by design",
                            detail: "Messages, campaign and deal IDs, payment details, sign-in credentials, raw URLs, and social performance metrics are never part of this analytics feed. Turning it off removes events stored for your account."
                        )
                        Toggle(isOn: $enabled) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Allow usage analytics")
                                    .font(.headline).foregroundStyle(ink)
                                Text(preferenceStatusText(saved: saved))
                                    .font(.footnote).foregroundStyle(muted)
                            }
                        }
                        .tint(accent)
                        .padding(16)
                        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(border.opacity(0.8), lineWidth: 1))
                        .disabled(saving || attempt != nil)
                        .accessibilityIdentifier("product-analytics-consent")

                        if let message {
                            Text(message).font(.footnote.weight(.medium)).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        Button {
                            let next = attempt ?? ProductAnalyticsSaveAttempt(
                                actorID: saved.actorID,
                                enabled: enabled,
                                expectedVersion: saved.version,
                                requestID: UUID()
                            )
                            attempt = next
                            Task { await persist(next) }
                        } label: {
                            HStack(spacing: 8) {
                                if isSavedPreference {
                                    Image(systemName: "checkmark.circle.fill")
                                        .accessibilityHidden(true)
                                }
                                Text(saveTitle)
                            }
                        }
                        .buttonStyle(ProductAnalyticsSaveButtonStyle(isSaved: isSavedPreference, isDark: dark))
                        .disabled(saving || attempt == nil && enabled == saved.enabled)
                        .accessibilityLabel(saveTitle)
                        .accessibilityValue(isSavedPreference ? "Saved" : "")
                        .accessibilityHint(isSavedPreference
                            ? "Your usage analytics preference is already saved."
                            : "Saves your usage analytics choice.")
                        .accessibilityIdentifier("product-analytics-save")
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20).padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Usage analytics")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .task { await watchAuthChanges() }
        .task(id: preferenceRealtimeTaskKey) { await watchPreferenceChanges() }
        .task(id: preferenceRefreshTaskKey) { await refreshPreferenceWhileVisible() }
    }

    private var saveTitle: String {
        if saving { return "Saving…" }
        if attempt != nil { return "Retry same change" }
        return isSavedPreference ? "Preference saved" : "Save preference"
    }

    private var isSavedPreference: Bool {
        guard let saved else { return false }
        return !saving && attempt == nil && enabled == saved.enabled
    }

    private func preferenceStatusText(saved: ProductAnalyticsPreferenceSnapshot) -> String {
        if attempt != nil {
            return "Change not confirmed · retry the same request"
        }
        if enabled != saved.enabled {
            return "Unsaved change · save to apply"
        }
        return saved.enabled ? "On · you can turn this off at any time" : "Off by default"
    }

    private func informationCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(border.opacity(0.8), lineWidth: 1))
    }

    @MainActor
    private func reload() async {
        loadGeneration += 1
        let requestGeneration = loadGeneration
        loading = true
        loadingFailed = false
        saving = false
        pendingPreferenceRefreshOwnerID = nil
        message = nil
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            let requestOwnerID = session.user.id
            guard requestGeneration == loadGeneration else { return }
            let preference = try await ProductAnalyticsService.loadPreference(
                expectedActorID: requestOwnerID
            )
            guard !Task.isCancelled, requestGeneration == loadGeneration else { return }
            let activeOwnerID = authClient.auth.currentSession?.user.id
            guard activeOwnerID == requestOwnerID, preference.actorID == requestOwnerID else {
                clearLoadedPreference()
                loadingFailed = true
                loading = false
                return
            }
            let pendingAttempt = attempt?.actorID == requestOwnerID ? attempt : nil
            loadedOwnerID = requestOwnerID
            saved = preference
            enabled = pendingAttempt?.enabled ?? preference.enabled
            attempt = pendingAttempt
        } catch {
            guard !Task.isCancelled, requestGeneration == loadGeneration else { return }
            let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id
            if loadedOwnerID != activeOwnerID { clearLoadedPreference() }
            loadingFailed = true
        }
        guard requestGeneration == loadGeneration else { return }
        loading = false
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let nextOwnerID = session?.user.id
            guard nextOwnerID != loadedOwnerID else { continue }

            loadGeneration += 1
            clearLoadedPreference()
            if nextOwnerID == nil {
                loading = false
                loadingFailed = true
            } else {
                await reload()
            }
        }
    }

    @MainActor
    private func refreshPreferenceWhileVisible() async {
        guard scenePhase == .active, let ownerID = loadedOwnerID else { return }
        while !Task.isCancelled, scenePhase == .active, loadedOwnerID == ownerID {
            do {
                try await Task.sleep(nanoseconds: 60_000_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled, scenePhase == .active,
                  loadedOwnerID == ownerID else { return }
            await refreshPreferenceFromServer(ownerID: ownerID)
        }
    }

    @MainActor
    private func watchPreferenceChanges() async {
        guard scenePhase == .active, let ownerID = loadedOwnerID else { return }
        do {
            let client = try CosignBackend.client
            guard await isCurrentPreferenceOwner(ownerID) else { return }
            let channel = client.channel(
                ProductAnalyticsRealtimeContract.topic(for: ownerID)
            ) { config in
                config.isPrivate = true
            }
            let updates = channel.broadcastStream(
                event: ProductAnalyticsRealtimeContract.event
            )
            let reconnects = channel.statusChange
            let reconnectTask = Task { @MainActor in
                var hasSubscribed = false
                for await status in reconnects {
                    guard !Task.isCancelled, scenePhase == .active,
                          loadedOwnerID == ownerID,
                          await isCurrentPreferenceOwner(ownerID) else { break }
                    if case .subscribed = status {
                        if hasSubscribed {
                            await refreshPreferenceFromServer(ownerID: ownerID)
                        } else {
                            hasSubscribed = true
                        }
                        continue
                    }

                    guard case .unsubscribed = status, hasSubscribed else { continue }
                    do {
                        try await Task.sleep(
                            nanoseconds: ProductAnalyticsPreferenceRefreshPolicy
                                .realtimeReconnectGraceNanoseconds
                        )
                    } catch {
                        return
                    }
                    let stillUnsubscribed: Bool
                    if case .unsubscribed = channel.status {
                        stillUnsubscribed = true
                    } else {
                        stillUnsubscribed = false
                    }
                    guard ProductAnalyticsPreferenceRefreshPolicy.shouldReplaceUnsubscribedChannel(
                        hasSubscribed: hasSubscribed,
                        isStillUnsubscribed: stillUnsubscribed,
                        isSceneActive: scenePhase == .active,
                        isCancelled: Task.isCancelled
                    ), loadedOwnerID == ownerID,
                       await isCurrentPreferenceOwner(ownerID) else { continue }

                    await refreshPreferenceFromServer(ownerID: ownerID)
                    await client.removeChannel(channel)
                    realtimeConnectionGeneration += 1
                    return
                }
            }

            do {
                try await channel.subscribeWithError()
                guard !Task.isCancelled, scenePhase == .active,
                      loadedOwnerID == ownerID,
                      await isCurrentPreferenceOwner(ownerID) else {
                    reconnectTask.cancel()
                    await client.removeChannel(channel)
                    return
                }

                // Reconcile once after joining so an opt-out that happened
                // between the initial read and subscription is not missed.
                await refreshPreferenceFromServer(ownerID: ownerID)
                for await _ in updates {
                    guard !Task.isCancelled, scenePhase == .active,
                          loadedOwnerID == ownerID,
                          await isCurrentPreferenceOwner(ownerID) else { break }
                    await refreshPreferenceFromServer(ownerID: ownerID)
                }
            } catch {
                // The bounded preference cache and visible-screen refresh
                // remain active if Realtime is unavailable.
            }
            reconnectTask.cancel()
            await client.removeChannel(channel)
        } catch {
            // The bounded preference cache and visible-screen refresh remain
            // active if Realtime is unavailable.
        }
    }

    @MainActor
    private func refreshPreferenceFromServer(ownerID: UUID) async {
        guard loadedOwnerID == ownerID, saved?.actorID == ownerID else { return }
        guard !saving else {
            pendingPreferenceRefreshOwnerID = ownerID
            return
        }
        realtimeRefreshGeneration += 1
        let requestGeneration = realtimeRefreshGeneration
        let viewGeneration = loadGeneration
        ProductAnalyticsService.invalidatePreference(actorID: ownerID)
        do {
            let latest = try await ProductAnalyticsService.loadPreference(
                expectedActorID: ownerID
            )
            guard !Task.isCancelled,
                  requestGeneration == realtimeRefreshGeneration,
                  viewGeneration == loadGeneration,
                  loadedOwnerID == ownerID,
                  ProductAnalyticsService.currentAuthenticatedActorID == ownerID,
                  latest.actorID == ownerID,
                  let previous = saved,
                  latest.version > previous.version else { return }
            let hasPendingAttempt = attempt != nil
            let retainedDraft = ProductAnalyticsPreferenceRefreshPolicy.localDraft(
                currentValue: enabled,
                savedValue: previous.enabled,
                remoteValue: latest.enabled,
                hasPendingAttempt: hasPendingAttempt
            )
            saved = latest
            enabled = retainedDraft
            if hasPendingAttempt {
                message = "The saved preference changed elsewhere. Retry the same request to check whether your change was saved."
            } else if retainedDraft != latest.enabled {
                message = "The saved preference changed elsewhere. Your unsaved choice remains; save to apply it."
            } else {
                message = "Your usage analytics preference changed elsewhere. The latest setting is shown."
            }
        } catch {
            // Keep the last confirmed preference visible. The server still
            // enforces opt-out on every event write.
        }
    }

    @MainActor
    private func isCurrentPreferenceOwner(_ ownerID: UUID) async -> Bool {
        guard let activeOwnerID = try? CosignBackend.client.auth.currentSession?.user.id else {
            return false
        }
        return activeOwnerID == ownerID && loadedOwnerID == ownerID
    }

    @MainActor
    private func clearLoadedPreference() {
        loadedOwnerID = nil
        saved = nil
        enabled = false
        attempt = nil
        saving = false
        pendingPreferenceRefreshOwnerID = nil
        message = nil
    }

    @MainActor
    private func persist(_ value: ProductAnalyticsSaveAttempt) async {
        guard !saving, attempt == value, loadedOwnerID == value.actorID,
              saved?.actorID == value.actorID else { return }
        let requestGeneration = loadGeneration
        realtimeRefreshGeneration += 1
        saving = true
        defer {
            if requestGeneration == loadGeneration, loadedOwnerID == value.actorID {
                saving = false
                let shouldRefresh = pendingPreferenceRefreshOwnerID == value.actorID
                pendingPreferenceRefreshOwnerID = nil
                if shouldRefresh {
                    Task { await refreshPreferenceFromServer(ownerID: value.actorID) }
                }
            }
        }
        message = nil
        do {
            let result = try await ProductAnalyticsService.savePreference(
                expectedActorID: value.actorID,
                enabled: value.enabled,
                expectedVersion: value.expectedVersion,
                requestID: value.requestID
            )
            guard !Task.isCancelled, requestGeneration == loadGeneration,
                  loadedOwnerID == value.actorID, attempt == value,
                  ProductAnalyticsService.currentAuthenticatedActorID == value.actorID else { return }
            let preference = result.currentPreference
            saved = preference
            enabled = preference.enabled
            attempt = nil
            if preference.version > result.receiptVersion {
                message = "Your earlier change was saved. The latest preference is shown."
            } else {
                message = preference.enabled
                    ? "Your account preference is on. You can turn it off here at any time."
                    : "Usage analytics is off, and events stored for your account were removed."
            }
        } catch {
            guard !Task.isCancelled, requestGeneration == loadGeneration,
                  loadedOwnerID == value.actorID, attempt == value else { return }
            if ProductAnalyticsService.currentAuthenticatedActorID != value.actorID
                || (error as? ProductAnalyticsError) == .accountChanged {
                clearLoadedPreference()
                await reload()
            } else if String(describing: error).contains("stale_product_analytics_preference") {
                attempt = nil
                pendingPreferenceRefreshOwnerID = value.actorID
                message = "This preference changed elsewhere. Your choice remains while the latest saved version loads."
            } else {
                attempt = value
                message = "Cosign couldn’t confirm this change. Retry the same request to check it."
            }
        }
    }
}

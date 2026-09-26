import SwiftUI

struct NotificationPreferencesView: View {
    let role: CosignNotificationRole

    private struct SaveAttempt: Equatable {
        let id: UUID
        let expectedVersion: Int
        let pushEnabled: Bool
        let categories: [String: Bool]
    }
    private struct CategoryDefinition: Identifiable {
        let key: String
        let title: String
        let description: String
        var id: String { key }
    }

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var saved: NotificationPreferenceSnapshot?
    @State private var pushEnabled = false
    @State private var categories: [String: Bool] = [:]
    @State private var attempt: SaveAttempt?
    @State private var loading = true
    @State private var failed = false
    @State private var saving = false
    @State private var message: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var roleName: String { role == .creator ? "Creator" : "Brand" }
    private var disabled: Bool { loading || saving || attempt != nil || failed }

    private var categoryDefinitions: [CategoryDefinition] {
        switch role {
        case .creator:
            return [
                CategoryDefinition(key: "campaigns", title: "Campaigns", description: "Brand outreach and application decisions"),
                CategoryDefinition(key: "deals", title: "Deals", description: "Contracts, messages, and deliverables"),
                CategoryDefinition(key: "payments", title: "Payments", description: "Funding, balances, and withdrawals"),
                CategoryDefinition(key: "community", title: "Community", description: "Friend and Circle activity"),
                CategoryDefinition(key: "progression", title: "Progression", description: "Rank and quest updates"),
                CategoryDefinition(key: "support", title: "Support", description: "Replies to your support tickets")
            ]
        case .brand:
            return [
                CategoryDefinition(key: "campaigns", title: "Campaigns", description: "Applicants and campaign deadlines"),
                CategoryDefinition(key: "deals", title: "Deals", description: "Contracts, messages, and deliverables"),
                CategoryDefinition(key: "payments", title: "Payments", description: "Funding and payment updates"),
                CategoryDefinition(key: "support", title: "Support", description: "Replies to your support tickets")
            ]
        }
    }

    private var hasChanges: Bool {
        guard let saved else { return false }
        return pushEnabled != saved.push_enabled || categoryDefinitions.contains {
            categories[$0.key] != saved.category_preferences[$0.key]
        }
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Button { dismiss() } label: {
                        Label("Back to notifications", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).foregroundStyle(CosignTheme.purple)

                    Text("\(roleName) settings")
                        .font(.caption.weight(.bold)).textCase(.uppercase)
                        .tracking(1.2).foregroundStyle(CosignTheme.purple)
                    Text("Notification preferences")
                        .font(.system(size: 31, weight: .bold)).tracking(-0.8)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Choose which optional push updates you would like for this workspace.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    noticeCard
                    if loading {
                        ProgressView("Loading your saved preferences…")
                            .frame(maxWidth: .infinity, minHeight: 130)
                    } else if failed && saved == nil {
                        unavailableCard
                    } else if saved != nil {
                        settingsCards
                        if let message {
                            Text(message)
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(message.contains("saved")
                                    ? Color(red: 0.20, green: 0.43, blue: 0.30) : .red)
                                .accessibilityAddTraits(.updatesFrequently)
                        }
                        Button(saving ? "Saving…" : attempt == nil
                               ? "Save preferences" : "Retry save") {
                            Task { await save() }
                        }
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .foregroundStyle(.white)
                        .background(CosignTheme.purple, in: Capsule())
                        .disabled(saving || loading || (attempt == nil && (failed || !hasChanges)))
                        .padding(.top, 4)
                        if attempt != nil {
                            Button("Reload latest settings") { Task { await load() } }
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(CosignTheme.purple)
                                .disabled(saving)
                        } else if failed {
                            Button("Reload latest settings") { Task { await load() } }
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .foregroundStyle(CosignTheme.purple)
                                .disabled(saving)
                        }
                    }
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 26).padding(.bottom, 44)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Notification preferences")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var noticeCard: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "info.circle.fill")
                .foregroundStyle(CosignTheme.purple).accessibilityHidden(true)
            Text("Push delivery is not connected yet. These settings save your choices for when it is available; they do not send a push today. In-app notifications remain available.")
                .font(.footnote).foregroundStyle(ink).fixedSize(horizontal: false, vertical: true)
        }
        .padding(15)
        .background(dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash,
                    in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
    }

    private var settingsCards: some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $pushEnabled) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Allow push notifications")
                            .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                        Text("Turn optional push updates on or off for \(roleName) activity.")
                            .font(.caption).foregroundStyle(muted)
                    }
                }
                .tint(CosignTheme.purple)
                .disabled(disabled)
                Text("Category choices apply only when push is enabled. They never hide in-app notifications.")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(18).background(surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
            ))

            VStack(alignment: .leading, spacing: 0) {
                Text("Push categories")
                    .font(.subheadline.weight(.bold)).foregroundStyle(ink)
                    .padding(.bottom, 5)
                ForEach(categoryDefinitions) { item in
                    if item.key != categoryDefinitions.first?.key {
                        Divider().overlay(dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash)
                    }
                    Toggle(isOn: categoryBinding(item.key)) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text(item.description).font(.caption).foregroundStyle(muted)
                        }
                    }
                    .tint(CosignTheme.purple)
                    .disabled(disabled)
                    .padding(.vertical, 7)
                }
                Text("Account and security messages use their separate delivery rules.")
                    .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 9)
            }
            .padding(18).background(surface, in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
                dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
            ))
        }
    }

    private var unavailableCard: some View {
        VStack(spacing: 13) {
            Text("Saved preferences are unavailable right now.")
                .font(.subheadline).foregroundStyle(muted).multilineTextAlignment(.center)
            Button("Reload preferences") { Task { await load() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
        }
        .frame(maxWidth: .infinity, minHeight: 150)
        .padding(18).background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func categoryBinding(_ key: String) -> Binding<Bool> {
        Binding(
            get: { categories[key] ?? false },
            set: { categories[key] = $0 }
        )
    }

    @MainActor private func load() async {
        loading = true
        failed = false
        do {
            let value = try await NotificationPreferencesService.load(role: role)
            guard !Task.isCancelled else { return }
            saved = value
            pushEnabled = value.push_enabled
            categories = value.category_preferences
            attempt = nil
            message = nil
            loading = false
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
            loading = false
        }
    }

    @MainActor private func save() async {
        guard let current = saved, !saving, !loading else { return }
        let next: SaveAttempt
        if let attempt {
            next = attempt
        } else {
            guard hasChanges,
                  Set(categories.keys) == NotificationPreferencesService.categoryKeys(for: role) else {
                return
            }
            next = SaveAttempt(
                id: UUID(), expectedVersion: current.version,
                pushEnabled: pushEnabled, categories: categories
            )
        }
        saving = true
        message = nil
        defer { saving = false }
        do {
            let confirmed = try await NotificationPreferencesService.save(
                role: role, pushEnabled: next.pushEnabled,
                categories: next.categories, expectedVersion: next.expectedVersion,
                requestID: next.id
            )
            saved = confirmed
            pushEnabled = confirmed.push_enabled
            categories = confirmed.category_preferences
            attempt = nil
            message = "Preferences saved."
        } catch {
            if NotificationPreferencesService.isStale(error) {
                attempt = nil
                failed = false
                do {
                    let latest = try await NotificationPreferencesService.load(role: role)
                    saved = latest
                    pushEnabled = latest.push_enabled
                    categories = latest.category_preferences
                    message = "These settings changed on another device. The latest saved choices are loaded."
                } catch {
                    failed = true
                    message = "These settings changed on another device. Reload before saving again."
                }
            } else {
                attempt = next
                message = "Couldn’t confirm the save. Retry this same change or reload the latest settings."
            }
        }
    }
}

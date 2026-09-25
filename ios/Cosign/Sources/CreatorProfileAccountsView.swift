import SwiftUI
import Supabase

private struct CreatorAccountSettingsReadParameters: Encodable {
    let p_profile_id: UUID
}

private struct SetFeaturedCreatorAccountsParameters: Encodable {
    let p_profile_id: UUID
    let p_expected_revision: Int64
    let p_request_id: UUID
    let p_connection_ids: [UUID]
}

struct CreatorAccountSettingsSnapshot: Decodable {
    var profile_revision: Int64
    var connections: [CreatorAccountSettingsConnection]
}

struct CreatorAccountSettingsConnection: Decodable, Identifiable, Equatable {
    let connection_id: UUID
    let platform: CosignSocialPlatform
    let display_handle: String?
    let state: CosignSocialConnectionState
    let ownership_verified_at: String?
    let last_synced_at: String?
    var is_featured: Bool

    var id: UUID { connection_id }

    var canBeFeatured: Bool {
        ownership_verified_at != nil && [
            .connected, .syncPending, .healthy, .permissionLimited,
        ].contains(state)
    }

    var platformName: String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }

    var stateDescription: String {
        switch state {
        case .authorizationPending: "Authorization pending"
        case .connected: "Connected"
        case .syncPending: "Sync pending"
        case .healthy: "Connected and up to date"
        case .permissionLimited: "Limited provider permissions"
        case .disconnected: "Disconnected"
        case .revoked: "Provider access revoked"
        case .providerUnavailable: "Provider unavailable"
        }
    }
}

struct PendingFeaturedAccountsSave {
    let revision: Int64
    let requestID: UUID
    let connectionIDs: [UUID]
}

enum CreatorAccountSettingsService {
    static func load(profileID: UUID) async throws -> CreatorAccountSettingsSnapshot {
        let snapshot: CreatorAccountSettingsSnapshot = try await CosignBackend.client
            .rpc("get_my_creator_account_settings", params:
                CreatorAccountSettingsReadParameters(p_profile_id: profileID))
            .execute().value
        guard snapshot.profile_revision > 0,
              Set(snapshot.connections.map(\.connection_id)).count == snapshot.connections.count else {
            throw CreatorAccountSettingsServiceError.unavailable
        }
        return snapshot
    }

    static func save(profileID: UUID, attempt: PendingFeaturedAccountsSave) async throws -> Int64 {
        try await CosignBackend.client.rpc("set_my_creator_featured_accounts", params:
            SetFeaturedCreatorAccountsParameters(
                p_profile_id: profileID,
                p_expected_revision: attempt.revision,
                p_request_id: attempt.requestID,
                p_connection_ids: attempt.connectionIDs.sorted { $0.uuidString < $1.uuidString }
            )).execute().value
    }

    static func listPublic(handle: String) async throws -> [PublishedFeaturedSocialAccount] {
        let client = try CosignBackend.publicClient
        do {
            let rows: [PublishedFeaturedSocialAccount] = try await client
                .rpc("list_public_creator_featured_accounts", params:
                    PublishedFeaturedAccountsParameters(p_handle: handle))
                .execute().value
            return rows
        } catch let error as PostgrestError where error.code == "PGRST202" {
            // The additive migration may not be present during a staged rollout.
            return []
        }
    }
}

private enum CreatorAccountSettingsServiceError: Error {
    case unavailable
}

private struct PublishedFeaturedAccountsParameters: Encodable {
    let p_handle: String
}

private enum CreatorAccountSettingsPhase: Equatable {
    case loading, ready, saving, uncertain, conflict, failed
}

struct CreatorProfileAccountsView: View {
    let appearance: CosignAppearance

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var profileID: UUID?
    @State private var snapshot: CreatorAccountSettingsSnapshot?
    @State private var featuredIDs: Set<UUID> = []
    @State private var savedFeaturedIDs: Set<UUID> = []
    @State private var pendingSave: PendingFeaturedAccountsSave?
    @State private var phase: CreatorAccountSettingsPhase = .loading
    @State private var message: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var border: Color { dark ? Color.white.opacity(0.16) : CosignTheme.lavenderWash }
    private var locked: Bool {
        [.loading, .saving, .uncertain, .conflict, .failed].contains(phase)
    }
    private var dirty: Bool { featuredIDs != savedFeaturedIDs }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    Text("Creator profile").font(.caption.weight(.bold))
                        .tracking(1).foregroundStyle(CosignTheme.purple).textCase(.uppercase)
                    Text("Connected accounts").font(.system(size: 31, weight: .bold))
                        .tracking(-0.8).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Choose which provider-verified accounts Brands can see. Account selections made for a campaign or deal stay private to that work.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    if phase == .loading {
                        ProgressView("Loading account settings…")
                            .frame(maxWidth: .infinity, minHeight: 130)
                    } else if phase == .failed {
                        failurePanel
                    } else if let snapshot {
                        connectionSection(snapshot.connections)
                        featuredSection
                    }
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(colorScheme(for: appearance))
        .task { await load() }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Label("Back to profile", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
            }
            .accessibilityHint("Returns to your Creator profile settings")
            Spacer()
            Image("CosignWordmark").renderingMode(dark ? .template : .original)
                .resizable().scaledToFit().frame(width: 95).foregroundStyle(ink)
                .accessibilityLabel("Cosign")
        }
    }

    private func connectionSection(_ connections: [CreatorAccountSettingsConnection]) -> some View {
        section("Provider connections") {
            Text("Cosign cannot connect, reconnect, or remove provider access until the real provider authorization is configured.")
                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                ForEach(["TikTok", "TikTok Shop", "Instagram", "YouTube", "Facebook"], id: \.self) { name in
                    Button("Connect \(name)") {}
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(true).accessibilityHint("Provider authorization is not configured yet")
                }
            }
            if connections.isEmpty {
                Text("No provider-verified accounts are connected yet.")
                    .font(.subheadline).foregroundStyle(muted).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(15).overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(border, style: StrokeStyle(lineWidth: 1, dash: [5])))
            } else {
                ForEach(connections) { account in accountRow(account) }
            }
        }
    }

    private func accountRow(_ account: CreatorAccountSettingsConnection) -> some View {
        let selected = featuredIDs.contains(account.connection_id)
        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(account.platformName).font(.subheadline.weight(.bold)).foregroundStyle(ink)
                Text(account.display_handle ?? "Account handle unavailable")
                    .font(.footnote).foregroundStyle(muted).textSelection(.enabled)
                Label(account.stateDescription,
                      systemImage: account.canBeFeatured ? "checkmark.seal.fill" : "exclamationmark.circle")
                    .font(.caption).foregroundStyle(muted)
                if account.ownership_verified_at != nil {
                    Text("Ownership verified").font(.caption2.weight(.semibold)).foregroundStyle(ink)
                }
                if let lastSynced = account.last_synced_at {
                    Text("Last synced \(lastSynced)").font(.caption2).foregroundStyle(muted)
                }
            }
            Spacer(minLength: 4)
            Button {
                if selected { featuredIDs.remove(account.connection_id) }
                else if account.canBeFeatured { featuredIDs.insert(account.connection_id) }
                message = nil
            } label: {
                VStack(spacing: 4) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .semibold))
                    Text(selected ? "Featured" : "Feature")
                        .font(.caption.weight(.semibold)).lineLimit(1)
                }
                .foregroundStyle(selected ? CosignTheme.purple : muted)
                .frame(width: 78).frame(minHeight: 54)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(locked || (!selected && !account.canBeFeatured))
            .accessibilityLabel("\(selected ? "Remove" : "Feature") \(account.platformName) \(account.display_handle ?? "account") on your public profile")
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .padding(.vertical, 11)
        .overlay(alignment: .top) { Rectangle().fill(border).frame(height: 1) }
    }

    private var featuredSection: some View {
        section("Featured on your public profile") {
            Text("Disconnected accounts stay in your private settings history and are hidden from public view.")
                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if let message {
                Text(message).font(.footnote.weight(.semibold))
                    .foregroundStyle(message == "Your featured accounts are saved." ? .green : .red)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if phase == .conflict {
                Button("Reload latest account settings") { Task { await load() } }
                    .buttonStyle(.bordered).frame(minHeight: 44)
            }
            Button(phase == .saving ? "Saving…" : phase == .uncertain ? "Retry save" : "Save featured accounts") {
                Task { await save() }
            }
            .font(.subheadline.weight(.bold)).frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(.white).background(CosignTheme.purple, in: Capsule())
            .disabled(phase == .saving || phase == .conflict || (phase == .ready && !dirty))
        }
    }

    private var failurePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Account settings could not load").font(.headline).foregroundStyle(ink)
            Text("Your current selections are unchanged. Check your connection and retry.")
                .font(.subheadline).foregroundStyle(muted)
            Button("Try again") { Task { await load() } }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
            content()
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 19))
        .overlay(RoundedRectangle(cornerRadius: 19).strokeBorder(border, lineWidth: 1))
    }

    @MainActor private func load() async {
        phase = .loading
        message = nil
        do {
            guard case .ready(let id) = try await OnboardingResumeService.creator() else {
                throw CreatorAccountSettingsServiceError.unavailable
            }
            let loaded = try await CreatorAccountSettingsService.load(profileID: id)
            profileID = id
            snapshot = loaded
            let ids = Set(loaded.connections.filter(\.is_featured).map(\.connection_id))
            featuredIDs = ids
            savedFeaturedIDs = ids
            pendingSave = nil
            phase = .ready
        } catch {
            phase = .failed
        }
    }

    @MainActor private func save() async {
        if phase == .uncertain, let pendingSave {
            await performSave(pendingSave)
            return
        }
        guard phase == .ready, let snapshot, profileID != nil else { return }
        let attempt = PendingFeaturedAccountsSave(
            revision: snapshot.profile_revision,
            requestID: UUID(),
            connectionIDs: featuredIDs.sorted { $0.uuidString < $1.uuidString }
        )
        pendingSave = attempt
        await performSave(attempt)
    }

    @MainActor private func performSave(_ attempt: PendingFeaturedAccountsSave) async {
        guard let profileID else {
            phase = .failed
            message = "These account settings are unavailable to this account."
            return
        }
        phase = .saving
        message = nil
        do {
            let revision = try await CreatorAccountSettingsService.save(
                profileID: profileID, attempt: attempt
            )
            if var snapshot {
                snapshot.profile_revision = revision
                snapshot.connections = snapshot.connections.map { connection in
                    var updated = connection
                    updated.is_featured = attempt.connectionIDs.contains(connection.connection_id)
                    return updated
                }
                self.snapshot = snapshot
            }
            let saved = Set(attempt.connectionIDs)
            featuredIDs = saved
            savedFeaturedIDs = saved
            pendingSave = nil
            phase = .ready
            message = "Your featured accounts are saved."
        } catch let error as PostgrestError {
            if error.code == "40001" {
                pendingSave = nil
                phase = .conflict
                message = "Your profile changed in another session. Reload the latest account settings."
            } else if error.code == "42501" {
                pendingSave = nil
                phase = .failed
                message = "These account settings are unavailable to this account."
            } else if error.code == "22023" {
                pendingSave = nil
                phase = .ready
                message = "Only your current provider-verified accounts can be featured. Review the selected accounts."
            } else {
                pendingSave = attempt
                phase = .uncertain
                message = "Cosign couldn't confirm the save. Retry the same save to check its status."
            }
        } catch {
            pendingSave = attempt
            phase = .uncertain
            message = "Cosign couldn't confirm the save. Retry the same save to check its status."
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance { case .light: .light; case .dark: .dark; case .system: nil }
    }
}

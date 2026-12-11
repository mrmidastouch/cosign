import Foundation
import SwiftUI
import Supabase

private struct StaffProductAnalyticsRow: Decodable, Identifiable, Equatable {
    let role: String
    let event_name: String
    let route_key: String
    let event_count: Int64
    let contributing_accounts: Int64

    var id: String { "\(role):\(event_name):\(route_key)" }
    var title: String { Self.humanize(event_name) }
    var area: String { Self.humanize(route_key) }
    var roleTitle: String { role == "creator" ? "Creator" : "Brand" }

    var isValid: Bool {
        ProductAnalyticsRole(rawValue: role) != nil
            && ProductAnalyticsEventName(rawValue: event_name) != nil
            && ProductAnalyticsRouteKey(rawValue: route_key) != nil
            && route_key.hasPrefix(role + "_")
            && event_count >= contributing_accounts
            && contributing_accounts >= 5
    }

    private static func humanize(_ value: String) -> String {
        value.split(separator: "_").map { word in
            String(word.prefix(1)).uppercased() + String(word.dropFirst())
        }.joined(separator: " ")
    }
}

private struct StaffProductAnalyticsSummary: Equatable {
    let rows: [StaffProductAnalyticsRow]
    let refreshedAt: Date
}

private enum StaffProductAnalyticsRoleFilter: String, CaseIterable, Identifiable {
    case all
    case creator
    case brand

    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .creator: "Creators"
        case .brand: "Brands"
        }
    }

    func includes(_ role: String) -> Bool {
        self == .all || rawValue == role
    }
}

private enum StaffProductAnalyticsError: LocalizedError {
    case denied
    case invalidResult
    case ownerChanged
    case unavailable

    var errorDescription: String? {
        switch self {
        case .denied:
            "This staff account needs analytics permission and a current MFA check."
        case .invalidResult:
            "The analytics summary returned incomplete or privacy-ineligible data. Refresh before continuing."
        case .ownerChanged:
            "The signed-in account changed. Sign in with the staff account that opened this summary."
        case .unavailable:
            "Cosign couldn’t load workspace usage. Try again."
        }
    }
}

private enum StaffProductAnalyticsService {
    private struct Context {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let ownerID: UUID
    }

    static func summary(expectedOwnerID: UUID) async throws -> StaffProductAnalyticsSummary {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyOwner(context)
        let rows: [StaffProductAnalyticsRow]
        do {
            rows = try await context.requestClient
                .rpc("get_product_analytics_summary")
                .execute().value
        } catch {
            throw mapped(error)
        }
        try await verifyOwner(context)

        guard Set(rows.map(\.id)).count == rows.count,
              rows.allSatisfy(\.isValid) else {
            throw StaffProductAnalyticsError.invalidResult
        }
        let sorted = rows.sorted {
            if $0.event_count != $1.event_count {
                return $0.event_count > $1.event_count
            }
            if $0.contributing_accounts != $1.contributing_accounts {
                return $0.contributing_accounts > $1.contributing_accounts
            }
            return $0.id < $1.id
        }
        return StaffProductAnalyticsSummary(rows: sorted, refreshedAt: Date())
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> Context {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID else {
                throw StaffProductAnalyticsError.ownerChanged
            }
            return Context(
                authClient: authClient,
                requestClient: try CosignBackend.client(accessToken: session.accessToken),
                ownerID: session.user.id
            )
        } catch let error as StaffProductAnalyticsError {
            throw error
        } catch {
            throw StaffProductAnalyticsError.unavailable
        }
    }

    private static func verifyOwner(_ context: Context) async throws {
        guard let session = try? await context.authClient.auth.session,
              session.user.id == context.ownerID else {
            throw StaffProductAnalyticsError.ownerChanged
        }
    }

    private static func mapped(_ error: Error) -> StaffProductAnalyticsError {
        guard let postgrest = error as? PostgrestError else { return .unavailable }
        switch postgrest.code {
        case "42501", "28000": return .denied
        default: return .unavailable
        }
    }
}

/// Staff-only, read-only aggregate. The server enforces MFA, capability, and
/// the minimum five contributing accounts before any row is returned.
struct StaffProductAnalyticsView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var summary: StaffProductAnalyticsSummary?
    @State private var ownerID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var isLoading = true
    @State private var requestGeneration = 0
    @State private var errorMessage: String?
    @State private var roleFilter: StaffProductAnalyticsRoleFilter = .all
    @State private var searchText = ""

    private var dark: Bool { appearance == .dark || (appearance == .system && colorScheme == .dark) }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var border: Color { CosignTheme.controlBorder(isDark: dark) }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    privacyBoundary
                    if let errorMessage {
                        retryPanel(errorMessage)
                    } else if isLoading && summary == nil {
                        ProgressView("Loading usage summary…")
                            .tint(accent)
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else if let summary {
                        Text("Updated \(summary.refreshedAt.formatted(date: .abbreviated, time: .shortened)) · last 30 days")
                            .font(.caption)
                            .foregroundStyle(muted)
                        summaryFilters
                        if summary.rows.isEmpty {
                            emptyState
                        } else if filteredRows.isEmpty {
                            noMatchesState
                        } else {
                            LazyVStack(spacing: 10) {
                                ForEach(filteredRows) { row in
                                    analyticsRow(row)
                                }
                            }
                        }
                    }
                    if isLoading && summary != nil {
                        HStack(spacing: 8) {
                            ProgressView().tint(accent)
                            Text("Refreshing grouped counts…")
                                .font(.caption)
                                .foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load() }
        }
        .navigationTitle("Workspace usage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
                .accessibilityLabel("Refresh workspace usage")
            }
        }
        .task { await load() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
            else if phase == .background { clearSummary(invalidate: true) }
        }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var privacyBoundary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Grouped activity only", systemImage: "lock.shield")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("This summary includes only opt-in activity from the last 30 days. Groups appear after at least five accounts contribute.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("No account identities, message content, campaign or deal IDs, raw URLs, or social performance metrics are returned.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffProductAnalytics.privacy")
    }

    private var summaryFilters: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Search activity", text: $searchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(border, lineWidth: 1))
                .accessibilityIdentifier("staffProductAnalytics.search")

            Picker("Account type", selection: $roleFilter) {
                ForEach(StaffProductAnalyticsRoleFilter.allCases) { filter in
                    Text(filter.title).tag(filter)
                }
            }
            .pickerStyle(.segmented)
            .tint(accent)
            .accessibilityIdentifier("staffProductAnalytics.roleFilter")
        }
    }

    private var filteredRows: [StaffProductAnalyticsRow] {
        guard let summary else { return [] }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return summary.rows.filter { row in
            roleFilter.includes(row.role)
                && (query.isEmpty
                    || row.title.lowercased().contains(query)
                    || row.area.lowercased().contains(query)
                    || row.event_name.contains(query)
                    || row.route_key.contains(query))
        }
    }

    private var noMatchesState: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No matching activity")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Try a different search or account type.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Clear filters") {
                searchText = ""
                roleFilter = .all
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffProductAnalytics.noMatches")
    }

    private func analyticsRow(_ row: StaffProductAnalyticsRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(row.title)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("\(row.roleTitle) · \(row.area)")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: row.role == "creator" ? "person" : "building.2")
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            Divider().overlay(border)
            HStack(alignment: .firstTextBaseline) {
                metric("Events", count: row.event_count)
                Spacer(minLength: 12)
                metric("Accounts", count: row.contributing_accounts)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("staffProductAnalytics.row.\(row.id)")
    }

    private func metric(_ title: String, count: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title.uppercased())
                .font(.caption.weight(.bold))
                .tracking(0.6)
                .foregroundStyle(muted)
            Text(count.formatted())
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(ink)
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("No reportable activity yet")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Groups remain hidden until at least five accounts contribute.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffProductAnalytics.empty")
    }

    private func retryPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Button("Try again") { Task { await load() } }
                .font(.subheadline.weight(.semibold))
                .disabled(isLoading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffProductAnalytics.error")
    }

    @MainActor
    private func load() async {
        requestGeneration += 1
        let request = requestGeneration
        isLoading = true
        defer { if request == requestGeneration { isLoading = false } }
        guard scenePhase != .background else { return }
        do {
            let client = try CosignBackend.client
            // The usage RPC enforces staff capability and MFA. Scope the
            // request from the active local session without an extra Auth
            // `/user` round trip before loading the summary.
            guard let actor = client.auth.currentSession?.user.id else {
                clearSummary(invalidate: true)
                ownerID = nil
                isLoading = false
                errorMessage = "Sign in with an authorized staff account to view usage."
                return
            }
            if actor != ownerID {
                clearSummary()
                ownerID = actor
            }
            errorMessage = nil
            let loaded = try await StaffProductAnalyticsService.summary(expectedOwnerID: actor)
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == actor else {
                clearSummary(invalidate: true)
                ownerID = currentUserID()
                isLoading = false
                errorMessage = ownerID == nil
                    ? "Sign in with an authorized staff account to view usage."
                    : "The signed-in account changed. Refresh the summary before continuing."
                return
            }
            summary = loaded
            ownerID = actor
        } catch {
            guard request == requestGeneration else { return }
            if let activeOwner = currentUserID(), activeOwner != ownerID {
                clearSummary(invalidate: true)
                ownerID = activeOwner
                isLoading = false
                errorMessage = "The signed-in account changed. Refresh the summary before continuing."
                return
            }
            if currentUserID() == nil {
                clearSummary(invalidate: true)
                ownerID = nil
                isLoading = false
                errorMessage = "Sign in with an authorized staff account to view usage."
                return
            }
            isLoading = false
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "Cosign couldn’t load workspace usage. Try again."
        }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled else { return }
            let nextSnapshot = StaffSensitiveSessionSnapshot(
                ownerID: session?.user.id,
                accessToken: session?.accessToken
            )
            let shouldInvalidate = StaffSensitiveSessionRefreshPolicy.shouldInvalidatePrivateContent(
                event: event.rawValue,
                previous: authSessionSnapshot,
                next: nextSnapshot
            )
            authSessionSnapshot = nextSnapshot
            guard shouldInvalidate else { continue }
            clearSummary(invalidate: true)
            ownerID = session?.user.id
            errorMessage = ownerID == nil
                ? "Sign in with an authorized staff account to view usage."
                : nil
            await load()
        }
    }

    @MainActor
    private func clearSummary(invalidate: Bool = false) {
        if invalidate { requestGeneration += 1 }
        summary = nil
        errorMessage = nil
        isLoading = true
    }

    private func currentUserID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }
}

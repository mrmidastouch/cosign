import SwiftUI
import Supabase

struct CreatorCampaignDeadline: Decodable, Identifiable, Equatable {
    let deal_id: UUID
    let campaign_id: UUID
    let campaign_version: Int
    let due_at: String
    let deal_stage: CosignDealStage
    let title: String?
    let brand_profile_id: UUID
    let brand_handle: String
    let brand_display_name: String
    let post_tracking_eligible: Bool?
    let linked_post_count: Int
    let post_tracking_platform: String?

    var id: UUID { deal_id }
    var dueDate: Date? { CreatorDealPageRules.timestamp(due_at) }

    var displayTitle: String {
        let value = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? "Campaign deadline" : value
    }

    var isValid: Bool {
        campaign_version > 0
            && dueDate != nil
            && linked_post_count >= 0
            && (post_tracking_platform.map { ["tiktok", "instagram", "youtube"].contains($0) } ?? true)
            && !brand_handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !brand_display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct CreatorCampaignDeadlineCursor {
    let dueAt: String
    let dealID: UUID
}

struct CreatorCampaignDeadlinePage {
    let deadlines: [CreatorCampaignDeadline]
    let nextCursor: CreatorCampaignDeadlineCursor?
}

struct CreatorDeadlineWidgetRecord: Decodable {
    let deal_id: UUID
    let title: String?
    let brand_display_name: String
    let due_at: String

    var dueDate: Date? { CreatorDealPageRules.timestamp(due_at) }
}

struct CreatorCampaignPostTrackingRoute: Identifiable {
    let dealID: UUID
    let platform: String
    let session: EmailRecoverySessionPolicy.Identity

    var id: UUID { dealID }
    var ownerID: UUID { session.ownerID }

    func matches(_ deadline: CreatorCampaignDeadline) -> Bool {
        deadline.deal_id == dealID && deadline.post_tracking_eligible == true
            && (deadline.post_tracking_platform ?? "tiktok") == platform
    }
}

private struct CreatorCampaignDeadlineParameters: Encodable {
    let p_before_due_at: String?
    let p_before_deal_id: UUID?
    let p_limit: Int
}

enum CreatorCampaignCalendarService {
    /// Materializes one in-app reminder for each Creator deal whose pinned
    /// campaign deadline falls within the next 24 hours. The database owns
    /// recipient scoping and deduplication; no OS push or email is involved.
    static func materializeDueSoonReminders(expectedOwnerID: UUID) async throws -> Int {
        // This RPC is idempotent on the deal/recipient pair. Retry a failed
        // request a couple of times so a transient connection loss does not
        // silently drop the in-app reminder for this app session.
        let retryDelays: [UInt64] = [0, 2_000_000_000, 8_000_000_000]
        var lastError: Error?

        for delay in retryDelays {
            if Task.isCancelled { throw CancellationError() }
            if delay > 0 {
                try await Task.sleep(nanoseconds: delay)
            }

            do {
                return try await materializeDueSoonRemindersOnce(
                    expectedOwnerID: expectedOwnerID
                )
            } catch CreatorDealsError.accountChanged {
                // Never retry or continue after an account switch.
                throw CreatorDealsError.accountChanged
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                if Task.isCancelled { throw CancellationError() }
            }
        }

        throw lastError ?? CreatorDealsError.mismatchedResult
    }

    private static func materializeDueSoonRemindersOnce(
        expectedOwnerID: UUID
    ) async throws -> Int {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedOwnerID else {
            throw CreatorDealsError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let created: Int = try await requestClient
            .rpc("materialize_my_creator_deadline_notifications")
            .execute()
            .value
        guard authClient.auth.currentSession?.user.id == expectedOwnerID else {
            throw CreatorDealsError.accountChanged
        }
        guard created >= 0 else { throw CreatorDealsError.mismatchedResult }
        return created
    }

    static func list(
        before cursor: CreatorCampaignDeadlineCursor? = nil,
        limit: Int = 30,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorCampaignDeadlinePage {
        guard (1...49).contains(limit),
              cursor.map({ CreatorDealPageRules.timestamp($0.dueAt) != nil }) ?? true else {
            throw CreatorDealsError.invalidPage
        }

        let rows: [CreatorCampaignDeadline] = try await withCalendarClient(expectedSession: expectedSession) { client in
            try await client.rpc("list_my_creator_campaign_deadlines", params: CreatorCampaignDeadlineParameters(
                p_before_due_at: cursor?.dueAt, p_before_deal_id: cursor?.dealID, p_limit: limit + 1
            )).execute().value
        }

        let ordered = zip(rows, rows.dropFirst()).allSatisfy { previous, next in
            guard let previousDate = previous.dueDate,
                  let nextDate = next.dueDate else { return false }
            if previousDate != nextDate { return previousDate < nextDate }
            return previous.deal_id.uuidString.lowercased() < next.deal_id.uuidString.lowercased()
        }
        let followsCursor = cursor.map { value in
            guard let cursorDate = CreatorDealPageRules.timestamp(value.dueAt) else { return false }
            return rows.allSatisfy { row in
                guard let rowDate = row.dueDate else { return false }
                return rowDate > cursorDate || (rowDate == cursorDate
                    && row.deal_id.uuidString.lowercased() > value.dealID.uuidString.lowercased())
            }
        } ?? true
        guard rows.count <= limit + 1,
              Set(rows.map(\.deal_id)).count == rows.count,
              ordered,
              followsCursor,
              rows.allSatisfy(\.isValid) else {
            throw CreatorDealsError.mismatchedResult
        }
        let pageRows = Array(rows.prefix(limit))
        let nextCursor = rows.count > limit ? pageRows.last.map {
            CreatorCampaignDeadlineCursor(dueAt: $0.due_at, dealID: $0.deal_id)
        } : nil
        return CreatorCampaignDeadlinePage(deadlines: pageRows, nextCursor: nextCursor)
    }

    static func widgetDeadline(
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorDeadlineWidgetRecord? {
        let rows: [CreatorDeadlineWidgetRecord] = try await withCalendarClient(expectedSession: expectedSession) { client in
            try await client.rpc("get_my_creator_deadline_widget").execute().value
        }
        guard rows.count <= 1, rows.allSatisfy({
            $0.dueDate != nil && !$0.brand_display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }) else { throw CreatorDealsError.mismatchedResult }
        return rows.first
    }

    static func reload(
        pages: Int, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> (page: CreatorCampaignDeadlinePage, pagesRead: Int) {
        guard pages > 0 else { throw CreatorDealsError.invalidPage }
        var deadlines: [CreatorCampaignDeadline] = []
        var dealIDs: Set<UUID> = []
        var cursor: CreatorCampaignDeadlineCursor?
        var pagesRead = 0
        repeat {
            try Task.checkCancellation()
            let page = try await list(before: cursor, expectedSession: expectedSession)
            let nextIDs = Set(page.deadlines.map(\.deal_id))
            guard dealIDs.isDisjoint(with: nextIDs) else { throw CreatorDealsError.mismatchedResult }
            dealIDs.formUnion(nextIDs)
            deadlines.append(contentsOf: page.deadlines)
            cursor = page.nextCursor
            pagesRead += 1
        } while pagesRead < pages && cursor != nil
        return (CreatorCampaignDeadlinePage(deadlines: deadlines, nextCursor: cursor), pagesRead)
    }

    private static func withCalendarClient<Response>(
        expectedSession: EmailRecoverySessionPolicy.Identity,
        _ read: (SupabaseClient) async throws -> Response
    ) async throws -> Response {
        let authClient = try CosignBackend.client
        try verifyCalendarSession(authClient, expectedSession: expectedSession)
        let session = try await authClient.auth.session
        guard EmailAuthService.recoveryIdentity(session) == expectedSession else {
            throw CreatorDealsError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        try verifyCalendarSession(authClient, expectedSession: expectedSession)
        do {
            let result = try await read(requestClient)
            try verifyCalendarSession(authClient, expectedSession: expectedSession)
            return result
        } catch {
            try verifyCalendarSession(authClient, expectedSession: expectedSession)
            throw error
        }
    }

    private static func verifyCalendarSession(
        _ authClient: SupabaseClient, expectedSession: EmailRecoverySessionPolicy.Identity
    ) throws {
        try Task.checkCancellation()
        guard expectedSession.sessionID != nil,
              authClient.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expectedSession else {
            throw CreatorDealsError.accountChanged
        }
    }
}

struct CreatorCampaignCalendarView: View {
    private enum Load {
        case opening, manual, foreground, automatic, more
    }

    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var deadlines: [CreatorCampaignDeadline] = []
    @State private var nextCursor: CreatorCampaignDeadlineCursor?
    @State private var calendarSession: EmailRecoverySessionPolicy.Identity?
    @State private var loadedPages = 0
    @State private var generation = 0
    @State private var reading = false
    @State private var didLoadOnOpen = false
    @State private var loading = true
    @State private var loadingMore = false
    @State private var failed = false
    @State private var failedLoadingMore = false
    @State private var signedOut = false
    @State private var trackingRoute: CreatorCampaignPostTrackingRoute?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var visibleSession: EmailRecoverySessionPolicy.Identity? {
        guard let calendarSession, EmailAuthService.activeRecoveryIdentity == calendarSession else { return nil }
        return calendarSession
    }
    private var visibleDeadlines: [CreatorCampaignDeadline] { visibleSession == nil ? [] : deadlines }

    private func items(
        in section: CampaignDeadlinePresentation.Section, at now: Date
    ) -> [CreatorCampaignDeadline] {
        visibleDeadlines.filter {
            CampaignDeadlinePresentation.section(for: $0.dueDate, now: now) == section
        }
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !workspaceHeaderIsPresented {
                        CosignWorkspacePageHeading(
                            title: "Calendar",
                            detail: "Deadlines from your accepted campaign briefs.",
                            isDark: dark
                        )
                    }
                    if signedOut {
                        statePanel("Sign in to view campaign deadlines.", detail: "Your calendar is private to your Creator account.")
                    } else if loading && visibleDeadlines.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("Loading campaign deadlines…").font(.subheadline).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    } else if failed && visibleDeadlines.isEmpty {
                        statePanel("Campaign deadlines couldn’t load.", detail: "Check your connection and try again.")
                        Button("Try again") { Task { await load(.manual) } }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    } else if visibleDeadlines.isEmpty {
                        statePanel(
                            "No campaign deadlines yet.",
                            detail: "When an accepted campaign has a deadline, it will appear here. Post metrics stay unavailable until a supported social account is connected."
                        )
                    } else {
                        if loading {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Updating your calendar…")
                                    .font(.footnote).foregroundStyle(muted)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        TimelineView(.periodic(from: .now, by: 60)) { timeline in
                            let now = timeline.date
                            let overdue = items(in: .pastDue, at: now)
                            let dueToday = items(in: .dueToday, at: now)
                            let upcoming = items(in: .upcoming, at: now)
                            Group {
                                if !overdue.isEmpty { deadlineSection("Past due", items: overdue) }
                                if !dueToday.isEmpty { deadlineSection("Due today", items: dueToday) }
                                if !upcoming.isEmpty { deadlineSection("Upcoming", items: upcoming) }
                            }
                        }
                        if failed {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(failedLoadingMore
                                    ? "More deadlines couldn’t load."
                                    : "Couldn’t refresh. Showing the last loaded calendar.")
                                    .font(.footnote).foregroundStyle(muted)
                                if !failedLoadingMore {
                                    Button("Try again") { Task { await load(.manual) } }
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(accent)
                                        .frame(minWidth: 44, minHeight: 44)
                                        .contentShape(Rectangle())
                                        .accessibilityLabel("Retry calendar refresh")
                                }
                            }
                        }
                    }
                    if visibleSession != nil, nextCursor != nil { loadEarlierButton }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20).padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .refreshable { await load(.manual) }
        }
        .toolbar(.hidden, for: .navigationBar)
        .preferredColorScheme(colorScheme(for: appearance))
        .sheet(item: $trackingRoute, onDismiss: {
            Task { await load(.automatic) }
        }) { route in
            if EmailAuthService.activeRecoveryIdentity == route.session {
                CreatorCampaignPostTrackingSheet(
                    route: route, appearance: appearance, refreshOnOpen: true
                )
            }
        }
        .task(id: scenePhase) { await refreshWhileActive() }
        .task { await watchAuthChanges() }
        .accessibilityIdentifier("creator-campaign-calendar")
    }

    private var surface: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .fill(dark ? CosignTheme.darkSoftSurface : CosignTheme.contentGlassWash)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        dark
                            ? AnyShapeStyle(CosignTheme.darkSoftBorder)
                            : AnyShapeStyle(CosignTheme.contentGlassBorder),
                        lineWidth: 1
                    )
            }
    }

    private func statePanel(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16).background(surface)
        .accessibilityElement(children: .combine)
    }

    private func deadlineSection(_ title: String, items: [CreatorCampaignDeadline]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Text("\(items.count)").font(.footnote.weight(.semibold)).foregroundStyle(muted)
            }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 0) {
                    if let session = visibleSession {
                        let ownerID = session.ownerID
                        NavigationLink {
                            deadlineWorkspace(item, ownerID: ownerID)
                        } label: {
                            deadlineRow(item)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the accepted campaign and its delivery instructions.")

                        NavigationLink {
                            deadlineWorkspace(item, ownerID: ownerID, initialSection: .deliverables)
                        } label: {
                            Label(
                                DealDeliverablesView.isEnabled(for: .creator) ? "View deliverables" : "View brief",
                                systemImage: "list.bullet.clipboard"
                            )
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens delivery instructions for \(item.displayTitle).")
                        .accessibilityIdentifier("creator-calendar-deliverables-\(item.deal_id.uuidString.lowercased())")

                        if item.post_tracking_eligible == true {
                            Button {
                                let route = CreatorCampaignPostTrackingRoute(
                                    dealID: item.deal_id, platform: item.post_tracking_platform ?? "tiktok", session: session
                                )
                                guard visibleSession == session, visibleDeadlines.contains(where: route.matches) else { return }
                                trackingRoute = route
                            } label: {
                                Label(
                                    item.linked_post_count > 0
                                        ? "Review matched posts"
                                        : "Match \(CreatorCampaignPostPlatform.displayName(item.post_tracking_platform ?? "tiktok")) posts",
                                    systemImage: item.linked_post_count > 0 ? "checkmark.circle" : "link"
                                )
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(accent)
                                    .frame(minHeight: 44, alignment: .leading)
                                    .padding(.horizontal, 14)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("creator-calendar-match-post-\(item.deal_id.uuidString.lowercased())")
                        }
                    }
                }
            }
        }
    }

    private func deadlineWorkspace(
        _ item: CreatorCampaignDeadline,
        ownerID: UUID,
        initialSection: CreatorDealWorkspaceInitialSection? = nil
    ) -> some View {
        CreatorDealWorkspaceView(
            dealID: item.deal_id,
            initialSection: initialSection,
            expectedSnapshot: CreatorDealWorkspaceExpectedSnapshot(
                campaignID: item.campaign_id,
                campaignVersion: item.campaign_version,
                title: item.title,
                brandProfileID: item.brand_profile_id,
                brandHandle: item.brand_handle,
                brandDisplayName: item.brand_display_name
            ),
            expectedOwnerID: ownerID
        )
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private func deadlineRow(_ item: CreatorCampaignDeadline) -> some View {
        HStack(alignment: .top, spacing: 13) {
            VStack(spacing: 2) {
                Text(item.dueDate?.formatted(.dateTime.month(.abbreviated)).uppercased() ?? "DATE")
                    .font(.caption2.weight(.bold)).tracking(0.5)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Text(item.dueDate?.formatted(.dateTime.day()) ?? "—")
                    .font(.title3.weight(.bold).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(accent)
            .frame(minWidth: dynamicTypeSize.isAccessibilitySize ? 64 : 48)
            .fixedSize(horizontal: true, vertical: false)
            .frame(minHeight: 54)
            .background(accent.opacity(dark ? 0.18 : 0.1), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.displayTitle).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(item.brand_display_name).font(.footnote).foregroundStyle(muted)
                if let date = CampaignDeadlinePresentation.label(item.due_at) {
                    Text(date)
                        .font(.caption).foregroundStyle(muted)
                }
                if item.linked_post_count > 0 {
                    Label(
                        "\(item.linked_post_count) campaign post\(item.linked_post_count == 1 ? "" : "s") matched",
                        systemImage: "checkmark.circle.fill"
                    )
                    .font(.caption.weight(.medium))
                    .foregroundStyle(dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold)).foregroundStyle(muted)
                .padding(.top, 4)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creator-calendar-deadline-\(item.deal_id.uuidString.lowercased())")
    }

    private var loadEarlierButton: some View {
        Button { Task { await load(.more) } } label: {
            HStack(spacing: 8) {
                if loadingMore { ProgressView().controlSize(.small) }
                Text(loadingMore ? "Loading more…" : (failedLoadingMore ? "Try loading more deadlines" : "Load more deadlines"))
                    .font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(accent).frame(minHeight: 44)
        }
        .buttonStyle(.plain).disabled(loadingMore)
    }

    @MainActor private func refreshWhileActive() async {
        guard scenePhase == .active else { return }
        if didLoadOnOpen {
            await load(.foreground)
        } else {
            didLoadOnOpen = true
            await load(.opening)
        }
        while !Task.isCancelled, scenePhase == .active {
            do {
                try await Task.sleep(nanoseconds: InAppNotificationRefreshPolicy.activeRefreshIntervalNanoseconds)
            } catch {
                return
            }
            await load(.automatic)
        }
    }

    @MainActor private func load(_ mode: Load) async {
        guard scenePhase == .active, !Task.isCancelled else { return }
        if mode == .automatic, reading || (signedOut && EmailAuthService.activeRecoveryIdentity == nil) { return }
        if mode == .more, loading || loadingMore || nextCursor == nil || visibleSession == nil { return }

        generation += 1
        let request = generation
        let quiet = mode == .automatic || mode == .foreground
        reading = true
        loading = !quiet && mode != .more
        loadingMore = mode == .more
        if !quiet {
            failed = false
            failedLoadingMore = false
            signedOut = false
        }
        defer {
            if request == generation {
                reading = false
                loading = false
                loadingMore = false
                failedLoadingMore = mode == .more && failed
            }
        }
        await loadPage(before: mode == .more ? nextCursor : nil, request: request, mode: mode)
    }

    @MainActor private func loadPage(before cursor: CreatorCampaignDeadlineCursor?, request: Int, mode: Load) async {
        var requestSession: EmailRecoverySessionPolicy.Identity?
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            guard request == generation, !Task.isCancelled else { return }
            let active = EmailAuthService.recoveryIdentity(session)
            requestSession = active
            guard active.sessionID != nil, EmailAuthService.activeRecoveryIdentity == active else {
                throw CreatorDealsError.accountChanged
            }

            let pageCursor = calendarSession == active ? cursor : nil
            if calendarSession != active { resetCalendar(for: active) }
            let page: CreatorCampaignDeadlinePage
            let pageCount: Int
            if let pageCursor {
                let next = try await CreatorCampaignCalendarService.list(before: pageCursor, expectedSession: active)
                guard request == generation, !Task.isCancelled else { return }
                let known = Set(deadlines.map(\.deal_id))
                guard known.isDisjoint(with: next.deadlines.map(\.deal_id)) else {
                    throw CreatorDealsError.mismatchedResult
                }
                page = CreatorCampaignDeadlinePage(deadlines: deadlines + next.deadlines, nextCursor: next.nextCursor)
                pageCount = loadedPages + 1
            } else {
                let result = try await CreatorCampaignCalendarService.reload(pages: max(1, loadedPages), expectedSession: active)
                page = result.page
                pageCount = max(loadedPages, result.pagesRead)
            }
            guard request == generation, !Task.isCancelled, scenePhase == .active,
                  visibleSession == active else { return }

            deadlines = page.deadlines
            nextCursor = page.nextCursor
            loadedPages = pageCount
            if let trackingRoute, !page.deadlines.contains(where: trackingRoute.matches) {
                self.trackingRoute = nil
            }
            Task {
                guard request == generation, scenePhase == .active, visibleSession == active else { return }
                await CreatorDeadlineWidgetTimelineBridge.refresh(
                    expectedSession: active, fallbackDeadlines: page.deadlines
                )
            }
            if mode == .opening || mode == .manual {
                Task {
                    guard scenePhase == .active, EmailAuthService.activeRecoveryIdentity == active else { return }
                    _ = try? await CreatorCampaignCalendarService.materializeDueSoonReminders(
                        expectedOwnerID: active.ownerID
                    )
                }
            }
            failed = false
            signedOut = false
        } catch let error as AuthError where error == .sessionMissing {
            guard request == generation, !Task.isCancelled, EmailAuthService.activeRecoveryIdentity == nil else { return }
            resetCalendar(for: nil)
            signedOut = true
            failed = false
        } catch is CancellationError {
            return
        } catch CreatorDealsError.accountChanged {
            guard request == generation, !Task.isCancelled, requestSession == EmailAuthService.activeRecoveryIdentity else { return }
            resetCalendar(for: nil)
            signedOut = true
        } catch {
            guard request == generation, !Task.isCancelled else { return }
            if let requestSession, requestSession != EmailAuthService.activeRecoveryIdentity { return }
            if let requestSession, let code = (error as? PostgrestError)?.code, ["28000", "42501"].contains(code) {
                resetCalendar(for: requestSession)
                if let binding = CreatorWidgetTimelineBridge.currentBinding(for: requestSession.ownerID) {
                    CreatorDeadlineWidgetTimelineBridge.clear(binding: binding)
                }
            }
            failed = true
        }
    }

    private func resetCalendar(for session: EmailRecoverySessionPolicy.Identity?) {
        calendarSession = session
        deadlines = []
        nextCursor = nil
        loadedPages = 0
        trackingRoute = nil
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let active = client.auth.currentSession.map(EmailAuthService.recoveryIdentity)
            let usable = active?.sessionID != nil ? active : nil
            guard usable != calendarSession else { continue }
            generation += 1
            resetCalendar(for: usable)
            failed = false
            failedLoadingMore = false
            signedOut = usable == nil
            reading = false
            loading = usable != nil
            loadingMore = false
            if usable != nil, scenePhase == .active { await load(.opening) }
        }
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

enum CreatorCampaignPostTimestampPolicy {
    static func hasValidLastSuccessTimestamp(_ value: String?) -> Bool {
        guard let value else { return true }
        return CreatorDealPageRules.timestamp(value) != nil
    }

    static func shouldDisplayLastSuccessTimestamp(_ value: String?, now: Date = .now) -> Bool {
        guard let value,
              let timestamp = CreatorDealPageRules.timestamp(value) else { return false }
        return timestamp <= now
    }
}

private struct CreatorCampaignPostCandidate: Decodable, Identifiable {
    let deal_id: UUID
    let connection_id: UUID
    let account_display_name: String
    let connection_state: String
    let has_video_list_scope: Bool
    let sync_state: String
    let last_success_at: String?
    let provider_content_id: String?
    let provider_content_url: String?
    let published_at: String?
    let provider_content_title: String?
    let linked_at: String?
    let is_late: Bool
    let is_in_latest_sync: Bool
    let provider: String?

    var platform: String { provider ?? "tiktok" }
    var platformName: String { CreatorCampaignPostPlatform.displayName(platform) }
    var id: String { "\(platform):\(connection_id.uuidString.lowercased()):\(provider_content_id ?? "status")" }
    var publishedDate: Date? { published_at.flatMap(CreatorDealPageRules.timestamp) }
    var linkedDate: Date? { linked_at.flatMap(CreatorDealPageRules.timestamp) }
    var isLinked: Bool { linked_at != nil }
    var hasPost: Bool { provider_content_id != nil }
    var canLinkFromCurrentFeed: Bool {
        CreatorCampaignPostAccessPolicy.canLink(
            hasPost: hasPost, isLinked: isLinked,
            hasPostAccess: has_video_list_scope, isInLatestSync: is_in_latest_sync
        )
    }
    var displayTitle: String {
        let title = provider_content_title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty
            ? (publishedDate?.formatted(date: .abbreviated, time: .shortened) ?? "\(platformName) post")
            : title
    }

    var isValid: Bool {
        guard ["authorization_pending", "connected", "sync_pending", "healthy", "permission_limited", "disconnected", "revoked", "provider_unavailable"].contains(connection_state),
              ["never_synced", "syncing", "ready", "partial", "unavailable"].contains(sync_state),
              CreatorCampaignPostTimestampPolicy.hasValidLastSuccessTimestamp(last_success_at),
              !account_display_name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        if let provider_content_id {
            guard let rawURL = provider_content_url,
                  CreatorCampaignPostPlatform.isValidContentURL(
                    rawURL, contentID: provider_content_id, platform: platform
                  ),
                  let publishedDate, publishedDate <= Date(),
                  isLinked || canLinkFromCurrentFeed else { return false }
        } else if provider_content_url != nil || published_at != nil
            || provider_content_title != nil || linked_at != nil || is_late {
            return false
        }
        return CreatorCampaignPostPlatform.supported.contains(platform)
            && (linked_at == nil || linkedDate.map { $0 <= Date() } == true)
    }
}

enum CreatorCampaignPostPlatform {
    static let supported = ["tiktok", "instagram", "youtube"]

    static func displayName(_ platform: String) -> String {
        switch platform {
        case "instagram": "Instagram"
        case "youtube": "YouTube"
        default: "TikTok"
        }
    }

    static func host(for platform: String) -> String? {
        switch platform {
        case "instagram": "www.instagram.com"
        case "youtube": "www.youtube.com"
        case "tiktok": "www.tiktok.com"
        default: nil
        }
    }

    static func isValidContentID(_ contentID: String, platform: String) -> Bool {
        let pattern = platform == "youtube" ? #"^[A-Za-z0-9_-]{11}$"# : #"^[0-9]{1,32}$"#
        return contentID.range(of: pattern, options: .regularExpression) != nil
    }

    static func isValidContentURL(_ rawURL: String, contentID: String, platform: String) -> Bool {
        guard rawURL.utf8.count <= 2048,
              isValidContentID(contentID, platform: platform),
              let expectedHost = host(for: platform),
              let components = URLComponents(string: rawURL),
              components.scheme == "https", components.host == expectedHost,
              components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil else {
            return false
        }
        switch platform {
        case "youtube":
            guard components.path == "/watch",
                  let queryItems = components.queryItems, queryItems.count == 1,
                  queryItems[0].name == "v", queryItems[0].value == contentID else {
                return false
            }
        case "tiktok":
            let pathPattern = #"^/@[A-Za-z0-9._-]{1,64}/video/\#(contentID)/?$"#
            guard components.path.range(of: pathPattern, options: .regularExpression) != nil else {
                return false
            }
        case "instagram":
            guard components.query == nil,
                  components.path.range(
                    of: #"^/(?:p|reel|tv)/[A-Za-z0-9_-]+/?$"#,
                    options: .regularExpression
                  ) != nil else {
                return false
            }
        default:
            return false
        }
        return true
    }
}

enum CreatorCampaignPostRefreshPolicy {
    static let freshnessWindow: TimeInterval = 6 * 60 * 60

    static func shouldRefreshAutomatically(
        hasVideoListScope: Bool,
        connectionState: String,
        syncState: String,
        lastSuccessAt: Date?,
        now: Date = .now
    ) -> Bool {
        guard hasVideoListScope,
              ["connected", "healthy", "permission_limited"].contains(connectionState),
              syncState != "syncing" else {
            return false
        }

        if syncState == "never_synced" {
            return lastSuccessAt == nil
        }
        guard ["ready", "partial"].contains(syncState), let lastSuccessAt else { return false }
        let age = now.timeIntervalSince(lastSuccessAt)
        return age >= freshnessWindow
    }
}

enum CreatorCampaignPostAccessPolicy {
    static let visibleReadInterval: Duration = .seconds(15)

    static func isDenied(errorCode: String?, errorMessage: String?) -> Bool {
        errorCode == "42501" && errorMessage == "campaign_post_tracking_unavailable"
    }

    static func canLink(hasPost: Bool, isLinked: Bool, hasPostAccess: Bool, isInLatestSync: Bool) -> Bool {
        hasPost && !isLinked && hasPostAccess && isInLatestSync
    }
}

enum CreatorCampaignPostLinkReconciliationPolicy {
    static func matchesServerReadback(
        expectedConnectionID: UUID,
        expectedContentID: String,
        readbackConnectionID: UUID?,
        readbackContentID: String?,
        isVerifiedLinked: Bool
    ) -> Bool {
        isVerifiedLinked
            && readbackConnectionID == expectedConnectionID
            && readbackContentID == expectedContentID
    }
}

enum CreatorCampaignPostLinkAvailabilityPolicy {
    static func canCreateLinks(platform: String, youtubePostMatchingEnabled: Bool) -> Bool {
        platform != "youtube" || youtubePostMatchingEnabled
    }
}

private struct CreatorCampaignPostAccountGroup: Identifiable {
    let id: UUID
    let name: String
    let rows: [CreatorCampaignPostCandidate]
}

private struct CreatorCampaignPostCandidatesParameters: Encodable {
    let p_deal_id: UUID
}

private struct CreatorCampaignPostLinkAttempt: Codable, Equatable {
    let dealID: UUID
    let connectionID: UUID
    let contentID: String
    let platform: String
    let requestID: UUID

    func matches(_ post: CreatorCampaignPostCandidate) -> Bool {
        post.deal_id == dealID && post.platform == platform
            && post.connection_id == connectionID && post.provider_content_id == contentID
    }
}

private enum CreatorCampaignPostLinkAttemptStore {
    static func scope(dealID: UUID, platform: String) throws -> String {
        guard let backend = Bundle.main.object(forInfoDictionaryKey: "COSIGN_SUPABASE_URL") as? String,
              !backend.isEmpty else { throw CreatorCampaignCalendarError.invalidResponse }
        return "campaign-post-link:\(backend):\(dealID.uuidString.lowercased()):\(platform)"
    }

    static func load(dealID: UUID, platform: String, ownerID: UUID) throws -> CreatorCampaignPostLinkAttempt? {
        guard let saved = try ConversationDraftStore.load(
            userID: ownerID, scope: scope(dealID: dealID, platform: platform)
        ) else { return nil }
        let attempt = try JSONDecoder().decode(CreatorCampaignPostLinkAttempt.self, from: Data(saved.utf8))
        guard attempt.dealID == dealID, attempt.platform == platform,
              CreatorCampaignPostPlatform.isValidContentID(attempt.contentID, platform: platform) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return attempt
    }

    static func save(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) throws {
        if let saved = try load(dealID: attempt.dealID, platform: attempt.platform, ownerID: ownerID),
           saved != attempt { throw CreatorCampaignCalendarError.invalidResponse }
        let value = String(decoding: try JSONEncoder().encode(attempt), as: UTF8.self)
        try ConversationDraftStore.save(value, userID: ownerID,
            scope: scope(dealID: attempt.dealID, platform: attempt.platform))
    }

    static func clear(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) throws {
        guard let saved = try load(dealID: attempt.dealID, platform: attempt.platform, ownerID: ownerID)
        else { return }
        guard saved == attempt else { throw CreatorCampaignCalendarError.invalidResponse }
        try ConversationDraftStore.clear(userID: ownerID,
            scope: scope(dealID: attempt.dealID, platform: attempt.platform))
    }
}

private struct CreatorCampaignPostLinkReceiptParameters: Encodable {
    let p_deal_id: UUID
    let p_connection_id: UUID
    let p_provider_content_id: String
    let p_request_id: UUID
    let p_provider: String
}

private struct CreatorCampaignPostLinkParameters: Encodable {
    let p_deal_id: UUID
    let p_connection_id: UUID
    let p_provider_content_id: String
    let p_request_id: UUID
}

private struct CreatorYouTubeCampaignPostLinkParameters: Encodable {
    let p_deal_id: UUID
    let p_connection_id: UUID
    let p_video_id: String
    let p_request_id: UUID
}

private struct CreatorCampaignPostLinkReceipt: Decodable {
    let deal_id: UUID
    let connection_id: UUID
    let provider_content_id: String
    let provider_content_url: String
    let published_at: String
    let linked_at: String
    let is_late: Bool
    let provider: String?
}

private enum CreatorCampaignPostTrackingService {
    private static func checkSession(
        _ expected: EmailRecoverySessionPolicy.Identity, on client: SupabaseClient
    ) throws {
        try Task.checkCancellation()
        guard expected.sessionID != nil,
              client.auth.currentSession.map(EmailAuthService.recoveryIdentity) == expected else {
            throw CreatorCampaignCalendarError.accountChanged
        }
    }

    private static func withPinnedClient<Response>(
        expectedSession: EmailRecoverySessionPolicy.Identity,
        _ request: (SupabaseClient) async throws -> Response
    ) async throws -> Response {
        let authClient = try CosignBackend.client
        try checkSession(expectedSession, on: authClient)
        do {
            let session = try await authClient.auth.session
            guard EmailAuthService.recoveryIdentity(session) == expectedSession else {
                throw CreatorCampaignCalendarError.accountChanged
            }
            let requestClient = try CosignBackend.client(accessToken: session.accessToken)
            try checkSession(expectedSession, on: authClient)
            let result = try await request(requestClient)
            try checkSession(expectedSession, on: authClient)
            return result
        } catch {
            try checkSession(expectedSession, on: authClient)
            throw error
        }
    }

    static func list(
        dealID: UUID, platform: String, expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> [CreatorCampaignPostCandidate] {
        guard CreatorCampaignPostPlatform.supported.contains(platform) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        let rpcName: String
        switch platform {
        case "instagram": rpcName = "list_my_creator_instagram_campaign_post_candidates"
        case "youtube": rpcName = "list_my_creator_youtube_campaign_post_candidates"
        default: rpcName = "list_my_creator_campaign_post_candidates"
        }
        let rows: [CreatorCampaignPostCandidate] = try await withPinnedClient(expectedSession: expectedSession) { client in
            try await client.rpc(rpcName, params: CreatorCampaignPostCandidatesParameters(p_deal_id: dealID))
                .execute().value
        }
        guard rows.allSatisfy({ $0.deal_id == dealID && $0.platform == platform && $0.isValid }),
              Set(rows.map(\.id)).count == rows.count else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return rows
    }

    static func link(
        attempt: CreatorCampaignPostLinkAttempt,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> CreatorCampaignPostLinkReceipt {
        let platform = attempt.platform
        guard CreatorCampaignPostPlatform.supported.contains(platform) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        guard CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: platform,
            youtubePostMatchingEnabled: NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
                info: Bundle.main.infoDictionary ?? [:],
                bundleIdentifier: Bundle.main.bundleIdentifier
            )
        ) else {
            throw CreatorCampaignCalendarError.providerUnavailable
        }
        let rpcName: String
        switch platform {
        case "instagram": rpcName = "link_my_creator_instagram_campaign_post"
        case "youtube": rpcName = "link_my_creator_youtube_campaign_post"
        default: rpcName = "link_my_creator_campaign_post"
        }
        let rows: [CreatorCampaignPostLinkReceipt] = try await withPinnedClient(expectedSession: expectedSession) { client in
            if platform == "youtube" {
                return try await client.rpc(rpcName, params: CreatorYouTubeCampaignPostLinkParameters(
                    p_deal_id: attempt.dealID, p_connection_id: attempt.connectionID,
                    p_video_id: attempt.contentID, p_request_id: attempt.requestID
                )).execute().value
            }
            return try await client.rpc(rpcName, params: CreatorCampaignPostLinkParameters(
                p_deal_id: attempt.dealID, p_connection_id: attempt.connectionID,
                p_provider_content_id: attempt.contentID, p_request_id: attempt.requestID
            )).execute().value
        }
        guard rows.count == 1, let row = rows.first, isValid(row, for: attempt) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return row
    }

    static func receipt(
        for attempt: CreatorCampaignPostLinkAttempt, expectedSession: EmailRecoverySessionPolicy.Identity,
        requireEndpoint: Bool = false
    ) async throws -> CreatorCampaignPostLinkReceipt? {
        let rows: [CreatorCampaignPostLinkReceipt]
        do {
            rows = try await withPinnedClient(expectedSession: expectedSession) { client in
                try await client.rpc("get_my_creator_campaign_post_link_receipt",
                    params: CreatorCampaignPostLinkReceiptParameters(
                        p_deal_id: attempt.dealID, p_connection_id: attempt.connectionID,
                        p_provider_content_id: attempt.contentID, p_request_id: attempt.requestID,
                        p_provider: attempt.platform
                    )).execute().value
            }
        } catch let error as PostgrestError where error.code == "PGRST202" && !requireEndpoint {
            return nil
        }
        if rows.isEmpty { return nil }
        guard rows.count == 1, let row = rows.first, row.provider == attempt.platform,
              isValid(row, for: attempt) else { throw CreatorCampaignCalendarError.invalidResponse }
        return row
    }

    private static func isValid(_ row: CreatorCampaignPostLinkReceipt, for attempt: CreatorCampaignPostLinkAttempt) -> Bool {
        guard row.deal_id == attempt.dealID,
              row.connection_id == attempt.connectionID,
              row.provider_content_id == attempt.contentID,
              CreatorCampaignPostPlatform.isValidContentURL(
                row.provider_content_url, contentID: row.provider_content_id, platform: attempt.platform
              ),
              (row.provider == nil || row.provider == attempt.platform),
              let publishedAt = CreatorDealPageRules.timestamp(row.published_at),
              publishedAt <= Date(),
              let linkedAt = CreatorDealPageRules.timestamp(row.linked_at),
              linkedAt <= Date() else { return false }
        return true
    }

    static func refresh(
        dealID: UUID,
        connectionID: UUID,
        platform: String,
        expectedSession: EmailRecoverySessionPolicy.Identity
    ) async throws -> Int {
        guard CreatorCampaignPostPlatform.supported.contains(platform) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        guard CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: platform,
            youtubePostMatchingEnabled: NativeYouTubeConnectionPolicy.campaignPostSyncEnabled(
                info: Bundle.main.infoDictionary ?? [:],
                bundleIdentifier: Bundle.main.bundleIdentifier
            )
        ) else {
            throw CreatorCampaignCalendarError.providerUnavailable
        }
        if platform == "youtube" {
            let receipt: YouTubeCampaignPostRefreshReceipt
            do {
                receipt = try await withPinnedClient(expectedSession: expectedSession) { client in
                    try await client.functions.invoke(
                        "youtube-campaign-post-sync",
                        options: .init(body: YouTubeCampaignPostRefreshParameters(
                            deal_id: dealID,
                            connection_id: connectionID
                        ))
                    )
                }
            } catch let FunctionsError.httpError(_, data) {
                let failure = try? JSONDecoder().decode(YouTubeCampaignPostFunctionError.self, from: data)
                switch failure?.error ?? "" {
                case "provider_not_configured": throw CreatorCampaignCalendarError.providerUnavailable
                case "permission_required", "reconnect_required": throw CreatorCampaignCalendarError.permissionRequired
                case "try_again_shortly", "sync_in_progress": throw CreatorCampaignCalendarError.retrySoon
                case "campaign_post_sync_failed", "campaign_post_sync_unavailable": throw CreatorCampaignCalendarError.providerSyncFailed
                default: throw CreatorCampaignCalendarError.invalidResponse
                }
            }
            guard receipt.ok, receipt.platform == "youtube",
                  ["ready", "partial"].contains(receipt.coverage),
                  (0...200).contains(receipt.post_count),
                  let refreshedAt = CreatorDealPageRules.timestamp(receipt.refreshed_at),
                  refreshedAt <= Date() else {
                throw CreatorCampaignCalendarError.invalidResponse
            }
            return receipt.post_count
        }
        guard platform == "instagram" else {
            return try await CreatorPerformanceService.refresh(
                connectionID: connectionID,
                expectedSession: expectedSession,
                campaignDealID: dealID
            )
        }
        let receipt: InstagramPostRefreshReceipt
        do {
            receipt = try await withPinnedClient(expectedSession: expectedSession) { client in
                try await client.functions.invoke(
                    "instagram-post-sync",
                    options: .init(body: CreatorInstagramPostRefreshParameters(
                        deal_id: dealID,
                        connection_id: connectionID
                    ))
                )
            }
        } catch let FunctionsError.httpError(_, data) {
            let failure = try? JSONDecoder().decode(InstagramPostSyncFunctionError.self, from: data)
            throw InstagramCampaignPostSyncFailurePolicy.calendarError(for: failure?.error ?? "")
        }
        guard receipt.ok, receipt.platform == "instagram",
              ["ready", "partial"].contains(receipt.coverage),
              (0...200).contains(receipt.post_count),
              let refreshedAt = CreatorDealPageRules.timestamp(receipt.refreshed_at),
              refreshedAt <= Date() else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return receipt.post_count
    }
}

private struct YouTubeCampaignPostRefreshParameters: Encodable {
    let action = "refresh"
    let deal_id: UUID
    let connection_id: UUID
}

private struct YouTubeCampaignPostRefreshReceipt: Decodable {
    let ok: Bool
    let platform: String
    let post_count: Int
    let coverage: String
    let refreshed_at: String
}

private struct YouTubeCampaignPostFunctionError: Decodable {
    let error: String
}

private struct InstagramPostSyncFunctionError: Decodable {
    let error: String
}

private struct CreatorInstagramPostRefreshParameters: Encodable {
    let action = "refresh"
    let deal_id: UUID
    let connection_id: UUID
}

private struct InstagramPostRefreshReceipt: Decodable {
    let ok: Bool
    let platform: String
    let post_count: Int
    let coverage: String
    let refreshed_at: String
}

enum CreatorCampaignCalendarError: Error, Equatable {
    case accountChanged
    case invalidResponse
    case providerUnavailable
    case permissionRequired
    case instagramPermissionRequired
    case instagramReconnectRequired
    case retrySoon
    case providerSyncFailed
}

enum InstagramCampaignPostSyncFailurePolicy {
    static func calendarError(for code: String) -> CreatorCampaignCalendarError {
        switch code {
        case "provider_not_configured": .providerUnavailable
        case "permission_unavailable": .instagramPermissionRequired
        case "reconnect_instagram": .instagramReconnectRequired
        case "try_again_shortly", "sync_in_progress": .retrySoon
        case "connection_unavailable", "instagram_posts_unavailable": .providerSyncFailed
        default: .invalidResponse
        }
    }
}

extension CreatorCampaignCalendarError {
    func userMessage(platform: String, platformName: String) -> String {
        switch self {
        case .providerUnavailable:
            if platform == "youtube" {
                return "YouTube campaign-post sync is turned off until provider acceptance is complete."
            }
            if platform == "instagram" {
                return "Instagram campaign-post sync is turned off in this build."
            }
            return "\(platformName) post sync is unavailable in this build."
        case .permissionRequired:
            return "Reconnect YouTube to restore access to public uploads from this channel."
        case .instagramPermissionRequired:
            return "Instagram hasn’t granted the approved read-only post access. Reconnect Instagram and approve the requested permission."
        case .instagramReconnectRequired:
            return "Reconnect Instagram to restore access to recent public posts."
        case .retrySoon:
            return "\(platformName) posts are already refreshing. Try again shortly."
        case .providerSyncFailed:
            return "\(platformName) posts couldn’t refresh. Try again shortly."
        case .accountChanged, .invalidResponse:
            return "\(platformName) posts couldn’t refresh. Check the account’s post access and try again."
        }
    }
}

private struct CreatorYouTubePostAccessSelection: Identifiable {
    let selection: NativeYouTubePendingChannelSelection
    let connectionID: UUID

    var id: String { selection.id }
}

struct CreatorCampaignPostTrackingSheet: View {
    let route: CreatorCampaignPostTrackingRoute
    let appearance: CosignAppearance
    let refreshOnOpen: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [CreatorCampaignPostCandidate] = []
    @State private var ownerID: UUID?
    @State private var loading = true
    @State private var failed = false
    @State private var accessDenied = false
    @State private var needsFreshAccess = true
    @State private var signedOut = false
    @State private var reloadRequestID = UUID()
    @State private var busyConnectionID: UUID?
    @State private var busyContentID: String?
    @State private var pendingLink: CreatorCampaignPostLinkAttempt?
    @State private var linkStoreFailed = false
    @State private var connecting = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var operationID = UUID()
    @State private var attemptedOpeningSync = false
    @State private var youtubeChannelSelection: CreatorYouTubePostAccessSelection?
    @State private var pendingTikTokSession: EmailRecoverySessionPolicy.Identity?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var surface: some ShapeStyle { dark ? AnyShapeStyle(CosignTheme.darkSoftSurface) : AnyShapeStyle(CosignTheme.contentGlassWash) }
    private var platform: String { route.platform }
    private var expectedOwnerID: UUID { route.ownerID }
    private var platformName: String { CreatorCampaignPostPlatform.displayName(platform) }
    private var canRequestPostAccess: Bool {
        switch platform {
        case "instagram": NativeInstagramConnectionService.isConfigured
        case "youtube": NativeYouTubeConnectionService.isCampaignPostSyncConfigured
        default: NativeTikTokConnectionService.isPerformanceConfigured
        }
    }

    private var canCreatePostLinks: Bool {
        CreatorCampaignPostLinkAvailabilityPolicy.canCreateLinks(
            platform: platform,
            youtubePostMatchingEnabled: NativeYouTubeConnectionService.isCampaignPostSyncConfigured
        )
    }

    private var canSyncPosts: Bool { canCreatePostLinks }
    private var hasPendingTikTokSetup: Bool {
        platform == "tiktok" && pendingTikTokSession != nil && pendingTikTokSession == EmailAuthService.activeRecoveryIdentity
    }
    private var isPostOperationActive: Bool { busyConnectionID != nil || busyContentID != nil || connecting }
    private var isCurrentSession: Bool { EmailAuthService.activeRecoveryIdentity == route.session }
    private var canCheckSavedLink: Bool {
        scenePhase != .background && ownerID == expectedOwnerID && isCurrentSession
    }
    private var canUseCandidates: Bool {
        canCheckSavedLink && !needsFreshAccess && !accessDenied && !loading && !failed
    }

    private func canRetryLink(_ attempt: CreatorCampaignPostLinkAttempt) -> Bool {
        canCreatePostLinks && canUseCandidates && rows.contains { attempt.matches($0) && $0.canLinkFromCurrentFeed }
    }

    private var groupedRows: [CreatorCampaignPostAccountGroup] {
        Dictionary(grouping: rows, by: \.connection_id).values.compactMap { values in
            guard let first = values.first else { return nil }
            return CreatorCampaignPostAccountGroup(
                id: first.connection_id,
                name: first.account_display_name,
                rows: values
            )
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                CosignWorkspaceBackground(isDark: dark)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Choose a verified \(platformName) post from the account selected for this campaign. The Brand still reviews the delivery.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)

                        if loading && !rows.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Updating \(platformName) posts…")
                                    .font(.footnote).foregroundStyle(muted)
                            }
                            .accessibilityElement(children: .combine)
                        }

                        if canCheckSavedLink, let message {
                            Label(message, systemImage: messageIsError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(messageIsError ? (dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk) : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                                .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if canUseCandidates && hasPendingTikTokSetup {
                            stateCard("Saved TikTok setup", detail: "Check the video permission for the account selected for this campaign.") {
                                Button("Check TikTok access") { Task { _ = await checkSavedTikTokSetup() } }
                                    .buttonStyle(.bordered)
                                    .disabled(isPostOperationActive)
                                Button("Discard saved TikTok setup", action: discardSavedTikTokSetup)
                                    .buttonStyle(.bordered)
                                    .disabled(isPostOperationActive)
                            }
                        }

                        if canCheckSavedLink, let pendingLink, let ownerID {
                            stateCard("Saved post link", detail: "Check whether Cosign saved this link. A retry uses the same account and post.") {
                                if canUseCandidates, let post = rows.first(where: pendingLink.matches) {
                                    Text("\(post.displayTitle) · \(post.account_display_name)")
                                        .font(.footnote).fixedSize(horizontal: false, vertical: true)
                                }
                                Button("Check saved link") {
                                    Task { await checkSavedLink(pendingLink, ownerID: ownerID) }
                                }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                                if canRetryLink(pendingLink) {
                                    Button("Retry linking post") {
                                        Task { await performLink(pendingLink, ownerID: ownerID, retry: true) }
                                    }
                                    .buttonStyle(.bordered)
                                    .frame(minHeight: 44)
                                }
                                Button("Discard saved retry") {
                                    Task { await discardSavedLink(pendingLink, ownerID: ownerID) }
                                }
                                .frame(minHeight: 44)
                                .disabled(!canUseCandidates)
                            }
                            .disabled(busyContentID != nil || busyConnectionID != nil || connecting || loading)
                        }

                        if signedOut {
                            stateCard("Sign in to view campaign posts.", detail: "Your campaign and connected accounts haven’t been changed.") {
                                Button("Try again") { Task { await reload() } }
                                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            }
                        } else if accessDenied && !loading {
                            stateCard("Campaign tracking is unavailable.", detail: "This campaign’s post access couldn’t be verified.") {
                                Button("Check again") { Task { await reload() } }
                                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            }
                        } else if (loading || (needsFreshAccess && !failed)) && rows.isEmpty {
                            ProgressView("Loading \(platformName) posts…")
                                .font(.footnote).foregroundStyle(muted)
                                .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                        } else if failed && rows.isEmpty {
                            stateCard("\(platformName) posts couldn’t load.", detail: "Your campaign and connected accounts haven’t been changed.") {
                                Button("Try again") { Task { await reload() } }
                                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            }
                        } else {
                            if failed {
                                stateCard("\(platformName) posts couldn’t refresh.", detail: "Showing the last loaded posts. Your campaign and connected accounts haven’t changed.") {
                                    Button("Try again") { Task { await reload() } }
                                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                }
                            }
                            if groupedRows.isEmpty {
                                stateCard("No \(platformName) posts are available for this campaign.", detail: "Campaign tracking uses the account selected when you applied.") { EmptyView() }
                            } else {
                                ForEach(groupedRows, id: \.id) { group in
                                    accountSection(name: group.name, items: group.rows)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, CosignTheme.mobileContentInset)
                    .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
            }
            .navigationTitle("Match \(platformName) posts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .preferredColorScheme(colorScheme(for: appearance))
            .sheet(item: $youtubeChannelSelection) { request in
                CreatorYouTubeChannelPickerSheet(
                    selection: request.selection,
                    appearance: appearance,
                    onSelectionResolved: { outcome in
                        guard self.ownerID == request.selection.ownerID else { return }
                        youtubeChannelSelection = nil
                        switch outcome {
                        case .connected(let connectionID):
                            await reload()
                            guard self.ownerID == request.selection.ownerID, !failed else { return }
                            if connectionID == request.connectionID, let authorized = rows.first(where: {
                                $0.connection_id == connectionID && $0.has_video_list_scope
                            }) {
                                await refresh(authorized.connection_id)
                            } else {
                                message = "YouTube is connected, but the account selected for this campaign still needs post access."
                                messageIsError = true
                            }
                        case .cancelled:
                            message = "YouTube setup was cancelled. No account settings were changed."
                            messageIsError = false
                        case .signInRequired:
                            message = "Sign in again before changing YouTube post access."
                            messageIsError = true
                        case .providerSetupRequired:
                            message = "YouTube isn’t enabled for this environment yet. Try again after provider setup is complete."
                            messageIsError = true
                        case .selectionMismatch, .selectionUnconfirmed, .completionUnconfirmed:
                            await reload()
                            guard self.ownerID == request.selection.ownerID else { return }
                            message = outcome == .selectionMismatch
                                ? "This authorization connected a different YouTube channel. Review the account selected for this campaign."
                                : "Cosign couldn’t confirm the connection. Check the account selected for this campaign."
                            messageIsError = true
                        case .unavailable, .failed, .channelRequired, .selectedChannelUnavailable:
                            message = "YouTube couldn’t update post access. Try again."
                            messageIsError = true
                        case .chooseChannel:
                            message = "Choose the YouTube account selected for this campaign."
                            messageIsError = true
                        }
                    },
                    onClose: { hadUnconfirmedSelection in
                        guard self.ownerID == request.selection.ownerID else { return }
                        youtubeChannelSelection = nil
                        if hadUnconfirmedSelection {
                            await reload()
                            guard self.ownerID == request.selection.ownerID else { return }
                            message = "Cosign couldn’t confirm the connection. Check the account selected for this campaign."
                        } else {
                            message = "YouTube setup was cancelled. No account settings were changed."
                        }
                        messageIsError = hadUnconfirmedSelection
                    }
                )
            }
            .task(id: scenePhase) { await watchVisibleCandidateStatus() }
            .task { await watchAuthChanges() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { hideCandidatesForBackground() }
            }
            .onChange(of: isPostOperationActive) { _, active in
                if !active, scenePhase == .active, needsFreshAccess, !loading {
                    Task { await reload(preserveMessage: true) }
                }
            }
        }
    }

    private func accountSection(name: String, items: [CreatorCampaignPostCandidate]) -> some View {
        let first = items[0]
        let posts = items.filter(\.hasPost)
        return VStack(alignment: .leading, spacing: 10) {
            accountHeader(
                name: name,
                status: first.has_video_list_scope ? "\(platformName) posts" : "Access needed"
            )

            if !first.has_video_list_scope {
                ForEach(posts) { post in postRow(post) }
                VStack(alignment: .leading, spacing: 10) {
                    Text(posts.isEmpty
                        ? permissionMessage
                        : "Previously linked posts remain visible. \(permissionMessage)")
                        .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                    if canRequestPostAccess {
                        Button {
                            Task { await enablePostAccess(connectionID: first.connection_id) }
                        } label: {
                            HStack(spacing: 8) {
                                if connecting { ProgressView().controlSize(.small) }
                                Text(connecting ? "Opening \(platformName)…" : "Enable post access")
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .font(.footnote.weight(.semibold)).foregroundStyle(accent)
                            .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain).disabled(isPostOperationActive || !canUseCandidates || hasPendingTikTokSetup)
                    }
                }
                .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                if posts.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(emptyFeedMessage(for: first.sync_state))
                            .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                        if CreatorCampaignPostTimestampPolicy.shouldDisplayLastSuccessTimestamp(
                            first.last_success_at
                        ), let synced = first.last_success_at.flatMap(CreatorDealPageRules.timestamp) {
                            Text("Last synced \(synced.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(muted)
                        }
                        if canSyncPosts {
                            refreshButton(first.connection_id)
                        } else {
                            Text(permissionMessage)
                                .font(.footnote).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    ForEach(posts) { post in postRow(post) }
                    if canSyncPosts {
                        refreshButton(first.connection_id)
                    } else {
                        Text(permissionMessage)
                            .font(.footnote).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 4)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder private func accountHeader(name: String, status: String) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.headline.weight(.semibold)).foregroundStyle(ink)
                Spacer()
                Text(status)
                    .font(.caption.weight(.semibold)).foregroundStyle(muted)
            }
        }
    }

    private func emptyFeedMessage(for syncState: String) -> String {
        switch syncState {
        case "ready":
            "\(platformName) returned no posts in the complete feed sync."
        case "partial":
            switch platform {
            case "instagram": "Cosign keeps up to 200 recent Instagram posts. An older campaign post may be outside the feed window."
            case "youtube": "Cosign keeps up to 200 recent public YouTube videos. An older campaign video may be outside the feed window."
            default: "TikTok returned only the latest 100 posts. The campaign post may be outside that feed window."
            }
        default:
            "Refresh \(platformName) to load its latest public posts."
        }
    }

    private var permissionMessage: String {
        if platform == "youtube", !NativeYouTubeConnectionService.isCampaignPostSyncConfigured {
            return "YouTube campaign-post sync is off in this build. Existing links remain visible; no new videos or links will be requested."
        }
        if canRequestPostAccess {
            switch platform {
            case "instagram": return "Allow basic Instagram access to see and match posts from this professional account."
            case "youtube": return "Reconnect YouTube to refresh public uploads from the channel selected for this campaign."
            default: return "Allow TikTok’s video-list permission to see and match public posts from this account."
            }
        }
        switch platform {
        case "instagram": return "Instagram post access will appear after Meta app setup and review are complete."
        case "youtube": return "YouTube post matching is off in this build. Previously saved campaign links remain visible, but new links can’t be created yet."
        default: return "TikTok is linked with basic access. Post matching will be available once read-only video access is configured for this environment."
        }
    }

    private func postRow(_ post: CreatorCampaignPostCandidate) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            postHeading(post)
            if post.isLinked {
                Text(post.is_late ? "Published after the campaign deadline." : "Matched to this campaign. Brand review is still pending.")
                    .font(.caption).foregroundStyle(muted)
            } else if post.canLinkFromCurrentFeed, let contentID = post.provider_content_id {
                if canCreatePostLinks {
                    Button {
                        Task { await link(post, contentID: contentID) }
                    } label: {
                        HStack(spacing: 8) {
                            if busyContentID == contentID { ProgressView().controlSize(.small) }
                            Text(busyContentID == contentID ? "Linking…" : "Link post to campaign")
                            Spacer()
                        }
                        .font(.footnote.weight(.semibold)).foregroundStyle(accent)
                        .frame(minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(busyContentID != nil || busyConnectionID != nil
                                                  || pendingLink != nil || linkStoreFailed || !canUseCandidates)
                } else {
                    Text(permissionMessage)
                        .font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .background(surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(
                dark
                    ? AnyShapeStyle(CosignTheme.darkSoftBorder)
                    : AnyShapeStyle(CosignTheme.contentGlassBorder),
                lineWidth: 1
            ))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("creator-campaign-post.\(post.id)")
    }

    @ViewBuilder private func postHeading(_ post: CreatorCampaignPostCandidate) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                Text(post.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                if post.isLinked {
                    linkedPostStatus(post)
                }
                postSupplementaryMetadata(post)
            }
        } else {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(post.displayTitle)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    postSupplementaryMetadata(post)
                }
                Spacer(minLength: 6)
                if post.isLinked {
                    linkedPostStatus(post)
                }
            }
        }
    }

    @ViewBuilder private func postSupplementaryMetadata(_ post: CreatorCampaignPostCandidate) -> some View {
        if post.platform == "youtube", let publishedDate = post.publishedDate {
            Text("Published \(publishedDate.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(muted)
        }
        if let url = post.provider_content_url.flatMap(URL.init(string:)) {
            Link("Open post on \(post.platformName)", destination: url)
                .font(.footnote.weight(.medium)).foregroundStyle(accent)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        if post.isLinked && !post.has_video_list_scope {
            Text("Saved match · post access unavailable")
                .font(.caption).foregroundStyle(muted)
        } else if post.isLinked && !post.is_in_latest_sync {
            Text("Saved match · outside the latest sync")
                .font(.caption).foregroundStyle(muted)
        }
    }

    private func linkedPostStatus(_ post: CreatorCampaignPostCandidate) -> some View {
        Text(post.is_late ? "Late" : "Linked")
            .font(.caption.weight(.semibold))
            .foregroundStyle(post.is_late ? (dark ? CosignTheme.darkWarningInk : CosignTheme.warningInk) : (dark ? CosignTheme.darkSuccessInk : CosignTheme.successInk))
    }

    private func refreshButton(_ connectionID: UUID) -> some View {
        Button { Task { await refresh(connectionID) } } label: {
            HStack(spacing: 8) {
                if busyConnectionID == connectionID { ProgressView().controlSize(.small) }
                Text(busyConnectionID == connectionID ? "Syncing \(platformName)…" : "Refresh \(platformName) posts")
                Spacer()
                Image(systemName: "arrow.clockwise")
            }
            .font(.footnote.weight(.semibold)).foregroundStyle(accent)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(isPostOperationActive || !canUseCandidates)
    }

    private func stateCard<Actions: View>(_ title: String, detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            actions()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @MainActor private func hideCandidatesForBackground() {
        reloadRequestID = UUID()
        rows = []
        needsFreshAccess = true
        loading = false
        failed = false
        message = nil
    }

    @MainActor private func watchVisibleCandidateStatus() async {
        guard scenePhase == .active, !Task.isCancelled else { return }
        if !isPostOperationActive {
            await reload(preserveMessage: true)
            if await checkSavedTikTokSetup() { attemptedOpeningSync = true }
            if !attemptedOpeningSync, refreshOnOpen, scenePhase == .active, !Task.isCancelled {
                attemptedOpeningSync = true
                await refreshStaleSelectedAccountIfNeeded()
            }
        }
        while !Task.isCancelled {
            do {
                try await Task.sleep(for: CreatorCampaignPostAccessPolicy.visibleReadInterval)
            } catch { return }
            guard scenePhase == .active, !Task.isCancelled else { return }
            if !isPostOperationActive, !loading { await reload(preserveMessage: true) }
        }
    }

    @MainActor private func reload(preserveMessage: Bool = false) async {
        guard scenePhase != .background, !Task.isCancelled else { return }
        guard isCurrentSession else {
            closeForAuthChange()
            return
        }
        let request = UUID()
        reloadRequestID = request
        loading = true
        var requestOwnerID: UUID?
        defer { if reloadRequestID == request { loading = false } }
        do {
            let client = try CosignBackend.client
            let session = try await client.auth.session
            guard reloadRequestID == request, !Task.isCancelled else { return }
            guard EmailAuthService.recoveryIdentity(session) == route.session, isCurrentSession else {
                closeForAuthChange()
                return
            }
            requestOwnerID = session.user.id
            guard isCurrentCandidateRead(request, ownerID: requestOwnerID) else { return }
            if ownerID != session.user.id {
                rows = []
                pendingLink = nil
                linkStoreFailed = false
                needsFreshAccess = true
            }
            ownerID = session.user.id
            signedOut = false
            do {
                pendingLink = try CreatorCampaignPostLinkAttemptStore.load(
                    dealID: route.dealID, platform: platform, ownerID: session.user.id
                )
                linkStoreFailed = false
            } catch {
                pendingLink = nil
                linkStoreFailed = true
            }
            let loadedRows = try await CreatorCampaignPostTrackingService.list(
                dealID: route.dealID,
                platform: platform,
                expectedSession: route.session
            )
            guard isCurrentCandidateRead(request, ownerID: requestOwnerID),
                  ownerID == session.user.id else { return }
            rows = loadedRows
            failed = false
            accessDenied = false
            needsFreshAccess = false
            if linkStoreFailed {
                message = "Couldn’t read the saved link on this device. Try refreshing."
                messageIsError = true
            } else if !preserveMessage {
                message = nil
                messageIsError = false
            }
        } catch let error as AuthError where error == .sessionMissing {
            guard isCurrentCandidateRead(request, ownerID: requestOwnerID) else { return }
            ownerID = nil
            rows = []
            pendingLink = nil
            failed = false
            signedOut = true
            accessDenied = false
            needsFreshAccess = true
            message = nil
            return
        } catch CreatorCampaignCalendarError.accountChanged {
            guard isCurrentCandidateRead(request, ownerID: nil) else { return }
            ownerID = nil
            rows = []
            pendingLink = nil
            failed = true
            signedOut = false
            accessDenied = false
            needsFreshAccess = true
            message = nil
            return
        } catch {
            guard isCurrentCandidateRead(request, ownerID: requestOwnerID) else { return }
            let serverError = error as? PostgrestError
            if CreatorCampaignPostAccessPolicy.isDenied(errorCode: serverError?.code, errorMessage: serverError?.message) {
                rows = []
                accessDenied = true
                needsFreshAccess = true
                failed = false
                message = nil
            } else {
                failed = true
            }
        }
        if busyContentID == nil, let pendingLink, let ownerID {
            let late: Bool?
            if let linked = linkedReadback(for: pendingLink) {
                late = linked.is_late
            } else {
                let receipt = try? await CreatorCampaignPostTrackingService.receipt(
                    for: pendingLink, expectedSession: route.session
                )
                late = receipt?.is_late
            }
            guard isCurrentCandidateRead(request, ownerID: ownerID), self.pendingLink == pendingLink else { return }
            if let late {
                confirmSavedLink(pendingLink, ownerID: ownerID, late: late)
            }
        }
    }

    private func isCurrentCandidateRead(_ request: UUID, ownerID: UUID?) -> Bool {
        reloadRequestID == request && scenePhase != .background && !Task.isCancelled && isCurrentSession
            && (ownerID == nil || ownerID == route.ownerID)
    }

    @MainActor private func refreshStaleSelectedAccountIfNeeded() async {
        guard ownerID != nil, canUseCandidates, canSyncPosts,
              let stale = rows.first(where: { row in
                  CreatorCampaignPostRefreshPolicy.shouldRefreshAutomatically(
                      hasVideoListScope: row.has_video_list_scope,
                      connectionState: row.connection_state,
                      syncState: row.sync_state,
                      lastSuccessAt: row.last_success_at.flatMap(CreatorDealPageRules.timestamp)
                  )
              }) else {
            return
        }
        await refresh(stale.connection_id, automatically: true)
    }

    @MainActor private func refresh(_ connectionID: UUID, automatically: Bool = false) async {
        guard let ownerID, canUseCandidates, !isPostOperationActive,
              rows.contains(where: { $0.connection_id == connectionID && $0.has_video_list_scope }) else { return }
        guard canSyncPosts else {
            message = permissionMessage
            messageIsError = false
            return
        }
        let request = UUID()
        operationID = request
        busyConnectionID = connectionID
        message = nil
        defer { if operationID == request { busyConnectionID = nil } }
        do {
            let count = try await CreatorCampaignPostTrackingService.refresh(
                dealID: route.dealID,
                connectionID: connectionID,
                platform: platform,
                expectedSession: route.session
            )
            guard operationID == request, self.ownerID == ownerID, isCurrentSession, !Task.isCancelled else { return }
            await reload()
            guard operationID == request, self.ownerID == ownerID, isCurrentSession, !Task.isCancelled else { return }
            guard canUseCandidates else { return }
            if !automatically {
                let coverageState = rows.first(where: { $0.connection_id == connectionID })?.sync_state
                message = coverageState == "partial"
                    ? (platform == "instagram"
                        ? "Cosign refreshed \(count) Instagram posts. Older posts may be outside the 200-post window."
                        : platform == "youtube"
                            ? "Cosign refreshed \(count) public YouTube videos. Older videos may be outside the 200-video window."
                            : "TikTok returned \(count) recent posts. Older posts may be outside the feed window.")
                    : "\(platformName) returned \(count) recent public posts."
                messageIsError = false
            }
        } catch {
            guard operationID == request, self.ownerID == ownerID, isCurrentSession, !Task.isCancelled else { return }
            let performanceError = error as? CreatorPerformanceServiceError
            if platform == "tiktok", performanceError?.confirmsAuthorizationLoss == true {
                rows.removeAll { $0.connection_id == connectionID && !$0.isLinked && $0.hasPost }
            }
            await reload()
            guard operationID == request, self.ownerID == ownerID, isCurrentSession, !accessDenied else { return }
            if let calendarError = error as? CreatorCampaignCalendarError {
                message = calendarError.userMessage(platform: platform, platformName: platformName)
            } else if let performanceError {
                message = performanceError.recoveryMessage(context: .campaignPosts)
            } else {
                message = "\(platformName) posts couldn’t refresh. Check the account’s post access and try again."
            }
            messageIsError = true
        }
    }

    @MainActor private func checkSavedTikTokSetup() async -> Bool {
        guard platform == "tiktok", canRequestPostAccess, canUseCandidates, !isPostOperationActive,
              let ownerID, let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == ownerID,
              identity.sessionID != nil else { return false }
        let selectedIDs = Set(rows.map(\.connection_id))
        guard !selectedIDs.isEmpty else { return false }
        let request = UUID()
        operationID = request
        connecting = true
        defer { if operationID == request { connecting = false } }
        let result = await NativeTikTokConnectionService.resumeSavedSetup(
            scope: .campaign(route.dealID), expectedOwnerID: ownerID, allowedTargetIDs: selectedIDs
        )
        guard !Task.isCancelled, canUseCandidates, operationID == request, self.ownerID == ownerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return true }
        pendingTikTokSession = result == .completionUnconfirmed ? identity : nil
        if case .recoveredConnection(let connectionID) = result, selectedIDs.contains(connectionID) {
            await reload()
            guard !Task.isCancelled, canUseCandidates, operationID == request, self.ownerID == ownerID,
                  EmailAuthService.activeRecoveryIdentity == identity,
                  rows.contains(where: { $0.connection_id == connectionID && $0.has_video_list_scope }) else { return true }
            message = "TikTok access was confirmed for this campaign. Refresh posts when you’re ready."
            messageIsError = false
        }
        return result != nil
    }

    @MainActor private func discardSavedTikTokSetup() {
        guard canUseCandidates, !isPostOperationActive, hasPendingTikTokSetup, let ownerID,
              NativeTikTokConnectionService.discardSavedSetup(scope: .campaign(route.dealID), expectedOwnerID: ownerID)
        else { return }
        pendingTikTokSession = nil
        message = nil
    }

    @MainActor private func enablePostAccess(connectionID: UUID) async {
        guard canUseCandidates, !isPostOperationActive, !hasPendingTikTokSetup, let ownerID,
              let identity = EmailAuthService.activeRecoveryIdentity, identity.ownerID == ownerID,
              rows.contains(where: { $0.connection_id == connectionID && !$0.has_video_list_scope }) else { return }
        let request = UUID()
        operationID = request
        connecting = true
        message = nil
        defer { if operationID == request { connecting = false } }
        let connected: Bool
        if platform == "instagram" {
            let outcome = await NativeInstagramConnectionService.connect(expectedOwnerID: ownerID)
            guard operationID == request, self.ownerID == ownerID else { return }
            switch outcome {
            case .connected, .recoveredConnection:
                connected = true
            case .completionUnconfirmed:
                await reload()
                guard operationID == request, self.ownerID == ownerID else { return }
                message = "Cosign couldn’t confirm Instagram access yet. Check the account selected for this campaign before trying again."
                messageIsError = false
                return
            case .cancelled:
                message = "Instagram setup was cancelled. No account settings were changed."
                messageIsError = false
                return
            case .signInRequired:
                message = "Sign in again before changing Instagram post access."
                messageIsError = true
                return
            case .unavailable:
                message = "Instagram post access isn’t available until Meta review and provider setup are complete."
                messageIsError = true
                return
            case .failed:
                message = "Instagram couldn’t update post access. Try again."
                messageIsError = true
                return
            }
        } else if platform == "youtube" {
            let outcome = await NativeYouTubeConnectionService.connect(
                forCampaignDealID: route.dealID, expectedOwnerID: ownerID
            )
            guard operationID == request, self.ownerID == ownerID else { return }
            switch outcome {
            case .connected(let confirmedConnectionID):
                guard confirmedConnectionID == connectionID else {
                    message = "Cosign couldn’t confirm post access for the YouTube account selected for this campaign."
                    messageIsError = true
                    return
                }
                connected = true
            case .cancelled:
                message = "YouTube setup was cancelled. No account settings were changed."
                messageIsError = false
                return
            case .chooseChannel(let selection):
                let expectedName = rows.first(where: { $0.connection_id == connectionID })?.account_display_name ?? ""
                let matching = selection.channels.filter {
                    $0.display_name.localizedCaseInsensitiveCompare(expectedName) == .orderedSame
                }
                guard matching.count == 1 else {
                    await NativeYouTubeConnectionService.cancelChannelSelection(selection)
                    message = matching.isEmpty
                        ? "The Google account doesn’t manage the YouTube channel selected for this campaign. Your current connection is unchanged."
                        : "Cosign couldn’t uniquely match the campaign’s YouTube channel. Your current connection is unchanged."
                    messageIsError = true
                    return
                }
                youtubeChannelSelection = CreatorYouTubePostAccessSelection(
                    selection: NativeYouTubePendingChannelSelection(
                        state: selection.state,
                        ownerID: selection.ownerID,
                        channels: matching
                    ),
                    connectionID: connectionID
                )
                message = "Choose the YouTube channel already selected for this campaign."
                messageIsError = false
                return
            case .channelRequired:
                message = "This Google account doesn’t have a YouTube channel. Use an account with access to a channel, then try again."
                messageIsError = true
                return
            case .selectedChannelUnavailable:
                message = "This Google account doesn’t manage the YouTube channel selected for this campaign. Connect the correct account or update the campaign’s selected channel."
                messageIsError = true
                return
            case .selectionMismatch, .selectionUnconfirmed:
                message = "Check the YouTube account selected for this campaign before trying again."
                messageIsError = true
                return
            case .completionUnconfirmed:
                await reload()
                guard operationID == request, self.ownerID == ownerID else { return }
                message = "Cosign couldn’t confirm YouTube access yet. Check the account selected for this campaign before trying again."
                messageIsError = false
                return
            case .signInRequired:
                message = "Sign in again before changing YouTube access."
                messageIsError = true
                return
            case .providerSetupRequired:
                message = "YouTube isn’t enabled for this environment yet. Try again after provider setup is complete. No post link was saved."
                messageIsError = true
                return
            case .unavailable:
                message = "YouTube post matching is off in this build. No post link was saved."
                messageIsError = true
                return
            case .failed:
                message = "YouTube couldn’t update post access. Try again."
                messageIsError = true
                return
            }
        } else {
            let outcome = await NativeTikTokConnectionService.connectForPerformance(
                targetConnectionID: connectionID, campaignDealID: route.dealID, expectedOwnerID: ownerID
            )
            guard operationID == request, self.ownerID == ownerID,
                  EmailAuthService.activeRecoveryIdentity == identity else { return }
            switch outcome {
            case .connected:
                connected = true
            case .recoveredConnection(let recoveredID):
                guard recoveredID == connectionID else { return }
                await reload()
                guard canUseCandidates, operationID == request, self.ownerID == ownerID,
                      EmailAuthService.activeRecoveryIdentity == identity,
                      rows.contains(where: { $0.connection_id == recoveredID && $0.has_video_list_scope }) else { return }
                message = "TikTok access was confirmed for this campaign. Refresh posts when you’re ready."
                messageIsError = false
                return
            case .cancelled:
                message = "TikTok setup was cancelled. No account settings were changed."
                messageIsError = false
                return
            case .signInRequired:
                message = "Sign in again before changing TikTok post access."
                messageIsError = true
                return
            case .unavailable:
                message = "TikTok post access isn’t available here yet."
                messageIsError = true
                return
            case .accountMismatch:
                message = "TikTok signed in as a different account. No post access changed; choose the account selected for this campaign and try again."
                messageIsError = true
                return
            case .completionUnconfirmed:
                await reload()
                guard canUseCandidates, operationID == request, self.ownerID == ownerID,
                      EmailAuthService.activeRecoveryIdentity == identity else { return }
                pendingTikTokSession = identity
                message = "TikTok sign-in returned. Check the selected account’s post access before trying again."
                messageIsError = false
                return
            case .failed:
                message = "TikTok couldn’t update post access. Try again."
                messageIsError = true
                return
            }
        }
        guard connected else { return }
        await reload()
        guard operationID == request, self.ownerID == ownerID,
              EmailAuthService.activeRecoveryIdentity == identity else { return }
        guard !failed else { return }
        let authorized = rows.first(where: { $0.connection_id == connectionID && $0.has_video_list_scope })
        if let authorized {
            connecting = false
            await refresh(authorized.connection_id)
        } else {
            message = "\(platformName) access was updated. Confirm that the account selected for this deal now has post access."
            messageIsError = false
        }
    }

    @MainActor private func link(_ post: CreatorCampaignPostCandidate, contentID: String) async {
        guard let ownerID, pendingLink == nil, !linkStoreFailed, busyContentID == nil,
              busyConnectionID == nil, !connecting, canUseCandidates else { return }
        guard canCreatePostLinks else {
            message = permissionMessage
            messageIsError = false
            return
        }
        let attempt = CreatorCampaignPostLinkAttempt(
            dealID: route.dealID, connectionID: post.connection_id,
            contentID: contentID, platform: platform, requestID: UUID()
        )
        guard rows.contains(where: { attempt.matches($0) && $0.canLinkFromCurrentFeed }),
              isCurrentSession else { return }
        do {
            try CreatorCampaignPostLinkAttemptStore.save(attempt, ownerID: ownerID)
            pendingLink = attempt
        } catch {
            linkStoreFailed = true
            message = "Couldn’t save this link on this device. Refresh and try again."
            messageIsError = true
            return
        }
        await performLink(attempt, ownerID: ownerID, retry: false)
    }

    @MainActor private func checkSavedLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) async {
        guard canCheckSavedLink, !isPostOperationActive, !loading, pendingLink == attempt,
              self.ownerID == ownerID else { return }
        let request = UUID()
        operationID = request
        busyContentID = attempt.contentID
        message = nil
        defer { if operationID == request { busyContentID = nil } }
        do {
            let receipt = try await CreatorCampaignPostTrackingService.receipt(
                for: attempt, expectedSession: route.session, requireEndpoint: true
            )
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            if let receipt {
                confirmSavedLink(attempt, ownerID: ownerID, late: receipt.is_late)
            } else {
                message = "Cosign hasn’t confirmed this link yet. You can retry when the original account and post are available."
                messageIsError = false
            }
        } catch {
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            message = "Couldn’t check the saved link. Try checking again."
            messageIsError = true
        }
    }

    @MainActor private func performLink(
        _ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID, retry: Bool
    ) async {
        guard canRetryLink(attempt), pendingLink == attempt, !isPostOperationActive,
              self.ownerID == ownerID else { return }
        let request = UUID()
        operationID = request
        busyContentID = attempt.contentID
        message = nil
        defer { if operationID == request { busyContentID = nil } }
        do {
            if retry {
                let saved = try await CreatorCampaignPostTrackingService.receipt(for: attempt, expectedSession: route.session)
                guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
                if let saved {
                    confirmSavedLink(attempt, ownerID: ownerID, late: saved.is_late)
                    return
                }
                await reload()
                guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
                if let linked = linkedReadback(for: attempt) {
                    confirmSavedLink(attempt, ownerID: ownerID, late: linked.is_late)
                    return
                }
                guard canCreatePostLinks else {
                    message = permissionMessage
                    messageIsError = false
                    return
                }
                guard canRetryLink(attempt) else {
                    message = "The saved link couldn’t be confirmed. Its account and post must be available to retry."
                    messageIsError = true
                    return
                }
            }
            let receipt = try await CreatorCampaignPostTrackingService.link(attempt: attempt, expectedSession: route.session)
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            await reload()
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            confirmSavedLink(attempt, ownerID: ownerID, late: receipt.is_late)
        } catch {
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            let saved = try? await CreatorCampaignPostTrackingService.receipt(for: attempt, expectedSession: route.session)
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            await reload()
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            if let late = saved?.is_late ?? linkedReadback(for: attempt)?.is_late {
                confirmSavedLink(attempt, ownerID: ownerID, late: late)
            } else {
                message = "Couldn’t confirm the link. Its original request is saved on this device."
                messageIsError = true
            }
        }
    }

    private func isCurrentLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID, request: UUID) -> Bool {
        operationID == request && self.ownerID == ownerID && pendingLink == attempt
            && attempt.dealID == route.dealID && attempt.platform == platform && !Task.isCancelled
            && canCheckSavedLink
    }

    private func linkedReadback(for attempt: CreatorCampaignPostLinkAttempt) -> CreatorCampaignPostCandidate? {
        guard !failed, !needsFreshAccess, !accessDenied else { return nil }
        return rows.first {
            $0.deal_id == attempt.dealID && $0.platform == attempt.platform
                && CreatorCampaignPostLinkReconciliationPolicy.matchesServerReadback(
                    expectedConnectionID: attempt.connectionID, expectedContentID: attempt.contentID,
                    readbackConnectionID: $0.connection_id, readbackContentID: $0.provider_content_id,
                    isVerifiedLinked: $0.isLinked && $0.linkedDate != nil
                )
        }
    }

    @MainActor private func discardSavedLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) async {
        guard canUseCandidates, !isPostOperationActive, pendingLink == attempt,
              self.ownerID == ownerID else { return }
        let request = UUID()
        operationID = request
        busyContentID = attempt.contentID
        defer { if operationID == request { busyContentID = nil } }
        do {
            let receipt = try await CreatorCampaignPostTrackingService.receipt(
                for: attempt, expectedSession: route.session, requireEndpoint: true
            )
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            if let receipt {
                confirmSavedLink(attempt, ownerID: ownerID, late: receipt.is_late)
                return
            }
            await reload()
            guard isCurrentLink(attempt, ownerID: ownerID, request: request), canUseCandidates else { return }
            if let linked = linkedReadback(for: attempt) {
                confirmSavedLink(attempt, ownerID: ownerID, late: linked.is_late)
            } else {
                clearSavedLink(attempt, ownerID: ownerID)
            }
        } catch {
            guard isCurrentLink(attempt, ownerID: ownerID, request: request) else { return }
            message = "Cosign couldn’t verify the saved link. Check it again before discarding the retry."
            messageIsError = true
        }
    }

    @MainActor private func clearSavedLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID) {
        guard pendingLink == attempt, self.ownerID == ownerID, canCheckSavedLink else { return }
        do {
            try CreatorCampaignPostLinkAttemptStore.clear(attempt, ownerID: ownerID)
            pendingLink = nil
            message = nil
        } catch {
            message = "Couldn’t clear the saved retry. Try again."
            messageIsError = true
        }
    }

    @MainActor private func confirmSavedLink(_ attempt: CreatorCampaignPostLinkAttempt, ownerID: UUID, late: Bool) {
        guard pendingLink == attempt, canCheckSavedLink else { return }
        clearSavedLink(attempt, ownerID: ownerID)
        guard pendingLink == nil else { return }
        rows.removeAll { attempt.matches($0) && !$0.isLinked }
        message = late ? "Post linked. It was published after the campaign deadline."
            : "Post linked to this campaign. Brand review is still required."
        messageIsError = false
    }

    @MainActor private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, _) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            guard !isCurrentSession else { continue }
            closeForAuthChange()
            return
        }
    }

    @MainActor private func closeForAuthChange() {
        operationID = UUID()
        hideCandidatesForBackground()
        ownerID = nil
        pendingLink = nil
        youtubeChannelSelection = nil
        pendingTikTokSession = nil
        dismiss()
    }

    private func colorScheme(for value: CosignAppearance) -> ColorScheme? {
        switch value {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

struct BrandDealCreatorPostLink: Decodable, Identifiable, Sendable {
    let deal_id: UUID
    let tracking_eligible: Bool
    let provider_content_id: String?
    let provider_content_url: String?
    let published_at: String?
    let linked_at: String?
    let is_late: Bool
    let provider: String?

    var platform: String { provider ?? "tiktok" }
    var platformName: String { CreatorCampaignPostPlatform.displayName(platform) }
    var id: String { "\(platform):\(provider_content_id ?? "no-linked-post")" }
    var publishedDate: Date? { published_at.flatMap(CreatorDealPageRules.timestamp) }
    var linkedDate: Date? { linked_at.flatMap(CreatorDealPageRules.timestamp) }
    var hasPost: Bool { provider_content_id != nil }

    var isValid: Bool {
        guard tracking_eligible else { return false }
        guard let provider_content_id else {
            return provider_content_url == nil && published_at == nil && linked_at == nil
        }
        guard let rawURL = provider_content_url,
              CreatorCampaignPostPlatform.isValidContentURL(
                rawURL, contentID: provider_content_id, platform: platform
              ),
              let publishedDate, publishedDate <= Date(),
              let linkedDate, linkedDate <= Date() else { return false }
        return true
    }
}

private struct BrandDealCreatorPostLinksParameters: Encodable {
    let p_deal_id: UUID
}

private struct BrandDealCampaignPostNoticeParameters: Encodable {
    let p_notification_id: UUID
    let p_deal_id: UUID
    let p_workspace_id: UUID?
}

struct BrandDealCampaignPostNoticeTarget: Decodable {
    let platform: String
    let provider_content_id: String

    var isValid: Bool {
        CreatorCampaignPostPlatform.supported.contains(platform)
            && CreatorCampaignPostPlatform.isValidContentID(provider_content_id, platform: platform)
    }

    func matches(_ post: BrandDealCreatorPostLink, dealID: UUID) -> Bool {
        isValid && post.deal_id == dealID && post.platform == platform
            && post.provider_content_id == provider_content_id && post.isValid
    }
}

enum BrandDealCreatorPostLinksService {
    static func notifiedPost(
        notificationID: UUID, dealID: UUID, workspaceID: UUID, expectedUserID: UUID
    ) async throws -> BrandDealCreatorPostLink? {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedUserID,
              authClient.auth.currentSession?.user.id == expectedUserID else {
            throw CreatorCampaignCalendarError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let targets: [BrandDealCampaignPostNoticeTarget]
        do {
            targets = try await requestClient
                .rpc("get_my_scoped_brand_campaign_post_notice_target", params: BrandDealCampaignPostNoticeParameters(
                    p_notification_id: notificationID, p_deal_id: dealID, p_workspace_id: workspaceID
                )).execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" && !CosignBackend.isProduction {
            try Task.checkCancellation()
            guard authClient.auth.currentSession?.user.id == expectedUserID else {
                throw CreatorCampaignCalendarError.accountChanged
            }
            targets = try await requestClient
                .rpc("get_my_brand_campaign_post_notice_target", params: BrandDealCampaignPostNoticeParameters(
                    p_notification_id: notificationID, p_deal_id: dealID, p_workspace_id: nil
                )).execute().value
        }
        try Task.checkCancellation()
        guard authClient.auth.currentSession?.user.id == expectedUserID else {
            throw CreatorCampaignCalendarError.accountChanged
        }
        guard targets.count <= 1 else { throw CreatorCampaignCalendarError.invalidResponse }
        guard let target = targets.first else { return nil }
        guard target.isValid else { throw CreatorCampaignCalendarError.invalidResponse }

        let rpc: String
        switch target.platform {
        case "tiktok": rpc = "list_brand_deal_creator_post_links"
        case "instagram": rpc = "list_brand_deal_creator_instagram_post_links"
        case "youtube": rpc = "list_brand_deal_creator_youtube_post_links"
        default: throw CreatorCampaignCalendarError.invalidResponse
        }
        let posts: [BrandDealCreatorPostLink] = try await requestClient
            .rpc(rpc, params: BrandDealCreatorPostLinksParameters(p_deal_id: dealID))
            .eq("provider_content_id", value: target.provider_content_id)
            .execute().value
        try Task.checkCancellation()
        guard authClient.auth.currentSession?.user.id == expectedUserID else {
            throw CreatorCampaignCalendarError.accountChanged
        }
        guard posts.count <= 1, posts.allSatisfy({ target.matches($0, dealID: dealID) }) else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return posts.first
    }

    static func list(dealID: UUID, expectedUserID: UUID) async throws -> [BrandDealCreatorPostLink] {
        let authClient = try CosignBackend.client
        let session = try await authClient.auth.session
        guard session.user.id == expectedUserID else {
            throw CreatorCampaignCalendarError.accountChanged
        }
        let requestClient = try CosignBackend.client(accessToken: session.accessToken)
        let tiktokRows: [BrandDealCreatorPostLink] = try await requestClient
            .rpc("list_brand_deal_creator_post_links", params: BrandDealCreatorPostLinksParameters(
                p_deal_id: dealID
            ))
            .execute().value
        let instagramRows: [BrandDealCreatorPostLink] = try await requestClient
            .rpc("list_brand_deal_creator_instagram_post_links", params: BrandDealCreatorPostLinksParameters(
                p_deal_id: dealID
            ))
            .execute().value
        let youtubeRows: [BrandDealCreatorPostLink] = try await requestClient
            .rpc("list_brand_deal_creator_youtube_post_links", params: BrandDealCreatorPostLinksParameters(
                p_deal_id: dealID
            ))
            .execute().value
        let rows = tiktokRows + instagramRows + youtubeRows
        guard rows.count <= 50,
              rows.allSatisfy({ $0.deal_id == dealID && $0.isValid }),
              Set(rows.map(\.id)).count == rows.count,
              authClient.auth.currentSession?.user.id == expectedUserID else {
            throw CreatorCampaignCalendarError.invalidResponse
        }
        return rows
    }
}

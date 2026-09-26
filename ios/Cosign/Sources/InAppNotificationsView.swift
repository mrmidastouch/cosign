import SwiftUI
import UIKit

struct InAppNotificationBellLink: View {
    let role: CosignNotificationRole

    @State private var unreadCount: Int?
    @State private var countGeneration = 0

    var body: some View {
        NavigationLink {
            InAppNotificationsView(role: role)
        } label: {
            Image(systemName: "bell")
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .overlay(alignment: .topTrailing) {
                    if let unreadCount, unreadCount > 0 {
                        Text(unreadCount > 99 ? "99+" : "\(unreadCount)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .frame(minWidth: 19, minHeight: 19)
                            .background(CosignTheme.purple, in: Capsule())
                            .offset(x: 4, y: 1)
                    }
                }
        }
        .accessibilityLabel(unreadCount.map {
            "\(role == .creator ? "Creator" : "Brand") notifications, \($0) unread"
        } ?? "\(role == .creator ? "Creator" : "Brand") notifications")
        .onAppear { Task { await refreshCount() } }
        .onReceive(NotificationCenter.default.publisher(
            for: UIApplication.didBecomeActiveNotification
        )) { _ in Task { await refreshCount() } }
    }

    @MainActor private func refreshCount() async {
        countGeneration += 1
        let request = countGeneration
        let count = try? await InAppNotificationsService.unreadCount(role: role)
        if request == countGeneration { unreadCount = count }
    }
}

// Role-specific preview. The notification reader and exact target routes
// remain gated until the local RPC migrations are hosted and checked.
struct InAppNotificationsView: View {
    let role: CosignNotificationRole

    @Environment(\.colorScheme) private var colorScheme
    @State private var rows: [InAppNotificationRow] = []
    @State private var cursor: InAppNotificationCursor?
    @State private var unreadCount: Int?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var openingID: UUID?
    @State private var selected: CosignNotificationTarget?
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Notifications")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if let unreadCount {
                            Text("\(unreadCount) unread")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CosignTheme.purple)
                        }
                        if NotificationPreferencesPreviewConfiguration.enabled {
                            NavigationLink {
                                NotificationPreferencesView(role: role)
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 18, weight: .semibold))
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Notification preferences")
                        }
                    }
                    .padding(.bottom, 7)
                    content
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.vertical, 24)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(role == .creator ? "Creator notifications" : "Brand notifications")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $selected) { target in
            destination(for: target)
        }
        .task { await refresh() }
    }

    @ViewBuilder private var content: some View {
        if loading {
            status("Loading notifications…")
        } else if failed {
            VStack(spacing: 12) {
                status("Notifications couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
            }
        } else {
            if rows.isEmpty { status("No notifications yet.") }
            LazyVStack(spacing: 10) {
                ForEach(rows) { row in
                    Button { Task { await open(row) } } label: {
                        HStack(spacing: 12) {
                            Circle()
                                .fill(row.read_at == nil ? CosignTheme.purple : .clear)
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(title(for: row))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(ink)
                                Text(subtitle(for: row))
                                    .font(.caption).foregroundStyle(muted)
                            }
                            Spacer(minLength: 4)
                            Text(dateLabel(row.created_at))
                                .font(.caption2).foregroundStyle(muted)
                        }
                        .padding(15)
                        .background(surface, in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
                            dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash
                        ))
                    }
                    .buttonStyle(.plain)
                    .disabled(openingID != nil)
                    .accessibilityLabel("\(title(for: row)), \(row.read_at == nil ? "unread" : "read")")
                }
            }
            if cursor != nil {
                Button(loadingMore ? "Loading more…" :
                       moreFailed ? "Retry loading more" : "Load more") {
                    Task { await loadMore() }
                }
                .disabled(loadingMore)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CosignTheme.purple)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(surface, in: Capsule())
            }
        }
    }

    @ViewBuilder private func destination(for target: CosignNotificationTarget) -> some View {
        switch target {
        case .creatorMessage(let dealID):
            DealConversationView(dealID: dealID, counterpartyName: "Brand",
                                 campaignTitle: "Campaign", deliverablesRole: .creator)
        case .creatorFriendMessage(let profileID):
            CreatorFriendConversationView(profileID: profileID)
        case .creatorCircleInvite(let invitationID):
            CreatorCommunityView(initialCircleInvitationID: invitationID)
        case .creatorDeliverable(let dealID, let deliverableID):
            DealDeliverablesView(dealID: dealID, role: .creator, standalone: true,
                                 initialDeliverableID: deliverableID)
        case .creatorRoom(let campaignID, let dealID):
            CampaignRoomView(campaignID: campaignID, workspaceID: nil,
                             dealID: dealID)
        case .brandMessage(let dealID):
            DealConversationView(dealID: dealID, counterpartyName: "Creator",
                                 campaignTitle: "Campaign", deliverablesRole: .brand)
        case .brandDeliverable(let dealID, let deliverableID, _):
            DealDeliverablesView(dealID: dealID, role: .brand, standalone: true,
                                 initialDeliverableID: deliverableID)
        case .brandRoom(let campaignID, let workspaceID):
            CampaignRoomView(campaignID: campaignID, workspaceID: workspaceID,
                             dealID: nil)
        case .brandApplication(let applicationID, let campaignID, let workspaceID):
            BrandApplicantDeepLinkView(
                applicationID: applicationID, campaignID: campaignID,
                workspaceID: workspaceID
            )
        }
    }

    private func status(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 145)
            .multilineTextAlignment(.center)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func title(for row: InAppNotificationRow) -> String {
        switch row.event_type {
        case .privateMessage:
            role == .creator ? "New Brand message" : "New private reply"
        case .creatorFriendMessage: "New friend message"
        case .circleInvite: "Circle invitation"
        case .campaignAnnouncement: "Campaign announcement"
        case .campaignRoomMessage: "New campaign room message"
        case .applicationAccepted: "Your application was accepted"
        case .newApplication: "New campaign applicant"
        case .deliverableSubmitted: "Creator submitted a deliverable"
        case .revisionRequested: "Brand requested a revision"
        case .deliverableApproved: "Deliverable approved"
        }
    }

    private func subtitle(for row: InAppNotificationRow) -> String {
        switch row.event_type {
        case .privateMessage: "Open the private conversation"
        case .creatorFriendMessage: "Open your private friend conversation"
        case .circleInvite: "Review and respond to your Circle invitation"
        case .newApplication: "Review the application"
        case .deliverableSubmitted: "Review the submitted link"
        case .revisionRequested: "Open the deliverable and see Brand feedback"
        case .deliverableApproved: "Open the approved deliverable"
        case .campaignAnnouncement, .campaignRoomMessage, .applicationAccepted:
            "Open the campaign room"
        }
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        unreadCount = nil
        do {
            let result = try await InAppNotificationsService.list(role: role)
            guard request == generation else { return }
            rows = result.notifications
            cursor = result.nextCursor
            loading = false
            let badge = try? await InAppNotificationsService.unreadCount(role: role)
            if request == generation { unreadCount = badge }
        } catch {
            guard request == generation else { return }
            failed = true
            loading = false
        }
    }

    @MainActor private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        let request = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await InAppNotificationsService.list(role: role, before: cursor)
            guard request == generation else { return }
            let seen = Set(rows.map(\.id))
            rows += page.notifications.filter { !seen.contains($0.id) }
            self.cursor = page.nextCursor
        } catch {
            if request == generation { moreFailed = true }
        }
        if request == generation { loadingMore = false }
    }

    @MainActor private func open(_ row: InAppNotificationRow) async {
        guard openingID == nil, let target = row.target(for: role) else { return }
        openingID = row.id
        if row.read_at == nil {
            if let readAt = try? await InAppNotificationsService.markRead(id: row.id) {
                if let index = rows.firstIndex(where: { $0.id == row.id }) {
                    rows[index].read_at = readAt
                }
                unreadCount = unreadCount.map { max(0, $0 - 1) }
            }
        }
        selected = target
        openingID = nil
    }

    private func dateLabel(_ value: String) -> String {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
        return date?.formatted(date: .abbreviated, time: .shortened) ?? value
    }
}

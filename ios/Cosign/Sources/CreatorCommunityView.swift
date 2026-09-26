import SwiftUI

private enum CreatorFriendBucket: String, CaseIterable, Identifiable {
    case incoming
    case sent
    case friends

    var id: String { rawValue }
    var title: String {
        switch self {
        case .incoming: "Requests"
        case .sent: "Sent"
        case .friends: "Friends"
        }
    }
}

private enum CreatorCommunityRetry {
    case refreshList
    case search
    case loadMore

    var title: String {
        switch self {
        case .loadMore: "Try loading more"
        case .refreshList, .search: "Try again"
        }
    }
}

private enum CreatorCommunitySection: String, CaseIterable, Identifiable {
    case friends
    case circles

    var id: String { rawValue }
    var title: String {
        switch self {
        case .friends: "Friends"
        case .circles: "Circles"
        }
    }
}

enum CreatorCirclesAvailability {
    static var previewReady: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["COSIGN_ENABLE_CREATOR_COMMUNITY_PREVIEW"] as? String == "YES"
            && info["COSIGN_ENABLE_CREATOR_CIRCLES_PREVIEW"] as? String == "YES"
            && info["COSIGN_CREATOR_CIRCLES_SCHEMA_READY"] as? String == "YES"
    }
}

struct CreatorCommunityView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState private var unavailableInvitationFocused: Bool
    let initialCircleInvitationID: UUID?
    @State private var section: CreatorCommunitySection
    @State private var bucket: CreatorFriendBucket = .incoming
    @State private var connections: [CreatorFriendConnection] = []
    @State private var nextCursor: CreatorFriendCursor?
    @State private var loadingMore = false
    @State private var blocked: [CreatorBlockedProfile] = []
    @State private var results: [CreatorFriendProfile] = []
    @State private var handle = ""
    @State private var searchFeedback: String?
    @State private var canRetrySearch = false
    @State private var loading = true
    @State private var failed = false
    @State private var searching = false
    @State private var busy = false
    @State private var notice: String?
    @State private var noticeRetry: CreatorCommunityRetry?
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var linkAccent: Color {
        dark ? Color(red: 181.0 / 255, green: 167.0 / 255, blue: 1)
             : Color(red: 107.0 / 255, green: 84.0 / 255, blue: 210.0 / 255)
    }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    init(initialCircleInvitationID: UUID? = nil) {
        self.initialCircleInvitationID = initialCircleInvitationID
        _section = State(initialValue: initialCircleInvitationID != nil
            && CreatorCirclesAvailability.previewReady ? .circles : .friends)
    }

    private var friendsContent: some View {
        VStack(alignment: .leading, spacing: 18) {
            if initialCircleInvitationID != nil && !CreatorCirclesAvailability.previewReady {
                Text("This Circle invitation can’t be opened right now. Return to Notifications to check for updates.")
                    .font(.footnote).foregroundStyle(muted).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(15)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($unavailableInvitationFocused)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            searchCard
            if let searchFeedback {
                statusCard(searchFeedback, retry: canRetrySearch ? .search : nil)
            }
            if !results.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Search result").font(.headline).foregroundStyle(ink)
                    ForEach(results) { profile in searchResult(profile) }
                }
            }
            friendList
            if let notice { statusCard(notice, retry: noticeRetry) }
            safetyCard
        }
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            ZStack {
                (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("CREATOR TO CREATOR")
                                .font(.caption2.weight(.bold)).tracking(1.1)
                                .foregroundStyle(linkAccent)
                            Text("Community").font(.system(size: 32, weight: .bold))
                                .tracking(-0.7).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                            Text(section == .friends
                                ? "Find Creators by their exact Cosign username. Friend connections and messages stay private."
                                : "Join focused spaces where Creators share practical ideas and support.")
                                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 7) {
                            ForEach(CreatorCommunitySection.allCases) { item in
                                Button {
                                    guard item == .friends || CreatorCirclesAvailability.previewReady else { return }
                                    section = item
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(item.title).font(.footnote.weight(.semibold))
                                        if item == .circles && !CreatorCirclesAvailability.previewReady {
                                            Text("Coming later").font(.caption2)
                                        }
                                    }
                                    .foregroundStyle(section == item ? linkAccent : muted)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(section == item ? surface : .clear,
                                                in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(.plain)
                                .disabled(item == .circles && !CreatorCirclesAvailability.previewReady)
                                .accessibilityAddTraits(section == item ? .isSelected : [])
                            }
                        }
                        .accessibilityElement(children: .contain)
                        if CreatorCirclesAvailability.previewReady {
                            ZStack(alignment: .top) {
                                CreatorCirclesPanel(
                                    initialInvitationID: initialCircleInvitationID,
                                    onInvitationLocated: { invitationID in
                                        if reduceMotion {
                                            scrollProxy.scrollTo(invitationID, anchor: .center)
                                        } else {
                                            withAnimation(.easeInOut(duration: 0.25)) {
                                                scrollProxy.scrollTo(invitationID, anchor: .center)
                                            }
                                        }
                                    }
                                )
                                .opacity(section == .circles ? 1 : 0)
                                .frame(maxWidth: .infinity)
                                .frame(height: section == .circles ? nil : 0)
                                .clipped()
                                .allowsHitTesting(section == .circles)
                                .accessibilityHidden(section != .circles)
                                if section == .friends { friendsContent }
                            }
                        } else {
                            friendsContent
                        }
                    }
                    .frame(maxWidth: 650, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 30)
                }
            }
            .navigationTitle("Community")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .onAppear {
                if initialCircleInvitationID != nil && !CreatorCirclesAvailability.previewReady {
                    unavailableInvitationFocused = true
                }
                if section == .friends { Task { await refresh() } }
            }
            .onChange(of: bucket) { _, _ in
                guard section == .friends else { return }
                notice = nil
                noticeRetry = nil
                Task { await refresh() }
            }
            .onChange(of: section) { _, next in
                if next == .friends { Task { await refresh() } }
            }
        }
    }

    private var searchCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Find creators").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            HStack(spacing: 8) {
                TextField("@username", text: $handle)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await search() } }
                    .padding(.horizontal, 12).frame(minHeight: 46)
                    .background(dark ? CosignTheme.darkCanvas : Color.white,
                                in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityLabel("Cosign username")
                Button { Task { await search() } } label: {
                    if searching { ProgressView().tint(.white).frame(width: 72, height: 44) }
                    else { Text("Search").font(.footnote.weight(.bold)).frame(width: 72, height: 44) }
                }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                .disabled(searching || busy)
            }
            Text("Search matches one complete username. No contact list is uploaded.")
                .font(.caption2).foregroundStyle(muted)
        }
        .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var friendList: some View {
        VStack(alignment: .leading, spacing: 11) {
            Picker("Friend list", selection: $bucket) {
                ForEach(CreatorFriendBucket.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Friend list category")
            Text(bucketHeading).font(.headline).foregroundStyle(ink)
            if loading {
                HStack(spacing: 10) { ProgressView(); Text("Loading your \(bucket.title.lowercased())…") }
                    .font(.footnote).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: 74)
                    .background(surface, in: RoundedRectangle(cornerRadius: 15))
            } else if failed {
                statusCard("Your \(bucket.title.lowercased()) could not load.", retry: .refreshList)
            } else if connections.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(emptyHeading).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text(bucket == .friends
                        ? "Search for a Creator above to send your first request."
                        : "When there’s an update, it will appear here.")
                        .font(.footnote).foregroundStyle(muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(15)
                .background(surface, in: RoundedRectangle(cornerRadius: 15))
            } else {
                ForEach(connections) { connection in connectionRow(connection) }
                if nextCursor != nil {
                    Button(loadingMore ? "Loading…" : "Load more") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore || busy)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(linkAccent)
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
            }
        }
    }

    private var safetyCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Your privacy and safety").font(.headline).foregroundStyle(ink)
            Text("Friends never see private deals or payment details. Analytics require explicit per-friend consent. Direct messages stay between accepted friends.")
                .font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            if !blocked.isEmpty {
                Divider()
                Text("Blocked creators").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                ForEach(blocked) { person in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(person.display_name).font(.footnote.weight(.semibold)).foregroundStyle(ink)
                            Text("@\(person.handle)").font(.caption).foregroundStyle(muted)
                        }
                        Spacer()
                        Button("Unblock") { Task { await perform {
                            try await CreatorFriendsService.unblock(profileID: person.profile_id)
                        } } }
                            .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                    }
                }
            }
        }
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var bucketHeading: String {
        switch bucket {
        case .incoming: "Friend requests"
        case .sent: "Requests you’ve sent"
        case .friends: "Your friends"
        }
    }

    private var emptyHeading: String {
        switch bucket {
        case .incoming: "No new requests"
        case .sent: "No sent requests"
        case .friends: "Your friend list is ready"
        }
    }

    @ViewBuilder private func searchResult(_ profile: CreatorFriendProfile) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            friendIdentity(profile)
            HStack(spacing: 10) {
                NavigationLink {
                    CreatorFriendProfileView(profileID: profile.profile_id)
                } label: { Label("View profile", systemImage: "person.crop.circle") }
                    .font(.footnote.weight(.semibold)).foregroundStyle(linkAccent)
                    .frame(minHeight: 44)
                Spacer()
                if profile.friendship_state == "none" {
                    Button("Add friend") { Task { await perform {
                        try await CreatorFriendsService.sendRequest(profileID: profile.profile_id)
                    } } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                } else {
                    Text(friendStateLabel(profile.friendship_state))
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                }
            }
        }
        .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 15))
    }

    @ViewBuilder private func connectionRow(_ item: CreatorFriendConnection) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                CreatorFriendAvatar(
                    name: item.display_name, profileID: item.profile_id,
                    avatarPath: item.avatar_path, size: 44
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    Text("@\(item.handle)").font(.caption).foregroundStyle(muted)
                }
                Spacer(minLength: 4)
                NavigationLink {
                    CreatorFriendProfileView(profileID: item.profile_id)
                } label: { Image(systemName: "chevron.right").font(.footnote.weight(.bold)) }
                    .accessibilityLabel("View \(item.display_name)’s profile")
                    .frame(width: 44, height: 44)
            }
            if bucket == .incoming {
                HStack {
                    Button("Decline") { Task { await perform {
                        try await CreatorFriendsService.transition(
                            connectionID: item.connection_id, action: "decline", version: item.version)
                    } } }.buttonStyle(.bordered).frame(minHeight: 44)
                    Spacer()
                    Button("Accept") { Task { await perform {
                        try await CreatorFriendsService.transition(
                            connectionID: item.connection_id, action: "accept", version: item.version)
                    } } }.buttonStyle(.borderedProminent).tint(CosignTheme.purple).frame(minHeight: 44)
                }
            } else if bucket == .sent {
                Button("Cancel request") { Task { await perform {
                    try await CreatorFriendsService.transition(
                        connectionID: item.connection_id, action: "cancel", version: item.version)
                } } }.font(.footnote.weight(.semibold)).frame(minHeight: 44)
            } else {
                HStack {
                    NavigationLink {
                        CreatorFriendConversationView(profileID: item.profile_id)
                    } label: { Label("Message", systemImage: "bubble.left.and.bubble.right") }
                        .font(.footnote.weight(.semibold)).foregroundStyle(linkAccent)
                        .frame(minHeight: 44)
                    Spacer()
                    Text("Accepted friend").font(.caption).foregroundStyle(muted)
                }
            }
        }
        .padding(13).background(surface, in: RoundedRectangle(cornerRadius: 15))
    }

    private func friendIdentity(_ profile: CreatorFriendProfile) -> some View {
        HStack(spacing: 10) {
            CreatorFriendAvatar(
                name: profile.display_name, profileID: profile.profile_id,
                avatarPath: profile.avatar_path, size: 44
            )
            VStack(alignment: .leading, spacing: 3) {
                Text(profile.display_name).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text("@\(profile.handle)").font(.caption).foregroundStyle(muted)
            }
        }
    }

    private func statusCard(_ message: String, retry: CreatorCommunityRetry?) -> some View {
        VStack(spacing: 9) {
            Text(message).font(.footnote).foregroundStyle(muted).multilineTextAlignment(.center)
                .accessibilityAddTraits(.updatesFrequently)
            if let retry {
                Button(retry.title) { Task { await retryNotice(retry) } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
                    .disabled(busy || loading || loadingMore || searching)
            }
        }
        .frame(maxWidth: .infinity).padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 15))
        .accessibilityElement(children: .contain)
    }

    private func friendStateLabel(_ state: String) -> String {
        switch state {
        case "friends": "Already friends"
        case "incoming_pending": "Request waiting for you"
        case "outgoing_pending": "Request sent"
        default: "Creator"
        }
    }

    @MainActor private func search() async {
        guard !searching && !busy else { return }
        searching = true
        searchFeedback = nil
        canRetrySearch = false
        do {
            results = try await CreatorFriendsService.search(handle)
            if results.isEmpty {
                searchFeedback = "No published Creator with that username is available to connect."
            }
        } catch {
            searchFeedback = "Creator search could not load. Check the username and try again."
            canRetrySearch = true
        }
        searching = false
    }

    @MainActor private func retryNotice(_ action: CreatorCommunityRetry) async {
        notice = nil
        noticeRetry = nil
        switch action {
        case .refreshList: await refresh()
        case .search: searchFeedback = nil; await search()
        case .loadMore: await loadMore()
        }
    }

    @MainActor private func perform(_ action: () async throws -> Void) async {
        guard !busy else { return }
        busy = true
        notice = nil
        noticeRetry = nil
        searchFeedback = nil
        do {
            try await action()
            results = []
            await refresh()
        } catch {
            results = []
            notice = "This action could not be confirmed. Refresh the friend list and check its current state."
            noticeRetry = .refreshList
            await refresh()
        }
        busy = false
    }

    @MainActor private func refresh() async {
        generation += 1
        let request = generation
        loading = true
        failed = false
        do {
            async let page = CreatorFriendsService.page(bucket: bucket.rawValue)
            async let blockedRows = CreatorFriendsService.blocked()
            let (friends, blocks) = try await (page, blockedRows)
            guard request == generation else { return }
            connections = friends.connections
            nextCursor = friends.nextCursor
            blocked = blocks
        } catch {
            guard request == generation else { return }
            failed = true
        }
        loading = false
    }

    @MainActor private func loadMore() async {
        guard let nextCursor, !loadingMore, !busy else { return }
        notice = nil
        noticeRetry = nil
        loadingMore = true
        do {
            let page = try await CreatorFriendsService.page(
                bucket: bucket.rawValue, before: nextCursor)
            let known = Set(connections.map(\.connection_id))
            connections += page.connections.filter { !known.contains($0.connection_id) }
            self.nextCursor = page.nextCursor
        } catch {
            notice = "More friends could not load. Try again."
            noticeRetry = .loadMore
        }
        loadingMore = false
    }
}

struct CreatorFriendProfileView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var profile: CreatorFriendProfile?
    @State private var loading = true
    @State private var failed = false
    @State private var busy = false
    @State private var notice: String?
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var showReport = false
    @State private var analyticsSharing: CreatorFriendAnalyticsSharing?
    @State private var analyticsSharingFailed = false
    @State private var analyticsShareBusy = false
    @State private var analyticsShareAttempt: CreatorFriendAnalyticsShareAttempt?
    @State private var analyticsShareNotice: String?
    @State private var userID: UUID?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(spacing: 15) {
                    if loading {
                        ProgressView("Loading Creator profile…").frame(maxWidth: .infinity, minHeight: 180)
                    } else if failed || profile == nil {
                        Text("This Creator profile could not load.").font(.subheadline).foregroundStyle(muted)
                            .frame(maxWidth: .infinity, minHeight: 140)
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    } else if let profile {
                        VStack(spacing: 9) {
                            CreatorFriendAvatar(
                                name: profile.display_name, profileID: profile.profile_id,
                                avatarPath: profile.avatar_path, size: 90
                            )
                            Text(profile.display_name).font(.title2.weight(.bold)).foregroundStyle(ink)
                                .accessibilityAddTraits(.isHeader)
                            Text("@\(profile.handle)").font(.footnote).foregroundStyle(muted)
                            Text(profile.bio.flatMap { $0.isEmpty ? nil : $0 }
                                ?? "This Creator hasn’t added an introduction yet.")
                                .font(.subheadline).foregroundStyle(ink).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.top, 12)
                        }
                        .padding(18).frame(maxWidth: .infinity)
                        .background(surface, in: RoundedRectangle(cornerRadius: 19))
                        actionPanel(profile)
                        if profile.friendship_state == "friends" {
                            analyticsSharingPanel(profile)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Private by default").font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                            Text("Deal and payment details stay private. Analytics are shared only with explicit permission. Messages are available while you are accepted friends.")
                                .font(.footnote).foregroundStyle(muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(15)
                        .background(surface, in: RoundedRectangle(cornerRadius: 15))
                    }
                    if let notice {
                        Text(notice).font(.footnote).foregroundStyle(muted).padding(10)
                            .accessibilityAddTraits(.updatesFrequently)
                    }
                }
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
                .padding(18).padding(.bottom, 25)
            }
        }
        .navigationTitle("Creator profile")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await refresh() }
        .confirmationDialog("Remove this friend?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) { Task { await runProfileAction("remove") } }
        } message: { Text("Their private conversation will be unavailable until you reconnect.") }
        .confirmationDialog("Block this Creator?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block Creator", role: .destructive) { Task { await block() } }
        } message: { Text("Blocking also removes the friend connection and closes the conversation.") }
        .sheet(isPresented: $showReport) {
            CreatorFriendReportSheet(profileID: profileID)
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func actionPanel(_ profile: CreatorFriendProfile) -> some View {
        VStack(spacing: 9) {
            switch profile.friendship_state {
            case "none":
                Button("Add friend") { Task { await runProfileAction("send") } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
            case "incoming_pending":
                Button("Accept request") { Task { await runProfileAction("accept") } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                Button("Decline") { Task { await runProfileAction("decline") } }
                    .buttonStyle(.bordered)
            case "outgoing_pending":
                Button("Cancel request") { Task { await runProfileAction("cancel") } }
                    .buttonStyle(.bordered)
            case "friends":
                NavigationLink {
                    CreatorFriendConversationView(profileID: profile.profile_id)
                } label: {
                    Label("Message \(profile.display_name)", systemImage: "bubble.left.and.bubble.right")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
                }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                NavigationLink {
                    CreatorFriendSharedAnalyticsView(profileID: profile.profile_id)
                } label: {
                    Label("View shared analytics", systemImage: "chart.bar")
                        .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.bordered)
            default:
                EmptyView()
            }
            Menu {
                Button("Report Creator", systemImage: "exclamationmark.bubble") { showReport = true }
                if profile.friendship_state == "friends" {
                    Button("Remove friend", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
                        confirmRemove = true
                    }
                }
                Button("Block Creator", systemImage: "hand.raised", role: .destructive) {
                    confirmBlock = true
                }
            } label: {
                Label(profile.friendship_state == "friends" ? "Manage friendship" : "Safety options",
                      systemImage: "ellipsis.circle")
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.bordered)
        }
        .disabled(busy)
        .frame(maxWidth: .infinity).padding(15)
        .background(surface, in: RoundedRectangle(cornerRadius: 15))
    }

    @ViewBuilder private func analyticsSharingPanel(_ profile: CreatorFriendProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Analytics sharing").font(.headline).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if analyticsSharingFailed {
                Text("Sharing settings could not be confirmed. Refresh the profile to try again.")
                    .font(.footnote).foregroundStyle(muted)
                Button("Refresh sharing settings") { Task { await refresh() } }
                    .font(.footnote.weight(.semibold)).frame(minHeight: 44)
            } else if let analyticsSharing {
                Toggle("Share your analytics with \(profile.display_name)", isOn: Binding(
                    get: { analyticsSharing.shared_by_me },
                    set: { requested in Task { await setAnalyticsSharing(requested) } }
                ))
                .disabled(analyticsShareBusy || analyticsShareAttempt != nil)
                .font(.subheadline.weight(.semibold)).tint(CosignTheme.purple)
                Text(analyticsSharing.shared_by_me
                    ? "Sharing permission is on. Verified analytics are not connected yet, so no metrics are shown."
                    : "Sharing is off by default. Only this friend can see analytics you choose to share.")
                    .font(.footnote).foregroundStyle(muted)
                Text(analyticsSharing.shared_with_me
                    ? "\(profile.display_name) has chosen to share analytics with you. Verified metrics are not connected yet."
                    : "\(profile.display_name) has not chosen to share analytics with you.")
                    .font(.footnote).foregroundStyle(muted)
            } else {
                ProgressView("Checking sharing settings…")
                    .font(.footnote).foregroundStyle(muted)
            }
            if let analyticsShareAttempt {
                Text("Your last change is still unconfirmed.")
                    .font(.footnote).foregroundStyle(muted)
                Button(analyticsShareBusy ? "Checking…" : "Retry same setting") {
                    Task { await submitAnalyticsShare(analyticsShareAttempt) }
                }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                .frame(minHeight: 44).disabled(analyticsShareBusy)
            }
            if let analyticsShareNotice {
                Text(analyticsShareNotice).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 15))
    }

    @MainActor private func runProfileAction(_ action: String) async {
        guard let profile else { return }
        busy = true
        notice = nil
        do {
            if action == "send" {
                try await CreatorFriendsService.sendRequest(profileID: profileID)
            } else if let id = profile.connection_id, let version = profile.connection_version {
                try await CreatorFriendsService.transition(
                    connectionID: id, action: action, version: version)
            }
            await refresh()
        } catch {
            notice = "The friend connection changed or could not be reached. Refresh and try again."
            await refresh()
        }
        busy = false
    }

    @MainActor private func block() async {
        busy = true
        do {
            try await CreatorFriendsService.block(profileID: profileID)
            dismiss()
        } catch {
            if let blocked = try? await CreatorFriendsService.blocked(),
               blocked.contains(where: { $0.profile_id == profileID }) {
                dismiss()
            } else {
                notice = "The Creator could not be blocked. Refresh and try again."
                await refresh()
            }
        }
        busy = false
    }

    @MainActor private func refresh() async {
        loading = true
        failed = false
        profile = nil
        analyticsSharing = nil
        analyticsShareAttempt = nil
        analyticsSharingFailed = false
        analyticsShareNotice = nil
        do {
            let currentUserID = try await CosignBackend.client.auth.user().id
            userID = currentUserID
            profile = try await CreatorFriendsService.profile(profileID)
            guard let profile else {
                failed = true
                loading = false
                return
            }

            let savedAttempt = try CreatorFriendAnalyticsShareAttemptStore.load(
                userID: currentUserID, profileID: profileID
            )
            analyticsShareAttempt = savedAttempt
            if profile.friendship_state == "friends" {
                analyticsSharing = try await CreatorFriendsService.analyticsSharing(
                    profileID: profileID
                )
                if analyticsSharing == nil { analyticsSharingFailed = true }
                if savedAttempt != nil {
                    analyticsShareNotice = "Retry the same setting to confirm whether it reached the server."
                }
            } else {
                analyticsSharing = nil
                if let savedAttempt {
                    if clearAnalyticsShareAttempt(
                        userID: currentUserID,
                        attempt: savedAttempt
                    ) {
                        analyticsShareNotice = nil
                    } else {
                        notice = analyticsShareNotice
                    }
                }
            }
        } catch {
            if profile?.friendship_state == "friends" {
                analyticsSharingFailed = true
            } else if profile != nil {
                notice = "The saved analytics retry could not be checked. Refresh before changing this friendship."
            } else {
                failed = true
            }
        }
        loading = false
    }

    @MainActor private func clearAnalyticsShareAttempt(
        userID: UUID, attempt: CreatorFriendAnalyticsShareAttempt
    ) -> Bool {
        do {
            try CreatorFriendAnalyticsShareAttemptStore.clear(
                userID: userID, profileID: profileID
            )
            analyticsShareAttempt = nil
            return true
        } catch {
            analyticsShareAttempt = attempt
            analyticsShareNotice = "This device could not clear the saved retry safely. Retry the same setting to reconcile it."
            return false
        }
    }

    @MainActor private func setAnalyticsSharing(_ shared: Bool) async {
        guard !analyticsShareBusy, analyticsShareAttempt == nil,
              let userID, let analyticsSharing else { return }
        let attempt = CreatorFriendAnalyticsShareAttempt(
            profileID: profileID, requestID: UUID(),
            expectedVersion: analyticsSharing.my_version, shared: shared
        )
        await submitAnalyticsShare(attempt, userID: userID)
    }

    @MainActor private func submitAnalyticsShare(
        _ attempt: CreatorFriendAnalyticsShareAttempt, userID suppliedUserID: UUID? = nil
    ) async {
        guard !analyticsShareBusy else { return }
        let currentUserID: UUID
        do {
            if let suppliedUserID {
                currentUserID = suppliedUserID
            } else if let userID {
                currentUserID = userID
            } else {
                currentUserID = try await CosignBackend.client.auth.user().id
            }
            try CreatorFriendAnalyticsShareAttemptStore.save(attempt, userID: currentUserID)
        } catch {
            analyticsShareNotice = "This device could not securely save the retry details, so nothing was sent. Try again."
            return
        }
        userID = currentUserID
        analyticsShareAttempt = attempt
        analyticsShareBusy = true
        analyticsShareNotice = nil
        defer { analyticsShareBusy = false }
        do {
            let result = try await CreatorFriendsService.setAnalyticsSharing(attempt)
            guard result.shared == attempt.shared else {
                throw CreatorFriendsError.mismatchedResult
            }
            let cleared = clearAnalyticsShareAttempt(
                userID: currentUserID, attempt: attempt
            )
            if cleared {
                analyticsShareNotice = attempt.shared
                    ? "You chose to share analytics with this friend."
                    : "Analytics sharing with this friend is off."
            }
            analyticsSharing = try await CreatorFriendsService.analyticsSharing(profileID: profileID)
            if analyticsSharing == nil { analyticsSharingFailed = true }
        } catch {
            do {
                guard let latest = try await CreatorFriendsService.analyticsSharing(
                    profileID: profileID
                ) else {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharingFailed = true
                    if cleared {
                        analyticsShareNotice = "This friendship is no longer available for analytics sharing."
                    }
                    return
                }
                if latest.my_version > attempt.expectedVersion,
                   latest.shared_by_me == attempt.shared {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharing = latest
                    analyticsSharingFailed = false
                    if cleared {
                        analyticsShareNotice = "Your sharing preference is confirmed on the server."
                    }
                } else if latest.my_version != attempt.expectedVersion
                            || latest.shared_by_me != (analyticsSharing?.shared_by_me ?? false) {
                    let cleared = clearAnalyticsShareAttempt(
                        userID: currentUserID, attempt: attempt
                    )
                    analyticsSharing = latest
                    analyticsSharingFailed = false
                    if cleared {
                        analyticsShareNotice = "Sharing settings changed on another device. Review the current setting before changing it again."
                    }
                } else {
                    analyticsShareAttempt = attempt
                    analyticsShareNotice = "We couldn’t confirm this change. Retry the same setting or refresh the profile."
                }
            } catch {
                analyticsShareAttempt = attempt
                analyticsShareNotice = "We couldn’t confirm this change because the server could not be reached. Retry the same setting."
            }
        }
    }

}

private struct CreatorFriendAvatar: View {
    let name: String
    let profileID: UUID
    let avatarPath: String?
    let size: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @State private var avatarURL: URL?

    private var dark: Bool { colorScheme == .dark }

    var body: some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initials
                }
                .frame(width: size, height: size).clipShape(Circle())
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: profileID) {
            avatarURL = await PublishedProfileService.avatarURL(
                profileID: profileID, kind: .creator, path: avatarPath)
        }
    }

    private var initials: some View {
        let value = name.split(whereSeparator: \.isWhitespace).prefix(2)
            .compactMap(\.first).map(String.init).joined().uppercased()
        return Text(value.isEmpty ? "?" : value)
            .font(.system(size: size * 0.32, weight: .bold))
            .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.purple)
    }
}

private struct CreatorFriendReportSheet: View {
    let profileID: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var category = "harassment"
    @State private var details = ""
    @State private var requestID = UUID()
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Picker("Reason", selection: $category) {
                    Text("Harassment").tag("harassment")
                    Text("Spam").tag("spam")
                    Text("Impersonation").tag("impersonation")
                    Text("Unsafe content").tag("unsafe_content")
                    Text("Other").tag("other")
                }
                Section("Details") {
                    TextField("Optional details", text: $details, axis: .vertical)
                        .lineLimit(3...6).accessibilityLabel("Private report details")
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                Text("This report is private. Do not include passwords or payment information.")
                    .font(.caption).foregroundStyle(CosignTheme.muted)
            }
            .navigationTitle("Report Creator")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(sending ? "Sending…" : "Send report") { Task { await submit() } }
                        .disabled(sending || details.unicodeScalars.count > 2000)
                }
            }
        }
    }

    @MainActor private func submit() async {
        sending = true
        do {
            _ = try await CreatorFriendsService.report(
                profileID: profileID, category: category,
                details: details.trimmingCharacters(in: .whitespacesAndNewlines),
                requestID: requestID
            )
            dismiss()
        } catch {
            self.error = "Your report was not confirmed. Retry to check the same request."
        }
        sending = false
    }
}

private struct CreatorFriendSharedAnalyticsView: View {
    let profileID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @State private var profile: CreatorFriendProfile?
    @State private var sharing: CreatorFriendAnalyticsSharing?
    @State private var loading = true
    @State private var profileFailed = false
    @State private var sharingFailed = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("CREATOR TO CREATOR").font(.caption2.weight(.bold))
                        .tracking(1.1).foregroundStyle(CosignTheme.purple)
                    Text("Shared analytics").font(.system(size: 31, weight: .bold))
                        .tracking(-0.7).foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("Only analytics this Creator explicitly shares with you can appear here.")
                        .font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)

                    if loading {
                        ProgressView("Checking sharing permission…")
                            .frame(maxWidth: .infinity, minHeight: 110)
                    } else if profileFailed {
                        stateCard(
                            title: "Shared analytics couldn’t load.",
                            detail: "No analytics are shown. Retry to check the current permission."
                        )
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            .frame(minHeight: 44)
                    } else if let profile, profile.friendship_state == "friends" {
                        if sharingFailed {
                            stateCard(
                                title: "Sharing permission couldn’t be confirmed.",
                                detail: "No analytics are shown. Retry to check the current permission."
                            )
                            Button("Try again") { Task { await refresh() } }
                                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                                .frame(minHeight: 44)
                        } else if let sharing, sharing.shared_with_me {
                            stateCard(
                                title: "Verified metrics aren’t connected yet.",
                                detail: "\(profile.display_name) chose to share analytics with you, but Cosign doesn’t have a verified provider source to display metrics yet."
                            )
                        } else {
                            stateCard(
                                title: "Analytics haven’t been shared with you.",
                                detail: "This Creator’s sharing permission is off. No analytics are shown."
                            )
                        }
                    } else {
                        stateCard(
                            title: "Shared analytics aren’t available.",
                            detail: "This view is available only while you and the Creator are accepted friends. No analytics are shown."
                        )
                    }

                    Text("Campaign, deal, payment, and connected-account details stay private.")
                        .font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 560, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 22).padding(.bottom, 30)
            }
            .refreshable { await refresh() }
        }
        .navigationTitle("Shared analytics")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
    }

    private func stateCard(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(.footnote).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(
            dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash, lineWidth: 1
        ))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    @MainActor private func refresh() async {
        loading = true
        profileFailed = false
        sharingFailed = false
        profile = nil
        sharing = nil
        do {
            profile = try await CreatorFriendsService.profile(profileID)
            if let profile, profile.friendship_state == "friends" {
                do {
                    sharing = try await CreatorFriendsService.analyticsSharing(profileID: profileID)
                    sharingFailed = sharing == nil
                } catch {
                    sharingFailed = true
                }
            }
        } catch {
            profileFailed = true
        }
        loading = false
    }
}

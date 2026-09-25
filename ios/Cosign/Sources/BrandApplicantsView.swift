import SwiftUI
import Supabase

// REF-041/042 preview. Its read RPC remains local-only; release routing waits
// for hosted migration, account testing, and missing reference screenshots.
struct BrandApplicantsView: View {
    let campaignID: UUID
    let version: Int
    let title: String
    let kind: CosignCampaignType
    let initialApplicant: BrandApplicantRow?

    init(
        campaignID: UUID, version: Int, title: String,
        kind: CosignCampaignType, initialApplicant: BrandApplicantRow? = nil
    ) {
        self.campaignID = campaignID
        self.version = version
        self.title = title
        self.kind = kind
        self.initialApplicant = initialApplicant
    }

    @Environment(\.colorScheme) private var colorScheme
    @State private var query = ""
    @State private var search = ""
    @State private var filter: BrandApplicantFilter = .all
    @State private var applicants: [BrandApplicantRow] = []
    @State private var cursor: BrandApplicantCursor?
    @State private var loading = true
    @State private var failed = false
    @State private var loadingMore = false
    @State private var moreFailed = false
    @State private var generation = 0
    @State private var selected: BrandApplicantRow?
    @State private var openedInitialApplicant = false
    @State private var pendingPasses: [UUID: BrandPassAttempt] = [:]
    @State private var passErrors: [UUID: String] = [:]
    @State private var passBusyID: UUID?
    @State private var pendingAccepts: [UUID: BrandAcceptAttempt] = [:]
    @State private var acceptErrors: [UUID: String] = [:]
    @State private var acceptBusyID: UUID?
    @State private var decisionMessage: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(kindLabel) · \(title)")
                        .font(.caption.weight(.bold)).foregroundStyle(CosignTheme.purple)
                        .lineLimit(2)
                    Text("Applicants")
                        .font(.system(size: 30, weight: .bold))
                        .tracking(-0.9).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.top, 7)
                    Text("Review the people who applied to this campaign.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 6)
                    searchControls.padding(.top, 23)
                    filterControls.padding(.top, 15)
                    content.padding(.top, 20)
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 18)
                .padding(.top, 26)
                .padding(.bottom, 35)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("Applicants")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !openedInitialApplicant, let initialApplicant {
                openedInitialApplicant = true
                selected = initialApplicant
            }
        }
        .sheet(item: $selected) { applicant in
            BrandApplicantProfileSheet(
                applicant: applicant,
                passPending: pendingPasses[applicant.id] != nil,
                passBusy: passBusyID == applicant.id,
                passError: passErrors[applicant.id],
                acceptPending: pendingAccepts[applicant.id] != nil,
                acceptBusy: acceptBusyID == applicant.id,
                acceptError: acceptErrors[applicant.id],
                onPass: { Task { await sendPass(applicant, retry: false) } },
                onRetryPass: { Task { await sendPass(applicant, retry: true) } },
                onAccept: { Task { await sendAccept(applicant, retry: false) } },
                onRetryAccept: { Task { await sendAccept(applicant, retry: true) } },
                onReload: {
                    passErrors[applicant.id] = nil
                    acceptErrors[applicant.id] = nil
                    selected = nil
                    Task { await refresh() }
                }
            )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(26)
        }
        .task { await refresh() }
    }

    private var kindLabel: String {
        switch kind {
        case .tiktokShop: "TikTok Shop"
        case .ugc: "UGC"
        case .metaAds: "Meta Ads"
        }
    }

    private var searchControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("Search applicants")
                .font(.caption.weight(.semibold)).foregroundStyle(ink)
            HStack(spacing: 8) {
                TextField("Name or Cosign handle", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(applySearch)
                    .padding(.horizontal, 13)
                    .frame(minHeight: 46)
                    .background(surface, in: RoundedRectangle(cornerRadius: 14))
                Button("Search", action: applySearch)
                    .font(.caption.weight(.bold))
                    .frame(minHeight: 46)
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
            }
        }
    }

    private var filterControls: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                filterButton(.all, "All")
                filterButton(.toReview, "To review")
                filterButton(.accepted, "Accepted")
                filterButton(.passed, "Passed")
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Application status")
    }

    private func filterButton(_ value: BrandApplicantFilter, _ label: String) -> some View {
        Button(label) {
            guard filter != value else { return }
            filter = value
            Task { await refresh() }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(filter == value ? CosignTheme.purple : muted)
        .padding(.horizontal, 13)
        .frame(minHeight: 38)
        .background(filter == value ? CosignTheme.lavenderWash : surface, in: Capsule())
        .accessibilityAddTraits(filter == value ? .isSelected : [])
    }

    @ViewBuilder private var content: some View {
        if loading {
            panel("Loading applicants…")
        } else if failed {
            VStack(spacing: 13) {
                panel("Applicants couldn't load.")
                Button("Try again") { Task { await refresh() } }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        } else if applicants.isEmpty {
            panel("No applicants match this view.")
        } else {
            LazyVStack(spacing: 12) {
                if let decisionMessage {
                    Text(decisionMessage)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(applicants) { applicant in
                    applicantCard(applicant)
                }
                if cursor != nil {
                    Button(loadingMore ? "Loading more…" :
                           moreFailed ? "Retry loading more" : "Load more") {
                        Task { await loadMore() }
                    }
                    .disabled(loadingMore)
                    .buttonStyle(.bordered)
                    .tint(CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 46)
                }
            }
        }
    }

    private func applicantCard(_ applicant: BrandApplicantRow) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                Text(String((applicant.creator_display_name ?? "C").prefix(1)).uppercased())
                    .font(.headline.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(width: 42, height: 42)
                    .background(CosignTheme.lavenderWash, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(applicant.creator_display_name ?? "Creator profile unavailable")
                        .font(.headline).foregroundStyle(ink)
                    if let handle = applicant.creator_handle {
                        Text("@\(handle)").font(.caption).foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 5)
                Text(stateLabel(applicant.application_state))
                    .font(.caption2.weight(.bold)).foregroundStyle(CosignTheme.purple)
            }
            if let niches = applicant.creator_niches, !niches.isEmpty {
                Text(niches.joined(separator: " · "))
                    .font(.footnote).foregroundStyle(muted)
            }
            if let pitch = applicant.pitch, !pitch.isEmpty {
                Text("“\(pitch)”").font(.footnote).foregroundStyle(ink)
                    .lineLimit(3)
            }
            HStack {
                Text("Applied \(dateLabel(applicant.submitted_at))")
                    .font(.caption2).foregroundStyle(muted)
                Spacer()
                Button("View application") { selected = applicant }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.bordered).tint(CosignTheme.purple)
                    .frame(minHeight: 44)
            }
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18)
            .strokeBorder(CosignTheme.lavenderWash, lineWidth: 1))
    }

    private func panel(_ message: String) -> some View {
        Text(message).font(.subheadline).foregroundStyle(muted)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private func applySearch() {
        let next = String(query.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard next != search else { return }
        search = next
        Task { await refresh() }
    }

    private func refresh() async {
        generation += 1
        let current = generation
        loading = true
        failed = false
        applicants = []
        cursor = nil
        do {
            let page = try await BrandApplicantsService.list(
                campaignID: campaignID, version: version, filter: filter, search: search)
            guard current == generation else { return }
            applicants = page.applicants
            cursor = page.nextCursor
            loading = false
        } catch {
            guard current == generation else { return }
            failed = true
            loading = false
        }
    }

    private func loadMore() async {
        guard let cursor, !loadingMore else { return }
        let current = generation
        loadingMore = true
        moreFailed = false
        do {
            let page = try await BrandApplicantsService.list(
                campaignID: campaignID, version: version, filter: filter,
                search: search, before: cursor)
            guard current == generation else { return }
            let seen = Set(applicants.map(\.application_id))
            applicants += page.applicants.filter { !seen.contains($0.application_id) }
            self.cursor = page.nextCursor
        } catch {
            if current == generation { moreFailed = true }
        }
        if current == generation { loadingMore = false }
    }

    @MainActor private func sendPass(_ applicant: BrandApplicantRow, retry: Bool) async {
        guard passBusyID == nil, acceptBusyID == nil,
              pendingAccepts[applicant.id] == nil else { return }
        let attempt: BrandPassAttempt
        if retry {
            guard let original = pendingPasses[applicant.id] else { return }
            attempt = original
        } else {
            guard pendingPasses[applicant.id] == nil,
                  applicant.application_state == .submitted ||
                    applicant.application_state == .underReview else { return }
            attempt = BrandPassAttempt(
                applicationID: applicant.id,
                expectedState: applicant.application_state,
                requestID: UUID()
            )
            pendingPasses[applicant.id] = attempt
        }
        passBusyID = applicant.id
        passErrors[applicant.id] = nil
        do {
            if retry {
                _ = try await BrandApplicantsService.readState(
                    applicationID: applicant.id, campaignID: campaignID,
                    version: version
                )
            }
            _ = try await BrandApplicantsService.pass(attempt)
            pendingPasses[applicant.id] = nil
            passErrors[applicant.id] = nil
            decisionMessage = "Application passed."
            selected = nil
            await refresh()
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "P0001", "28000"]
                .contains(error.code) {
                pendingPasses[applicant.id] = nil
                passErrors[applicant.id] = error.code == "P0001"
                    ? "This application changed while you were reviewing it. Reload to see its current state."
                    : "The decision was rejected. Reload before trying again."
            } else {
                passErrors[applicant.id] =
                    "The decision may have saved. Retry the original decision to confirm it."
            }
        } catch {
            passErrors[applicant.id] =
                "The decision may have saved. Retry the original decision to confirm it."
        }
        passBusyID = nil
    }

    @MainActor private func sendAccept(_ applicant: BrandApplicantRow, retry: Bool) async {
        guard acceptBusyID == nil, passBusyID == nil,
              pendingPasses[applicant.id] == nil else { return }
        let attempt: BrandAcceptAttempt
        if retry {
            guard let original = pendingAccepts[applicant.id] else { return }
            attempt = original
        } else {
            guard pendingAccepts[applicant.id] == nil,
                  applicant.application_state == .submitted ||
                    applicant.application_state == .underReview else { return }
            attempt = BrandAcceptAttempt(
                applicationID: applicant.id,
                expectedState: applicant.application_state,
                requestID: UUID()
            )
            pendingAccepts[applicant.id] = attempt
        }
        acceptBusyID = applicant.id
        acceptErrors[applicant.id] = nil
        do {
            if retry {
                _ = try await BrandApplicantsService.readState(
                    applicationID: applicant.id, campaignID: campaignID,
                    version: version
                )
            }
            _ = try await BrandApplicantsService.accept(attempt)
            pendingAccepts[applicant.id] = nil
            acceptErrors[applicant.id] = nil
            decisionMessage = "Application accepted. Commercial terms are an unsent draft."
            selected = nil
            await refresh()
        } catch let error as PostgrestError {
            if ["22023", "23505", "42501", "P0001", "28000", "55000"]
                .contains(error.code) {
                pendingAccepts[applicant.id] = nil
                if error.code == "55000" {
                    acceptErrors[applicant.id] =
                        "This campaign is closed or has reached its accepted Creator limit. Reload to check it."
                } else if error.code == "P0001" {
                    acceptErrors[applicant.id] =
                        "This application changed while you were reviewing it. Reload to see its current state."
                } else {
                    acceptErrors[applicant.id] =
                        "The decision was rejected. Reload before trying again."
                }
            } else {
                acceptErrors[applicant.id] =
                    "The decision may have saved. Retry the original decision to confirm its deal."
            }
        } catch {
            acceptErrors[applicant.id] =
                "The decision may have saved. Retry the original decision to confirm its deal."
        }
        acceptBusyID = nil
    }
}

private struct BrandApplicantProfileSheet: View {
    let applicant: BrandApplicantRow
    let passPending: Bool
    let passBusy: Bool
    let passError: String?
    let acceptPending: Bool
    let acceptBusy: Bool
    let acceptError: String?
    let onPass: () -> Void
    let onRetryPass: () -> Void
    let onAccept: () -> Void
    let onRetryAccept: () -> Void
    let onReload: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var avatarURL: URL?
    @State private var confirmPass = false
    @State private var confirmAccept = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .frame(width: 44, height: 44)
                            .background(CosignTheme.lavenderWash, in: Circle())
                    }
                    .accessibilityLabel("Close application")
                }
                HStack(spacing: 14) {
                    if let avatarURL {
                        AsyncImage(url: avatarURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Circle().fill(CosignTheme.lavenderWash)
                        }
                        .frame(width: 65, height: 65).clipShape(Circle())
                    } else {
                        Text(String((applicant.creator_display_name ?? "C").prefix(1)).uppercased())
                            .font(.title2.weight(.bold)).foregroundStyle(CosignTheme.purple)
                            .frame(width: 65, height: 65)
                            .background(CosignTheme.lavenderWash, in: Circle())
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(applicant.creator_display_name ?? "Creator profile unavailable")
                            .font(.title2.weight(.bold)).foregroundStyle(ink)
                            .accessibilityAddTraits(.isHeader)
                        if let handle = applicant.creator_handle {
                            Text("@\(handle)").font(.subheadline).foregroundStyle(muted)
                        }
                        if let niches = applicant.creator_niches, !niches.isEmpty {
                            Text(niches.joined(separator: " · "))
                                .font(.caption).foregroundStyle(muted)
                        }
                    }
                }
                Text("\(stateLabel(applicant.application_state)) · Applied to version \(applicant.campaign_version)")
                    .font(.caption.weight(.bold)).foregroundStyle(CosignTheme.purple)
                if let pitch = applicant.pitch, !pitch.isEmpty {
                    section("Application note") { Text(pitch) }
                }
                if let bio = applicant.creator_bio, !bio.isEmpty {
                    section("Creator intro") { Text(bio) }
                }
                if let signature = applicant.creator_signature, !signature.isEmpty {
                    section("Creative signature") {
                        Text(signature.joined(separator: " · "))
                    }
                }
                if let experience = applicant.creator_experience, !experience.isEmpty {
                    section("Experience") { Text(experience) }
                }
                if let links = applicant.creator_work_example_urls, !links.isEmpty {
                    section("Work examples") {
                        ForEach(Array(links.enumerated()), id: \.offset) { index, value in
                            if let url = URL(string: value),
                               ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                                Link("View work example \(index + 1)", destination: url)
                                    .foregroundStyle(CosignTheme.purple)
                            }
                        }
                    }
                }
                section("Selected accounts") {
                    if applicant.selected_accounts.isEmpty {
                        Text("No account selected for this application.")
                    } else {
                        ForEach(applicant.selected_accounts, id: \.position) { account in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(platformLabel(account.platform)).fontWeight(.semibold)
                                Text(account.display_handle ?? "Handle unavailable")
                                Text(account.ownership_verified_at == nil ?
                                     "Ownership not verified" : "Ownership verified")
                                    .font(.caption)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(CosignTheme.lavenderWash.opacity(0.35),
                                        in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                Text("Performance data and selected reels are unavailable for this application.")
                    .font(.caption).foregroundStyle(muted)
                if applicant.application_state == .accepted {
                    Text("Accepted. A shared deal exists, and its commercial terms are an unsent draft.")
                        .font(.footnote).foregroundStyle(CosignTheme.purple)
                }
                if let acceptError {
                    Text(acceptError).font(.footnote).foregroundStyle(.red)
                }
                if let passError {
                    Text(passError).font(.footnote).foregroundStyle(.red)
                }
                if acceptPending {
                    Button(acceptBusy ? "Checking…" : "Retry original Accept decision", action: onRetryAccept)
                        .disabled(acceptBusy)
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(minHeight: 46)
                } else if passPending {
                    Button(passBusy ? "Checking…" : "Retry original Pass decision", action: onRetryPass)
                        .disabled(passBusy)
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .frame(minHeight: 46)
                } else if passError != nil || acceptError != nil {
                    Button("Reload applicants", action: onReload)
                        .buttonStyle(.bordered).tint(CosignTheme.purple)
                        .frame(minHeight: 46)
                } else if applicant.application_state == .submitted ||
                            applicant.application_state == .underReview {
                    if confirmAccept {
                        Text("Accept this Creator? This creates a deal and an unsent draft of the commercial terms. It does not send a contract.")
                            .font(.footnote).foregroundStyle(ink)
                        HStack {
                            Button("Keep reviewing") { confirmAccept = false }
                                .buttonStyle(.bordered)
                            Button(acceptBusy ? "Saving…" : "Confirm Accept", action: onAccept)
                                .disabled(acceptBusy)
                                .buttonStyle(.borderedProminent)
                        }
                        .tint(CosignTheme.purple)
                        .frame(minHeight: 46)
                    } else if confirmPass {
                        Text("Pass on this application? It will leave your review queue.")
                            .font(.footnote).foregroundStyle(ink)
                        HStack {
                            Button("Keep reviewing") { confirmPass = false }
                                .buttonStyle(.bordered)
                            Button(passBusy ? "Saving…" : "Confirm Pass", action: onPass)
                                .disabled(passBusy)
                                .buttonStyle(.borderedProminent)
                        }
                        .tint(CosignTheme.purple)
                        .frame(minHeight: 46)
                    } else {
                        Button("Accept application") { confirmAccept = true }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            .frame(minHeight: 46)
                        Button("Pass on application") { confirmPass = true }
                            .buttonStyle(.bordered).tint(CosignTheme.purple)
                            .frame(minHeight: 46)
                    }
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(20)
        }
        .background(surface.ignoresSafeArea())
        .task(id: applicant.id) {
            avatarURL = await BrandApplicantsService.avatarURL(for: applicant)
        }
    }

    private func section<Content: View>(
        _ title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title).font(.headline).foregroundStyle(ink)
            content().font(.subheadline).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 16)
        .overlay(alignment: .top) { CosignTheme.lavenderWash.frame(height: 1) }
    }

    private func platformLabel(_ platform: CosignSocialPlatform) -> String {
        switch platform {
        case .tiktok: "TikTok"
        case .tiktokShop: "TikTok Shop"
        case .instagram: "Instagram"
        case .facebook: "Facebook"
        case .youtube: "YouTube"
        }
    }
}

private func stateLabel(_ state: CosignApplicationState) -> String {
    switch state {
    case .submitted: "Submitted"
    case .underReview: "Under review"
    case .accepted: "Accepted"
    case .passed: "Passed"
    case .withdrawnByCreator: "Withdrawn"
    case .campaignClosed: "Campaign closed"
    }
}

private func dateLabel(_ value: String) -> String {
    let parser = ISO8601DateFormatter()
    parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    guard let date = parser.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
        return value
    }
    return date.formatted(date: .abbreviated, time: .omitted)
}

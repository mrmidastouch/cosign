import SwiftUI
import Supabase

struct DealDeliverablesView: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    var standalone = false
    var initialDeliverableID: UUID? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AccessibilityFocusState(for: .voiceOver) private var focusedDeliverableID: UUID?
    @State private var items: [DealDeliverable] = []
    @State private var drafts: [UUID: String] = [:]
    @State private var feedback: [UUID: String] = [:]
    @State private var pending: DealDeliverableSubmissionAttempt?
    @State private var userID: UUID?
    @State private var loading = true
    @State private var failed = false
    @State private var busyID: UUID?
    @State private var recoveryBlocked = false
    @State private var notice: String?

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    static func isEnabled(for role: DealDeliverableActorRole) -> Bool {
        let shared = enabled("COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW")
        switch role {
        case .creator:
            return shared && enabled("COSIGN_ENABLE_CREATOR_DEALS_PREVIEW") &&
                enabled("COSIGN_ENABLE_CREATOR_DEAL_WORKSPACE_PREVIEW")
        case .brand:
            return shared && enabled("COSIGN_ENABLE_BRAND_INBOX_PREVIEW")
        }
    }

    private static func enabled(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }

    var body: some View {
        Group {
            if Self.isEnabled(for: role) {
                if standalone {
                    ScrollViewReader { proxy in
                        ScrollView { panel }
                            .scrollIndicators(.hidden)
                            .onChange(of: items.map(\.id), initial: true) { _, _ in
                                guard let initialDeliverableID,
                                      items.contains(where: { $0.deliverable_id == initialDeliverableID })
                                else { return }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                    if reduceMotion {
                                        proxy.scrollTo(initialDeliverableID, anchor: .center)
                                    } else {
                                        withAnimation {
                                            proxy.scrollTo(initialDeliverableID, anchor: .center)
                                        }
                                    }
                                    focusedDeliverableID = initialDeliverableID
                                }
                            }
                    }
                } else {
                    panel
                }
            }
        }
        .navigationTitle(standalone ? "Deliverables" : "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: dealID) {
            guard Self.isEnabled(for: role) else { return }
            await refresh()
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(role == .creator ? "Your work" : "Campaign review")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                    Text("Deliverables")
                        .font(.headline).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                }
                Spacer()
                Button("Refresh") { Task { await refresh() } }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(CosignTheme.purple)
                    .disabled(loading || busyID != nil)
                    .frame(minHeight: 44)
            }

            if let notice {
                Text(notice)
                    .font(.footnote).foregroundStyle(CosignTheme.purple)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            if loading {
                state("Loading deliverables…")
            } else if failed {
                VStack(alignment: .leading, spacing: 9) {
                    state("Deliverables could not load. No action is confirmed until the saved state refreshes.")
                    Button("Try again") { Task { await refresh() } }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                }
            } else if recoveryBlocked {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A saved link retry could not be restored. Reload or discard it before starting another submission.")
                        .font(.footnote).foregroundStyle(muted)
                    Button("Discard saved retry") { discardSavedRetry() }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(CosignTheme.purple)
                        .disabled(busyID != nil)
                }
            } else if items.isEmpty {
                state("This deal’s pinned campaign version has no structured deliverable checklist.")
            } else {
                VStack(spacing: 12) {
                    ForEach(items) { item in itemCard(item) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .frame(maxWidth: 620)
        .frame(maxWidth: .infinity)
        .padding(.vertical, standalone ? 18 : 0)
        .padding(.horizontal, standalone ? 18 : 0)
    }

    private func itemCard(_ item: DealDeliverable) -> some View {
        let isPending = pending?.deliverableID == item.deliverable_id
        let blockedByPending = pending != nil && !isPending
        let busy = busyID == item.deliverable_id
        let latestFeedback = item.review_history.last(where: {
            $0.event == "revision_requested"
        })?.feedback

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Text("\(item.item_position)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(width: 28, height: 28)
                    .background(CosignTheme.lavenderWash, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityFocused($focusedDeliverableID, equals: item.deliverable_id)
                    Text(stateLabel(item))
                        .font(.caption.weight(.medium)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            if let instructions = item.instructions, !instructions.isEmpty {
                Text(instructions).font(.footnote).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let url = item.current_url,
               let safeURL = DealDeliverablesService.normalizedHTTPSLink(url)
                .flatMap({ URL(string: $0) }) {
                Link("Open version \(item.current_version) link ↗", destination: safeURL)
                    .font(.footnote.weight(.semibold))
                    .tint(CosignTheme.purple)
            }
            if !item.workflow_open && item.state != .approved {
                Text("Submission and review open when the signed deal is in progress.")
                    .font(.footnote).foregroundStyle(muted)
            }
            if role == .creator, item.state == .revisionRequested,
               let latestFeedback, !latestFeedback.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Brand feedback").font(.caption.weight(.semibold)).foregroundStyle(ink)
                    Text(latestFeedback).font(.footnote).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CosignTheme.lavenderWash.opacity(dark ? 0.35 : 1),
                            in: RoundedRectangle(cornerRadius: 12))
            }

            if role == .brand, item.workflow_open, canReview(item.state) {
                Button(busy ? "Opening review…" : "Review latest link") {
                    Task { await review(item, action: .begin) }
                }
                .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                .disabled(busyID != nil || blockedByPending)
            }
            if role == .brand, item.workflow_open, item.state == .inReview {
                TextField("Describe what should change", text: binding(for: item, in: $feedback), axis: .vertical)
                    .lineLimit(3...5).textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Revision feedback for \(item.title)")
                    .disabled(busyID != nil)
                HStack(spacing: 9) {
                    Button(busy ? "Sending…" : "Request revision") {
                        Task { await review(item, action: .revision) }
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(busyID != nil ||
                        (feedback[item.deliverable_id] ?? "")
                            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button("Approve") {
                        Task { await review(item, action: .approve) }
                    }
                    .buttonStyle(.bordered)
                    .disabled(busyID != nil)
                }
            }
            if item.review_started_at != nil { history(item) }

            if role == .creator, item.workflow_open, canSubmit(item.state) {
                TextField(item.current_version == 0 ? "Submission link" : "Replace link",
                          text: binding(for: item, in: $drafts))
                    .keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    .accessibilityLabel(item.current_version == 0
                        ? "Submission link for \(item.title)"
                        : "Replacement link for \(item.title)")
                    .disabled(busyID != nil || isPending || blockedByPending || recoveryBlocked)
                if isPending {
                    HStack(spacing: 9) {
                        Button(busy ? "Checking…" : "Retry same link") {
                            Task { await submit(item, retry: true) }
                        }
                        .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                        .disabled(busyID != nil)
                        Button("Discard retry", role: .cancel) { discardSavedRetry() }
                            .buttonStyle(.bordered)
                            .disabled(busyID != nil)
                    }
                } else {
                    Button(busy ? "Submitting…" : "Submit link") {
                        Task { await submit(item, retry: false) }
                    }
                    .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                    .disabled(busyID != nil || blockedByPending || recoveryBlocked)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas,
                    in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            dark ? Color.white.opacity(0.09) : CosignTheme.lavenderWash,
            lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
        .id(item.deliverable_id)
    }

    private func history(_ item: DealDeliverable) -> some View {
        DisclosureGroup("Submission and review history") {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(item.submission_history) { submission in
                    HStack {
                        if let url = URL(string: submission.url) {
                            Link("Open version \(submission.version)", destination: url)
                                .font(.caption.weight(.semibold))
                        } else {
                            Text("Version \(submission.version)").font(.caption.weight(.semibold))
                        }
                        Spacer(minLength: 4)
                        Text(DealDeliverablesService.dateLabel(submission.submitted_at) ?? "Date unavailable")
                            .font(.caption2).foregroundStyle(muted)
                    }
                }
                ForEach(item.review_history) { event in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(reviewEventLabel(event))
                            .font(.caption.weight(.semibold)).foregroundStyle(ink)
                        if let feedback = event.feedback, !feedback.isEmpty {
                            Text(feedback).font(.caption).foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Text(DealDeliverablesService.dateLabel(event.occurred_at) ?? "Date unavailable")
                            .font(.caption2).foregroundStyle(muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.top, 7)
        }
        .font(.footnote.weight(.semibold))
        .tint(CosignTheme.purple)
    }

    private func state(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
    }

    private func stateLabel(_ item: DealDeliverable) -> String {
        switch item.state {
        case .notStarted: "Not submitted"
        case .submitted: "Submitted · awaiting Brand"
        case .replacedPreReview: "Link replaced · awaiting Brand"
        case .inReview: "Brand reviewing version \(item.reviewed_version ?? item.current_version)"
        case .revisionRequested: "Revision requested"
        case .resubmitted: "Revised · awaiting Brand"
        case .approved: "Approved"
        }
    }

    private func reviewEventLabel(_ event: DealDeliverableReviewEvent) -> String {
        let name = switch event.event {
        case "review_started": "Review started"
        case "revision_requested": "Revision requested"
        default: "Approved"
        }
        return "\(name) · version \(event.version)"
    }

    private func canSubmit(_ state: DealDeliverableState) -> Bool {
        [.notStarted, .submitted, .replacedPreReview, .revisionRequested, .resubmitted]
            .contains(state)
    }

    private func canReview(_ state: DealDeliverableState) -> Bool {
        [.submitted, .replacedPreReview, .resubmitted].contains(state)
    }

    private func binding(
        for item: DealDeliverable, in values: Binding<[UUID: String]>
    ) -> Binding<String> {
        Binding(
            get: { values.wrappedValue[item.deliverable_id] ?? "" },
            set: { value in
                var current = values.wrappedValue
                current[item.deliverable_id] = value
                values.wrappedValue = current
            }
        )
    }

    @MainActor private func refresh() async {
        loading = true
        failed = false
        do {
            let actor = try await CosignBackend.client.auth.user()
            userID = actor.id
            if role == .creator {
                do {
                    pending = try DealDeliverableAttemptStore.load(
                        userID: actor.id, dealID: dealID
                    )
                    recoveryBlocked = false
                } catch {
                    pending = nil
                    recoveryBlocked = true
                }
            }
            items = try await DealDeliverablesService.list(dealID: dealID)
            if let pending, !items.contains(where: {
                $0.deliverable_id == pending.deliverableID
            }) { recoveryBlocked = true }
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }

    @MainActor private func submit(_ item: DealDeliverable, retry: Bool) async {
        guard busyID == nil, let userID else { return }
        let attempt: DealDeliverableSubmissionAttempt
        if retry, let pending, pending.deliverableID == item.deliverable_id {
            attempt = pending
        } else {
            let raw = drafts[item.deliverable_id] ?? ""
            guard let url = DealDeliverablesService.normalizedHTTPSLink(raw) else {
                notice = "Enter a valid HTTPS link for \(item.title)."
                return
            }
            attempt = DealDeliverableSubmissionAttempt(
                dealID: dealID, deliverableID: item.deliverable_id,
                expectedVersion: item.current_version, requestID: UUID(), url: url
            )
            do {
                try DealDeliverableAttemptStore.save(attempt, userID: userID)
                pending = attempt
                recoveryBlocked = false
            } catch {
                notice = "The link retry could not be secured. Try again."
                return
            }
        }
        busyID = item.deliverable_id
        notice = nil
        do {
            _ = try await DealDeliverablesService.submit(attempt)
            try? DealDeliverableAttemptStore.clear(userID: userID, dealID: dealID)
            pending = nil
            drafts[item.deliverable_id] = ""
            notice = "Your link submission was confirmed."
            do {
                items = try await DealDeliverablesService.list(dealID: dealID)
            } catch {
                notice = "Your link submission was confirmed. Refresh to load the latest history."
            }
        } catch {
            if let error = error as? PostgrestError,
               ["22023", "23505", "42501", "28000", "55000", "40001"]
                .contains(error.code) {
                try? DealDeliverableAttemptStore.clear(userID: userID, dealID: dealID)
                pending = nil
                notice = error.code == "40001"
                    ? "This deliverable changed. Refresh it before trying again."
                    : "The submission was rejected. Refresh before starting a new link."
            } else {
                do {
                    let latest = try await DealDeliverablesService.list(dealID: dealID)
                    items = latest
                    let row = latest.first(where: { $0.deliverable_id == item.deliverable_id })
                    if row?.current_request_id == attempt.requestID ||
                        row?.submission_history.contains(where: {
                            $0.request_id == attempt.requestID
                        }) == true {
                        try? DealDeliverableAttemptStore.clear(userID: userID, dealID: dealID)
                        pending = nil
                        notice = "Your link submission was confirmed in saved history."
                    } else {
                        pending = attempt
                        notice = "The result is uncertain. Retry the same link to confirm it."
                    }
                } catch {
                    pending = attempt
                    notice = "The result is uncertain. Retry the same link to confirm it."
                }
            }
        }
        busyID = nil
    }

    @MainActor private func review(
        _ item: DealDeliverable, action: ReviewAction
    ) async {
        guard busyID == nil else { return }
        busyID = item.deliverable_id
        notice = nil
        do {
            switch action {
            case .begin:
                _ = try await DealDeliverablesService.beginReview(
                    dealID: dealID, item: item, requestID: UUID()
                )
            case .revision:
                _ = try await DealDeliverablesService.requestRevision(
                    dealID: dealID, item: item, requestID: UUID(),
                    feedback: feedback[item.deliverable_id] ?? ""
                )
                feedback[item.deliverable_id] = ""
            case .approve:
                _ = try await DealDeliverablesService.approve(
                    dealID: dealID, item: item, requestID: UUID()
                )
            }
            notice = switch action {
            case .begin: "Review started for the current version."
            case .revision: "Revision feedback was sent."
            case .approve: "Deliverable approval was saved."
            }
            do { items = try await DealDeliverablesService.list(dealID: dealID) }
            catch { notice = "The action was saved. Refresh to load the latest history." }
        } catch {
            notice = "The action was not confirmed. The latest saved state has been refreshed."
            do { items = try await DealDeliverablesService.list(dealID: dealID) }
            catch { failed = true }
        }
        busyID = nil
    }

    @MainActor private func discardSavedRetry() {
        if let userID { try? DealDeliverableAttemptStore.clear(userID: userID, dealID: dealID) }
        pending = nil
        recoveryBlocked = false
        notice = "Saved retry discarded. Refresh the saved state before a new submission."
        Task { await refresh() }
    }

    private enum ReviewAction {
        case begin
        case revision
        case approve
    }
}

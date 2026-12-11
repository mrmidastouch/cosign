import Foundation
import SwiftUI
import Supabase

private enum StaffAccountDeletionReviewStatus: String, Decodable {
    case confirmedPendingReview = "confirmed_pending_review"
    case scheduled
    case processing

    var title: String {
        switch self {
        case .confirmedPendingReview: "Awaiting review"
        case .scheduled: "Scheduled"
        case .processing: "Processing"
        }
    }
}

private struct StaffAccountDeletionHold: Identifiable {
    let label: String
    let count: Int
    var id: String { label }
}

private struct StaffAccountDeletionReviewRequest: Decodable, Identifiable, Equatable {
    let request_id: UUID
    let status: StaffAccountDeletionReviewStatus
    let requested_at: String
    let confirmed_at: String
    let cancellation_deadline_at: String?
    let workspace_ownership_transfer_count: Int
    let active_deal_count: Int
    let unresolved_payment_count: Int
    let open_safety_case_count: Int
    let connected_social_account_count: Int
    let unresolved_support_ticket_count: Int
    let open_wallet_withdrawal_count: Int
    let eligible: Bool
    var reviewed_at: String?

    var id: UUID { request_id }
    var displayStatus: String {
        if status == .confirmedPendingReview, reviewed_at != nil {
            return "Read by staff · policy pending"
        }
        return status.title
    }

    var canAcknowledgeReview: Bool {
        status == .confirmedPendingReview &&
            cancellation_deadline_at == nil &&
            reviewed_at == nil
    }

    var isValid: Bool {
        Self.timestamp(requested_at) != nil &&
            Self.timestamp(confirmed_at) != nil &&
            (cancellation_deadline_at.map { Self.timestamp($0) != nil } ?? true) &&
            (reviewed_at.map { Self.timestamp($0) != nil } ?? true) &&
            [
                workspace_ownership_transfer_count,
                active_deal_count,
                unresolved_payment_count,
                open_safety_case_count,
                connected_social_account_count,
                unresolved_support_ticket_count,
                open_wallet_withdrawal_count
            ].allSatisfy { $0 >= 0 }
    }

    var holds: [StaffAccountDeletionHold] {
        [
            StaffAccountDeletionHold(label: "Brand ownership transfers", count: workspace_ownership_transfer_count),
            StaffAccountDeletionHold(label: "Active deals", count: active_deal_count),
            StaffAccountDeletionHold(label: "Unresolved payments", count: unresolved_payment_count),
            StaffAccountDeletionHold(label: "Open safety cases", count: open_safety_case_count),
            StaffAccountDeletionHold(label: "Connected social accounts", count: connected_social_account_count),
            StaffAccountDeletionHold(label: "Unresolved support requests", count: unresolved_support_ticket_count),
            StaffAccountDeletionHold(label: "Open wallet withdrawals", count: open_wallet_withdrawal_count)
        ].filter { $0.count > 0 }
    }

    static func timestamp(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }
}

private struct StaffAccountDeletionReviewCursor: Equatable {
    let confirmedAt: String
    let requestID: UUID
}

private struct StaffAccountDeletionReviewPage {
    let requests: [StaffAccountDeletionReviewRequest]
    let hasMore: Bool
    let nextCursor: StaffAccountDeletionReviewCursor?
}

private struct StaffAccountDeletionReviewParameters: Encodable {
    let p_before_at: String?
    let p_before_id: UUID?
    let p_limit: Int
}

private struct StaffAccountDeletionReviewAcknowledgementParameters: Encodable {
    let p_request_id: UUID
}

private struct StaffAccountDeletionReviewAcknowledgement: Decodable {
    let request_id: UUID
    let acknowledged_at: String
    let already_acknowledged: Bool
}

private enum StaffAccountDeletionReviewError: LocalizedError {
    case denied
    case invalidResult
    case ownerChanged
    case requestChanged
    case retryable

    var userMessage: String {
        switch self {
        case .denied:
            "This staff account needs deletion-review permission and a current MFA check."
        case .invalidResult:
            "The review queue returned incomplete information. Refresh before continuing."
        case .ownerChanged:
            "The signed-in account changed. Sign in with the staff account that opened this queue."
        case .requestChanged:
            "This request changed before it could be marked reviewed. Refresh the queue."
        case .retryable:
            "Cosign couldn’t load the review queue. Try again."
        }
    }

    var errorDescription: String? { userMessage }

    var clearsQueue: Bool {
        switch self {
        case .denied, .ownerChanged: true
        case .invalidResult, .requestChanged, .retryable: false
        }
    }
}

private enum StaffAccountDeletionReviewService {
    private struct Context {
        let authClient: SupabaseClient
        let requestClient: SupabaseClient
        let session: StaffSensitiveSessionSnapshot
    }

    static func list(
        before cursor: StaffAccountDeletionReviewCursor?,
        expectedOwnerID: UUID
    ) async throws -> StaffAccountDeletionReviewPage {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyOwner(context)
        let rows: [StaffAccountDeletionReviewRequest]
        do {
            rows = try await context.requestClient
                .rpc("list_account_deletion_review_queue_with_acknowledgement", params: StaffAccountDeletionReviewParameters(
                    p_before_at: cursor?.confirmedAt,
                    p_before_id: cursor?.requestID,
                    p_limit: 26
                ))
                .execute().value
        } catch {
            throw mapped(error)
        }
        try await verifyOwner(context)

        guard rows.count <= 26,
              Set(rows.map(\.request_id)).count == rows.count,
              rows.allSatisfy(\.isValid),
              isNewestFirst(rows),
              cursor.map({ boundary in rows.allSatisfy { isOlder($0, than: boundary) } }) ?? true else {
            throw StaffAccountDeletionReviewError.invalidResult
        }

        let visible = Array(rows.prefix(25))
        let next = rows.count > 25 ? visible.last.map {
            StaffAccountDeletionReviewCursor(confirmedAt: $0.confirmed_at, requestID: $0.request_id)
        } : nil
        return StaffAccountDeletionReviewPage(requests: visible, hasMore: next != nil, nextCursor: next)
    }

    static func acknowledgeReview(
        requestID: UUID,
        expectedOwnerID: UUID
    ) async throws -> StaffAccountDeletionReviewAcknowledgement {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        try await verifyOwner(context)
        let rows: [StaffAccountDeletionReviewAcknowledgement]
        do {
            rows = try await context.requestClient
                .rpc("acknowledge_account_deletion_request_review", params:
                    StaffAccountDeletionReviewAcknowledgementParameters(p_request_id: requestID))
                .execute().value
        } catch {
            throw mapped(error)
        }
        try await verifyOwner(context)
        guard rows.count == 1,
              rows[0].request_id == requestID,
              StaffAccountDeletionReviewRequest.timestamp(rows[0].acknowledged_at) != nil else {
            throw StaffAccountDeletionReviewError.invalidResult
        }
        return rows[0]
    }

    static func canReview(expectedOwnerID: UUID) async throws -> Bool? {
        let context = try await requestContext(expectedOwnerID: expectedOwnerID)
        let allowed: Bool
        do {
            allowed = try await context.requestClient
                .rpc("can_review_account_deletion_requests")
                .execute().value
        } catch let error as PostgrestError where error.code == "PGRST202" {
            try await verifyOwner(context)
            return nil
        } catch {
            throw mapped(error)
        }
        try await verifyOwner(context)
        return allowed
    }

    private static func requestContext(expectedOwnerID: UUID) async throws -> Context {
        do {
            let authClient = try CosignBackend.client
            let session = try await authClient.auth.session
            guard !session.accessToken.isEmpty, session.user.id == expectedOwnerID else {
                throw StaffAccountDeletionReviewError.ownerChanged
            }
            return Context(
                authClient: authClient,
                requestClient: try CosignBackend.client(accessToken: session.accessToken),
                session: StaffSensitiveSessionSnapshot(ownerID: session.user.id, accessToken: session.accessToken)
            )
        } catch let error as StaffAccountDeletionReviewError {
            throw error
        } catch let error as PostgrestError where error.code == "42501" {
            throw StaffAccountDeletionReviewError.denied
        } catch {
            throw StaffAccountDeletionReviewError.retryable
        }
    }

    private static func verifyOwner(_ context: Context) async throws {
        guard let session = try? await context.authClient.auth.session,
              StaffSensitiveSessionSnapshot(ownerID: session.user.id, accessToken: session.accessToken)
                == context.session else {
            throw StaffAccountDeletionReviewError.ownerChanged
        }
    }

    private static func mapped(_ error: Error) -> StaffAccountDeletionReviewError {
        guard let postgrest = error as? PostgrestError else { return .retryable }
        switch postgrest.code {
        case "42501", "28000": return .denied
        case "22023": return .invalidResult
        case "55000": return .requestChanged
        default: return .retryable
        }
    }

    private static func isNewestFirst(_ rows: [StaffAccountDeletionReviewRequest]) -> Bool {
        zip(rows, rows.dropFirst()).allSatisfy { first, second in
            guard let firstDate = StaffAccountDeletionReviewRequest.timestamp(first.confirmed_at),
                  let secondDate = StaffAccountDeletionReviewRequest.timestamp(second.confirmed_at) else {
                return false
            }
            if firstDate != secondDate { return firstDate > secondDate }
            return first.request_id.uuidString.lowercased() > second.request_id.uuidString.lowercased()
        }
    }

    private static func isOlder(
        _ row: StaffAccountDeletionReviewRequest,
        than cursor: StaffAccountDeletionReviewCursor
    ) -> Bool {
        guard let rowDate = StaffAccountDeletionReviewRequest.timestamp(row.confirmed_at),
              let cursorDate = StaffAccountDeletionReviewRequest.timestamp(cursor.confirmedAt) else {
            return false
        }
        if rowDate != cursorDate { return rowDate < cursorDate }
        return row.request_id.uuidString.lowercased() < cursor.requestID.uuidString.lowercased()
    }
}

/// Read-only staff view. The database checks the account-deletion capability and
/// MFA on every request; this screen cannot approve, schedule, or execute erasure.
struct StaffAccountDeletionReviewView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var requests: [StaffAccountDeletionReviewRequest] = []
    @State private var cursor: StaffAccountDeletionReviewCursor?
    @State private var hasMore = false
    @State private var isLoading = true
    @State private var isLoadingMore = false
    @State private var ownerID: UUID?
    @State private var authSessionSnapshot: StaffSensitiveSessionSnapshot?
    @State private var requestGeneration = 0
    @State private var accessGeneration = 0
    @State private var errorMessage: String?
    @State private var acknowledgingRequestIDs: Set<UUID> = []
    @State private var actionMessage: String?
    @State private var actionErrorMessage: String?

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
                    reviewBoundary
                    if let actionMessage {
                        Label(actionMessage, systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("staffDeletionReview.actionStatus")
                    }
                    if let actionErrorMessage {
                        Label(actionErrorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("staffDeletionReview.actionError")
                    }
                    if let errorMessage {
                        retryPanel(errorMessage)
                    } else if isLoading && requests.isEmpty {
                        ProgressView("Loading requests…")
                            .tint(accent)
                            .foregroundStyle(muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    } else if requests.isEmpty {
                        emptyState
                    } else {
                        LazyVStack(spacing: 12) {
                            ForEach(requests) { request in requestCard(request) }
                        }
                    }
                    if hasMore, errorMessage == nil {
                        Button(isLoadingMore ? "Loading older requests…" : "Load older requests") {
                            Task { await load(before: cursor, append: true) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(accent)
                        .disabled(isLoading || isLoadingMore)
                        .accessibilityIdentifier("staffDeletionReview.loadOlder")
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
        .navigationTitle("Deletion requests")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { Task { await load() } } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading || isLoadingMore)
                .accessibilityLabel("Refresh deletion requests")
            }
        }
        .task { await load() }
        .task { await watchAuthChanges() }
        .task(id: scenePhase) { await monitorAccess() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await load() } }
            else if phase == .background { clearQueue(invalidate: true) }
        }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }

    private var reviewBoundary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Staff review", systemImage: "lock.shield")
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text("This queue shows owner-confirmed requests and current account holds. “Mark reviewed” records only that an operator read the request; it cannot approve, schedule, or erase an account. The cancellation period and privacy review still need approval.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Text("No account email, profile details, private messages, or outbound messages are returned.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffDeletionReview.boundary")
    }

    private func requestCard(_ request: StaffAccountDeletionReviewRequest) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(request.displayStatus)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(ink)
                    Text("Confirmed \(format(request.confirmed_at))")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                }
                Spacer(minLength: 6)
                Image(systemName: "eye")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityHidden(true)
            }
            Divider().overlay(border)
            Label(
                request.eligible
                    ? "Preflight found no account-linked holds"
                    : "Preflight needs staff follow-up",
                systemImage: request.eligible ? "checkmark.circle" : "exclamationmark.circle"
            )
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(request.eligible ? accent : muted)
            .fixedSize(horizontal: false, vertical: true)
            Text("This is an advisory check only. It does not approve or authorize deletion.")
                .font(.caption)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text("REQUEST")
                    .font(.caption.weight(.bold))
                    .tracking(0.7)
                    .foregroundStyle(muted)
                Text(request.request_id.uuidString.lowercased())
                    .font(.caption.monospaced())
                    .foregroundStyle(ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Opened \(format(request.requested_at))")
                    .font(.caption)
                    .foregroundStyle(muted)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("CANCELLATION PERIOD")
                    .font(.caption.weight(.bold))
                    .tracking(0.7)
                    .foregroundStyle(muted)
                Text(request.cancellation_deadline_at.map(format) ?? "Not set — owner decision is pending")
                    .font(.subheadline)
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("CURRENT ACCOUNT HOLDS")
                    .font(.caption.weight(.bold))
                    .tracking(0.7)
                    .foregroundStyle(muted)
                if request.holds.isEmpty {
                    Text(request.eligible
                         ? "No account-linked holds detected in this preflight."
                         : "No hold counts returned; eligibility still needs review.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(request.holds) { hold in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(hold.label)
                                .font(.subheadline)
                                .foregroundStyle(ink)
                            Spacer(minLength: 4)
                            Text(hold.count.formatted())
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                    }
                }
            }
            if request.status == .confirmedPendingReview {
                if let reviewedAt = request.reviewed_at {
                    Label("Reviewed \(format(reviewedAt))", systemImage: "checkmark.seal")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("staffDeletionReview.reviewed.\(request.id.uuidString)")
                } else if request.cancellation_deadline_at != nil {
                    Label("Review acknowledgement is unavailable while a cancellation deadline is set.", systemImage: "clock")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("staffDeletionReview.acknowledgementUnavailable.\(request.id.uuidString)")
                } else {
                    Button {
                        Task { await acknowledgeReview(request) }
                    } label: {
                        HStack(spacing: 8) {
                            if acknowledgingRequestIDs.contains(request.id) {
                                ProgressView().tint(accent)
                            }
                            Text(acknowledgingRequestIDs.contains(request.id) ? "Saving review…" : "Mark reviewed")
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark.seal")
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(acknowledgingRequestIDs.contains(request.id))
                    .accessibilityIdentifier("staffDeletionReview.acknowledge.\(request.id.uuidString)")
                    .accessibilityHint("Records that staff read this request. It does not approve or schedule account deletion.")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffDeletionReview.row.\(request.id.uuidString)")
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("No confirmed requests to review")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Only requests confirmed by their owner appear here.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffDeletionReview.empty")
    }

    private func retryPanel(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message)
                .font(.subheadline)
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                Task { await load() }
            } label: {
                Text("Try again")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
                .disabled(isLoading || isLoadingMore)
                .accessibilityIdentifier("staffDeletionReview.retry")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(border, lineWidth: 1))
        .accessibilityIdentifier("staffDeletionReview.error")
    }

    @MainActor
    private func load(
        before nextCursor: StaffAccountDeletionReviewCursor? = nil,
        append: Bool = false
    ) async {
        requestGeneration += 1
        let request = requestGeneration
        isLoading = !append
        isLoadingMore = append
        defer {
            if request == requestGeneration {
                isLoading = false
                isLoadingMore = false
            }
        }
        guard scenePhase != .background else { return }
        var nextPage = append ? nextCursor : nil
        do {
            let client = try CosignBackend.client
            // The queue RPC still performs the staff-capability and MFA
            // checks. Use the signed-in local session to scope this request
            // instead of adding a separate Auth `/user` round trip first.
            guard let actor = client.auth.currentSession?.user.id else {
                clearQueue(invalidate: true)
                ownerID = nil
                isLoading = false
                errorMessage = "Sign in with an authorized staff account to review requests."
                return
            }
            if actor != ownerID {
                nextPage = nil
                clearQueue()
                ownerID = actor
            }
            errorMessage = nil
            let page = try await StaffAccountDeletionReviewService.list(
                before: nextPage,
                expectedOwnerID: actor
            )
            guard !Task.isCancelled, request == requestGeneration else { return }
            guard currentUserID() == actor else {
                clearQueue(invalidate: true)
                ownerID = currentUserID()
                isLoading = false
                errorMessage = ownerID == nil
                    ? "Sign in with an authorized staff account to review requests."
                    : "The signed-in account changed. Refresh the queue before continuing."
                return
            }
            if nextPage != nil {
                let known = Set(requests.map(\.id))
                requests += page.requests.filter { !known.contains($0.id) }
            } else {
                requests = page.requests
            }
            cursor = page.nextCursor
            hasMore = page.hasMore
            ownerID = actor
        } catch {
            guard request == requestGeneration else { return }
            if let activeOwner = currentUserID(), activeOwner != ownerID {
                clearQueue(invalidate: true)
                ownerID = activeOwner
                isLoading = false
                errorMessage = "The signed-in account changed. Refresh the queue before continuing."
                return
            }
            if currentUserID() == nil {
                clearQueue(invalidate: true)
                ownerID = nil
                isLoading = false
                errorMessage = "Sign in with an authorized staff account to review requests."
                return
            }
            if let accessError = error as? StaffAccountDeletionReviewError, accessError.clearsQueue {
                clearAfterAccessLoss(accessError)
                return
            }
            isLoading = false
            isLoadingMore = false
            errorMessage = (error as? LocalizedError)?.errorDescription
                ?? "Cosign couldn’t load the deletion review queue. Try again."
        }
    }

    @MainActor
    private func acknowledgeReview(_ request: StaffAccountDeletionReviewRequest) async {
        guard let expectedOwnerID = ownerID,
              errorMessage == nil,
              requests.contains(where: { $0.id == request.id && $0.canAcknowledgeReview }),
              !acknowledgingRequestIDs.contains(request.id) else { return }
        let generation = accessGeneration
        acknowledgingRequestIDs.insert(request.id)
        actionMessage = nil
        actionErrorMessage = nil
        defer {
            if generation == accessGeneration { acknowledgingRequestIDs.remove(request.id) }
        }

        do {
            let result = try await StaffAccountDeletionReviewService.acknowledgeReview(
                requestID: request.id,
                expectedOwnerID: expectedOwnerID
            )
            guard !Task.isCancelled, generation == accessGeneration else { return }
            guard currentUserID() == expectedOwnerID, ownerID == expectedOwnerID else {
                clearQueue(invalidate: true)
                ownerID = currentUserID()
                errorMessage = "The signed-in account changed. Refresh the queue before continuing."
                return
            }
            guard let index = requests.firstIndex(where: { $0.id == request.id }) else { return }
            requests[index].reviewed_at = result.acknowledged_at
            actionMessage = result.already_acknowledged
                ? "This request was already marked reviewed. Deletion remains pending."
                : "Review recorded. Deletion remains pending the approved policy."
        } catch {
            guard !Task.isCancelled, generation == accessGeneration else { return }
            guard currentUserID() == expectedOwnerID, ownerID == expectedOwnerID else {
                clearQueue(invalidate: true)
                ownerID = currentUserID()
                errorMessage = "The signed-in account changed. Refresh the queue before continuing."
                return
            }
            if let accessError = error as? StaffAccountDeletionReviewError, accessError.clearsQueue {
                clearAfterAccessLoss(accessError)
                return
            }
            actionErrorMessage = (error as? LocalizedError)?.errorDescription
                ?? "The review could not be saved. Refresh the queue and try again."
        }
    }

    @MainActor
    private func monitorAccess() async {
        while scenePhase == .active, !Task.isCancelled {
            do {
                try await Task.sleep(for: .seconds(15))
            } catch {
                return
            }
            guard !Task.isCancelled, scenePhase == .active else { return }
            guard let ownerID, !requests.isEmpty else { continue }
            let generation = accessGeneration
            let pageGeneration = requestGeneration
            let allowed: Bool?
            do {
                allowed = try await StaffAccountDeletionReviewService.canReview(expectedOwnerID: ownerID)
            } catch let error as StaffAccountDeletionReviewError where error.clearsQueue {
                allowed = false
            } catch {
                continue
            }
            guard !Task.isCancelled, scenePhase == .active, self.ownerID == ownerID,
                  generation == accessGeneration, pageGeneration == requestGeneration else { continue }
            if currentUserID() != ownerID {
                clearAfterAccessLoss(.ownerChanged)
            } else if allowed == false {
                clearAfterAccessLoss(.denied)
            } else if allowed == nil {
                // Older deployments still recheck access when loading or reviewing a request.
                return
            }
        }
    }

    private func clearAfterAccessLoss(_ error: StaffAccountDeletionReviewError) {
        clearQueue(invalidate: true)
        ownerID = currentUserID()
        isLoading = false
        errorMessage = error.userMessage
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
            clearQueue(invalidate: true)
            ownerID = session?.user.id
            errorMessage = ownerID == nil
                ? "Sign in with an authorized staff account to review requests."
                : nil
            await load()
        }
    }

    @MainActor
    private func clearQueue(invalidate: Bool = false) {
        if invalidate { requestGeneration += 1 }
        accessGeneration += 1
        requests = []
        cursor = nil
        hasMore = false
        errorMessage = nil
        actionMessage = nil
        actionErrorMessage = nil
        acknowledgingRequestIDs = []
        isLoading = true
        isLoadingMore = false
    }

    private func currentUserID() -> UUID? {
        do { return try CosignBackend.client.auth.currentSession?.user.id }
        catch { return nil }
    }

    private func format(_ value: String) -> String {
        guard let date = StaffAccountDeletionReviewRequest.timestamp(value) else {
            return "Time unavailable"
        }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

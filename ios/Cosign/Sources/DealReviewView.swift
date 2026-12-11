import SwiftUI

struct DealReviewView: View {
    let dealID: UUID
    let role: DealDeliverableActorRole
    let completed: Bool

    @Environment(\.colorScheme) private var colorScheme
    @State private var snapshot: DealReviewSnapshot?
    @State private var loadedOwnerID: UUID?
    @State private var selectedRating = 0
    @State private var attempt: DealReviewSubmissionAttempt?
    @State private var loading = true
    @State private var failed = false
    @State private var submitting = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { CosignTheme.selectionAccent(isDark: dark) }
    private var ownerID: UUID? {
        try? CosignBackend.client.auth.currentSession?.user.id
    }

    static func isEnabled(for role: DealDeliverableActorRole) -> Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        guard info["COSIGN_ENABLE_DEAL_REVIEWS_PREVIEW"] as? String == "YES" else {
            return false
        }
        switch role {
        case .creator:
            return info["COSIGN_ENABLE_CREATOR_DEALS_PREVIEW"] as? String == "YES"
        case .brand:
            return info["COSIGN_ENABLE_BRAND_INBOX_PREVIEW"] as? String == "YES"
        }
    }

    var body: some View {
        Group {
            if let snapshot, snapshot.review_window_closes_at != nil {
                reviewCard(snapshot)
            } else if failed {
                failureCard
            } else if completed {
                pendingReviewCard
            }
        }
        .task(id: "\(dealID.uuidString):\(ownerID?.uuidString ?? "signed-out")") {
            await load()
        }
    }

    private var pendingReviewCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Campaign review")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Reviews will appear here once payment is complete and review timing is set.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                Task { await load() }
            } label: {
                HStack(spacing: 7) {
                    if loading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                    Text(loading ? "Checking status…" : "Refresh status")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .accessibilityIdentifier("deal-review-pending-refresh")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.88), lineWidth: 1
        ))
        .accessibilityIdentifier("deal-review-pending")
    }

    @ViewBuilder
    private func reviewCard(_ state: DealReviewSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                if !state.review_published, let close = formattedClose(state.review_window_closes_at) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            campaignReviewHeading
                            Spacer(minLength: 6)
                            reviewClosingLabel(close, wraps: false)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            campaignReviewHeading
                            reviewClosingLabel(close, wraps: true)
                        }
                    }
                } else {
                    campaignReviewHeading
                }
            }

            if state.review_published {
                publishedContent(state)
            } else if state.review_submitted {
                Label(
                    "Your rating is saved privately until both people submit or the review window closes.",
                    systemImage: "lock.fill"
                )
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                if let rating = state.my_rating {
                    ratingDisplay(title: "Your rating", rating: rating)
                }
            } else if state.review_available {
                Text("How did the campaign go? Ratings are optional and stay private until both people submit or the review window closes.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                ratingPicker
                Button(action: submit) {
                    HStack(spacing: 8) {
                        if submitting { ProgressView().tint(.white) }
                        Text(submitTitle)
                        Image(systemName: "arrow.right")
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 46)
                    .background(accent, in: RoundedRectangle(cornerRadius: 14))
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .disabled(selectedRating == 0 || submitting)
                .opacity(selectedRating == 0 || submitting ? 0.6 : 1)
                .accessibilityHint("Submits one optional rating for this completed campaign. It cannot be changed.")
            } else if let close = parsedClose(state.review_window_closes_at), close <= .now {
                Text("The review window closed without a rating from you.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
            } else {
                Text("Reviews are optional. Your rating will remain private until both people submit or the review window closes.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.88), lineWidth: 1
        ))
        .accessibilityElement(children: .contain)
    }

    private var campaignReviewHeading: some View {
        Text("Campaign review")
            .font(.headline.weight(.bold))
            .foregroundStyle(ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func reviewClosingLabel(_ close: String, wraps: Bool) -> some View {
        Text("Until \(close)")
            .font(.caption.weight(.medium))
            .foregroundStyle(muted)
            .lineLimit(wraps ? nil : 1)
            .fixedSize(horizontal: !wraps, vertical: wraps)
    }

    private var ratingPicker: some View {
        HStack(spacing: 10) {
            ForEach(1...5, id: \.self) { value in
                Button {
                    guard attempt == nil else { return }
                    selectedRating = value
                } label: {
                    Image(systemName: value <= selectedRating ? "star.fill" : "star")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(value <= selectedRating ? accent : muted)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(attempt != nil || submitting)
                .accessibilityLabel("\(value) out of 5 stars")
                .accessibilityAddTraits(value == selectedRating ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .accessibilityLabel("Choose a rating from one to five stars")
    }

    @ViewBuilder
    private func publishedContent(_ state: DealReviewSnapshot) -> some View {
        if let own = state.my_rating {
            ratingDisplay(title: "Your rating", rating: own)
        }
        if let theirs = state.counterpart_rating {
            ratingDisplay(title: role == .creator ? "Brand rating" : "Creator rating", rating: theirs)
            if state.my_rating == nil {
                Text("The other side submitted a rating during the review window.")
                    .font(.footnote)
                    .foregroundStyle(muted)
            }
        } else if state.my_rating != nil {
            Text("Only the rating submitted during the review window is shown.")
                .font(.footnote)
                .foregroundStyle(muted)
        } else {
            Text("Neither side submitted a rating before the review window closed.")
                .font(.subheadline)
                .foregroundStyle(muted)
        }
    }

    private func ratingDisplay(title: String, rating: Int) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { value in
                    Image(systemName: value <= rating ? "star.fill" : "star")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(value <= rating ? accent : muted.opacity(0.55))
                }
            }
            .accessibilityLabel("\(rating) out of 5 stars")
        }
    }

    private var failureCard: some View {
        HStack(spacing: 12) {
            Text("Review status couldn’t load.")
                .font(.subheadline)
                .foregroundStyle(muted)
            Spacer(minLength: 4)
            Button("Retry") { Task { await load() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: 44)
                .disabled(loading)
        }
        .padding(.horizontal, 16)
        .background(dark ? CosignTheme.darkSoftSurface.opacity(0.72) : CosignTheme.softSurface,
                    in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(
            dark ? Color.white.opacity(0.11) : CosignTheme.softBorder.opacity(0.88), lineWidth: 1
        ))
    }

    private var submitTitle: String {
        if submitting { return "Saving rating…" }
        return attempt == nil ? "Submit rating" : "Retry rating"
    }

    private func submit() {
        guard let ownerID, selectedRating > 0, !submitting else { return }
        if attempt == nil {
            attempt = DealReviewSubmissionAttempt(
                dealID: dealID,
                rating: selectedRating,
                requestID: UUID(),
                ownerID: ownerID
            )
        }
        guard let attempt, attempt.dealID == dealID, attempt.ownerID == ownerID else { return }
        submitting = true
        Task {
            do {
                try await DealReviewsService.submit(
                    dealID: attempt.dealID,
                    rating: attempt.rating,
                    requestID: attempt.requestID,
                    expectedOwnerID: attempt.ownerID
                )
                await load()
                if snapshot?.review_submitted == true {
                    self.attempt = nil
                    selectedRating = 0
                }
            } catch {
                failed = true
            }
            submitting = false
        }
    }

    private func load() async {
        guard let ownerID else {
            snapshot = nil
            loadedOwnerID = nil
            failed = false
            loading = false
            attempt = nil
            return
        }
        if loadedOwnerID != ownerID {
            snapshot = nil
            attempt = nil
            selectedRating = 0
        }
        loading = true
        failed = false
        do {
            let value = try await DealReviewsService.load(dealID: dealID, expectedOwnerID: ownerID)
            guard self.ownerID == ownerID else { return }
            snapshot = value
            loadedOwnerID = ownerID
            if value?.review_submitted == true {
                attempt = nil
                selectedRating = 0
            }
        } catch {
            guard self.ownerID == ownerID else { return }
            failed = true
        }
        loading = false
    }

    private func formattedClose(_ rawValue: String?) -> String? {
        guard let date = parsedClose(rawValue) else { return nil }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    private func parsedClose(_ rawValue: String?) -> Date? {
        guard let rawValue else { return nil }
        return ISO8601DateFormatter().date(from: rawValue)
    }
}

private struct DealReviewSubmissionAttempt: Equatable {
    let dealID: UUID
    let rating: Int
    let requestID: UUID
    let ownerID: UUID
}

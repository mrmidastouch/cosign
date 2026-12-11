import SwiftUI
import UIKit
import Supabase

struct ReferralProgramView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var ownerID: UUID?
    @State private var dashboard: ReferralProgramDashboard?
    @State private var loading = true
    @State private var signedOut = false
    @State private var claimingCurrency: String?
    @State private var claimGate: ReferralClaimGate?
    @State private var confirmedClaimAwaitingRefresh: ReferralClaimReceipt?
    @State private var claimOperationID: UUID?
    @State private var accountGeneration = 0
    @State private var loadFailure: ReferralProgramDashboardLoadFailure?
    @State private var errorMessage: String?
    @State private var refreshErrorMessage: String?
    @State private var statusMessage: String?
    @State private var generation = 0

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var surface: Color { dark ? CosignTheme.darkSurface : CosignTheme.softSurface }
    private var claimNeedsRefresh: Bool { confirmedClaimAwaitingRefresh != nil }
    private var shouldShowPendingLaunch: Bool {
        !signedOut && dashboard.map { !$0.program_enabled } == true
    }
    private var pageDetail: String {
        if shouldShowPendingLaunch {
            return "Referral rules are shown here. Links and rewards remain off until acceptance and release."
        }
        guard dashboard != nil else {
            return "Your referral status and activity."
        }
        return "Invite people you know. Your rewards stay tied to the activity they complete."
    }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !workspaceHeaderIsPresented {
                        CosignWordmarkArtwork(isDark: dark, width: 126)
                        CosignWorkspacePageHeading(
                            title: "Referral program",
                            detail: pageDetail,
                            isDark: dark
                        )
                    }

                    if signedOut {
                        signedOutState
                    } else if loading && dashboard == nil {
                        ProgressView("Loading your referral dashboard…")
                            .tint(accent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(18)
                            .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .accessibilityIdentifier("creator.referrals.loading")
                    } else if shouldShowPendingLaunch {
                        pendingLaunchState
                    } else if let dashboard, dashboard.program_enabled {
                        programCard(dashboard)
                        summaryCard(dashboard)
                        rewardSchedule(dashboard)
                        referralList(dashboard)
                        rewardHistory(dashboard)
                        safeguards
                    } else {
                        VStack(alignment: .leading, spacing: 12) {
                            errorPanel(
                                title: loadFailure?.title ?? "Referral dashboard couldn’t load.",
                                detail: loadFailure?.detail ?? "Check your connection and try again."
                            )
                            Button("Try again") { Task { await reload() } }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(accent)
                                .accessibilityIdentifier("creator.referrals.try-again")
                        }
                    }

                    cachedDashboardRefreshState

                    if let errorMessage, dashboard?.program_enabled == true {
                        Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("creator.referrals.error")
                    }
                    if let statusMessage {
                        Text(statusMessage)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(accent)
                            .accessibilityIdentifier("creator.referrals.status")
                    }
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { await reload() }
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .preferredColorScheme(colorScheme(for: appearance))
        .accessibilityIdentifier("creator-referral-program")
        .task { await reload() }
        .task { await watchAuthChanges() }
        .onChange(of: scenePhase) { _, nextPhase in
            if nextPhase == .active { Task { await reload() } }
        }
    }

    @ViewBuilder
    private var cachedDashboardRefreshState: some View {
        switch ReferralProgramCachedDashboardRefreshState.resolve(
            hasCachedDashboard: dashboard != nil,
            isLoading: loading,
            errorMessage: refreshErrorMessage
        ) {
        case .none:
            EmptyView()
        case .refreshing:
            HStack(spacing: 9) {
                ProgressView().controlSize(.small).tint(accent)
                Text("Refreshing referral status…")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(muted)
            }
            .accessibilityIdentifier("creator.referrals.refreshing")
        case .retryableFailure:
            VStack(alignment: .leading, spacing: 9) {
                Text(
                    refreshErrorMessage
                        ?? "Couldn’t refresh your referral dashboard. Your last confirmed status is still shown."
                )
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") { Task { await reload() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .accessibilityIdentifier("creator.referrals.refresh-retry")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(
                dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
            ))
            .accessibilityIdentifier("creator.referrals.refresh-error")
        }
    }

    private func programCard(_ value: ReferralProgramDashboard) -> some View {
        let shareURL = referralURL(for: value.code)
        let statusColor = value.program_enabled && value.referral_access_enabled ? Color.green : accent
        return VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(programState(value))
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                        .foregroundStyle(statusColor)
                        .fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 8)
                    Text("Creator + Brand referrals")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(programState(value))
                            .font(.caption.weight(.bold))
                            .tracking(1.1)
                            .foregroundStyle(statusColor)
                    }
                    Text("Creator + Brand referrals")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text(value.program_enabled
                 ? (value.referral_access_enabled
                    ? (shareURL == nil ? "Referral links are unavailable right now." : "Your referral link is ready.")
                    : "Referral access is paused.")
                 : "Your referral code is reserved.")
                .font(.title3.weight(.bold))
                .foregroundStyle(ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(value.program_enabled
                 ? (value.referral_access_enabled
                    ? (shareURL == nil
                       ? "Link sharing isn’t configured for this environment yet."
                       : "Share it with a Creator or Brand. Signups are attributed once, at account creation.")
                    : "Referral links and claims are disabled for this account. Contact Cosign support if you think this is a mistake.")
                 : "The program is ready for review, but links and rewards stay inactive until acceptance and a separate release call.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)

            referralCodeRow(value, shareURL: shareURL)

            if value.program_enabled && value.referral_access_enabled, let shareURL {
                ShareLink(item: shareURL) {
                    Label("Share referral link", systemImage: "square.and.arrow.up")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .foregroundStyle(dark ? CosignTheme.ink : .white)
                        .background(accent, in: Capsule())
                }
                .accessibilityIdentifier("creator.referrals.share-link")
            } else if value.program_enabled && value.referral_access_enabled {
                Label("Link sharing isn’t configured for this environment", systemImage: "link.badge.plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(muted)
                    .padding(.top, 2)
            } else {
                Label(value.program_enabled ? "Referral access paused" : "Link sharing turns on at launch", systemImage: "lock.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(muted)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    @ViewBuilder
    private func referralCodeRow(
        _ value: ReferralProgramDashboard,
        shareURL: URL?
    ) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 9) {
                referralCodeValue(value.code)
                if value.program_enabled && value.referral_access_enabled && shareURL != nil {
                    copyCodeButton(value.code)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
        } else {
            HStack(spacing: 10) {
                referralCodeValue(value.code)
                Spacer(minLength: 4)
                if value.program_enabled && value.referral_access_enabled && shareURL != nil {
                    copyCodeButton(value.code)
                }
            }
        }
    }

    private func referralCodeValue(_ code: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("YOUR CODE")
                .font(.caption2.weight(.bold))
                .tracking(0.9)
                .foregroundStyle(muted)
            Text(code)
                .font(.title3.weight(.bold).monospaced())
                .foregroundStyle(ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("creator.referrals.code")
        }
    }

    private func copyCodeButton(_ code: String) -> some View {
        Button {
            UIPasteboard.general.string = code
            statusMessage = "Referral code copied."
        } label: {
            Label("Copy code", systemImage: "doc.on.doc")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(accent.opacity(dark ? 0.2 : 0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(accent)
        .accessibilityIdentifier("creator.referrals.copy-code")
    }

    private func summaryCard(_ value: ReferralProgramDashboard) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your referrals")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)

            HStack(spacing: 10) {
                metric(value.summary.signups, label: "Signed up")
                metric(value.summary.qualified, label: "Qualified")
            }

            Divider()

            amountRows(title: "Pending", values: value.summary.pending)
            amountRows(title: "Available to claim", values: value.summary.available)
            amountRows(title: "Claimed total", values: value.summary.claimed)
            amountRows(title: "Cosign balance", values: value.summary.balance)

            if let claimGate {
                Text(claimGate.message)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator.referrals.claim-gate")
                Button("Refresh referral status") { Task { await reload() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(minHeight: 44)
                    .disabled(loading || claimingCurrency != nil)
                    .accessibilityIdentifier("creator.referrals.claim-gate-refresh")
            } else if value.program_enabled && value.referral_access_enabled {
                ForEach(value.summary.available.keys.sorted(), id: \.self) { currency in
                    let amount = value.summary.available[currency] ?? 0
                    if amount > 0 {
                        Button {
                            Task {
                                if claimNeedsRefresh {
                                    await reload()
                                } else {
                                    await claim(currency: currency)
                                }
                            }
                        } label: {
                            HStack {
                                if claimingCurrency == currency {
                                    ProgressView().tint(dark ? CosignTheme.ink : .white)
                                } else if claimNeedsRefresh {
                                    Label("Refresh balance", systemImage: "arrow.clockwise")
                                    Spacer()
                                } else {
                                    Text("Add \(money(amount, currency)) to Cosign balance")
                                    Spacer()
                                    Image(systemName: "arrow.right")
                                }
                            }
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .foregroundStyle(dark ? CosignTheme.ink : .white)
                            .background(accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(loading || claimingCurrency != nil)
                        .accessibilityIdentifier("creator.referrals.claim-\(currency.lowercased())")
                    }
                }
            }

            if claimGate == nil {
                Text(value.program_enabled && value.referral_access_enabled
                     ? "A claim credits your Cosign balance ledger; it doesn’t send money. Withdrawals remain unavailable until Stripe payout setup and verification are complete and your TikTok and Instagram accounts are verified. The $15 minimum will apply."
                     : value.program_enabled
                        ? "Claims are disabled for this account."
                     : "Claiming stays off until acceptance and a separate release call.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator.referrals.summary")
    }

    private func rewardSchedule(_ value: ReferralProgramDashboard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How rewards work")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            rewardRow("Every paid deal", detail: "25% of Cosign’s 0.5% fee for the referred account’s first 12 months.")
            if let days = value.refund_dispute_window_days, days > 0 {
                rewardRow(
                    "Release window",
                    detail: "Rewards become available \(days) days after deal completion, Brand approval, and processor confirmation of the final scheduled payment. For installments, the final approved and cleared cycle starts the hold."
                )
            } else {
                rewardRow(
                    "Release window",
                    detail: "The reward hold period hasn’t been set. Rewards can’t become available until an approved window is configured."
                )
            }
            rewardRow("Creator milestones", detail: "$5 at $100 earned, $10 at $1,000, and $25 at $5,000 on Cosign.")
            rewardRow("Brand milestones", detail: "$10 after its first paid campaign and $100 after $10,000 in Creator payouts.")
            rewardRow("Subscriptions later", detail: "Subscription shares and retention rewards remain inactive until subscriptions launch.")
            Text("Example: a $400 Creator payment creates a $2 Cosign fee; the referral share is $0.50, paid from that fee.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private func referralList(_ value: ReferralProgramDashboard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("People who joined")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                Spacer()
                Text("\(value.referrals.count) shown")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(muted)
            }
            if value.referrals.isEmpty {
                Text(value.program_enabled
                     ? "Your referred signups will appear here."
                     : "No referral activity is being collected while the program is pending.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(value.referrals) { invite in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: invite.role == "brand" ? "building.2" : "person")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(accent)
                            .frame(width: 38, height: 38)
                            .background(accent.opacity(dark ? 0.17 : 0.1), in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(invite.display_name)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                            Text("\((invite.role ?? "Cosign").capitalized) · \(invite.status == "qualified" ? "Qualified" : "Signed up")")
                                .font(.caption)
                                .foregroundStyle(muted)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 7)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private func rewardHistory(_ value: ReferralProgramDashboard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Reward history")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            if value.rewards.isEmpty {
                Text("When referrals qualify, each reward and its release date will be listed here.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(value.rewards) { reward in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(rewardTitle(reward.type))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                            Text(reward.displayStatus)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(muted)
                            if let reversedAmount = reward.reversed_amount_minor, reversedAmount > 0 {
                                Text("Adjusted by \(money(reversedAmount, reward.currency))")
                                    .font(.caption2)
                                    .foregroundStyle(muted)
                            }
                        }
                        Spacer(minLength: 8)
                        Text(money(reward.remainingAmountMinor, reward.currency))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(reward.remainingAmountMinor == 0 ? muted : ink)
                    }
                    .padding(.vertical, 9)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder)
                            .frame(height: 1)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private var safeguards: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Rewards only follow real activity", systemImage: "checkmark.shield.fill")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ink)
            Text("A referred account must be new, verified, and complete paid work. Self-referrals, duplicate accounts, and fabricated deals don’t qualify. Rewards stay pending through Brand approval and the configured refund/dispute window. A later refund or chargeback may result in a ledger adjustment under the published terms.")
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private var pendingLaunchState: some View {
        VStack(alignment: .leading, spacing: 18) {
            if dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: 9) {
                    Image(systemName: "clock")
                        .font(.body.weight(.bold))
                        .accessibilityHidden(true)
                    Text("Pending launch")
                        .font(.body.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                // This status is repeated in the large explanatory heading below. Keep
                // its accent from growing into the dominant block at accessibility sizes.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            } else {
                HStack(spacing: 9) {
                    Image(systemName: "clock")
                        .font(.subheadline.weight(.bold))
                        .accessibilityHidden(true)
                    Text("PENDING LAUNCH")
                        .font(.caption.weight(.bold))
                        .tracking(1.1)
                }
                .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 7) {
                Text("Referral links and rewards are not active yet.")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Pending launch. Referral links and rewards are not active yet.")
                    .accessibilityIdentifier("creator-referral-pending-status")
                Text("Review the planned rules below. You can’t share a link, earn, or claim referral rewards until the program opens.")
                    .font(.subheadline)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("creator-referral-program-availability")
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                Text("Planned program rules")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(ink)
                pendingDetail(
                    "Who qualifies",
                    detail: "Creators and Brands can refer either role. A referral qualifies when a genuinely new account completes verification and a paid deal. Self-referrals, duplicate accounts, and fabricated activity don’t qualify."
                )
                pendingDetail(
                    "Deal rewards",
                    detail: "For a referred account’s first 12 months, the referrer receives 25% of Cosign’s 0.5% transaction fee. It comes from Cosign’s fee; it doesn’t reduce Creator pay or raise the Brand’s price."
                )
                pendingDetail(
                    "Reward timing",
                    detail: "The reward release period is still undecided. Rewards stay off during this preview. If the program opens, the countdown will begin only after the deal is complete, the Brand approves it, and the final payment clears. For installments, the last approved payment clears before the reward window starts. Refunds or chargebacks can reverse a reward."
                )
                pendingDetail(
                    "Milestones",
                    detail: "Creator rewards are $5 at $100 earned, $10 at $1,000, and $25 at $5,000. Brand rewards are $10 after its first paid campaign and $100 at $10,000 in Creator payouts."
                )
                pendingDetail(
                    "Future subscriptions",
                    detail: "Cosign subscriptions aren’t offered at launch, so these rewards stay inactive. If subscriptions are added later, the referrer earns 50% of a Creator’s subscription payments during the first six months, or 25% of a Brand’s during its first 12 months. A referred user still subscribed at month 6 earns a $50 bonus; staying subscribed through month 12 earns another $50."
                )
                Text("This is a preview. Links, accrual, and claims stay disabled until acceptance and the Owner’s separate release call.")
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background(surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator-referral-pending-card")
    }

    private func errorPanel(title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundStyle(ink)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
        .accessibilityIdentifier("creator.referrals.load-error")
    }

    private func pendingDetail(_ title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Circle()
                .fill(accent.opacity(0.75))
                .frame(width: 6, height: 6)
                .padding(.top, 6)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var signedOutState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Sign in to view your referral dashboard.")
                .font(.headline.weight(.bold))
                .foregroundStyle(ink)
            Button("Try again") { Task { await reload() } }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(
            dark ? CosignTheme.darkSoftBorder : CosignTheme.softBorder, lineWidth: 1
        ))
    }

    private func metric(_ value: Int, label: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value.formatted())
                .font(.title2.weight(.bold).monospacedDigit())
                .foregroundStyle(ink)
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(accent.opacity(dark ? 0.1 : 0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func amountRows(title: String, values: [String: Int64]) -> some View {
        VStack(spacing: 7) {
            if values.isEmpty {
                HStack {
                    Text(title).foregroundStyle(muted)
                    Spacer()
                    Text("—").foregroundStyle(muted)
                }
                .font(.subheadline)
            } else {
                ForEach(values.keys.sorted(), id: \.self) { currency in
                    HStack {
                        Text(title).foregroundStyle(muted)
                        Spacer()
                        Text(money(values[currency] ?? 0, currency))
                            .fontWeight(.semibold)
                            .foregroundStyle(ink)
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func rewardRow(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
            Text(detail).font(.subheadline).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func referralURL(for code: String) -> URL? {
        ReferralProgramLinkPolicy.signupURL(
            code: code,
            siteOrigin: Bundle.main.object(forInfoDictionaryKey: "COSIGN_SITE_ORIGIN") as? String
        )
    }

    private func money(_ minor: Int64, _ currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        let fractionDigits = formatter.maximumFractionDigits
        let value = NSDecimalNumber(value: minor).multiplying(byPowerOf10: Int16(-fractionDigits))
        return formatter.string(from: value) ?? "\(currency) \(value.stringValue)"
    }

    private func rewardTitle(_ kind: String) -> String {
        switch kind {
        case "transaction_commission": "Paid deal commission"
        case "creator_earnings_100": "Creator reached $100"
        case "creator_earnings_1000": "Creator reached $1,000"
        case "creator_earnings_5000": "Creator reached $5,000"
        case "brand_first_paid_campaign": "Brand’s first paid campaign"
        case "brand_creator_payouts_10000": "Brand reached $10,000 in Creator payouts"
        case "creator_subscription_share", "brand_subscription_share": "Subscription share"
        case "subscription_month_6": "Six-month subscription milestone"
        case "subscription_month_12": "Twelve-month subscription milestone"
        default: "Referral reward"
        }
    }

    private func programState(_ value: ReferralProgramDashboard) -> String {
        guard value.program_enabled else { return "PENDING LAUNCH" }
        return value.referral_access_enabled ? "PROGRAM OPEN" : "ACCESS PAUSED"
    }

    @MainActor
    private func reload() async {
        generation += 1
        let requestGeneration = generation
        loading = true
        loadFailure = nil
        errorMessage = nil
        refreshErrorMessage = nil
        do {
            let authenticatedOwner = try await CosignBackend.client.auth.session.user.id
            guard requestGeneration == generation else { return }
            if ownerID != authenticatedOwner {
                accountGeneration += 1
                dashboard = nil
                statusMessage = nil
                claimingCurrency = nil
                claimOperationID = nil
                confirmedClaimAwaitingRefresh = nil
                claimGate = nil
            }
            ownerID = authenticatedOwner
            signedOut = false
            let receipts: [ReferralClaimReceipt]?
            if claimingCurrency == nil {
                receipts = try? await ReferralProgramService.recoverClaims(expectedOwnerID: authenticatedOwner)
                guard requestGeneration == generation else { return }
            } else {
                receipts = nil
            }
            let loaded = try await ReferralProgramService.load(expectedOwnerID: authenticatedOwner)
            guard requestGeneration == generation else { return }
            dashboard = loaded
            claimGate = nil
            loadFailure = nil
            if let claim = confirmedClaimAwaitingRefresh {
                ReferralClaimRequestStore.clear(
                    ownerID: authenticatedOwner, currency: claim.currency_code, requestID: claim.request_id
                )
                confirmedClaimAwaitingRefresh = nil
                statusMessage = "Claim confirmed in your Cosign balance ledger."
            }
            if let receipts, !receipts.isEmpty {
                for receipt in receipts {
                    ReferralClaimRequestStore.clear(
                        ownerID: authenticatedOwner, currency: receipt.currency_code, requestID: receipt.request_id
                    )
                }
                let confirmedAmounts = receipts.sorted { $0.currency_code < $1.currency_code }
                    .map { money($0.amount_minor, $0.currency_code) }
                statusMessage = "Confirmed earlier referral claims: \(confirmedAmounts.joined(separator: ", "))."
            }
        } catch let error as AuthError where error == .sessionMissing {
            guard requestGeneration == generation else { return }
            self.ownerID = nil
            accountGeneration += 1
            dashboard = nil
            statusMessage = nil
            loadFailure = nil
            errorMessage = nil
            refreshErrorMessage = nil
            claimingCurrency = nil
            claimOperationID = nil
            confirmedClaimAwaitingRefresh = nil
            claimGate = nil
            signedOut = true
        } catch ReferralProgramServiceError.ownerChanged {
            guard requestGeneration == generation else { return }
            ownerID = nil
            accountGeneration += 1
            dashboard = nil
            statusMessage = nil
            refreshErrorMessage = nil
            loadFailure = .accountChanged
            claimingCurrency = nil
            claimOperationID = nil
            confirmedClaimAwaitingRefresh = nil
            claimGate = nil
            signedOut = false
            errorMessage = "The signed-in account changed. Try again."
        } catch {
            guard requestGeneration == generation else { return }
            if claimNeedsRefresh {
                statusMessage = "Claim recorded. Refresh your balance before making another claim."
            }
            if dashboard != nil {
                loadFailure = nil
                refreshErrorMessage =
                    "Couldn’t refresh your referral dashboard. Your last confirmed status is still shown."
            } else {
                loadFailure = .unavailable
            }
        }
        if requestGeneration == generation { loading = false }
    }

    @MainActor
    private func watchAuthChanges() async {
        guard let client = try? CosignBackend.client else { return }
        for await (event, session) in client.auth.authStateChanges {
            guard !Task.isCancelled, event != .initialSession else { continue }
            let activeOwnerID = session?.user.id
            guard activeOwnerID != ownerID else { continue }

            generation += 1
            accountGeneration += 1
            ownerID = activeOwnerID
            dashboard = nil
            loadFailure = nil
            errorMessage = nil
            refreshErrorMessage = nil
            statusMessage = nil
            claimingCurrency = nil
            claimOperationID = nil
            confirmedClaimAwaitingRefresh = nil
            claimGate = nil
            signedOut = activeOwnerID == nil
            loading = activeOwnerID != nil
            if activeOwnerID != nil { await reload() }
        }
    }

    @MainActor
    private func claim(currency: String) async {
        guard !loading, claimingCurrency == nil, claimGate == nil, !claimNeedsRefresh, let ownerID,
              let currentDashboard = dashboard, currentDashboard.program_enabled,
              currentDashboard.referral_access_enabled,
              currentDashboard.summary.available[currency, default: 0] > 0 else { return }
        let operationID = UUID()
        let requestAccountGeneration = accountGeneration
        claimOperationID = operationID
        claimingCurrency = currency
        errorMessage = nil
        statusMessage = nil
        defer {
            if claimOperationID == operationID {
                claimingCurrency = nil
                claimOperationID = nil
            }
        }
        do {
            let claim = try await ReferralProgramService.claim(
                currencyCode: currency,
                expectedOwnerID: ownerID
            )
            guard requestAccountGeneration == accountGeneration,
                  self.ownerID == ownerID,
                  claimOperationID == operationID else { return }
            confirmedClaimAwaitingRefresh = claim
            statusMessage = "\(money(claim.amount_minor, claim.currency_code)) added to your Cosign balance ledger. Refreshing your balance…"
            await reload()
        } catch ReferralProgramServiceError.ownerChanged {
            guard requestAccountGeneration == accountGeneration,
                  self.ownerID == ownerID,
                  claimOperationID == operationID else { return }
            self.ownerID = nil
            dashboard = nil
            signedOut = false
            errorMessage = nil
            refreshErrorMessage = nil
            statusMessage = nil
            claimingCurrency = nil
            claimOperationID = nil
            confirmedClaimAwaitingRefresh = nil
            claimGate = nil
            await reload()
        } catch {
            guard requestAccountGeneration == accountGeneration,
                  self.ownerID == ownerID,
                  claimOperationID == operationID else { return }
            let activeOwnerID = (try? CosignBackend.client.auth.currentSession?.user.id) ?? nil
            guard requestAccountGeneration == accountGeneration,
                  self.ownerID == ownerID,
                  claimOperationID == operationID else { return }
            if activeOwnerID != ownerID {
                self.ownerID = activeOwnerID
                dashboard = nil
                signedOut = activeOwnerID == nil
                errorMessage = nil
                refreshErrorMessage = nil
                statusMessage = nil
                claimingCurrency = nil
                claimOperationID = nil
                confirmedClaimAwaitingRefresh = nil
                claimGate = nil
                if activeOwnerID != nil { await reload() }
                return
            }
            if let gate = error as? ReferralClaimGate {
                // A read started before this decline cannot unlock claims.
                generation += 1
                loading = false
                claimGate = gate
            } else {
                errorMessage = "We couldn’t confirm that claim. Refresh your balance and reward history before retrying."
            }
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

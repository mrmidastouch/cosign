import SwiftUI

/// A read-only tour of the Creator and Brand workspaces for builds that do not
/// have a configured Supabase account. It never reads or writes account data.
struct CosignProductPreviewView: View {
    private enum Workspace: String, CaseIterable, Identifiable {
        case creator = "Creator"
        case brand = "Brand"

        var id: String { rawValue }
    }

    private enum Destination: String, CaseIterable, Identifiable {
        case home = "Home"
        case explore = "Explore"
        case work = "Work"
        case inbox = "Inbox"
        case profile = "Profile"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .home: "square.grid.2x2"
            case .explore: "sparkle.magnifyingglass"
            case .work: "briefcase"
            case .inbox: "bubble.left.and.bubble.right"
            case .profile: "person.crop.circle"
            }
        }

        var brandTitle: String {
            self == .explore ? "Creators" : self == .work ? "Campaigns" : rawValue
        }
    }

    let onExit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var workspace: Workspace = .creator
    @State private var destination: Destination = .home

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.purple }
    private var border: Color { dark ? CosignTheme.darkBorder.opacity(0.42) : CosignTheme.lavenderWash }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                workspacePicker
                    .padding(.horizontal, 22)
                    .padding(.top, 12)

                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(workspace == .creator ? "CREATOR WORKSPACE" : "BRAND WORKSPACE")
                            .font(.caption.weight(.bold))
                            .tracking(1.3)
                            .foregroundStyle(accent)
                        Text(pageTitle)
                            .font(.system(size: 31, weight: .bold, design: .rounded))
                            .tracking(-0.8)
                            .foregroundStyle(ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 7)
                            .accessibilityAddTraits(.isHeader)
                        Text(pageDescription)
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)

                        previewNotice
                            .padding(.top, 18)

                        pageContent
                            .padding(.top, 22)
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.horizontal, 22)
                    .padding(.top, 25)
                    .padding(.bottom, 25)
                }
                .scrollIndicators(.hidden)

                tabBar
            }
        }
        .preferredColorScheme(colorScheme)
    }

    private var header: some View {
        ZStack {
            CosignCenteredWordmark(isDark: dark, width: 112)
            HStack {
                Button(action: onExit) {
                    Image(systemName: "chevron.left")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ink)
                        .frame(width: 44, height: 44)
                        .background(surface, in: Circle())
                        .overlay(Circle().stroke(border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to sign in")

                Spacer()

                Text("DEMO")
                    .font(.caption2.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 11)
                    .frame(minHeight: 32)
                    .background(dark ? CosignTheme.darkSurface : .white, in: Capsule())
                    .overlay(Capsule().stroke(border, lineWidth: 1))
                    .accessibilityLabel("Read-only demo")
            }
        }
        .frame(height: 52)
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var workspacePicker: some View {
        HStack(spacing: 5) {
            ForEach(Workspace.allCases) { option in
                Button {
                    workspace = option
                    destination = .home
                } label: {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(workspace == option ? ink : muted)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(workspace == option ? surface : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityValue(workspace == option ? "Selected" : "")
            }
        }
        .padding(4)
        .background(dark ? CosignTheme.darkSurface : CosignTheme.lavenderWash, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 1))
    }

    private var previewNotice: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "eye")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Preview only")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text("No account is signed in. Nothing here is saved or sent.")
                    .font(.caption)
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(dark ? CosignTheme.darkSurface : .white.opacity(0.8), in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(border, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private var pageTitle: String {
        switch destination {
        case .home: workspace == .creator ? "Your work, in one place." : "Your brand workspace."
        case .explore: workspace == .creator ? "Find your next opportunity." : "Discover creators."
        case .work: workspace == .creator ? "Your collaborations." : "Campaigns and reviews."
        case .inbox: "Conversations with context."
        case .profile: "Your Cosign profile."
        }
    }

    private var pageDescription: String {
        switch destination {
        case .home:
            workspace == .creator
                ? "A clear view of opportunities, active work, and what needs your attention."
                : "Campaign activity, creator conversations, and next steps for your team."
        case .explore:
            workspace == .creator
                ? "Browse briefs for TikTok Shop, UGC, and Meta Ads collaborations."
                : "Review creator profiles and organize campaign outreach."
        case .work:
            workspace == .creator
                ? "Applications, accepted work, deliverables, and agreements stay connected."
                : "Manage campaign drafts, published briefs, and applicant reviews."
        case .inbox:
            "Keep messages with the campaign or collaboration they belong to."
        case .profile:
            workspace == .creator
                ? "Show brands your experience, creative focus, and verified accounts."
                : "Share your company details and the kind of partnerships you want to build."
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch destination {
        case .home:
            overviewCard
            sectionHeading(workspace == .creator ? "Next steps" : "Campaign workflow")
                .padding(.top, 24)
            workflowCard
            sectionHeading(workspace == .creator ? "Opportunities" : "Creator discovery")
                .padding(.top, 24)
            entryCard
        case .explore:
            entryCard
            detailCard(
                symbol: workspace == .creator ? "slider.horizontal.3" : "checklist",
                title: workspace == .creator ? "Choose work that fits" : "Keep each brief organized",
                detail: workspace == .creator
                    ? "Campaign type, deliverables, and terms stay visible before you apply."
                    : "Brief requirements and review status stay with the campaign."
            )
            .padding(.top, 12)
        case .work:
            workflowCard
            detailCard(
                symbol: "lock.shield",
                title: "Private to your collaboration",
                detail: "Deal details and campaign conversations are scoped to the people working together."
            )
            .padding(.top, 12)
        case .inbox:
            emptyStateCard(
                symbol: "bubble.left.and.bubble.right",
                title: "Your inbox is ready when you are",
                detail: "Messages appear after you start or join a real campaign. No sample messages are shown here."
            )
        case .profile:
            profileCard
            detailCard(
                symbol: "checkmark.shield",
                title: "Verified details stay clear",
                detail: "Cosign distinguishes information you enter from connections confirmed by a provider."
            )
            .padding(.top, 12)
            discordSupportCard
                .padding(.top, 12)
        }
    }

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(workspace == .creator ? "Creator overview" : "Brand overview",
                      systemImage: workspace == .creator ? "sparkles" : "building.2")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer()
                Text("DEMO")
                    .font(.caption2.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(accent)
            }
            Divider().overlay(border)
            Text(workspace == .creator ? "Wallet and verified analytics" : "Campaign performance")
                .font(.headline)
                .foregroundStyle(ink)
            Text(workspace == .creator
                 ? "Payment and social data appear only after their services are connected and verified."
                 : "Performance totals appear only when approved providers supply verified data.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            statusPill(workspace == .creator ? "Not connected" : "No live data")
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private var workflowCard: some View {
        VStack(spacing: 0) {
            workflowRow("1", title: workspace == .creator ? "Explore a brief" : "Prepare a campaign", detail: "Review the scope and requirements.", last: false)
            workflowRow("2", title: workspace == .creator ? "Apply and connect" : "Review applicants", detail: "Keep decisions and context together.", last: false)
            workflowRow("3", title: "Work together", detail: "Track messages, deliverables, and next steps.", last: true)
        }
        .padding(.horizontal, 15)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private func workflowRow(_ number: String, title: String, detail: String, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(accent)
                .frame(width: 27, height: 27)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.caption).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(border).frame(height: 1).padding(.leading, 39) }
        }
    }

    private var entryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: workspace == .creator ? "doc.text.magnifyingglass" : "person.2")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(width: 42, height: 42)
                    .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                                in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text(workspace == .creator ? "Campaign Board" : "Creator discovery")
                        .font(.headline)
                        .foregroundStyle(ink)
                    Text(workspace == .creator
                         ? "See campaign types, deliverables, and requirements before applying."
                         : "Find potential partners and keep outreach tied to your campaigns.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 7) {
                ForEach(workspace == .creator ? ["UGC", "TikTok Shop", "Meta Ads"] : ["Briefs", "Applicants", "Outreach"], id: \.self) { item in
                    Text(item)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 29)
                        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas, in: Capsule())
                }
            }
            Button {
                destination = workspace == .creator ? .explore : .work
            } label: {
                HStack {
                    Text(workspace == .creator ? "See how discovery works" : "See campaign tools")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private var profileCard: some View {
        HStack(spacing: 14) {
            Image(systemName: workspace == .creator ? "person.crop.circle.fill" : "building.2.crop.circle")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(workspace == .creator ? "Creator profile" : "Brand profile")
                    .font(.headline).foregroundStyle(ink)
                Text("Your profile details will appear here after setup.")
                    .font(.subheadline).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private var discordSupportCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Need help?")
                .font(.headline)
                .foregroundStyle(ink)
            Text("Join Cosign on Discord for support. Keep passwords, payment details, and private account or campaign information out of public channels.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            Link(destination: CosignSupportLinks.discordInviteURL) {
                Label("Join Cosign on Discord", systemImage: "bubble.left.and.bubble.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accent)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .accessibilityHint("Opens the public Cosign Discord invite")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private func emptyStateCard(symbol: String, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(accent)
                .frame(width: 46, height: 46)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                            in: RoundedRectangle(cornerRadius: 14))
            Text(title).font(.headline).foregroundStyle(ink)
            Text(detail).font(.subheadline).foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private func detailCard(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .frame(width: 36, height: 36)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                            in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.caption).foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(border, lineWidth: 1))
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(ink)
            .accessibilityAddTraits(.isHeader)
    }

    private func statusPill(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.bold))
            .tracking(0.7)
            .foregroundStyle(muted)
            .padding(.horizontal, 9)
            .frame(minHeight: 27)
            .overlay(Capsule().stroke(border, lineWidth: 1))
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(Destination.allCases) { item in
                let selected = destination == item
                Button {
                    destination = item
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 18, weight: selected ? .semibold : .regular))
                        Text(workspace == .creator ? item.rawValue : item.brandTitle)
                            .font(.caption2.weight(selected ? .bold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(selected ? accent : muted)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(workspace == .creator ? item.rawValue : item.brandTitle)
                .accessibilityValue(selected ? "Selected" : "")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 5)
        .background(surface)
        .overlay(alignment: .top) { Rectangle().fill(border).frame(height: 1) }
    }
}

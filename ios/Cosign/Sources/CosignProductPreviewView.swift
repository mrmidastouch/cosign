import SwiftUI

/// A read-only tour of the Creator and Brand workspaces for builds that do not
/// have a configured Supabase account. It never reads or writes account data.
struct CosignProductPreviewView: View {
    private enum Workspace: String, CaseIterable, Identifiable {
        case creator = "Creator"
        case brand = "Brand"

        var id: String { rawValue }
    }

    private enum Destination: String, Identifiable {
        case desk = "Desk"
        case board = "Board"
        case community = "Community"
        case deals = "Deals"
        case training = "Training"
        case office = "Office"
        case campaigns = "Campaigns"
        case creators = "Creators"
        case contracts = "Contracts"
        case inbox = "Inbox"

        var id: String { rawValue }

        static func navigation(for workspace: Workspace) -> [Destination] {
            workspace == .creator
                ? [.desk, .board, .community, .deals, .training, .office]
                : [.desk, .campaigns, .creators, .contracts, .inbox]
        }

        var symbol: String {
            switch self {
            case .desk: "house"
            case .board: "rectangle.grid.2x2"
            case .community: "person.3"
            case .deals: "briefcase"
            case .training: "book.closed"
            case .office: "building.2"
            case .campaigns: "megaphone"
            case .creators: "person.2"
            case .contracts: "doc.text"
            case .inbox: "bubble.left.and.bubble.right"
            }
        }
    }

    let onExit: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var workspace: Workspace = .creator
    @State private var destination: Destination = .desk

    private var dark: Bool { colorScheme == .dark }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    // Keep small accent labels (including the fixed bottom navigation) above
    // WCAG's 4.5:1 text contrast threshold in light mode. The brand mark keeps
    // its brighter purple artwork; interface text uses the darker ink variant.
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var border: Color { dark ? CosignTheme.darkBorder : CosignTheme.lavenderWash }
    private var selectedBorder: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }
    private var navigationSeparator: Color {
        dark ? Color.white.opacity(0.48) : CosignTheme.appearanceAccent.opacity(0.9)
    }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                workspacePicker
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Color.clear
                                .frame(height: 25)
                                .accessibilityHidden(true)
                                .id("preview-content-top")
                            Text(workspace == .creator ? "CREATOR WORKSPACE" : "BRAND WORKSPACE")
                                .font(.subheadline.weight(.bold))
                                .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : 1.1)
                                .foregroundStyle(accent)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(pageTitle)
                                .font(.largeTitle.weight(.bold))
                                .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : -0.8)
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
                        .padding(.bottom, 25)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: destination) { _, _ in
                        scrollProxy.scrollTo("preview-content-top", anchor: .top)
                    }
                    .onChange(of: workspace) { _, _ in
                        scrollProxy.scrollTo("preview-content-top", anchor: .top)
                    }
                }

                tabBar
            }
        }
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
                    .font(.subheadline.weight(.bold))
                    .tracking(1)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(dark ? CosignTheme.darkSurface : .white, in: Capsule())
                    .overlay(Capsule().stroke(border, lineWidth: 1))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Read-only demo")
            }
        }
        .frame(minHeight: 52)
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var workspacePicker: some View {
        HStack(spacing: 5) {
            ForEach(Workspace.allCases) { option in
                Button {
                    workspace = option
                    destination = .desk
                } label: {
                    Text(option.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(workspace == option ? ink : muted)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(workspace == option ? surface : .clear, in: Capsule())
                        .overlay(Capsule().stroke(workspace == option ? selectedBorder : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityValue(workspace == option ? "Selected" : "")
            }
        }
        .padding(4)
        .background(dark ? canvas : CosignTheme.lavenderWash, in: Capsule())
        .overlay(Capsule().stroke(border, lineWidth: 1))
    }

    private var previewNotice: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "eye")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accent)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Preview only")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Text("No account is signed in. Example content is labeled; nothing is saved or sent.")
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
    }

    private var exampleBriefCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Example public brief")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                Spacer()
                Text("ILLUSTRATIVE")
                    .font(.caption.weight(.bold))
                    .tracking(0.8)
                    .foregroundStyle(accent)
            }
            Text("Short-form product story")
                .font(.headline)
                .foregroundStyle(ink)
            Text("A sample card showing where a campaign’s category, deliverables, and application requirements appear.")
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 7) {
                previewChip("UGC")
                previewChip("Example only")
            }
            Text("Fictional preview content. This is not a live offer.")
                .font(.caption)
                .foregroundStyle(muted)
                .padding(.top, 4)
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private func featureCard(
        symbol: String,
        eyebrow: String,
        title: String,
        detail: String,
        items: [String] = [],
        note: String? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .foregroundStyle(accent)
                Text(eyebrow)
                    .font(.caption.weight(.bold))
                    .tracking(0.9)
                    .foregroundStyle(accent)
                Spacer(minLength: 0)
                Text("PREVIEW")
                    .font(.caption.weight(.bold))
                    .tracking(0.6)
                    .foregroundStyle(muted)
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(ink)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
            if !items.isEmpty {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(items, id: \.self) { item in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Circle()
                                .fill(accent)
                                .frame(width: 6, height: 6)
                            Text(item)
                                .font(.subheadline)
                                .foregroundStyle(muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 2)
            }
            if let note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(muted)
                    .padding(.top, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .top) { Rectangle().fill(border).frame(height: 1) }
            }
        }
        .padding(17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(border, lineWidth: 1))
    }

    private func previewChip(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(ink)
            .padding(.horizontal, 10)
            .frame(minHeight: 29)
            .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas, in: Capsule())
    }

    private var pageTitle: String {
        switch destination {
        case .desk: workspace == .creator ? "Your work, in one place." : "Your brand workspace."
        case .board: "Find your next opportunity."
        case .community: "Your creator community."
        case .deals: "Your collaborations."
        case .training: "Learn at your own pace."
        case .office: "Your Creator Office."
        case .campaigns: "Campaigns and reviews."
        case .creators: "Discover creators."
        case .contracts: "Contracts, kept in context."
        case .inbox: "Conversations with context."
        }
    }

    private var pageDescription: String {
        switch destination {
        case .desk:
            workspace == .creator
                ? "A clear view of opportunities, active work, and what needs your attention."
                : "Campaign activity, creator conversations, and next steps for your team."
        case .board:
            "Compare TikTok Shop, UGC, and Meta Ads briefs before you apply."
        case .community:
            "Build trusted connections and choose what you share with each friend."
        case .deals:
            "Keep accepted work, deliverables, and campaign conversations connected."
        case .training:
            "Training will live here when the approved lessons are ready."
        case .office:
            "Manage your profile and see verified progress in one place."
        case .campaigns:
            "Prepare briefs, publish them when ready, and review applications in context."
        case .creators:
            "Explore published profiles and keep outreach connected to campaign work."
        case .contracts:
            "Review draft terms alongside the campaign and deliverables they cover."
        case .inbox:
            "Keep messages with the campaign or collaboration they belong to."
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch destination {
        case .desk:
            overviewCard
            sectionHeading(workspace == .creator ? "Next steps" : "Campaign workflow")
                .padding(.top, 24)
            workflowCard
            sectionHeading(workspace == .creator ? "Explore the Board" : "Find creators")
                .padding(.top, 24)
            entryCard
            if workspace == .brand {
                discordSupportCard.padding(.top, 12)
            }
        case .board:
            exampleBriefCard
            detailCard(
                symbol: "checklist",
                title: "Know the scope before applying",
                detail: "Campaign type, deliverables, rights, timing, and compensation terms belong in the brief."
            )
            .padding(.top, 12)
        case .community:
            featureCard(
                symbol: "person.3",
                eyebrow: "FRIENDS & CIRCLES",
                title: "Connections stay under your control",
                detail: "Choose who can see shared activity. Messaging and community features belong to your Creator workspace.",
                items: [
                    "Profile and activity sharing start private.",
                    "Provider metrics appear only after an approved connection is verified.",
                    "No real people or activity are included in this preview."
                ]
            )
        case .deals:
            featureCard(
                symbol: "briefcase",
                eyebrow: "ACCEPTED WORK",
                title: "Keep each collaboration organized",
                detail: "A real collaboration can bring its scope, deliverables, and campaign conversation together.",
                items: [
                    "Review the agreed campaign scope.",
                    "Submit a link for each deliverable.",
                    "Keep feedback and next steps with the deal."
                ],
                note: "This preview does not create a deal, sign a contract, or move money."
            )
        case .training:
            emptyStateCard(
                symbol: "book.closed",
                title: "Lessons are not available yet",
                detail: "The Training destination is in the product navigation. Its lesson library will open when the approved curriculum is ready."
            )
        case .office:
            profileCard
            featureCard(
                symbol: "chart.bar",
                eyebrow: "PROGRESS & ACCOUNT",
                title: "Verified activity shapes your progress",
                detail: "Rank and credits come from recorded product activity. Payment and social totals appear only when their services provide verified data.",
                note: "No rank, balance, or performance figures are invented in this demo."
            )
            .padding(.top, 12)
            discordSupportCard
                .padding(.top, 12)
        case .campaigns:
            featureCard(
                symbol: "megaphone",
                eyebrow: "CAMPAIGN WORKFLOW",
                title: "From a reviewed brief to applicants",
                detail: "Campaign tools keep the published brief version and its application review connected.",
                items: [
                    "Prepare and save a private draft.",
                    "Publish when the brief is ready.",
                    "Review applicants against the published terms."
                ],
                note: "No campaign records or performance totals are shown in this preview."
            )
        case .creators:
            featureCard(
                symbol: "person.2",
                eyebrow: "CREATOR DISCOVERY",
                title: "Find published Creator profiles",
                detail: "Review public profile details, then keep any outreach attached to the right campaign.",
                items: ["Niche", "Platform", "Published profile"],
                note: "No sample people or unverified performance numbers are shown."
            )
        case .contracts:
            featureCard(
                symbol: "doc.text",
                eyebrow: "DRAFT PREPARATION",
                title: "Review terms before a contract is sent",
                detail: "A draft can organize the accepted campaign scope, payment schedule, and additional notes for review.",
                items: [
                    "Terms stay attached to the campaign snapshot.",
                    "Saved drafts can be reviewed and revised.",
                    "Legal approval and signature evidence are not connected."
                ],
                note: "This preview does not send or sign an agreement."
            )
        case .inbox:
            emptyStateCard(
                symbol: "bubble.left.and.bubble.right",
                title: "Your inbox is ready when you are",
                detail: "Messages appear after a real campaign or collaboration connects people. No sample conversations are shown here."
            )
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
                    .font(.footnote.weight(.bold))
                    .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : 0.8)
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
                .foregroundStyle(ink)
                .accessibilityHidden(true)
                .frame(width: 27, height: 27)
                .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                Text(detail).font(.footnote).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 3)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
        .overlay(alignment: .bottom) {
            if !last { Rectangle().fill(border).frame(height: 1).padding(.leading, 39) }
        }
        .accessibilityElement(children: .combine)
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
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.ink)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 29)
                        .background(dark ? CosignTheme.darkCanvas : CosignTheme.canvas, in: Capsule())
                }
            }
            Button {
                destination = workspace == .creator ? .board : .campaigns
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
        DeskDiscordSupportCard(dark: dark, ink: ink, muted: muted, surface: surface)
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
            .font(.footnote.weight(.bold))
            .tracking(dynamicTypeSize.isAccessibilitySize ? 0 : 0.5)
            .foregroundStyle(muted)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .overlay(Capsule().stroke(border, lineWidth: 1))
    }

    private var tabBar: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                Menu {
                    ForEach(Destination.navigation(for: workspace)) { item in
                        Button {
                            destination = item
                        } label: {
                            Label(item.rawValue, systemImage: item.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: destination.symbol)
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(accent)
                            .frame(width: 36, height: 36)
                            .background(dark ? CosignTheme.darkCanvas : CosignTheme.lavenderWash,
                                        in: RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Navigate")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(muted)
                            Text(destination.rawValue)
                                .font(.headline.weight(.semibold))
                                .foregroundStyle(ink)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(muted)
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel("Workspace navigation, \(destination.rawValue)")
                .accessibilityHint("Choose a different workspace destination.")
                .accessibilityIdentifier("workspaceNavigationMenu")
                .padding(.horizontal, 8)
            } else {
                HStack(spacing: 0) {
                    ForEach(Destination.navigation(for: workspace)) { item in
                        destinationTab(item, scrollable: false)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .padding(.top, 5)
        .background(surface)
        .overlay(alignment: .top) { Rectangle().fill(navigationSeparator).frame(height: 1) }
    }

    private func destinationTab(_ item: Destination, scrollable: Bool) -> some View {
        let selected = destination == item
        return Button {
            destination = item
        } label: {
            VStack(spacing: 5) {
                Image(systemName: item.symbol)
                    .font(.system(size: 18, weight: selected ? .semibold : .regular))
                Text(item.rawValue)
                    .font(.footnote.weight(selected ? .bold : .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(1)
                    .minimumScaleFactor(scrollable ? 1 : 0.8)
                    .fixedSize(horizontal: scrollable, vertical: true)
            }
            .foregroundStyle(selected ? accent : muted)
            .frame(maxWidth: scrollable ? nil : .infinity, minHeight: 60)
            .padding(.horizontal, scrollable ? 10 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.rawValue)
        .accessibilityValue(selected ? "Selected" : "")
    }
}

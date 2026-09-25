import SwiftUI

// Reusable public surface for Board, Brand discovery, and campaign-detail
// navigation. It reads only server-published data through PublishedProfileService.
struct PublishedProfileView: View {
    let handle: String

    @Environment(\.colorScheme) private var colorScheme
    @State private var profile: PublishedProfile?
    @State private var avatarURL: URL?
    @State private var loading = true
    @State private var failed = false

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable().scaledToFit().frame(width: 132)
                        .foregroundStyle(ink).accessibilityLabel("Cosign")
                        .padding(.bottom, 14)

                    if loading {
                        ProgressView("Loading profile…")
                            .frame(maxWidth: .infinity, minHeight: 220)
                    } else if failed {
                        statePanel(
                            title: "Profile couldn't load",
                            message: "Check your connection and try again."
                        )
                        Button("Retry") { Task { await refresh() } }
                            .font(.headline).foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 52)
                            .background(CosignTheme.purple, in: Capsule())
                    } else if let profile {
                        profileContent(profile)
                    } else {
                        statePanel(
                            title: "Profile unavailable",
                            message: "This profile isn't published or the link may have changed."
                        )
                    }
                }
                .frame(maxWidth: 620, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 20).padding(.top, 34).padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .task(id: handle) { await refresh() }
    }

    @MainActor
    private func refresh() async {
        loading = true
        failed = false
        profile = nil
        avatarURL = nil
        do {
            let loaded = try await PublishedProfileService.load(handle: handle)
            guard !Task.isCancelled else { return }
            profile = loaded
            if let loaded {
                let signedURL = await PublishedProfileService.avatarURL(for: loaded)
                guard !Task.isCancelled else { return }
                avatarURL = signedURL
            }
        } catch {
            guard !Task.isCancelled else { return }
            failed = true
        }
        loading = false
    }

    private func profileContent(_ profile: PublishedProfile) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                avatar(profile.identity.display_name)
                Text(profile.identity.kind == .creator ? "Creator profile" : "Brand profile")
                    .font(.caption.weight(.bold)).textCase(.uppercase)
                    .tracking(1.4).foregroundStyle(CosignTheme.purple)
                Text(profile.identity.display_name)
                    .font(.largeTitle.weight(.bold)).tracking(-1)
                    .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                Text("@\(profile.identity.handle)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(CosignTheme.purple)
                if let bio = profile.identity.bio, !bio.isEmpty {
                    Text(bio).font(.body).foregroundStyle(muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
            .background(surface, in: RoundedRectangle(cornerRadius: 24))

            switch profile.details {
            case .creator(let details):
                creatorSections(details)
                if !profile.featuredAccounts.isEmpty {
                    featuredAccounts(profile.featuredAccounts)
                }
            case .brand(let details): brandSections(details)
            }
        }
    }

    private func avatar(_ name: String) -> some View {
        ZStack {
            Circle().fill(CosignTheme.lavenderWash)
            if let avatarURL {
                AsyncImage(url: avatarURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial(name)
                }
                .frame(width: 98, height: 98).clipShape(Circle())
            } else {
                initial(name)
            }
        }
        .frame(width: 98, height: 98)
        .accessibilityHidden(true)
    }

    private func initial(_ name: String) -> some View {
        Text(String(name.prefix(1)).uppercased())
            .font(.largeTitle.weight(.bold)).foregroundStyle(CosignTheme.purple)
    }

    private func creatorSections(_ details: PublishedCreatorDetails) -> some View {
        VStack(spacing: 18) {
            panel("Selected work") {
                let links = details.work_example_urls.compactMap { value -> URL? in
                    safeExternalURL(value)
                }
                if links.isEmpty {
                    Text("No public work links yet.").foregroundStyle(muted)
                } else {
                    ForEach(Array(links.enumerated()), id: \.offset) { index, url in
                        Link(destination: url) {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Work example \(index + 1)").fontWeight(.semibold)
                                    Text(url.host ?? url.absoluteString)
                                        .font(.footnote).foregroundStyle(muted)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                            }
                            .frame(maxWidth: .infinity, minHeight: 58)
                        }
                        .foregroundStyle(ink)
                        .accessibilityLabel("Work example \(index + 1), opens in browser")
                    }
                }
            }
            panel("Creative Signature") { chips(details.creative_signature) }
            panel("Niches & campaigns") {
                chips(details.niches)
                Text("Interested in")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                    .padding(.top, 12)
                chips(details.campaign_types.map(campaignLabel))
            }
        }
    }

    private func brandSections(_ details: PublishedBrandDetails) -> some View {
        VStack(spacing: 18) {
            panel("About the brand") {
                if let about = details.about, !about.isEmpty {
                    Text(about).foregroundStyle(muted)
                }
                fact("Industry", details.industry)
                fact("Years in business", String(details.years_in_business))
                if let website = safeExternalURL(details.website) {
                    Link("Visit website", destination: website)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(CosignTheme.purple)
                        .frame(minHeight: 44)
                        .accessibilityLabel("Visit website, opens in browser")
                }
            }
            panel("Campaign interests") {
                chips(details.campaign_types.map(campaignLabel))
                if let goal = details.partnership_goal, !goal.isEmpty {
                    Text(goal).foregroundStyle(muted).padding(.top, 12)
                }
            }
        }
    }

    private func featuredAccounts(_ accounts: [PublishedFeaturedSocialAccount]) -> some View {
        panel("Featured social accounts") {
            ForEach(Array(accounts.enumerated()), id: \.offset) { _, account in
                HStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(CosignTheme.purple)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.platformName).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text(account.display_handle ?? "Verified account")
                            .font(.footnote).foregroundStyle(muted).textSelection(.enabled)
                    }
                    Spacer()
                }
                .frame(minHeight: 48)
            }
        }
    }

    private func fact(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title).foregroundStyle(muted)
            Spacer()
            Text(value).fontWeight(.semibold).foregroundStyle(ink)
        }
        .font(.subheadline)
    }

    private func panel<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(24)
        .background(surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private func chips(_ values: [String]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 105), spacing: 8)], spacing: 8) {
            ForEach(values, id: \.self) { value in
                Text(value)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(dark ? CosignTheme.darkInk : CosignTheme.purple)
                    .frame(maxWidth: .infinity, minHeight: 38)
                    .padding(.horizontal, 8)
                    .background(dark ? Color(red: 52/255, green: 42/255, blue: 77/255)
                                : CosignTheme.lavenderWash, in: Capsule())
            }
        }
    }

    private func statePanel(title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.bold)).foregroundStyle(ink)
                .accessibilityAddTraits(.isHeader)
            Text(message).foregroundStyle(muted)
        }
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .padding(24)
        .background(surface, in: RoundedRectangle(cornerRadius: 22))
    }

    private func campaignLabel(_ value: String) -> String {
        switch value {
        case "tiktok_shop": "TikTok Shop"
        case "ugc": "UGC"
        case "meta_ads": "Meta Ads"
        default: value
        }
    }

    private func safeExternalURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }
}

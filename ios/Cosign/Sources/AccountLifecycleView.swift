import SwiftUI

private struct AccountPolicyLink: Identifiable {
    let title: String
    let url: URL

    var id: String { title }
}

struct AccountLifecycleView: View {
    let appearance: CosignAppearance

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    private var ink: Color { colorScheme == .dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { colorScheme == .dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { colorScheme == .dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { colorScheme == .dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Button { dismiss() } label: {
                    Label("Back to settings", systemImage: "chevron.left")
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(CosignTheme.purple)
                Text("Account and data")
                    .font(.largeTitle.weight(.bold))
                    .tracking(-1)
                    .foregroundStyle(ink)
                    .accessibilityAddTraits(.isHeader)

                statusCard(
                    title: "Account deletion",
                    status: "Not available",
                    detail: "There is no in-app deletion or request flow in this preview. Signing out ends your session; it does not delete your account or data."
                )
                statusCard(
                    title: "Data export",
                    status: "Not available",
                    detail: "Cosign does not currently provide a download of account or workspace data."
                )
                statusCard(
                    title: "Social accounts",
                    status: "Provider linking is not enabled",
                    detail: "A saved or displayed handle is not an authorization connection. Manage any direct provider authorization in that service’s own security settings."
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("Public policies")
                        .font(.headline)
                        .foregroundStyle(ink)
                    if let links = publicPolicyLinks {
                        ForEach(links) { item in
                            Link(destination: item.url) {
                                HStack {
                                    Text(item.title)
                                    Spacer()
                                    Image(systemName: "arrow.up.right")
                                        .accessibilityHidden(true)
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(ink)
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .accessibilityHint("Opens Cosign’s pre-launch status page")
                        }
                    } else {
                        Text("Policy pages are not linked in this app build because a public website origin has not been configured.")
                            .font(.subheadline)
                            .foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(18)
                .background(surface, in: RoundedRectangle(cornerRadius: 18))
            }
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(18)
        }
        .background(canvas.ignoresSafeArea())
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(colorScheme(for: appearance))
    }

    private func statusCard(title: String, status: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.headline).foregroundStyle(ink)
                Spacer(minLength: 12)
                Text(status).font(.caption.weight(.bold)).foregroundStyle(muted)
                    .multilineTextAlignment(.trailing)
            }
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 18))
    }

    private var publicPolicyLinks: [AccountPolicyLink]? {
        guard let rawOrigin = Bundle.main.object(forInfoDictionaryKey: "COSIGN_SITE_ORIGIN") as? String,
              let components = URLComponents(string: rawOrigin.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil,
              components.path.isEmpty || components.path == "/",
              components.query == nil,
              components.fragment == nil else { return nil }

        let paths: [(String, String)] = [
            ("Privacy status", "/privacy"),
            ("Terms status", "/terms"),
            ("Community status", "/community-guidelines"),
            ("Account deletion status", "/account-deletion"),
        ]
        return paths.compactMap { title, path in
            var routeComponents = components
            routeComponents.path = path
            guard let url = routeComponents.url else { return nil }
            return AccountPolicyLink(title: title, url: url)
        }
    }

    private func colorScheme(for appearance: CosignAppearance) -> ColorScheme? {
        switch appearance {
        case .light: .light
        case .dark: .dark
        case .system: nil
        }
    }
}

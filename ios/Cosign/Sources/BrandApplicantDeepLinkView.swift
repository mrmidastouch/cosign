import SwiftUI

// Opens a specific Brand application even when it is beyond the first queue
// page or belongs to a previously published campaign version.
struct BrandApplicantDeepLinkView: View {
    let applicationID: UUID
    let campaignID: UUID
    let workspaceID: UUID

    @Environment(\.colorScheme) private var colorScheme
    @State private var detail: BrandApplicantDeepLink?
    @State private var loading = true
    @State private var failed = false

    private var dark: Bool { colorScheme == .dark }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        Group {
            if let detail {
                BrandApplicantsView(
                    campaignID: campaignID,
                    version: detail.applicant.campaign_version,
                    title: detail.campaignTitle,
                    kind: detail.campaignKind,
                    initialApplicant: detail.applicant
                )
            } else {
                ZStack {
                    (dark ? CosignTheme.darkCanvas : CosignTheme.canvas)
                        .ignoresSafeArea()
                    VStack(spacing: 14) {
                        if loading {
                            ProgressView("Loading application…")
                        } else {
                            Text(failed ? "This application couldn't load." :
                                 "This application is unavailable.")
                                .font(.subheadline)
                                .foregroundStyle(muted)
                            if failed {
                                Button("Try again") { Task { await refresh() } }
                                    .buttonStyle(.borderedProminent)
                                    .tint(CosignTheme.purple)
                            }
                        }
                    }
                    .frame(maxWidth: 620, minHeight: 160)
                    .frame(maxWidth: .infinity)
                    .padding(18)
                    .background(surface, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 18)
                }
            }
        }
        .navigationTitle("Application")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: applicationID) { await refresh() }
    }

    @MainActor private func refresh() async {
        loading = true
        failed = false
        detail = nil
        do {
            detail = try await BrandApplicantsService.get(
                applicationID: applicationID, campaignID: campaignID,
                workspaceID: workspaceID
            )
            loading = false
        } catch {
            failed = true
            loading = false
        }
    }
}

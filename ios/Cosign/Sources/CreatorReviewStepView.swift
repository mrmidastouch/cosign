import SwiftUI

struct CreatorReviewStepView: View {
    let appearance: CosignAppearance
    let displayName: String
    let handle: String
    let connections: [CreatorSocialConnection]
    let draft: CreatorOnboardingDraft
    let onEditAccounts: () -> Void
    let onEditExperience: () -> Void
    let onEditNiches: () -> Void
    let onEditWork: () -> Void
    let onSaveProgress: () -> Void
    let onComplete: () async throws -> Void

    @State private var finishing = false
    @State private var finishError: String?

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var hasVerifiedAccount: Bool {
        connections.contains {
            $0.ownership_verified_at != nil &&
            [.connected, .syncPending, .healthy, .permissionLimited].contains($0.state)
        }
    }
    private var campaignLabels: String {
        let labels = ["tiktok_shop": "TikTok Shop", "ugc": "UGC", "meta_ads": "Meta Ads"]
        return draft.campaign_types.map { labels[$0] ?? $0 }.joined(separator: ", ")
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    CosignBackButton(title: "Back", isDark: dark, action: onEditWork)
                        .padding(.bottom, 28)

                    CosignCenteredWordmark(isDark: dark).padding(.bottom, 44)
                    Text("Creator setup · 5 of 5")
                        .font(.caption.weight(.semibold)).foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Review your profile")
                        .font(.largeTitle.weight(.bold)).tracking(-1.1)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("These details are saved to your account. Check them before finishing setup.")
                        .font(.subheadline).foregroundStyle(muted)
                        .padding(.top, 12).padding(.bottom, 28)

                    reviewSection("Your identity", edit: onEditAccounts, disabled: finishing) {
                        reviewRow("Name", displayName)
                        reviewRow("Cosign handle", "@\(handle)")
                        reviewRow("Profile photo", draft.avatar_path == nil ? "Not added" : "Saved")
                        reviewRow("Social accounts", connections.isEmpty
                                  ? "None linked" : "\(connections.count) account\(connections.count == 1 ? "" : "s") on record")
                        if !hasVerifiedAccount {
                            Text("Provider verification required before finishing")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                                .padding(.bottom, 8)
                        }
                    }
                    reviewSection("Experience and interests", edit: onEditExperience, disabled: finishing) {
                        reviewRow("Experience", draft.experience ?? "Missing")
                        reviewRow("Campaign types", campaignLabels.isEmpty ? "Missing" : campaignLabels)
                        reviewRow("About you", draft.bio ?? "Not added")
                    }
                    reviewSection("Niches and signature", edit: onEditNiches, disabled: finishing) {
                        reviewRow("Niches", draft.niches.isEmpty ? "Missing" : draft.niches.joined(separator: ", "))
                        reviewRow("Creative Signature", draft.creative_signature.isEmpty
                                  ? "Missing" : draft.creative_signature.joined(separator: ", "))
                    }
                    reviewSection("Your reel", edit: onEditWork, disabled: finishing) {
                        ForEach(draft.work_example_urls.indices, id: \.self) { index in
                            reviewRow("Example \(index + 1)", draft.work_example_urls[index])
                        }
                    }

                    Text(hasVerifiedAccount
                         ? "Your verified account is ready. Finish setup to open Creator Desk."
                         : "Your profile is saved. Social account linking isn’t available in this build, so Creator setup can’t finish yet.")
                        .font(.subheadline)
                        .foregroundStyle(dark ? CosignTheme.darkInk : Color(red: 64/255, green: 52/255, blue: 110/255))
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(dark ? Color(red: 52/255, green: 42/255, blue: 77/255) : CosignTheme.lavenderWash,
                                    in: RoundedRectangle(cornerRadius: 14))
                        .padding(.top, 4)
                    if let finishError {
                        Text(finishError)
                            .font(.footnote)
                            .foregroundStyle(dark ? CosignTheme.darkErrorInk : CosignTheme.errorInk)
                    }
                    Button {
                        Task { await finishSetup() }
                    } label: {
                        Text(finishing ? "Finishing…" : "Finish setup")
                    }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
                        .buttonStyle(.plain).foregroundStyle(.white)
                        .background(CosignTheme.purple, in: Capsule())
                        .disabled(!hasVerifiedAccount || finishing).padding(.top, 20)
                    Button(action: onSaveProgress) {
                        Text("Save progress and leave setup")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .foregroundStyle(ink)
                            .background(surface, in: Capsule())
                            .overlay(Capsule().stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(finishing)
                    .padding(.top, 9)
                }
                .frame(maxWidth: 540, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 24).padding(.top, 54).padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func reviewSection<Content: View>(
        _ title: String, edit: @escaping () -> Void,
        disabled: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title).font(.title3.weight(.bold)).foregroundStyle(ink)
                Spacer()
                Button("Edit", action: edit)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(CosignTheme.selectionAccent(isDark: dark))
                    .frame(minHeight: 44)
                    .disabled(disabled)
            }
            .padding(.bottom, 14)
            content()
        }
        .padding(21).frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17).stroke(CosignTheme.controlBorder(isDark: dark), lineWidth: 1)
        }
        .padding(.bottom, 16)
    }

    @MainActor
    private func finishSetup() async {
        guard hasVerifiedAccount, !finishing else { return }
        finishing = true
        finishError = nil
        do {
            try await onComplete()
        } catch {
            finishError = "We couldn’t finish setup. Your saved details are safe; try again or review them."
            finishing = false
        }
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).font(.footnote).foregroundStyle(muted)
                .frame(width: 110, alignment: .leading)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { muted.opacity(0.15).frame(height: 1) }
    }
}

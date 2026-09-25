import SwiftUI

struct BrandReviewStepView: View {
    let appearance: CosignAppearance
    let brandName: String
    let draft: BrandOnboardingDraft
    let onEditBusiness: () -> Void
    let onEditIntent: () -> Void

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    private var campaignLabels: String {
        let labels = [
            "tiktok_shop": "TikTok Shop",
            "ugc": "UGC",
            "meta_ads": "Meta Ads"
        ]
        return draft.campaign_types.map { labels[$0] ?? $0 }.joined(separator: ", ")
    }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: onEditIntent) {
                        Label("Back", systemImage: "arrow.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(ink)
                    .background(surface, in: Capsule())
                    .padding(.bottom, 28)

                    Image("CosignWordmark")
                        .renderingMode(dark ? .template : .original)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 132)
                        .foregroundStyle(ink)
                        .accessibilityLabel("Cosign")
                        .padding(.bottom, 44)

                    Text("Brand setup · 3 of 3")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Review your Brand setup")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("These details are saved to your private draft. Check them before finishing setup.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 28)

                    reviewSection("Business profile", edit: onEditBusiness) {
                        reviewRow("Brand name", brandName)
                        reviewRow("Logo", draft.logo_path == nil ? "Missing" : "Saved")
                        reviewRow("Work email", draft.work_email ?? "Missing")
                        Text("Work email is not verified")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.bottom, 9)
                        reviewRow("Website", draft.website ?? "Not added")
                        reviewRow("Years in business", draft.years_in_business.map(String.init) ?? "Missing")
                        reviewRow("Industry or focus", draft.industry ?? "Missing")
                        reviewRow("About the brand", draft.about ?? "Not added")
                    }
                    reviewSection("Creator work", edit: onEditIntent) {
                        reviewRow("Campaign types", campaignLabels.isEmpty ? "None selected" : campaignLabels)
                        reviewRow("Success goal", draft.partnership_goal ?? "Not added")
                    }

                    Text("Work email verification must be available before this setup can finish. Your draft is saved and will be here when you return.")
                        .font(.subheadline)
                        .foregroundStyle(dark ? CosignTheme.darkInk : Color(red: 64/255, green: 52/255, blue: 110/255))
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(dark ? Color(red: 52/255, green: 42/255, blue: 77/255) : CosignTheme.lavenderWash,
                                    in: RoundedRectangle(cornerRadius: 14))
                        .padding(.top, 4)

                    Button("Finish setup") {}
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .background(CosignTheme.purple, in: Capsule())
                        .disabled(true)
                        .padding(.top, 20)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 70)
            }
            .scrollIndicators(.hidden)
        }
        .preferredColorScheme(dark ? .dark : .light)
    }

    private func reviewSection<Content: View>(
        _ title: String,
        edit: @escaping () -> Void,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(ink)
                Spacer()
                Button("Edit", action: edit)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(CosignTheme.purple)
                    .frame(minHeight: 40)
            }
            .padding(.bottom, 14)
            content()
        }
        .padding(21)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(surface, in: RoundedRectangle(cornerRadius: 17))
        .overlay {
            RoundedRectangle(cornerRadius: 17).stroke(muted.opacity(0.18), lineWidth: 1)
        }
        .padding(.bottom, 16)
    }

    private func reviewRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(muted)
                .frame(width: 110, alignment: .leading)
            Text(value)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .top) { muted.opacity(0.15).frame(height: 1) }
    }
}

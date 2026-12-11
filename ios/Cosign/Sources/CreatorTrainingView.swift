import SwiftUI

enum CreatorTrainingAvailabilityCopy {
    static let title = "Training is locked."
    static let detail = "The Creator video curriculum is still being created. Lessons and quizzes will open when it’s ready."
    static let accessibilityLabel = "\(title) \(detail)"
    static let unavailableReason = "Training will unlock when the Creator video curriculum is ready."
    static let navigationHint = "The Creator video curriculum is still being created. Lessons and quizzes remain locked."
}

struct CreatorTrainingView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.cosignWorkspaceHeaderIsPresented) private var workspaceHeaderIsPresented

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var accent: Color { dark ? CosignTheme.darkAppearanceAccent : CosignTheme.appearanceAccent }

    var body: some View {
        ZStack {
            CosignWorkspaceBackground(isDark: dark)

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !workspaceHeaderIsPresented {
                        CosignWordmarkArtwork(isDark: dark, width: 126)
                    }

                    if !workspaceHeaderIsPresented {
                        pageTitle
                    }
                    availabilityCard
                }
                .frame(maxWidth: CosignTheme.workspaceContentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, CosignTheme.mobileContentInset)
                .padding(.top, 20)
                .padding(.bottom, 34)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            guard let analyticsOwnerID = ProductAnalyticsService.currentAuthenticatedActorID else { return }
            Task { await ProductAnalyticsService.recordPageView(.creatorTraining, expectedActorID: analyticsOwnerID) }
        }
    }

    private var pageTitle: some View {
        CosignWorkspacePageHeading(title: "Training", detail: nil, isDark: dark)
    }

    private var availabilityCard: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "lock.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 40, height: 40)
                .background(accent.opacity(dark ? 0.18 : 0.1), in: Circle())
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(CreatorTrainingAvailabilityCopy.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                    .fixedSize(horizontal: false, vertical: true)

                Text(CreatorTrainingAvailabilityCopy.detail)
                    .font(.subheadline)
                    .foregroundStyle(dark ? CosignTheme.darkMuted : CosignTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(availabilityCardSurface(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(CreatorTrainingAvailabilityCopy.accessibilityLabel)
        .accessibilityIdentifier("creator-training-availability")
    }

    private func availabilityCardSurface(cornerRadius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return Group {
            if dark {
                if #available(iOS 26.0, *) {
                    shape.glassEffect(.regular.tint(accent.opacity(0.12)), in: shape)
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay { shape.fill(CosignTheme.darkSurface.opacity(0.78)) }
                }
            } else {
                shape.fill(CosignTheme.contentGlassWash)
            }
        }
        .overlay {
            if dark {
                shape.strokeBorder(CosignTheme.darkSoftBorder, lineWidth: 1)
            } else {
                shape.strokeBorder(CosignTheme.contentGlassBorder, lineWidth: 1)
            }
        }
    }
}

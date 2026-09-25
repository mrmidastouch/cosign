import SwiftUI

struct BrandWorkspaceChoiceView: View {
    let appearance: CosignAppearance
    let workspaces: [BrandWorkspaceOption]
    let onChoose: (UUID) -> Void
    let onBack: () -> Void

    private var dark: Bool { appearance == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            (dark ? CosignTheme.darkCanvas : CosignTheme.canvas).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: onBack) {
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

                    Text("Brand workspaces")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(muted)
                        .padding(.bottom, 15)
                    Text("Choose your Brand")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Continue the saved setup for one of your Brands.")
                        .font(.subheadline)
                        .foregroundStyle(muted)
                        .padding(.top, 12)
                        .padding(.bottom, 28)

                    VStack(spacing: 11) {
                        ForEach(workspaces, id: \.workspaceID) { workspace in
                            Button {
                                onChoose(workspace.workspaceID)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(workspace.brandName)
                                            .font(.headline)
                                            .foregroundStyle(ink)
                                        Text("@\(workspace.handle)")
                                            .font(.footnote)
                                            .foregroundStyle(muted)
                                    }
                                    Spacer()
                                    Image(systemName: "arrow.right")
                                        .foregroundStyle(CosignTheme.purple)
                                }
                                .padding(.horizontal, 20)
                                .frame(maxWidth: .infinity, minHeight: 76)
                                .background(surface, in: RoundedRectangle(cornerRadius: 16))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 16)
                                        .stroke(muted.opacity(0.2), lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Continue \(workspace.brandName), @\(workspace.handle)")
                        }
                    }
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
}

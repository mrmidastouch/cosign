import SwiftUI

@main
struct CosignApp: App {
    var body: some Scene {
        WindowGroup {
            FoundationView()
                .preferredColorScheme(.light)
        }
    }
}

private struct FoundationView: View {
    var body: some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()

            GeometryReader { geometry in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Spacer(minLength: 72)

                        Image("CosignMark")
                            .resizable()
                            .scaledToFit()
                            .frame(width: 84, height: 84)
                            .padding(22)
                            .background(.white, in: RoundedRectangle(cornerRadius: 26))
                            .shadow(color: CosignTheme.purple.opacity(0.12), radius: 35, y: 18)
                            .background {
                                Circle()
                                    .fill(CosignTheme.lavenderWash)
                                    .frame(width: 290, height: 290)
                                    .blur(radius: 54)
                            }
                            .accessibilityHidden(true)

                        Text("Get cosigned.")
                            .font(.largeTitle.weight(.bold))
                            .tracking(-1.2)
                            .foregroundStyle(CosignTheme.ink)
                            .padding(.top, 34)

                        Text("A shared place for creator and brand work is on its way.")
                            .font(.body)
                            .foregroundStyle(CosignTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)

                        Spacer(minLength: 96)

                        Text("Account access is being prepared.")
                            .font(.footnote)
                            .foregroundStyle(CosignTheme.muted)
                            .padding(.bottom, 28)
                    }
                    .frame(maxWidth: 420, minHeight: geometry.size.height, alignment: .leading)
                    .padding(.horizontal, 28)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

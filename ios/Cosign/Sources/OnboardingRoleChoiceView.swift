import SwiftUI

enum SignupRole: String {
    case creator
    case brand
}

struct OnboardingRoleChoiceView: View {
    let onContinue: (SignupRole) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var selectedRole: SignupRole?

    var body: some View {
        ZStack {
            CosignTheme.canvas.ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Image("CosignWordmark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 132)
                        .accessibilityLabel("Cosign")
                        .padding(.bottom, 46)

                    Text("Getting started · Choose your path")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CosignTheme.muted)
                        .padding(.bottom, 16)

                    Text("Are you a creator or a brand?")
                        .font(.largeTitle.weight(.bold))
                        .tracking(-1.1)
                        .foregroundStyle(CosignTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Choose the space you want to set up first.")
                        .font(.subheadline)
                        .foregroundStyle(CosignTheme.muted)
                        .padding(.top, 12)
                        .padding(.bottom, 26)

                    roleCards

                    Button {
                        if let selectedRole { onContinue(selectedRole) }
                    } label: {
                        Text("Continue")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 54)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .background(
                        selectedRole == nil ? CosignTheme.purple.opacity(0.52) : CosignTheme.purple,
                        in: Capsule()
                    )
                    .disabled(selectedRole == nil)
                    .padding(.top, 18)
                }
                .frame(maxWidth: 560, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 54)
                .padding(.bottom, 48)
            }
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private var roleCards: some View {
        if horizontalSizeClass == .compact || dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 12) {
                roleCard(.creator)
                roleCard(.brand)
            }
        } else {
            HStack(alignment: .top, spacing: 12) {
                roleCard(.creator)
                roleCard(.brand)
            }
        }
    }

    private func roleCard(_ role: SignupRole) -> some View {
        let selected = selectedRole == role
        return Button {
            selectedRole = role
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(selected ? CosignTheme.purple : CosignTheme.muted)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 7) {
                    Text(role == .creator ? "Creator" : "Brand")
                        .font(.headline)
                        .foregroundStyle(CosignTheme.ink)
                    Text(role == .creator
                         ? "Find the right work and keep your partnerships in one place."
                         : "Build campaigns and work closely with creators.")
                        .font(.footnote)
                        .foregroundStyle(CosignTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .padding(18)
            .background(
                selected ? Color(red: 247.0 / 255, green: 243.0 / 255, blue: 1) : .white,
                in: RoundedRectangle(cornerRadius: 18)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18)
                    .stroke(selected ? CosignTheme.purple : CosignTheme.lavenderWash, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(role == .creator ? "Creator" : "Brand")
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityHint(role == .creator
                           ? "Find the right work and keep your partnerships in one place."
                           : "Build campaigns and work closely with creators.")
    }
}

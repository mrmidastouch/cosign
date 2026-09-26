import SwiftUI

enum BrandBillingAvailability {
    static var previewReady: Bool {
        flag("COSIGN_ENABLE_BRAND_BILLING_PREVIEW")
            && flag("COSIGN_ENABLE_BRAND_DESK_PREVIEW")
    }

    private static func flag(_ key: String) -> Bool {
        let value = Bundle.main.object(forInfoDictionaryKey: key)
        return value as? String == "YES" || value as? Bool == true
    }
}

struct BrandBillingView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool { colorScheme == .dark }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Button { dismiss() } label: {
                            Label("Close", systemImage: "xmark")
                                .font(.subheadline.weight(.semibold))
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Close billing and plan")
                        Spacer()
                        Image("CosignWordmark").renderingMode(dark ? .template : .original)
                            .resizable().scaledToFit().frame(width: 104).foregroundStyle(ink)
                            .accessibilityLabel("Cosign")
                    }
                    Text("Billing & plan")
                        .font(.title2.weight(.bold)).tracking(-0.5)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                        .padding(.top, 14).padding(.bottom, 18)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No subscription is active")
                            .font(.headline).foregroundStyle(ink)
                        Text("Cosign has no paid subscription plan at launch.")
                            .font(.subheadline).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Divider().overlay(dark ? Color.white.opacity(0.12) : CosignTheme.lavenderWash)
                            .padding(.vertical, 4)
                        Text("Campaign funding")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(ink)
                        Text("Funding setup is unavailable until Cosign selects and configures a payment provider.")
                            .font(.subheadline).foregroundStyle(muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Configure funding") { }
                            .buttonStyle(.borderedProminent).tint(CosignTheme.purple)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .disabled(true)
                            .accessibilityHint("Unavailable until a payment provider is selected")
                    }
                    .padding(18)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(surface, in: RoundedRectangle(cornerRadius: 17))
                    .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(
                        dark ? Color.white.opacity(0.1) : CosignTheme.lavenderWash, lineWidth: 1
                    ))
                }
                .frame(maxWidth: 620, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 28)
            }
            .scrollIndicators(.hidden)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

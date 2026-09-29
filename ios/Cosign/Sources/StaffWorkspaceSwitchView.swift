import SwiftUI

private enum StaffWorkspaceSection: String, CaseIterable, Identifiable {
    case creator = "Creator"
    case brand = "Brand"

    var id: String { rawValue }
}

/// Staff can navigate between the two product sections. This screen deliberately
/// does not grant access to Creator or Brand account data or private actions.
struct StaffWorkspaceSwitchView: View {
    let appearance: CosignAppearance
    @State private var section: StaffWorkspaceSection = .creator
    @Environment(\.colorScheme) private var colorScheme

    private var dark: Bool {
        appearance == .dark || (appearance == .system && colorScheme == .dark)
    }
    private var ink: Color { dark ? CosignTheme.darkInk : CosignTheme.ink }
    private var muted: Color { dark ? CosignTheme.darkMuted : CosignTheme.muted }
    private var canvas: Color { dark ? CosignTheme.darkCanvas : CosignTheme.canvas }
    private var surface: Color { dark ? CosignTheme.darkSurface : .white }

    var body: some View {
        ZStack {
            canvas.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                HStack {
                    Image("CosignWordmark").renderingMode(dark ? .template : .original)
                        .resizable().scaledToFit().frame(width: 126).foregroundStyle(ink)
                        .accessibilityLabel("Cosign")
                    Spacer()
                    Picker("Workspace section", selection: $section) {
                        ForEach(StaffWorkspaceSection.allCases) { option in
                            Text(option.rawValue).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)
                    .accessibilityLabel("Workspace section")
                    .accessibilityHint("Switch between Creator and Brand sections")
                    .accessibilityIdentifier("staffWorkspaceSectionPicker")
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Staff workspace").font(.caption.weight(.bold))
                        .tracking(1.2).foregroundStyle(CosignTheme.purple)
                    Text("\(section.rawValue) section")
                        .font(.system(size: 30, weight: .bold)).tracking(-0.7)
                        .foregroundStyle(ink).accessibilityAddTraits(.isHeader)
                    Text("This switch changes which Cosign section you are viewing. Creator profiles, Brand workspaces, and private account actions remain protected by their own access rules.")
                        .font(.subheadline).foregroundStyle(muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(surface, in: RoundedRectangle(cornerRadius: 22))

                Spacer(minLength: 0)
            }
            .frame(maxWidth: 620)
            .padding(.horizontal, 20)
            .padding(.top, 14)
        }
        .preferredColorScheme(dark ? .dark : appearance == .light ? .light : nil)
    }
}

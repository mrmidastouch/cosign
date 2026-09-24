import SwiftUI

@main
struct CosignApp: App {
    var body: some Scene {
        WindowGroup {
            FoundationView()
        }
    }
}

private struct FoundationView: View {
    var body: some View {
        VStack(spacing: 16) {
            Text("Cosign")
                .font(.largeTitle.weight(.semibold))
                .foregroundStyle(Color(red: 0.39, green: 0.25, blue: 0.62))

            Text("The app is being built.")
                .font(.body)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.99, green: 0.98, blue: 0.97))
    }
}

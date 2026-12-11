import SwiftUI
import TikTokOpenSDKCore

/// TikTok Login Kit returns through a Universal Link. Forward the callback to
/// TikTok's SDK while leaving the email-auth handler on AccountEntryGateView
/// intact; it independently validates Cosign's own auth scheme and paths.
struct NativeTikTokCallbackForwarder: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                _ = TikTokURLHandler.handleOpenURL(url)
            }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                guard let url = activity.webpageURL else { return }
                _ = TikTokURLHandler.handleOpenURL(url)
            }
    }
}

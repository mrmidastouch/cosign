import Foundation

enum NativeAuthCallbackURL {
    static func make(bundleIdentifier: String?, path: String) -> URL? {
        guard let bundleIdentifier,
              bundleIdentifier.range(
                of: #"^[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+$"#,
                options: .regularExpression
              ) != nil,
              ["/recovery", "/signup-confirmation"].contains(path) else { return nil }

        var components = URLComponents()
        components.scheme = bundleIdentifier
        components.host = "auth"
        components.path = path
        return components.url
    }
}

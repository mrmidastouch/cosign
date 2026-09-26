import Foundation

@main
enum NativeAuthCallbackURLTests {
    static func main() {
        let bundleID = "com.example.cosign"
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/recovery")?.absoluteString
                == "com.example.cosign://auth/recovery"
        )
        precondition(
            NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/signup-confirmation")?.absoluteString
                == "com.example.cosign://auth/signup-confirmation"
        )
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: bundleID, path: "/unknown") == nil)
        precondition(NativeAuthCallbackURL.make(bundleIdentifier: "invalid", path: "/recovery") == nil)
        print("Native Auth callback URL tests passed.")
    }
}

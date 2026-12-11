import Foundation

/// A UI-only snapshot for deciding when cached staff data must be discarded.
/// Authorization still comes from the server on every staff RPC.
struct StaffSensitiveSessionSnapshot: Equatable {
    let ownerID: UUID?
    let assuranceLevel: String?

    init(ownerID: UUID?, accessToken: String?) {
        self.ownerID = ownerID
        self.assuranceLevel = Self.assuranceLevel(in: accessToken)
    }

    private static func assuranceLevel(in accessToken: String?) -> String? {
        guard let accessToken else { return nil }
        let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }

        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let padding = (4 - payload.count % 4) % 4
        payload += String(repeating: "=", count: padding)
        guard let data = Data(base64Encoded: payload),
              let claims = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assuranceLevel = claims["aal"] as? String,
              !assuranceLevel.isEmpty else { return nil }
        return assuranceLevel
    }
}

enum StaffSensitiveSessionRefreshPolicy {
    /// Clear private staff content when the account, MFA assurance, or session
    /// changes. An ordinary token refresh with the same user and assurance
    /// level can keep the current screen. The server remains authoritative.
    static func shouldInvalidatePrivateContent(
        event: String,
        previous: StaffSensitiveSessionSnapshot?,
        next: StaffSensitiveSessionSnapshot
    ) -> Bool {
        if event == "INITIAL_SESSION" {
            return previous.map { $0 != next } ?? false
        }
        guard let previous else { return true }
        guard previous.ownerID == next.ownerID,
              previous.assuranceLevel == next.assuranceLevel else { return true }
        if event == "TOKEN_REFRESHED" {
            return previous.assuranceLevel == nil || next.assuranceLevel == nil
        }
        return true
    }
}

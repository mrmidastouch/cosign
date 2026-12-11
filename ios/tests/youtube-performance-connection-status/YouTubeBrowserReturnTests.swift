import Foundation

func youtubeBrowserReturnAcceptance() {
    let state = String(repeating: "S", count: 43)
    let otherState = String(repeating: "T", count: 43)
    let callback = URL(string: "com.join-cosign.ios://youtube-connection?state=\(state)&result=connected")!
    precondition(
        NativeYouTubeConnectionPolicy.callbackResult(
            callback, expectedState: state, expectedScheme: "com.join-cosign.ios"
        ) == "connected",
        "A callback is accepted only when its exact attempt state and scheme match."
    )
    precondition(
        NativeYouTubeConnectionPolicy.callbackResult(
            callback, expectedState: otherState, expectedScheme: "com.join-cosign.ios"
        ) == nil,
        "A callback for another authorization attempt is treated as an untrusted return."
    )
    precondition(
        NativeYouTubeConnectionPolicy.callbackResult(
            URL(string: "com.join-cosign.ios://youtube-connection?state=\(state)&result=cancelled")!,
            expectedState: state, expectedScheme: "com.join-cosign.ios"
        ) == "cancelled",
        "An exact provider cancellation remains a distinct explicit outcome."
    )
    for invalid in [
        "https://youtube-connection?state=\(state)&result=connected",
        "com.join-cosign.ios://wrong-host?state=\(state)&result=connected",
        "com.join-cosign.ios://youtube-connection?state=\(state)&result=connected&extra=1",
        "com.join-cosign.ios://youtube-connection?state=\(state)&result=unknown",
    ] {
        precondition(
            NativeYouTubeConnectionPolicy.callbackResult(
                URL(string: invalid)!, expectedState: state, expectedScheme: "com.join-cosign.ios"
            ) == nil,
            "Malformed, cross-scheme, extra-parameter, and unknown-result callbacks are rejected."
        )
    }

    let connectionID = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    let verifiedAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-5))
    let payload = """
    {"ok":true,"connection":{"id":"\(connectionID.uuidString)","platform":"youtube","display_handle":"QA channel","state":"connected","ownership_verified_at":"\(verifiedAt)"}}
    """
    let receipt = try! JSONDecoder().decode(NativeYouTubeCompleteResponse.self, from: Data(payload.utf8))
    precondition(receipt.isVerified, "A same-attempt receipt with server-verified YouTube ownership is accepted.")
    precondition(receipt.connection.id == connectionID, "Recovery returns the exact receipt connection ID.")

    let unverifiedPayload = payload
        .replacingOccurrences(of: "youtube", with: "tiktok")
    let unverified = try! JSONDecoder().decode(NativeYouTubeCompleteResponse.self, from: Data(unverifiedPayload.utf8))
    precondition(!unverified.isVerified, "A receipt for another provider cannot recover YouTube authorization.")

    let ownerID = UUID()
    let channel = NativeYouTubeChannelCandidate(channel_id: "UC_QA_Channel_1", display_name: "QA Channel")
    precondition(channel.isValid, "A provider-returned well-formed channel can be offered for explicit choice.")
    let pending = NativeYouTubePendingChannelSelection(state: state, ownerID: ownerID, channels: [channel])
    precondition(pending.state == state && pending.ownerID == ownerID && pending.channels == [channel],
                 "Pending channel options remain pinned to the original attempt and owner.")
    precondition(!NativeYouTubeChannelCandidate(channel_id: "bad/channel", display_name: "QA").isValid,
                 "Malformed provider channel IDs cannot enter the selection sheet.")
}

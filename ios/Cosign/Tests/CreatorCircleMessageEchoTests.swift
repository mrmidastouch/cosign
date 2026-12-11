import Foundation

@main
enum CreatorCircleMessageEchoTests {
    static func main() {
        let ownerID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let otherOwnerID = UUID(uuidString: "00000000-0000-0000-0000-000000000002")!
        let circleID = UUID(uuidString: "00000000-0000-0000-0000-000000000003")!
        let otherCircleID = UUID(uuidString: "00000000-0000-0000-0000-000000000004")!
        let channelID = UUID(uuidString: "00000000-0000-0000-0000-000000000005")!
        let otherChannelID = UUID(uuidString: "00000000-0000-0000-0000-000000000006")!
        let requestID = UUID(uuidString: "00000000-0000-0000-0000-000000000007")!
        let messageID = UUID(uuidString: "00000000-0000-0000-0000-000000000008")!
        let otherMessageID = UUID(uuidString: "00000000-0000-0000-0000-000000000009")!
        let echo = CreatorCircleMessageEcho(
            ownerID: ownerID,
            circleID: circleID,
            channelID: channelID,
            requestID: requestID,
            body: "Hello Circle",
            serverMessageID: messageID,
            status: .sent
        )

        precondition(CreatorCircleMessageEchoPolicy.matchesScope(
            echo, ownerID: ownerID, circleID: circleID, channelID: channelID
        ))
        precondition(!CreatorCircleMessageEchoPolicy.matchesScope(
            echo, ownerID: otherOwnerID, circleID: circleID, channelID: channelID
        ), "A prior owner's optimistic message must never appear in another account.")
        precondition(!CreatorCircleMessageEchoPolicy.matchesScope(
            echo, ownerID: ownerID, circleID: otherCircleID, channelID: channelID
        ))
        precondition(!CreatorCircleMessageEchoPolicy.matchesScope(
            echo, ownerID: ownerID, circleID: circleID, channelID: otherChannelID
        ), "A channel switch must hide and clear the previous channel's echo.")

        precondition(!CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: nil, visibleMessageIDs: [messageID]
        ), "An unconfirmed echo cannot be removed just because another row is visible.")
        precondition(!CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: messageID, visibleMessageIDs: [otherMessageID]
        ))
        precondition(CreatorCircleMessageEchoPolicy.shouldClear(
            serverMessageID: messageID, visibleMessageIDs: [messageID]
        ), "A confirmed echo clears only after its exact server message arrives.")
        precondition(CreatorCircleMessageEchoStatus.sending.label == "Sending…")
        precondition(CreatorCircleMessageEchoStatus.sent.label == "Sent")
        precondition(CreatorCircleMessageEchoStatus.unconfirmed.label.contains("retry the same message"))

        print("Creator Circle message echo tests passed.")
    }
}

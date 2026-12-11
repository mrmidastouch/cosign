let roomMessage = "Review https://example.com/brief, then " +
    "https://example.com/work_(v2). Avoid http://example.com and " +
    "https://creator:secret@example.com/private."
let roomLinks = DealMessageLinkPolicy.safeLinks(in: roomMessage)
let roomMessageNSString = roomMessage as NSString
precondition(roomLinks.count == 2, "Campaign rooms should link only safe HTTPS URLs.")
precondition(
    roomMessageNSString.substring(with: roomLinks[0].range) == "https://example.com/brief",
    "Sentence punctuation must remain outside a campaign room link."
)
precondition(
    roomMessageNSString.substring(with: roomLinks[1].range) == "https://example.com/work_(v2)",
    "Balanced parentheses must remain inside a campaign room link."
)
precondition(
    roomLinks.allSatisfy { $0.url.scheme == "https" },
    "Campaign room links must use HTTPS."
)
let attributedRoomMessage = DealMessageLinkPolicy.attributedText(in: roomMessage)
let linkedRangeInString = Range(roomLinks[0].range, in: roomMessage)!
let linkedStart = AttributedString.Index(linkedRangeInString.lowerBound, within: attributedRoomMessage)!
let linkedEnd = AttributedString.Index(linkedRangeInString.upperBound, within: attributedRoomMessage)!
precondition(
    attributedRoomMessage[linkedStart..<linkedEnd].link == roomLinks[0].url,
    "The shared chat renderer must attach the validated URL to link text."
)

print("Campaign room message link checks passed")

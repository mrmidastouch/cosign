import Foundation

let timedOut = CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: true,
    sameRoom: true,
    sameUser: true,
    error: URLError(.timedOut)
)
precondition(timedOut)

let wrappedOfflineError = NSError(
    domain: "RoomTransport",
    code: 1,
    userInfo: [NSUnderlyingErrorKey: URLError(.notConnectedToInternet)]
)
precondition(CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: true,
    sameRoom: true,
    sameUser: true,
    error: wrappedOfflineError
))

let authorizationError = NSError(domain: "PostgrestError", code: 42501)
precondition(!CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: true,
    sameRoom: true,
    sameUser: true,
    error: authorizationError
))

precondition(!CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: true,
    sameRoom: false,
    sameUser: true,
    error: URLError(.networkConnectionLost)
))
precondition(!CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: true,
    sameRoom: true,
    sameUser: false,
    error: URLError(.networkConnectionLost)
))
precondition(!CampaignRoomRefreshPolicy.canKeepLoadedContent(
    hasLoadedContent: false,
    sameRoom: true,
    sameUser: true,
    error: URLError(.networkConnectionLost)
))

precondition(CampaignRoomRefreshPolicy.isConfirmedAccessDenial("42501"))
precondition(CampaignRoomRefreshPolicy.isConfirmedAccessDenial("28000"))
precondition(!CampaignRoomRefreshPolicy.isConfirmedAccessDenial("23505"))

print("Campaign room refresh retention checks passed")

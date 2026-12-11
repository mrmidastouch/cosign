import Foundation

precondition(CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
    ownerIsCurrent: true,
    roomIsCurrent: true,
    authorizationWasRejected: false,
    recoveryStateWasInvalid: false
), "A transient history-read failure can resubmit the exact pinned room message.")

precondition(!CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
    ownerIsCurrent: false,
    roomIsCurrent: true,
    authorizationWasRejected: false,
    recoveryStateWasInvalid: false
), "A saved room message must not be sent after the signed-in owner changes.")

precondition(!CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
    ownerIsCurrent: true,
    roomIsCurrent: false,
    authorizationWasRejected: false,
    recoveryStateWasInvalid: false
), "A saved room message must not cross into another campaign or channel.")

precondition(!CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
    ownerIsCurrent: true,
    roomIsCurrent: true,
    authorizationWasRejected: true,
    recoveryStateWasInvalid: false
), "Authorization failures must stop the retry before another send RPC.")

precondition(!CampaignRoomRetryPolicy.mayFallbackToPinnedSend(
    ownerIsCurrent: true,
    roomIsCurrent: true,
    authorizationWasRejected: false,
    recoveryStateWasInvalid: true
), "Invalid or mismatched room state must not be treated as a transient read failure.")

print("Campaign room pinned-message retry policy checks passed")

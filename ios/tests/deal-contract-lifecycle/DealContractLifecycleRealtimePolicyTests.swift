import Foundation

private func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

let creator = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
let other = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

@main
private struct DealContractLifecycleRealtimePolicyTests {
    static func main() {
        expect(DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: false
        ), "listen while the agreement is visible and active")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: false, isCancelled: false
        ), "stop the Realtime listener when backgrounded")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.shouldListen(
            isSceneActive: true, isCancelled: true
        ), "stop the listener after cancellation")
        expect(DealContractLifecycleRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: false, isBusy: false
        ), "refresh after an active invalidation")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: true, isBusy: false
        ), "do not overlap a status fetch")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.canRefresh(
            isSceneActive: true, isCancelled: false, isLoading: false, isBusy: true
        ), "do not refresh over an agreement action")
        expect(DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
            expectedOwnerID: creator, currentOwnerID: creator
        ), "accept events only for the authenticated owner")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
            expectedOwnerID: creator, currentOwnerID: other
        ), "reject a different signed-in owner")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.acceptsOwner(
            expectedOwnerID: creator, currentOwnerID: nil
        ), "reject events after sign-out")
        expect(DealContractLifecycleRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "replace a stale agreement channel after a confirmed connection")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: false,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: false
        ), "do not retry an initial subscription failure")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: false,
            isCancelled: false
        ), "do not reconnect a background agreement screen")
        expect(!DealContractLifecycleRealtimeRefreshPolicy.shouldReplaceUnsubscribedChannel(
            hasSubscribed: true,
            isStillUnsubscribed: true,
            isSceneActive: true,
            isCancelled: true
        ), "do not restart a cancelled agreement listener")

        print("Deal contract Realtime refresh policy checks passed.")
    }
}

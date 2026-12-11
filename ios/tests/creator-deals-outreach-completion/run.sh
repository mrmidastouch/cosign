#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deals-outreach-completion.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

view_source="$repo_root/ios/Cosign/Sources/CreatorDealsView.swift"
service_source="$repo_root/ios/Cosign/Sources/CreatorDealsService.swift"
context_source="$test_dir/CreatorDealsRequestContext.swift"
owner_policy_source="$test_dir/CreatorOutreachResponseOwnerPolicy.swift"
realtime_policy_source="$test_dir/CreatorDealsRealtimeRefreshPolicy.swift"
swift_compiler=$(xcrun --find swiftc)

"$swift_compiler" -parse "$view_source" "$service_source"

python3 - "$view_source" "$service_source" "$context_source" "$owner_policy_source" "$realtime_policy_source" <<'PY'
from pathlib import Path
import sys

view_path, service_path, context_path, owner_policy_path, realtime_policy_path = map(Path, sys.argv[1:])
view = view_path.read_text()
service = service_path.read_text()

realtime_marker = "enum CreatorDealsRealtimeRefreshPolicy {"
start = view.index(realtime_marker)
opening = view.index("{", start)
depth = 0
for index in range(opening, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            realtime_policy_path.write_text("import Foundation\n\n" + view[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed CreatorDealsRealtimeRefreshPolicy declaration")

start = view.index("@MainActor private func performOutreachResponse(")
end = view.index("@MainActor @discardableResult private func discardOutreachAttempt(", start)
response = view[start:end]
assert response.count("await clearOutreachBusyIfCurrentOwner(") == 4, \
    "Every completion path that finds the row no longer visible must release busy state when its owner still matches."
assert "CreatorDealsRequestContext.acceptsOutreachCompletionCleanup(" in view
assert "responseBusyIDs.remove(dealID)" in view
assert "await flushPendingRealtimeRefresh()" in view
assert "CreatorDealsRequestContext.acceptsOutreachResponse(" in view, \
    "Response and retry mutations must still require the deal to remain visible."
realtime = view[view.index("let reconnectTask = Task { @MainActor in", view.index("@MainActor private func refreshWhileActive()")):
               view.index("let fallbackRefreshTask", view.index("@MainActor private func refreshWhileActive()"))]
assert "guard case .unsubscribed = status, hasSubscribed else { continue }" in realtime
assert "CreatorDealsRealtimeRefreshPolicy.reconnectGraceNanoseconds" in realtime
assert "await client.removeChannel(channel)" in realtime and "realtimeConnectionGeneration += 1" in realtime
assert "currentOwnerID == ownerID" in realtime and "listOwnerID == ownerID" in realtime

marker = "enum CreatorDealsRequestContext {"
start = view.index(marker)
opening = view.index("{", start)
depth = 0
for index in range(opening, len(view)):
    if view[index] == "{":
        depth += 1
    elif view[index] == "}":
        depth -= 1
        if depth == 0:
            context_path.write_text("import Foundation\n\n" + view[start:index + 1] + "\n")
            break
else:
    raise AssertionError("Unclosed CreatorDealsRequestContext declaration")

owner_marker = "enum CreatorOutreachResponseOwnerPolicy {"
start = service.index(owner_marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            owner_policy_path.write_text(
                "import Foundation\n\n" + service[start:index + 1] + "\n"
            )
            break
else:
    raise AssertionError("Unclosed CreatorOutreachResponseOwnerPolicy declaration")

response_start = service.index("    static func respondToOutreach(")
response_end = service.index("    static func checkOutreachResponse(", response_start)
response_service = service[response_start:response_end]
assert "expectedOwnerID: UUID" in response_service
assert "authClient.auth.session" in response_service
assert "CosignBackend.client(accessToken: session.accessToken)" in response_service
assert response_service.count("CreatorOutreachResponseOwnerPolicy.mayDispatch(") == 2
assert "CreatorOutreachResponseOwnerPolicy.mayApply(" in response_service
assert "try await requestClient" in response_service
assert "try await CosignBackend.client\n                .rpc(" not in response_service

assert "expectedOwnerID: userID" in response, \
    "The Creator list owner must be passed to the bound outreach RPC."

receipt_service = service[response_end:service.index("    private static func validTimestamp(", response_end)]
receipt_dispatch = receipt_service.index('.rpc("get_my_creator_outreach_response_receipt"')
assert receipt_service.index("session.user.id == expectedOwnerID") < receipt_service.index("CosignBackend.client(accessToken: session.accessToken)") < receipt_dispatch
for parameter in ("p_expected_actor_id: expectedOwnerID", "p_deal_id: attempt.dealID", "p_expected_state: attempt.expectedState",
                  "p_action: attempt.action", "p_request_id: attempt.requestID"):
    assert parameter in receipt_service[receipt_dispatch:]
legacy_receipt = receipt_service.index('error.code == "PGRST202"')
legacy_return = receipt_service.index("return .backendUnavailable", legacy_receipt)
empty_receipt = receipt_service.index("return .unrecorded", legacy_return)
match_receipt = receipt_service.index("rows.count == 1, let receipt = rows.first, receipt.matches(attempt)", empty_receipt)
assert "authClient.auth.currentSession?.user.id == expectedOwnerID" in receipt_service[legacy_receipt:legacy_return]
assert "authClient.auth.currentSession?.user.id == expectedOwnerID" in receipt_service[legacy_return:empty_receipt]
assert match_receipt < receipt_service.index("return .confirmed(receipt.creator_response)")

check_view = view[view.index("@MainActor private func checkSavedOutreachResponse("):
                  view.index("@MainActor private func isCurrentOutreachResponse(")]
receipt_read = check_view.index("CreatorDealsService.checkOutreachResponse(attempt, expectedOwnerID: ownerID)")
receipt_view_fence = check_view.index("await isCurrentOutreachResponse(ownerID: ownerID, dealID: dealID)", receipt_read)
exact_attempt_fence = check_view.index("responseAttempts[dealID] == attempt", receipt_view_fence)
first_confirmed = check_view.index("case .confirmed(let response):", exact_attempt_fence)
first_unrecorded = check_view.index("case .unrecorded:", first_confirmed)
clear_saved = "discardOutreachAttempt(attempt, userID: ownerID)"
assert first_confirmed < check_view.index(clear_saved) < first_unrecorded
assert check_view.count(clear_saved) == 1 and ".respondToOutreach(" not in check_view
assert "checkedResponses[dealID] = response" in check_view[first_confirmed:first_unrecorded]
assert "case .backendUnavailable:" in check_view[first_unrecorded:], \
    "An older server must preserve the original saved request without issuing a write during Check."
backend_unavailable = check_view.index("case .backendUnavailable:", first_unrecorded)
assert "responseReceiptUnavailable = true" in check_view[backend_unavailable:]
assert "responseReceiptUnavailable = false" in check_view[first_confirmed:first_unrecorded]
assert "responseReceiptUnavailable = false" in check_view[first_unrecorded:backend_unavailable]
assert 'case .expired: "Cosign confirmed that the invitation expired."' in view

closed_policy = view[view.index("private func canReplayClosedResponse("):view.index("private func outreachRetryButton(")]
assert "responseReceiptUnavailable && effectiveOutreachResponse(card)?.isRecordedTerminal(offerState: card.outreach_offer_state) == true" in closed_policy
assert "if let attempt = responseAttempts[card.deal_id], canRespond || canReplayClosedResponse(card)" in view
retry_ui = view[view.index("private func outreachRetryButton("):view.index("@MainActor private func sendOutreachResponse(")]
assert 'Text(recoveringClosedResponse ? "Recover saved response" : retryLabel(attempt.action))' in retry_ui
assert retry_ui.index("Button {") < retry_ui.index("await retryOutreachResponse(for: card, attempt: attempt,")
retry_dispatch = retry_ui.index("await performOutreachResponse(attempt, for: card, recoveringClosedResponse: recoveringClosedResponse)")
assert retry_ui.index("responseAttempts[card.deal_id] == attempt") < retry_dispatch
closed_check = response.index("if recoveringClosedResponse {")
fresh_card = response.index("CreatorDealsService.card(dealID: attempt.dealID, expectedOwnerID: userID)", closed_check)
canonical_replay = response.index("CreatorDealsService.respondToOutreach(", fresh_card)
assert "guard canReplayClosedResponse(currentCard)" in response[fresh_card:canonical_replay]
assert "isCurrentOutreachResponse(ownerID: userID, dealID: attempt.dealID)" in response[fresh_card:canonical_replay]
assert "responseAttempts[attempt.dealID] == attempt" in response[fresh_card:canonical_replay]
assert "attempt, expectedOwnerID: userID" in response[canonical_replay:]
assert response.count("CreatorDealsService.respondToOutreach(") == 1 and "requestID: UUID()" not in response
assert "if !recoveringClosedResponse, let index" in response[:response.index("items[index].card.creator_response = result.creator_response")]
assert "if responseError.shouldDiscardAttempt && !recoveringClosedResponse" in response
assert "responseReceiptUnavailable = false" in view[view.index("private func clearAccountScopedListState()") :]
fresh_card_service = service[service.index("    static func card("):service.index("    static func brandAvatarURL(")]
card_dispatch = fresh_card_service.index('.rpc("get_creator_deal_card"')
assert fresh_card_service.index("session.user.id == expectedOwnerID") < card_dispatch < fresh_card_service.index("authClient.auth.session.user.id == expectedOwnerID")
assert "card.deal_id == dealID" in fresh_card_service

saved_clear = service[service.index("static func clear(_ attempt: CreatorOutreachResponseAttempt") :]
on_disk_attempt = saved_clear.index("var attempts = try load(userID: userID)")
exact_clear_match = saved_clear.index("guard attempts[attempt.dealID] == attempt else { return false }")
assert on_disk_attempt < exact_clear_match < saved_clear.index("SecItemDelete(")
assert exact_clear_match < saved_clear.index("SecItemUpdate(")

retry_label = view.index('Text("Deal details unavailable. Retry")')
retry_start = view.rfind("Button {", 0, retry_label)
retry_end = view.index('.accessibilityHint("Reloads the latest deal details")', retry_label)
retry_button = view[retry_start:retry_end]
assert '.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)' in retry_button and \
    '.contentShape(Rectangle())' in retry_button and \
    '.accessibilityIdentifier("creator-deal-overview-retry")' in retry_button, \
    "Deal overview Retry must have a reliable 44pt target and stable accessibility identity."

brand_and_date = view[view.index("private func dealBrandAndDate("):
                      view.index("private func dealTitle(", view.index("private func dealBrandAndDate("))]
brand_name = view[view.index("private func brandName("):
                  view.index("private func acceptedDate(", view.index("private func brandName("))]
assert "if dynamicTypeSize.isAccessibilitySize" in brand_and_date
assert "VStack(alignment: .leading, spacing: 2)" in brand_and_date
assert "ViewThatFits(in: .horizontal)" in brand_and_date, \
    "Standard-size Deal metadata keeps its compact adaptive layout."
assert ".lineLimit(" not in brand_name, \
    "Creator deal cards should show the full Brand name at every text size."
assert ".fixedSize(horizontal: false, vertical: true)" in brand_name

status_start = view.index("private func statusMark(_ card: CreatorDealCard) -> some View {")
status_end = view.index("@ViewBuilder private func paymentDetail(", status_start)
status_mark = view[status_start:status_end]
accessibility_start = status_mark.index("if dynamicTypeSize.isAccessibilitySize")
standard_start = status_mark.index("} else {", accessibility_start)
accessibility_status = status_mark[accessibility_start:standard_start]
standard_status = status_mark[standard_start:]
assert "Text(title)" in accessibility_status and ".fixedSize(horizontal: false, vertical: true)" in accessibility_status
assert ".background(" not in accessibility_status and ".overlay" not in accessibility_status, \
    "Accessibility-size Deal statuses should stay readable without an oversized tinted capsule."
assert '.background(tint.opacity(dark ? 0.2 : 0.1), in: Capsule())' in standard_status
assert '.padding(.horizontal, 9)' in standard_status and '.padding(.vertical, 5)' in standard_status, \
    "Standard-size Deal statuses should retain the current capsule treatment."
assert '.accessibilityLabel("Deal status: \\(title)")' in status_mark, \
    "Status text must preserve its combined VoiceOver label."

print("Creator Deals outreach completion source checks passed.")
PY

sed -n '/^enum CreatorOutreachOfferState: /,/^}/p; /^enum CreatorOutreachResponse: /,/^}/p' \
    "$service_source" >> "$owner_policy_source"
sed -n '/^enum CreatorOutreachResponseAction: /,/^}/p; /^struct CreatorOutreachResponseAttempt: /,/^}/p; /^struct CreatorOutreachResponseReceipt: /,/^}/p' \
    "$service_source" >> "$owner_policy_source"

macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
    -sdk "$macos_sdk" \
    -target "$host_arch-apple-macosx$macos_version" \
    -module-cache-path "$test_dir/module-cache" \
    "$context_source" \
    "$owner_policy_source" \
    "$realtime_policy_source" \
    "$repo_root/ios/tests/creator-deals-outreach-completion/CreatorDealsOutreachCompletionPolicyTests.swift" \
    -o "$test_dir/creator-deals-outreach-completion-tests"
"$test_dir/creator-deals-outreach-completion-tests"

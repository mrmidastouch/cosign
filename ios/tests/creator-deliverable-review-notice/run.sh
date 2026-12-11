#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-deliverable-review-notice.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
source_dir="$repo_root/ios/Cosign/Sources"

xcrun swiftc -parse "$source_dir/InAppNotificationsService.swift" "$source_dir/InAppNotificationsView.swift" \
    "$source_dir/DealDeliverablesService.swift" "$source_dir/DealDeliverablesView.swift"
python3 - "$source_dir" "$test_dir/CreatorDeliverableReviewNotice.swift" <<'PY'
import sys
from pathlib import Path

source_dir, output = map(Path, sys.argv[1:])
notifications = (source_dir / "InAppNotificationsService.swift").read_text()
deliverables = (source_dir / "DealDeliverablesService.swift").read_text()
notifications_view = (source_dir / "InAppNotificationsView.swift").read_text()
deliverables_view = (source_dir / "DealDeliverablesView.swift").read_text()


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 0
    for index in range(opening, len(source)):
        if source[index] == "{":
            depth += 1
        elif source[index] == "}":
            depth -= 1
            if depth == 0:
                return source[start:index + 1]
    raise AssertionError(f"Unclosed declaration: {marker}")


destination = notifications_view.split("case .creatorDeliverable(let notice):", 1)[1].split("        case ", 1)[0]
for evidence in ("if let listOwnerID", "dealID: notice.dealID, role: .creator", "initialDeliverableID: notice.deliverableID",
                 "expectedOwnerID: listOwnerID", "creatorReviewNotice: notice", ".id(notice.notificationID)"):
    assert evidence in destination

lookup = declaration(deliverables_view, "private var noticeReview:")
assert lookup.index("role == .creator") < lookup.index("isCurrentOwnerContext(expectedOwnerID)") < lookup.index("creatorReviewNotice.review(in: items, dealID: dealID)")
assert "creatorReviewNotice == nil || noticeReview != nil" in declaration(deliverables_view, "private var initialFocusID:")
panel = declaration(deliverables_view, "private var panel: some View")
missing = panel.index("else if creatorReviewNotice != nil && noticeReview == nil")
assert missing < panel.index("creator-deliverable-notice-unavailable", missing) < panel.index("itemCard(item)", missing)

item_card = declaration(deliverables_view, "private func itemCard(")
assert "item.deliverable_id == creatorReviewNotice?.deliverableID ? noticeReview : nil" in item_card
assert "if let reviewFromNotice { noticeDecisionCard(reviewFromNotice) }" in item_card
assert "let latestFeedback = latestRevision?.feedback" in item_card
assert "workflowOpen" in item_card and "canSubmit(item.state)" in item_card
decision_card = declaration(deliverables_view, "private func noticeDecisionCard(")
for evidence in ('Text("From this notification")', "reviewEventLabel(event)", "if let feedback = event.feedback",
                 "DealDeliverablesService.dateLabel(event.occurred_at)", "event.request_id.uuidString"):
    assert evidence in decision_card
assert "event.version" in declaration(deliverables_view, "private func reviewEventLabel(")

refresh = declaration(deliverables_view, "private func refresh() async")
read = refresh.index("DealDeliverablesService.list(")
assert read < refresh.index("expectedSession: requestSession", read) < \
       refresh.index("currentSessionIdentity == requestSession", read) < refresh.index("items = latestItems", read)
print("Creator review notice renders the exact decision only in its owner-scoped deliverable history.")

routes = notifications[notifications.index("enum CosignNotificationRole:"):notifications.index("struct InAppNotificationPage {")]
models = [declaration(deliverables, marker) for marker in (
    "enum DealDeliverableState:", "struct DealDeliverableSubmission:",
    "struct DealDeliverableReviewEvent:", "struct DealDeliverable:", "extension CreatorDeliverableNoticeTarget {",
)]
output.write_text("\n\n".join(["import Foundation", routes, *models]) + "\n")
PY

xcrun swiftc -swift-version 6 "$test_dir/CreatorDeliverableReviewNotice.swift" \
    "$repo_root/ios/tests/creator-deliverable-review-notice/CreatorDeliverableReviewNoticeTests.swift" \
    -o "$test_dir/creator-deliverable-review-notice-tests"
"$test_dir/creator-deliverable-review-notice-tests"

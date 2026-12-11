#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
workspace="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"
deliverables="$repo_root/ios/Cosign/Sources/DealDeliverablesView.swift"

xcrun swiftc -frontend -parse "$workspace" "$deliverables"

python3 - "$workspace" "$deliverables" <<'PY'
from pathlib import Path
import sys

workspace, deliverables = map(lambda path: Path(path).read_text(), sys.argv[1:])

def block(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift block: {marker}")

empty_state = block(deliverables, "private var emptyState: some View")
empty_detail = block(deliverables, "private var emptyStateDetail: String")
next_step = block(workspace, "private func nextStep(")

assert 'let title = role == .creator ? "No deliverable links" : "No deliverables to review"' in empty_state
assert 'Text(emptyStateDetail)' in empty_state
assert 'There are no links to submit yet.' not in empty_state
assert 'guard role == .creator else { return "There are no links to review." }' in empty_detail
assert 'case .signedPreStart:' in empty_detail
assert '"Submissions open when the Brand starts the deal."' in empty_detail
assert 'case .inProgress:' in empty_detail
assert '"Check the brief for the agreed way to submit your work."' in empty_detail
assert 'case .approved, .paymentDue, .paymentInProgress, .completed:' in empty_detail
assert '"This deal stage is closed to new link submissions."' in empty_detail
assert 'case .readOnlyArchive:' in empty_detail
assert '"This deal is archived. Saved history remains available."' in empty_detail

assert 'CreatorDealWorkspaceStatePolicy.usesDeliverablesSection(' in next_step
assert 'isEnabled: deliverablesReady' in next_step
assert 'hasStructuredDeliverables: hasStructuredDeliverables(workspace)' in next_step
assert 'let workSectionID = hasCurrentStructuredDeliverables ? "deal-deliverables" : "campaign-brief"' in next_step
assert 'title: "Review delivery instructions"' in next_step
assert 'sectionID: "campaign-brief"' in next_step

print("Creator deliverables empty-state guidance and brief routing checks passed.")
PY

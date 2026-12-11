#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
conversation="$repo_root/ios/Cosign/Sources/DealConversationView.swift"
brand_inbox="$repo_root/ios/Cosign/Sources/BrandPrivateInboxView.swift"
brand_contracts="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
creator_workspace="$repo_root/ios/Cosign/Sources/CreatorDealWorkspaceView.swift"

xcrun swiftc -frontend -parse "$conversation" "$brand_inbox" "$brand_contracts" "$creator_workspace"

python3 - "$conversation" "$brand_inbox" "$brand_contracts" "$creator_workspace" <<'PY'
from pathlib import Path
import sys

conversation, inbox, contracts, creator = map(lambda p: Path(p).read_text(), sys.argv[1:])

toolbar_start = conversation.index(".toolbar {")
opening = conversation.index("{", toolbar_start)
depth = 0
for index in range(opening, len(conversation)):
    if conversation[index] == "{":
        depth += 1
    elif conversation[index] == "}":
        depth -= 1
        if depth == 0:
            toolbar = conversation[toolbar_start:index + 1]
            break
else:
    raise AssertionError("Unclosed conversation toolbar")
assert "CreatorDealWorkspaceView(dealID: dealID)" in toolbar
assert "BrandContractsView(" in toolbar and "initialDealID: dealID" in toolbar
assert 'CosignBackend.isProduction ? "Deal details" : "Agreement and deal details"' in toolbar
assert 'accessibilityLabel("Open agreement")' in toolbar
assert "contractWorkspaceID, let contractBrandName" in toolbar

brand_route = inbox[inbox.index("DealConversationView(", inbox.index("private func conversationRow")):]
assert "contractWorkspaceID: workspaceID" in brand_route
assert "contractBrandName: brandName" in brand_route

assert "DealContractLifecycleView(" in creator, \
    "The Creator agreement link must land on the workspace that displays the versioned agreement."
assert "let initialDealID: UUID?" in contracts
assert "while let currentCursor = nextCursor" in contracts
assert "loadedContracts.contains(where: { $0.deal_id == initialDealID })" in contracts
assert "focusedDealID = initialDealID" in contracts
assert "if linkedContract.isEditableDraft { editingCard = linkedContract }" in contracts
assert "proxy.scrollTo(dealID, anchor: .center)" in contracts

print("Deal agreement chat links resolve to the current party-scoped agreement flow.")
PY

#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
view_source="$repo_root/ios/Cosign/Sources/CreatorBoardView.swift"
xcrun swiftc -parse "$view_source"

python3 - "$view_source" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1]).read_text()

def declaration(marker: str) -> str:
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

results = declaration("@ViewBuilder private var results")
board_refresh = declaration("@MainActor private func refresh(")
loading_list = declaration("private var campaignLoadingList")
loading_row = declaration("private func campaignLoadingRow")
realtime_policy = declaration("enum CreatorBoardApplicationStatusRealtimePolicy")
realtime_listener = declaration("@MainActor private func refreshApplicationStatusesWhileActive")
status_loader = declaration("@MainActor private func loadApplicationStatuses")

assert "if loading {\n            campaignLoadingList" in results
assert "ForEach(0..<3, id: \\.self)" in loading_list
assert '.accessibilityLabel("Loading campaigns")' in loading_list
assert ".accessibilityElement(children: .ignore)" in loading_list
assert ".accessibilityAddTraits(.updatesFrequently)" in loading_list
assert "Text(\"Campaign 1\")" not in loading_row
assert "PublicCampaignCardsService.list(" in source
assert "id: card.campaign_id" in source
assert "publishedVersion: card.published_version" in source
assert "if Task.isCancelled || error is CancellationError {" in board_refresh
assert "loading = !keepResults" in board_refresh
assert "refreshFailed = false" in board_refresh
assert "failed = false" in board_refresh
assert "refreshFailed = true" in board_refresh and "failed = true" in board_refresh
assert "isSceneActive && !isCancelled && !isReadOnly" in realtime_policy
assert "!isLoading && !isRefreshing && !isLoadingMore && !isRefreshingStatuses" in realtime_policy
assert "InAppNotificationRealtimeContract.topic(for: ownerID)" in realtime_listener
assert "event: InAppNotificationRealtimeContract.event" in realtime_listener
assert "await refreshApplicationStatuses()" in realtime_listener
assert "fallbackRefreshIntervalNanoseconds" in realtime_listener
assert "fallbackRefreshTask.cancel()" in realtime_listener
assert "client.auth.authStateChanges" in source
assert "applicationStatusOwnerID == ownerID" in status_loader
assert "await flushPendingApplicationStatusRefresh()" in source

print("Creator Board loading, accessibility, application status, Realtime, and apply-route checks passed.")
PY

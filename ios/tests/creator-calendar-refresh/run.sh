#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-creator-calendar-refresh.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
source_dir="$repo_root/ios/Cosign/Sources"

xcrun swiftc -parse "$source_dir/CreatorCampaignCalendarView.swift"
python3 - "$source_dir" "$test_dir/CalendarRefresh.swift" <<'PY'
import sys
from pathlib import Path

source_dir, output = map(Path, sys.argv[1:])
calendar = (source_dir / "CreatorCampaignCalendarView.swift").read_text()
deals = (source_dir / "CreatorDealsService.swift").read_text()
backend = (source_dir / "CosignBackend.swift").read_text()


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


models = [declaration(deals, marker) for marker in (
    "enum CosignDealStage:", "enum CreatorDealsError: Error", "enum CreatorDealPageRules {",
)]
models += [declaration(calendar, marker) for marker in (
    "struct CreatorCampaignDeadline:", "struct CreatorCampaignDeadlineCursor",
    "struct CreatorCampaignDeadlinePage", "struct CreatorDeadlineWidgetRecord:", "struct CreatorCampaignPostTrackingRoute:",
    "private struct CreatorCampaignDeadlineParameters:",
)]
models.append(declaration(backend, "enum EmailRecoverySessionPolicy {"))
identity = declaration(backend, "static func recoveryIdentity(_ session: Session)")
service = declaration(calendar, "enum CreatorCampaignCalendarService {")
methods = [declaration(service, marker) for marker in (
    "static func list(", "static func reload(", "static func widgetDeadline(",
    "private static func withCalendarClient<Response>(", "private static func verifyCalendarSession(",
)]

view = declaration(calendar, "struct CreatorCampaignCalendarView: View {")
body = declaration(view, "var body: some View")
assert ".task(id: scenePhase) { await refreshWhileActive() }" in body
dismissal = body[body.index(".sheet(item: $trackingRoute"):body.index("}) { route in")]
assert "await load(.automatic)" in dismissal and "materializeDueSoonReminders" not in dismissal
active_refresh = declaration(view, "private func refreshWhileActive()")
assert active_refresh.index("await load(.foreground)") < active_refresh.index("Task.sleep(") < active_refresh.index("await load(.automatic)")
assert "while !Task.isCancelled, scenePhase == .active" in active_refresh
assert "materializeDueSoonReminders" not in active_refresh

visible_session = declaration(view, "private var visibleSession:")
assert "EmailAuthService.activeRecoveryIdentity == calendarSession" in visible_session
assert "visibleSession == nil ? [] : deadlines" in declaration(view, "private var visibleDeadlines:")
load_page = declaration(view, "private func loadPage(")
read = load_page.index("CreatorCampaignCalendarService.reload(pages: max(1, loadedPages), expectedSession: active)")
check = load_page.index("visibleSession == active else", read)
commit = load_page.index("deadlines = page.deadlines", check)
assert read < check < commit < load_page.index("nextCursor = page.nextCursor", commit)
assert "pageCount = max(loadedPages, result.pagesRead)" in load_page
assert "!page.deadlines.contains(where: trackingRoute.matches)" in load_page[commit:]
assert "self.trackingRoute = nil" in load_page[commit:]
deadline_section = declaration(view, "private func deadlineSection(")
assert deadline_section.index("visibleDeadlines.contains(where: route.matches)") < deadline_section.index("trackingRoute = route")
reminder = load_page.index("CreatorCampaignCalendarService.materializeDueSoonReminders(")
reminder_start = load_page.index("if mode == .opening || mode == .manual")
assert "scenePhase == .active, EmailAuthService.activeRecoveryIdentity == active" in load_page[reminder_start:reminder]
widget_refresh = load_page.index("await CreatorDeadlineWidgetTimelineBridge.refresh(")
assert commit < widget_refresh < reminder_start
assert "guard request == generation, scenePhase == .active, visibleSession == active" in load_page[commit:widget_refresh]
assert "expectedSession: active, fallbackDeadlines: page.deadlines" in load_page[widget_refresh:reminder_start]
assert "materializeDueSoonReminders" not in "\n".join(methods)
assert "CreatorCampaignPostTrackingService" not in load_page
print("Calendar foreground and automatic reads preserve loaded depth and publish only complete current-session results.")

output.write_text("\n\n".join([
    "import Foundation", *models, "enum EmailAuthService {\n" + identity + "\n}",
    "enum CreatorCampaignCalendarService {\n" + "\n\n".join(methods) + "\n}",
]) + "\n")
PY

xcrun swiftc -swift-version 6 "$test_dir/CalendarRefresh.swift" \
    "$repo_root/ios/tests/creator-calendar-refresh/CreatorCalendarRefreshTests.swift" \
    -o "$test_dir/calendar-refresh-tests"
"$test_dir/calendar-refresh-tests"

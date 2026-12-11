#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
view="$repo_root/ios/Cosign/Sources/BrandOutreachComposerView.swift"
service="$repo_root/ios/Cosign/Sources/CampaignOutreachService.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-outreach-validation.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

python3 - "$service" "$view" "$test_dir/CampaignOutreachComposerPolicy.swift" <<'PY'
from pathlib import Path
import sys

service_path, view_path, policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()

marker = "enum CampaignOutreachComposerPolicy {"
start = service.index(marker)
opening = service.index("{", start)
depth = 0
for index in range(opening, len(service)):
    if service[index] == "{":
        depth += 1
    elif service[index] == "}":
        depth -= 1
        if depth == 0:
            policy_path.write_text(
                "import Foundation\n\n" + service[start:index + 1] + "\n"
            )
            break
else:
    raise AssertionError("Unclosed CampaignOutreachComposerPolicy declaration")

assert "CampaignOutreachComposerPolicy.canSubmit(" in view
assert ".disabled(!canSubmit)" in view
assert "if selectedCampaign == nil { return \"Choose a campaign\" }" in view
assert 'if pending != nil { return "Check saved invitation" }' in view
assert 'Task { await checkSavedInvitation() }' in view
assert 'Button("Retry saved invitation") { Task { await send(retry: true) } }' in view
send_dock_start = view.index("private var sendActionDock: some View {")
send_dock_end = view.index("\n    private func", send_dock_start)
send_dock = view[send_dock_start:send_dock_end]
assert 'Text("To \\(creator.creator_display_name) · \\(selectedCampaignTitle)")' in send_dock and \
       '.fixedSize(horizontal: false, vertical: true)' in send_dock and \
       '.lineLimit(2)' not in send_dock, \
    "The invitation recipient/campaign summary above Send must wrap in full."
print("Brand outreach submit availability is bound to the send action.")
PY

cat > "$test_dir/main.swift" <<'SWIFT'
import Foundation

func allowed(
    isSending: Bool = false,
    recoveryIsBlocked: Bool = false,
    actorIsCurrent: Bool = true,
    hasSavedAttempt: Bool = false,
    hasPublishedCampaign: Bool = true,
    message: String = "Please share your campaign details."
) -> Bool {
    CampaignOutreachComposerPolicy.canSubmit(
        isSending: isSending,
        recoveryIsBlocked: recoveryIsBlocked,
        actorIsCurrent: actorIsCurrent,
        hasSavedAttempt: hasSavedAttempt,
        hasPublishedCampaign: hasPublishedCampaign,
        message: message
    )
}

precondition(allowed(), "A complete invitation should be sendable.")
precondition(!allowed(hasPublishedCampaign: false), "Campaign selection is required.")
precondition(!allowed(message: "  \n"), "A message is required.")
precondition(!allowed(message: String(repeating: "x", count: 4_001)), "The character limit is enforced.")
precondition(!allowed(isSending: true), "Duplicate sends are disabled.")
precondition(!allowed(recoveryIsBlocked: true), "Blocked recovery disables sending.")
precondition(!allowed(actorIsCurrent: false), "A stale actor disables sending.")
precondition(
    allowed(hasSavedAttempt: true, hasPublishedCampaign: false),
    "A saved idempotent retry stays available if its published campaign is no longer listed."
)
print("Brand outreach submit validation and retry availability checks passed.")
SWIFT

swiftc -frontend -parse "$view" "$service"
swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignOutreachComposerPolicy.swift" \
  "$test_dir/main.swift" \
  -o "$test_dir/outreach-policy-tests"
"$test_dir/outreach-policy-tests"

git -C "$repo_root" diff --check -- \
  ios/Cosign/Sources/BrandOutreachComposerView.swift \
  ios/Cosign/Sources/CampaignOutreachService.swift \
  ios/scripts/test-brand-outreach-composer-validation.sh
printf '%s\n' "Brand outreach composer validation, retry policy, Swift parse, and diff checks passed."

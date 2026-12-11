#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-closure-recovery.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
service_source="$repo_root/ios/Cosign/Sources/CampaignClosureService.swift"
view_source="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"

cat > "$test_dir/CampaignClosureRecoveryPolicy.swift" <<'SWIFT'
import Foundation
enum BrandCampaignState: String { case published, paused }
enum CampaignClosureError: Error { case invalidRequest, unavailableSavedAttempt }
SWIFT
sed -n '/^struct BrandCampaignCloseAttempt:/,/^}/p' "$service_source" \
  >> "$test_dir/CampaignClosureRecoveryPolicy.swift"
sed -n '/^enum BrandCampaignCloseAttemptStore {/,/^}/p' "$service_source" \
  >> "$test_dir/CampaignClosureRecoveryPolicy.swift"
sed -n '/^enum CampaignClosureRecoveryPolicy {/,/^}/p' "$service_source" \
  >> "$test_dir/CampaignClosureRecoveryPolicy.swift"

"$swift_compiler" -frontend -parse "$service_source" "$view_source"

python3 - "$service_source" "$view_source" "$repo_root/supabase/migrations/20261110000500_close_campaign_listing.sql" <<'PY'
from pathlib import Path
import sys

service = Path(sys.argv[1]).read_text()
view = Path(sys.argv[2]).read_text()
migration = Path(sys.argv[3]).read_text()

assert 'code == "P0001" && message == "campaign_close_state_conflict"' in service
assert "saved.id == attempt.id" in service
assert "clear(ifMatching: requestAttempt)" in view
assert "CampaignClosureRecoveryPolicy.isDefinitiveStateConflict(" in view
assert "CampaignClosureError.listingChangedNeedsReview.localizedDescription" in view
assert "campaignCloseError != nil && !campaignCloseNeedsConfirmation" in view
assert '"Review and confirm"' in view
assert "await refresh()" in view[view.index("CampaignClosureRecoveryPolicy.isDefinitiveStateConflict("):]
fresh_confirmation = view[view.index("private func refreshCampaignForFreshCloseConfirmation"):]
assert "selected = nil" in fresh_confirmation and "await refresh()" in fresh_confirmation
assert "campaigns.first(where: { $0.campaign_id == campaignID })" in fresh_confirmation
assert "selected = refreshed" in fresh_confirmation
assert "loadedWorkspaceID == requestWorkspaceID" in fresh_confirmation
assert "!failed" in fresh_confirmation and "!refreshFailed" in fresh_confirmation
assert ".accessibilityLabel(campaignCloseNeedsConfirmation" in view
assert "raise exception 'campaign_close_state_conflict' using errcode = 'P0001'" in migration
assert "campaign_pending_applications" in migration

generic_catch = view[view.index("        } catch {", view.index("private func closeCampaignListing")):]
first_next_function = generic_catch.index("    private var campaignCloseNeedsConfirmation")
generic_catch = generic_catch[:first_next_function]
assert "clear(ifMatching:" not in generic_catch, \
    "ambiguous and pending failures must preserve the original close request"
print("Campaign close recovery source and SQL contracts passed.")
PY

"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$test_dir/CampaignClosureRecoveryPolicy.swift" \
  "$repo_root/ios/tests/campaign-closure-recovery/CampaignClosureRecoveryPolicyTests.swift" \
  -o "$test_dir/campaign-closure-recovery-tests"
"$test_dir/campaign-closure-recovery-tests"

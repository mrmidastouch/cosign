#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/CampaignDraftService.swift"
create_view="$repo_root/ios/Cosign/Sources/BrandCampaignsView.swift"
editor="$repo_root/ios/Cosign/Sources/BrandCampaignDraftEditorView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-campaign-draft-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/CampaignDraftOwnerPolicy.swift"

python3 - "$service" "$create_view" "$editor" "$policy" <<'PY'
from pathlib import Path
import sys

service_path, create_view_path, editor_path, policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
create_view = create_view_path.read_text()
editor = editor_path.read_text()

def declaration(source: str, marker: str) -> str:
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
    raise AssertionError(f"Unclosed Swift declaration: {marker}")

policy_path.write_text(
    "import Foundation\n\n" +
    declaration(service, "enum CampaignDraftOwnerPolicy {") + "\n"
)

create = declaration(service, "    static func create(")
assert "expectedActorID: UUID" in create and \
       "ownerPinnedClients(" in create and "requestClient" in create and \
       "try await verifyOwner(" in create, \
    "Campaign draft creation must use the initiating Brand session and fence completion."

for method in ("saveShop", "saveUGC", "saveMetaAds"):
    body = declaration(service, f"    static func {method}(")
    assert "expectedActorID: UUID" in body and \
           "expectedActorID: expectedActorID" in body, \
        f"{method} must forward the initiating Brand identity."

save = declaration(service, "    private static func save(")
assert "ownerPinnedClients(" in save and \
       "expectedActorID: expectedActorID" in save and \
       ".rpc(operation, params: parameters)" in save and \
       "requestClient" in save and "try await verifyOwner(" in save, \
    "Draft saves must dispatch with the original owner token and fence completion."

pin = declaration(service, "    private static func ownerPinnedClients(")
assert "authClient.auth.session" in pin and \
       "CosignBackend.client(accessToken: session.accessToken)" in pin and \
       pin.count("CampaignDraftOwnerPolicy.mayDispatch(") == 2, \
    "The owner and token must be checked before the campaign draft RPC."

verify = declaration(service, "    private static func verifyOwner(")
assert "CampaignDraftOwnerPolicy.mayDispatch(" in verify and \
       "sessionOwnerID" in verify, \
    "A switched account must not receive completion of the prior draft operation."

assert "expectedActorID: attempt.actorID" in create_view and \
       "catch CampaignDraftServiceError.ownerChanged" in create_view, \
    "The create route must pass its persisted attempt owner and preserve recovery on switch."
for method in ("saveShop", "saveUGC", "saveMetaAds"):
    assert f"CampaignDraftService.{method}(" in editor
assert editor.count("expectedActorID: attempt.actorID") >= 3 and \
       "catch CampaignDraftServiceError.ownerChanged" in editor, \
    "The editor must pass the persisted attempt owner and retain the owner-switch recovery path."

print("Campaign draft owner wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service" "$create_view" "$editor"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/CampaignDraftOwnerPolicyTests.swift" \
  -o "$test_dir/campaign-draft-owner-tests"
"$test_dir/campaign-draft-owner-tests"

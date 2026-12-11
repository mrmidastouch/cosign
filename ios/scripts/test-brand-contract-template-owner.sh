#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
service="$repo_root/ios/Cosign/Sources/BrandContractsService.swift"
view="$repo_root/ios/Cosign/Sources/BrandContractsView.swift"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/cosign-brand-contract-template-owner.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM
policy="$test_dir/BrandContractTemplateOwnerPolicy.swift"

python3 - "$service" "$view" "$policy" <<'PY'
from pathlib import Path
import sys

service_path, view_path, policy_path = map(Path, sys.argv[1:])
service = service_path.read_text()
view = view_path.read_text()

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
    declaration(service, "enum BrandContractTemplateOwnerPolicy {") + "\n"
)

attempt = declaration(service, "struct BrandContractTemplateSaveAttempt: Equatable {")
assert "let actorUserID: UUID" in attempt, \
    "A template retry must remember the Brand that started it."

save = declaration(service, "    static func saveTemplate(")
assert "expectedActorID: attempt.actorUserID" in save and \
       "requestClient" in save and \
       '.rpc("save_brand_contract_template"' in save and \
       "try await verifyTemplateOwner(" in save, \
    "Template mutations must use the pinned owner client and fence completion."

pin = declaration(service, "    private static func templateOwnerPinnedClients(")
assert "authClient.auth.session" in pin and \
       "CosignBackend.client(accessToken: session.accessToken)" in pin and \
       pin.count("BrandContractTemplateOwnerPolicy.maySave(") == 2, \
    "The owner and session token must be checked before the template RPC."
verify = declaration(service, "    private static func verifyTemplateOwner(")
assert "BrandContractTemplateOwnerPolicy.maySave(" in verify and \
       "sessionOwnerID" in verify, \
    "A switched account must not receive the prior template save result."

assert "BrandContractTemplateLibrary(\n                        workspaceID: workspaceID,\n                        expectedActorID: contractListOwnerID" in view, \
    "The library must use the verified Brand account from Contracts."
library = declaration(view, "private struct BrandContractTemplateLibrary: View {")
assert "let expectedActorID: UUID?" in library and \
       "expectedActorID: expectedActorID" in library, \
    "Template editing must pass the library's verified owner into the editor."
editor = declaration(view, "private struct BrandContractTemplateEditor: View {")
assert "let expectedActorID: UUID?" in editor and \
       "actorUserID: expectedActorID" in editor and \
       "BrandContractsService.saveTemplate(attempt)" in editor and \
       "attempt.actorUserID == expectedActorID" in editor, \
    "The editor must bind the saved attempt to its original Brand and reject stale-owner retries."
assert "case .invalidPage, .mismatchedResult, .retryable, .ownerChanged: false" in service, \
    "An account switch must retain the exact template request for same-owner recovery."

print("Brand contract template owner wiring checks passed.")
PY

swift_compiler=$(xcrun --find swiftc)
macos_sdk=$(xcrun --sdk macosx --show-sdk-path)
macos_version=$(xcrun --sdk macosx --show-sdk-version)
host_arch=$(uname -m)
"$swift_compiler" -frontend -parse "$service" "$view"
"$swift_compiler" \
  -sdk "$macos_sdk" \
  -target "$host_arch-apple-macosx$macos_version" \
  -module-cache-path "$test_dir/module-cache" \
  "$policy" \
  "$repo_root/ios/Cosign/Tests/BrandContractTemplateOwnerPolicyTests.swift" \
  -o "$test_dir/brand-contract-template-owner-tests"
"$test_dir/brand-contract-template-owner-tests"

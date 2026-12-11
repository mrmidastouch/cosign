#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
theme_view="$repo_root/ios/Cosign/Sources/CosignTheme.swift"
identity_view="$repo_root/ios/Cosign/Sources/OnboardingIdentityStepView.swift"
auth_view="$repo_root/ios/Cosign/Sources/EmailAuthPreviewView.swift"
workspace_view="$repo_root/ios/Cosign/Sources/BrandWorkspaceChoiceView.swift"
swift_compiler=$(xcrun --find swiftc)
"$swift_compiler" -frontend -parse "$theme_view" "$identity_view" "$auth_view" "$workspace_view"

python3 - "$theme_view" "$identity_view" "$auth_view" "$workspace_view" <<'PY'
from pathlib import Path
import sys

theme, identity, auth, workspace = [Path(path).read_text() for path in sys.argv[1:]]

def assert_stacked_header(source: str, condition: str, name: str) -> None:
    branch_start = source.index(condition)
    branch_end = source.index("} else {", branch_start)
    branch = source[branch_start:branch_end]
    assert "VStack" in branch and \
           "CosignCenteredWordmark" in branch and \
           any(name in branch for name in ("CosignBackButton", "authBackButton", "backButton")) and \
           "ZStack" not in branch, \
        f"{name} must put the wordmark and enlarged Back control on separate rows at accessibility sizes."

source = theme
start = source.index("struct CosignOnboardingStepHeader: View {")
end = source.index("/// Smaller visual back control", start)
header = source[start:end]

assert "@Environment(\\.dynamicTypeSize) private var dynamicTypeSize" in header and \
       "if dynamicTypeSize.isAccessibilitySize" in header, \
    "The onboarding step header must adapt its logo and Back control for accessibility text sizes."
assert_stacked_header(header, "if dynamicTypeSize.isAccessibilitySize", "Shared onboarding step header")

identity_body = identity[identity.index("var body: some View {"):identity.index("private var identityHeading")]
assert_stacked_header(identity_body, "if dynamicTypeSize.isAccessibilitySize", "Creator/Brand identity header")

auth_start = auth.index("struct EmailAuthPreviewView")
auth_body_start = auth.index("var body: some View {", auth_start)
auth_body = auth[auth_body_start:auth.index("private var recoveryIntro", auth_body_start)]
assert_stacked_header(auth_body, "if accessibilityTextSize", "Email authentication header")

workspace_start = workspace.index("struct BrandWorkspaceChoiceView")
workspace_body_start = workspace.index("var body: some View {", workspace_start)
workspace_body = workspace[workspace_body_start:workspace.index("@ViewBuilder private func workspaceOption", workspace_body_start)]
assert_stacked_header(workspace_body, "if dynamicTypeSize.isAccessibilitySize", "Brand workspace chooser header")

print("Onboarding/auth accessibility header layout checks passed.")
PY

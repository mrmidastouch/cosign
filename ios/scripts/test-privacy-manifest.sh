#!/bin/sh
set -eu

manifest="ios/Cosign/PrivacyInfo.xcprivacy"
plutil -lint "$manifest"

python3 - "$manifest" <<'PY'
import plistlib
import re
import sys
from pathlib import Path

with open(sys.argv[1], "rb") as manifest_file:
    manifest = plistlib.load(manifest_file)

assert manifest.get("NSPrivacyTracking") is False, "Tracking must remain disabled"
assert manifest.get("NSPrivacyTrackingDomains", []) == [], "Cosign does not declare tracking domains"
assert manifest.get("NSPrivacyCollectedDataTypes") == [], "Current iOS build has no configured account-data collection"

accessed_apis = manifest.get("NSPrivacyAccessedAPITypes")
assert accessed_apis == [
    {
        "NSPrivacyAccessedAPIType": "NSPrivacyAccessedAPICategoryUserDefaults",
        "NSPrivacyAccessedAPITypeReasons": ["CA92.1"],
    }
], "Declare only the app-local UserDefaults use in the current iOS build"

project_spec = Path("ios/project.yml").read_text()
settings_match = re.search(
    r"(?ms)^settings:\n  base:\n(.*?)(?=^targets:\n)", project_spec
)
assert settings_match, "Could not find project-wide XcodeGen build settings"
for setting in ("COSIGN_SUPABASE_URL", "COSIGN_SUPABASE_PUBLISHABLE_KEY"):
    match = re.search(rf"(?m)^    {setting}:\s*(.*?)\s*$", settings_match.group(1))
    assert match and match.group(1) in ('""', "''"), (
        f"{setting} is configured; update the manifest's collected-data declarations "
        "before enabling iOS account collection"
    )

for config_path in ("ios/Cosign/Config/Preview.xcconfig", "ios/Cosign/Config/Release.xcconfig"):
    for line in Path(config_path).read_text().splitlines():
        for setting in ("COSIGN_SUPABASE_URL", "COSIGN_SUPABASE_PUBLISHABLE_KEY"):
            if re.match(rf"^\s*{setting}\s*=", line):
                value = line.split("=", 1)[1].strip().strip("\"'")
                assert value == "", (
                    f"{setting} is configured in {config_path}; update the manifest's "
                    "collected-data declarations before enabling iOS account collection"
                )

print("iOS privacy manifest declarations match the current unconfigured backend.")
PY

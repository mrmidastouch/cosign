#!/bin/sh
set -eu
set -o pipefail

# Send only in the chosen paired mode, on the pinned synthetic Staging deal.
if [ "${COSIGN_STAGING_QA_DEAL_REALTIME_ACCEPTANCE:-NO}" != YES ]; then
    printf '%s\n' 'Set COSIGN_STAGING_QA_DEAL_REALTIME_ACCEPTANCE=YES to run this focused Staging acceptance.' >&2
    exit 1
fi

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
ENV_FILE="$REPO_ROOT/web/.env.development.local"
CONFIG_DIR="$REPO_ROOT/ios/Cosign/Config"
GENERATED_CONFIG="$CONFIG_DIR/Supabase.staging.local.xcconfig"
CONFIG_LOCK="$GENERATED_CONFIG.lock"
SCHEME="$REPO_ROOT/ios/Cosign.xcodeproj/xcshareddata/xcschemes/Cosign QA.xcscheme"
USER_SCHEME_DIR="$REPO_ROOT/ios/Cosign.xcodeproj/xcuserdata/$(id -un).xcuserdatad/xcschemes"
TEMP_SCHEME_NAME="Cosign Deal Realtime QA-$$-$(date +%s)"
TEMP_SCHEME="$USER_SCHEME_DIR/$TEMP_SCHEME_NAME.xcscheme"
DERIVED_OVERRIDE="${COSIGN_STAGING_QA_DERIVED_DATA_DIR:-}"
EXPECTED_URL="https://uezrfdruqotvwzlzglqi.supabase.co"
PAIRED="${COSIGN_STAGING_QA_DEAL_REALTIME_PAIRED:-NO}"
BRAND_INBOX="NO"
CAMPAIGN_ROOM="NO"
CREATOR_ROOM="NO"
READ_ONLY_REOPEN="NO"
case "$PAIRED" in
    NO) AUTH_TEST="testCreatorConversationForegroundRealtimeRemainsLiveWithoutSending" ;;
    YES) AUTH_TEST="testCreatorConversationReceivesOneStagingBrandMessage" ;;
    BRAND) AUTH_TEST="testBrandReceivesStagingCreatorDealAndRoomMessages"; BRAND_INBOX="YES"; CAMPAIGN_ROOM="YES" ;;
    ROOM) AUTH_TEST="testBrandGroupChatReceivesOneStagingCreatorMessage"; BRAND_INBOX="YES"; CAMPAIGN_ROOM="YES" ;;
    ANNOUNCEMENT) AUTH_TEST="testCreatorReceivesAndOpensOneStagingBrandAnnouncement"; CAMPAIGN_ROOM="YES"; CREATOR_ROOM="YES" ;;
    ANNOUNCEMENT_ALERT) AUTH_TEST="testCreatorOpensExistingStagingBrandAnnouncement"; CAMPAIGN_ROOM="YES"; CREATOR_ROOM="YES" ;;
    ANNOUNCEMENT_REOPEN) AUTH_TEST="testCreatorReopensExactReadStagingBrandAnnouncement"; CAMPAIGN_ROOM="YES"; CREATOR_ROOM="YES"; READ_ONLY_REOPEN="YES" ;;
    PRIVATE_REOPEN) AUTH_TEST="testCreatorReopensExactReadStagingPrivateDealMessage"; READ_ONLY_REOPEN="YES" ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_DEAL_REALTIME_PAIRED must be NO, YES, BRAND, ROOM, ANNOUNCEMENT, ANNOUNCEMENT_ALERT, ANNOUNCEMENT_REOPEN, or PRIVATE_REOPEN.' >&2; exit 1 ;;
esac
if [ "$READ_ONLY_REOPEN" = YES ]; then
    unset XCODE_XCCONFIG_FILE COSIGN_QA_DEAL_REALTIME_SENDER_FILE TEST_RUNNER_COSIGN_QA_DEAL_REALTIME_SENDER_FILE
fi

if [ ! -f "$ENV_FILE" ]; then
    printf '%s\n' 'Missing ignored Staging environment file; no test was run.' >&2
    exit 1
fi
if [ -e "$GENERATED_CONFIG" ] || [ -e "$CONFIG_LOCK" ] || [ -e "$TEMP_SCHEME" ]; then
    printf '%s\n' 'Another iOS Staging test is using its configuration; no test was run.' >&2
    exit 1
fi
if [ -n "$DERIVED_OVERRIDE" ]; then
    case "$DERIVED_OVERRIDE" in
        "$HOME"/Library/Developer/Xcode/DerivedData/Cosign-*)
            ;;
        /tmp/social-pbx-*-DerivedData) ;;
        /tmp/deal-lifecycle-*-derived) ;;
        /tmp/cosign-brand-staging-derived) ;;
        *)
            printf '%s\n' 'DerivedData override must point to an approved isolated Cosign build directory.' >&2
            exit 1
            ;;
    esac
    if [ ! -d "$DERIVED_OVERRIDE/Build/Products/Preview-iphonesimulator/CosignUITests-Runner.app" ] \
        && [ ! -d "$DERIVED_OVERRIDE/Build/Products/Preview-iphonesimulator/Cosign.app" ]; then
        printf '%s\n' 'The selected DerivedData has no Cosign Preview build products.' >&2
        exit 1
    fi
fi
if ! mkdir "$CONFIG_LOCK" 2>/dev/null; then
    printf '%s\n' 'Another iOS Staging test is active; no test was run.' >&2
    exit 1
fi

umask 077
TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cosign-deal-realtime-staging.XXXXXX")
DERIVED_DATA_DIR="$TEMP_ROOT/DerivedData"
if [ -n "$DERIVED_OVERRIDE" ]; then DERIVED_DATA_DIR="$DERIVED_OVERRIDE"; fi
TEMP_SIMULATOR_ID=""
KEEP_FAILURE_EVIDENCE="NO"
mkdir -p "$DERIVED_DATA_DIR" "$USER_SCHEME_DIR"
cleanup() {
    if [ -n "$TEMP_SIMULATOR_ID" ]; then
        xcrun simctl shutdown "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
        xcrun simctl delete "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
    fi
    rm -f "$GENERATED_CONFIG" "$TEMP_SCHEME"
    rmdir "$CONFIG_LOCK" 2>/dev/null || true
    rmdir "$USER_SCHEME_DIR" 2>/dev/null || true
    rmdir "$(dirname -- "$USER_SCHEME_DIR")" 2>/dev/null || true
    rmdir "$(dirname -- "$(dirname -- "$USER_SCHEME_DIR")")" 2>/dev/null || true
    rmdir "$(dirname -- "$(dirname -- "$(dirname -- "$USER_SCHEME_DIR")")")" 2>/dev/null || true
    if [ "$KEEP_FAILURE_EVIDENCE" = YES ]; then
        rm -f "$TEMP_ROOT/creator.json" "$TEMP_ROOT/sender.json" "$TEMP_ROOT/xcodebuild.log"
        rm -rf "$TEMP_ROOT/DealForegroundRealtime.xcresult"
        printf 'Sanitized Realtime UI failure evidence retained at %s\n' "$TEMP_ROOT" >&2
    else
        rm -rf "$TEMP_ROOT"
    fi
}
trap cleanup EXIT HUP INT TERM

python3 - "$ENV_FILE" "$GENERATED_CONFIG" "$TEMP_ROOT/creator.json" "$TEMP_ROOT/sender.json" "$EXPECTED_URL" "$PAIRED" "$READ_ONLY_REOPEN" <<'PY'
from pathlib import Path
import json
import re
import sys
from urllib.parse import urlsplit

env_path, config_path, creator_path, sender_path, expected_url, paired, read_only_reopen = sys.argv[1:]
required = {
    "NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
    "COSIGN_STAGING_CREATOR_QA_EMAIL", "COSIGN_STAGING_CREATOR_QA_PASSWORD",
}
if paired != "NO" and read_only_reopen != "YES":
    required.update(("COSIGN_STAGING_QA_EMAIL", "COSIGN_STAGING_QA_PASSWORD"))
values = {}
for raw in Path(env_path).read_text(encoding="utf-8").splitlines():
    line = raw.strip()
    if not line or line.startswith("#") or "=" not in line:
        continue
    name, value = line.split("=", 1)
    name, value = name.strip(), value.strip()
    if name not in required:
        continue
    if value.startswith(("'", '"')):
        if len(value) < 2 or value[-1] != value[0]:
            raise SystemExit("Invalid local Staging value; no test was run.")
        value = value[1:-1]
    else:
        value = value.split(" #", 1)[0].strip()
    if name in values:
        raise SystemExit("Duplicate Staging value; no test was run.")
    values[name] = value
if set(values) != required:
    raise SystemExit("Required synthetic Staging values are missing; no test was run.")
url = urlsplit(values["NEXT_PUBLIC_SUPABASE_URL"])
if (values["NEXT_PUBLIC_SUPABASE_URL"] != expected_url or url.scheme != "https"
        or url.hostname != "uezrfdruqotvwzlzglqi.supabase.co"
        or url.username or url.password or url.port or url.path not in ("", "/")
        or url.query or url.fragment):
    raise SystemExit("The configured backend is not the approved Staging project.")
if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]):
    raise SystemExit("The Staging API key is not publishable.")
creator = values["COSIGN_STAGING_CREATOR_QA_EMAIL"].lower()
if not creator.startswith("creator.qa.") or not creator.endswith("@example.test"):
    raise SystemExit("Only the synthetic Creator QA account is allowed.")
Path(config_path).write_text(
    "COSIGN_BACKEND_ENVIRONMENT = staging\n"
    "COSIGN_SUPABASE_STAGING_URL_PREFIX = https:/\n"
    "COSIGN_SUPABASE_STAGING_URL_SEPARATOR = /\n"
    "COSIGN_SUPABASE_URL = $(COSIGN_SUPABASE_STAGING_URL_PREFIX)"
    "$(COSIGN_SUPABASE_STAGING_URL_SEPARATOR)uezrfdruqotvwzlzglqi.supabase.co\n"
    f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {values['NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY']}\n"
    "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES\n"
    "COSIGN_SITE_ORIGIN =\n", encoding="utf-8"
)
creator_fixture = {
    "email": values["COSIGN_STAGING_CREATOR_QA_EMAIL"],
    "password": values["COSIGN_STAGING_CREATOR_QA_PASSWORD"],
}
if read_only_reopen == "YES":
    creator_fixture.update(origin=expected_url, key=values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"])
Path(creator_path).write_text(json.dumps(creator_fixture), encoding="utf-8")
if paired != "NO" and read_only_reopen != "YES":
    sender = values["COSIGN_STAGING_QA_EMAIL"]
    if not sender.lower().endswith("@example.test") or sender.lower() == creator:
        raise SystemExit("Paired delivery requires a separate synthetic Brand.")
    Path(sender_path).write_text(json.dumps({
        "origin": expected_url, "key": values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"],
        "email": sender, "password": values["COSIGN_STAGING_QA_PASSWORD"],
    }), encoding="utf-8")
PY

cp "$SCHEME" "$TEMP_SCHEME"
python3 - "$TEMP_SCHEME" "$TEMP_ROOT/creator.json" "$TEMP_ROOT/sender.json" "$PAIRED" "$READ_ONLY_REOPEN" <<'PY'
import sys
import xml.etree.ElementTree as ET

scheme_path, creator_path, sender_path, paired, read_only_reopen = sys.argv[1:]
tree = ET.parse(scheme_path)
root = tree.getroot()
test_action = root.find("TestAction")
if test_action is None:
    raise SystemExit("The QA scheme has no TestAction.")
test_action.set("shouldUseLaunchSchemeArgsEnv", "NO")
environment = test_action.find("EnvironmentVariables")
if environment is None:
    environment = ET.SubElement(test_action, "EnvironmentVariables")
else:
    for child in list(environment):
        environment.remove(child)
fixtures = {"COSIGN_QA_CREDENTIALS_FILE": creator_path}
if paired != "NO" and read_only_reopen != "YES":
    fixtures["COSIGN_QA_DEAL_REALTIME_SENDER_FILE"] = sender_path
for key, value in fixtures.items():
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": key, "value": value, "isEnabled": "YES"
    })
tree.write(scheme_path, encoding="UTF-8", xml_declaration=True)
PY

xcrun simctl list devices --json > "$TEMP_ROOT/devices.json"
xcrun simctl list devicetypes --json > "$TEMP_ROOT/device-types.json"
SIMULATOR_SELECTION=$(python3 - "$TEMP_ROOT/devices.json" "$TEMP_ROOT/device-types.json" <<'PY'
import json
import sys

devices = json.load(open(sys.argv[1], encoding="utf-8"))
types = json.load(open(sys.argv[2], encoding="utf-8"))
preferred = ("Cosign iPhone 17 Pro", "iPhone 18 Pro", "iPhone 17 Pro", "iPhone 16")
for name in preferred:
    for runtime, entries in devices.get("devices", {}).items():
        for device in entries:
            if device.get("name") == name and device.get("isAvailable", True):
                print(runtime)
                print(device["deviceTypeIdentifier"])
                raise SystemExit(0)
phone_types = {
    item.get("identifier") for item in types.get("devicetypes", [])
    if item.get("productFamily") == "iPhone"
    and not any(word in item.get("name", "").lower() for word in ("duo", "fold", "flip"))
}
for runtime, entries in devices.get("devices", {}).items():
    for device in entries:
        if device.get("isAvailable", True) and device.get("deviceTypeIdentifier") in phone_types:
            print(runtime)
            print(device["deviceTypeIdentifier"])
            raise SystemExit(0)
raise SystemExit("No available conventional iPhone Simulator runtime.")
PY
)
SIMULATOR_RUNTIME=$(printf '%s\n' "$SIMULATOR_SELECTION" | sed -n '1p')
SIMULATOR_TYPE=$(printf '%s\n' "$SIMULATOR_SELECTION" | sed -n '2p')
TEMP_SIMULATOR_ID=$(xcrun simctl create "Cosign Deal Realtime QA $$" "$SIMULATOR_TYPE" "$SIMULATOR_RUNTIME")
xcrun simctl boot "$TEMP_SIMULATOR_ID"
xcrun simctl bootstatus "$TEMP_SIMULATOR_ID" -b >/dev/null

RESULT_BUNDLE="$TEMP_ROOT/DealForegroundRealtime.xcresult"
BUILD_LOG="$TEMP_ROOT/xcodebuild.log"
report_failure() {
    python3 - "$TEMP_ROOT" <<'PY'
import json
import re
import sys
from pathlib import Path

directory = Path(sys.argv[1])
log = (directory / "xcodebuild.log").read_text(errors="replace")
for file in (directory / "creator.json", directory / "sender.json"):
    if file.exists():
        for value in json.loads(file.read_text()).values():
            if isinstance(value, str) and value:
                log = log.replace(value, "[REDACTED]").replace(json.dumps(value)[1:-1], "[REDACTED]")
diagnostics = [line for line in log.splitlines() if re.search(
    r"^Test Case |^\*\* |\.swift:\d+(?::\d+)?: (?:error:|.*Test skipped)|Test run with \d+ tests", line
)][-40:]
(directory / "diagnostics.txt").write_text("\n".join(diagnostics) + "\n")
print("\n".join(diagnostics))
PY
}
set -- \
    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
    -scheme "$TEMP_SCHEME_NAME" -configuration Preview \
    -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    -parallel-testing-enabled NO \
    "-only-testing:CosignUITests/DealForegroundRealtimeStagingUITests/$AUTH_TEST" \
    "COSIGN_ENABLE_BRAND_INBOX_PREVIEW=$BRAND_INBOX" \
    "COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW=$CAMPAIGN_ROOM" \
    "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW=$CREATOR_ROOM" \
    ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
set +e
if [ "$READ_ONLY_REOPEN" = YES ]; then
    set -- "$@" COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO COSIGN_ENABLE_IOS_PUSH_REGISTRATION=NO
    xcodebuild build-for-testing "$@" >"$BUILD_LOG" 2>&1
    RESULT=$?
    if [ "$RESULT" -eq 0 ]; then
        python3 - "$DERIVED_DATA_DIR/Build/Products/Preview-iphonesimulator/Cosign.app/Info.plist" \
            "$EXPECTED_URL" "$CAMPAIGN_ROOM" "$CREATOR_ROOM" <<'PY'
from pathlib import Path
import plistlib
import sys

info = plistlib.loads(Path(sys.argv[1]).read_bytes())
expected = {
    "COSIGN_BACKEND_ENVIRONMENT": "staging",
    "COSIGN_SUPABASE_URL": sys.argv[2],
    "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN": "NO",
    "COSIGN_ENABLE_IOS_PUSH_REGISTRATION": "NO",
    "COSIGN_ENABLE_CAMPAIGN_ROOM_PREVIEW": sys.argv[3],
    "COSIGN_ENABLE_CREATOR_ROOM_PREVIEW": sys.argv[4],
}
for key, value in expected.items():
    if info.get(key) != value:
        raise SystemExit(f"The built Preview has an unexpected {key}; no native test was launched.")
print("Verified built Staging origin and room flags, with Creator login check-in and push registration disabled.")
PY
        RESULT=$?
        if [ "$RESULT" -eq 0 ]; then
            xcodebuild test-without-building -collect-test-diagnostics never -resultBundlePath "$RESULT_BUNDLE" \
                "$@" >"$BUILD_LOG" 2>&1
            RESULT=$?
        fi
    fi
else
    xcodebuild test -collect-test-diagnostics never -resultBundlePath "$RESULT_BUNDLE" "$@" >"$BUILD_LOG" 2>&1
    RESULT=$?
fi
set -e
if [ "$RESULT" -ne 0 ]; then
    KEEP_FAILURE_EVIDENCE="YES"
    report_failure >&2
    exit "$RESULT"
fi
xcrun xcresulttool get test-results summary --path "$RESULT_BUNDLE" > "$TEMP_ROOT/summary.json"
set +e
python3 - "$TEMP_ROOT/summary.json" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
print("Foreground Realtime Staging UI acceptance result:")
for key in ("title", "result", "totalTestCount", "passedTests", "failedTests", "skippedTests"):
    if key in data:
        print(f"{key}: {data[key]}")
if data.get("skippedTests") == 1:
    print("BLOCKED: the focused Staging selector skipped; no acceptance is recorded.")
    sys.exit(2)
if (data.get("result") != "Passed" or data.get("totalTestCount") != 1
        or data.get("passedTests") != 1 or data.get("failedTests") != 0
        or data.get("skippedTests") != 0):
    sys.exit(1)
PY
SUMMARY_RESULT=$?
set -e
if [ "$SUMMARY_RESULT" -ne 0 ]; then
    KEEP_FAILURE_EVIDENCE="YES"
    if [ "$SUMMARY_RESULT" -eq 2 ]; then
        printf '%s\n' 'Staging Realtime acceptance is blocked; inspect the retained result and skip reason.' >&2
    fi
    report_failure >&2
    exit "$SUMMARY_RESULT"
fi

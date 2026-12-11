#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
env_file="$repo_root/web/.env.development.local"
config_dir="$repo_root/ios/Cosign/Config"
generated_config="$config_dir/Supabase.staging.local.xcconfig"
lock_dir="$generated_config.lock"
expected_project_ref=uezrfdruqotvwzlzglqi
expected_supabase_url="https://$expected_project_ref.supabase.co"
approved_custom_staging_host=auth-staging.join-cosign.com
team_id=DFJXDBVT57
build_id=${COSIGN_IOS_BUILD_ID:-$(date -u +%Y%m%dT%H%M%SZ)}
build_number=${COSIGN_IOS_BUILD_NUMBER-1}
payment_records=${COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS-NO}
account_data=${COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA-NO}
partner_workspace=${COSIGN_STAGING_QA_ENABLE_PARTNER_SUMMARIES-NO}
apple_revocation_capture=${COSIGN_STAGING_QA_ENABLE_APPLE_REVOCATION_CAPTURE-NO}
test_payment_workflow=${COSIGN_STAGING_QA_ENABLE_TEST_PAYMENT_WORKFLOW-NO}

case "$build_id" in
  ""|*[!A-Za-z0-9._-]*)
    printf '%s\n' 'COSIGN_IOS_BUILD_ID must contain only letters, numbers, dot, underscore, or hyphen.' >&2
    exit 2
    ;;
esac
case "$payment_records" in
  YES|NO) ;;
  *)
    printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS must be YES or NO.' >&2
    exit 2
    ;;
esac
case "$account_data" in
  YES|NO) ;;
  *)
    printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA must be YES or NO.' >&2
    exit 2
    ;;
esac
case "$partner_workspace" in
  YES|NO) ;;
  *)
    printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_PARTNER_SUMMARIES must be YES or NO.' >&2
    exit 2
    ;;
esac
case "$apple_revocation_capture" in
  YES|NO) ;;
  *)
    printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_APPLE_REVOCATION_CAPTURE must be YES or NO.' >&2
    exit 2
    ;;
esac
case "$test_payment_workflow" in
  YES|NO) ;;
  *)
    printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_TEST_PAYMENT_WORKFLOW must be YES or NO.' >&2
    exit 2
    ;;
esac
case "$build_number" in
  ""|*[!0-9.]*|.*|*.|*..*|*.*.*.*)
    printf '%s\n' 'COSIGN_IOS_BUILD_NUMBER must be one to three dot-separated integers.' >&2
    exit 2
    ;;
esac

output_dir=${COSIGN_IOS_OUTPUT_DIR:-"$repo_root/.build/ios-testflight/staging-qa-$build_id"}
if [ -e "$output_dir" ]; then
  printf 'Refusing to overwrite existing build output: %s\n' "$output_dir" >&2
  exit 2
fi
if [ ! -f "$env_file" ]; then
  printf '%s\n' 'Missing web/.env.development.local; add the approved Staging URL and publishable key first.' >&2
  exit 1
fi
if [ -e "$generated_config" ] || [ -e "$lock_dir" ]; then
  printf '%s\n' 'A Staging QA build is already running, or its temporary config needs cleanup.' >&2
  exit 1
fi
if ! mkdir "$lock_dir" 2>/dev/null; then
  printf '%s\n' 'Another Staging QA build is already running.' >&2
  exit 1
fi

umask 077
temp_root=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staging-testflight.XXXXXX")
expected_supabase_url_file="$temp_root/approved-supabase-url"
output_created=NO
cleanup() {
  status=$?
  rm -f "$generated_config"
  rmdir "$lock_dir" 2>/dev/null || true
  rm -rf "$temp_root"
  if [ "$status" -ne 0 ] && [ "$output_created" = YES ] && [ ! -d "$archive_path" ]; then
    rm -rf "$output_dir"
  fi
  exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$output_dir/TestFlightExport"
output_created=YES
export_options="$output_dir/ExportOptions.plist"
archive_path="$output_dir/Cosign.xcarchive"
archive_app="$archive_path/Products/Applications/Cosign.app"
derived_data="$temp_root/DerivedData"
expanded_ipa="$temp_root/exported-ipa"

# Only the exact Staging Supabase URL and its publishable key are read. The
# dotenv file is parsed as data, never sourced or printed.
python3 - "$env_file" "$generated_config" "$expected_project_ref" "$expected_supabase_url" "$approved_custom_staging_host" "$expected_supabase_url_file" "$apple_revocation_capture" "$test_payment_workflow" <<'PY'
from pathlib import Path
import re
import sys
from urllib.parse import urlsplit

env_path, output_path, expected_ref, default_url, custom_host, accepted_url_path, apple_revocation_capture, test_payment_workflow = sys.argv[1:]
required = {"NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"}
values = {}
try:
    for raw_line in Path(env_path).read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        name = name.strip()
        if name not in required:
            continue
        value = value.strip()
        if value.startswith(("'", '"')):
            quote = value[0]
            if len(value) < 2 or value[-1] != quote:
                raise ValueError("invalid environment value")
            value = value[1:-1]
        else:
            value = value.split(" #", 1)[0].strip()
        if name in values:
            raise ValueError("duplicate environment value")
        values[name] = value

    if not required.issubset(values):
        raise ValueError("missing Staging values")
    url = values["NEXT_PUBLIC_SUPABASE_URL"]
    parsed = urlsplit(url)
    default_host = f"{expected_ref}.supabase.co"
    approved_hosts = {default_host, custom_host}
    expected_url = default_url if parsed.hostname == default_host else f"https://{custom_host}"
    if (parsed.hostname not in approved_hosts or url != expected_url or parsed.scheme != "https"
            or parsed.username is not None or parsed.password is not None
            or parsed.port is not None or parsed.path not in ("", "/")
            or parsed.query or parsed.fragment):
        raise ValueError("unexpected backend")
    if apple_revocation_capture == "YES" and url != default_url:
        print("Apple revocation capture requires the default Cosign Staging Supabase URL.", file=sys.stderr)
        sys.exit(2)
    if test_payment_workflow == "YES" and url != default_url:
        print("The Test payment workflow requires the default Cosign Staging Supabase URL.", file=sys.stderr)
        sys.exit(2)
    key = values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise ValueError("invalid publishable key")

    # xcconfig treats URL slashes as comment syntax, so compose the exact URL.
    settings = [
        "COSIGN_BACKEND_ENVIRONMENT = staging",
        "COSIGN_APNS_ENVIRONMENT = production",
        "COSIGN_SUPABASE_STAGING_URL_PREFIX = https:/",
        "COSIGN_SUPABASE_STAGING_URL_SEPARATOR = /",
        "COSIGN_SUPABASE_URL = $(COSIGN_SUPABASE_STAGING_URL_PREFIX)$(COSIGN_SUPABASE_STAGING_URL_SEPARATOR)"
        f"{parsed.hostname}",
        f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {key}",
        "COSIGN_SITE_ORIGIN =",
        "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO",
        "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO",
        "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO",
        "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO",
        "COSIGN_TIKTOK_CONNECTION_ENABLED = NO",
        "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = NO",
    ]
    Path(output_path).write_text("\n".join(settings) + "\n", encoding="utf-8")
    Path(accepted_url_path).write_text(url + "\n", encoding="utf-8")
except Exception:
    print("Could not create a Staging-only iOS export configuration; check the Staging URL and publishable key without sharing them.", file=sys.stderr)
    sys.exit(1)
PY

expected_supabase_url=$(cat "$expected_supabase_url_file")

cat > "$export_options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>destination</key>
	<string>export</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>method</key>
	<string>app-store-connect</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$team_id</string>
</dict>
</plist>
PLIST

# Preview is the only configuration that includes the one-build Staging file
# and the AppIcon. This archive uses production APNs entitlements required for
# TestFlight distribution; the app's staging/production environment mismatch
# fails closed before any APNs token registration.
python3 - "$repo_root/ios/Cosign.xcodeproj" "$expected_supabase_url" "$team_id" "$build_number" "$payment_records" "$account_data" "$partner_workspace" "$apple_revocation_capture" "$test_payment_workflow" <<'PY'
import subprocess
import re
import sys

project, expected_url, team_id, build_number, payment_records, account_data, partner_workspace, apple_revocation_capture, test_payment_workflow = sys.argv[1:]
settings = [
    f"DEVELOPMENT_TEAM={team_id}",
    f"CURRENT_PROJECT_VERSION={build_number}",
    "CODE_SIGN_STYLE=Automatic",
    "CODE_SIGNING_ALLOWED=YES",
    "CODE_SIGN_IDENTITY=Apple Development",
    "COSIGN_BACKEND_ENVIRONMENT=staging",
    "COSIGN_APNS_ENVIRONMENT=production",
    f"COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW={account_data}",
    f"COSIGN_ENABLE_PARTNER_WORKSPACE={partner_workspace}",
    f"COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE={apple_revocation_capture}",
    "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH=NO",
    "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO",
    "COSIGN_ENABLE_IOS_PUSH_REGISTRATION=NO",
    "COSIGN_ENABLE_IOS_WORKSPACES=NO",
    f"COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS={payment_records}",
    f"COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS={payment_records}",
    "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW=NO",
    "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW=NO",
    "COSIGN_ENABLE_EMAIL_SIGNUP=NO",
    "COSIGN_ENABLE_EMAIL_RECOVERY=NO",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=NO",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION=NO",
    f"COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW={test_payment_workflow}",
    f"COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW={test_payment_workflow}",
    f"COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW={test_payment_workflow}",
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT=NO",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT=NO",
    f"COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW={test_payment_workflow}",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS=NO",
    f"COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW={test_payment_workflow}",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE=NO",
    f"COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW={test_payment_workflow}",
    f"COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW={test_payment_workflow}",
    f"COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW={test_payment_workflow}",
    "COSIGN_ENABLE_IOS_DEAL_COMPLETION=NO",
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW=NO",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED=NO",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED=NO",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED=NO",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED=NO",
    "COSIGN_TIKTOK_CONNECTION_ENABLED=NO",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED=NO",
]
command = [
    "xcodebuild", "-project", project, "-scheme", "Cosign Staging QA",
    "-configuration", "Preview", "-destination", "generic/platform=iOS",
    "-showBuildSettings", *settings,
]
result = subprocess.run(command, capture_output=True, text=True, check=False)
if result.returncode:
    print("Could not resolve the Staging QA Xcode settings.", file=sys.stderr)
    sys.exit(1)

blocks = []
current = None
for line in result.stdout.splitlines():
    if line.startswith("Build settings for action ") and " and target " in line:
        if current is not None:
            blocks.append(current)
        current = {}
        continue
    match = re.match(r"\s*(\S+)\s+=\s?(.*)$", line)
    if current is not None and match:
        name, value = match.groups()
        current[name] = value.strip()
if current is not None:
    blocks.append(current)
matches = [item for item in blocks if item.get("PRODUCT_BUNDLE_IDENTIFIER") == "com.join-cosign.ios"]
if len(matches) != 1:
    print("Could not identify one main app target in the Staging QA scheme.", file=sys.stderr)
    sys.exit(1)
resolved = matches[0]
expected = {
    "DEVELOPMENT_TEAM": team_id,
    "CURRENT_PROJECT_VERSION": build_number,
    "CODE_SIGN_STYLE": "Automatic",
    "CODE_SIGNING_ALLOWED": "YES",
    "CODE_SIGN_IDENTITY": "Apple Development",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "COSIGN_BACKEND_ENVIRONMENT": "staging",
    "COSIGN_APNS_ENVIRONMENT": "production",
    "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW": account_data,
    "COSIGN_ENABLE_PARTNER_WORKSPACE": partner_workspace,
    "COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE": apple_revocation_capture,
    "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH": "NO",
    "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN": "NO",
    "COSIGN_ENABLE_IOS_PUSH_REGISTRATION": "NO",
    "COSIGN_ENABLE_IOS_WORKSPACES": "NO",
    "COSIGN_ENABLE_IOS_DEAL_COMPLETION": "NO",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW": test_payment_workflow,
    "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS": payment_records,
    "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS": payment_records,
    "COSIGN_ENABLE_APPLE_AUTH_PREVIEW": "YES",
    "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW": "YES",
    "COSIGN_SUPABASE_URL": expected_url,
}
for name, value in expected.items():
    if resolved.get(name) != value:
        print(f"Resolved Staging QA setting is invalid: {name}.", file=sys.stderr)
        sys.exit(1)
key = resolved.get("COSIGN_SUPABASE_PUBLISHABLE_KEY", "")
if not key.startswith("sb_publishable_"):
    print("Resolved Staging QA publishable key is missing or invalid.", file=sys.stderr)
    sys.exit(1)
for name in (
    "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
    "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    "COSIGN_ENABLE_EMAIL_SIGNUP",
    "COSIGN_ENABLE_EMAIL_RECOVERY",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION",
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED",
    "COSIGN_TIKTOK_CONNECTION_ENABLED",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED",
):
    if resolved.get(name) != "NO":
        print(f"The Staging QA export must keep {name} off.", file=sys.stderr)
        sys.exit(1)
PY

if [ "$test_payment_workflow" = YES ]; then
  printf '%s\n' 'Archiving the Staging QA app with the Test payment workflow enabled…'
else
  printf '%s\n' 'Archiving the Staging QA app locally…'
fi
xcodebuild \
  -quiet \
  -project "$repo_root/ios/Cosign.xcodeproj" \
  -scheme 'Cosign Staging QA' \
  -configuration Preview \
  -destination 'generic/platform=iOS' \
  -archivePath "$archive_path" \
  -derivedDataPath "$derived_data" \
  -allowProvisioningUpdates \
  archive \
  DEVELOPMENT_TEAM="$team_id" \
  CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGN_STYLE=Automatic \
  CODE_SIGNING_ALLOWED=YES \
  "CODE_SIGN_IDENTITY=Apple Development" \
  COSIGN_BACKEND_ENVIRONMENT=staging \
  COSIGN_APNS_ENVIRONMENT=production \
  COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW="$account_data" \
  COSIGN_ENABLE_PARTNER_WORKSPACE="$partner_workspace" \
  COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE="$apple_revocation_capture" \
  COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH=NO \
  COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO \
  COSIGN_ENABLE_IOS_PUSH_REGISTRATION=NO \
  COSIGN_ENABLE_IOS_WORKSPACES=NO \
  COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS="$payment_records" \
  COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS="$payment_records" \
  COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW=NO \
  COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW=NO \
  COSIGN_ENABLE_EMAIL_SIGNUP=NO \
  COSIGN_ENABLE_EMAIL_RECOVERY=NO \
  COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=NO \
  COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION=NO \
  COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_STRIPE_LIVE_CONNECT=NO \
  COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT=NO \
  COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS=NO \
  COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE=NO \
  COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW="$test_payment_workflow" \
  COSIGN_ENABLE_IOS_DEAL_COMPLETION=NO \
  COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW=NO \
  COSIGN_INSTAGRAM_CONNECTION_ENABLED=NO \
  COSIGN_YOUTUBE_CONNECTION_ENABLED=NO \
  COSIGN_YOUTUBE_PERFORMANCE_ENABLED=NO \
  COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED=NO \
  COSIGN_TIKTOK_CONNECTION_ENABLED=NO \
  COSIGN_TIKTOK_VIDEO_LIST_ENABLED=NO

python3 - "$archive_app/Info.plist" "$expected_supabase_url" "$build_number" "$payment_records" "$account_data" "$partner_workspace" "$apple_revocation_capture" "$test_payment_workflow" <<'PY'
import plistlib
import sys

try:
    with open(sys.argv[1], "rb") as source:
        info = plistlib.load(source)
except Exception:
    print("The Staging QA archive is missing its app Info.plist.", file=sys.stderr)
    sys.exit(1)

expected = {
    "CFBundleIdentifier": "com.join-cosign.ios",
    "CFBundleIconName": "AppIcon",
    "CFBundleVersion": sys.argv[3],
    "COSIGN_BACKEND_ENVIRONMENT": "staging",
    "COSIGN_APNS_ENVIRONMENT": "production",
    "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW": sys.argv[5],
    "COSIGN_ENABLE_PARTNER_WORKSPACE": sys.argv[6],
    "COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE": sys.argv[7],
    "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH": "NO",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW": "NO",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION": "NO",
    "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN": "NO",
    "COSIGN_ENABLE_IOS_PUSH_REGISTRATION": "NO",
    "COSIGN_ENABLE_IOS_WORKSPACES": "NO",
    "COSIGN_ENABLE_IOS_DEAL_COMPLETION": "NO",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW": sys.argv[8],
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT": "NO",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT": "NO",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS": "NO",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE": "NO",
    "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS": sys.argv[4],
    "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS": sys.argv[4],
    "COSIGN_ENABLE_APPLE_AUTH_PREVIEW": "YES",
    "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW": "YES",
    "COSIGN_SUPABASE_URL": sys.argv[2],
}
for name, value in expected.items():
    if info.get(name) != value:
        print(f"The archived app has an invalid Staging setting: {name}.", file=sys.stderr)
        sys.exit(1)
if not isinstance(info.get("COSIGN_SUPABASE_PUBLISHABLE_KEY"), str) or not info[
    "COSIGN_SUPABASE_PUBLISHABLE_KEY"
].startswith("sb_publishable_"):
    print("The archived app is missing its Staging publishable key.", file=sys.stderr)
    sys.exit(1)
for name in (
    "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
    "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    "COSIGN_ENABLE_EMAIL_SIGNUP",
    "COSIGN_ENABLE_EMAIL_RECOVERY",
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED",
    "COSIGN_TIKTOK_CONNECTION_ENABLED",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED",
):
    if info.get(name) not in (False, "NO", "false", "0", None):
        print(f"The archived Staging QA app unexpectedly enables {name}.", file=sys.stderr)
        sys.exit(1)
PY

xcodebuild \
  -exportArchive \
  -archivePath "$archive_path" \
  -exportPath "$output_dir/TestFlightExport" \
  -exportOptionsPlist "$export_options" \
  -allowProvisioningUpdates

mkdir "$expanded_ipa"
unzip -q "$output_dir/TestFlightExport/Cosign.ipa" -d "$expanded_ipa"
python3 - "$expanded_ipa/Payload/Cosign.app" "$team_id" "$expected_supabase_url" "$build_number" "$payment_records" "$account_data" "$partner_workspace" "$apple_revocation_capture" "$test_payment_workflow" <<'PY'
import plistlib
import subprocess
import sys
from pathlib import Path

app_id = "com.join-cosign.ios"
widget_id = "com.join-cosign.ios.widget"
app_group = "group.com.join-cosign.shared"
associated_domain = "applinks:join-cosign.com"


def plist_from_command(command, description):
    result = subprocess.run(command, capture_output=True, check=False)
    try:
        if not result.returncode:
            return plistlib.loads(result.stdout)
    except (ValueError, plistlib.InvalidFileException):
        pass
    raise ValueError(f"The exported {description} could not be read.")


def verify_distribution(bundle, bundle_id, team_id, requires_push):
    signature = subprocess.run(
        ["codesign", "-dv", "--verbose=4", str(bundle)],
        capture_output=True, text=True, check=False,
    )
    signature_lines = (signature.stdout + signature.stderr).splitlines()
    if (signature.returncode or f"TeamIdentifier={team_id}" not in signature_lines
        or not any(line.startswith("Authority=Apple Distribution:") for line in signature_lines)):
        raise ValueError(f"The exported {bundle_id} is not signed for distribution by the configured team.")

    signed = plist_from_command(
        ["codesign", "-d", "--entitlements", ":-", str(bundle)], f"{bundle_id} entitlements"
    )
    profile = plist_from_command(
        ["security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")],
        f"{bundle_id} provisioning profile",
    )
    allowed = profile.get("Entitlements", {})
    expected_identifier = f"{team_id}.{bundle_id}"
    if (profile.get("TeamIdentifier") != [team_id]
        or allowed.get("application-identifier") != expected_identifier
        or allowed.get("get-task-allow") is not False
        or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices") is True):
        raise ValueError(f"The exported {bundle_id} does not have a matching App Store profile.")
    if (signed.get("application-identifier") != expected_identifier
        or signed.get("get-task-allow") is not False
        or app_group not in signed.get("com.apple.security.application-groups", [])
        or app_group not in allowed.get("com.apple.security.application-groups", [])):
        raise ValueError(f"The exported {bundle_id} has mismatched signing entitlements or app group.")
    if requires_push and (signed.get("aps-environment") != "production"
                          or allowed.get("aps-environment") != "production"):
        raise ValueError("The exported app is missing the APNs distribution entitlement.")
    if bundle_id == app_id:
        if any(entitlements.get("com.apple.developer.applesignin") != ["Default"]
               for entitlements in (signed, allowed)):
            raise ValueError("The exported app is missing its Sign in with Apple entitlement.")
        profile_domains = allowed.get("com.apple.developer.associated-domains")
        if (signed.get("com.apple.developer.associated-domains") != [associated_domain]
            or not (profile_domains == "*" or
                    isinstance(profile_domains, list) and (
                        "*" in profile_domains or associated_domain in profile_domains
                    ))):
            raise ValueError("The exported app is missing its canonical Associated Domains entitlement.")


def verify_export(app_path, team_id, expected_url, expected_build_number, expected_payment_records,
                  expected_account_data, expected_partner_workspace, expected_apple_revocation_capture,
                  expected_test_payment_workflow="NO"):
    with (app_path / "Info.plist").open("rb") as source:
        info = plistlib.load(source)
    if (info.get("CFBundleIdentifier") != app_id
        or info.get("CFBundleIconName") != "AppIcon"
        or info.get("COSIGN_BACKEND_ENVIRONMENT") != "staging"
        or info.get("COSIGN_SUPABASE_URL") != expected_url
        or info.get("COSIGN_APNS_ENVIRONMENT") != "production"):
        raise ValueError("The exported IPA does not contain the validated Staging QA app.")
    if info.get("CFBundleVersion") != expected_build_number:
        raise ValueError("The exported app build number does not match the requested build.")
    if info.get("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN") != "NO":
        raise ValueError("The exported Staging QA app must keep Creator login check-ins off.")
    if info.get("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW") != expected_account_data:
        raise ValueError("The exported app does not match the selected Account and data setting.")
    if info.get("COSIGN_ENABLE_PARTNER_WORKSPACE") != expected_partner_workspace:
        raise ValueError("The exported app does not match the selected Partner summaries setting.")
    if info.get("COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE") != expected_apple_revocation_capture:
        raise ValueError("The exported app does not match the selected Apple revocation capture setting.")
    if info.get("COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH") != "NO":
        raise ValueError("The exported Staging QA app must keep Staff workspace entry off.")
    if any(info.get(name) != "NO" for name in (
        "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW", "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION"
    )):
        raise ValueError("The exported Staging QA app must keep Brand work email delivery off.")
    if info.get("COSIGN_ENABLE_IOS_PUSH_REGISTRATION") != "NO":
        raise ValueError("The exported Staging QA app must keep push registration off.")
    for name in (
        "COSIGN_ENABLE_IOS_DEAL_COMPLETION",
        "COSIGN_ENABLE_STRIPE_LIVE_CONNECT",
        "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
        "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS",
        "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
    ):
        if info.get(name) != "NO":
            raise ValueError(f"The exported Staging QA app must keep {name} off.")
    for name in (
        "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW", "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
        "COSIGN_ENABLE_EMAIL_SIGNUP", "COSIGN_ENABLE_EMAIL_RECOVERY",
    ):
        if info.get(name) not in (False, "NO", "false", "0", None):
            raise ValueError(f"The exported Staging QA app unexpectedly enables {name}.")
    if expected_test_payment_workflow not in ("YES", "NO") or (
        expected_test_payment_workflow == "YES" and expected_url != "https://uezrfdruqotvwzlzglqi.supabase.co"
    ):
        raise ValueError("The IPA Test payment workflow requires the default Cosign Staging Supabase URL.")
    for name in (
        "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW",
        "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
        "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW",
        "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW",
        "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW",
        "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW",
        "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW",
        "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW",
    ):
        if info.get(name) != expected_test_payment_workflow:
            raise ValueError(f"The exported Staging QA Test payment workflow setting is invalid: {name}.")
    if any(info.get(name) != expected_payment_records for name in (
        "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS", "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS"
    )):
        raise ValueError("The exported app does not match the selected read-only payment records settings.")
    if (info.get("COSIGN_ENABLE_IOS_WORKSPACES") != "NO"
        or any(info.get(name) != "YES" for name in (
            "COSIGN_ENABLE_APPLE_AUTH_PREVIEW", "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"
        ))):
        raise ValueError("The exported app must use the Staging-only Apple and Google sign-in settings.")
    callback_schemes = [
        scheme for url_type in info.get("CFBundleURLTypes", [])
        for scheme in url_type.get("CFBundleURLSchemes", [])
    ]
    if callback_schemes.count(app_id) != 1:
        raise ValueError("The exported app must register its Google sign-in callback scheme once.")
    widget_path = app_path / "PlugIns" / "CosignWidgetExtension.appex"
    if not (widget_path / "Info.plist").is_file():
        raise ValueError("The exported app is missing its widget extension.")
    with (widget_path / "Info.plist").open("rb") as source:
        widget = plistlib.load(source)
    if (widget.get("CFBundleIdentifier") != widget_id
        or any(not info.get(key) or widget.get(key) != info[key]
               for key in ("CFBundleShortVersionString", "CFBundleVersion"))):
        raise ValueError("The exported widget identifier or version does not match the app.")

    verification = subprocess.run(
        ["codesign", "--verify", "--deep", "--strict", str(app_path)], capture_output=True, check=False
    )
    if verification.returncode:
        raise ValueError("The exported app or one of its bundled components failed strict signature verification.")
    verify_distribution(app_path, app_id, team_id, requires_push=True)
    verify_distribution(widget_path, widget_id, team_id, requires_push=False)


if __name__ == "__main__":
    try:
        verify_export(Path(sys.argv[1]), *sys.argv[2:10])
    except (OSError, ValueError, plistlib.InvalidFileException) as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
    print("The local Staging TestFlight export passed app and widget distribution checks.")
PY

printf 'Local Staging archive: %s\n' "$archive_path"
printf 'Local Staging IPA: %s\n' "$output_dir/TestFlightExport/Cosign.ipa"

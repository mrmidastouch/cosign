#!/bin/sh
set -eu
set -o pipefail

# Build the local Cosign QA simulator app against the exact Staging project.
# Install-only mode does not open the app or trigger startup behavior. This
# script reads web/.env.development.local and never reads web/.env.local or
# ios/Cosign/Config/Supabase.local.xcconfig.

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
ENV_FILE="$REPO_ROOT/web/.env.development.local"
CONFIG_DIR="$REPO_ROOT/ios/Cosign/Config"
GENERATED_CONFIG="$CONFIG_DIR/Supabase.staging.local.xcconfig"
LOCK_DIR="$GENERATED_CONFIG.lock"
EXPECTED_PROJECT_REF="uezrfdruqotvwzlzglqi"
EXPECTED_SUPABASE_URL="https://$EXPECTED_PROJECT_REF.supabase.co"
APPROVED_CUSTOM_STAGING_HOST="auth-staging.join-cosign.com"
BUNDLE_ID="com.join-cosign.ios"
INSTALL_ONLY=${COSIGN_STAGING_QA_INSTALL_ONLY:-NO}
BUILD_ONLY=${COSIGN_STAGING_QA_BUILD_ONLY:-NO}

case "$INSTALL_ONLY" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_INSTALL_ONLY must be YES or NO.' >&2
        exit 1
        ;;
esac
case "$BUILD_ONLY" in
    YES|NO) ;;
    *)
        printf '%s\n' 'COSIGN_STAGING_QA_BUILD_ONLY must be YES or NO.' >&2
        exit 1
        ;;
esac
if [ "$INSTALL_ONLY" = YES ] && [ "$BUILD_ONLY" = YES ]; then
    printf '%s\n' 'Choose either build-only or install-only Staging QA mode.' >&2
    exit 1
fi

if [ ! -f "$ENV_FILE" ]; then
    printf '%s\n' 'Missing web/.env.development.local; add the Staging URL and publishable key first.' >&2
    exit 1
fi

if [ -e "$GENERATED_CONFIG" ] || [ -e "$LOCK_DIR" ]; then
    printf '%s\n' 'A staging QA build is already running, or its temporary config needs cleanup.' >&2
    exit 1
fi
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
    printf '%s\n' 'Another staging QA build is already running.' >&2
    exit 1
fi

umask 077
TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/cosign-staging-qa.XXXXXX")
EXPECTED_SUPABASE_URL_FILE="$TEMP_ROOT/approved-supabase-url"
if [ -n "${COSIGN_STAGING_QA_DERIVED_DATA_PATH:-}" ]; then
    case "$COSIGN_STAGING_QA_DERIVED_DATA_PATH" in
        /*) DERIVED_DATA="$COSIGN_STAGING_QA_DERIVED_DATA_PATH" ;;
        *)
            printf '%s\n' 'COSIGN_STAGING_QA_DERIVED_DATA_PATH must be an absolute path.' >&2
            rm -rf "$TEMP_ROOT"
            rmdir "$LOCK_DIR" 2>/dev/null || true
            exit 1
            ;;
    esac
else
    DERIVED_DATA="$TEMP_ROOT/DerivedData"
fi
cleanup() {
    status=$?
    rm -f "$GENERATED_CONFIG"
    rmdir "$LOCK_DIR" 2>/dev/null || true
    rm -rf "$TEMP_ROOT"
    exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# Parse the Staging Supabase values and optional public provider IDs needed by
# native QA. Provider linking remains off unless explicitly enabled for this
# Staging build. Do not source the dotenv file as shell code or echo values.
python3 - "$ENV_FILE" "$GENERATED_CONFIG" "$EXPECTED_PROJECT_REF" "$EXPECTED_SUPABASE_URL" "$APPROVED_CUSTOM_STAGING_HOST" "$EXPECTED_SUPABASE_URL_FILE" <<'PY'
from pathlib import Path
import re
import os
import sys
from urllib.parse import urlsplit

env_path, output_path, expected_ref, default_url, custom_host, accepted_url_path = sys.argv[1:]
known = {
    "NEXT_PUBLIC_SUPABASE_URL",
    "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
    "COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION",
    "COSIGN_STAGING_QA_ENABLE_TIKTOK_VIDEO_LIST",
    "COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY",
    "COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION",
    "COSIGN_STAGING_QA_INSTAGRAM_APP_ID",
    "COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID",
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION",
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE",
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC",
}
required = {"NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"}
values = {}

try:
    for raw_line in Path(env_path).read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        name = name.strip()
        if name not in known:
            continue
        value = value.strip()
        if value.startswith(("'", '"')):
            quote = value[0]
            if len(value) < 2 or value[-1] != quote:
                raise ValueError("invalid quoted environment value")
            value = value[1:-1]
        else:
            value = value.split(" #", 1)[0].strip()
        if name in values:
            raise ValueError("duplicate required environment variable")
        values[name] = value

    if not required.issubset(values):
        raise ValueError("required Staging Supabase values are missing")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION", "NO")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_TIKTOK_VIDEO_LIST", "NO")
    values.setdefault("COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY", "")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION", "NO")
    values.setdefault("COSIGN_STAGING_QA_INSTAGRAM_APP_ID", "")
    values.setdefault("COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID", "")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION", "NO")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE", "NO")
    values.setdefault("COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC", "NO")

    # Stripe Test Connect is an explicit, one-command Staging QA opt-in. It
    # must never be saved in the shared env file or enabled by a normal build.
    stripe_connect_enabled = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT", "NO"
    )
    if stripe_connect_enabled not in {"YES", "NO"}:
        raise ValueError("Stripe Test Connect Staging opt-in must be YES or NO")
    support_tickets_enabled = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS", "NO"
    )
    if support_tickets_enabled not in {"YES", "NO"}:
        raise ValueError("Support tickets Staging opt-in must be YES or NO")
    stripe_test_collection_enabled = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION", "NO"
    )
    if stripe_test_collection_enabled not in {"YES", "NO"}:
        raise ValueError("Stripe Test payment collection Staging opt-in must be YES or NO")
    persona_sandbox_enabled = os.environ.get("COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX", "NO")
    if persona_sandbox_enabled not in {"YES", "NO"}:
        raise ValueError("Persona Sandbox Staging opt-in must be YES or NO")
    stripe_test_withdrawals_enabled = os.environ.get("COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS", "NO")
    if stripe_test_withdrawals_enabled not in {"YES", "NO"}:
        raise ValueError("Stripe Test withdrawals Staging opt-in must be YES or NO")
    if stripe_test_withdrawals_enabled == "YES" and stripe_connect_enabled != "YES":
        print("Stripe Test withdrawals require COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT=YES.", file=sys.stderr)
        sys.exit(1)
    deal_workflow_enabled = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW", "NO"
    )
    if deal_workflow_enabled not in {"YES", "NO"}:
        raise ValueError("Contract and deliverable Staging opt-in must be YES or NO")
    completion_disputes_enabled = os.environ.get("COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES", "NO")
    if completion_disputes_enabled not in {"YES", "NO"}:
        raise ValueError("Completion dispute Staging opt-in must be YES or NO")
    partner_workspace_enabled = os.environ.get("COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE", "NO")
    if partner_workspace_enabled not in {"YES", "NO"}:
        raise ValueError("Partner workspace Staging opt-in must be YES or NO")

    tiktok_enabled = values["COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION"]
    tiktok_video_list_enabled = values["COSIGN_STAGING_QA_ENABLE_TIKTOK_VIDEO_LIST"]
    tiktok_client_key = values["COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY"]
    instagram_enabled = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION",
        values["COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION"],
    )
    instagram_app_id = values["COSIGN_STAGING_QA_INSTAGRAM_APP_ID"]
    instagram_config_id = values["COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID"]
    youtube_enabled = values["COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION"]
    youtube_performance_enabled = values["COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE"]
    youtube_post_sync_enabled = values["COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC"]
    if (tiktok_enabled not in {"YES", "NO"}
            or tiktok_video_list_enabled not in {"YES", "NO"}
            or instagram_enabled not in {"YES", "NO"}):
        raise ValueError("social Staging opt-ins must be YES or NO")
    if tiktok_video_list_enabled == "YES" and tiktok_enabled != "YES":
        raise ValueError("TikTok video.list opt-in requires the base connection opt-in")
    if youtube_enabled not in {"YES", "NO"}:
        raise ValueError("YouTube Staging opt-in must be YES or NO")
    if youtube_performance_enabled not in {"YES", "NO"}:
        raise ValueError("YouTube performance Staging opt-in must be YES or NO")
    if youtube_post_sync_enabled not in {"YES", "NO"}:
        raise ValueError("YouTube post-sync Staging opt-in must be YES or NO")
    if (youtube_performance_enabled == "YES" or youtube_post_sync_enabled == "YES") and youtube_enabled != "YES":
        raise ValueError("YouTube metrics and post-sync opt-ins require the base connection opt-in")
    if tiktok_client_key and not re.fullmatch(r"[A-Za-z0-9_-]{5,64}", tiktok_client_key):
        raise ValueError("TikTok client key is invalid")
    if instagram_app_id and not re.fullmatch(r"[0-9]{5,32}", instagram_app_id):
        raise ValueError("Instagram app ID is invalid")
    if instagram_config_id and not re.fullmatch(r"[0-9]{5,32}", instagram_config_id):
        raise ValueError("Instagram config ID is invalid")
    if tiktok_enabled == "YES" and not tiktok_client_key:
        raise ValueError("TikTok Staging opt-in requires a public client key")
    if instagram_enabled == "YES" and (not instagram_app_id or not instagram_config_id):
        raise ValueError("Instagram Staging opt-in requires the public app and config IDs")
    url = values["NEXT_PUBLIC_SUPABASE_URL"]
    parsed = urlsplit(url)
    default_host = f"{expected_ref}.supabase.co"
    approved_hosts = {default_host, custom_host}
    expected_url = default_url if parsed.hostname == default_host else f"https://{custom_host}"
    if (parsed.hostname not in approved_hosts or url != expected_url or parsed.scheme != "https"
            or parsed.username is not None or parsed.password is not None
            or parsed.port is not None or parsed.path not in ("", "/")
            or parsed.query or parsed.fragment):
        raise ValueError("the Supabase URL is not the exact approved Staging project")
    key = values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise ValueError("the Supabase key must be a publishable key")

    # These validated values contain only xcconfig-safe characters. Site
    # origin deliberately stays blank unless a future local callback needs it.
    Path(output_path).write_text(
        "COSIGN_BACKEND_ENVIRONMENT = staging\n"
        "COSIGN_SUPABASE_STAGING_URL_PREFIX = https:/\n"
        "COSIGN_SUPABASE_STAGING_URL_SEPARATOR = /\n"
        "COSIGN_SUPABASE_URL = $(COSIGN_SUPABASE_STAGING_URL_PREFIX)"
        "$(COSIGN_SUPABASE_STAGING_URL_SEPARATOR)"
        f"{parsed.hostname}\n"
        f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {key}\n"
        f"COSIGN_TIKTOK_CLIENT_KEY = {tiktok_client_key or 'UNCONFIGURED-COSIGN-TIKTOK-CLIENT-KEY'}\n"
        f"COSIGN_TIKTOK_CONNECTION_ENABLED = {tiktok_enabled}\n"
        f"COSIGN_TIKTOK_VIDEO_LIST_ENABLED = {tiktok_video_list_enabled}\n"
        f"COSIGN_INSTAGRAM_APP_ID = {instagram_app_id or 'UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID'}\n"
        f"COSIGN_INSTAGRAM_CONFIG_ID = {instagram_config_id or 'UNCONFIGURED-COSIGN-INSTAGRAM-CONFIG-ID'}\n"
        f"COSIGN_INSTAGRAM_CONNECTION_ENABLED = {instagram_enabled}\n"
        f"COSIGN_YOUTUBE_CONNECTION_ENABLED = {youtube_enabled}\n"
        f"COSIGN_YOUTUBE_PERFORMANCE_ENABLED = {youtube_performance_enabled}\n"
        f"COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = {youtube_post_sync_enabled}\n"
        f"COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = {stripe_connect_enabled}\n"
        f"COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = {stripe_test_collection_enabled}\n"
        f"COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW = {persona_sandbox_enabled}\n"
        f"COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW = {stripe_test_withdrawals_enabled}\n"
        f"COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW = {deal_workflow_enabled}\n"
        f"COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW = {deal_workflow_enabled}\n"
        f"COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW = {completion_disputes_enabled}\n"
        f"COSIGN_ENABLE_PARTNER_WORKSPACE = {partner_workspace_enabled}\n"
        f"COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW = {support_tickets_enabled}\n"
        "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES\n"
        "COSIGN_SITE_ORIGIN =\n",
        encoding="utf-8",
    )
    Path(accepted_url_path).write_text(url + "\n", encoding="utf-8")
except Exception:
    print("Could not create a Staging-only iOS QA configuration; check the required values without sharing the key.", file=sys.stderr)
    sys.exit(1)
PY

EXPECTED_SUPABASE_URL=$(cat "$EXPECTED_SUPABASE_URL_FILE")

if [ "$BUILD_ONLY" = YES ]; then
    BUILD_DESTINATION='generic/platform=iOS Simulator'
elif [ -n "${COSIGN_STAGING_QA_SIMULATOR_ID:-}" ]; then
    if ! SIMULATOR_ID=$(xcrun simctl list devices booted --json | python3 -c '
import json, sys
import re

requested = sys.argv[1]
if not re.fullmatch(r"[0-9A-Fa-f-]{36}", requested):
    sys.exit(1)
data = json.load(sys.stdin)
matches = [device.get("udid") for group in data.get("devices", {}).values()
           for device in group if device.get("udid") == requested
           and device.get("state") == "Booted"]
if len(matches) != 1:
    sys.exit(1)
print(matches[0])
 ' "$COSIGN_STAGING_QA_SIMULATOR_ID"); then
        printf '%s\n' 'The requested Staging QA simulator is not booted.' >&2
        exit 1
    fi
elif ! SIMULATOR_ID=$(xcrun simctl list devices booted --json | python3 -c '
import json, sys
data = json.load(sys.stdin)
matches = [device.get("udid") for group in data.get("devices", {}).values()
           for device in group
           if device.get("name") == "Cosign iPhone 17 Pro"
           and device.get("state") == "Booted"]
if len(matches) != 1:
    sys.exit(1)
print(matches[0])
'); then
    printf '%s\n' 'Boot Cosign iPhone 17 Pro in Simulator, then rerun this script.' >&2
    exit 1
fi
if [ "$BUILD_ONLY" != YES ]; then
    BUILD_DESTINATION="id=$SIMULATOR_ID"
fi

# Check the resolved Xcode settings before a full compile. The subprocess
# output is captured and inspected in memory; only safe status and setting
# names are ever printed.
python3 - "$REPO_ROOT/ios/Cosign.xcodeproj" "$EXPECTED_SUPABASE_URL" <<'PY'
import subprocess
import os
import re
import sys

project, expected_url = sys.argv[1:]
names = {
    "COSIGN_BACKEND_ENVIRONMENT",
    "COSIGN_SUPABASE_URL",
    "COSIGN_SUPABASE_PUBLISHABLE_KEY",
    "COSIGN_TIKTOK_CLIENT_KEY",
    "COSIGN_TIKTOK_CONNECTION_ENABLED",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED",
    "COSIGN_INSTAGRAM_APP_ID",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED",
    "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW",
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW",
    "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN",
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW",
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW",
    "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW",
    "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW",
    "COSIGN_ENABLE_PARTNER_WORKSPACE",
    "COSIGN_SITE_ORIGIN",
    "COSIGN_ENABLE_ONBOARDING_PREVIEW",
    "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW",
    "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
    "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    "COSIGN_ENABLE_EMAIL_SIGNUP",
    "COSIGN_ENABLE_EMAIL_RECOVERY",
    "COSIGN_ENABLE_APPLE_AUTH",
    "COSIGN_ENABLE_APPLE_AUTH_PREVIEW",
    "COSIGN_ENABLE_GOOGLE_AUTH",
    "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW",
}
try:
    result = subprocess.run(
        ["xcodebuild", "-project", project, "-target", "Cosign",
         "-configuration", "Preview", "-sdk", "iphonesimulator",
         "-showBuildSettings", "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES",
         "COSIGN_ENABLE_STRIPE_LIVE_CONNECT=NO", "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT=NO",
         "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS=NO",
         "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE=NO",
         "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO",
         f"COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION', 'NO')}",
         f"COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX', 'NO')}",
         f"COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS', 'NO')}",
         f"COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW', 'NO')}",
         f"COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW', 'NO')}",
         f"COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES', 'NO')}",
         f"COSIGN_ENABLE_PARTNER_WORKSPACE={os.environ.get('COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE', 'NO')}",
         f"COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT', 'NO')}",
         f"COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW={os.environ.get('COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS', 'NO')}"],
        check=True, capture_output=True, text=True,
    )
    resolved = {name: set() for name in names}
    for line in result.stdout.splitlines():
        stripped = line.strip()
        if " = " not in stripped:
            continue
        name, value = stripped.split(" = ", 1)
        if name in resolved:
            resolved[name].add(value.strip())
    single = {name: next(iter(values)) for name, values in resolved.items()
              if len(values) == 1}
    failures = []
    if single.get("COSIGN_BACKEND_ENVIRONMENT") != "staging":
        failures.append("COSIGN_BACKEND_ENVIRONMENT")
    if single.get("COSIGN_SUPABASE_URL") != expected_url:
        failures.append("COSIGN_SUPABASE_URL")
    if not single.get("COSIGN_SUPABASE_PUBLISHABLE_KEY", "").startswith("sb_publishable_"):
        failures.append("COSIGN_SUPABASE_PUBLISHABLE_KEY")
    if single.get("COSIGN_SITE_ORIGIN") not in ("", None):
        failures.append("COSIGN_SITE_ORIGIN")
    if single.get("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW") != "YES":
        failures.append("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW")
    for name in (
        "COSIGN_ENABLE_STRIPE_LIVE_CONNECT", "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
        "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS", "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
        "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN",
    ):
        if single.get(name) != "NO":
            failures.append(name)
    expected_stripe_connect = os.environ.get("COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT", "NO")
    if single.get("COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW") != expected_stripe_connect:
        failures.append("COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW")
    expected_stripe_test_collection = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION", "NO"
    )
    if single.get("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW") != expected_stripe_test_collection:
        failures.append("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW")
    for name, opt_in in (
        ("COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW", "COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX"),
        ("COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW", "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS"),
    ):
        if single.get(name) != os.environ.get(opt_in, "NO"):
            failures.append(name)
    if expected_stripe_test_collection == "YES" and single.get(
        "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW"
    ) != "YES":
        failures.append("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW")
    expected_support_tickets = os.environ.get("COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS", "NO")
    if single.get("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW") != expected_support_tickets:
        failures.append("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW")
    expected_deal_workflow = os.environ.get("COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW", "NO")
    for name in ("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW", "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW"):
        if single.get(name) != expected_deal_workflow:
            failures.append(name)
    expected_completion_disputes = os.environ.get("COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES", "NO")
    if single.get("COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW") != expected_completion_disputes:
        failures.append("COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW")
    expected_partner_workspace = os.environ.get("COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE", "NO")
    if single.get("COSIGN_ENABLE_PARTNER_WORKSPACE") != expected_partner_workspace:
        failures.append("COSIGN_ENABLE_PARTNER_WORKSPACE")
    for name in (
        "COSIGN_ENABLE_ONBOARDING_PREVIEW",
        "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW",
        "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
        "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    ):
        if single.get(name) != "YES":
            failures.append(name)
    for name in (
        "COSIGN_ENABLE_EMAIL_SIGNUP",
        "COSIGN_ENABLE_EMAIL_RECOVERY",
        "COSIGN_ENABLE_APPLE_AUTH",
        "COSIGN_ENABLE_GOOGLE_AUTH",
    ):
        if single.get(name) != "NO":
            failures.append(name)
    if single.get("COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW") != "YES":
        failures.append("COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW")
    if single.get("COSIGN_ENABLE_APPLE_AUTH_PREVIEW") != "YES":
        failures.append("COSIGN_ENABLE_APPLE_AUTH_PREVIEW")
    if single.get("COSIGN_TIKTOK_CONNECTION_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_TIKTOK_CONNECTION_ENABLED")
    if single.get("COSIGN_TIKTOK_VIDEO_LIST_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_TIKTOK_VIDEO_LIST_ENABLED")
    if (single.get("COSIGN_TIKTOK_VIDEO_LIST_ENABLED") == "YES"
            and single.get("COSIGN_TIKTOK_CONNECTION_ENABLED") != "YES"):
        failures.append("COSIGN_TIKTOK_CONNECTION_ENABLED")
    if single.get("COSIGN_INSTAGRAM_CONNECTION_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_INSTAGRAM_CONNECTION_ENABLED")
    if single.get("COSIGN_YOUTUBE_CONNECTION_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_YOUTUBE_CONNECTION_ENABLED")
    if single.get("COSIGN_YOUTUBE_PERFORMANCE_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_YOUTUBE_PERFORMANCE_ENABLED")
    if single.get("COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED") not in ("YES", "NO"):
        failures.append("COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED")
    if (single.get("COSIGN_YOUTUBE_PERFORMANCE_ENABLED") == "YES"
            or single.get("COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED") == "YES") and single.get(
                "COSIGN_YOUTUBE_CONNECTION_ENABLED") != "YES":
        failures.append("COSIGN_YOUTUBE_CONNECTION_ENABLED")
    if (single.get("COSIGN_TIKTOK_CONNECTION_ENABLED") == "YES"
            and not re.fullmatch(r"[A-Za-z0-9_-]{5,64}", single.get("COSIGN_TIKTOK_CLIENT_KEY", ""))):
        failures.append("COSIGN_TIKTOK_CLIENT_KEY")
    if (single.get("COSIGN_INSTAGRAM_CONNECTION_ENABLED") == "YES"
            and not re.fullmatch(r"[0-9]{5,32}", single.get("COSIGN_INSTAGRAM_APP_ID", ""))):
        failures.append("COSIGN_INSTAGRAM_APP_ID")
    if failures:
        print("Resolved Xcode settings are invalid: " + ", ".join(failures), file=sys.stderr)
        sys.exit(1)
except (OSError, subprocess.CalledProcessError):
    print("Could not verify the resolved Staging QA build settings.", file=sys.stderr)
    sys.exit(1)
PY

printf '%s\n' 'Building Cosign QA for the Staging Supabase project…'
xcodebuild \
    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
    -scheme 'Cosign QA' \
    -configuration Preview \
    -sdk iphonesimulator \
    -destination "$BUILD_DESTINATION" \
    -derivedDataPath "$DERIVED_DATA" \
    -quiet \
    build CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- \
    COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
    COSIGN_ENABLE_STRIPE_LIVE_CONNECT=NO \
    COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT=NO \
    COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS=NO \
    COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE=NO \
    COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO \
    "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW=${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT:-NO}" \
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW=${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION:-NO}" \
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW=${COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX:-NO}" \
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW=${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS:-NO}" \
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW=${COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS:-NO}" \
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW=${COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW:-NO}" \
    "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW=${COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW:-NO}" \
    "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW=${COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES:-NO}" \
    "COSIGN_ENABLE_PARTNER_WORKSPACE=${COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE:-NO}"

APP_PATH="$DERIVED_DATA/Build/Products/Preview-iphonesimulator/Cosign.app"
if [ ! -d "$APP_PATH" ]; then
    printf '%s\n' 'The Staging QA build did not produce Cosign.app.' >&2
    exit 1
fi

# Validate the built bundle without printing its embedded publishable key.
python3 - "$APP_PATH/Info.plist" "$EXPECTED_SUPABASE_URL" "$GENERATED_CONFIG" <<'PY'
import os
import plistlib
import re
import sys
from pathlib import Path
from urllib.parse import urlsplit

def enabled(value):
    return value is True or value in ("YES", "true", "1")

try:
    expected_youtube_connection = None
    expected_youtube_performance = None
    expected_youtube_post_sync = None
    expected_tiktok_connection = None
    expected_tiktok_video_list = None
    expected_instagram_connection = None
    expected_instagram_app_id = None
    expected_instagram_config_id = None
    for line in Path(sys.argv[3]).read_text(encoding="utf-8").splitlines():
        name, separator, value = line.partition(" = ")
        if separator and name == "COSIGN_YOUTUBE_CONNECTION_ENABLED":
            expected_youtube_connection = value.strip()
        elif separator and name == "COSIGN_YOUTUBE_PERFORMANCE_ENABLED":
            expected_youtube_performance = value.strip()
        elif separator and name == "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED":
            expected_youtube_post_sync = value.strip()
        elif separator and name == "COSIGN_TIKTOK_CONNECTION_ENABLED":
            expected_tiktok_connection = value.strip()
        elif separator and name == "COSIGN_TIKTOK_VIDEO_LIST_ENABLED":
            expected_tiktok_video_list = value.strip()
        elif separator and name == "COSIGN_INSTAGRAM_CONNECTION_ENABLED":
            expected_instagram_connection = value.strip()
        elif separator and name == "COSIGN_INSTAGRAM_APP_ID":
            expected_instagram_app_id = value.strip()
        elif separator and name == "COSIGN_INSTAGRAM_CONFIG_ID":
            expected_instagram_config_id = value.strip()
    with open(sys.argv[1], "rb") as handle:
        info = plistlib.load(handle)
    failed = []
    if (expected_tiktok_connection not in {"YES", "NO"}
            or info.get("COSIGN_TIKTOK_CONNECTION_ENABLED") != expected_tiktok_connection):
        failed.append("COSIGN_TIKTOK_CONNECTION_ENABLED")
    if (expected_tiktok_video_list not in {"YES", "NO"}
            or info.get("COSIGN_TIKTOK_VIDEO_LIST_ENABLED") != expected_tiktok_video_list):
        failed.append("COSIGN_TIKTOK_VIDEO_LIST_ENABLED")
    if expected_tiktok_video_list == "YES" and expected_tiktok_connection != "YES":
        failed.append("COSIGN_TIKTOK_CONNECTION_ENABLED")
    if (expected_instagram_connection not in {"YES", "NO"}
            or info.get("COSIGN_INSTAGRAM_CONNECTION_ENABLED") != expected_instagram_connection):
        failed.append("COSIGN_INSTAGRAM_CONNECTION_ENABLED")
    if (expected_instagram_app_id is None
            or info.get("InstagramAppID") != expected_instagram_app_id):
        failed.append("COSIGN_INSTAGRAM_APP_ID")
    if (expected_instagram_config_id is None
            or info.get("InstagramConfigID") != expected_instagram_config_id):
        failed.append("COSIGN_INSTAGRAM_CONFIG_ID")
    if (expected_instagram_connection == "YES"
            and not re.fullmatch(r"[0-9]{5,32}", expected_instagram_app_id or "")):
        failed.append("COSIGN_INSTAGRAM_APP_ID")
    if (expected_youtube_connection not in {"YES", "NO"}
            or info.get("COSIGN_YOUTUBE_CONNECTION_ENABLED") != expected_youtube_connection):
        failed.append("COSIGN_YOUTUBE_CONNECTION_ENABLED")
    if (expected_youtube_performance not in {"YES", "NO"}
            or info.get("COSIGN_YOUTUBE_PERFORMANCE_ENABLED") != expected_youtube_performance):
        failed.append("COSIGN_YOUTUBE_PERFORMANCE_ENABLED")
    if (expected_youtube_post_sync not in {"YES", "NO"}
            or info.get("COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED") != expected_youtube_post_sync):
        failed.append("COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED")
    if info.get("COSIGN_BACKEND_ENVIRONMENT") != "staging":
        failed.append("COSIGN_BACKEND_ENVIRONMENT")
    if info.get("COSIGN_SUPABASE_URL") != sys.argv[2]:
        failed.append("COSIGN_SUPABASE_URL")
        value = info.get("COSIGN_SUPABASE_URL")
        parsed = urlsplit(value) if isinstance(value, str) else None
        host = parsed.hostname if parsed else None
        print("Resolved Supabase URL host: " + (host or "<missing-or-invalid>"), file=sys.stderr)
    if info.get("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW") != "YES":
        failed.append("COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW")
    for name in (
        "COSIGN_ENABLE_STRIPE_LIVE_CONNECT", "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
        "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS", "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
        "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN",
    ):
        if info.get(name) != "NO":
            failed.append(name)
    expected_stripe_connect = os.environ.get("COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT", "NO")
    if info.get("COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW") != expected_stripe_connect:
        failed.append("COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW")
    expected_stripe_test_collection = os.environ.get(
        "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION", "NO"
    )
    if info.get("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW") != expected_stripe_test_collection:
        failed.append("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW")
    for name, opt_in in (
        ("COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW", "COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX"),
        ("COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW", "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS"),
    ):
        if info.get(name) != os.environ.get(opt_in, "NO"):
            failed.append(name)
    if expected_stripe_test_collection == "YES" and not enabled(
        info.get("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW")
    ):
        failed.append("COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW")
    expected_support_tickets = os.environ.get("COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS", "NO")
    if info.get("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW") != expected_support_tickets:
        failed.append("COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW")
    expected_deal_workflow = os.environ.get("COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW", "NO")
    for name in ("COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW", "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW"):
        if info.get(name) != expected_deal_workflow:
            failed.append(name)
    expected_completion_disputes = os.environ.get("COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES", "NO")
    if info.get("COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW") != expected_completion_disputes:
        failed.append("COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW")
    expected_partner_workspace = os.environ.get("COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE", "NO")
    if info.get("COSIGN_ENABLE_PARTNER_WORKSPACE") != expected_partner_workspace:
        failed.append("COSIGN_ENABLE_PARTNER_WORKSPACE")
    key = info.get("COSIGN_SUPABASE_PUBLISHABLE_KEY", "")
    if not isinstance(key, str) or not key.startswith("sb_publishable_"):
        failed.append("COSIGN_SUPABASE_PUBLISHABLE_KEY")
    if info.get("COSIGN_SITE_ORIGIN") not in (None, ""):
        failed.append("COSIGN_SITE_ORIGIN")
    if not enabled(info.get("COSIGN_ENABLE_ONBOARDING_PREVIEW")):
        failed.append("COSIGN_ENABLE_ONBOARDING_PREVIEW")
    for name in (
        "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW",
        "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
        "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    ):
        if not enabled(info.get(name)):
            failed.append(name)
    for name in (
        "COSIGN_ENABLE_EMAIL_SIGNUP",
        "COSIGN_ENABLE_EMAIL_RECOVERY",
        "COSIGN_ENABLE_APPLE_AUTH",
        "COSIGN_ENABLE_GOOGLE_AUTH",
    ):
        if enabled(info.get(name)):
            failed.append(name)
    if not enabled(info.get("COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW")):
        failed.append("COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW")
    if not enabled(info.get("COSIGN_ENABLE_APPLE_AUTH_PREVIEW")):
        failed.append("COSIGN_ENABLE_APPLE_AUTH_PREVIEW")
    if failed:
        print("The built app did not retain expected settings: " + ", ".join(failed), file=sys.stderr)
        sys.exit(1)
except (OSError, plistlib.InvalidFileException, ValueError):
    print("Could not inspect the built app’s Info.plist.", file=sys.stderr)
    sys.exit(1)
PY

printf 'Staging project %s verified; Apple/Google sign-in and email signup/recovery are enabled for controlled QA. Release auth remains disabled.\n' "$EXPECTED_PROJECT_REF"
if [ "${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT:-NO}" = YES ]; then
    printf '%s\n' 'Stripe Test Express onboarding is enabled in this Staging QA simulator build.'
fi
if [ "${COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS:-NO}" = YES ]; then
    printf '%s\n' 'In-app support tickets are enabled only in this Staging QA simulator build; email and push delivery remain off.'
fi
if [ "${COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW:-NO}" = YES ]; then
    printf '%s\n' 'Brand contract and Creator deliverable screens are enabled only in this Staging QA simulator build; Release remains off.'
fi
if [ "${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION:-NO}" = YES ]; then
    printf '%s\n' 'Stripe Test checkout is enabled only in this Staging QA simulator build; it cannot collect live funds and Release remains off.'
fi
if [ "${COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX:-NO}" = YES ]; then
    printf '%s\n' 'The Brand Billing verification action is enabled for Persona Sandbox in this Staging QA simulator build.'
fi
if [ "${COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS:-NO}" = YES ]; then
    printf '%s\n' 'Stripe Test withdrawals are enabled in this Staging QA simulator build.'
fi
if [ "$BUILD_ONLY" = YES ]; then
    printf '%s\n' 'Staging QA bundle verified in build-only mode; no Simulator was used and the app was not installed or launched.'
    exit 0
fi
xcrun simctl install "$SIMULATOR_ID" "$APP_PATH"
if [ "$INSTALL_ONLY" = YES ]; then
    printf '%s\n' 'Cosign QA installed on the existing Staging simulator and left closed.'
    exit 0
fi
xcrun simctl terminate "$SIMULATOR_ID" "$BUNDLE_ID" >/dev/null 2>&1 || true
xcrun simctl launch "$SIMULATOR_ID" "$BUNDLE_ID"
SIMULATOR_NAME=$(xcrun simctl list devices --json | python3 -c '
import json, sys
requested = sys.argv[1]
data = json.load(sys.stdin)
matches = [device.get("name") for group in data.get("devices", {}).values()
           for device in group if device.get("udid") == requested]
if len(matches) != 1 or not matches[0]:
    sys.exit(1)
print(matches[0])
' "$SIMULATOR_ID")
printf 'Cosign QA launched on %s. No account was created or signed in by this build script.\n' "$SIMULATOR_NAME"

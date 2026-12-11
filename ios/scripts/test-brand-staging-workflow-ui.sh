#!/bin/sh
set -eu
set -o pipefail

# Run Brand workspace acceptance against the approved Staging project. The
# default route tour is read-only; verification, setup, reversible profile
# saves, campaign publication, and application acceptance are separate opt-ins.
# QA credentials stay in private temporary files; no credential value is logged.
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_ROOT=$(CDPATH= cd -- "$SCRIPT_DIR/../.." && pwd)
ENV_FILE="$REPO_ROOT/web/.env.development.local"
CONFIG_DIR="$REPO_ROOT/ios/Cosign/Config"
GENERATED_CONFIG="$CONFIG_DIR/Supabase.staging.local.xcconfig"
CONFIG_LOCK="$GENERATED_CONFIG.lock"
QA_SCHEME="$REPO_ROOT/ios/Cosign.xcodeproj/xcshareddata/xcschemes/Cosign QA.xcscheme"
USER_SCHEME_DIR="$REPO_ROOT/ios/Cosign.xcodeproj/xcuserdata/$(id -un).xcuserdatad/xcschemes"
BRAND_SCHEME_NAME="Cosign Brand Staging Readonly"
BRAND_SCHEME_FILE="$USER_SCHEME_DIR/$BRAND_SCHEME_NAME.xcscheme"
EXPECTED_PROJECT_REF="uezrfdruqotvwzlzglqi"
EXPECTED_SUPABASE_URL="https://$EXPECTED_PROJECT_REF.supabase.co"
DERIVED_DATA_OVERRIDE="${COSIGN_STAGING_QA_DERIVED_DATA_DIR:-}"
BRAND_OPEN_MESSAGE_NOTICE="${COSIGN_STAGING_QA_BRAND_OPEN_MESSAGE_NOTICE:-NO}"
BRAND_OPEN_SAVED_DEAL="${COSIGN_STAGING_QA_BRAND_OPEN_SAVED_DEAL:-NO}"
BRAND_CHECK_TEAM_REFRESH="${COSIGN_STAGING_QA_BRAND_CHECK_TEAM_REFRESH:-NO}"
BRAND_CHECK_SUPPORT_TRANSCRIPT="${COSIGN_STAGING_QA_BRAND_CHECK_SUPPORT_TRANSCRIPT:-NO}"
BRAND_REOPEN_SUPPORT_CASE="${COSIGN_STAGING_QA_BRAND_REOPEN_SUPPORT_CASE:-NO}"
SUPPORT_CASE_ID="fa43b123-4461-40ae-b70a-71bea0a0195b"
BRAND_RANK_CREATOR_DISCOVERY="${COSIGN_STAGING_QA_BRAND_RANK_CREATOR_DISCOVERY:-NO}"
BRAND_CHECK_VERIFICATION_STATUS="${COSIGN_STAGING_QA_BRAND_CHECK_VERIFICATION_STATUS:-NO}"
BRAND_CHECK_BILLING_RECORDS="${COSIGN_STAGING_QA_BRAND_CHECK_BILLING_RECORDS:-NO}"
BRAND_NOTIFICATION_SAVE_RESTORE="${COSIGN_STAGING_QA_BRAND_NOTIFICATION_SAVE_RESTORE:-NO}"
DEAL_PAYMENT_RECORDS="${COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS:-NO}"
BRAND_MESSAGE_NOTICE_ID="${COSIGN_STAGING_QA_BRAND_MESSAGE_NOTICE_ID:-}"
BRAND_MESSAGE_BODY_HASH="${COSIGN_STAGING_QA_BRAND_MESSAGE_BODY_HASH:-}"
BRAND_READ_MESSAGE_REOPEN=NO
BRAND_APPLICATION_NOTICE_ID="${COSIGN_STAGING_QA_BRAND_APPLICATION_NOTICE_ID:-}"
BRAND_NOTICE_APPLICATION_ID="${COSIGN_STAGING_QA_BRAND_NOTICE_APPLICATION_ID:-}"
case "$BRAND_OPEN_MESSAGE_NOTICE" in
    YES|NO) ;;
    *) printf '%s\n' 'Opening a synthetic Brand message notice requires YES or NO.' >&2; exit 1 ;;
esac
if [ -n "$BRAND_MESSAGE_BODY_HASH" ]; then
    if [ "$BRAND_OPEN_MESSAGE_NOTICE" != YES ]; then
        printf '%s\n' 'The message digest requires the standalone Brand message notice selector.' >&2
        exit 1
    fi
    BRAND_READ_MESSAGE_REOPEN=YES
    unset COSIGN_QA_EMAIL COSIGN_QA_PASSWORD TEST_RUNNER_COSIGN_QA_EMAIL TEST_RUNNER_COSIGN_QA_PASSWORD
    unset XCODE_XCCONFIG_FILE
fi
case "$BRAND_OPEN_SAVED_DEAL" in
    YES) export COSIGN_STAGING_QA_CONTENT_SIZE=accessibility ;;
    NO) ;;
    *) printf '%s\n' 'Opening a saved Brand deal requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_CHECK_TEAM_REFRESH" in
    YES|NO) ;;
    *) printf '%s\n' 'Checking Brand Team refresh requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_CHECK_SUPPORT_TRANSCRIPT" in
    YES|NO) ;;
    *) printf '%s\n' 'Checking a synthetic support transcript requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_REOPEN_SUPPORT_CASE" in
    YES|NO) ;;
    *) printf '%s\n' 'Reopening the saved synthetic support case requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_RANK_CREATOR_DISCOVERY" in
    YES|NO) ;;
    *) printf '%s\n' 'Ranking synthetic Brand Creator Discovery requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_CHECK_VERIFICATION_STATUS" in
    YES|NO) ;;
    *) printf '%s\n' 'Checking synthetic Brand verification status requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_CHECK_BILLING_RECORDS" in
    YES|NO) ;;
    *) printf '%s\n' 'Checking synthetic Brand Billing records requires YES or NO.' >&2; exit 1 ;;
esac
case "$BRAND_NOTIFICATION_SAVE_RESTORE" in
    YES|NO) ;;
    *) printf '%s\n' 'Brand notification save/restore requires an explicit YES or NO.' >&2; exit 1 ;;
esac
if [ "$BRAND_REOPEN_SUPPORT_CASE" = YES ]; then
    for selection in "$BRAND_OPEN_MESSAGE_NOTICE" "$BRAND_OPEN_SAVED_DEAL" "$BRAND_CHECK_TEAM_REFRESH" \
        "$BRAND_CHECK_SUPPORT_TRANSCRIPT" "$BRAND_RANK_CREATOR_DISCOVERY" "$BRAND_CHECK_VERIFICATION_STATUS" \
        "$BRAND_CHECK_BILLING_RECORDS" "$BRAND_NOTIFICATION_SAVE_RESTORE" "$DEAL_PAYMENT_RECORDS" \
        "${COSIGN_STAGING_QA_COMPLETE_BRAND_SETUP:-NO}"; do
        if [ "$selection" != NO ]; then
            printf '%s\n' 'The saved Brand support case requires a standalone Staging run.' >&2
            exit 1
        fi
    done
    if [ -n "$BRAND_APPLICATION_NOTICE_ID$BRAND_NOTICE_APPLICATION_ID$BRAND_MESSAGE_NOTICE_ID$BRAND_MESSAGE_BODY_HASH" ]; then
        printf '%s\n' 'The saved Brand support case run cannot open or mark notifications.' >&2
        exit 1
    fi
    unset COSIGN_QA_EMAIL COSIGN_QA_PASSWORD TEST_RUNNER_COSIGN_QA_EMAIL TEST_RUNNER_COSIGN_QA_PASSWORD
    unset XCODE_XCCONFIG_FILE
fi
if [ "$BRAND_NOTIFICATION_SAVE_RESTORE" = YES ]; then
    for selection in "$BRAND_OPEN_MESSAGE_NOTICE" "$BRAND_OPEN_SAVED_DEAL" "$BRAND_CHECK_TEAM_REFRESH" \
        "$BRAND_CHECK_SUPPORT_TRANSCRIPT" "$BRAND_RANK_CREATOR_DISCOVERY" "$BRAND_CHECK_VERIFICATION_STATUS" \
        "$BRAND_CHECK_BILLING_RECORDS" "$DEAL_PAYMENT_RECORDS" "${COSIGN_STAGING_QA_COMPLETE_BRAND_SETUP:-NO}"; do
        if [ "$selection" != NO ]; then
            printf '%s\n' 'Brand notification save/restore requires a standalone synthetic Staging run.' >&2
            exit 1
        fi
    done
    if [ -n "$BRAND_APPLICATION_NOTICE_ID$BRAND_NOTICE_APPLICATION_ID$BRAND_MESSAGE_NOTICE_ID$BRAND_MESSAGE_BODY_HASH" ]; then
        printf '%s\n' 'Brand notification save/restore must not open or mark any notification.' >&2
        exit 1
    fi
    unset COSIGN_QA_EMAIL COSIGN_QA_PASSWORD TEST_RUNNER_COSIGN_QA_EMAIL TEST_RUNNER_COSIGN_QA_PASSWORD
fi
case "$DEAL_PAYMENT_RECORDS" in
    NO) ;;
    YES)
        if [ "$BRAND_OPEN_SAVED_DEAL" != YES ]; then
            printf '%s\n' 'Deal Payment records require the existing accepted Brand deal route.' >&2
            exit 1
        fi
        ;;
    *) printf '%s\n' 'COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS must be YES or NO.' >&2; exit 1 ;;
esac
if [ -n "$DERIVED_DATA_OVERRIDE" ]; then
    case "$DERIVED_DATA_OVERRIDE" in
        /tmp/cosign-brand-staging-derived|/tmp/cosign-tiktok-derived) ;;
        "$HOME"/Library/Developer/Xcode/DerivedData/Cosign-*)
            if [ ! -d "$DERIVED_DATA_OVERRIDE/Build/Products/Preview-iphonesimulator/CosignUITests-Runner.app" ]; then
                printf '%s\n' 'Reusable Xcode DerivedData must already contain the Cosign Preview UI-test runner; no test was run.' >&2
                exit 1
            fi
            ;;
        *)
            printf '%s\n' 'Reusable DerivedData must use an approved temporary or existing Cosign build directory; no test was run.' >&2
            exit 1
            ;;
    esac
fi

python3 "$SCRIPT_DIR/assert-brand-staging-workflow-ui-target.py"

if [ ! -f "$ENV_FILE" ]; then
    printf '%s\n' 'Missing ignored Staging environment file; no test was run.' >&2
    exit 1
fi
if [ -e "$GENERATED_CONFIG" ] || [ -e "$CONFIG_LOCK" ]; then
    printf '%s\n' 'A Staging iOS operation is already using its config; no test was run.' >&2
    exit 1
fi
if [ -e "$BRAND_SCHEME_FILE" ]; then
    printf '%s\n' 'A Brand Staging QA scheme is already present; no test was run.' >&2
    exit 1
fi
if ! mkdir "$CONFIG_LOCK" 2>/dev/null; then
    printf '%s\n' 'Another Staging iOS operation is active; no test was run.' >&2
    exit 1
fi
umask 077
TEMP_ROOT=$(mktemp -d "/tmp/cosign-brand-staging-ui.XXXXXX")
DERIVED_DATA_DIR="$TEMP_ROOT/DerivedData"
if [ -n "$DERIVED_DATA_OVERRIDE" ]; then DERIVED_DATA_DIR="$DERIVED_DATA_OVERRIDE"; fi
TEMP_SIMULATOR_ID=""
mkdir -p "$DERIVED_DATA_DIR"
cleanup() {
    if [ -n "$TEMP_SIMULATOR_ID" ]; then
        xcrun simctl shutdown "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
        xcrun simctl delete "$TEMP_SIMULATOR_ID" >/dev/null 2>&1 || true
    fi
    rm -f "$GENERATED_CONFIG"
    rm -f "$BRAND_SCHEME_FILE"
    rmdir "$USER_SCHEME_DIR" 2>/dev/null || true
    rmdir "$(dirname -- "$USER_SCHEME_DIR")" 2>/dev/null || true
    rmdir "$(dirname -- "$(dirname -- "$USER_SCHEME_DIR")")" 2>/dev/null || true
    rmdir "$CONFIG_LOCK" 2>/dev/null || true
    rm -rf "$TEMP_ROOT"
}
trap cleanup EXIT HUP INT TERM

python3 - "$ENV_FILE" "$GENERATED_CONFIG" "$TEMP_ROOT/qa-credentials.json" "$EXPECTED_PROJECT_REF" "$EXPECTED_SUPABASE_URL" "$BRAND_NOTIFICATION_SAVE_RESTORE" "$BRAND_REOPEN_SUPPORT_CASE" <<'PY'
from pathlib import Path
import json
import os
import re
import sys
from urllib.parse import urlsplit

env_path, config_path, credentials_path, expected_ref, expected_url, notification_save_restore, reopen_support_case = sys.argv[1:]
required = {
    "NEXT_PUBLIC_SUPABASE_URL", "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY",
    "COSIGN_STAGING_QA_EMAIL", "COSIGN_STAGING_QA_PASSWORD",
}
optional = {
    "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION",
    "COSIGN_STAGING_QA_BRAND_WORK_EMAIL",
    "COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE",
    "COSIGN_STAGING_QA_BRAND_PUBLIC_UGC_CAMPAIGN",
    "COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION",
    "COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE",
    "COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT",
    "COSIGN_STAGING_QA_CONTENT_SIZE",
}
allowed = required | optional
values = {}
try:
    for raw_line in Path(env_path).read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        name = name.strip()
        if name not in allowed:
            continue
        value = value.strip()
        if value.startswith(("'", '"')):
            quote = value[0]
            if len(value) < 2 or value[-1] != quote:
                raise ValueError("invalid quoted value")
            value = value[1:-1]
        else:
            value = value.split(" #", 1)[0].strip()
        if name in values:
            raise ValueError("duplicate required value")
        values[name] = value
    email = values["COSIGN_STAGING_QA_EMAIL"]
    password = values["COSIGN_STAGING_QA_PASSWORD"]
    if not required.issubset(values) or not email.endswith("@example.test") or not password:
        raise ValueError("required Staging-only values are missing or invalid")
    for override in (
        "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION",
        "COSIGN_STAGING_QA_BRAND_WORK_EMAIL",
        "COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE",
        "COSIGN_STAGING_QA_BRAND_PUBLIC_UGC_CAMPAIGN",
        "COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION",
        "COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE",
        "COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT",
        "COSIGN_STAGING_QA_CONTENT_SIZE",
    ):
        if override in os.environ:
            values[override] = os.environ[override].strip()
    request_verification = values.get("COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION", "NO").upper()
    if request_verification not in {"YES", "NO"}:
        raise ValueError("verification request must be explicitly YES or NO")
    work_email = values.get("COSIGN_STAGING_QA_BRAND_WORK_EMAIL", "").strip()
    if request_verification == "YES" and not re.fullmatch(
        r"[^\s@]+@join-cosign\.com", work_email, re.IGNORECASE
    ):
        raise ValueError("verification opt-in requires an owner-controlled @join-cosign.com mailbox")
    profile_save_restore = values.get("COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE", "NO").upper()
    if profile_save_restore not in {"YES", "NO"}:
        raise ValueError("Brand profile save/restore must be explicitly YES or NO")
    public_ugc_campaign = values.get("COSIGN_STAGING_QA_BRAND_PUBLIC_UGC_CAMPAIGN", "NO").upper()
    if public_ugc_campaign not in {"YES", "NO"}:
        raise ValueError("public UGC campaign acceptance must be explicitly YES or NO")
    accept_application = values.get("COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION", "NO").upper()
    if accept_application not in {"YES", "NO"}:
        raise ValueError("Brand application acceptance must be explicitly YES or NO")
    send_deal_message = values.get("COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE", "NO").upper()
    if send_deal_message not in {"YES", "NO"}:
        raise ValueError("Brand deal-message acceptance must be explicitly YES or NO")
    review_contract_draft = values.get("COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT", "NO").upper()
    if review_contract_draft not in {"YES", "NO"}:
        raise ValueError("Brand contract-draft review must be explicitly YES or NO")
    if notification_save_restore == "YES" and "YES" in (
        request_verification, profile_save_restore, public_ugc_campaign, accept_application,
        send_deal_message, review_contract_draft,
    ):
        raise SystemExit("Brand notification save/restore cannot be combined with another Staging action.")
    if reopen_support_case == "YES" and "YES" in (
        request_verification, profile_save_restore, public_ugc_campaign, accept_application,
        send_deal_message, review_contract_draft,
    ):
        raise SystemExit("The saved Brand support case cannot be combined with another Staging action.")
    content_size = values.get("COSIGN_STAGING_QA_CONTENT_SIZE", "standard").lower()
    if content_size not in {"standard", "accessibility"}:
        raise ValueError("Brand UI content size must be standard or accessibility")
    url = values["NEXT_PUBLIC_SUPABASE_URL"]
    parsed = urlsplit(url)
    if (url != expected_url or parsed.scheme != "https"
            or parsed.hostname != f"{expected_ref}.supabase.co"
            or parsed.username is not None or parsed.password is not None
            or parsed.port is not None or parsed.path not in ("", "/")
            or parsed.query or parsed.fragment):
        raise ValueError("backend URL is not the approved Staging project")
    key = values["NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY"]
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise ValueError("Staging key is not publishable")
    Path(config_path).write_text(
        "COSIGN_BACKEND_ENVIRONMENT = staging\n"
        "COSIGN_SUPABASE_STAGING_URL_PREFIX = https:/\n"
        "COSIGN_SUPABASE_STAGING_URL_SEPARATOR = /\n"
        "COSIGN_SUPABASE_URL = $(COSIGN_SUPABASE_STAGING_URL_PREFIX)"
        "$(COSIGN_SUPABASE_STAGING_URL_SEPARATOR)"
        f"{expected_ref}.supabase.co\n"
        f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {key}\n"
        "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW = YES\n"
        "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = "
        f"{'YES' if request_verification == 'YES' else 'NO'}\n"
        "COSIGN_SITE_ORIGIN =\n",
        encoding="utf-8",
    )
    credentials_file = Path(credentials_path)
    credentials_file.write_text(json.dumps({
        "email": email,
        "password": password,
        "brandWorkEmail": work_email or None,
        "requestWorkEmailVerification": request_verification == "YES",
        "brandProfileSaveRestore": profile_save_restore == "YES",
        "publishPublicUGCCampaign": public_ugc_campaign == "YES",
        "acceptPublicUGCApplication": accept_application == "YES",
        "sendAcceptedPublicUGCDealMessage": send_deal_message == "YES",
        "reviewAcceptedContractDraft": review_contract_draft == "YES",
        "contentSize": content_size,
    }), encoding="utf-8")
    if credentials_file.stat().st_mode & 0o077:
        raise ValueError("the temporary credential file permissions are too broad")
except Exception:
    print("Could not prepare a Staging-only Brand UI run; check local Staging variables without sharing their values.", file=sys.stderr)
    sys.exit(1)
PY

check_saved_support_case() {
    python3 - "$TEMP_ROOT/qa-credentials.json" "$GENERATED_CONFIG" "$EXPECTED_SUPABASE_URL" \
        "$SUPPORT_CASE_ID" "$TEMP_ROOT/support-case-baseline.json" "$1" <<'PY'
import json
import sys
from pathlib import Path
from urllib.error import HTTPError
from urllib.request import Request, urlopen

credentials_path, config_path, origin, case_id, baseline_path, phase = sys.argv[1:]
baseline = Path(baseline_path)
credentials = json.loads(Path(credentials_path).read_text(encoding="utf-8"))
key_prefix = "COSIGN_SUPABASE_PUBLISHABLE_KEY = "
key = next(line[len(key_prefix):] for line in Path(config_path).read_text().splitlines()
           if line.startswith(key_prefix))

def post(path, body, token=None):
    headers = {"apikey": key, "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = Request(origin + path, data=json.dumps(body).encode(), headers=headers, method="POST")
    with urlopen(request, timeout=15) as response:
        return json.load(response)

try:
    session = post("/auth/v1/token?grant_type=password", {
        "email": credentials["email"], "password": credentials["password"],
    })
    rows = post("/rest/v1/rpc/get_my_support_ticket", {"p_ticket_id": case_id}, session["access_token"])
except HTTPError as error:
    raise SystemExit(f"Exact Brand Support case {phase} failed with HTTP {error.code}.") from None
except (KeyError, OSError, ValueError):
    raise SystemExit(f"Exact Brand Support case {phase} was unavailable.") from None

expected = {
    "ticket_id": case_id,
    "subject": "Cosign Staging QA Brand support transcript",
    "status": "awaiting_support",
    "version": 2,
}
if len(rows) != 1 or any(rows[0].get(key) != value for key, value in expected.items()):
    raise SystemExit(f"Exact Brand Support case {phase} did not match the saved synthetic fixture.")
snapshot = json.dumps(rows[0], sort_keys=True)
if phase == "preflight":
    baseline.write_text(snapshot, encoding="utf-8")
    print("Exact synthetic Brand Support case verified at awaiting_support, version 2.")
elif baseline.read_text(encoding="utf-8") != snapshot:
    raise SystemExit("Exact Brand Support status, version, or timestamps changed during the run.")
else:
    print("Exact synthetic Brand Support case payload and timestamps stayed unchanged.")
PY
}

if [ "$BRAND_REOPEN_SUPPORT_CASE" = YES ]; then
    check_saved_support_case preflight
fi

# Give this run its own per-user scheme so its private credential-file path is
# passed to XCTest without editing the shared QA scheme used by other runs.
mkdir -p "$USER_SCHEME_DIR"
python3 - "$QA_SCHEME" "$BRAND_SCHEME_FILE" "$TEMP_ROOT/qa-credentials.json" "$BRAND_OPEN_MESSAGE_NOTICE" "$BRAND_MESSAGE_NOTICE_ID" "$BRAND_MESSAGE_BODY_HASH" "$BRAND_APPLICATION_NOTICE_ID" "$BRAND_NOTICE_APPLICATION_ID" "$BRAND_CHECK_SUPPORT_TRANSCRIPT" "$BRAND_RANK_CREATOR_DISCOVERY" "$BRAND_CHECK_VERIFICATION_STATUS" "$BRAND_CHECK_BILLING_RECORDS" "$DEAL_PAYMENT_RECORDS" "$BRAND_CHECK_TEAM_REFRESH" "$BRAND_NOTIFICATION_SAVE_RESTORE" "$BRAND_REOPEN_SUPPORT_CASE" "$SUPPORT_CASE_ID" <<'PY'
import json
import re
import sys
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

source_path, destination_path, credentials_path, open_message_notice, notice_id, message_body_hash, application_notice_id, notice_application_id, check_support_transcript, rank_creator_discovery, check_verification_status, check_billing_records, deal_payment_records, check_team_refresh, notification_save_restore, reopen_support_case, support_case_id = sys.argv[1:]
if open_message_notice == "YES":
    try:
        parsed_notice = uuid.UUID(notice_id)
    except ValueError:
        raise SystemExit("The synthetic message-notice check needs an exact notification ID.") from None
    if str(parsed_notice) != notice_id.lower():
        raise SystemExit("The synthetic message-notice ID must be a canonical UUID.")
    if message_body_hash and not re.fullmatch(r"[a-fA-F0-9]{64}", message_body_hash):
        raise SystemExit("The exact message check needs a SHA-256 digest when supplied.")
if application_notice_id or notice_application_id:
    for identity in (application_notice_id, notice_application_id):
        try:
            if str(uuid.UUID(identity)) != identity.lower():
                raise ValueError
        except ValueError:
            raise SystemExit("The synthetic applicant check needs the exact notification and application UUIDs.") from None
credentials = json.loads(Path(credentials_path).read_text(encoding="utf-8"))
tree = ET.parse(source_path)
root = tree.getroot()
test_action = root.find("TestAction")
if test_action is None:
    raise SystemExit("The QA scheme has no TestAction; no test was run.")
test_action.set("shouldUseLaunchSchemeArgsEnv", "NO")

environment = test_action.find("EnvironmentVariables")
if environment is None:
    environment = ET.SubElement(test_action, "EnvironmentVariables")
else:
    for child in list(environment):
        environment.remove(child)
credential_environment = (("COSIGN_QA_CREDENTIALS_FILE", credentials_path),) if (
    "YES" in (notification_save_restore, reopen_support_case) or message_body_hash
) else (
    ("COSIGN_QA_EMAIL", credentials["email"]), ("COSIGN_QA_PASSWORD", credentials["password"]),
    ("TEST_RUNNER_COSIGN_QA_EMAIL", credentials["email"]), ("TEST_RUNNER_COSIGN_QA_PASSWORD", credentials["password"]),
)
for key, value in (
    *credential_environment,
    ("COSIGN_STAGING_QA_BRAND_NOTIFICATION_SAVE_RESTORE", notification_save_restore),
    ("COSIGN_STAGING_QA_BRAND_WORK_EMAIL", credentials.get("brandWorkEmail") or ""),
    ("COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION",
     "YES" if credentials.get("requestWorkEmailVerification") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_PROFILE_SAVE_RESTORE",
     "YES" if credentials.get("brandProfileSaveRestore") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_PUBLIC_UGC_CAMPAIGN",
     "YES" if credentials.get("publishPublicUGCCampaign") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_ACCEPT_APPLICATION",
     "YES" if credentials.get("acceptPublicUGCApplication") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_SEND_DEAL_MESSAGE",
     "YES" if credentials.get("sendAcceptedPublicUGCDealMessage") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_REVIEW_CONTRACT_DRAFT",
     "YES" if credentials.get("reviewAcceptedContractDraft") else "NO"),
    ("COSIGN_STAGING_QA_BRAND_OPEN_MESSAGE_NOTICE", open_message_notice),
    ("COSIGN_STAGING_QA_BRAND_MESSAGE_NOTICE_ID", notice_id.lower()),
    ("COSIGN_STAGING_QA_BRAND_MESSAGE_BODY_HASH", message_body_hash.lower()),
    ("COSIGN_STAGING_QA_BRAND_APPLICATION_NOTICE_ID", application_notice_id.lower()),
    ("COSIGN_STAGING_QA_BRAND_NOTICE_APPLICATION_ID", notice_application_id.lower()),
    ("COSIGN_STAGING_QA_BRAND_CHECK_SUPPORT_TRANSCRIPT", check_support_transcript),
    ("COSIGN_STAGING_QA_BRAND_REOPEN_SUPPORT_CASE", reopen_support_case),
    ("COSIGN_STAGING_QA_BRAND_SUPPORT_CASE_ID", support_case_id if reopen_support_case == "YES" else ""),
    ("COSIGN_STAGING_QA_BRAND_RANK_CREATOR_DISCOVERY", rank_creator_discovery),
    ("COSIGN_STAGING_QA_BRAND_CHECK_VERIFICATION_STATUS", check_verification_status),
    ("COSIGN_STAGING_QA_BRAND_CHECK_BILLING_RECORDS", check_billing_records),
    ("COSIGN_STAGING_QA_ENABLE_DEAL_PAYMENT_RECORDS", deal_payment_records),
    ("COSIGN_STAGING_QA_BRAND_CHECK_TEAM_REFRESH", check_team_refresh),
    ("COSIGN_STAGING_QA_CONTENT_SIZE", credentials.get("contentSize") or "standard"),
):
    ET.SubElement(environment, "EnvironmentVariable", {
        "key": key,
        "value": value,
        "isEnabled": "YES",
    })

arguments = test_action.find("CommandLineArguments")
if arguments is None:
    arguments = ET.SubElement(test_action, "CommandLineArguments")
else:
    for child in list(arguments):
        arguments.remove(child)
ET.indent(tree, space="   ")
tree.write(destination_path, encoding="UTF-8", xml_declaration=True)
Path(destination_path).chmod(0o600)
PY

RUNTIME_LIST="$TEMP_ROOT/runtimes.json"
xcrun simctl list runtimes --json > "$RUNTIME_LIST"
SIMULATOR_DETAILS=$(python3 - "$RUNTIME_LIST" <<'PY'
import json
import sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
runtimes = sorted(
    [runtime for runtime in data.get("runtimes", [])
     if runtime.get("platform") == "iOS" and runtime.get("isAvailable")],
    key=lambda runtime: tuple(int(part) for part in runtime.get("version", "0").split(".")),
    reverse=True,
)
for runtime in runtimes:
    phones = [phone for phone in runtime.get("supportedDeviceTypes", [])
              if phone.get("productFamily") == "iPhone" and not any(
                  token in phone.get("name", "").lower() for token in ("duo", "fold", "flip"))]
    if phones:
        phone = next((phone for phone in phones if phone.get("name", "").endswith(" Pro")), phones[0])
        print(runtime["identifier"])
        print(phone["identifier"])
        break
else:
    sys.exit("No available conventional iPhone Simulator runtime is installed.")
PY
)
SIMULATOR_RUNTIME=$(printf '%s\n' "$SIMULATOR_DETAILS" | sed -n '1p')
SIMULATOR_TYPE=$(printf '%s\n' "$SIMULATOR_DETAILS" | sed -n '2p')
TEMP_SIMULATOR_ID=$(xcrun simctl create "Cosign Brand Staging QA $$" "$SIMULATOR_TYPE" "$SIMULATOR_RUNTIME")
xcrun simctl boot "$TEMP_SIMULATOR_ID"
xcrun simctl bootstatus "$TEMP_SIMULATOR_ID" -b >/dev/null

RESULT_BUNDLE="$TEMP_ROOT/BrandStagingWorkflow.xcresult"
TEST_LOG="$TEMP_ROOT/brand-staging-workflow.log"
REQUEST_WORK_EMAIL_VERIFICATION=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
from pathlib import Path
data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
print("YES" if data.get("requestWorkEmailVerification") else "NO")
PY
)
BRAND_PROFILE_SAVE_RESTORE=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
from pathlib import Path
data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
print("YES" if data.get("brandProfileSaveRestore") else "NO")
PY
)
PUBLIC_UGC_CAMPAIGN_PUBLISH=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
print("YES" if json.load(open(sys.argv[1], encoding="utf-8")).get("publishPublicUGCCampaign") else "NO")
PY
)
BRAND_ACCEPT_APPLICATION=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
print("YES" if json.load(open(sys.argv[1], encoding="utf-8")).get("acceptPublicUGCApplication") else "NO")
PY
)
BRAND_SEND_DEAL_MESSAGE=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
print("YES" if json.load(open(sys.argv[1], encoding="utf-8")).get("sendAcceptedPublicUGCDealMessage") else "NO")
PY
)
BRAND_REVIEW_CONTRACT_DRAFT=$(python3 - "$TEMP_ROOT/qa-credentials.json" <<'PY'
import json
import sys
print("YES" if json.load(open(sys.argv[1], encoding="utf-8")).get("reviewAcceptedContractDraft") else "NO")
PY
)
COMPLETE_BRAND_SETUP="${COSIGN_STAGING_QA_COMPLETE_BRAND_SETUP:-NO}"
case "$COMPLETE_BRAND_SETUP" in
    YES|NO) ;;
    *)
        printf '%s\n' 'Brand setup completion must be explicitly YES or NO; no test was run.' >&2
        exit 1
        ;;
esac
if [ "$COMPLETE_BRAND_SETUP" = "YES" ] && [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ]; then
    printf '%s\n' 'Setup completion and verification sending are separate Staging actions; no test was run.' >&2
    exit 1
fi
if [ "$COMPLETE_BRAND_SETUP" = "YES" ] && [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ]; then
    printf '%s\n' 'Setup completion and profile-save acceptance are separate Staging actions; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] && [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ]; then
    printf '%s\n' 'Profile-save acceptance and verification sending are separate Staging actions; no test was run.' >&2
    exit 1
fi
if [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] && {
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ];
}; then
    printf '%s\n' 'Public campaign acceptance is a separate Staging action; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] && {
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ];
}; then
    printf '%s\n' 'Application acceptance is a separate Staging action; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] && {
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ];
}; then
    printf '%s\n' 'Accepted-deal messaging is an isolated Staging action; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ] && {
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ];
}; then
    printf '%s\n' 'Contract-draft route acceptance is an isolated read-only Staging action; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] && {
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'Opening a synthetic Brand message notice is an isolated Staging action; no test was run.' >&2
    exit 1
fi
BRAND_CONTRACTS_PREVIEW_BUILD_SETTING=NO
BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=NO
BRAND_INBOX_PREVIEW_BUILD_SETTING=NO
BRAND_CREATOR_BRIEF_RANKING_PREVIEW_BUILD_SETTING=NO
BRAND_BILLING_RECORDS_BUILD_SETTING=NO
if [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ] && {
    [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] ||
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'Opening a saved Brand deal is an isolated read-only Staging action; no test was run.' >&2
    exit 1
fi
if [ "$BRAND_CHECK_TEAM_REFRESH" = "YES" ] && {
    [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ] ||
    [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] ||
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'Brand Team refresh requires a standalone read-only Staging run.' >&2
    exit 1
fi
if [ -n "$BRAND_APPLICATION_NOTICE_ID" ] && {
    [ "$BRAND_CHECK_TEAM_REFRESH" = "YES" ] ||
    [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ] ||
    [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] ||
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'Opening a synthetic applicant alert requires a standalone Staging run.' >&2
    exit 1
fi
SUPPORT_TICKETS_PREVIEW_BUILD_SETTING=NO
if [ "$BRAND_CHECK_SUPPORT_TRANSCRIPT" = "YES" ] && {
    [ -n "$BRAND_APPLICATION_NOTICE_ID" ] ||
    [ "$BRAND_CHECK_TEAM_REFRESH" = "YES" ] ||
    [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ] ||
    [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] ||
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'The synthetic support transcript check requires a standalone Staging run.' >&2
    exit 1
fi
FOCUSED_READ_ONLY_SELECTIONS=0
for selection in "$BRAND_RANK_CREATOR_DISCOVERY" "$BRAND_CHECK_VERIFICATION_STATUS" "$BRAND_CHECK_BILLING_RECORDS"; do
    if [ "$selection" = YES ]; then
        FOCUSED_READ_ONLY_SELECTIONS=$((FOCUSED_READ_ONLY_SELECTIONS + 1))
    fi
done
if [ "$FOCUSED_READ_ONLY_SELECTIONS" -gt 0 ] && {
    [ "$FOCUSED_READ_ONLY_SELECTIONS" -ne 1 ] ||
    [ -n "$BRAND_APPLICATION_NOTICE_ID" ] ||
    [ "$BRAND_CHECK_SUPPORT_TRANSCRIPT" = "YES" ] ||
    [ "$BRAND_CHECK_TEAM_REFRESH" = "YES" ] ||
    [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ] ||
    [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ] ||
    [ "$COMPLETE_BRAND_SETUP" = "YES" ] ||
    [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ] ||
    [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ] ||
    [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ] ||
    [ "$BRAND_ACCEPT_APPLICATION" = "YES" ] ||
    [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ] ||
    [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ];
}; then
    printf '%s\n' 'Creator Discovery ranking and verification status each require a standalone read-only Staging run. Billing records also require a standalone run.' >&2
    exit 1
fi
set --
if [ "$BRAND_NOTIFICATION_SAVE_RESTORE" = "YES" ]; then
    UI_TEST="testBrandCampaignNotificationPreferenceCanSaveAndRestoreOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    set -- COSIGN_ENABLE_NOTIFICATION_PREFERENCES_PREVIEW=YES
elif [ "$BRAND_REOPEN_SUPPORT_CASE" = "YES" ]; then
    UI_TEST="testBrandReopensExistingSupportCaseWithoutSending"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    SUPPORT_TICKETS_PREVIEW_BUILD_SETTING=YES
    set -- COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO
elif [ "$BRAND_CHECK_SUPPORT_TRANSCRIPT" = "YES" ]; then
    UI_TEST="testBrandSupportTranscriptKeepsDraftOnForegroundAndSendsOneReply"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    SUPPORT_TICKETS_PREVIEW_BUILD_SETTING=YES
elif [ -n "$BRAND_APPLICATION_NOTICE_ID" ]; then
    UI_TEST="testBrandApplicantNoticeOpensExactApplicationAndReconcilesUnreadCount"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_CHECK_TEAM_REFRESH" = "YES" ]; then
    UI_TEST="testBrandTeamPreservesUnsentInvitationOnForeground"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
elif [ "$BRAND_OPEN_SAVED_DEAL" = "YES" ]; then
    if [ "$DEAL_PAYMENT_RECORDS" = YES ]; then
        UI_TEST="testBrandReadsUnsignedDealPaymentRecordsOnStaging"
    else
        UI_TEST="testBrandAcceptedApplicantProfileIsReadOnlyAtAccessibilitySize"
    fi
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CONTRACTS_PREVIEW_BUILD_SETTING=YES
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_OPEN_MESSAGE_NOTICE" = "YES" ]; then
    UI_TEST="testBrandOpensExistingMessageNoticeOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    if [ "$BRAND_READ_MESSAGE_REOPEN" = YES ]; then
        set -- COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO COSIGN_ENABLE_IOS_PUSH_REGISTRATION=NO
    fi
elif [ "$COMPLETE_BRAND_SETUP" = "YES" ]; then
    UI_TEST="testCompleteVerifiedBrandSetupOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=YES
elif [ "$REQUEST_WORK_EMAIL_VERIFICATION" = "YES" ]; then
    UI_TEST="testPrepareBrandWorkEmailVerificationOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_PROFILE_SAVE_RESTORE" = "YES" ]; then
    UI_TEST="testBrandProfileSaveAndRestoreIsReversible"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
elif [ "$PUBLIC_UGC_CAMPAIGN_PUBLISH" = "YES" ]; then
    UI_TEST="testBrandPublicUGCWorkflowCampaignOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_ACCEPT_APPLICATION" = "YES" ]; then
    UI_TEST="testBrandAcceptsExistingPublicUGCApplicationOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_SEND_DEAL_MESSAGE" = "YES" ]; then
    UI_TEST="testBrandCanSendAcceptedPublicUGCDealMessageOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
    BRAND_INBOX_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_REVIEW_CONTRACT_DRAFT" = "YES" ]; then
    UI_TEST="testBrandCanReviewAcceptedContractDraftOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CONTRACTS_PREVIEW_BUILD_SETTING=YES
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
    BRAND_INBOX_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_RANK_CREATOR_DISCOVERY" = "YES" ]; then
    UI_TEST="testBrandCreatorDiscoveryRanksPublishedBriefOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING=YES
    BRAND_CREATOR_BRIEF_RANKING_PREVIEW_BUILD_SETTING=YES
elif [ "$BRAND_CHECK_VERIFICATION_STATUS" = "YES" ]; then
    UI_TEST="testBrandProfileShowsBusinessVerificationStatusOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    set -- COSIGN_ENABLE_BRAND_BILLING_PREVIEW=NO
elif [ "$BRAND_CHECK_BILLING_RECORDS" = "YES" ]; then
    UI_TEST="testBrandProfileShowsReadOnlyBillingRecordsOnStaging"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
    BRAND_BILLING_RECORDS_BUILD_SETTING=YES
    set -- COSIGN_ENABLE_BRAND_BILLING_PREVIEW=NO
else
    UI_TEST="testAuthenticatedBrandRoutesAreReadOnly"
    WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING=NO
fi
if xcodebuild test "$@" \
    -collect-test-diagnostics never \
    -project "$REPO_ROOT/ios/Cosign.xcodeproj" \
    -scheme "$BRAND_SCHEME_NAME" \
    -configuration Preview \
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=$WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING" \
    COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW=YES \
    "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS=$BRAND_BILLING_RECORDS_BUILD_SETTING" \
    "COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS=$DEAL_PAYMENT_RECORDS" \
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW=$BRAND_CONTRACTS_PREVIEW_BUILD_SETTING" \
    "COSIGN_ENABLE_BRAND_CAMPAIGNS_PREVIEW=$BRAND_CAMPAIGNS_PREVIEW_BUILD_SETTING" \
    "COSIGN_ENABLE_BRAND_CREATOR_BRIEF_RANKING_PREVIEW=$BRAND_CREATOR_BRIEF_RANKING_PREVIEW_BUILD_SETTING" \
    "COSIGN_ENABLE_BRAND_INBOX_PREVIEW=$BRAND_INBOX_PREVIEW_BUILD_SETTING" \
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW=$SUPPORT_TICKETS_PREVIEW_BUILD_SETTING" \
    -destination "platform=iOS Simulator,id=$TEMP_SIMULATOR_ID" \
    -derivedDataPath "$DERIVED_DATA_DIR" \
    -resultBundlePath "$RESULT_BUNDLE" \
    -parallel-testing-enabled NO \
    "-only-testing:CosignUITests/NativeBrandStagingWorkflowUITests/$UI_TEST" \
    ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- >"$TEST_LOG" 2>&1; then
    TEST_STATUS=0
else
    TEST_STATUS=1
    python3 - "$TEST_LOG" "$TEMP_ROOT/qa-credentials.json" <<'PY'
from pathlib import Path
import json
import re
import sys
log = Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
for value in json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")).values():
    if isinstance(value, str) and value:
        log = log.replace(value, "[REDACTED]")
matches = [line for line in log.splitlines()
           if re.search(r"(error:|failed|Testing failed|BUILD FAILED|TEST FAILED)", line, re.I)]
print("\n".join(matches[-40:]) if matches else "The Staging Brand UI tour failed; inspect the local Xcode result details.")
PY
fi

if [ "$BRAND_NOTIFICATION_SAVE_RESTORE" = YES ] || [ "$BRAND_REOPEN_SUPPORT_CASE" = YES ] || \
   [ "$BRAND_READ_MESSAGE_REOPEN" = YES ]; then
    EVIDENCE_DIR="$TEMP_ROOT/evidence"
    mkdir -p "$EVIDENCE_DIR"
else
    mkdir -p "$REPO_ROOT/ui/evidence"
    EVIDENCE_DIR=$(mktemp -d "$REPO_ROOT/ui/evidence/ios-brand-staging-workflow.XXXXXX")
fi
if [ -d "$RESULT_BUNDLE" ]; then
    xcrun xcresulttool export attachments \
        --path "$RESULT_BUNDLE" \
        --output-path "$EVIDENCE_DIR" >/dev/null
    python3 - "$EVIDENCE_DIR" <<'PY'
import json
from pathlib import Path
import shutil
import sys

evidence_dir = Path(sys.argv[1])
manifest_path = evidence_dir / "manifest.json"
# Keep compact visual evidence only. XCTest emits a debug text snapshot for
# every wait/retry, which can create dozens of redundant files per run.
allowed = {".png", ".jpg", ".jpeg"}
retained_names = set()

def retain_supported_attachments(value):
    if isinstance(value, list):
        for item in value:
            retain_supported_attachments(item)
        return
    if not isinstance(value, dict):
        return
    attachments = value.get("attachments")
    if isinstance(attachments, list):
        filtered = []
        for attachment in attachments:
            name = attachment.get("exportedFileName") if isinstance(attachment, dict) else None
            if isinstance(name, str) and Path(name).suffix.lower() in allowed and (evidence_dir / name).is_file():
                filtered.append(attachment)
                retained_names.add(name)
        value["attachments"] = filtered
    for key, child in value.items():
        if key != "attachments":
            retain_supported_attachments(child)

if manifest_path.exists():
    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        manifest = []
    retain_supported_attachments(manifest)
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")

for path in evidence_dir.iterdir():
    if path == manifest_path or path.name in retained_names:
        continue
    if path.is_dir():
        shutil.rmtree(path)
    else:
        path.unlink()
PY
fi
if [ "$BRAND_NOTIFICATION_SAVE_RESTORE" = YES ]; then
    printf '%s\n' 'Brand notification preference captures are temporary and will be removed at cleanup.'
elif [ "$BRAND_REOPEN_SUPPORT_CASE" = YES ]; then
    printf '%s\n' 'Brand Support case captures are temporary and will be removed at cleanup.'
    check_saved_support_case readback
elif [ "$BRAND_READ_MESSAGE_REOPEN" = YES ]; then
    printf '%s\n' 'Brand private-message captures are temporary and will be removed at cleanup.'
else
    printf 'Exported Brand route screenshots to %s\n' "$EVIDENCE_DIR"
fi
if [ "$TEST_STATUS" -ne 0 ] || [ ! -d "$RESULT_BUNDLE" ]; then exit 1; fi

SUMMARY="$TEMP_ROOT/brand-staging-summary.json"
xcrun xcresulttool get test-results summary --path "$RESULT_BUNDLE" > "$SUMMARY"
TEST_DETAILS="$TEMP_ROOT/brand-staging-tests.json"
xcrun xcresulttool get test-results tests --path "$RESULT_BUNDLE" > "$TEST_DETAILS"
python3 - "$SUMMARY" "$TEST_DETAILS" "$RESULT_BUNDLE" "$TEMP_ROOT" "$UI_TEST" "$EVIDENCE_DIR" "$BRAND_READ_MESSAGE_REOPEN" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

summary = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
test_details = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
result_bundle = sys.argv[3]
temp_root = Path(sys.argv[4])
ui_test = sys.argv[5]
evidence_dir = Path(sys.argv[6])
read_message_reopen = sys.argv[7] == "YES"
passed = summary.get("passedTests", 0)
failed = summary.get("failedTests", 0)
skipped = summary.get("skippedTests", 0)
print(f"Brand Staging UI acceptance ({ui_test}): {passed} passed, {skipped} safely skipped, {failed} failed.")
if ui_test == "testBrandCampaignNotificationPreferenceCanSaveAndRestoreOnStaging" and (passed, skipped, failed) != (1, 0, 0):
    raise SystemExit("Expected the isolated Brand notification save/restore test to pass without skips.")
if ui_test == "testBrandReopensExistingSupportCaseWithoutSending" and (passed, skipped, failed) != (1, 0, 0):
    raise SystemExit("Expected the isolated Brand Support case reopen test to pass without skips.")
if read_message_reopen and (ui_test != "testBrandOpensExistingMessageNoticeOnStaging"
                            or (passed, skipped, failed) != (1, 0, 0)):
    raise SystemExit("Expected the exact already-read Brand message test to pass without skips.")
if skipped:
    test_ids = []

    def find_test_id(node):
        if not isinstance(node, dict):
            return
        name = str(node.get("name", ""))
        identifier = str(node.get("nodeIdentifier", ""))
        if ui_test in name + identifier and identifier and identifier not in test_ids:
            test_ids.append(identifier)
        for child in node.get("children", []):
            find_test_id(child)

    for node in test_details.get("testNodes", []):
        find_test_id(node)

    prerequisites = []
    if test_ids:
        activities_path = temp_root / "brand-staging-activities.json"
        with activities_path.open("w", encoding="utf-8") as output:
            subprocess.run([
                "xcrun", "xcresulttool", "get", "test-results", "activities",
                "--path", result_bundle, "--test-id", test_ids[0],
            ], check=True, stdout=output)
        activities = json.loads(activities_path.read_text(encoding="utf-8"))

        def visit_activities(value):
            if isinstance(value, dict):
                title = value.get("title")
                for prefix in ("Brand route prerequisite: ", "Brand setup prerequisite: "):
                    if isinstance(title, str) and title.startswith(prefix):
                        reason = title[len(prefix):].strip()
                        if reason and reason not in prerequisites:
                            prerequisites.append(reason)
                for child in value.values():
                    visit_activities(child)
            elif isinstance(value, list):
                for child in value:
                    visit_activities(child)

        visit_activities(activities)
    if prerequisites:
        print("Brand Staging prerequisite:")
        print("  " + prerequisites[0].replace("\n", " "))
    else:
        print(f"XCTest safely skipped {ui_test}; captured evidence: {evidence_dir}")
if failed != 0 or passed + skipped != 1:
    raise SystemExit(f"Expected exactly one Brand Staging UI test to pass or stop safely; observed {passed} passed, {skipped} skipped, {failed} failed.")
PY

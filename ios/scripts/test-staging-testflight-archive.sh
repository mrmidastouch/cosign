#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
python3 - "$repo_root" <<'PY'
import io
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from contextlib import redirect_stderr
from pathlib import Path
from unittest.mock import patch

root = Path(sys.argv[1])
script = (root / "ios/scripts/archive-staging-testflight-local.sh").read_text()
archive_script = root / "ios/scripts/archive-staging-testflight-local.sh"
spec = (root / "ios/project.yml").read_text()
scheme_path = root / "ios/Cosign.xcodeproj/xcshareddata/xcschemes/Cosign Staging QA.xcscheme"
scheme = ET.parse(scheme_path).getroot()
ci = (root / ".github/workflows/ci.yml").read_text()
push_policy = (root / "ios/Cosign/Sources/NativePushRegistrationPolicy.swift").read_text()
progression_service = (root / "ios/Cosign/Sources/CreatorProgressionService.swift").read_text()
role_desk = (root / "ios/Cosign/Sources/RoleDeskViews.swift").read_text()
quest_list = (root / "ios/Cosign/Sources/CreatorQuestListView.swift").read_text()

assert 'Cosign Staging QA:' in spec and 'archive:\n      config: Preview' in spec, \
    "The Staging QA scheme must archive with Preview, which includes the staged backend config and app icon."
assert "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN: YES" in spec, \
    "Normal app builds should keep the Creator login check-in feature explicitly enabled."
assert 'COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN: "$(COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN)"' in spec, \
    "The project must embed the build setting in the app Info.plist."
archive_action = scheme.find("ArchiveAction")
assert archive_action is not None and archive_action.get("buildConfiguration") == "Preview", \
    "The shared Staging QA scheme must archive Preview rather than Production Release."
assert 'env_file="$repo_root/web/.env.development.local"' in script, \
    "The archive may read only the guarded Staging dotenv file."
for forbidden in ("web/.env.local", "Supabase.local.xcconfig"):
    assert forbidden not in script, f"The archive must never read {forbidden}."
assert "expected_project_ref=uezrfdruqotvwzlzglqi" in script, \
    "The archive must pin the exact approved Staging project."
assert "approved_custom_staging_host=auth-staging.join-cosign.com" in script, \
    "The archive must allow only the planned Staging custom host."
assert "approved_hosts = {default_host, custom_host}" in script, \
    "The archive parser must constrain URLs to the exact approved host set."
parser_match = re.search(
    r'python3 - "\$env_file" "\$generated_config" "\$expected_project_ref" '
    r'"\$expected_supabase_url" "\$approved_custom_staging_host" '
    r'"\$expected_supabase_url_file" "\$apple_revocation_capture" "\$test_payment_workflow" <<\'PY\'\n(.*?)\nPY\n',
    script,
    re.DOTALL,
)
assert parser_match, "Could not find the Staging archive config parser"
parser = parser_match.group(1)
project_ref = "uezrfdruqotvwzlzglqi"
default_url = f"https://{project_ref}.supabase.co"
custom_host = "auth-staging.join-cosign.com"
apple_capture_opt_in = "COSIGN_STAGING_QA_ENABLE_APPLE_REVOCATION_CAPTURE"
apple_capture_setting = "COSIGN_ENABLE_APPLE_REVOCATION_CAPTURE"
apple_capture_host_error = "Apple revocation capture requires the default Cosign Staging Supabase URL."
test_payment_opt_in = "COSIGN_STAGING_QA_ENABLE_TEST_PAYMENT_WORKFLOW"
test_payment_host_error = "Test payment workflow requires the default Cosign Staging Supabase URL."


def render_parser(url: str, apple_capture: str = "NO", expected_rejection=None,
                  test_payment_workflow: str = "NO") -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix="cosign-staging-archive-config-test-") as temp:
        env_file = Path(temp) / "qa.env"
        config_file = Path(temp) / "Supabase.staging.local.xcconfig"
        accepted_url_file = Path(temp) / "approved-supabase-url"
        env_file.write_text(
            f"NEXT_PUBLIC_SUPABASE_URL={url}\n"
            "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n",
            encoding="utf-8",
        )
        result = subprocess.run(
            [sys.executable, "-c", parser, str(env_file), str(config_file), project_ref,
             default_url, custom_host, str(accepted_url_file), apple_capture, test_payment_workflow],
            capture_output=True,
            text=True,
            check=False,
            preexec_fn=lambda: os.umask(0o077),
        )
        if expected_rejection:
            assert result.returncode == 2 and expected_rejection in result.stderr
            assert not config_file.exists() and not accepted_url_file.exists()
        if result.returncode == 0:
            assert accepted_url_file.read_text(encoding="utf-8").strip() == url, \
                "The archive parser must hand off only its validated URL."
            config = config_file.read_text(encoding="utf-8")
            for setting in (
                "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO",
                "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO",
                "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO",
                "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO",
                "COSIGN_TIKTOK_CONNECTION_ENABLED = NO",
                "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = NO",
            ):
                assert setting in config, f"The Staging archive must keep {setting} off."
            return True, config
        return False, ""


ok, default_config = render_parser(default_url)
assert ok and f"{project_ref}.supabase.co" in default_config, \
    "The archive parser must accept the exact default Staging host."
custom_url = f"https://{custom_host}"
ok, custom_config = render_parser(custom_url)
assert ok and f"{custom_host}\n" in custom_config, \
    "The archive parser must accept the exact planned Staging custom host."
opted_in, _ = render_parser(default_url, apple_capture="YES")
assert opted_in, "Apple revocation capture may use the exact default Staging host."
render_parser(custom_url, apple_capture="YES", expected_rejection=apple_capture_host_error)
opted_in, _ = render_parser(default_url, test_payment_workflow="YES")
assert opted_in, "The Test payment workflow may use the exact default Staging host."
render_parser(custom_url, test_payment_workflow="YES", expected_rejection=test_payment_host_error)
for rejected_url in (
    "https://auth.join-cosign.com",
    "https://other.join-cosign.com",
    "https://production.supabase.co",
):
    ok, _ = render_parser(rejected_url)
    assert not ok, f"The archive parser must reject unapproved backend {rejected_url}."
    ok, _ = render_parser(rejected_url, apple_capture="YES")
    assert not ok, f"Apple revocation capture must still reject unapproved backend {rejected_url}."
    ok, _ = render_parser(rejected_url, test_payment_workflow="YES")
    assert not ok, f"The Test payment workflow must reject unapproved backend {rejected_url}."
assert "-scheme 'Cosign Staging QA'" in script and "-configuration Preview" in script, \
    "Both Xcode actions must use the Staging QA Preview configuration."
assert "COSIGN_BACKEND_ENVIRONMENT=staging" in script, \
    "The exported app must use the Staging environment."
assert '"ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"' in script, \
    "The app target must resolve AppIcon from its target-specific Preview configuration."
assert "ASSETCATALOG_COMPILER_APPICON_NAME=AppIcon" not in script, \
    "The app icon override must not leak into Swift package asset catalogs."
assert "COSIGN_APNS_ENVIRONMENT=production" in script and "expectedAPNsEnvironment" in push_policy, \
    "The archive must use distribution-compatible APNs entitlements."
assert "backendEnvironment == \"production\"" in push_policy, \
    "A Staging app with a production APNs entitlement must fail closed before token registration."
assert "destination</key>\n\t<string>export</string>" in script, \
    "Xcode export must stay local."
assert "<string>app-store-connect</string>" in script and "-exportArchive" in script, \
    "The local IPA must use App Store Connect distribution signing."
assert "altool" not in script and "notarytool" not in script and "Transporter" not in script, \
    "The archive path must not invoke an uploader."
email_settings = (
    "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW",
    "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW",
    "COSIGN_ENABLE_EMAIL_SIGNUP",
    "COSIGN_ENABLE_EMAIL_RECOVERY",
)
brand_work_email_settings = (
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW",
    "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION",
)
live_action_settings = (
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
    "COSIGN_ENABLE_IOS_DEAL_COMPLETION",
)
test_payment_settings = (
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW",
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW",
    "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW",
    "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW",
    "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW",
)
other_disabled_settings = (
    "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED",
    "COSIGN_TIKTOK_CONNECTION_ENABLED",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED",
)
account_data_setting = "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW"
push_setting = "COSIGN_ENABLE_IOS_PUSH_REGISTRATION"
partner_setting = "COSIGN_ENABLE_PARTNER_WORKSPACE"
staff_setting = "COSIGN_ENABLE_STAFF_WORKSPACE_SWITCH"
partner_opt_in = "COSIGN_STAGING_QA_ENABLE_PARTNER_SUMMARIES"
partner_default = re.search(rf'^([a-z_]+)=\$\{{{partner_opt_in}-NO\}}$', script, re.MULTILINE)
assert partner_default, "Signed Staging QA must default Partner summaries off."
partner_variable = partner_default.group(1)
for setting in (*email_settings, *brand_work_email_settings, *other_disabled_settings,
                "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN", push_setting):
    assert f'"{setting}=NO"' in script or f'"{setting}"' in script, \
        f"The Staging export must explicitly keep {setting} off."
    assert f'"{setting}"' in script, \
        f"The archived bundle validator must check {setting}."
assert "CFBundleIconName" in script and "embedded.mobileprovision" in script, \
    "The exported IPA must be checked for its icon and signed profile."
assert "Authority=Apple Distribution:" in script and '"aps-environment"' in script, \
    "The exported app must carry a distribution signature and APNs entitlement."
assert '"ProvisionsAllDevices"' in script, \
    "Enterprise provisioning profiles must be rejected explicitly."
assert "test-staging-testflight-archive.sh" in ci, \
    "The focused Staging archive guard must run in manual iOS CI."
assert "build_number=${COSIGN_IOS_BUILD_NUMBER-1}" in script
assert 'f"CURRENT_PROJECT_VERSION={build_number}"' in script
assert 'CURRENT_PROJECT_VERSION="$build_number"' in script
assert '"CFBundleVersion": sys.argv[3]' in script
assert 'expected_partner_workspace, expected_apple_revocation_capture,' in script
assert 'info.get("CFBundleVersion") != expected_build_number' in script
assert 'for key in ("CFBundleShortVersionString", "CFBundleVersion")' in script
assert "COSIGN_IOS_BUILD_NUMBER must be one to three dot-separated integers." in script
assert '"COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN=NO"' in script
assert '"COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN": "NO"' in script
assert 'if info.get("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN") != "NO"' in script
assert 'account_data=${COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA-NO}' in script
assert f'f"{account_data_setting}={{account_data}}"' in script
assert f'{account_data_setting}="$account_data"' in script
assert f'"{account_data_setting}": sys.argv[5]' in script
assert f'{push_setting}=NO' in script
assert f'{account_data_setting}: "$({account_data_setting})"' in spec
assert f'{push_setting}: "$({push_setting})"' in spec
assert f'{partner_setting}: "$({partner_setting})"' in spec
assert f'{staff_setting}: "$({staff_setting})"' in spec
assert f'f"{partner_setting}={{{partner_variable}}}"' in script
assert f'{partner_setting}="${partner_variable}"' in script
assert f'{staff_setting}=NO' in script
for setting in (*brand_work_email_settings, *live_action_settings):
    assert f'{setting}=NO \\' in script, f'The archive invocation must explicitly turn off {setting}.'
    assert f'{setting}: "$({setting})"' in spec, f'The app must embed {setting}.'
assert f'"{partner_setting}": sys.argv[6]' in script
assert 'verify_export(Path(sys.argv[1]), *sys.argv[2:10])' in script

assert f'test_payment_workflow=${{{test_payment_opt_in}-NO}}' in script
for setting in test_payment_settings:
    assert f'f"{setting}={{test_payment_workflow}}"' in script, \
        f"The resolved Xcode settings must receive the requested mode for {setting}."
    assert f'{setting}="$test_payment_workflow" \\' in script, \
        f"The archive invocation must receive the requested mode for {setting}."
    assert f'{setting}: "$({setting})"' in spec, f"The app must embed {setting}."

assert f'apple_revocation_capture=${{{apple_capture_opt_in}-NO}}' in script
assert f'f"{apple_capture_setting}={{apple_revocation_capture}}"' in script
assert f'{apple_capture_setting}="$apple_revocation_capture"' in script
assert f'"{apple_capture_setting}": sys.argv[7]' in script
assert f'{apple_capture_setting}: "$({apple_capture_setting})"' in spec
app_plist = plistlib.loads((root / "ios/Cosign/Info.plist").read_bytes())
assert app_plist[apple_capture_setting] == f"$({apple_capture_setting})"
for setting in (*test_payment_settings, *live_action_settings):
    assert app_plist[setting] == f"$({setting})", f"The archived app Info.plist must embed {setting}."
for configuration in ("Preview", "Release"):
    config = (root / f"ios/Cosign/Config/{configuration}.xcconfig").read_text()
    assert f"{apple_capture_setting} = NO" in config
host_policy = (root / "ios/Cosign/Sources/SupabaseBackendHostPolicy.swift").read_text()
assert f'stagingProjectHost = "{project_ref}.supabase.co"' in host_policy

assert 'payment_records=${COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS-NO}' in script
payment_records_settings = ("COSIGN_ENABLE_IOS_DEAL_PAYMENT_RECORDS", "COSIGN_ENABLE_IOS_BRAND_BILLING_RECORDS")
for setting in payment_records_settings:
    assert f'f"{setting}={{payment_records}}"' in script
    assert f'{setting}="$payment_records"' in script
    assert f'"{setting}": sys.argv[4]' in script

# The shared service gate must run before auth, timezone setup, or the check-in RPC.
assert 'Bundle.main.object(forInfoDictionaryKey: "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN") as? String == "YES"' \
    in progression_service
check_in_start = progression_service.index("static func checkIn(\n")
check_in_rpc = progression_service.index("private static func checkIn(accessToken:")
check_in_body = progression_service[check_in_start:check_in_rpc]
assert check_in_body.index("guard allowsLoginCheckIn else { return nil }") < \
       check_in_body.index("let client = try CosignBackend.client") < \
       check_in_body.index("resolveTimeZone(") < \
       check_in_body.index("Task { try await checkIn(accessToken: accessToken)"), \
    "The off gate must return before session access, time-zone RPC, and check-in RPC."

reward_start = role_desk.index("private func claimCreatorLoginRewardInBackground()")
reward_end = role_desk.index("struct CosignNavigationGlyph", reward_start)
reward_body = role_desk[reward_start:reward_end]
assert reward_body.index("CreatorProgressionService.checkIn(") < \
       reward_body.index("await refreshCreatorWidgetSnapshot(ownerID: ownerID)"), \
    "The independent widget snapshot refresh must still follow the optional check-in result."
widget_refresh_start = role_desk.index("private func refreshCreatorWidgetSnapshot(ownerID: UUID)")
widget_refresh_end = role_desk.index("/// Claims the server-checked login reward", widget_refresh_start)
widget_refresh_body = role_desk[widget_refresh_start:widget_refresh_end]
assert "CreatorProgressionService.load(expectedOwnerID: ownerID)" in widget_refresh_body
assert "CreatorProgressionService.allowsLoginCheckIn" in quest_list
assert "if CreatorProgressionService.allowsLoginCheckIn {" in quest_list, \
    "Quests must hide the login streak controls when the archived flag is off."

# Invalid requested build numbers and flags must fail before output/config/archive setup.
for variable, malformed_values in (
    ("COSIGN_IOS_BUILD_NUMBER", ("", "1.", ".1", "1..2", "1.2.3.4", "1a")),
    ("COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS", ("", "yes", "enabled")),
    ("COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA", ("", "yes", "enabled", "true", "1")),
    (partner_opt_in, ("", "yes", "enabled", "true", "1")),
    (apple_capture_opt_in, ("", "yes", "enabled", "true", "1")),
    (test_payment_opt_in, ("", "yes", "enabled", "true", "1")),
):
    with tempfile.TemporaryDirectory(prefix="cosign-staging-archive-preflight-") as temp:
        isolated_root = Path(temp)
        isolated_scripts = isolated_root / "ios/scripts"
        isolated_scripts.mkdir(parents=True)
        isolated_script = isolated_scripts / "archive-staging-testflight-local.sh"
        shutil.copyfile(archive_script, isolated_script)
        output = isolated_root / "archive-output"
        env = os.environ.copy()
        env.update({
            "COSIGN_IOS_BUILD_NUMBER": "6",
            "COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS": "NO",
            "COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA": "NO",
            partner_opt_in: "NO",
            apple_capture_opt_in: "NO",
            test_payment_opt_in: "NO",
            "COSIGN_IOS_BUILD_ID": "archive-preflight",
            "COSIGN_IOS_OUTPUT_DIR": str(output),
        })
        for malformed in malformed_values:
            preflight = subprocess.run(
                ["sh", str(isolated_script)], capture_output=True, text=True,
                check=False, env={**env, variable: malformed},
            )
            assert preflight.returncode == 2 and variable in preflight.stderr, (
                f"Malformed {variable}={malformed!r} should fail preflight: {preflight.stderr}"
            )
            assert not output.exists(), "Invalid preflight input must not create archive output."
            config = isolated_root / "ios/Cosign/Config/Supabase.staging.local.xcconfig"
            assert not config.exists() and not config.with_suffix(".xcconfig.lock").exists(), \
                "Invalid preflight input must fail before taking the Staging config lock."

with tempfile.TemporaryDirectory(prefix="cosign-staging-custom-host-preflight-") as temp:
    isolated_root = Path(temp)
    isolated_script = isolated_root / "ios/scripts/archive-staging-testflight-local.sh"
    isolated_script.parent.mkdir(parents=True)
    shutil.copyfile(archive_script, isolated_script)
    config = isolated_root / "ios/Cosign/Config/Supabase.staging.local.xcconfig"
    config.parent.mkdir(parents=True)
    dotenv = isolated_root / "web/.env.development.local"
    dotenv.parent.mkdir()
    dotenv.write_text(
        f"NEXT_PUBLIC_SUPABASE_URL={custom_url}\n"
        "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n",
        encoding="utf-8",
    )
    xcode_arguments = isolated_root / "xcode-arguments"
    fake_xcode = isolated_root / "xcodebuild"
    fake_xcode.write_text(
        '#!/bin/sh\nprintf "%s\\n" "$@" > "$COSIGN_TEST_XCODE_ARGUMENTS"\nexit 1\n',
        encoding="utf-8",
    )
    fake_xcode.chmod(0o700)
    output = isolated_root / "archive-output"
    env = {
        **os.environ,
        "COSIGN_IOS_BUILD_ID": "custom-host-fixture",
        "COSIGN_IOS_BUILD_NUMBER": "6",
        "COSIGN_IOS_OUTPUT_DIR": str(output),
        "COSIGN_TEST_XCODE_ARGUMENTS": str(xcode_arguments),
        "COSIGN_STAGING_QA_ENABLE_PAYMENT_RECORDS": "NO",
        "COSIGN_STAGING_QA_ENABLE_ACCOUNT_DATA": "NO",
        partner_opt_in: "NO",
        "PATH": f"{isolated_root}{os.pathsep}{os.environ.get('PATH', os.defpath)}",
    }
    env.pop(apple_capture_opt_in, None)
    env.pop(test_payment_opt_in, None)
    default_run = subprocess.run(["sh", str(isolated_script)], env=env, capture_output=True, text=True)
    assert default_run.returncode == 1 and "Could not resolve the Staging QA Xcode settings." in default_run.stderr
    arguments = xcode_arguments.read_text(encoding="utf-8").splitlines()
    assert "-showBuildSettings" in arguments and f"{apple_capture_setting}=NO" in arguments
    assert all(f"{name}=NO" in arguments for name in test_payment_settings)
    xcode_arguments.unlink()

    custom_opt_in = subprocess.run(["sh", str(isolated_script)], capture_output=True, text=True,
                                   env={**env, apple_capture_opt_in: "YES"})
    assert custom_opt_in.returncode == 2 and apple_capture_host_error in custom_opt_in.stderr
    assert not xcode_arguments.exists(), "The custom host with Apple capture must fail before any Xcode action."
    assert not output.exists() and not config.exists() and not config.with_suffix(".xcconfig.lock").exists()
    test_payment_custom = subprocess.run(["sh", str(isolated_script)], capture_output=True, text=True,
                                        env={**env, test_payment_opt_in: "YES"})
    assert test_payment_custom.returncode == 2 and test_payment_host_error in test_payment_custom.stderr
    assert not xcode_arguments.exists(), "The custom host with Test payments must fail before any Xcode action."
    assert not output.exists() and not config.exists() and not config.with_suffix(".xcconfig.lock").exists()

    dotenv.write_text(
        f"NEXT_PUBLIC_SUPABASE_URL={default_url}\n"
        "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n",
        encoding="utf-8",
    )
    test_payment_default_host = subprocess.run(["sh", str(isolated_script)], capture_output=True, text=True,
                                              env={**env, test_payment_opt_in: "YES"})
    assert test_payment_default_host.returncode == 1 and \
        "Could not resolve the Staging QA Xcode settings." in test_payment_default_host.stderr
    arguments = xcode_arguments.read_text(encoding="utf-8").splitlines()
    assert "-showBuildSettings" in arguments
    assert all(f"{name}=YES" in arguments for name in test_payment_settings)
    assert all(f"{name}=NO" in arguments for name in (
        *live_action_settings, *email_settings, *brand_work_email_settings,
        push_setting, "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN",
    ))
    assert not output.exists() and not config.exists() and not config.with_suffix(".xcconfig.lock").exists()


def archive_validator(invocation):
    start = script.index(invocation)
    header, code = script[start:].split("\n", 1)
    assert header.endswith(' "$test_payment_workflow" <<\'PY\''), \
        "Each validation step must receive the same requested Test payment workflow mode."
    return code.split("\nPY\n", 1)[0]


resolved_validator = archive_validator('python3 - "$repo_root/ios/Cosign.xcodeproj" "$expected_supabase_url"')
archived_validator = archive_validator('python3 - "$archive_app/Info.plist" "$expected_supabase_url"')
verifier_code = archive_validator('python3 - "$expanded_ipa/Payload/Cosign.app"')
verifier = {"__name__": "test_fixture"}
exec(compile(verifier_code, "archive-staging-export-verifier", "exec"), verifier)

team = "TESTTEAM00"
app_id = "com.join-cosign.ios"
widget_id = "com.join-cosign.ios.widget"
group = "group.com.join-cosign.shared"
version = {"CFBundleShortVersionString": "1.0", "CFBundleVersion": "6"}

with tempfile.TemporaryDirectory(prefix="cosign-staging-export-fixture-") as temp:
    app = Path(temp) / "Cosign.app"
    widget = app / "PlugIns" / "CosignWidgetExtension.appex"
    widget.mkdir(parents=True)
    app_info = {
        **version, "CFBundleIdentifier": app_id, "CFBundleIconName": "AppIcon",
        "COSIGN_BACKEND_ENVIRONMENT": "staging", "COSIGN_SUPABASE_URL": default_url,
        "COSIGN_APNS_ENVIRONMENT": "production",
        "COSIGN_ENABLE_IOS_WORKSPACES": "NO",
        "COSIGN_ENABLE_APPLE_AUTH_PREVIEW": "YES",
        "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW": "YES",
        "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN": "NO",
        "COSIGN_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_stagingfixture",
        account_data_setting: "NO",
        push_setting: "NO",
        partner_setting: "NO",
        apple_capture_setting: "NO",
        staff_setting: "NO",
        **dict.fromkeys(payment_records_settings, "NO"),
        **dict.fromkeys(email_settings, "NO"),
        **dict.fromkeys(brand_work_email_settings, "NO"),
        **dict.fromkeys(live_action_settings, "NO"),
        **dict.fromkeys(test_payment_settings, "NO"),
        **dict.fromkeys(other_disabled_settings, "NO"),
        "CFBundleURLTypes": [{"CFBundleURLSchemes": [app_id]}],
    }
    app_info_path = app / "Info.plist"

    def write_app_info():
        app_info_path.write_bytes(plistlib.dumps(app_info))

    def run_validator(code, args, rejected_setting):
        errors = io.StringIO()
        status = 0
        with patch("sys.argv", ["-", *args]), redirect_stderr(errors):
            try:
                exec(compile(code, "staging-fixture-validator", "exec"), {})
            except SystemExit as exit_error:
                status = exit_error.code
        if rejected_setting:
            assert status == 1 and rejected_setting in errors.getvalue(), errors.getvalue()
        else:
            assert status == 0, errors.getvalue()

    def validate_settings_and_archive(requested_account_data, rejected_setting=None, requested_partner="NO",
                                      requested_apple_capture="NO", requested_test_payment="NO"):
        write_app_info()
        settings = {name: value for name, value in app_info.items() if name.startswith("COSIGN_")}
        settings.update({
            "PRODUCT_BUNDLE_IDENTIFIER": app_id,
            "DEVELOPMENT_TEAM": team,
            "CURRENT_PROJECT_VERSION": version["CFBundleVersion"],
            "CODE_SIGN_STYLE": "Automatic",
            "CODE_SIGNING_ALLOWED": "YES",
            "CODE_SIGN_IDENTITY": "Apple Development",
            "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
        })
        xcode_output = "Build settings for action build and target Cosign:\n" + "\n".join(
            f"    {key} = {value}" for key, value in settings.items()
        )

        def fake_settings(command, **_kwargs):
            assert command[0] == "xcodebuild" and "-showBuildSettings" in command
            assert f"{account_data_setting}={requested_account_data}" in command
            assert f"{partner_setting}={requested_partner}" in command
            assert f"{apple_capture_setting}={requested_apple_capture}" in command
            assert all(f"{name}=NO" in command for name in (
                push_setting, staff_setting, *email_settings, *brand_work_email_settings,
                *live_action_settings, "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN",
            ))
            assert all(f"{name}={requested_test_payment}" in command for name in test_payment_settings)
            return subprocess.CompletedProcess(command, 0, xcode_output, "")

        with patch("subprocess.run", side_effect=fake_settings):
            run_validator(resolved_validator, ["Synthetic.xcodeproj", default_url, team,
                version["CFBundleVersion"], "NO", requested_account_data, requested_partner,
                requested_apple_capture, requested_test_payment], rejected_setting)
        run_validator(archived_validator, [str(app_info_path), default_url,
            version["CFBundleVersion"], "NO", requested_account_data, requested_partner,
            requested_apple_capture, requested_test_payment], rejected_setting)

    validate_settings_and_archive("NO")
    validate_settings_and_archive("YES", account_data_setting)
    app_info[account_data_setting] = "YES"
    validate_settings_and_archive("YES")
    validate_settings_and_archive("NO", account_data_setting)
    for disabled_setting in (push_setting, staff_setting, *email_settings,
                             *brand_work_email_settings, *live_action_settings):
        app_info[disabled_setting] = "YES"
        validate_settings_and_archive("YES", disabled_setting)
        app_info[disabled_setting] = "NO"
    for disabled_setting in (*brand_work_email_settings, *live_action_settings):
        app_info.pop(disabled_setting)
        validate_settings_and_archive("YES", disabled_setting)
        app_info[disabled_setting] = "NO"
    validate_settings_and_archive("YES", partner_setting, requested_partner="YES")
    app_info[partner_setting] = "YES"
    validate_settings_and_archive("YES", requested_partner="YES")
    validate_settings_and_archive("YES", partner_setting)
    app_info.pop(partner_setting)
    validate_settings_and_archive("YES", partner_setting)
    app_info[partner_setting] = "NO"
    app_info.pop(staff_setting)
    validate_settings_and_archive("YES", staff_setting)
    app_info[staff_setting] = "NO"
    app_info[account_data_setting] = "NO"
    validate_settings_and_archive("NO", apple_capture_setting, requested_apple_capture="YES")
    app_info[apple_capture_setting] = "YES"
    validate_settings_and_archive("NO", requested_apple_capture="YES")
    validate_settings_and_archive("NO", apple_capture_setting)
    app_info[account_data_setting] = "YES"
    validate_settings_and_archive("YES", requested_apple_capture="YES")
    app_info[apple_capture_setting] = True
    validate_settings_and_archive("YES", apple_capture_setting, requested_apple_capture="YES")
    app_info.pop(apple_capture_setting)
    validate_settings_and_archive("YES", apple_capture_setting)
    app_info[apple_capture_setting] = "NO"
    app_info[account_data_setting] = "NO"
    for mode, wrong_mode in (("NO", "YES"), ("YES", "NO")):
        app_info.update(dict.fromkeys(test_payment_settings, mode))
        validate_settings_and_archive("NO", requested_test_payment=mode)
        for checked_setting in test_payment_settings:
            for invalid in (wrong_mode, True):
                app_info[checked_setting] = invalid
                validate_settings_and_archive("NO", checked_setting, requested_test_payment=mode)
            app_info.pop(checked_setting)
            validate_settings_and_archive("NO", checked_setting, requested_test_payment=mode)
            app_info[checked_setting] = mode
    for disabled_setting in (
        *live_action_settings, *email_settings, *brand_work_email_settings,
        "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN", push_setting,
    ):
        app_info[disabled_setting] = "YES"
        validate_settings_and_archive("NO", disabled_setting, requested_test_payment="YES")
        app_info[disabled_setting] = "NO"
    app_info["COSIGN_SUPABASE_URL"] = custom_url
    validate_settings_and_archive("NO", "COSIGN_SUPABASE_URL", requested_test_payment="YES")
    app_info["COSIGN_SUPABASE_URL"] = default_url
    app_info.update(dict.fromkeys(test_payment_settings, "NO"))
    write_app_info()
    widget_info = {**version, "CFBundleIdentifier": widget_id}
    (widget / "Info.plist").write_bytes(plistlib.dumps(widget_info))
    widget_signed_group = [group]
    widget_profile_identifier = f"{team}.{widget_id}"
    widget_devices = False
    app_profile_domains = ["applinks:join-cosign.com"]
    app_signed_domains = ["applinks:join-cosign.com"]
    app_profile_apple_auth = ["Default"]
    app_signed_apple_auth = ["Default"]
    strict_exit = 0
    calls = []

    def fake_tool(command, **_kwargs):
        calls.append(command)
        if command[1] == "--verify":
            return subprocess.CompletedProcess(command, strict_exit, b"", b"")
        target = str(command[-1])
        bundle_id = widget_id if ".appex" in target else app_id
        if command[1] == "-dv":
            return subprocess.CompletedProcess(command, 0, "", f"TeamIdentifier={team}\nAuthority=Apple Distribution: fixture\n")
        entitlements = {
            "application-identifier": f"{team}.{bundle_id}", "get-task-allow": False,
            "com.apple.security.application-groups": [group],
        }
        if bundle_id == app_id:
            entitlements["aps-environment"] = "production"
        if command[0] == "security":
            if bundle_id == app_id:
                entitlements["com.apple.developer.applesignin"] = app_profile_apple_auth
                entitlements["com.apple.developer.associated-domains"] = app_profile_domains
            if bundle_id == widget_id:
                entitlements["application-identifier"] = widget_profile_identifier
            profile = {"TeamIdentifier": [team], "Entitlements": entitlements}
            if bundle_id == widget_id and widget_devices:
                profile["ProvisionedDevices"] = ["fixture-device"]
            return subprocess.CompletedProcess(command, 0, plistlib.dumps(profile), b"")
        if bundle_id == widget_id:
            entitlements["com.apple.security.application-groups"] = widget_signed_group
        else:
            entitlements["com.apple.developer.applesignin"] = app_signed_apple_auth
            entitlements["com.apple.developer.associated-domains"] = app_signed_domains
        return subprocess.CompletedProcess(command, 0, plistlib.dumps(entitlements), b"")

    def verify(expected_build_number="6", expected_payment_records="NO", expected_account_data="NO",
               expected_partner_workspace="NO", expected_apple_revocation_capture="NO",
               expected_test_payment_workflow="NO", expected_url=default_url):
        verifier["verify_export"](app, team, expected_url, expected_build_number,
            expected_payment_records, expected_account_data, expected_partner_workspace,
            expected_apple_revocation_capture, expected_test_payment_workflow)

    def rejects(message, **expectations):
        try:
            verify(**expectations)
        except ValueError as error:
            assert message.casefold() in str(error).casefold(), str(error)
        else:
            raise AssertionError(f"Invalid export accepted: {message}")

    with patch("subprocess.run", side_effect=fake_tool):
        verify()
        verifier["verify_export"](app, team, default_url, "6", "NO", "NO", "NO", "NO")
        assert ["codesign", "--verify", "--deep", "--strict", str(app)] in calls
        assert ["security", "cms", "-D", "-i", str(widget / "embedded.mobileprovision")] in calls
        rejects("selected Apple revocation capture setting", expected_apple_revocation_capture="YES")
        app_info[apple_capture_setting] = "YES"
        write_app_info()
        verify(expected_apple_revocation_capture="YES")
        rejects("selected Apple revocation capture setting")
        app_info[account_data_setting] = "YES"
        write_app_info()
        verify(expected_account_data="YES", expected_apple_revocation_capture="YES")
        app_info[account_data_setting] = "NO"
        for invalid in (True, "true", "1"):
            app_info[apple_capture_setting] = invalid
            write_app_info()
            rejects("selected Apple revocation capture setting", expected_apple_revocation_capture="YES")
        app_info.pop(apple_capture_setting)
        write_app_info()
        rejects("selected Apple revocation capture setting")
        app_info[apple_capture_setting] = "NO"
        write_app_info()
        rejects("selected Account and data setting", expected_account_data="YES")
        app_info[account_data_setting] = "YES"
        write_app_info()
        verify(expected_account_data="YES")
        rejects("selected Account and data setting")
        for disabled_setting, message in (
            (push_setting, "push registration off"),
            *((name, name) for name in email_settings),
            *((name, name) for name in live_action_settings),
            *((name, "The exported Staging QA app must keep Brand work email delivery off.")
              for name in brand_work_email_settings),
        ):
            for enabled in ("YES", True, "true", "1"):
                app_info[disabled_setting] = enabled
                write_app_info()
                rejects(message, expected_account_data="YES")
            app_info[disabled_setting] = "NO"
        for disabled_setting in live_action_settings:
            app_info.pop(disabled_setting)
            write_app_info()
            rejects(disabled_setting, expected_account_data="YES")
            app_info[disabled_setting] = "NO"
        for disabled_setting in brand_work_email_settings:
            app_info.pop(disabled_setting)
            write_app_info()
            rejects("The exported Staging QA app must keep Brand work email delivery off.", expected_account_data="YES")
            app_info[disabled_setting] = "NO"
        app_info.pop(push_setting)
        write_app_info()
        rejects("push registration off", expected_account_data="YES")
        app_info[push_setting] = "NO"
        app_info[account_data_setting] = True
        write_app_info()
        rejects("selected Account and data setting", expected_account_data="YES")
        app_info.pop(account_data_setting)
        write_app_info()
        rejects("selected Account and data setting")
        app_info[account_data_setting] = "NO"
        write_app_info()
        rejects("Partner", expected_partner_workspace="YES")
        app_info[partner_setting] = "YES"
        write_app_info()
        verify(expected_partner_workspace="YES")
        rejects("Partner")
        for invalid in (True, "true", "1"):
            app_info[partner_setting] = invalid
            write_app_info()
            rejects("Partner", expected_partner_workspace="YES")
        app_info.pop(partner_setting)
        write_app_info()
        rejects("Partner")
        app_info[partner_setting] = "NO"
        for invalid in ("YES", True, "true", "1"):
            app_info[staff_setting] = invalid
            write_app_info()
            rejects("Staff")
        app_info.pop(staff_setting)
        write_app_info()
        rejects("Staff")
        app_info[staff_setting] = "NO"
        write_app_info()
        rejects("requested build", expected_build_number="7")
        rejects("read-only payment records settings", expected_payment_records="YES")
        for flag in payment_records_settings:
            app_info[flag] = "YES"
            write_app_info()
            rejects("read-only payment records settings")
        verify(expected_payment_records="YES")
        app_info.update(dict.fromkeys(payment_records_settings, "NO"))
        write_app_info()
        for mode, wrong_mode in (("NO", "YES"), ("YES", "NO")):
            app_info.update(dict.fromkeys(test_payment_settings, mode))
            write_app_info()
            verify(expected_test_payment_workflow=mode)
            for setting in test_payment_settings:
                for invalid in (wrong_mode, True, "true", "1"):
                    app_info[setting] = invalid
                    write_app_info()
                    rejects(setting, expected_test_payment_workflow=mode)
                app_info.pop(setting)
                write_app_info()
                rejects(setting, expected_test_payment_workflow=mode)
                app_info[setting] = mode
        for disabled_setting, message in (
            *((name, name) for name in (*live_action_settings, *email_settings)),
            *((name, "Brand work email delivery off") for name in brand_work_email_settings),
            (push_setting, "push registration off"),
            ("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN", "Creator login check-ins off"),
        ):
            app_info[disabled_setting] = "YES"
            write_app_info()
            rejects(message, expected_test_payment_workflow="YES")
            app_info[disabled_setting] = "NO"
        app_info["COSIGN_SUPABASE_URL"] = custom_url
        write_app_info()
        rejects("validated Staging QA app", expected_test_payment_workflow="YES")
        rejects(test_payment_host_error, expected_test_payment_workflow="YES", expected_url=custom_url)
        app_info.update(dict.fromkeys(test_payment_settings, "NO"))
        write_app_info()
        verify(expected_url=custom_url)
        app_info["COSIGN_SUPABASE_URL"] = default_url
        write_app_info()
        app_info.pop("COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN")
        write_app_info()
        rejects("Creator login check-ins off")
        app_info["COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN"] = "YES"
        write_app_info()
        rejects("Creator login check-ins off")
        app_info["COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN"] = "NO"
        write_app_info()
        app_info.pop("CFBundleURLTypes")
        write_app_info()
        rejects("register its Google sign-in callback scheme once")
        app_info["CFBundleURLTypes"] = [{"CFBundleURLSchemes": [app_id, app_id]}]
        write_app_info()
        rejects("register its Google sign-in callback scheme once")
        app_info["CFBundleURLTypes"] = [{"CFBundleURLSchemes": [app_id]}]
        app_info["COSIGN_ENABLE_IOS_WORKSPACES"] = "YES"
        write_app_info()
        rejects("Staging-only Apple and Google sign-in settings")
        app_info["COSIGN_ENABLE_IOS_WORKSPACES"] = "NO"
        app_info["COSIGN_ENABLE_APPLE_AUTH_PREVIEW"] = "NO"
        write_app_info()
        rejects("Staging-only Apple and Google sign-in settings")
        app_info["COSIGN_ENABLE_APPLE_AUTH_PREVIEW"] = "YES"
        app_info["COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"] = "NO"
        write_app_info()
        rejects("Staging-only Apple and Google sign-in settings")
        app_info["COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"] = "YES"
        write_app_info()
        app_signed_apple_auth = []
        rejects("missing its Sign in with Apple entitlement")
        app_signed_apple_auth = ["Default"]
        app_profile_apple_auth = []
        rejects("missing its Sign in with Apple entitlement")
        app_profile_apple_auth = ["Default"]
        app_signed_domains = ["applinks:other.example"]
        rejects("canonical Associated Domains entitlement")
        app_signed_domains = ["applinks:join-cosign.com"]
        app_profile_domains = []
        rejects("canonical Associated Domains entitlement")
        app_profile_domains = ["applinks:other.example"]
        rejects("canonical Associated Domains entitlement")
        app_profile_domains = ["applinks:join-cosign.com"]
        verify()  # Exact Associated Domains capability in the profile.
        app_profile_domains = ["*"]
        verify()  # Wildcard App Store profile capability also covers the exact signed host.
        app_profile_domains = "*"
        verify()
        app_profile_domains = ["applinks:join-cosign.com"]
        (widget / "Info.plist").write_bytes(plistlib.dumps({**widget_info, "CFBundleVersion": "7"}))
        rejects("widget identifier or version")
        (widget / "Info.plist").write_bytes(plistlib.dumps(widget_info))
        widget_profile_identifier = f"{team}.wrong.widget"
        rejects("matching App Store profile")
        widget_profile_identifier = f"{team}.{widget_id}"
        widget_devices = True
        rejects("matching App Store profile")
        widget_devices = False
        widget_signed_group = []
        rejects("mismatched signing entitlements or app group")
        widget_signed_group = [group]
        strict_exit = 1
        rejects("failed strict signature verification")

print("Staging TestFlight archive policy checks passed for the opt-in Test payment workflow, Apple revocation capture, Partner, and Account and data. Live payments, production completion, Staff, push, and email stayed off.")
PY

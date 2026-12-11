#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
python3 - "$repo_root/ios/scripts/build-staging-qa.sh" <<'PY'
from pathlib import Path
import os
import plistlib
import re
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text()
auth_ui_runner = Path(sys.argv[1]).with_name("test-staging-auth-ui.sh").read_text()
build_commands = re.findall(
    r'(?m)^\s*(?:COSIGN_QA_CREDENTIALS_FILE="[^"]+"\s+)?xcodebuild\b',
    auth_ui_runner,
)
assert build_commands and auth_ui_runner.count(
    'COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW="$STRIPE_CONNECT_PREVIEW"'
) == len(build_commands), \
    "Every Staging UI-test build/test command must pass the route-scoped Stripe Test Connect flag to Xcode."
cached_bundle_validator = auth_ui_runner.split("validate_staging_bundle_flags() {", 1)[1].split("\n}", 1)[0]
assert '"COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW"' in cached_bundle_validator and \
       'actual != expected' in cached_bundle_validator and \
       "refusing to launch this route" in cached_bundle_validator, \
       "Cached Staging UI-test apps must match the route-scoped Stripe flag before authenticated routes run."
assert "email signup/recovery are enabled for controlled QA" in source, \
    "Staging QA build output must describe the enabled non-production email flows."
assert 'INSTALL_ONLY=${COSIGN_STAGING_QA_INSTALL_ONLY:-NO}' in source and \
       'if [ "$INSTALL_ONLY" = YES ]; then' in source and \
       source.index('if [ "$INSTALL_ONLY" = YES ]; then') < source.index('xcrun simctl terminate'), \
    "Install-only Staging QA must exit after install and before launching the app."
assert 'BUILD_ONLY=${COSIGN_STAGING_QA_BUILD_ONLY:-NO}' in source and \
       "BUILD_DESTINATION='generic/platform=iOS Simulator'" in source and \
       source.index('if [ "$BUILD_ONLY" = YES ]; then') < source.index('xcrun simctl install'), \
    "Build-only Staging QA must use a generic simulator destination and skip Simulator install/launch."
invalid_install_only_env = os.environ.copy()
invalid_install_only_env["COSIGN_STAGING_QA_INSTALL_ONLY"] = "TRUE"
invalid_install_only = subprocess.run(
    ["sh", str(sys.argv[1])], capture_output=True, text=True,
    check=False, env=invalid_install_only_env,
)
assert invalid_install_only.returncode != 0 and \
       "COSIGN_STAGING_QA_INSTALL_ONLY must be YES or NO" in invalid_install_only.stderr, \
    "Malformed install-only values must fail before creating a build config or contacting Simulator."
invalid_build_only_env = os.environ.copy()
invalid_build_only_env["COSIGN_STAGING_QA_BUILD_ONLY"] = "TRUE"
invalid_build_only = subprocess.run(
    ["sh", str(sys.argv[1])], capture_output=True, text=True,
    check=False, env=invalid_build_only_env,
)
assert invalid_build_only.returncode != 0 and \
       "COSIGN_STAGING_QA_BUILD_ONLY must be YES or NO" in invalid_build_only.stderr, \
    "Malformed build-only values must fail before creating a build config or contacting Simulator."
start = source.index("names = {")
end = source.index("\n}\ntry:", start)
checked_settings = set(re.findall(r'"(COSIGN_[A-Z0-9_]+)"', source[start:end]))

required_auth_settings = {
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
missing = sorted(required_auth_settings - checked_settings)
assert not missing, f"Staging QA build validator is missing auth settings: {', '.join(missing)}"

required_provider_settings = {
    "COSIGN_TIKTOK_CLIENT_KEY",
    "COSIGN_TIKTOK_CONNECTION_ENABLED",
    "COSIGN_TIKTOK_VIDEO_LIST_ENABLED",
    "COSIGN_INSTAGRAM_APP_ID",
    "COSIGN_INSTAGRAM_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_CONNECTION_ENABLED",
    "COSIGN_YOUTUBE_PERFORMANCE_ENABLED",
    "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED",
}
missing = sorted(required_provider_settings - checked_settings)
assert not missing, f"Staging QA build validator is missing provider settings: {', '.join(missing)}"
assert "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW" in checked_settings, \
    "Staging QA build validator must verify the support-ticket preview flag."
assert "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW" in checked_settings, \
    "Staging QA must verify the completion dispute preview flag."
assert "COSIGN_ENABLE_PARTNER_WORKSPACE" in checked_settings, \
    "Staging QA must verify the Partner workspace preview flag."
for setting in (
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_INTENT_PREVIEW",
    "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW",
):
    assert setting in checked_settings, \
        f"Staging QA build validator must verify {setting}."

live_provider_settings = (
    "COSIGN_ENABLE_STRIPE_LIVE_CONNECT",
    "COSIGN_ENABLE_STRIPE_LIVE_CHECKOUT",
    "COSIGN_ENABLE_CREATOR_WALLET_LIVE_WITHDRAWALS",
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_LIVE",
)
resolved_command = source[source.index('result = subprocess.run('):source.index('resolved = {')]
compile_command = source[source.index('Building Cosign QA for the Staging'):source.index('APP_PATH=')]
forced_off_settings = (*live_provider_settings, "COSIGN_ENABLE_CREATOR_LOGIN_CHECK_IN")
for setting in forced_off_settings:
    assert setting in checked_settings, f"Staging QA must verify the resolved {setting}."
    assert f'"{setting}=NO"' in resolved_command and f'    {setting}=NO' in compile_command, \
        f"Both Xcode invocations must turn off {setting}."

sandbox_settings = {
    "COSIGN_ENABLE_BRAND_BUSINESS_VERIFICATION_PREVIEW": "COSIGN_STAGING_QA_ENABLE_PERSONA_SANDBOX",
    "COSIGN_ENABLE_CREATOR_WALLET_WITHDRAWAL_PREVIEW": "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS",
}
for setting, opt_in in sandbox_settings.items():
    assert setting in checked_settings
    assert f"{setting}={{os.environ.get('{opt_in}', 'NO')}}" in resolved_command
    assert f'"{setting}=${{{opt_in}:-NO}}"' in compile_command

for setting in ("COSIGN_ENABLE_APPLE_AUTH_PREVIEW", "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW"):
    assert f'single.get("{setting}") != "YES"' in source, \
        f"Staging QA build validator must require {setting}."

parser_match = re.search(
    r'python3 - "\$ENV_FILE" "\$GENERATED_CONFIG" "\$EXPECTED_PROJECT_REF" '
    r'"\$EXPECTED_SUPABASE_URL" "\$APPROVED_CUSTOM_STAGING_HOST" '
    r'"\$EXPECTED_SUPABASE_URL_FILE" <<\'PY\'\n(.*?)\nPY\n',
    source,
    re.DOTALL,
)
assert parser_match, "Could not find the Staging QA config parser"
parser = parser_match.group(1)
project_ref = "uezrfdruqotvwzlzglqi"
project_url = f"https://{project_ref}.supabase.co"
custom_host = "auth-staging.join-cosign.com"
base_env = (
    f"NEXT_PUBLIC_SUPABASE_URL={project_url}\n"
    "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n"
)

bundle_validator_match = re.search(
    r'python3 - "\$APP_PATH/Info\.plist" "\$EXPECTED_SUPABASE_URL" "\$GENERATED_CONFIG" <<\'PY\'\n(.*?)\nPY\n',
    source,
    re.DOTALL,
)
assert bundle_validator_match, "Could not find the built-bundle configuration validator"
bundle_validator = bundle_validator_match.group(1)
assert 'info.get("COSIGN_INSTAGRAM_CONNECTION_ENABLED") != expected_instagram_connection' in bundle_validator, \
    "The built app must retain the explicitly selected Instagram connection flag."
assert 'info.get("InstagramAppID") != expected_instagram_app_id' in bundle_validator, \
    "The built app must retain the expected Instagram App ID."
assert 'info.get("InstagramConfigID") != expected_instagram_config_id' in bundle_validator, \
    "The built app must retain the expected Instagram config ID."

with tempfile.TemporaryDirectory(prefix="cosign-staging-instagram-bundle-test-") as temp:
    temp_dir = Path(temp)
    info_path = temp_dir / "Info.plist"
    config_path = temp_dir / "Supabase.staging.local.xcconfig"
    config_path.write_text(
        "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO\n"
        "COSIGN_INSTAGRAM_APP_ID = UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID\n"
        "COSIGN_INSTAGRAM_CONFIG_ID = UNCONFIGURED-COSIGN-INSTAGRAM-CONFIG-ID\n"
        "COSIGN_TIKTOK_CONNECTION_ENABLED = NO\n"
        "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = NO\n"
        "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO\n"
        "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO\n"
        "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO\n",
        encoding="utf-8",
    )
    info = {
        "COSIGN_BACKEND_ENVIRONMENT": "staging",
        "COSIGN_SUPABASE_URL": project_url,
        "COSIGN_SUPABASE_PUBLISHABLE_KEY": "sb_publishable_stagingfixture",
        "InstagramAppID": "UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID",
        "InstagramConfigID": "UNCONFIGURED-COSIGN-INSTAGRAM-CONFIG-ID",
        "COSIGN_INSTAGRAM_CONNECTION_ENABLED": "NO",
        "COSIGN_TIKTOK_CONNECTION_ENABLED": "NO",
        "COSIGN_TIKTOK_VIDEO_LIST_ENABLED": "NO",
        "COSIGN_YOUTUBE_CONNECTION_ENABLED": "NO",
        "COSIGN_YOUTUBE_PERFORMANCE_ENABLED": "NO",
        "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED": "NO",
        "COSIGN_ENABLE_ACCOUNT_LIFECYCLE_PREVIEW": "YES",
        "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW": "NO",
        "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW": "NO",
        "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW": "NO",
        "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW": "NO",
        "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW": "NO",
        "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW": "NO",
        "COSIGN_ENABLE_PARTNER_WORKSPACE": "NO",
        "COSIGN_SITE_ORIGIN": "",
        "COSIGN_ENABLE_ONBOARDING_PREVIEW": "YES",
        "COSIGN_ENABLE_EMAIL_AUTH_PREVIEW": "YES",
        "COSIGN_ENABLE_EMAIL_SIGNUP_PREVIEW": "YES",
        "COSIGN_ENABLE_EMAIL_RECOVERY_PREVIEW": "YES",
        "COSIGN_ENABLE_EMAIL_SIGNUP": "NO",
        "COSIGN_ENABLE_EMAIL_RECOVERY": "NO",
        "COSIGN_ENABLE_APPLE_AUTH": "NO",
        "COSIGN_ENABLE_GOOGLE_AUTH": "NO",
        "COSIGN_ENABLE_GOOGLE_AUTH_PREVIEW": "YES",
        "COSIGN_ENABLE_APPLE_AUTH_PREVIEW": "YES",
    }
    info.update(dict.fromkeys((*forced_off_settings, *sandbox_settings), "NO"))

    def run_bundle_validator(completion_disputes="NO", partner_workspace="NO", stripe_connect="NO", **sandbox_opt_ins):
        with info_path.open("wb") as output:
            plistlib.dump(info, output)
        runner_env = os.environ.copy()
        runner_env.update({
            "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT": stripe_connect,
            "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION": "NO",
            "COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS": "NO",
            "COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW": "NO",
            "COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES": completion_disputes,
            "COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE": partner_workspace,
        })
        runner_env.update(dict.fromkeys(sandbox_settings.values(), "NO"))
        runner_env.update(sandbox_opt_ins)
        return subprocess.run(
            [sys.executable, "-c", bundle_validator, str(info_path), project_url, str(config_path)],
            capture_output=True,
            text=True,
            check=False,
            env=runner_env,
        )

    assert run_bundle_validator().returncode == 0, \
        "A built bundle should pass when the Instagram connection is explicitly off."
    for setting in forced_off_settings:
        info[setting] = "YES"
        mismatch = run_bundle_validator()
        assert mismatch.returncode != 0 and setting in mismatch.stderr
        del info[setting]
        missing = run_bundle_validator()
        assert missing.returncode != 0 and setting in missing.stderr
        info[setting] = "NO"
    for setting, opt_in in sandbox_settings.items():
        info[setting] = "YES"
        mismatch = run_bundle_validator()
        assert mismatch.returncode != 0 and setting in mismatch.stderr
        connect = "YES" if opt_in == "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS" else "NO"
        info["COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW"] = connect
        assert run_bundle_validator(stripe_connect=connect, **{opt_in: "YES"}).returncode == 0
        del info[setting]
        missing = run_bundle_validator(stripe_connect=connect, **{opt_in: "YES"})
        assert missing.returncode != 0 and setting in missing.stderr
        info[setting] = "NO"
        info["COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW"] = "NO"
    info["COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW"] = "YES"
    mismatch = run_bundle_validator()
    assert mismatch.returncode != 0 and "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW" in mismatch.stderr
    assert run_bundle_validator(completion_disputes="YES").returncode == 0
    info["COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW"] = "NO"
    info["COSIGN_ENABLE_PARTNER_WORKSPACE"] = "YES"
    mismatch = run_bundle_validator()
    assert mismatch.returncode != 0 and "COSIGN_ENABLE_PARTNER_WORKSPACE" in mismatch.stderr
    assert run_bundle_validator(partner_workspace="YES").returncode == 0
    info["COSIGN_ENABLE_PARTNER_WORKSPACE"] = "NO"
    info["COSIGN_INSTAGRAM_CONNECTION_ENABLED"] = "YES"
    mismatch = run_bundle_validator()
    assert mismatch.returncode != 0 and "COSIGN_INSTAGRAM_CONNECTION_ENABLED" in mismatch.stderr, \
        "The built-bundle validator must reject an Instagram flag mismatch."
    info["COSIGN_INSTAGRAM_CONNECTION_ENABLED"] = "NO"
    info["InstagramAppID"] = "123456789012345"
    mismatch = run_bundle_validator()
    assert mismatch.returncode != 0 and "COSIGN_INSTAGRAM_APP_ID" in mismatch.stderr, \
        "The built-bundle validator must reject an Instagram App ID mismatch."
    config_text = config_path.read_text(encoding="utf-8")
    config_text = config_text.replace(
        "COSIGN_INSTAGRAM_APP_ID = UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID",
        "COSIGN_INSTAGRAM_APP_ID = 123456789012345",
    ).replace(
        "COSIGN_INSTAGRAM_CONFIG_ID = UNCONFIGURED-COSIGN-INSTAGRAM-CONFIG-ID",
        "COSIGN_INSTAGRAM_CONFIG_ID = 123456789012345",
    )
    config_path.write_text(config_text, encoding="utf-8")
    info["InstagramAppID"] = "123456789012345"
    info["InstagramConfigID"] = "123456789012345"
    assert run_bundle_validator().returncode == 0, \
        "A built bundle should pass when both Instagram IDs match."
    info["InstagramConfigID"] = "123456789012346"
    mismatch = run_bundle_validator()
    assert mismatch.returncode != 0 and "COSIGN_INSTAGRAM_CONFIG_ID" in mismatch.stderr, \
        "The built-bundle validator must reject an Instagram config ID mismatch."


def render(
    env_text: str,
    stripe_connect: str = "NO",
    support_tickets: str = "NO",
    stripe_test_collection: str = "NO",
    deal_workflow: str = "NO",
    completion_disputes: str = "NO",
    partner_workspace: str = "NO",
    tiktok_video_list: str | None = None,
    instagram_connection: str | None = None,
    **sandbox_opt_ins: str,
) -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix="cosign-staging-qa-config-test-") as temp:
        env_file = Path(temp) / "qa.env"
        config_file = Path(temp) / "Supabase.staging.local.xcconfig"
        accepted_url_file = Path(temp) / "approved-supabase-url"
        if tiktok_video_list is not None:
            env_text += f"COSIGN_STAGING_QA_ENABLE_TIKTOK_VIDEO_LIST={tiktok_video_list}\n"
        env_file.write_text(env_text, encoding="utf-8")
        runner_env = os.environ.copy()
        runner_env["COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_CONNECT"] = stripe_connect
        runner_env["COSIGN_STAGING_QA_ENABLE_SUPPORT_TICKETS"] = support_tickets
        runner_env["COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION"] = stripe_test_collection
        runner_env["COSIGN_STAGING_QA_ENABLE_DEAL_WORKFLOW"] = deal_workflow
        runner_env["COSIGN_STAGING_QA_ENABLE_COMPLETION_DISPUTES"] = completion_disputes
        runner_env["COSIGN_STAGING_QA_ENABLE_PARTNER_WORKSPACE"] = partner_workspace
        runner_env.update(dict.fromkeys(sandbox_settings.values(), "NO"))
        runner_env.update(sandbox_opt_ins)
        if instagram_connection is not None:
            runner_env["COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION"] = instagram_connection
        result = subprocess.run(
            ["python3", "-c", parser, str(env_file), str(config_file), project_ref,
             project_url, custom_host, str(accepted_url_file)],
            capture_output=True,
            text=True,
            check=False,
            env=runner_env,
            preexec_fn=lambda: os.umask(0o077),
        )
        if result.returncode == 0:
            expected_url = next(
                line.split("=", 1)[1].strip()
                for line in env_text.splitlines()
                if line.startswith("NEXT_PUBLIC_SUPABASE_URL=")
            )
            assert accepted_url_file.read_text(encoding="utf-8").strip() == expected_url, \
                "The accepted Staging URL must match the validated environment value."
        return result.returncode == 0, config_file.read_text() if config_file.exists() else ""


ok, config = render(base_env)
assert ok, "Staging QA config should be accepted without provider opt-ins"
assert "COSIGN_TIKTOK_CONNECTION_ENABLED = NO" in config
assert "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = NO" in config
assert "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO" in config
assert "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO" in config
assert "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO" in config
assert "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO" in config
assert "COSIGN_TIKTOK_CLIENT_KEY = UNCONFIGURED-COSIGN-TIKTOK-CLIENT-KEY" in config
assert "COSIGN_INSTAGRAM_APP_ID = UNCONFIGURED-COSIGN-INSTAGRAM-APP-ID" in config
assert "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = NO" in config
assert "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = NO" in config
assert "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW = NO" in config
assert "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW = NO" in config
assert "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW = NO" in config
assert "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW = NO" in config
assert "COSIGN_ENABLE_PARTNER_WORKSPACE = NO" in config
for setting, opt_in in sandbox_settings.items():
    assert f"{setting} = NO" in config
    connect = "YES" if opt_in == "COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS" else "NO"
    ok, enabled_config = render(base_env, stripe_connect=connect, **{opt_in: "YES"})
    assert ok and f"{setting} = YES" in enabled_config
    assert all(f"{other} = NO" in enabled_config for other in sandbox_settings if other != setting)
    assert not render(base_env, stripe_connect=connect, **{opt_in: "TRUE"})[0]
assert not render(base_env, COSIGN_STAGING_QA_ENABLE_STRIPE_TEST_WITHDRAWALS="YES")[0]

instagram_env = base_env + (
    "COSIGN_STAGING_QA_INSTAGRAM_APP_ID=123456789012345\n"
    "COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID=1565031412066328\n"
)
ok, config = render(instagram_env, instagram_connection="YES")
assert ok and "COSIGN_INSTAGRAM_CONNECTION_ENABLED = YES" in config, \
    "One-command Instagram opt-in should use the validated public IDs without editing the env file."
assert "COSIGN_INSTAGRAM_APP_ID = 123456789012345" in config
assert "COSIGN_INSTAGRAM_CONFIG_ID = 1565031412066328" in config
ok, _ = render(instagram_env, instagram_connection="TRUE")
assert not ok, "Malformed one-command Instagram opt-in must fail closed."
ok, config = render(
    instagram_env + "COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION=YES\n",
    instagram_connection="NO",
)
assert ok and "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO" in config, \
    "An explicit one-command Instagram opt-out must override a saved local opt-in."

for path in (
    Path(sys.argv[1]).parents[1] / "Cosign/Config/Preview.xcconfig",
    Path(sys.argv[1]).parents[1] / "Cosign/Config/Release.xcconfig",
):
    assert "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO" in path.read_text(), \
        f"YouTube must remain off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO" in path.read_text(), \
        f"YouTube analytics must remain off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO" in path.read_text(), \
        f"YouTube post sync must remain off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_TIKTOK_CONNECTION_ENABLED = NO" in path.read_text(), \
        f"TikTok connection must remain off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = NO" in path.read_text(), \
        f"TikTok video access must remain off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = NO" in path.read_text(), \
        f"Stripe Test checkout must default off: {path.name}"
    assert "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW = NO" in path.read_text(), \
        f"Brand contracts must default off outside the one-build Staging opt-in: {path.name}"
    assert "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW = NO" in path.read_text(), \
        f"Deal deliverables must default off outside the one-build Staging opt-in: {path.name}"

project_settings = Path(sys.argv[1]).parents[1] / "project.yml"
assert 'COSIGN_YOUTUBE_CONNECTION_ENABLED: "$(COSIGN_YOUTUBE_CONNECTION_ENABLED)"' in project_settings.read_text(), \
    "The YouTube Staging opt-in must reach the app bundle"
assert 'COSIGN_YOUTUBE_PERFORMANCE_ENABLED: "$(COSIGN_YOUTUBE_PERFORMANCE_ENABLED)"' in project_settings.read_text(), \
    "The YouTube analytics Staging opt-in must reach the app bundle"
assert 'COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED: "$(COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED)"' in project_settings.read_text(), \
    "The YouTube campaign post-sync Staging opt-in must reach the app bundle"
assert 'COSIGN_TIKTOK_VIDEO_LIST_ENABLED: "$(COSIGN_TIKTOK_VIDEO_LIST_ENABLED)"' in project_settings.read_text(), \
    "The TikTok video.list Staging opt-in must reach the app bundle"

ok, config = render(base_env, stripe_connect="YES")
assert ok, "Explicit Stripe Test Connect opt-in should be accepted for Staging QA"
assert "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = YES" in config

ok, _ = render(base_env, stripe_connect="TRUE")
assert not ok, "Malformed Stripe Test Connect opt-in must fail closed"

ok, config = render(base_env, stripe_test_collection="YES")
assert ok, "Explicit Stripe Test checkout opt-in should be accepted for a Staging QA build"
assert "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = YES" in config

ok, _ = render(base_env, stripe_test_collection="TRUE")
assert not ok, "Malformed Stripe Test checkout opt-in must fail closed"

ok, config = render(base_env, support_tickets="YES")
assert ok, "Explicit in-app support opt-in should be accepted for Staging QA"
assert "COSIGN_ENABLE_SUPPORT_TICKETS_PREVIEW = YES" in config

ok, _ = render(base_env, support_tickets="TRUE")
assert not ok, "Malformed support opt-in must fail closed"

ok, config = render(base_env, deal_workflow="YES")
assert ok, "Explicit contract and deliverable opt-in should be accepted for Staging QA"
assert "COSIGN_ENABLE_BRAND_CONTRACTS_PREVIEW = YES" in config
assert "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW = YES" in config

ok, _ = render(base_env, deal_workflow="TRUE")
assert not ok, "Malformed contract and deliverable opt-in must fail closed"

ok, config = render(base_env, completion_disputes="YES")
assert ok and "COSIGN_ENABLE_DEAL_COMPLETION_DISPUTES_PREVIEW = YES" in config
assert "COSIGN_ENABLE_DEAL_DELIVERABLES_PREVIEW = NO" in config
assert "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = NO" in config
ok, _ = render(base_env, completion_disputes="TRUE")
assert not ok, "Malformed completion dispute opt-in must fail closed"

ok, config = render(base_env, partner_workspace="YES")
assert ok and "COSIGN_ENABLE_PARTNER_WORKSPACE = YES" in config
assert "COSIGN_ENABLE_STRIPE_TEST_PAYMENT_COLLECTION_PREVIEW = NO" in config
ok, _ = render(base_env, partner_workspace="TRUE")
assert not ok, "Malformed Partner workspace opt-in must fail closed"

ok, config = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY=stagingclientkey123\n"
    "COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_INSTAGRAM_APP_ID=123456789012345\n"
    "COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID=987654321098765\n")
assert ok, "Explicit Staging provider IDs and opt-ins should be accepted"
assert "COSIGN_TIKTOK_CONNECTION_ENABLED = YES" in config
assert "COSIGN_INSTAGRAM_CONNECTION_ENABLED = YES" in config
assert "COSIGN_TIKTOK_CLIENT_KEY = stagingclientkey123" in config
assert "COSIGN_INSTAGRAM_APP_ID = 123456789012345" in config
assert "COSIGN_INSTAGRAM_CONFIG_ID = 987654321098765" in config

ok, config = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY=stagingclientkey123\n",
    tiktok_video_list="YES")
assert ok, "Explicit TikTok video.list opt-in should be accepted only with connection enabled"
assert "COSIGN_TIKTOK_CONNECTION_ENABLED = YES" in config
assert "COSIGN_TIKTOK_VIDEO_LIST_ENABLED = YES" in config

ok, _ = render(base_env, tiktok_video_list="YES")
assert not ok, "TikTok video.list must fail closed without the base connection opt-in"
ok, _ = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_TIKTOK_CLIENT_KEY=stagingclientkey123\n",
    tiktok_video_list="TRUE")
assert not ok, "Malformed TikTok video.list opt-in must fail closed"

ok, config = render(base_env + "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION=YES\n")
assert ok, "Explicit YouTube Staging opt-in should be accepted without exposing a client secret"
assert "COSIGN_YOUTUBE_CONNECTION_ENABLED = YES" in config
assert "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO" in config
assert "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO" in config

ok, config = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE=YES\n"
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC=YES\n")
assert ok, "Each YouTube feature should have an independent explicit Staging opt-in"
assert "COSIGN_YOUTUBE_CONNECTION_ENABLED = YES" in config
assert "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = YES" in config
assert "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = YES" in config

ok, _ = render(base_env + "COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE=YES\n")
assert not ok, "YouTube analytics must fail closed without the base connection opt-in"
ok, _ = render(base_env + "COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC=YES\n")
assert not ok, "YouTube post sync must fail closed without the base connection opt-in"

ok, _ = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_PERFORMANCE=TRUE\n")
assert not ok, "Malformed YouTube analytics opt-in must fail closed"
ok, _ = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_ENABLE_YOUTUBE_POST_SYNC=TRUE\n")
assert not ok, "Malformed YouTube post-sync opt-in must fail closed"

ok, _ = render(base_env + "COSIGN_STAGING_QA_ENABLE_YOUTUBE_CONNECTION=TRUE\n")
assert not ok, "Malformed YouTube Staging opt-in must fail closed"

ok, _ = render(base_env + "COSIGN_STAGING_QA_ENABLE_TIKTOK_CONNECTION=YES\n")
assert not ok, "TikTok opt-in without its public client key must fail closed"
ok, _ = render(base_env +
    "COSIGN_STAGING_QA_ENABLE_INSTAGRAM_CONNECTION=YES\n"
    "COSIGN_STAGING_QA_INSTAGRAM_APP_ID=not-an-app-id\n")
assert not ok, "Malformed Instagram app ID must fail closed"
ok, _ = render(base_env.replace(project_url, "https://production.supabase.co"))
assert not ok, "The Staging QA config must reject a non-Staging backend"
custom_url = f"https://{custom_host}"
ok, custom_config = render(base_env.replace(project_url, custom_url))
assert ok, "The Staging QA config should accept the exact planned Staging custom host"
assert f"{custom_host}\n" in custom_config, \
    "The generated Staging config must use the exact custom hostname"
ok, _ = render(base_env.replace(project_url, "https://auth.join-cosign.com"))
assert not ok, "The Staging QA config must reject the Production custom host"
ok, _ = render(base_env.replace(project_url, "https://other.join-cosign.com"))
assert not ok, "The Staging QA config must reject unapproved custom hosts"

print("Staging QA build validates preview auth and fail-closed social, YouTube, Stripe, support, and deal-workflow settings.")
PY

python3 - "$repo_root/ios/scripts/test-staging-auth-ui.sh" <<'PY'
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile

source = Path(sys.argv[1]).read_text()
parser_match = re.search(
    r'python3 - "\$ENV_FILE" "\$GENERATED_CONFIG" "\$TEMP_ROOT/qa-credentials.json" '
    r'"\$EXPECTED_PROJECT_REF" "\$EXPECTED_SUPABASE_URL" "\$QA_EMAIL_VARIABLE" '
    r'"\$QA_PASSWORD_VARIABLE" "\$QA_ACCOUNT" "\$STRIPE_CONNECT_PREVIEW" '
    r'"\$INSTAGRAM_CONNECTION_PREVIEW" '
    r'"\$QA_CREDENTIALS_SOURCE" "\$TEMP_ROOT/qa-friend-credentials.json" '
    r'<<\'PY\'\n(.*?)\nPY\n',
    source,
    re.DOTALL,
)
assert parser_match, "Could not find the Staging UI-runner config parser"
parser = parser_match.group(1)
assert 'STRIPE_CONNECT_PREVIEW="NO"' in source
assert 'STRIPE_CONNECT_PREVIEW="YES"' in source[source.index("    creator-stripe-connect)"):source.index("    creator-calendar)")]
youtube_route = source[source.index("    creator-youtube)"):source.index("    creator-calendar)")]
assert 'YOUTUBE_CONNECTION_PREVIEW="YES"' in youtube_route, \
    "The creator-youtube route must be the only UI route that opts into YouTube connection."
assert 'AUTH_TEST="testStagingCreatorSignInLeavesCreatorDeskReadyForOAuth"' in youtube_route, \
    "The YouTube route must stop on the Creator Desk before OAuth sign-in."
assert '[ "$QA_ACCOUNT" != creator-youtube ]' in source, \
    "The YouTube consent route must be available only in the focused profile-only runner."
assert 'KEEP_SIMULATOR must be YES or NO.' in source, \
    "Preserving a Simulator must require an explicit boolean opt-in."
assert 'CONTENT_SIZE="${COSIGN_STAGING_QA_CONTENT_SIZE:-}"' in source and \
       'COSIGN_STAGING_QA_CONTENT_SIZE must be a supported iOS Simulator content-size category.' in source and \
       'simctl ui "$TEMP_SIMULATOR_ID" content_size "$CONTENT_SIZE"' in source, \
       "Accessibility screenshot runs must configure only the temporary Simulator with a validated size."
notification_detail_route = source[source.index("    creator-notification-detail)"):source.index("    creator-deal-notification)")]
assert 'AUTH_TEST="testStagingCreatorReadPrivateMessageNoticeOpensConversationWithoutChangingUnreadCount"' in notification_detail_route and \
       '[ "$QA_ACCOUNT" != creator-notification-detail ]' in source, \
       "The already-read notification detail route must be a focused profile-only Staging check."
assert 'Keeping the Simulator is available only for focused creator-youtube or creator-realtime-setup' in source, \
    "A persistent QA Simulator must be restricted to the focused provider consent routes."
instagram_route = source[source.index("    creator-realtime-setup)"):source.index("    creator-daily-featured)")]
assert 'INSTAGRAM_CONNECTION_PREVIEW="YES"' in instagram_route, \
    "Instagram connection preview must be enabled only for the incomplete synthetic Creator setup route."
realtime_route = source[source.index("    creator-deal-realtime)"):source.index("    creator-support-ticket)")]
assert 'AUTH_TEST_CLASS="DealForegroundRealtimeStagingUITests"' in realtime_route, \
    "The foreground Realtime route must select its dedicated test class."
assert 'AUTH_TEST="testCreatorConversationForegroundRealtimeRemainsLiveWithoutSending"' in realtime_route, \
    "The foreground Realtime route must select the Creator-only no-send test."
assert 'COSIGN_STAGING_QA_EMAIL' not in parser and 'COSIGN_STAGING_QA_PASSWORD' not in parser, \
    "The Creator-only no-send Realtime route must not require Brand credentials."
assert "realtime-brand-credentials.json" not in source and "realtime-backend.json" not in source, \
    "The Creator-only no-send route must not create Brand credentials or backend JSON files."
assert "COSIGN_QA_REALTIME_BRAND_CREDENTIALS_FILE" not in source \
    and "COSIGN_QA_REALTIME_BACKEND_FILE" not in source, \
    "The Creator-only no-send route must not inject Brand/backend Xcode environment variables."
assert '"-only-testing:CosignUITests/$AUTH_TEST_CLASS/$AUTH_TEST"' in source, \
    "Focused Staging routes must invoke their explicitly selected test class."

project_ref = "uezrfdruqotvwzlzglqi"
project_url = f"https://{project_ref}.supabase.co"
staging_env = (
    f"NEXT_PUBLIC_SUPABASE_URL={project_url}\n"
    "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n"
    "COSIGN_STAGING_CREATOR_QA_EMAIL=creator.qa.fixture@example.test\n"
    "COSIGN_STAGING_CREATOR_QA_PASSWORD=fixture-only-not-a-real-password\n"
)


def render(account: str, stripe_preview: str, instagram_preview: str = "NO") -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix="cosign-staging-ui-config-test-") as temp:
        workspace = Path(temp) / "repo"
        web_dir = workspace / "web"
        web_dir.mkdir(parents=True)
        env_file = web_dir / ".env.development.local"
        config_file = workspace / "Supabase.staging.local.xcconfig"
        credentials_file = workspace / "qa-credentials.json"
        env_content = staging_env
        if instagram_preview == "YES":
            env_content += (
                "COSIGN_STAGING_QA_INSTAGRAM_APP_ID=123456789012345\n"
                "COSIGN_STAGING_QA_INSTAGRAM_CONFIG_ID=987654321098765\n"
            )
        env_file.write_text(env_content, encoding="utf-8")
        credentials_source = ""
        if account == "creator-realtime-setup":
            qa_dir = workspace / ".qa-local"
            qa_dir.mkdir()
            fixture = qa_dir / "cosign-realtime-qa.json"
            fixture.write_text(
                '{"email":"creator.realtime.qa@example.test","password":"fixture-only-password"}',
                encoding="utf-8",
            )
            fixture.chmod(0o600)
            credentials_source = str(fixture)
        email_name = "COSIGN_STAGING_CREATOR_QA_EMAIL"
        password_name = "COSIGN_STAGING_CREATOR_QA_PASSWORD"
        result = subprocess.run(
            ["python3", "-c", parser, str(env_file), str(config_file), str(credentials_file),
             project_ref, project_url, email_name, password_name, account, stripe_preview,
             instagram_preview, credentials_source,
             str(Path(temp) / "qa-friend-credentials.json")],
            capture_output=True,
            text=True,
            check=False,
            preexec_fn=lambda: os.umask(0o077),
        )
        return result.returncode == 0, config_file.read_text() if config_file.exists() else ""


ok, config = render("creator", "NO")
assert ok and "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = NO" in config, \
    "Ordinary Staging sign-in must keep Stripe Test Connect disabled."

ok, config = render("creator-deal-realtime", "NO")
assert ok and "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = NO" in config, \
    "The Creator-only Realtime selector must retain the Staging guard without Brand credentials."

ok, config = render("creator-stripe-connect", "YES")
assert ok and "COSIGN_ENABLE_STRIPE_TEST_CONNECT_PREVIEW = YES" in config, \
    "The focused Stripe Test Connect route must enable its Staging-only preview flag."

ok, _ = render("creator", "YES")
assert not ok, "The Stripe Test Connect flag must not be enabled on an unrelated UI route."

ok, config = render("creator-youtube", "NO")
assert ok and "COSIGN_YOUTUBE_CONNECTION_ENABLED = YES" in config, \
    "The creator-youtube route must enable only the Staging YouTube connection UI."
assert "COSIGN_YOUTUBE_PERFORMANCE_ENABLED = NO" in config, \
    "YouTube Analytics must remain off while reviewing OAuth scopes."
assert "COSIGN_YOUTUBE_CAMPAIGN_POST_SYNC_ENABLED = NO" in config, \
    "YouTube post sync must remain off while reviewing OAuth scopes."

ok, config = render("creator", "NO")
assert ok and "COSIGN_YOUTUBE_CONNECTION_ENABLED = NO" in config, \
    "Ordinary Staging routes must leave YouTube connection disabled."

ok, config = render("creator-realtime-setup", "NO", "YES")
assert ok and "COSIGN_INSTAGRAM_CONNECTION_ENABLED = YES" in config, \
    "The incomplete synthetic Creator setup route must enable Instagram OAuth for manual consent review."
assert "COSIGN_INSTAGRAM_APP_ID = 123456789012345" in config
assert "COSIGN_INSTAGRAM_CONFIG_ID = 987654321098765" in config

ok, config = render("creator", "NO", "NO")
assert ok and "COSIGN_INSTAGRAM_CONNECTION_ENABLED = NO" in config, \
    "Ordinary Staging routes must leave Instagram connection disabled."

ok, _ = render("creator", "NO", "YES")
assert not ok, "Instagram connection preview must not be enabled on an unrelated UI route."

print("Staging auth UI runner restricts provider OAuth to focused connection-only routes.")
PY

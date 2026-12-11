#!/usr/bin/env python3
"""Check the local Brand work-email verification harness without contacting Staging."""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
RUNNER = ROOT / "ios/scripts/test-brand-staging-workflow-ui.sh"
UI_TEST = ROOT / "ios/Cosign/UITests/NativeBrandStagingWorkflowUITests.swift"
SERVICE = ROOT / "ios/Cosign/Sources/OnboardingDraftService.swift"
EXPECTED_URL = "https://uezrfdruqotvwzlzglqi.supabase.co"


def extract_runner_parser() -> str:
    source = RUNNER.read_text(encoding="utf-8")
    match = re.search(
        r"python3 - \"\$ENV_FILE\" \"\$GENERATED_CONFIG\" "
        r"\"\$TEMP_ROOT/qa-credentials\.json\" \"\$EXPECTED_PROJECT_REF\" "
        r"\"\$EXPECTED_SUPABASE_URL\" <<'PY'\n(.*?)\nPY\n",
        source,
        re.DOTALL,
    )
    assert match, "Could not find the runner's local Staging config parser"
    return match.group(1)


def parse_fixture(
    parser: str,
    env_text: str,
    process_environment: dict[str, str] | None = None,
) -> tuple[bool, str, dict[str, object]]:
    with tempfile.TemporaryDirectory(prefix="cosign-brand-staging-harness-check-") as temp:
        base = Path(temp)
        env_file = base / "qa.env"
        config_file = base / "Supabase.staging.local.xcconfig"
        credentials_file = base / "qa-credentials.json"
        env_file.write_text(env_text, encoding="utf-8")
        result = subprocess.run(
            [
                "python3", "-c", parser, str(env_file), str(config_file),
                str(credentials_file), "uezrfdruqotvwzlzglqi", EXPECTED_URL,
            ],
            capture_output=True,
            text=True,
            check=False,
            env={**os.environ, **(process_environment or {})},
            preexec_fn=lambda: os.umask(0o077),
        )
        if result.returncode:
            return False, "", {}
        return (
            True,
            config_file.read_text(encoding="utf-8"),
            json.loads(credentials_file.read_text(encoding="utf-8")),
        )


def main() -> None:
    runner = RUNNER.read_text(encoding="utf-8")
    ui_test = UI_TEST.read_text(encoding="utf-8")
    service = SERVICE.read_text(encoding="utf-8")
    parser = extract_runner_parser()

    common = (
        f"NEXT_PUBLIC_SUPABASE_URL={EXPECTED_URL}\n"
        "NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY=sb_publishable_stagingfixture\n"
        "COSIGN_STAGING_QA_EMAIL=qa@example.test\n"
        "COSIGN_STAGING_QA_PASSWORD=synthetic-password\n"
        "COSIGN_STAGING_QA_BRAND_WORK_EMAIL=qa-owner@acme.co\n"
    )

    ok, config, credentials = parse_fixture(parser, common)
    assert ok, "A local read-only Staging config should be accepted"
    assert "COSIGN_BACKEND_ENVIRONMENT = staging" in config
    assert EXPECTED_URL.replace("https://", "") in config
    assert "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = NO" in config
    assert credentials["brandWorkEmail"] == "qa-owner@acme.co"
    assert credentials["requestWorkEmailVerification"] is False

    ok, config, credentials = parse_fixture(
        parser,
        common.replace("qa-owner@acme.co", "support@join-cosign.com")
        + "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION=YES\n",
    )
    assert ok, "Explicit local opt-in with a non-reserved owner mailbox should be accepted"
    assert "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = YES" in config
    assert credentials["requestWorkEmailVerification"] is True
    assert credentials["brandWorkEmail"] == "support@join-cosign.com"

    environment_override, config, credentials = parse_fixture(
        parser,
        common,
        {
            "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION": "YES",
            "COSIGN_STAGING_QA_BRAND_WORK_EMAIL": "support@join-cosign.com",
        },
    )
    assert environment_override, "A one-shot process opt-in should override the ignored local default"
    assert "COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW = YES" in config
    assert credentials["brandWorkEmail"] == "support@join-cosign.com"

    missing_mailbox, _, _ = parse_fixture(
        parser,
        common.replace("COSIGN_STAGING_QA_BRAND_WORK_EMAIL=qa-owner@acme.co\n", "")
        + "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION=YES\n",
    )
    assert not missing_mailbox, "Verification opt-in must require an explicit work email"

    reserved_mailbox, _, _ = parse_fixture(
        parser,
        common.replace("qa-owner@acme.co", "qa-owner@example.com")
        + "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION=YES\n",
    )
    assert not reserved_mailbox, "Reserved/example domains must be rejected"

    unowned_mailbox, _, _ = parse_fixture(
        parser,
        common.replace("qa-owner@acme.co", "support@example.org")
        + "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION=YES\n",
    )
    assert not unowned_mailbox, "Sending verification must be limited to the owner-controlled domain"

    wrong_project, _, _ = parse_fixture(
        parser,
        common.replace(EXPECTED_URL, "https://production-project.supabase.co")
        + "COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION=YES\n",
    )
    assert not wrong_project, "The work-email path must reject every non-approved Supabase project"

    assert 'EXPECTED_PROJECT_REF="uezrfdruqotvwzlzglqi"' in runner
    assert 'COSIGN_BACKEND_ENVIRONMENT = staging' in parser
    assert 'UI_TEST="testPrepareBrandWorkEmailVerificationOnStaging"' in runner
    assert '"COSIGN_ENABLE_BRAND_WORK_EMAIL_VERIFICATION_PREVIEW=$WORK_EMAIL_VERIFICATION_PREVIEW_BUILD_SETTING"' in runner
    assert 'allowed = {".png", ".jpg", ".jpeg", ".txt"}' in runner, \
        "Evidence export should retain screenshots and text only, not videos or diagnostic binaries"
    assert 'UI_TEST="testAuthenticatedBrandRoutesAreReadOnly"' in runner
    assert 'app.buttons["Send verification link"]' in ui_test
    assert '"Verification link sent."' in ui_test
    assert 'COSIGN_STAGING_QA_REQUEST_WORK_EMAIL_VERIFICATION' in ui_test
    assert "brand-work-email-verification" in service
    assert "brand_work_email_is_verified" not in ui_test
    assert not re.search(r"(?:UPDATE|INSERT)\s+(?:public\.)?brand_profiles", ui_test, re.I)

    print("Brand Staging owner-mailbox harness checks passed; no network or email action was run.")


if __name__ == "__main__":
    main()

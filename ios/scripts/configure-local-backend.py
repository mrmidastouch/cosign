#!/usr/bin/env python3
"""Write a gitignored Xcode config using the website's public Supabase settings."""

from pathlib import Path
import os
import re


ROOT = Path(__file__).resolve().parents[2]
ENV_FILE = ROOT / "web" / ".env.local"
OUTPUT_FILE = ROOT / "ios" / "Cosign" / "Config" / "Supabase.local.xcconfig"
APPROVED_HOST = "hecmarjdbxnconcipnxp.supabase.co"
APPROVED_CUSTOM_HOST = "auth.join-cosign.com"
APPROVED_URLS = {f"https://{APPROVED_HOST}", f"https://{APPROVED_CUSTOM_HOST}"}


def read_env(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        name, value = line.split("=", 1)
        value = value.strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        values[name.strip()] = value
    return values


def main() -> None:
    if not ENV_FILE.is_file():
        raise SystemExit("web/.env.local is missing; configure the website Supabase client first.")

    values = read_env(ENV_FILE)
    url = values.get("NEXT_PUBLIC_SUPABASE_URL", "")
    key = values.get("NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY", "")
    environment = values.get("NEXT_PUBLIC_COSIGN_BACKEND_ENV", "")
    if (
        environment != "production"
        or url not in APPROVED_URLS
    ):
        raise SystemExit("The website Supabase URL does not match the approved Cosign project.")
    if not re.fullmatch(r"sb_publishable_[A-Za-z0-9_-]+", key):
        raise SystemExit("A Supabase publishable key is required; secret and legacy keys are rejected.")

    OUTPUT_FILE.parent.mkdir(parents=True, exist_ok=True)
    xcconfig_url = url.replace("://", ":/$()/", 1)
    OUTPUT_FILE.write_text(
        "COSIGN_BACKEND_ENVIRONMENT = production\n"
        f"COSIGN_SUPABASE_URL = {xcconfig_url}\n"
        f"COSIGN_SUPABASE_PUBLISHABLE_KEY = {key}\n",
        encoding="utf-8",
    )
    os.chmod(OUTPUT_FILE, 0o600)
    print("Configured the local Xcode Preview and Release builds for an approved Cosign Production endpoint.")
    print("The key is stored only in the gitignored xcconfig; signup and recovery remain disabled.")


if __name__ == "__main__":
    main()

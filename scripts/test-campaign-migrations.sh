#!/usr/bin/env bash
set -euo pipefail

: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to an empty, disposable PostgreSQL database}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

bash scripts/test-identity-migrations.sh
psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/migrations/20260925003000_campaign_foundation.sql \
  -f supabase/tests/campaign_foundation.sql \
  -f supabase/migrations/20260925005000_save_campaign_drafts.sql \
  -f supabase/tests/save_campaign_drafts.sql \
  -f supabase/migrations/20260925053500_campaign_application_intake.sql \
  -f supabase/tests/campaign_application_intake.sql \
  -f supabase/migrations/20260925060500_social_connection_records.sql \
  -f supabase/tests/social_connection_records.sql \
  -f supabase/migrations/20260925062500_campaign_applications.sql \
  -f supabase/tests/campaign_applications.sql \
  -f supabase/migrations/20260925071500_complete_onboarding.sql \
  -f supabase/tests/complete_onboarding.sql \
  -f supabase/migrations/20260925081500_profile_media_storage.sql \
  -f supabase/tests/profile_media_storage.sql

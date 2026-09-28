#!/usr/bin/env bash
set -euo pipefail

: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to an empty, disposable PostgreSQL database}"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 \
  -f supabase/tests/local_auth_stub.sql \
  -f supabase/migrations/20260924141354_identity_foundation.sql \
  -f supabase/tests/identity_foundation.sql \
  -f supabase/migrations/20260924141413_begin_signup.sql \
  -f supabase/migrations/20260924145802_restrict_signup_rpc.sql \
  -f supabase/migrations/20260928022503_prevent_cross_role_signup.sql \
  -f supabase/tests/begin_signup.sql \
  -f supabase/migrations/20260925063659_onboarding_drafts.sql \
  -f supabase/tests/onboarding_drafts.sql \
  -f supabase/migrations/20260925063715_identity_access_performance.sql \
  -f supabase/tests/identity_access_performance.sql

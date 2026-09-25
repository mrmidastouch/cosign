#!/usr/bin/env bash
set -euo pipefail

web_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$web_root"

test_build_dir="$(mktemp -d "${TMPDIR:-/tmp}/cosign-signup-identity.XXXXXX")"
trap 'rm -rf "$test_build_dir"' EXIT

./node_modules/.bin/tsc \
  --module commonjs --moduleResolution node --target es2022 --skipLibCheck \
  --outDir "$test_build_dir" --rootDir src \
  src/lib/supabase/onboarding.ts

COSIGN_SIGNUP_TEST_BUILD_DIR="$test_build_dir" node --test tests/signup-identity.test.cjs

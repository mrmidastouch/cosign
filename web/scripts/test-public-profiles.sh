#!/usr/bin/env bash
set -euo pipefail

web_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$web_root"

test_build_dir="$(mktemp -d "$web_root/.public-profile-test.XXXXXX")"
trap 'rm -rf "$test_build_dir"' EXIT

# The repository is ESM, while this isolated compatibility test compiles one
# module as CommonJS so its .cjs harness can exercise the transpiled output.
printf '{"type":"commonjs"}\n' > "$test_build_dir/package.json"

./node_modules/.bin/tsc \
  --module commonjs --moduleResolution node --target es2022 --skipLibCheck \
  --outDir "$test_build_dir" --rootDir src \
  src/lib/supabase/public-profiles.ts

COSIGN_PUBLIC_PROFILE_BUILD_DIR="$test_build_dir" node --test tests/public-profiles.test.cjs

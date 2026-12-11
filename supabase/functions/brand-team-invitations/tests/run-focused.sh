#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../../../.." && pwd)
tsc="$repo_root/web/node_modules/.bin/tsc"
if [ ! -x "$tsc" ]; then
  echo "Install the web workspace dependencies before running the Brand Team checks." >&2
  exit 1
fi

cd "$repo_root"
node --experimental-strip-types --test \
  supabase/functions/brand-team-invitations/tests/*.test.mjs \
  supabase/functions/brand-work-email-verification/tests/edge-handler.test.mjs \
  supabase/functions/brand-work-email-verification/tests/work-email-delivery.test.mjs \
  web/tests/brand-team.test.mjs \
  web/tests/brand-team-ui.test.mjs

"$tsc" --noEmit --strict --target ES2022 --module ESNext \
  --moduleResolution Bundler --allowJs --checkJs false --skipLibCheck \
  supabase/functions/brand-team-invitations/tests/deno-runtime.d.ts \
  supabase/functions/brand-team-invitations/index.ts \
  supabase/functions/brand-work-email-verification/index.ts

bash ios/scripts/test-brand-team-members.sh

echo "Brand Team web/native UI, runtime, contract, and Edge Function type checks passed."

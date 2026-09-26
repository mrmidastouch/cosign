#!/usr/bin/env bash
set -euo pipefail

# Run after test-campaign-migrations.sh against that disposable database.
: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to the disposable test database}"

race_dir="$(mktemp -d)"
cleanup() { rm -rf "$race_dir"; }
trap cleanup EXIT

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 > "$race_dir/fixture.log" <<'SQL'
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000008'),
  ('00000000-0000-0000-0000-000000000009');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('10000000-0000-0000-0000-000000000008', 'creator', 'creator_eight',
   'Creator Eight', '00000000-0000-0000-0000-000000000008', now()),
  ('10000000-0000-0000-0000-000000000009', 'creator', 'creator_nine',
   'Creator Nine', '00000000-0000-0000-0000-000000000009', now());
insert into public.creator_accounts (user_id, profile_id) values
  ('00000000-0000-0000-0000-000000000008',
   '10000000-0000-0000-0000-000000000008'),
  ('00000000-0000-0000-0000-000000000009',
   '10000000-0000-0000-0000-000000000009');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id,
  display_handle, state, ownership_verified_at
) values
  ('30000000-0000-0000-0000-000000000008',
   '00000000-0000-0000-0000-000000000008',
   'tiktok_shop', 'shop-eight', '@shop_eight', 'healthy', now()),
  ('30000000-0000-0000-0000-000000000009',
   '00000000-0000-0000-0000-000000000009',
   'tiktok_shop', 'shop-nine', '@shop_nine', 'healthy', now());
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state
)
select applicant.application_id, campaign.id, 1,
  applicant.creator_user_id, applicant.profile_id, 'submitted'
from (values
  ('96000000-0000-0000-0000-000000000008'::uuid,
   '00000000-0000-0000-0000-000000000008'::uuid,
   '10000000-0000-0000-0000-000000000008'::uuid),
  ('96000000-0000-0000-0000-000000000009'::uuid,
   '00000000-0000-0000-0000-000000000009'::uuid,
   '10000000-0000-0000-0000-000000000009'::uuid)
) applicant(application_id, creator_user_id, profile_id)
cross join public.campaigns campaign
where campaign.kind = 'tiktok_shop' and campaign.capacity = 2;
insert into public.application_account_selections (
  application_id, creator_user_id, connection_id, position
) values
  ('96000000-0000-0000-0000-000000000008',
   '00000000-0000-0000-0000-000000000008',
   '30000000-0000-0000-0000-000000000008', 1),
  ('96000000-0000-0000-0000-000000000009',
   '00000000-0000-0000-0000-000000000009',
   '30000000-0000-0000-0000-000000000009', 1);
update public.campaigns set capacity = 3
  where kind = 'tiktok_shop' and capacity = 2;
-- The preceding privacy test revoked this editor; restore it only inside
-- this disposable fixture so two distinct active Brand staff can race.
update public.brand_memberships set revoked_at = null
  where user_id = '00000000-0000-0000-0000-000000000003'
    and workspace_id = (
      select brand_workspace_id from public.campaigns
      where kind = 'tiktok_shop' and capacity = 3
    );
SQL

baseline="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<'SQL'
select
  (select count(*)::text from public.deals deal
    join public.campaigns campaign on campaign.id = deal.campaign_id
    where campaign.kind = 'tiktok_shop' and campaign.capacity = 3)
  || ':' || (select count(*)::text from public.deal_private_threads)
  || ':' || (select count(*)::text from public.in_app_notifications
    where event_type = 'application_accepted');
SQL
)"
IFS=':' read -r baseline_deals baseline_threads baseline_notifications <<< "$baseline"

# Session A keeps its successful Accept uncommitted while B calls Accept.
# The campaign-row lock must make B wait, then see the committed slot use.
psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
  > "$race_dir/first.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
select public.accept_campaign_application(
  '96000000-0000-0000-0000-000000000008', 'submitted',
  '99000000-0000-0000-0000-000000000008');
\! touch "$race_dir/first_accepted"
select pg_sleep(5);
commit;
SQL
first_pid=$!

for _ in {1..50}; do
  [[ -f "$race_dir/first_accepted" ]] && break
  sleep 0.1
done
if [[ ! -f "$race_dir/first_accepted" ]]; then
  wait "$first_pid" || true
  cat "$race_dir/first.log"
  echo 'First Accept did not reach its uncommitted hold' >&2
  exit 1
fi

(
  if PGAPPNAME=cosign_accept_race_second \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/second.log" 2>&1 <<'SQL'
set role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
select public.accept_campaign_application(
  '96000000-0000-0000-0000-000000000009', 'submitted',
  '99000000-0000-0000-0000-000000000009');
SQL
  then
    touch "$race_dir/second_accepted"
  fi
) &
second_pid=$!

# Observe B blocked on A's campaign row, proving the requests overlapped.
blocked=0
for _ in {1..40}; do
  waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
    -c "select count(*) from pg_stat_activity where application_name = 'cosign_accept_race_second' and wait_event_type = 'Lock'")"
  if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
  sleep 0.1
done
wait "$second_pid"
wait "$first_pid"
[[ "$blocked" == '1' ]] || { echo 'Second Accept never waited on the campaign lock' >&2; exit 1; }
[[ ! -f "$race_dir/second_accepted" ]] || { echo 'Concurrent Accept exceeded capacity' >&2; exit 1; }
grep -Fq 'campaign_acceptance_capacity_reached' "$race_dir/second.log"

result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<'SQL'
select count(*)::text || ':' ||
  (select state::text from public.campaign_applications
    where id = '96000000-0000-0000-0000-000000000008') || ':' ||
  (select state::text from public.campaign_applications
    where id = '96000000-0000-0000-0000-000000000009') || ':' ||
  (select count(*)::text from public.deal_private_threads) || ':' ||
  (select count(*)::text from public.in_app_notifications
    where event_type = 'application_accepted')
from public.deals deal
join public.campaigns campaign on campaign.id = deal.campaign_id
where campaign.kind = 'tiktok_shop' and campaign.capacity = 3;
SQL
)"
expected="$((baseline_deals + 1)):accepted:submitted:$((baseline_threads + 1)):$((baseline_notifications + 1))"
if [[ "$result" != "$expected" ]]; then
  echo "Unexpected campaign Accept race state; expected $expected, got $result" >&2
  exit 1
fi
echo 'accept_application_capacity_race PASS'

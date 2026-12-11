#!/usr/bin/env bash
set -euo pipefail

# Run after test-campaign-migrations.sh against that disposable database.
: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to the disposable test database}"

race_dir="$(mktemp -d)"
cleanup() { rm -rf "$race_dir"; }
trap cleanup EXIT

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 > "$race_dir/fixture.log" <<'SQL'
insert into auth.users (id) values
  ('ba000000-0000-4000-8000-000000000002'),
  ('ba000000-0000-4000-8000-000000000003');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('ba100000-0000-4000-8000-000000000002', 'creator', 'review_race_creator_two',
   'Review Race Creator Two', 'ba000000-0000-4000-8000-000000000002', now()),
  ('ba100000-0000-4000-8000-000000000003', 'creator', 'review_race_creator_three',
   'Review Race Creator Three', 'ba000000-0000-4000-8000-000000000003', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('ba000000-0000-4000-8000-000000000002',
   'ba100000-0000-4000-8000-000000000002', 'complete'),
  ('ba000000-0000-4000-8000-000000000003',
   'ba100000-0000-4000-8000-000000000003', 'complete');
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state
)
select applicant.application_id, campaign.id, 1,
  applicant.creator_user_id, applicant.profile_id, 'submitted'
from (values
  ('ba200000-0000-4000-8000-000000000002'::uuid,
   'ba000000-0000-4000-8000-000000000002'::uuid,
   'ba100000-0000-4000-8000-000000000002'::uuid),
  ('ba200000-0000-4000-8000-000000000003'::uuid,
   'ba000000-0000-4000-8000-000000000003'::uuid,
   'ba100000-0000-4000-8000-000000000003'::uuid)
) applicant(application_id, creator_user_id, profile_id)
cross join public.campaigns campaign
where campaign.create_request_id =
  'a0000000-0000-0000-0000-000000000001';
update public.brand_memberships membership set revoked_at = null
  where membership.user_id = '00000000-0000-0000-0000-000000000003'
    and membership.workspace_id = (
      select campaign.brand_workspace_id from public.campaigns campaign
      where campaign.create_request_id =
        'a0000000-0000-0000-0000-000000000001'
    );
SQL

workspace_id="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
  -c "select brand_workspace_id from public.campaigns where create_request_id = 'a0000000-0000-0000-0000-000000000001'")"

run_review_race() {
  local action="$1"
  local application_id="$2"
  local suffix="$3"
  local request_id="$4"
  local review_request_id
  local ready="$race_dir/${suffix}_review_ready"
  local second_app="cosign_review_race_${suffix}_decision"
  if [[ "$suffix" == "pass" ]]; then
    review_request_id='ba300000-0000-4000-8000-000000000012'
  else
    review_request_id='ba300000-0000-4000-8000-000000000013'
  fi

  PGAPPNAME="cosign_review_race_${suffix}_review" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_review.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
select public.mark_campaign_application_under_review(
  '$application_id', '$workspace_id', 1, 'submitted',
  '$review_request_id');
\! touch "$ready"
select pg_sleep(4);
commit;
SQL
  local first_pid=$!

  for _ in {1..60}; do
    [[ -f "$ready" ]] && break
    sleep 0.1
  done
  if [[ ! -f "$ready" ]]; then
    wait "$first_pid" || true
    cat "$race_dir/${suffix}_review.log"
    echo "Mark under review did not reach its uncommitted hold ($suffix)" >&2
    exit 1
  fi

  PGAPPNAME="$second_app" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_decision.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', true);
do \$do\$
begin
  if '$action' = 'pass' then
    perform public.pass_campaign_application(
      '$application_id', 'submitted', '$request_id');
  else
    perform public.accept_campaign_application(
      '$application_id', 'submitted', '$request_id');
  end if;
  raise exception 'concurrent $action was accepted' using errcode = 'PT000';
exception when sqlstate 'P0001' then
  if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
end;
\$do\$;
commit;
SQL
  local second_pid=$!

  local blocked=0
  for _ in {1..60}; do
    local waiting
    waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      -c "select count(*) from pg_stat_activity where application_name = '$second_app' and wait_event_type = 'Lock'")"
    if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
    sleep 0.1
  done

  wait "$second_pid"
  wait "$first_pid"
  [[ "$blocked" == '1' ]] || {
    cat "$race_dir/${suffix}_decision.log"
    echo "Concurrent $action did not wait on the application row lock ($suffix)" >&2
    exit 1
  }

  local result
  result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<SQL
select application.state::text || ':' ||
  (select count(*)::text from public.audit_events event
    where event.subject_id = application.id
      and event.action = 'campaign_application_marked_under_review') || ':' ||
  (select count(*)::text from public.in_app_notifications notification
    where notification.source_kind = 'application_review'
      and notification.source_message_id = application.id) || ':' ||
  (select count(*)::text from public.deals deal
    where deal.application_id = application.id)
from public.campaign_applications application
where application.id = '$application_id';
SQL
  )"
  if [[ "$result" != 'under_review:1:1:0' ]]; then
    echo "Unexpected review/$action race result for $suffix: $result" >&2
    exit 1
  fi
  echo "application_review_${action}_race PASS"
}

run_review_race pass ba200000-0000-4000-8000-000000000002 pass \
  ba400000-0000-4000-8000-000000000002
run_review_race accept ba200000-0000-4000-8000-000000000003 accept \
  ba400000-0000-4000-8000-000000000003

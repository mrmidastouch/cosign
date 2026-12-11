#!/usr/bin/env bash
set -euo pipefail

# Run after test-campaign-migrations.sh against that disposable database.
: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to the disposable test database}"

race_dir="$(mktemp -d)"
cleanup() { rm -rf "$race_dir"; }
trap cleanup EXIT

ready="$race_dir/first_owner_change_ready"
second_app="cosign_brand_team_last_owner_race_second"

PGAPPNAME="cosign_brand_team_last_owner_race_first" \
  psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
    > "$race_dir/first.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000007', true);
select public.set_brand_workspace_member_role(
  'ab200000-0000-4000-8000-000000000002',
  'ab000000-0000-4000-8000-000000000007', 'member', 1,
  'ab300000-0000-4000-8000-000000000031');
\! touch "$ready"
select pg_sleep(4);
commit;
SQL
first_pid=$!

for _ in {1..60}; do
  [[ -f "$ready" ]] && break
  sleep 0.1
done
if [[ ! -f "$ready" ]]; then
  wait "$first_pid" || true
  cat "$race_dir/first.log"
  echo "First owner role change did not reach its uncommitted hold" >&2
  exit 1
fi

PGAPPNAME="$second_app" \
  psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
    > "$race_dir/second.log" 2>&1 <<'SQL' &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub',
  'ab000000-0000-4000-8000-000000000008', true);
do $do$
declare
  v_rejected boolean := false;
begin
  begin
    perform public.set_brand_workspace_member_role(
      'ab200000-0000-4000-8000-000000000002',
      'ab000000-0000-4000-8000-000000000008', 'member', 1,
      'ab300000-0000-4000-8000-000000000032'
    );
    raise exception 'concurrent last-owner demotion was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'brand_workspace_last_owner_required' then raise; end if;
    v_rejected := true;
  end;
  if not v_rejected then raise exception 'last-owner race was not rejected'; end if;
end;
$do$;
commit;
SQL
second_pid=$!

blocked=0
for _ in {1..60}; do
  waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
    -c "select count(*) from pg_stat_activity where application_name = '$second_app' and wait_event_type = 'Lock'")"
  if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
  sleep 0.1
done

wait "$second_pid"
wait "$first_pid"
[[ "$blocked" == '1' ]] || {
  cat "$race_dir/second.log"
  echo "Second owner mutation did not wait for the workspace lock" >&2
  exit 1
}

result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<'SQL'
select
  (select count(*)::text from public.brand_memberships
    where workspace_id = 'ab200000-0000-4000-8000-000000000002'
      and role = 'owner' and revoked_at is null)
  || ':' || (select count(*)::text from public.brand_memberships
    where workspace_id = 'ab200000-0000-4000-8000-000000000002'
      and role = 'member' and revoked_at is null)
  || ':' || (select count(*)::text from public.audit_events
    where action = 'brand_workspace_member_role_changed'
      and subject_id in (
        'ab000000-0000-4000-8000-000000000007',
        'ab000000-0000-4000-8000-000000000008'));
SQL
)"
if [[ "$result" != '1:1:1' ]]; then
  echo "Unexpected concurrent team-role state; expected 1 owner, 1 member, 1 audit; got $result" >&2
  exit 1
fi

echo "brand_workspace_team_last_owner_race PASS"

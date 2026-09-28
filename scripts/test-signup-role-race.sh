#!/usr/bin/env bash
set -euo pipefail

# Run after test-campaign-migrations.sh against that disposable database.
: "${COSIGN_TEST_DATABASE_URL:?Set COSIGN_TEST_DATABASE_URL to the disposable test database}"

race_dir="$(mktemp -d)"
cleanup() { rm -rf "$race_dir"; }
trap cleanup EXIT

psql "$COSIGN_TEST_DATABASE_URL" -X -v ON_ERROR_STOP=1 <<'SQL'
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000011'),
  ('00000000-0000-0000-0000-000000000012'),
  ('00000000-0000-0000-0000-000000000013'),
  ('00000000-0000-0000-0000-000000000014'),
  ('00000000-0000-0000-0000-000000000015'),
  ('00000000-0000-0000-0000-000000000016'),
  ('e8000000-0000-0000-0000-000000000001'),
  ('e8000000-0000-0000-0000-000000000002');
SQL

run_role_race() {
  local winner_kind="$1"
  local loser_kind="$2"
  local suffix="$3"
  local account_user="$4"
  local winner_handle="signup_race_${suffix}_winner"
  local loser_handle="signup_race_${suffix}_loser"
  local winner_ready="$race_dir/${suffix}_winner_ready"
  local second_app="cosign_signup_race_${suffix}_second"

  PGAPPNAME="cosign_signup_race_${suffix}_first" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_first.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$account_user', true);
select public.begin_${winner_kind}_signup('$winner_handle', 'Race Winner');
\\! touch "$winner_ready"
select pg_sleep(5);
commit;
SQL
  local first_pid=$!

  for _ in {1..60}; do
    [[ -f "$winner_ready" ]] && break
    sleep 0.1
  done
  if [[ ! -f "$winner_ready" ]]; then
    wait "$first_pid" || true
    cat "$race_dir/${suffix}_first.log"
    echo "${winner_kind} signup did not reach its uncommitted hold" >&2
    exit 1
  fi

  PGAPPNAME="$second_app" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_second.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$account_user', true);
do \$do\$
declare
  v_conflict boolean := false;
begin
  begin
    perform public.begin_${loser_kind}_signup('$loser_handle', 'Race Loser');
    raise exception 'cross-role signup was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'account role conflict was not reported'; end if;
  raise notice 'account_role_conflict PASS';
end;
\$do\$;
commit;
SQL
  local second_pid=$!

  local blocked=0
  for _ in {1..60}; do
    local waiting
    waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      -c "select count(*) from pg_stat_activity where application_name = '$second_app' and wait_event_type = 'Lock' and wait_event = 'advisory'")"
    if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
    sleep 0.1
  done

  wait "$second_pid"
  wait "$first_pid"
  [[ "$blocked" == '1' ]] || {
    cat "$race_dir/${suffix}_second.log"
    echo "${loser_kind} signup never waited on the shared role lock" >&2
    exit 1
  }
  grep -Fq 'account_role_conflict PASS' "$race_dir/${suffix}_second.log"

  local result
  result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<SQL
select
  (select count(*)::text from public.profiles
    where owner_user_id = '$account_user')
  || ':' || (select count(*)::text from public.creator_accounts
    where user_id = '$account_user')
  || ':' || (select count(*)::text from public.brand_workspaces
    where created_by_user_id = '$account_user')
  || ':' || (select count(*)::text from public.audit_events
    where actor_user_id = '$account_user'
      and action in ('creator_signup_started', 'brand_signup_started'));
SQL
  )"

  local expected
  if [[ "$winner_kind" == "creator" ]]; then
    expected="1:1:0:1"
  else
    expected="1:0:1:1"
  fi
  if [[ "$result" != "$expected" ]]; then
    echo "Unexpected $winner_kind/$loser_kind signup race state; expected $expected, got $result" >&2
    exit 1
  fi
  echo "${winner_kind}_signup_${loser_kind}_role_race PASS"
}

run_role_race creator brand creator_wins \
  00000000-0000-0000-0000-000000000011
run_role_race brand creator brand_wins \
  00000000-0000-0000-0000-000000000012

# Different users may select only one case-insensitive global handle, even
# when they request it concurrently through different signup RPCs.
run_handle_race() {
  local winner_kind="$1"
  local loser_kind="$2"
  local suffix="$3"
  local winner_user="$4"
  local loser_user="$5"
  local winner_handle="Handle_Race_${suffix}"
  local loser_handle="hANDLE_rACE_${suffix}"
  local winner_ready="$race_dir/${suffix}_handle_winner_ready"
  local second_app="cosign_handle_race_${suffix}_second"

  PGAPPNAME="cosign_handle_race_${suffix}_first" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_handle_first.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$winner_user', true);
select public.begin_${winner_kind}_signup('$winner_handle', 'Handle Race Winner');
\\! touch "$winner_ready"
select pg_sleep(5);
commit;
SQL
  local first_pid=$!

  for _ in {1..60}; do
    [[ -f "$winner_ready" ]] && break
    sleep 0.1
  done
  if [[ ! -f "$winner_ready" ]]; then
    wait "$first_pid" || true
    cat "$race_dir/${suffix}_handle_first.log"
    echo "${winner_kind} handle signup did not reach its uncommitted hold" >&2
    exit 1
  fi

  PGAPPNAME="$second_app" \
    psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      > "$race_dir/${suffix}_handle_second.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$loser_user', true);
do \$do\$
declare
  v_collision boolean := false;
begin
  begin
    perform public.begin_${loser_kind}_signup('$loser_handle', 'Handle Race Loser');
    raise exception 'case-insensitive handle collision was accepted';
  exception when unique_violation then
    v_collision := true;
  end;
  if not v_collision then raise exception 'handle collision was not reported'; end if;
  raise notice 'case_insensitive_handle_conflict PASS';
end;
\$do\$;
commit;
SQL
  local second_pid=$!

  local blocked=0
  for _ in {1..60}; do
    local waiting
    waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      -c "select count(*) from pg_stat_activity where application_name = '$second_app' and wait_event_type = 'Lock' and wait_event = 'transactionid'")"
    if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
    sleep 0.1
  done

  wait "$second_pid"
  wait "$first_pid"
  [[ "$blocked" == '1' ]] || {
    cat "$race_dir/${suffix}_handle_second.log"
    echo "${loser_kind} signup never waited on the competing unique handle" >&2
    exit 1
  }
  grep -Fq 'case_insensitive_handle_conflict PASS' "$race_dir/${suffix}_handle_second.log"

  local result
  result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<SQL
select
  (select count(*)::text from public.profiles
    where lower(handle) = lower('$winner_handle'))
  || ':' || (select count(*)::text from public.creator_accounts
    where user_id in ('$winner_user', '$loser_user'))
  || ':' || (select count(*)::text from public.brand_workspaces
    where created_by_user_id in ('$winner_user', '$loser_user'))
  || ':' || (select count(*)::text from public.audit_events
    where actor_user_id in ('$winner_user', '$loser_user')
      and action in ('creator_signup_started', 'brand_signup_started'));
SQL
  )"

  local expected
  if [[ "$winner_kind" == "creator" ]]; then
    expected="1:1:0:1"
  else
    expected="1:0:1:1"
  fi
  if [[ "$result" != "$expected" ]]; then
    echo "Unexpected $winner_kind/$loser_kind handle race state; expected $expected, got $result" >&2
    exit 1
  fi
  echo "${winner_kind}_signup_${loser_kind}_case_insensitive_handle_race PASS"
}

run_handle_race creator brand creator_wins \
  00000000-0000-0000-0000-000000000013 \
  00000000-0000-0000-0000-000000000014
run_handle_race brand creator brand_wins \
  00000000-0000-0000-0000-000000000015 \
  00000000-0000-0000-0000-000000000016

run_staff_role_race() {
  local first_actor="$1"
  local signup_role="$2"
  local suffix="$3"
  local account_user="$4"
  local first_ready="$race_dir/${suffix}_staff_first_ready"
  local second_app="cosign_staff_role_${suffix}_second"
  local signup_handle="staff_role_${suffix}"

  if [[ "$first_actor" == "signup" ]]; then
    PGAPPNAME="cosign_staff_role_${suffix}_first" \
      psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
        > "$race_dir/${suffix}_staff_first.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$account_user', true);
select public.begin_${signup_role}_signup('$signup_handle', 'Staff Race Winner');
\\! touch "$first_ready"
select pg_sleep(5);
commit;
SQL
  else
    PGAPPNAME="cosign_staff_role_${suffix}_first" \
      psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
        > "$race_dir/${suffix}_staff_first.log" 2>&1 <<SQL &
begin;
insert into cosign_private.staff_accounts (user_id) values ('$account_user');
\\! touch "$first_ready"
select pg_sleep(5);
commit;
SQL
  fi
  local first_pid=$!

  for _ in {1..60}; do
    [[ -f "$first_ready" ]] && break
    sleep 0.1
  done
  if [[ ! -f "$first_ready" ]]; then
    wait "$first_pid" || true
    cat "$race_dir/${suffix}_staff_first.log"
    echo "${first_actor} did not reach its uncommitted Staff-role hold" >&2
    exit 1
  fi

  if [[ "$first_actor" == "signup" ]]; then
    PGAPPNAME="$second_app" \
      psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
        > "$race_dir/${suffix}_staff_second.log" 2>&1 <<SQL &
begin;
do \$do\$
declare v_conflict boolean := false;
begin
  begin
    insert into cosign_private.staff_accounts (user_id) values ('$account_user');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'concurrent Staff grant was accepted'; end if;
  raise notice 'staff_role_conflict PASS';
end;
\$do\$;
commit;
SQL
  else
    PGAPPNAME="$second_app" \
      psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
        > "$race_dir/${suffix}_staff_second.log" 2>&1 <<SQL &
begin;
set local role authenticated;
select set_config('request.jwt.claim.sub', '$account_user', true);
do \$do\$
declare v_conflict boolean := false;
begin
  begin
    perform public.begin_${signup_role}_signup('$signup_handle', 'Staff Race Loser');
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'account_role_conflict' then raise; end if;
    v_conflict := true;
  end;
  if not v_conflict then raise exception 'signup crossed an active Staff account'; end if;
  raise notice 'staff_role_conflict PASS';
end;
\$do\$;
commit;
SQL
  fi
  local second_pid=$!

  local blocked=0
  for _ in {1..60}; do
    local waiting
    waiting="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 \
      -c "select count(*) from pg_stat_activity where application_name = '$second_app' and wait_event_type = 'Lock' and wait_event = 'advisory'")"
    if [[ "$waiting" == '1' ]]; then blocked=1; break; fi
    sleep 0.1
  done

  wait "$second_pid"
  wait "$first_pid"
  [[ "$blocked" == '1' ]] || {
    cat "$race_dir/${suffix}_staff_second.log"
    echo "second ${signup_role} or Staff operation did not wait on the shared account-role lock" >&2
    exit 1
  }
  grep -Fq 'staff_role_conflict PASS' "$race_dir/${suffix}_staff_second.log"

  local result
  result="$(psql "$COSIGN_TEST_DATABASE_URL" -X -qAt -v ON_ERROR_STOP=1 <<SQL
select
  (select count(*)::text from public.creator_accounts where user_id = '$account_user')
  || ':' || (select count(*)::text from public.brand_workspaces where created_by_user_id = '$account_user')
  || ':' || (select count(*)::text from cosign_private.staff_accounts
      where user_id = '$account_user' and revoked_at is null)
  || ':' || (select count(*)::text from public.profiles where owner_user_id = '$account_user')
  || ':' || (select count(*)::text from public.audit_events where actor_user_id = '$account_user'
      and action in ('creator_signup_started', 'brand_signup_started'));
SQL
  )"

  local expected
  if [[ "$first_actor" == "signup" ]]; then
    if [[ "$signup_role" == "creator" ]]; then expected="1:0:0:1:1"; else expected="0:1:0:1:1"; fi
  else
    expected="0:0:1:0:0"
  fi
  if [[ "$result" != "$expected" ]]; then
    echo "Unexpected Staff/${signup_role} race state; expected $expected, got $result" >&2
    exit 1
  fi
  echo "${first_actor}_${signup_role}_staff_account_role_race PASS"
}

run_staff_role_race signup creator creator_wins_staff  e8000000-0000-0000-0000-000000000001
run_staff_role_race staff brand staff_wins_brand      e8000000-0000-0000-0000-000000000002

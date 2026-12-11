#!/usr/bin/env bash
set -euo pipefail

: "${COSIGN_TEST_DATABASE_URL:?Use the disposable database from the ordered migration check}"
database=(psql "$COSIGN_TEST_DATABASE_URL" -XqAt -v ON_ERROR_STOP=1)
result_dir="$(mktemp -d)"
lock_name="cosign-attachment-check-$$"

cleanup() {
  "${database[@]}" -c 'update cosign_private.support_attachment_policy
    set enabled=false, cleanup_ready=false, retention_days=null, approved_by=null, approved_at=null
    where singleton' >/dev/null
  rm -rf -- "$result_dir"
}

[[ "$("${database[@]}" -c 'select not cosign_private.support_attachments_enabled()')" == t ]]
trap cleanup EXIT

actor="$("${database[@]}" -c 'insert into auth.users(id) values(gen_random_uuid()) returning id')"
request="$("${database[@]}" -c 'select gen_random_uuid()')"
"${database[@]}" -c "update cosign_private.support_attachment_policy
  set enabled=true, cleanup_ready=true, retention_days=1, approved_by='$actor', approved_at=now()
  where singleton"

owner_sql() {
  PGOPTIONS="-c request.jwt.claim.sub=$actor -c request.jwt.claim.aal=aal1 -c role=authenticated" \
    "${database[@]}" -c "$1"
}

race() {
  local table="$1" row="$2" query="$3"
  PGAPPNAME="$lock_name" "${database[@]}" -c "begin;
    select 1 from cosign_private.$table where id='$row' for update;
    select pg_sleep(2); commit" >"$result_dir/lock" &
  local lock_pid=$!
  local locked=f
  for _ in {1..30}; do
    locked="$("${database[@]}" -c "select exists(select 1 from pg_stat_activity
        where application_name='$lock_name' and wait_event='PgSleep')")"
    if [[ "$locked" == t ]]; then break; fi
    sleep 0.04
  done
  [[ "$locked" == t ]]
  owner_sql "$query" >"$result_dir/first" &
  local first=$!
  owner_sql "$query" >"$result_dir/second" &
  local second=$!
  local status=0
  wait "$first" || status=1
  wait "$second" || status=1
  wait "$lock_pid" || status=1
  [[ "$status" == 0 && -s "$result_dir/first" ]]
  diff -u "$result_dir/first" "$result_dir/second"
}

ticket="$(owner_sql "select ticket_id from public.create_support_ticket(
  gen_random_uuid(),'technical','Attachment retry regression',
  'Verify concurrent exact attachment requests in a disposable database.','database QA')")"

race support_tickets "$ticket" "select attachment_id from public.create_support_ticket_attachment_intent(
  '$ticket','$request','image/jpeg',64,true)"
attachment="$(cat "$result_dir/first")"
if owner_sql "select attachment_id from public.create_support_ticket_attachment_intent(
  '$ticket',gen_random_uuid(),'image/jpeg',64,true)" >"$result_dir/extra" 2>&1; then
  echo 'A second screenshot intent unexpectedly succeeded' >&2
  exit 1
fi
rg -q 'support_attachment_slot_in_use' "$result_dir/extra"

"${database[@]}" -c "insert into storage.objects(bucket_id,name,owner_id,metadata)
  values('private-support-attachments','$ticket/$request.jpg','$actor','{\"mimetype\":\"image/jpeg\",\"size\":64}')"

race support_ticket_attachments "$attachment" "select uploaded_at from
  public.register_support_ticket_attachment('$attachment','$request')"
[[ "$("${database[@]}" -c "select count(*) from public.audit_events
    where request_id='$request' and action='support_attachment_upload_authorized'")" == 1 ]]
[[ "$("${database[@]}" -c "select count(*) from public.audit_events
    where request_id='$request' and action='support_attachment_registered'")" == 1 ]]

echo 'support_attachment_exact_concurrent_retries PASS'

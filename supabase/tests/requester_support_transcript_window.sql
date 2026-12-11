begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('afae0000-0000-4000-8000-000000000001', 'transcript-owner@example.test', now()),
  ('afae0000-0000-4000-8000-000000000002', 'transcript-peer@example.test', now());

select set_config('request.jwt.claim.sub', 'afae0000-0000-4000-8000-000000000001', true);
select set_config('request.jwt.claim.aal', 'aal1', true);
set local role authenticated;
select set_config('cosign.test.transcript_case', ticket_id::text, true)
from public.create_support_ticket(
  'afae0000-0000-4000-8000-000000000003', 'technical', 'Transcript window fixture',
  'The first in-app requester message.', 'qa-fixture'
);

do $$
declare
  v_case uuid := current_setting('cosign.test.transcript_case')::uuid;
begin
  for entry in 1..30 loop
    perform public.reply_to_support_ticket(v_case, entry,
      'Original requester reply ' || entry, md5('transcript-old-' || entry)::uuid);
  end loop;
end;
$$;
reset role;

-- Give adjacent rows exact microsecond timestamps and leave pairs tied on time.
update cosign_private.support_ticket_messages message set created_at =
  '2040-11-25T03:12:00.651000Z'::timestamptz + (fixture.entry / 2) * interval '1 microsecond'
from generate_series(1,30) fixture(entry)
where message.ticket_id = current_setting('cosign.test.transcript_case')::uuid
  and message.request_id = md5('transcript-old-' || fixture.entry)::uuid;
update cosign_private.support_ticket_messages set created_at = '2040-11-25T03:12:00.650999Z'
where request_id = 'afae0000-0000-4000-8000-000000000003';

set local role authenticated;
do $$
declare
  v_case uuid := current_setting('cosign.test.transcript_case')::uuid;
  v_first record;
  v_oldest uuid;
begin
  select * into strict v_first from public.list_support_ticket_messages(v_case, null, null, 25)
    offset 24 limit 1;
  select message_id into strict v_oldest from public.list_support_ticket_messages(
    v_case, v_first.created_at, v_first.message_id, 25
  ) where body = 'The first in-app requester message.';
  perform set_config('cosign.test.transcript_oldest', v_oldest::text, true);
  for entry in 31..81 loop
    perform public.reply_to_support_ticket(v_case, entry,
      'New requester reply ' || entry, md5('transcript-new-' || entry)::uuid);
  end loop;
end;
$$;
reset role;

update cosign_private.support_ticket_messages message set created_at =
  '2040-11-25T03:12:00.651000Z'::timestamptz + (fixture.entry / 2) * interval '1 microsecond'
from generate_series(31,81) fixture(entry)
where message.ticket_id = current_setting('cosign.test.transcript_case')::uuid
  and message.request_id = md5('transcript-new-' || fixture.entry)::uuid;

set local role authenticated;
do $$
declare
  v_case uuid := current_setting('cosign.test.transcript_case')::uuid;
  v_before timestamptz;
  v_before_id uuid;
  v_message record;
  v_seen uuid[] := '{}';
  v_replayed record;
begin
  for page in 1..4 loop
    for v_message in select * from public.list_support_ticket_messages(v_case, v_before, v_before_id, 25) loop
      if v_message.message_id = any(v_seen)
          or (v_before is not null and (v_message.created_at, v_message.message_id) >= (v_before, v_before_id)) then
        raise exception 'support transcript repeated messages or broke timestamp and UUID ordering';
      end if;
      v_seen := array_append(v_seen, v_message.message_id);
      v_before := v_message.created_at;
      v_before_id := v_message.message_id;
    end loop;
  end loop;
  if cardinality(v_seen) <> 82
      or v_before_id <> current_setting('cosign.test.transcript_oldest')::uuid
      or exists (select 1 from public.list_support_ticket_messages(v_case, v_before, v_before_id, 25)) then
    raise exception 'support transcript did not bridge from the newest to the fully loaded earlier history';
  end if;
  select * into strict v_replayed from public.reply_to_support_ticket(
    v_case, 1, 'Original requester reply 1', md5('transcript-old-1')::uuid
  );
  if v_replayed.version <> 2 or (select version from public.get_my_support_ticket(v_case)) <> 82 then
    raise exception 'recovering the original reply changed the latest case version';
  end if;
  perform set_config('request.jwt.claim.sub', 'afae0000-0000-4000-8000-000000000002', true);
  if exists (select from public.get_my_support_ticket(v_case)) then
    raise exception 'an unrelated requester could read the case';
  end if;
  begin
    perform public.list_support_ticket_messages(v_case);
    raise exception 'an unrelated requester could read the transcript';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where request_id = md5('transcript-old-1')::uuid) <> 1
      or (select count(*) from cosign_private.support_ticket_messages
          where ticket_id = current_setting('cosign.test.transcript_case')::uuid) <> 82 then
    raise exception 'replaying a reply added a duplicate message or audit event';
  end if;
end;
$$;

rollback;
select 'requester_support_transcript_window PASS' as result;

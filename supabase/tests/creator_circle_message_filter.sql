-- Use the existing disposable Circle and two synthetic phrases. Roll back all writes.
begin;
select pg_catalog.set_config('cosign.test.filter_circle', circle.id::text, true),
       pg_catalog.set_config('cosign.test.filter_channel', channel.id::text, true)
from public.creator_circles circle
join public.creator_circle_channels channel on channel.circle_id = circle.id and channel.kind = 'main'
where circle.owner_user_id = 'f0000000-0000-4000-8000-000000000051'
  and circle.name = 'Private Studio' and circle.visibility = 'private';

do $$
begin
  if nullif(current_setting('cosign.test.filter_circle', true), '') is null
      or nullif(current_setting('cosign.test.filter_channel', true), '') is null then
    raise exception 'Circle filter fixture is missing';
  end if;
  if exists (select 1 from cosign_private.creator_circle_message_filter_rules)
      or has_table_privilege('authenticated', 'cosign_private.creator_circle_message_filter_rules', 'select')
      or has_table_privilege('authenticated', 'cosign_private.creator_circle_message_filter_rules', 'insert')
      or has_table_privilege('anon', 'cosign_private.creator_circle_message_filter_rules', 'select') then
    raise exception 'Circle filter ships with rules or allows clients to access them';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.sub',
  'f0000000-0000-4000-8000-000000000051', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"f0000000-0000-4000-8000-000000000051","role":"authenticated"}', true);

set local role authenticated;
select pg_catalog.set_config('cosign.test.filter_initial_message', result.message_id::text, true)
from public.send_creator_circle_message(
  current_setting('cosign.test.filter_circle')::uuid,
  current_setting('cosign.test.filter_channel')::uuid,
  'Earlier Circle QA phrase.', 'f9000000-0000-4000-8000-000000000031') result;
reset role;

insert into cosign_private.creator_circle_message_filter_rules (phrase, approval_reference)
values ('sample phrase', 'local QA'), ('earlier circle qa phrase', 'local QA');

set local role authenticated;
do $$
declare
  v_circle uuid := current_setting('cosign.test.filter_circle')::uuid;
  v_channel uuid := current_setting('cosign.test.filter_channel')::uuid;
  v_original record;
begin
  select * into strict v_original from public.send_creator_circle_message(
    v_circle, v_channel, 'Earlier Circle QA phrase.', 'f9000000-0000-4000-8000-000000000031');
  if v_original.message_id::text <> current_setting('cosign.test.filter_initial_message') then
    raise exception 'The existing receipt changed after a filter rule was added';
  end if;
  begin
    perform public.send_creator_circle_message(v_circle, v_channel,
      'A ＳＡＭＰＬＥ---Phrase for QA.', 'f9000000-0000-4000-8000-000000000032');
    raise exception 'The normalized blocked phrase was posted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_circle_message_filtered' then raise; end if;
  end;
  if not exists (
    select 1 from public.send_creator_circle_message(v_circle, v_channel,
      'A sample phrases guide for QA.', 'f9000000-0000-4000-8000-000000000033')
  ) then
    raise exception 'An unrelated message was rejected';
  end if;
end;
$$;
reset role;

do $$
begin
  if exists (select 1 from public.creator_circle_messages where body = 'A ＳＡＭＰＬＥ---Phrase for QA.')
      or exists (select 1 from cosign_private.creator_circle_command_receipts
        where request_id = 'f9000000-0000-4000-8000-000000000032') then
    raise exception 'A filtered message or receipt was retained';
  end if;
end;
$$;

rollback;
select 'PASS: Circle message filtering respects phrase boundaries, privacy, and exact send retries' as result;

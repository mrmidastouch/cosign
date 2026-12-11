-- Run after 20261113001400_support_ticket_private_attachments.sql.
-- This regression verifies the privacy gate stays closed without an approved
-- retention schedule and configured cleanup worker.
do $$
begin
  if (select public from storage.buckets
      where id = 'private-support-attachments') is distinct from false
      or (select file_size_limit from storage.buckets
        where id = 'private-support-attachments') <> 2097152
      or (select allowed_mime_types from storage.buckets
        where id = 'private-support-attachments') <> array['image/jpeg']::text[] then
    raise exception 'support attachment bucket is not private and bounded';
  end if;
  if has_table_privilege('authenticated', 'cosign_private.support_attachment_policy', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.support_ticket_attachments', 'select,insert,update,delete')
      or has_table_privilege('anon', 'cosign_private.support_ticket_attachments', 'select')
      or has_function_privilege('anon', 'public.create_support_ticket_attachment_intent(uuid,uuid,text,integer,boolean)', 'execute')
      or not has_function_privilege('authenticated', 'public.support_ticket_attachments_available()', 'execute')
      or not has_function_privilege('authenticated', 'public.create_support_ticket_attachment_intent(uuid,uuid,text,integer,boolean)', 'execute') then
    raise exception 'support attachment grants are too broad or owner RPCs are unavailable';
  end if;
  if (select relrowsecurity from pg_catalog.pg_class
      where oid = 'cosign_private.support_ticket_attachments'::regclass) is not true
      or (select relrowsecurity from pg_catalog.pg_class
        where oid = 'cosign_private.support_attachment_policy'::regclass) is not true then
    raise exception 'support attachment RLS is not enabled';
  end if;
  if cosign_private.support_attachments_enabled() then
    raise exception 'support attachments unexpectedly enabled without retention approval';
  end if;
end;
$$;

insert into auth.users (id)
values ('c0000000-0000-0000-0000-000000000098')
on conflict (id) do nothing;
select set_config('request.jwt.claim.sub', 'c0000000-0000-0000-0000-000000000098', false);
select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare
  v_ticket record;
  v_available boolean;
begin
  select * into v_ticket from public.create_support_ticket(
    'c3000000-0000-0000-0000-000000000211', 'technical',
    'Unexpected image layout', 'The support screen displays the image incorrectly.', 'iOS QA'
  );
  select public.support_ticket_attachments_available() into v_available;
  if v_available is distinct from false then
    raise exception 'owner was told screenshot uploads were available while policy was off';
  end if;
  begin
    perform * from public.create_support_ticket_attachment_intent(
      v_ticket.ticket_id, 'c3000000-0000-0000-0000-000000000212',
      'image/jpeg', 1024, true
    );
    raise exception 'attachment upload intent passed while retention/cleanup gate was off';
  exception when insufficient_privilege then
    if sqlerrm <> 'support_attachment_unavailable' then raise; end if;
  end;
  if (select count(*) from public.list_support_ticket_attachments(v_ticket.ticket_id)) <> 0 then
    raise exception 'closed support attachment path exposed private data';
  end if;
end;
$$;
reset role;

-- Exercise the authenticated Storage read used by the iOS staff case viewer.
-- These synthetic rows and the enabled policy exist only in this transaction.
begin;
insert into auth.users (id, email, email_confirmed_at) values
  ('b37c4218-f288-4de8-ba5d-2a7134e82099', 'attachment-assigned@example.test', now()),
  ('b37c4218-f288-4de8-ba5d-2a7134e82100', 'attachment-unassigned@example.test', now());
insert into cosign_private.staff_accounts (user_id) values
  ('b37c4218-f288-4de8-ba5d-2a7134e82099'),
  ('b37c4218-f288-4de8-ba5d-2a7134e82100');
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('b37c4218-f288-4de8-ba5d-2a7134e82099', 'support_tickets:review'),
  ('b37c4218-f288-4de8-ba5d-2a7134e82100', 'support_tickets:review');

update cosign_private.support_attachment_policy
set enabled = true, retention_days = 1, cleanup_ready = true,
    approved_by = 'c0000000-0000-0000-0000-000000000098', approved_at = now();

insert into cosign_private.support_tickets (
  id, requester_user_id, create_request_id, category, client_version, subject
) values (
  'b37c4218-f288-4de8-ba5d-2a7134e82220', 'c0000000-0000-0000-0000-000000000098',
  'b37c4218-f288-4de8-ba5d-2a7134e82221', 'technical', 'iOS QA', 'Private screenshot access'
);
insert into cosign_private.staff_support_ticket_assignments (ticket_id, staff_user_id)
values ('b37c4218-f288-4de8-ba5d-2a7134e82220', 'b37c4218-f288-4de8-ba5d-2a7134e82099');
insert into cosign_private.support_ticket_attachments (
  ticket_id, requester_user_id, request_id, object_name, content_type, expected_bytes,
  consented_at, intent_expires_at, registered_at, retention_expires_at
) values (
  'b37c4218-f288-4de8-ba5d-2a7134e82220', 'c0000000-0000-0000-0000-000000000098',
  'b37c4218-f288-4de8-ba5d-2a7134e82222',
  'b37c4218-f288-4de8-ba5d-2a7134e82220/b37c4218-f288-4de8-ba5d-2a7134e82222.jpg',
  'image/jpeg', 1024, now(), now() + interval '30 minutes', now(), now() + interval '1 day'
);
insert into storage.objects (bucket_id, name)
select bucket_id, object_name from cosign_private.support_ticket_attachments
where ticket_id = 'b37c4218-f288-4de8-ba5d-2a7134e82220';

set local role authenticated;
do $$
declare
  actor record;
  v_ticket_id constant uuid := 'b37c4218-f288-4de8-ba5d-2a7134e82220';
  v_name constant text := 'b37c4218-f288-4de8-ba5d-2a7134e82220/b37c4218-f288-4de8-ba5d-2a7134e82222.jpg';
  v_visible boolean;
begin
  for actor in select * from (values
    ('c0000000-0000-0000-0000-000000000098', 'aal1', true),
    ('b37c4218-f288-4de8-ba5d-2a7134e82099', 'aal1', false),
    ('b37c4218-f288-4de8-ba5d-2a7134e82099', 'aal2', true),
    ('b37c4218-f288-4de8-ba5d-2a7134e82100', 'aal2', false)
  ) as actors(user_id, assurance, allowed) loop
    perform set_config('request.jwt.claim.sub', actor.user_id, true);
    perform set_config('request.jwt.claim.aal', actor.assurance, true);
    begin
      v_visible := exists (
        select 1 from public.list_support_ticket_attachments(v_ticket_id) a
        where a.object_name = v_name and a.byte_count = 1024
      );
    exception when insufficient_privilege then
      v_visible := false;
    end;
    if v_visible is distinct from actor.allowed or (exists (
      select 1 from storage.objects where bucket_id = 'private-support-attachments' and name = v_name
    )) is distinct from actor.allowed then
      raise exception 'support screenshot authorization diverged for % %', actor.user_id, actor.assurance;
    end if;
  end loop;
end;
$$;

reset role;
update cosign_private.staff_support_ticket_assignments
set revoked_at = now(), revoked_by_user_id = 'b37c4218-f288-4de8-ba5d-2a7134e82099'
where ticket_id = 'b37c4218-f288-4de8-ba5d-2a7134e82220';
set local role authenticated;
select set_config('request.jwt.claim.sub', 'b37c4218-f288-4de8-ba5d-2a7134e82099', true);
select set_config('request.jwt.claim.aal', 'aal2', true);
do $$
begin
  if exists (
    select 1 from storage.objects where bucket_id = 'private-support-attachments'
      and name = 'b37c4218-f288-4de8-ba5d-2a7134e82220/b37c4218-f288-4de8-ba5d-2a7134e82222.jpg'
  ) then
    raise exception 'revoked staff assignment retained authenticated Storage access';
  end if;
end;
$$;
rollback;
select 'support_ticket_private_attachments PASS' as result;

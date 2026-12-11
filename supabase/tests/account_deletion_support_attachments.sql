-- Run after 20261113001600_account_deletion_support_attachments.sql.
-- The fixture proves a resolved support case's private image is staged before
-- its metadata can cascade, and that an upload cannot land after confirmation.
begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, confirmed_at,
  email_confirmed_at, last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token, email_change_token_new
) values (
  '00000000-0000-0000-0000-000000009971',
  'deletion-support-attachment@example.test', 'test-password-hash',
  pg_catalog.now(), pg_catalog.now(), pg_catalog.now(), pg_catalog.now(),
  pg_catalog.now(), '[]'::jsonb, '{}'::jsonb, '{}'::jsonb, null, null, null
);

update cosign_private.support_attachment_policy
set enabled = true,
    retention_days = 1,
    cleanup_ready = true,
    approved_by = '00000000-0000-0000-0000-000000009971',
    approved_at = pg_catalog.now()
where singleton;

select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000009971', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009971","role":"authenticated"}', true);

do $$
declare
  v_ticket uuid;
begin
  select ticket_id into v_ticket
  from public.create_support_ticket(
    '00000000-0000-0000-0000-000000009972', 'technical',
    'Private attachment deletion', 'Disposable migration regression.', 'iOS QA'
  );
  perform pg_catalog.set_config('cosign.test.support_attachment_ticket', v_ticket::text, true);
end;
$$;

insert into cosign_private.support_ticket_attachments (
  id, ticket_id, requester_user_id, request_id, object_name, content_type,
  expected_bytes, consented_at, intent_expires_at
) values (
  '00000000-0000-0000-0000-000000009974',
  current_setting('cosign.test.support_attachment_ticket')::uuid,
  '00000000-0000-0000-0000-000000009971',
  '00000000-0000-0000-0000-000000009973',
  current_setting('cosign.test.support_attachment_ticket') || '/00000000-0000-0000-0000-000000009973.jpg',
  'image/jpeg', 128, pg_catalog.now(), pg_catalog.now() + interval '10 minutes'
);

set local role authenticated;
do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009971';
  v_ticket uuid := current_setting('cosign.test.support_attachment_ticket')::uuid;
  v_object_name text := v_ticket::text || '/00000000-0000-0000-0000-000000009973.jpg';
begin
  if cosign_private.can_upload_support_attachment(v_object_name) is not true then
    raise exception 'valid pre-confirmation support upload was unexpectedly blocked';
  end if;
  insert into storage.objects (bucket_id, name, owner_id, metadata)
  values (
    'private-support-attachments', v_object_name, v_owner::text,
    '{"mimetype":"image/jpeg"}'::jsonb
  );
end;
$$;
reset role;

update cosign_private.support_tickets
  set status = 'resolved'
  where id = current_setting('cosign.test.support_attachment_ticket')::uuid;

select pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
  'sub', '00000000-0000-0000-0000-000000009971',
  'role', 'authenticated',
  'auth_time', pg_catalog.floor(pg_catalog.date_part('epoch', pg_catalog.clock_timestamp()))::bigint,
  'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
    'method', 'password',
    'timestamp', pg_catalog.floor(pg_catalog.date_part('epoch', pg_catalog.clock_timestamp()))::bigint
  ))
)::text, true);
set local role authenticated;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009971';
  v_ticket uuid := current_setting('cosign.test.support_attachment_ticket')::uuid;
  v_object_name text := v_ticket::text || '/00000000-0000-0000-0000-000000009973.jpg';
  v_status jsonb;
  v_now bigint := pg_catalog.floor(
    pg_catalog.date_part('epoch', pg_catalog.clock_timestamp())
  )::bigint;
begin

  v_status := public.request_my_account_deletion(
    '00000000-0000-0000-0000-000000009975'
  );
  if v_status #>> '{request,status}' <> 'requested' then
    raise exception 'synthetic deletion request was not created';
  end if;

  perform pg_catalog.set_config('request.jwt.claims', pg_catalog.jsonb_build_object(
    'sub', v_owner, 'role', 'authenticated', 'auth_time', v_now,
    'amr', pg_catalog.jsonb_build_array(pg_catalog.jsonb_build_object(
      'method', 'password', 'timestamp', v_now
    ))
  )::text, true);
  v_status := public.confirm_my_account_deletion(
    '00000000-0000-0000-0000-000000009975', 'DELETE MY COSIGN ACCOUNT'
  );
  if v_status #>> '{request,status}' <> 'confirmed_pending_review' then
    raise exception 'deletion confirmation did not remain reversible';
  end if;
end;
$$;
reset role;

do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009971';
  v_ticket uuid := current_setting('cosign.test.support_attachment_ticket')::uuid;
  v_object_name text := v_ticket::text || '/00000000-0000-0000-0000-000000009973.jpg';
begin
  if not exists (
    select 1 from cosign_private.account_deletion_storage_manifest manifest
    where manifest.request_id = '00000000-0000-0000-0000-000000009975'
      and manifest.owner_user_id = v_owner
      and manifest.bucket_id = 'private-support-attachments'
      and manifest.object_name = v_object_name
      and manifest.cleanup_state = 'pending_retention_approval'
  ) then
    raise exception 'private support screenshot was not staged for later approved cleanup';
  end if;

  if exists (
    select 1 from cosign_private.account_lifecycle_policy_control control
    where control.singleton and control.deletion_execution_enabled
  ) then
    raise exception 'the regression unexpectedly enabled account erasure';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  v_owner constant uuid := '00000000-0000-0000-0000-000000009971';
  v_ticket uuid := current_setting('cosign.test.support_attachment_ticket')::uuid;
  v_object_name text := v_ticket::text || '/00000000-0000-0000-0000-000000009973.jpg';
begin
  if cosign_private.can_upload_support_attachment(v_object_name) is not false then
    raise exception 'support uploads remained authorized during deletion review';
  end if;

  begin
    insert into storage.objects (bucket_id, name, owner_id, metadata)
    values (
      'private-support-attachments',
      v_ticket::text || '/00000000-0000-0000-0000-000000009976.jpg',
      v_owner::text, '{"mimetype":"image/jpeg"}'::jsonb
    );
    raise exception 'support upload completed after deletion confirmation';
  exception when others then
    if sqlerrm <> 'support_attachment_account_deletion_active' then
      raise;
    end if;
  end;
end;
$$;

reset role;
rollback;
select 'account_deletion_support_attachments PASS' as result;

begin;

insert into auth.users (
  id, email, encrypted_password, created_at, updated_at, confirmed_at,
  last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token, email_change_token_new
) values
  ('00000000-0000-0000-0000-000000001101', 'owner@example.test', 'secret-password-hash', now(), now(), now(), now(),
    '[{"provider":"google","identity_data":{"email":"owner@example.test"}}]'::jsonb,
    '{"private":"owner metadata"}'::jsonb, '{"provider_token":"secret"}'::jsonb,
    'recovery-secret', 'confirmation-secret', 'email-change-secret'),
  ('00000000-0000-0000-0000-000000001102', 'other@example.test', 'other-password-hash', now(), now(), now(), now(),
    '[]'::jsonb, '{}'::jsonb, '{}'::jsonb, null, null, null),
  ('00000000-0000-0000-0000-000000001103', 'brand-owner@example.test', 'brand-password-hash', now(), now(), now(), now(),
    '[]'::jsonb, '{"private":"brand owner metadata"}'::jsonb, '{}'::jsonb, null, null, null);

insert into public.profiles (
  id, kind, handle, display_name, owner_user_id
) values
  ('00000000-0000-0000-0000-000000001111', 'creator', 'owner-qa', 'Owner QA',
    '00000000-0000-0000-0000-000000001101'),
  ('00000000-0000-0000-0000-000000001112', 'creator', 'other-qa', 'Other QA',
    '00000000-0000-0000-0000-000000001102');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('00000000-0000-0000-0000-000000001113', 'brand', 'brand-owner-qa', 'Brand Owner QA',
  '00000000-0000-0000-0000-000000001103');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('00000000-0000-0000-0000-000000001101', '00000000-0000-0000-0000-000000001111', 'complete'),
  ('00000000-0000-0000-0000-000000001102', '00000000-0000-0000-0000-000000001112', 'complete');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches, creative_signature, work_example_urls
) values
  ('00000000-0000-0000-0000-000000001111', 'Owner experience', '{ugc}', '{beauty}', '{storytelling}', '{https://owner.example.test/work}'),
  ('00000000-0000-0000-0000-000000001112', 'Other experience', '{ugc}', '{fitness}', '{reviews}', '{https://other.example.test/work}');
insert into public.brand_workspaces (id, profile_id, created_by_user_id, contact_email)
values ('00000000-0000-0000-0000-000000001114', '00000000-0000-0000-0000-000000001113',
  '00000000-0000-0000-0000-000000001103', 'private-brand-contact@example.test');
insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  latest_version, published_version, published_at, created_by_user_id, create_request_id
) values (
  '00000000-0000-0000-0000-000000001121', '00000000-0000-0000-0000-000000001114',
  'ugc', 'public', 'draft', 'closed', 2, null, null,
  '00000000-0000-0000-0000-000000001103', '00000000-0000-0000-0000-000000001122'
);
insert into public.campaign_versions (campaign_id, version, kind, title, brief)
values
  ('00000000-0000-0000-0000-000000001121', 1, 'ugc', 'Published brief', 'The brief available to applicants.'),
  ('00000000-0000-0000-0000-000000001121', 2, 'ugc', 'Unpublished draft', 'PRIVATE UNPUBLISHED BRIEF');
update public.campaigns
set state = 'published', application_intake = 'open', published_version = 1, published_at = now()
where id = '00000000-0000-0000-0000-000000001121';
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, pitch
) values
  ('00000000-0000-0000-0000-000000001123', '00000000-0000-0000-0000-000000001121', 1,
    '00000000-0000-0000-0000-000000001101', '00000000-0000-0000-0000-000000001111', 'My own application pitch'),
  ('00000000-0000-0000-0000-000000001124', '00000000-0000-0000-0000-000000001121', 1,
    '00000000-0000-0000-0000-000000001102', '00000000-0000-0000-0000-000000001112', 'PRIVATE COUNTERPART APPLICANT PITCH');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle, state
) values (
  '00000000-0000-0000-0000-000000001121',
  '00000000-0000-0000-0000-000000001101',
  'instagram', 'provider-account-secret-opaque', '@ownerqa', 'authorization_pending'
);
insert into public.profile_media_records (
  profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at
) values (
  '00000000-0000-0000-0000-000000001111', 'creator',
  '00000000-0000-0000-0000-000000001101', 'public-profile-media',
  'public-profile-media/00000000-0000-0000-0000-000000001111/avatar.webp', now()
);
insert into storage.objects (bucket_id, name, owner_id, metadata)
values ('public-profile-media', '00000000-0000-0000-0000-000000001111/avatar.webp',
  '00000000-0000-0000-0000-000000001101', '{"mimetype":"image/webp"}'::jsonb);

select pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000001101', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.auth_time',
  pg_catalog.date_part('epoch', pg_catalog.now())::bigint::text, true);
set local role authenticated;

do $$
declare
  v_export jsonb;
  v_export_retry jsonb;
  v_status jsonb;
  v_request jsonb;
  v_request_retry jsonb;
  v_cancel jsonb;
  v_stale_request_id uuid := '00000000-0000-0000-0000-000000001131';
  v_second_request_id uuid := '00000000-0000-0000-0000-000000001132';
  v_duplicate_request_id uuid := '00000000-0000-0000-0000-000000001133';
begin
  v_export := public.export_my_account_data('00000000-0000-0000-0000-000000001130');
  v_export_retry := public.export_my_account_data('00000000-0000-0000-0000-000000001130');
  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-10-22.v1'
      or v_export #>> '{account,email}' <> 'owner@example.test' then
    raise exception 'account export is missing its own account metadata';
  end if;
  if v_export_retry ->> 'request_id' <> v_export ->> 'request_id'
      or v_export_retry #>> '{account,email}' <> 'owner@example.test' then
    raise exception 'account export retry did not replay the same owner-scoped request';
  end if;
  if pg_catalog.jsonb_array_length(v_export #> '{data,profiles}') <> 1
      or pg_catalog.jsonb_array_length(v_export #> '{data,creator_profile_details}') <> 1 then
    raise exception 'account export did not isolate owned profile rows';
  end if;
  if pg_catalog.jsonb_array_length(v_export #> '{data,campaigns}') <> 1
      or pg_catalog.jsonb_array_length(v_export #> '{data,campaign_versions}') <> 1
      or v_export #>> '{data,campaign_versions,0,title}' <> 'Published brief'
      or pg_catalog.jsonb_array_length(v_export #> '{data,applications}') <> 1 then
    raise exception 'campaign export included unpublished or counterpart applicant data';
  end if;
  if (v_export #> '{data,campaigns,0}') ? 'created_by_user_id'
      or (v_export #> '{data,campaigns,0}') ? 'brand_workspace_id'
      or v_export::text like '%PRIVATE UNPUBLISHED BRIEF%'
      or v_export::text like '%PRIVATE COUNTERPART APPLICANT PITCH%'
      or v_export::text like '%private-brand-contact@example.test%' then
    raise exception 'campaign export exposed owner, private draft, applicant, or workspace contact data';
  end if;
  if (v_export #> '{data,applications,0}') ? 'creator_user_id'
      or (v_export #> '{data,applications,0}') ? 'creator_profile_id' then
    raise exception 'own application export included unnecessary account identifiers';
  end if;
  if v_export::text like '%other@example.test%'
      or v_export::text like '%Other QA%'
      or v_export::text like '%secret-password-hash%'
      or v_export::text like '%provider-account-secret-opaque%'
      or v_export::text like '%owner metadata%'
      or v_export::text like '%recovery-secret%' then
    raise exception 'account export included another user or an excluded secret';
  end if;
  if pg_catalog.jsonb_array_length(v_export #> '{data,creator_social_accounts}') <> 1
      or (v_export #> '{data,creator_social_accounts,0}') ? 'provider_account_id' then
    raise exception 'account export did not filter provider account identifiers';
  end if;

  v_status := public.get_my_account_deletion_status();
  if v_status ->> 'deletion_execution_enabled' <> 'false'
      or v_status ->> 'review_required' <> 'true'
      or v_status ->> 'policy_approved' <> 'false'
      or pg_catalog.jsonb_array_length(v_status -> 'outstanding_checks') < 1 then
    raise exception 'deletion policy did not fail closed';
  end if;

  v_request := public.request_my_account_deletion(v_stale_request_id);
  if v_request #>> '{request,status}' <> 'requested' then
    raise exception 'deletion request did not enter requested state';
  end if;
  v_request := public.request_my_account_deletion(v_stale_request_id);
  if v_request #>> '{request,status}' <> 'requested' then
    raise exception 'deletion request retry was not idempotent';
  end if;

  -- A second account cannot read or transition the first account's request.
  perform pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000001102', true);
  v_status := public.get_my_account_deletion_status();
  if v_status -> 'request' is distinct from 'null'::jsonb then
    raise exception 'deletion status exposed another account’s request';
  end if;
  v_export_retry := public.export_my_account_data('00000000-0000-0000-0000-000000001130');
  if v_export_retry #>> '{account,email}' <> 'other@example.test'
      or v_export_retry::text like '%owner@example.test%' then
    raise exception 'reused export request ID crossed account boundaries';
  end if;
  begin
    perform public.confirm_my_account_deletion(v_stale_request_id, 'DELETE MY COSIGN ACCOUNT');
    raise exception 'another account confirmed the deletion request';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.cancel_my_account_deletion(v_stale_request_id);
    raise exception 'another account cancelled the deletion request';
  exception when insufficient_privilege then null;
  end;
  perform pg_catalog.set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000001101', true);

  begin
    perform public.request_my_account_deletion(v_duplicate_request_id);
    raise exception 'a second open deletion request unexpectedly started';
  exception when unique_violation then null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.auth_time',
    (pg_catalog.date_part('epoch', pg_catalog.now() - interval '11 minutes')::bigint)::text, true);
  begin
    perform public.confirm_my_account_deletion(
      v_stale_request_id, 'DELETE MY COSIGN ACCOUNT'
    );
    raise exception 'stale authentication unexpectedly confirmed deletion';
  exception when insufficient_privilege then
    null;
  end;

  perform pg_catalog.set_config('request.jwt.claim.auth_time',
    pg_catalog.date_part('epoch', pg_catalog.now())::bigint::text, true);
  v_request := public.confirm_my_account_deletion(
    v_stale_request_id, 'DELETE MY COSIGN ACCOUNT'
  );
  if v_request #>> '{request,status}' <> 'confirmed_pending_review'
      or v_request ->> 'deletion_execution_enabled' <> 'false' then
    raise exception 'confirmation did not remain safely queued for review';
  end if;
  v_request_retry := public.confirm_my_account_deletion(
    v_stale_request_id, 'DELETE MY COSIGN ACCOUNT'
  );
  if v_request_retry #>> '{request,status}' <> 'confirmed_pending_review' then
    raise exception 'confirmation retry did not return the committed state';
  end if;
  v_cancel := public.cancel_my_account_deletion(v_stale_request_id);
  if v_cancel #>> '{request,status}' <> 'cancelled' then
    raise exception 'confirmed request could not be cancelled';
  end if;
  v_cancel := public.cancel_my_account_deletion(v_stale_request_id);
  if v_cancel #>> '{request,status}' <> 'cancelled' then
    raise exception 'cancellation retry did not return the committed state';
  end if;
  v_request := public.request_my_account_deletion(v_second_request_id);
  if v_request #>> '{request,request_id}' <> v_second_request_id::text
      or v_request #>> '{request,status}' <> 'requested' then
    raise exception 'a new request could not start after cancellation';
  end if;
end;
$$;

reset role;

do $$
begin
  if not exists (
    select 1 from auth.users
    where id = '00000000-0000-0000-0000-000000001101'
  ) then
    raise exception 'confirmation unexpectedly deleted the Auth user';
  end if;
  if (select count(*) from storage.objects
      where owner_id = '00000000-0000-0000-0000-000000001101') <> 1 then
    raise exception 'confirmation unexpectedly deleted Storage content';
  end if;
  if (select count(*) from cosign_private.account_deletion_storage_manifest
      where request_id = '00000000-0000-0000-0000-000000001131'
        and cleanup_state = 'pending_retention_approval') <> 1 then
    raise exception 'confirmation did not stage the owned Storage object for review';
  end if;
  if (select count(*) from public.audit_events
      where subject_type = 'account_deletion_request'
        and subject_id = '00000000-0000-0000-0000-000000001131'
        and action in ('account_deletion_requested', 'account_deletion_confirmed', 'account_deletion_cancelled')
        and (select pg_catalog.count(*) from pg_catalog.jsonb_object_keys(details)) = 1) <> 3 then
    raise exception 'deletion audit events should be content-free and state-only';
  end if;
  if (select count(*) from public.audit_events
      where actor_user_id = '00000000-0000-0000-0000-000000001101'
        and subject_type = 'account_deletion_request'
        and subject_id = '00000000-0000-0000-0000-000000001132'
        and action = 'account_deletion_requested') <> 1 then
    raise exception 'new deletion request after cancellation was not recorded exactly once';
  end if;
  if (select count(*) from public.audit_events
      where actor_user_id = '00000000-0000-0000-0000-000000001101'
        and action = 'account_data_export_requested'
        and subject_id = '00000000-0000-0000-0000-000000001130') <> 1 then
    raise exception 'export retry created more than one audit receipt';
  end if;
end;
$$;

rollback;

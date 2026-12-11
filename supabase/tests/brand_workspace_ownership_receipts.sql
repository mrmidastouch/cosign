begin;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e4e0000-0000-4000-8000-000000000001', 'workspace-primary@example.test', now()),
  ('8e4e0000-0000-4000-8000-000000000002', 'workspace-successor@example.test', now()),
  ('8e4e0000-0000-4000-8000-000000000003', 'workspace-co-owner@example.test', now()),
  ('8e4e0000-0000-4000-8000-000000000004', 'workspace-unverified@example.test', null);

do $$
declare
  v_primary uuid := '8e4e0000-0000-4000-8000-000000000001';
  v_target uuid := '8e4e0000-0000-4000-8000-000000000002';
  v_coowner uuid := '8e4e0000-0000-4000-8000-000000000003';
  v_unverified uuid := '8e4e0000-0000-4000-8000-000000000004';
  v_profile uuid := gen_random_uuid();
  v_workspace uuid := gen_random_uuid();
  v_request uuid := gen_random_uuid();
  v_now bigint := extract(epoch from now())::bigint;
  v_receipt record;
  v_options record;
begin
  insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
    values (v_profile, 'brand', 'brand_transfer_receipt_fixture', 'Disposable Brand', v_primary, now());
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
    values (v_workspace, v_profile, v_primary);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace, v_primary, 'owner'), (v_workspace, v_target, 'member'),
      (v_workspace, v_coowner, 'owner'), (v_workspace, v_unverified, 'member');
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    values ('brand-public-media', v_profile::text || '/logo.png', v_primary::text, '{"mimetype":"image/png"}');
  insert into public.profile_media_records (profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at)
    values (v_profile, 'brand', v_primary, 'brand-public-media',
      'brand-public-media/' || v_profile::text || '/logo.png', now());

  perform set_config('request.jwt.claim.sub', v_primary::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_primary, 'amr',
    jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now - 601)))::text, true);
  select * into strict v_options from public.get_brand_workspace_ownership_options(v_workspace);
  if v_options.primary_owner_user_id <> v_primary or not (v_target = any(v_options.eligible_target_ids))
      or not (v_coowner = any(v_options.eligible_target_ids))
      or v_unverified = any(v_options.eligible_target_ids) then
    raise exception 'eligible teammate options leaked an unconfirmed account or missed a verified one';
  end if;
  begin
    perform public.transfer_brand_workspace_ownership(v_workspace, v_target, 1, v_request);
    raise exception 'stale authentication transferred the workspace';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_transfer_reauthentication_required' then raise; end if;
  end;
  if exists (select 1 from public.get_my_brand_workspace_transfer_receipt(v_workspace, v_target, 1, v_request)) then
    raise exception 'failed transfer returned a receipt';
  end if;

  perform set_config('request.jwt.claim.sub', v_coowner::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_coowner, 'amr',
    jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now)))::text, true);
  select * into strict v_options from public.get_brand_workspace_ownership_options(v_workspace);
  if v_options.primary_owner_user_id <> v_primary or cardinality(v_options.eligible_target_ids) <> 0 then
    raise exception 'co-owner received transfer authority';
  end if;
  begin
    perform public.set_brand_workspace_member_role(v_workspace, v_primary, 'member', 1, gen_random_uuid());
    raise exception 'ordinary role edit displaced the primary owner';
  exception when raise_exception then
    if sqlerrm <> 'brand_workspace_primary_owner_transfer_required' then raise; end if;
  end;
  begin
    perform public.remove_brand_workspace_member(v_workspace, v_primary, 1, gen_random_uuid());
    raise exception 'ordinary removal stranded the workspace';
  exception when raise_exception then
    if sqlerrm <> 'brand_workspace_primary_owner_transfer_required' then raise; end if;
  end;
  begin
    perform public.transfer_brand_workspace_ownership(v_workspace, v_target, 1, gen_random_uuid());
    raise exception 'co-owner transferred the workspace';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', v_primary::text, true);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_primary, 'amr',
    jsonb_build_array(jsonb_build_object('method', 'password', 'timestamp', v_now)))::text, true);
  begin
    perform public.transfer_brand_workspace_ownership(v_workspace, v_target, 2, v_request);
    raise exception 'stale target version transferred the workspace';
  exception when serialization_failure then null;
  end;
  begin
    perform public.transfer_brand_workspace_ownership(v_workspace, v_unverified, 1, gen_random_uuid());
    raise exception 'unconfirmed account became the primary owner';
  exception when insufficient_privilege then null;
  end;
  select * into strict v_receipt from public.transfer_brand_workspace_ownership(v_workspace, v_target, 1, v_request);
  if v_receipt.status <> 'transferred' or v_receipt.previous_owner_version <> 2 or v_receipt.new_owner_version <> 2
      or not exists (select 1 from public.profiles where id = v_profile and owner_user_id = v_target)
      or not exists (select 1 from public.brand_workspaces where id = v_workspace and created_by_user_id = v_target)
      or not exists (select 1 from public.brand_memberships where workspace_id = v_workspace
        and user_id = v_primary and role = 'member' and revoked_at is null)
      or cosign_private.can_read_registered_brand_media('brand-public-media', v_profile::text || '/logo.png') then
    raise exception 'successful handover did not move the workspace and Brand profile atomically';
  end if;
  perform set_config('request.jwt.claims', '{}', true);
  select * into strict v_receipt from public.get_my_brand_workspace_transfer_receipt(v_workspace, v_target, 1, v_request);
  if v_receipt.status <> 'already_transferred' or v_receipt.new_owner_user_id <> v_target then
    raise exception 'the original actor lost their receipt after demotion';
  end if;
  perform public.transfer_brand_workspace_ownership(v_workspace, v_target, 1, v_request);
  begin
    perform public.transfer_brand_workspace_ownership(v_workspace, v_target, 2, v_request);
    raise exception 'changed target version reused the transfer receipt';
  exception when unique_violation then null;
  end;
  if (select count(*) from public.audit_events where request_id = v_request and subject_id = v_workspace
    and action = 'brand_workspace_ownership_transferred') <> 1 then
    raise exception 'transfer retry duplicated its audit trail';
  end if;

  perform set_config('request.jwt.claim.sub', v_coowner::text, true);
  if exists (select 1 from public.get_my_brand_workspace_transfer_receipt(v_workspace, v_target, 1, v_request)) then
    raise exception 'another active owner saw the first owner’s receipt';
  end if;
  perform set_config('request.jwt.claim.sub', v_target::text, true);
  select * into strict v_options from public.get_brand_workspace_ownership_options(v_workspace);
  if v_options.primary_owner_user_id <> v_target
      or not (v_primary = any(v_options.eligible_target_ids))
      or not cosign_private.can_read_registered_brand_media('brand-public-media', v_profile::text || '/logo.png')
      or not exists (select 1 from storage.objects where bucket_id = 'brand-public-media'
        and name = v_profile::text || '/logo.png' and owner_id = v_primary::text) then
    raise exception 'the successor did not acquire owner controls and existing Brand media access';
  end if;
end;
$$;

rollback;
select 'brand_workspace_ownership_receipts PASS' as result;

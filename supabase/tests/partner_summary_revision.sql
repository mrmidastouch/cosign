-- Rollback-only coverage for the Partner summary snapshot and revision reads.
begin;

set local timezone = 'UTC';
select set_config('request.jwt.claim.sub', '', true);
select set_config('request.jwt.claim.aal', '', true);
select set_config('request.jwt.claim.role', '', true);
select set_config('request.jwt.claims', '', true);

do $$
declare
  v_snapshot constant regprocedure := 'public.get_my_partner_summary_snapshot()'::regprocedure;
  v_revision constant regprocedure := 'public.get_my_partner_summary_revision()'::regprocedure;
  v_function regprocedure;
begin
  if not exists (select from pg_catalog.pg_proc where oid = v_snapshot and prorettype = 'jsonb'::regtype and not proretset)
      or not exists (select from pg_catalog.pg_proc where oid = v_revision and prorettype = 'text'::regtype and not proretset) then
    raise exception 'Partner snapshot and revision must return scalar jsonb and text';
  end if;
  foreach v_function in array array[v_snapshot, v_revision] loop
    if has_function_privilege('anon', v_function, 'execute')
        or has_function_privilege('service_role', v_function, 'execute')
        or not has_function_privilege('authenticated', v_function, 'execute') then
      raise exception 'Unexpected Partner summary grants for %', v_function;
    end if;
  end loop;
  foreach v_function in array array[
    'cosign_private.partner_summary_projection(uuid)'::regprocedure,
    'cosign_private.partner_summary_revision(jsonb)'::regprocedure
  ] loop
    if has_function_privilege('anon', v_function, 'execute')
        or has_function_privilege('service_role', v_function, 'execute')
        or has_function_privilege('authenticated', v_function, 'execute') then
      raise exception 'Partner summary projection helper is callable by an API role: %', v_function;
    end if;
  end loop;
end;
$$;

insert into auth.users (id, email, email_confirmed_at) values
  ('8f600000-0000-0000-0000-000000000001', 'summary-revision-partner@example.test', now()),
  ('8f600000-0000-0000-0000-000000000002', 'summary-revision-manager@example.test', now()),
  ('8f600000-0000-0000-0000-000000000003', 'summary-revision-brand@example.test', now()),
  ('8f600000-0000-0000-0000-000000000004', 'summary-revision-other-brand@example.test', now());
insert into cosign_private.staff_accounts (user_id)
values ('8f600000-0000-0000-0000-000000000002');
insert into cosign_private.staff_capabilities (user_id, capability)
values ('8f600000-0000-0000-0000-000000000002', 'staff_access:manage');
insert into cosign_private.partner_accounts (user_id, granted_by_user_id)
values ('8f600000-0000-0000-0000-000000000001', '8f600000-0000-0000-0000-000000000002');

insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('8f600000-0000-0000-0000-000000000103', 'brand', 'summary_revision_brand', 'Assigned Summary Brand',
    '8f600000-0000-0000-0000-000000000003'),
  ('8f600000-0000-0000-0000-000000000104', 'brand', 'summary_revision_other_brand', 'Unrelated Summary Brand',
    '8f600000-0000-0000-0000-000000000004');
insert into public.brand_workspaces (id, profile_id, created_by_user_id) values
  ('8f600000-0000-0000-0000-000000000203', '8f600000-0000-0000-0000-000000000103',
    '8f600000-0000-0000-0000-000000000003'),
  ('8f600000-0000-0000-0000-000000000204', '8f600000-0000-0000-0000-000000000104',
    '8f600000-0000-0000-0000-000000000004');
insert into public.brand_memberships (workspace_id, user_id, role) values
  ('8f600000-0000-0000-0000-000000000203', '8f600000-0000-0000-0000-000000000003', 'owner'),
  ('8f600000-0000-0000-0000-000000000204', '8f600000-0000-0000-0000-000000000004', 'owner');
insert into cosign_private.partner_brand_assignments (
  partner_user_id, brand_workspace_id, relationship_kind, assigned_by_user_id
) values (
  '8f600000-0000-0000-0000-000000000001', '8f600000-0000-0000-0000-000000000203', 'referred',
  '8f600000-0000-0000-0000-000000000002'
);

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, created_by_user_id, create_request_id, created_at
) values
  ('8f600000-0000-0000-0000-000000000303', '8f600000-0000-0000-0000-000000000203', 'ugc', 'invite_only',
    'draft', '8f600000-0000-0000-0000-000000000003', '8f600000-0000-0000-0000-000000000403', '2026-11-20 12:00:00+00'),
  ('8f600000-0000-0000-0000-000000000304', '8f600000-0000-0000-0000-000000000204', 'ugc', 'invite_only',
    'draft', '8f600000-0000-0000-0000-000000000004', '8f600000-0000-0000-0000-000000000404', '2026-11-21 12:00:00+00');
insert into public.campaign_versions (campaign_id, version, kind, title, brief, flat_pay_minor, currency_code) values
  ('8f600000-0000-0000-0000-000000000303', 1, 'ugc', 'Assigned original title',
    'Private description for the assigned campaign.', 10000, 'USD'),
  ('8f600000-0000-0000-0000-000000000304', 1, 'ugc', 'Unrelated original title',
    'Private description for the unrelated campaign.', 15000, 'USD');

select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claim.aal', 'aal1', true);
set local role authenticated;
do $$
declare
  v_revision text := public.get_my_partner_summary_revision();
begin
  if v_revision is null or v_revision !~ '^[0-9a-f]{64}$'
      or public.get_my_partner_summary_revision() is distinct from v_revision then
    raise exception 'Unchanged Partner summary did not produce a stable lowercase SHA-256 revision';
  end if;
  perform set_config('TimeZone', 'America/Los_Angeles', true);
  if public.get_my_partner_summary_revision() is distinct from v_revision then
    raise exception 'The caller time zone changed the Partner summary revision';
  end if;
  perform set_config('TimeZone', 'UTC', true);
  perform set_config('cosign.test.partner_summary_revision_initial', v_revision, true);
end;
$$;
reset role;

do $$
begin
  if exists (select 1 from public.audit_events
      where actor_user_id = '8f600000-0000-0000-0000-000000000001') then
    raise exception 'Revision-only polling wrote a Partner audit event';
  end if;
end;
$$;

set local role authenticated;
do $$
declare
  v_revision text := current_setting('cosign.test.partner_summary_revision_initial');
  v_snapshot jsonb := public.get_my_partner_summary_snapshot();
  v_legacy_shape jsonb := jsonb_build_object(
    'brands', jsonb_build_array(jsonb_build_object(
      'workspace_id', '8f600000-0000-0000-0000-000000000203'::uuid,
      'brand_name', 'Assigned Summary Brand', 'relationship_kind', 'referred'
    )),
    'campaigns', jsonb_build_array(jsonb_build_object(
      'campaign_id', '8f600000-0000-0000-0000-000000000303'::uuid,
      'workspace_id', '8f600000-0000-0000-0000-000000000203'::uuid,
      'brand_name', 'Assigned Summary Brand', 'campaign_title', 'Assigned original title',
      'campaign_kind', 'ugc', 'campaign_state', 'draft', 'visibility', 'invite_only',
      'created_at', '2026-11-20 12:00:00+00'::timestamptz, 'published_at', null
    ))
  );
begin
  if v_snapshot is distinct from v_legacy_shape || jsonb_build_object('revision', v_revision) then
    raise exception 'Partner snapshot changed the display shape or exposed unassigned or private fields';
  end if;
  perform set_config('cosign.test.partner_summary_legacy_shape', v_legacy_shape::text, true);
end;
$$;
reset role;
do $$
begin
  if (select count(*) from public.audit_events
      where actor_user_id = '8f600000-0000-0000-0000-000000000001') <> 1
      or not exists (select 1 from public.audit_events where action = 'cosign_partner_summary_read'
        and actor_user_id = '8f600000-0000-0000-0000-000000000001'
        and subject_id = actor_user_id and subject_type = 'cosign_partner_account'
        and details = '{"brand_count":1,"campaign_count":1}'::jsonb) then
    raise exception 'One snapshot must write one existing Partner summary audit';
  end if;
end;
$$;

set local role authenticated;
do $$
begin
  if public.get_my_partner_summary() is distinct from current_setting('cosign.test.partner_summary_legacy_shape')::jsonb then
    raise exception 'Legacy Partner summary shape changed';
  end if;
end;
$$;
reset role;

-- Private values are edited in-place on a single draft, preserving its order.
select set_config('request.jwt.claim.sub', '', true);
update public.campaign_versions set brief = 'Changed private brief', flat_pay_minor = 13400
where campaign_id = '8f600000-0000-0000-0000-000000000303';
update public.campaign_versions set title = 'Unrelated changed title'
where campaign_id = '8f600000-0000-0000-0000-000000000304';
update public.profiles set display_name = 'Unrelated renamed Brand'
where id = '8f600000-0000-0000-0000-000000000104';

select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
begin
  if public.get_my_partner_summary_revision() is distinct from current_setting('cosign.test.partner_summary_revision_initial') then
    raise exception 'A private or unrelated workspace change altered the Partner revision';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', true);
update public.campaign_versions set title = 'Assigned changed title'
where campaign_id = '8f600000-0000-0000-0000-000000000303';
select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_revision text := public.get_my_partner_summary_revision();
begin
  if v_revision is null or v_revision = current_setting('cosign.test.partner_summary_revision_initial') then
    raise exception 'Visible campaign title change did not advance the Partner revision';
  end if;
  perform set_config('cosign.test.partner_summary_revision_titled', v_revision, true);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', true);
update public.campaigns set state = 'pending_checks'
where id = '8f600000-0000-0000-0000-000000000303';
select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare
  v_revision text := public.get_my_partner_summary_revision();
  v_snapshot jsonb := public.get_my_partner_summary_snapshot();
begin
  if v_revision is null or v_revision = current_setting('cosign.test.partner_summary_revision_titled')
      or v_snapshot ->> 'revision' is distinct from v_revision
      or v_snapshot #>> '{campaigns,0,campaign_title}' is distinct from 'Assigned changed title'
      or v_snapshot #>> '{campaigns,0,campaign_state}' is distinct from 'pending_checks' then
    raise exception 'The new campaign state and title were not delivered under a new revision';
  end if;
  perform set_config('cosign.test.partner_summary_revision_lifecycle', v_revision, true);
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000002', true);
select set_config('request.jwt.claim.aal', 'aal2', true);
set local role authenticated;
select * from public.set_cosign_partner_brand_assignment(
  '8f600000-0000-0000-0000-000000000001', '8f600000-0000-0000-0000-000000000203', 'referred', false,
  '8f600000-0000-0000-0000-000000000501'
);
select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000001', true);
select set_config('request.jwt.claim.aal', 'aal1', true);
do $$
declare
  v_revision text := public.get_my_partner_summary_revision();
begin
  if v_revision is null or v_revision = current_setting('cosign.test.partner_summary_revision_lifecycle')
      or public.get_my_partner_summary_snapshot() is distinct from jsonb_build_object(
        'revision', v_revision, 'brands', '[]'::jsonb, 'campaigns', '[]'::jsonb
      ) then
    raise exception 'Removing the assignment did not clear the visible summary and its old revision';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '8f600000-0000-0000-0000-000000000002', true);
select set_config('request.jwt.claim.aal', 'aal2', true);
select * from public.set_cosign_partner_access(
  '8f600000-0000-0000-0000-000000000001', false, '8f600000-0000-0000-0000-000000000502'
);
do $$
declare
  v_actor uuid;
begin
  foreach v_actor in array array[
    '8f600000-0000-0000-0000-000000000001'::uuid, '8f600000-0000-0000-0000-000000000004'::uuid
  ] loop
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    perform set_config('request.jwt.claim.aal', 'aal1', true);
    begin
      perform public.get_my_partner_summary_revision();
      raise exception 'Revoked or ordinary account read a Partner revision';
    exception when insufficient_privilege then null;
    end;
    begin
      perform public.get_my_partner_summary_snapshot();
      raise exception 'Revoked or ordinary account read a Partner snapshot';
    exception when insufficient_privilege then null;
    end;
  end loop;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'cosign_partner_summary_read'
        and actor_user_id = '8f600000-0000-0000-0000-000000000001') <> 4
      or (select count(*) from public.audit_events
        where actor_user_id = '8f600000-0000-0000-0000-000000000001') <> 4 then
    raise exception 'Only three snapshots and one legacy read should have been audited';
  end if;
end;
$$;

rollback;
select 'PASS Partner summary revision, privacy, audit, and active role fences' as result;

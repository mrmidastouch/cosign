-- Run after the ordered campaign migrations in a disposable database.
begin;
set constraints all deferred;
select set_config('request.jwt.claim.sub', '', true);

insert into auth.users (id, email) values
  ('ca130000-0000-4000-8000-000000000001', 'evidence-reporter@example.test'),
  ('ca130000-0000-4000-8000-000000000002', 'evidence-brand@example.test'),
  ('ca130000-0000-4000-8000-000000000003', 'evidence-reviewer@example.test'),
  ('ca130000-0000-4000-8000-000000000004', 'evidence-revoked@example.test'),
  ('ca130000-0000-4000-8000-000000000005', 'evidence-staff-without-review@example.test');

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('ca130000-0000-4000-8000-000000000010', 'brand', 'staff-evidence-fixture',
  'Disposable Evidence Brand', 'ca130000-0000-4000-8000-000000000002', now());
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('ca130000-0000-4000-8000-000000000011', 'ca130000-0000-4000-8000-000000000010',
  'ca130000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('ca130000-0000-4000-8000-000000000011', 'ca130000-0000-4000-8000-000000000002', 'owner');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id
) values (
  'ca130000-0000-4000-8000-000000000020', 'ca130000-0000-4000-8000-000000000011',
  'ugc', 'public', 3, 'ca130000-0000-4000-8000-000000000002', 'ca130000-0000-4000-8000-000000000020'
), (
  'ca130000-0000-4000-8000-000000000021', 'ca130000-0000-4000-8000-000000000011',
  'ugc', 'invite_only', 1, 'ca130000-0000-4000-8000-000000000002', 'ca130000-0000-4000-8000-000000000021'
);
insert into public.campaign_versions (campaign_id, version, kind, title, brief, requirements, commission_terms) values
  ('ca130000-0000-4000-8000-000000000020', 1, 'ugc', 'Reported campaign title',
    'Reported published brief.', 'Requirements outside the evidence contract', 'Unreturned terms'),
  ('ca130000-0000-4000-8000-000000000020', 2, 'ugc', 'New published title', 'Newer published brief.', null, null),
  ('ca130000-0000-4000-8000-000000000020', 3, 'ugc', 'Internal draft edit', 'Internal draft brief.', null, null),
  ('ca130000-0000-4000-8000-000000000021', 1, 'ugc', 'Private campaign draft', 'Never published.', null, null);
insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
select 'ca130000-0000-4000-8000-000000000020', version, 'instagram', 'new_account'
from (values (1), (2)) as published(version);
update public.campaigns set state = 'published', published_version = 1, published_at = now()
where id = 'ca130000-0000-4000-8000-000000000020';

insert into cosign_private.staff_accounts (user_id, revoked_at) values
  ('ca130000-0000-4000-8000-000000000003', null),
  ('ca130000-0000-4000-8000-000000000004', now()),
  ('ca130000-0000-4000-8000-000000000005', null);
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('ca130000-0000-4000-8000-000000000003', 'creator_safety_reports:review'),
  ('ca130000-0000-4000-8000-000000000004', 'creator_safety_reports:review');

do $$
begin
  if has_function_privilege('anon', 'public.get_staff_safety_report_campaign_evidence(uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.get_staff_safety_report_campaign_evidence(uuid)', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.creator_safety_reports', 'select') then
    raise exception 'Staff campaign evidence has unexpected RPC or private table grants';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'ca130000-0000-4000-8000-000000000001', true);
set local role authenticated;
select set_config('cosign.test.reported_campaign_evidence', public.submit_content_safety_report(
  'campaign', 'ca130000-0000-4000-8000-000000000020', null, 1, 'other',
  'Disposable report details outside the evidence contract.', 'ca130000-0000-4000-8000-000000000030'
)::text, true);
select set_config('cosign.test.reported_profile_evidence', public.submit_content_safety_report(
  'profile', 'ca130000-0000-4000-8000-000000000010', null, null, 'other',
  'Disposable non-campaign report.', 'ca130000-0000-4000-8000-000000000031'
)::text, true);
reset role;
select set_config('request.jwt.claim.sub', '', true);

update public.campaigns set published_version = 2
where id = 'ca130000-0000-4000-8000-000000000020';

-- Model unavailable historical references without bypassing the submit RPC for the valid report.
insert into cosign_private.creator_safety_reports (
  id, request_id, reporter_user_id, target_user_id, category, content_kind, content_id, content_version
) select report_id, report_id, 'ca130000-0000-4000-8000-000000000001',
  'ca130000-0000-4000-8000-000000000002', 'other', 'campaign', campaign_id, version
from (values
  ('ca130000-0000-4000-8000-000000000040'::uuid, 'ca130000-0000-4000-8000-000000000020'::uuid, 3),
  ('ca130000-0000-4000-8000-000000000041'::uuid, 'ca130000-0000-4000-8000-000000000021'::uuid, 1),
  ('ca130000-0000-4000-8000-000000000042'::uuid, 'ca130000-0000-4000-8000-000000000099'::uuid, 1),
  ('ca130000-0000-4000-8000-000000000043'::uuid, 'ca130000-0000-4000-8000-000000000020'::uuid, 1)
) as unavailable(report_id, campaign_id, version);
update cosign_private.creator_safety_reports set details = 'Details removed after account deletion.'
where id = 'ca130000-0000-4000-8000-000000000043';

set local role authenticated;
do $$
declare
  v_context record;
  v_report_id uuid := current_setting('cosign.test.reported_campaign_evidence')::uuid;
begin
  for v_context in select * from (values
    ('ca130000-0000-4000-8000-000000000001', 'aal2', 'reporter'),
    ('ca130000-0000-4000-8000-000000000003', 'aal1', 'single-factor reviewer'),
    ('ca130000-0000-4000-8000-000000000004', 'aal2', 'revoked reviewer'),
    ('ca130000-0000-4000-8000-000000000005', 'aal2', 'staff without review capability')
  ) as denied(actor_id, aal, description) loop
    perform set_config('request.jwt.claim.sub', v_context.actor_id, true);
    perform set_config('request.jwt.claim.aal', v_context.aal, true);
    begin
      perform * from public.get_staff_safety_report_campaign_evidence(v_report_id);
      raise exception '% read private campaign evidence', v_context.description;
    exception when insufficient_privilege then
      if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
    end;
  end loop;
end;
$$;
reset role;

create function pg_temp.assert_pinned_staff_campaign_evidence()
returns void language plpgsql as $$
declare
  v_report_id uuid := current_setting('cosign.test.reported_campaign_evidence')::uuid;
  v_evidence jsonb;
begin
  select to_jsonb(evidence) into strict v_evidence
  from public.get_staff_safety_report_campaign_evidence(v_report_id) evidence;
  if v_evidence is distinct from jsonb_build_object(
    'report_id', v_report_id,
    'campaign_id', 'ca130000-0000-4000-8000-000000000020'::uuid,
    'published_version', 1,
    'title', 'Reported campaign title',
    'brief', 'Reported published brief.'
  ) then
    raise exception 'Staff evidence lost the exact v1 content or exposed fields outside its contract';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'ca130000-0000-4000-8000-000000000003', true);
select set_config('request.jwt.claim.aal', 'aal2', true);
set local role authenticated;
select pg_temp.assert_pinned_staff_campaign_evidence();
do $$
declare
  v_report_id uuid;
begin
  foreach v_report_id in array array[
    current_setting('cosign.test.reported_profile_evidence')::uuid,
    'ca130000-0000-4000-8000-000000000040'::uuid,
    'ca130000-0000-4000-8000-000000000041'::uuid,
    'ca130000-0000-4000-8000-000000000042'::uuid,
    'ca130000-0000-4000-8000-000000000043'::uuid,
    'ca130000-0000-4000-8000-000000000098'::uuid
  ] loop
    if exists (select from public.get_staff_safety_report_campaign_evidence(v_report_id)) then
      raise exception 'Unavailable or non-campaign report exposed evidence: %', v_report_id;
    end if;
  end loop;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', true);
update public.campaigns set state = 'filled_or_closed', visibility = 'invite_only'
where id = 'ca130000-0000-4000-8000-000000000020';
select set_config('request.jwt.claim.sub', 'ca130000-0000-4000-8000-000000000003', true);
set local role authenticated;
select pg_temp.assert_pinned_staff_campaign_evidence();
reset role;

do $$
declare
  v_report_id uuid := current_setting('cosign.test.reported_campaign_evidence')::uuid;
begin
  if (select count(*) from public.audit_events
      where action = 'creator_safety_report_campaign_evidence_read') <> 2
      or (select count(*) from public.audit_events
          where action = 'creator_safety_report_campaign_evidence_read'
            and actor_user_id = 'ca130000-0000-4000-8000-000000000003'
            and subject_type = 'creator_safety_report' and subject_id = v_report_id
            and details = '{"published_version":1}'::jsonb) <> 2 then
    raise exception 'Only successful evidence reads should audit the exact Staff actor, report, and version';
  end if;
end;
$$;

rollback;
select 'staff_safety_report_campaign_evidence PASS' as result;

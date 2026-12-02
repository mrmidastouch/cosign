-- Run after the assignment-scoped inbox, applicant detail, and applicant queue
-- migrations. The local fixture proves campaign and role boundaries across the
-- Brand deal/applicant read and write routes; all writes roll back.
begin;

select set_config('cosign.test.member_scope_workspace', workspace.id::text, true)
from public.brand_workspaces workspace
where workspace.created_by_user_id = '00000000-0000-0000-0000-000000000006'
  and exists (
    select 1 from public.campaigns campaign
    where campaign.brand_workspace_id = workspace.id
      and campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001'
  );
select set_config('cosign.test.member_scope_campaign', campaign.id::text, true)
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.member_scope_deal', deal.id::text, true)
from public.deals deal
where deal.campaign_id = current_setting('cosign.test.member_scope_campaign')::uuid
  and deal.creator_user_id = '00000000-0000-0000-0000-000000000001'
  and deal.application_id is not null
order by deal.id
limit 1;
select set_config('cosign.test.member_scope_saved_application', deal.application_id::text, true),
       set_config('cosign.test.member_scope_saved_version', deal.campaign_version::text, true)
from public.deals deal
where deal.id = current_setting('cosign.test.member_scope_deal')::uuid;
select set_config('cosign.test.member_scope_other_campaign', campaign.id::text, true)
from public.campaigns campaign
where campaign.brand_workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and campaign.id <> current_setting('cosign.test.member_scope_campaign')::uuid
order by campaign.id
limit 1;
select set_config('cosign.test.member_scope_other_workspace_campaign', campaign.id::text, true)
from public.campaigns campaign
where campaign.brand_workspace_id <> current_setting('cosign.test.member_scope_workspace')::uuid
order by campaign.id
limit 1;
select set_config('cosign.test.member_scope_other_workspace_deal', deal.id::text, true)
from public.deals deal
where deal.brand_workspace_id <> current_setting('cosign.test.member_scope_workspace')::uuid
order by deal.id
limit 1;

insert into auth.users (id) values
  ('c9000000-0000-4000-8000-000000000199'),
  ('c9000000-0000-4000-8000-000000000198'),
  ('c9000000-0000-4000-8000-000000000197');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'c9100000-0000-4000-8000-000000000199', 'creator',
  'brand_scope_route_creator', 'Brand Scope Route Creator',
  'c9000000-0000-4000-8000-000000000199', now()
), (
  'c9100000-0000-4000-8000-000000000198', 'creator',
  'brand_scope_route_creator_two', 'Brand Scope Route Creator Two',
  'c9000000-0000-4000-8000-000000000198', now()
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('c9000000-0000-4000-8000-000000000199',
   'c9100000-0000-4000-8000-000000000199', 'complete'),
  ('c9000000-0000-4000-8000-000000000198',
   'c9100000-0000-4000-8000-000000000198', 'complete');
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id,
  state, pitch
)
select 'c9200000-0000-4000-8000-000000000199', campaign.id,
  campaign.published_version, 'c9000000-0000-4000-8000-000000000199',
  'c9100000-0000-4000-8000-000000000199', 'submitted',
  'Disposable campaign assignment regression'
from public.campaigns campaign
where campaign.id = current_setting('cosign.test.member_scope_campaign')::uuid;

do $$
begin
  if current_setting('cosign.test.member_scope_workspace', true) is null
      or current_setting('cosign.test.member_scope_campaign', true) is null
      or current_setting('cosign.test.member_scope_deal', true) is null
      or current_setting('cosign.test.member_scope_other_campaign', true) is null
      or current_setting('cosign.test.member_scope_other_workspace_campaign', true) is null
      or current_setting('cosign.test.member_scope_other_workspace_deal', true) is null
      or not exists (
        select 1 from public.campaign_applications application
        where application.id = 'c9200000-0000-4000-8000-000000000199'
          and application.campaign_id = current_setting(
            'cosign.test.member_scope_campaign'
          )::uuid and application.state = 'submitted'
      ) then
    raise exception 'Brand campaign-scope route fixture is incomplete';
  end if;
end;
$$;
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id,
  state, pitch
)
select 'c9200000-0000-4000-8000-000000000198', campaign.id,
  campaign.published_version, 'c9000000-0000-4000-8000-000000000198',
  'c9100000-0000-4000-8000-000000000198', 'submitted',
  'Disposable unassigned mutation regression'
from public.campaigns campaign
where campaign.id = current_setting('cosign.test.member_scope_campaign')::uuid;

insert into public.brand_memberships (workspace_id, user_id, role)
values (current_setting('cosign.test.member_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197', 'editor');
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_review_applications,
  can_message_creators, updated_by_user_id
) values (
  current_setting('cosign.test.member_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197', true, false, true,
  '00000000-0000-0000-0000-000000000006'
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.member_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197',
  current_setting('cosign.test.member_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000006'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.member_scope_campaign')::uuid;
  v_editor uuid := 'c9000000-0000-4000-8000-000000000197';
  v_request uuid := 'c9300000-0000-4000-8000-000000000193';
  v_permissions jsonb := '{"can_view_campaigns":true,"can_edit_campaigns":false,
    "can_review_applications":false,"can_approve_deliverables":false,
    "can_message_creators":true,"can_view_budget":false,"can_manage_spend":false,"can_invite_members":false}';
  v_team_version bigint;
  v_initial_version bigint;
  v_receipt_version bigint;
begin
  select access.team_version, access.access_version into strict v_team_version, v_initial_version
  from public.list_brand_workspace_member_access(v_workspace) access where access.member_user_id = v_editor;

  select access_version into strict v_receipt_version from public.set_brand_workspace_member_access_web(
    v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], v_request);
  if v_receipt_version <> v_initial_version + 1 then
    raise exception 'member access returned the wrong version';
  end if;

  perform public.set_brand_workspace_member_access_web(
    v_workspace, v_editor, v_team_version, v_receipt_version, v_permissions, array[v_campaign], gen_random_uuid());
  if not exists (
    select 1 from public.set_brand_workspace_member_access_web(
      v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], v_request)
    where member_user_id = v_editor and access_version = v_receipt_version
  ) or not exists (
    select 1 from public.list_brand_workspace_member_access(v_workspace)
    where member_user_id = v_editor and access_version = v_receipt_version + 1 and campaign_ids = array[v_campaign]
  ) then
    raise exception 'exact replay did not confirm the original saved version without overwriting later access';
  end if;

  begin
    perform public.set_brand_workspace_member_access_web(
      v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], gen_random_uuid());
    raise exception 'fresh request reused a stale access version';
  exception when raise_exception then
    if sqlerrm <> 'brand_workspace_access_version_changed' then raise; end if;
  end;

  begin
    perform public.set_brand_workspace_member_access_web(v_workspace, v_editor, v_team_version, v_initial_version,
      v_permissions || '{"can_invite_members":true}', array[v_campaign], v_request);
    raise exception 'replay accepted a different permissions payload';
  exception when unique_violation then
    if sqlerrm <> 'brand_workspace_access_request_conflict' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where action = 'brand_workspace_member_access_changed'
      and request_id = 'c9300000-0000-4000-8000-000000000193') <> 1 then
    raise exception 'replayed member access request wrote more than one audit event';
  end if;
end;
$$;


insert into cosign_private.brand_workspace_invitations
  (id, workspace_id, invited_email, invited_by_user_id, request_id, status, expires_at)
values ('c9500000-0000-4000-8000-000000000001', current_setting('cosign.test.member_scope_workspace')::uuid,
  'synthetic-team-invite@example.test', '00000000-0000-0000-0000-000000000006', gen_random_uuid(), 'pending', now()+interval '1 day');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare w uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  m uuid := 'c9000000-0000-4000-8000-000000000197'; v bigint;
begin
  select team_version into strict v from public.list_brand_workspace_member_access(w) where member_user_id=m;
  begin
    perform public.set_brand_workspace_member_role_web(w,m,'owner',v+1,gen_random_uuid());
    raise exception 'stale role change accepted';
  exception when raise_exception then if sqlerrm <> 'brand_workspace_team_version_changed' then raise; end if; end;
  begin
    perform public.remove_brand_workspace_member_web(w,m,v+1,gen_random_uuid());
    raise exception 'stale removal accepted';
  exception when raise_exception then if sqlerrm <> 'brand_workspace_team_version_changed' then raise; end if; end;
  begin
    perform public.cancel_brand_workspace_invitation_web(w,'c9500000-0000-4000-8000-000000000001',2,gen_random_uuid());
    raise exception 'stale invitation cancellation accepted';
  exception when raise_exception then if sqlerrm <> 'brand_workspace_team_version_changed' then raise; end if; end;
end $$;
reset role;
do $$ begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname in ('set_brand_workspace_member_access_web','cancel_brand_workspace_invitation_web','set_brand_workspace_member_role_web','remove_brand_workspace_member_web')
      and (p.prosecdef or has_function_privilege('anon',p.oid,'execute') or not has_function_privilege('authenticated',p.oid,'execute'))) then
    raise exception 'unexpected wrapper privileges';
  end if;
end $$;
rollback;
select 'web_brand_team_conflict PASS' as result;

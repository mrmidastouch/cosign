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

  select access_version into strict v_receipt_version from public.set_brand_workspace_member_access(
    v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], v_request);
  if v_receipt_version <> v_initial_version + 1 then
    raise exception 'member access returned the wrong version';
  end if;

  perform public.set_brand_workspace_member_access(
    v_workspace, v_editor, v_team_version, v_receipt_version, v_permissions, array[v_campaign], gen_random_uuid());
  if not exists (
    select 1 from public.set_brand_workspace_member_access(
      v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], v_request)
    where member_user_id = v_editor and access_version = v_receipt_version
  ) or not exists (
    select 1 from public.list_brand_workspace_member_access(v_workspace)
    where member_user_id = v_editor and access_version = v_receipt_version + 1 and campaign_ids = array[v_campaign]
  ) then
    raise exception 'exact replay did not confirm the original saved version without overwriting later access';
  end if;

  begin
    perform public.set_brand_workspace_member_access(
      v_workspace, v_editor, v_team_version, v_initial_version, v_permissions, array[v_campaign], gen_random_uuid());
    raise exception 'fresh request reused a stale access version';
  exception when serialization_failure then
    if sqlerrm <> 'brand_workspace_access_version_changed' then raise; end if;
  end;

  begin
    perform public.set_brand_workspace_member_access(v_workspace, v_editor, v_team_version, v_initial_version,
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

select set_config('request.jwt.claim.sub',
  'c9000000-0000-4000-8000-000000000197', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.member_scope_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.member_scope_deal')::uuid;
  v_other_campaign uuid := current_setting('cosign.test.member_scope_other_campaign')::uuid;
  v_foreign_campaign uuid := current_setting(
    'cosign.test.member_scope_other_workspace_campaign'
  )::uuid;
  v_foreign_deal uuid := current_setting(
    'cosign.test.member_scope_other_workspace_deal'
  )::uuid;
  v_message_id uuid := 'c9300000-0000-4000-8000-000000000199';
  v_message uuid;
begin
  if (select count(*) from public.deals where id = v_deal) <> 1
      or (select count(*) from public.list_brand_private_inbox(v_workspace)
        where deal_id = v_deal) <> 1 then
    raise exception 'assigned campaign did not expose the deal read routes';
  end if;
  if (select count(*) from public.campaign_applications
      where id = 'c9200000-0000-4000-8000-000000000199') <> 0 then
    raise exception 'campaign visibility alone exposed applicant rows';
  end if;
  begin
    perform * from public.list_brand_applicants(v_campaign);
    raise exception 'member without review permission read applicant queue';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_brand_applicant(
      'c9200000-0000-4000-8000-000000000199', v_campaign);
    raise exception 'member without review permission read applicant detail';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_application_unavailable' then raise; end if;
  end;
  v_message := public.send_deal_private_message(
    v_deal, v_message_id, 'Assigned campaign message fixture'
  );
  if v_message <> v_message_id then
    raise exception 'assigned campaign message write failed';
  end if;
  begin
    perform public.list_brand_applicants(v_other_campaign);
    raise exception 'unassigned campaign exposed applicant route';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
  begin
    perform public.list_brand_applicants(v_foreign_campaign);
    raise exception 'other workspace exposed applicant route';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      v_foreign_deal, 'c9300000-0000-4000-8000-000000000198',
      'Other workspace message must fail'
    );
    raise exception 'other workspace allowed a deal message write';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- A campaign assignment does not grant the separate applicant-review role.
update public.brand_workspace_member_access
set can_review_applications = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
delete from public.brand_workspace_campaign_assignments
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.member_scope_campaign')::uuid;
  v_deal uuid := current_setting('cosign.test.member_scope_deal')::uuid;
begin
  if (select count(*) from public.deals where id = v_deal) <> 0
      or (select count(*) from public.list_brand_private_inbox(v_workspace)) <> 0
      or (select count(*) from public.campaign_applications
        where id = 'c9200000-0000-4000-8000-000000000199') <> 0 then
    raise exception 'unassigned member retained deal or applicant rows';
  end if;
  begin
    perform * from public.get_brand_applicant(
      'c9200000-0000-4000-8000-000000000199', v_campaign);
    raise exception 'unassigned member read applicant detail';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_application_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      v_deal, 'c9300000-0000-4000-8000-000000000197',
      'Unassigned campaign message must fail'
    );
    raise exception 'unassigned member sent a deal message';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_creator_messaging_scope_required' then raise; end if;
  end;
  begin
    perform public.mark_campaign_application_under_review(
      'c9200000-0000-4000-8000-000000000198', v_workspace,
      (select published_version from public.campaigns where id = v_campaign),
      'submitted', 'c9400000-0000-4000-8000-000000000198'
    );
    raise exception 'unassigned member reviewed an application';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_application_review_scope_required' then raise; end if;
  end;
end;
$$;
reset role;

-- Restoring both the assignment and review role permits exact applicant reads
-- and the server-guarded review transition.
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.member_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197',
  current_setting('cosign.test.member_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000006'
);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.member_scope_campaign')::uuid;
  v_application uuid := 'c9200000-0000-4000-8000-000000000198';
  v_saved_application uuid := current_setting('cosign.test.member_scope_saved_application')::uuid;
  v_saved_version integer := current_setting('cosign.test.member_scope_saved_version')::integer;
  v_saved_deal uuid := current_setting('cosign.test.member_scope_deal')::uuid;
  v_detail record;
  v_result public.cosign_application_state;
begin
  if (select count(*) from public.deals
      where id = v_saved_deal) <> 1
      or (select count(*) from public.campaign_applications
        where id = v_application) <> 1 then
    raise exception 'restored assignment did not restore scoped rows';
  end if;
  if (select id from public.deals where application_id = v_saved_application
      and campaign_id = v_campaign and campaign_version = v_saved_version
      and brand_workspace_id = v_workspace) is distinct from v_saved_deal
     or exists (select 1 from public.deals where application_id = v_saved_application
      and campaign_id = v_campaign and campaign_version = v_saved_version + 1
      and brand_workspace_id = v_workspace) then
    raise exception 'saved application lookup did not resolve the exact pinned deal';
  end if;
  if exists (select 1 from public.get_brand_contract_card(v_workspace, v_saved_deal)) then
    raise exception 'a reviewer without budget access received private agreement terms';
  end if;
  select * into v_detail from public.get_brand_applicant(v_application, v_campaign);
  if v_detail.application_id <> v_application then
    raise exception 'assigned reviewer could not open exact applicant detail';
  end if;
  v_result := public.mark_campaign_application_under_review(
    v_application, v_workspace,
    (select published_version from public.campaigns where id = v_campaign),
    'submitted', 'c9400000-0000-4000-8000-000000000198'
  );
  if v_result <> 'under_review' then
    raise exception 'assigned reviewer could not transition the application';
  end if;
end;
$$;
reset role;

-- The same authenticated reviewer first gets agreement access, then loses
-- budget access while the workspace membership and assignment stay active.
update public.brand_workspace_member_access set can_view_budget = true
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_deal uuid := current_setting('cosign.test.member_scope_deal')::uuid;
begin
  if (select count(*) from public.get_brand_contract_card(v_workspace, v_deal)) <> 1
      or not exists (select 1 from public.list_brand_contract_cards(v_workspace) where deal_id = v_deal) then
    raise exception 'assigned Brand reviewer with budget access could not open the agreement';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access set can_view_budget = false
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_deal uuid := current_setting('cosign.test.member_scope_deal')::uuid;
begin
  if not exists (select 1 from public.deals where id = v_deal)
      or exists (select 1 from public.get_brand_contract_card(v_workspace, v_deal))
      or exists (select 1 from public.list_brand_contract_cards(v_workspace) where deal_id = v_deal) then
    raise exception 'budget revocation did not remove the exact agreement while retaining deal visibility';
  end if;
end;
$$;
reset role;

-- Check the open Team screen's read contract before and after invite access changes.
insert into cosign_private.brand_workspace_invitations (
  id, workspace_id, invited_email, invited_by_user_id, role, request_id, status, expires_at
) values (
  'c9500000-0000-4000-8000-000000000197',
  current_setting('cosign.test.member_scope_workspace')::uuid,
  'scope-refresh-invite@example.test', '00000000-0000-0000-0000-000000000006',
  'member', 'c9600000-0000-4000-8000-000000000197', 'pending', now() + interval '1 day'
);
update public.brand_workspace_member_access set can_invite_members = true
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
begin
  if (select can_invite_members from public.get_brand_workspace_team_capabilities(v_workspace)) is distinct from true
      or not exists (select 1 from public.list_brand_workspace_team(v_workspace)
        where entry_type = 'member' and user_id = auth.uid() and status = 'active')
      or exists (select 1 from public.list_brand_workspace_team(v_workspace)
        where entry_type = 'member' and user_id is distinct from auth.uid())
      or not exists (select 1 from public.list_brand_workspace_team(v_workspace)
        where entry_type = 'invitation' and email = 'scope-refresh-invite@example.test') then
    raise exception 'delegated inviter did not receive only their active membership and invitations';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access set can_invite_members = false
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
begin
  if (select can_invite_members from public.get_brand_workspace_team_capabilities(v_workspace)) is distinct from false
      or not exists (select 1 from public.brand_memberships
        where workspace_id = v_workspace and user_id = auth.uid() and revoked_at is null) then
    raise exception 'invite access was not revoked independently of active membership';
  end if;
  begin
    perform public.list_brand_workspace_team(v_workspace);
    raise exception 'active member retained roster access after losing invite permission';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_owner_required' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = now()
where workspace_id = current_setting('cosign.test.member_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.member_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.member_scope_campaign')::uuid;
begin
  if (select count(*) from public.deals
      where id = current_setting('cosign.test.member_scope_deal')::uuid) <> 0 then
    raise exception 'revoked Brand member retained deal access';
  end if;
  begin
    perform public.get_brand_contract_card(
      v_workspace, current_setting('cosign.test.member_scope_deal')::uuid
    );
    raise exception 'revoked Brand member opened an agreement';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_workspace_unavailable' then raise; end if;
  end;
  begin
    perform public.list_brand_contract_cards(v_workspace);
    raise exception 'revoked Brand member listed agreements';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_workspace_unavailable' then raise; end if;
  end;
  begin
    perform public.list_brand_private_inbox(v_workspace);
    raise exception 'revoked Brand member listed the inbox';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
  begin
    perform public.list_brand_applicants(v_campaign);
    raise exception 'revoked Brand member listed applicants';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_unavailable' then raise; end if;
  end;
  begin
    perform public.send_deal_private_message(
      current_setting('cosign.test.member_scope_deal')::uuid,
      'c9300000-0000-4000-8000-000000000196', 'Revoked message must fail'
    );
    raise exception 'revoked Brand member sent a deal message';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'brand_member_campaign_scope_routes PASS' as result;

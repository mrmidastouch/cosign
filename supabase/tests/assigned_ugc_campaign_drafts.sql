-- Disposable, rollback-only coverage for the UGC writer's assignment boundary.
begin;

do $$
declare
  workspace public.brand_workspaces%rowtype;
  assigned_campaign uuid;
  unassigned_campaign uuid;
  editor constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0082';
  viewer constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0083';
begin
  select w.* into strict workspace
  from public.brand_workspaces w join public.profiles p on p.id = w.profile_id
  where p.handle = 'brand_updated';
  perform set_config('request.jwt.claim.sub', workspace.created_by_user_id::text, true);
  assigned_campaign := public.create_campaign_draft(workspace.id, 'ugc', 'public', gen_random_uuid());
  unassigned_campaign := public.create_campaign_draft(workspace.id, 'ugc', 'public', gen_random_uuid());
  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id => assigned_campaign, p_expected_version => 1, p_request_id => gen_random_uuid(),
      p_title => 'Owner UGC draft', p_flat_pay_minor => 12500, p_currency_code => 'USD'
    ) <> 2 then
    raise exception 'owner could not save the base draft';
  end if;
  insert into auth.users (id) values (editor), (viewer);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (workspace.id, editor, 'editor'), (workspace.id, viewer, 'editor');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, can_edit_campaigns,
    can_review_applications, updated_by_user_id
  ) values
    (workspace.id, editor, true, true, false, workspace.created_by_user_id),
    (workspace.id, viewer, true, false, true, workspace.created_by_user_id);
  insert into public.brand_workspace_campaign_assignments (
    workspace_id, user_id, campaign_id, assigned_by_user_id
  ) values
    (workspace.id, editor, assigned_campaign, workspace.created_by_user_id),
    (workspace.id, viewer, assigned_campaign, workspace.created_by_user_id);
  perform set_config('cosign.test.ugc_workspace', workspace.id::text, true);
  perform set_config('cosign.test.ugc_owner', workspace.created_by_user_id::text, true);
  perform set_config('cosign.test.ugc_assigned', assigned_campaign::text, true);
  perform set_config('cosign.test.ugc_unassigned', unassigned_campaign::text, true);
end;
$$;

create function pg_temp.save_ugc_edit(
  campaign uuid, base integer, request uuid, fee bigint default 12500,
  followers integer default 300, two_accounts text[] default '{}',
  brief_title text default 'Assigned UGC draft', account_note text default null,
  account_age text default '3_months'
)
returns integer
language sql
as $$
  select public.save_ugc_campaign_draft_with_creator_requirements(
    p_campaign_id => campaign, p_expected_version => base, p_request_id => request,
    p_title => brief_title, p_brief => 'Keep the original fee.',
    p_deliverables_summary => 'One caption.',
    p_flat_pay_minor => fee, p_currency_code => 'USD', p_required_platform => 'instagram',
    p_posting_model => 'Creator posts to an existing account', p_usage_terms => 'Local QA only.',
    p_creator_account_setup => 'existing_account', p_follower_minimum => followers,
    p_account_age_minimum => account_age, p_required_two_account_platforms => two_accounts,
    p_account_requirements => account_note
  );
$$;

savepoint brand_ugc_draft_receipt_fixture;
insert into public.brand_workspace_campaign_assignments (workspace_id,user_id,campaign_id,assigned_by_user_id)
values (current_setting('cosign.test.ugc_workspace')::uuid,'fcbe5059-348b-4f14-8294-a3a8f4ec0083',
  current_setting('cosign.test.ugc_unassigned')::uuid,current_setting('cosign.test.ugc_owner')::uuid);
set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.ugc_unassigned')::uuid;
  v_snapshot jsonb;
begin
  if pg_temp.save_ugc_edit(v_campaign,1,'fcbe5059-348b-4f14-8294-a3a8f4ec0087',
      brief_title => 'Earlier UGC receipt') is distinct from 2 then
    raise exception 'the Brand owner did not save draft version two';
  end if;
  if pg_temp.save_ugc_edit(v_campaign,2,'fcbe5059-348b-4f14-8294-a3a8f4ec0088',17500,
      followers => 900, two_accounts => array['instagram'], brief_title => 'Newer UGC receipt',
      account_note => 'Use two Creator accounts.', account_age => '1_year') is distinct from 3 then
    raise exception 'the Brand owner did not save a newer draft version';
  end if;
  select jsonb_build_array(listing.latest_version,listing.published_version,listing.updated_at,to_jsonb(brief),to_jsonb(detail))
    into strict v_snapshot
  from public.campaigns listing
  join public.campaign_versions brief on brief.campaign_id = listing.id and brief.version = listing.latest_version
  join public.campaign_ugc_details detail on detail.campaign_id = brief.campaign_id and detail.version = brief.version
  where listing.id = v_campaign and listing.latest_version = 3 and listing.published_version is null
    and brief.title = 'Newer UGC receipt' and brief.flat_pay_minor = 17500
    and brief.account_requirements = 'Use two Creator accounts.'
    and brief.required_two_account_platforms = array['instagram']::public.cosign_social_platform[]
    and detail.follower_minimum = 900 and detail.account_age_minimum = '1_year';
  perform set_config('cosign.test.ugc_draft_before_retry',v_snapshot::text,true);
end;
$$;
reset role;
select set_config('cosign.test.ugc_draft_audit_before_retry',jsonb_agg(to_jsonb(event) order by event.id)::text,true)
from public.audit_events event where event.subject_id = current_setting('cosign.test.ugc_unassigned')::uuid;

set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.ugc_unassigned')::uuid;
  v_request constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0087';
  v_snapshot jsonb;
begin
  if pg_temp.save_ugc_edit(v_campaign,1,v_request,brief_title => 'Earlier UGC receipt') is distinct from 2 then
    raise exception 'the old native request did not return its original saved version';
  end if;
  begin
    perform pg_temp.save_ugc_edit(v_campaign,1,v_request,brief_title => 'Changed UGC receipt');
    raise exception 'a different payload reused the original native save request';
  exception when unique_violation then
    if sqlerrm <> 'campaign_request_conflict' then raise; end if;
  end;
  select jsonb_build_array(listing.latest_version,listing.published_version,listing.updated_at,to_jsonb(brief),to_jsonb(detail))
    into strict v_snapshot
  from public.campaigns listing
  join public.campaign_versions brief on brief.campaign_id = listing.id and brief.version = listing.latest_version
  join public.campaign_ugc_details detail on detail.campaign_id = brief.campaign_id and detail.version = brief.version
  where listing.id = v_campaign;
  if v_snapshot is distinct from current_setting('cosign.test.ugc_draft_before_retry')::jsonb then
    raise exception 'the old save request changed the newer draft, listing pointer, or publication';
  end if;

  perform set_config('request.jwt.claim.sub','fcbe5059-348b-4f14-8294-a3a8f4ec0083',true);
  if not exists (select 1 from public.campaigns listing where listing.id = v_campaign and listing.latest_version = 3) then
    raise exception 'the read-only Brand did not have access to the newer draft';
  end if;
  begin
    perform pg_temp.save_ugc_edit(v_campaign,1,v_request,brief_title => 'Earlier UGC receipt');
    raise exception 'the read-only Brand recovered the owner''s save receipt';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_draft_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
do $$
declare v_campaign uuid := current_setting('cosign.test.ugc_unassigned')::uuid;
begin
  if (select jsonb_agg(to_jsonb(event) order by event.id) from public.audit_events event where event.subject_id = v_campaign)
      is distinct from current_setting('cosign.test.ugc_draft_audit_before_retry')::jsonb
    or (select count(*) from public.audit_events where subject_id = v_campaign and action = 'campaign_draft_saved') <> 2 then
    raise exception 'replaying or rejecting the older request changed the draft audit';
  end if;
end;
$$;
rollback to savepoint brand_ugc_draft_receipt_fixture;
release savepoint brand_ugc_draft_receipt_fixture;
select 'brand_ugc_draft_receipt_replay PASS' as result;

select set_config('request.jwt.claim.role', 'authenticated', true),
  set_config('request.jwt.claim.sub', 'fcbe5059-348b-4f14-8294-a3a8f4ec0083', true);
set local role authenticated;
do $$
declare
  workspace uuid := current_setting('cosign.test.ugc_workspace')::uuid;
  campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
begin
  if not exists (select 1 from public.list_brand_campaign_summaries(workspace) summary
      where summary.campaign_id = campaign and not summary.edit_ugc_creator_requirements_visible) then
    raise exception 'assigned viewer received edit access or lost the summary';
  end if;
  begin
    perform pg_temp.save_ugc_edit(campaign, 2, gen_random_uuid());
    raise exception 'assigned viewer wrote a UGC draft';
  exception when insufficient_privilege then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', 'fcbe5059-348b-4f14-8294-a3a8f4ec0082', true);
do $$
declare
  workspace uuid := current_setting('cosign.test.ugc_workspace')::uuid;
  campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
  unassigned uuid := current_setting('cosign.test.ugc_unassigned')::uuid;
  request constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0084';
begin
  if not exists (select 1 from public.list_brand_campaign_summaries(workspace) summary
      where summary.campaign_id = campaign and summary.edit_ugc_creator_requirements_visible
        and not summary.budget_visible and summary.flat_pay_minor is null)
      or exists (select 1 from public.list_brand_campaign_summaries(workspace) summary
        where summary.campaign_id = unassigned) then
    raise exception 'UGC summary did not respect edit, budget, or campaign scope';
  end if;

  begin
    perform pg_temp.save_ugc_edit(unassigned, 1, gen_random_uuid(), null);
    raise exception 'editor wrote an unassigned UGC campaign';
  exception when insufficient_privilege then null;
  end;
  begin
    perform pg_temp.save_ugc_edit(campaign, 2, gen_random_uuid(), 12501);
    raise exception 'editor changed the fee without spend permission';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_campaign_spend_scope_required' then raise; end if;
  end;

  if pg_temp.save_ugc_edit(campaign, 2, request) <> 3
      or pg_temp.save_ugc_edit(campaign, 2, request) <> 3 then
    raise exception 'assigned UGC save or exact retry did not confirm version 3';
  end if;
  if not exists (select 1 from public.campaign_ugc_details detail
      where detail.campaign_id = campaign and detail.version = 3
        and detail.creator_account_setup = 'existing_account' and detail.follower_minimum = 300
        and detail.account_age_minimum = '3_months') then
    raise exception 'saved Creator requirements did not persist';
  end if;
  begin
    perform pg_temp.save_ugc_edit(campaign, 2, request, followers => 500);
    raise exception 'changed Creator requirements reused the request';
  exception when unique_violation then null;
  end;
  begin
    perform pg_temp.save_ugc_edit(campaign, 2, request, two_accounts => array['instagram']);
    raise exception 'changed account selection requirement reused the request';
  exception when unique_violation then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.ugc_owner'), true);
do $$
declare campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
begin
  if pg_temp.save_ugc_edit(campaign, 3, gen_random_uuid(), 17500,
      two_accounts => array['instagram'], account_note => 'Use two existing Creator accounts.') <> 4 then
    raise exception 'owner could not change the fee in a subsequent draft';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'fcbe5059-348b-4f14-8294-a3a8f4ec0082', true);
do $$
declare
  campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
  request constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0084';
begin
  if pg_temp.save_ugc_edit(campaign, 2, request) <> 3
      or (select latest_version from public.campaigns where id = campaign) <> 4
      or (select published_version from public.campaigns where id = campaign) is not null then
    raise exception 'exact retry changed the latest or published version';
  end if;
  begin
    perform pg_temp.save_ugc_edit(campaign, 2, gen_random_uuid());
    raise exception 'new save with a stale version succeeded' using errcode = 'PT000';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'campaign_version_conflict' then raise; end if;
  end;
end;
$$;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.ugc_owner'), true);
do $$
declare campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
begin
  if public.publish_public_campaign(campaign, 4, gen_random_uuid()) <> 4 then
    raise exception 'owner could not publish the newer draft';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'fcbe5059-348b-4f14-8294-a3a8f4ec0082', true);
do $$
declare campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
begin
  if pg_temp.save_ugc_edit(campaign, 2, 'fcbe5059-348b-4f14-8294-a3a8f4ec0084') <> 3
      or (select published_version from public.campaigns where id = campaign) <> 4 then
    raise exception 'exact retry changed the newly published version';
  end if;
end;
$$;

reset role;
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at
) values (
  'fcbe5059-348b-4f14-8294-a3a8f4ec0085', '00000000-0000-0000-0000-000000000005',
  'instagram', 'pinned-ugc-fixture-second', '@pinned_ugc_fixture_second', 'connected', now()
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, pitch
)
select 'fcbe5059-348b-4f14-8294-a3a8f4ec0086', current_setting('cosign.test.ugc_unassigned')::uuid,
  1, account.user_id, account.profile_id, 'Disposable unassigned applicant.'
from public.creator_accounts account
where account.user_id = '00000000-0000-0000-0000-000000000005';

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000005', true);
set local role authenticated;
select set_config('cosign.test.ugc_pinned_application', public.submit_campaign_application(
  current_setting('cosign.test.ugc_assigned')::uuid, 4,
  array['30000000-0000-0000-0000-000000000006'::uuid, 'fcbe5059-348b-4f14-8294-a3a8f4ec0085'::uuid],
  'Apply under the version-four account requirements.', gen_random_uuid()
)::text, true);
reset role;
-- This fixture runs before the deferred trigger is granted its own read context.
-- The later paired-account regression separately exercises this check as the Creator.
set constraints campaign_application_account_requirements_check immediate;

select set_config('request.jwt.claim.sub', current_setting('cosign.test.ugc_owner'), true);
set local role authenticated;
do $$
declare campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
begin
  if pg_temp.save_ugc_edit(campaign, 4, gen_random_uuid(), 17500,
      followers => 900, brief_title => 'Republished UGC draft',
      account_note => 'Updated account rules after the application.', account_age => '1_year') is distinct from 5 then
    raise exception 'the owner could not save updated UGC requirements';
  end if;
  if public.publish_public_campaign(campaign, 5, gen_random_uuid()) is distinct from 5 then
    raise exception 'the owner could not republish the UGC draft';
  end if;
  if not exists (
      select 1 from public.campaigns listing
      join public.campaign_versions v on v.campaign_id = listing.id and v.version = listing.published_version
      join public.campaign_ugc_details d on d.campaign_id = v.campaign_id and d.version = v.version
      where listing.id = campaign and listing.published_version = 5
        and v.title = 'Republished UGC draft' and cardinality(v.required_two_account_platforms) = 0
        and v.account_requirements = 'Updated account rules after the application.'
        and d.follower_minimum = 900 and d.account_age_minimum = '1_year'
    ) then
    raise exception 'the UGC campaign was not republished with changed requirements';
  end if;
end;
$$;

do $$
declare
  workspace uuid := current_setting('cosign.test.ugc_workspace')::uuid;
  campaign uuid := current_setting('cosign.test.ugc_assigned')::uuid;
  application uuid := current_setting('cosign.test.ugc_pinned_application')::uuid;
  owner_id uuid := current_setting('cosign.test.ugc_owner')::uuid;
  reviewer_id constant uuid := 'fcbe5059-348b-4f14-8294-a3a8f4ec0083';
  actor uuid;
  applicant record;
  brief record;
  terms record;
begin
  foreach actor in array array[owner_id, reviewer_id] loop
    perform set_config('request.jwt.claim.sub', actor::text, true);
    if cosign_private.brand_workspace_member_has_permission(workspace, actor, 'view_budget', campaign)
        is distinct from (actor = owner_id) then
      raise exception 'the assigned reviewer budget scope was not separate from the owner';
    end if;
    select * into strict applicant from public.get_brand_applicant(application,campaign);
    if applicant.application_id is distinct from application or applicant.campaign_id is distinct from campaign
      or applicant.campaign_version is distinct from 4 or jsonb_array_length(applicant.selected_accounts) is distinct from 2 then
      raise exception 'applicant detail lost the exact application, pinned version, or selected account pair';
    end if;

    -- These projections match the native applicant reads and require no budget fields.
    select v.campaign_id, v.version, v.kind, v.title, v.required_two_account_platforms, v.account_requirements
      into strict brief from public.campaign_versions v
      where v.campaign_id = campaign and v.version = applicant.campaign_version;
    select d.campaign_id, d.version, d.creator_account_setup, d.follower_minimum, d.account_age_minimum
      into strict terms from public.campaign_ugc_details d
      where d.campaign_id = campaign and d.version = applicant.campaign_version;
    if brief.campaign_id is distinct from campaign or brief.version is distinct from 4
      or brief.kind is distinct from 'ugc' or brief.title is distinct from 'Assigned UGC draft'
      or brief.required_two_account_platforms is distinct from array['instagram']::public.cosign_social_platform[]
      or brief.account_requirements is distinct from 'Use two existing Creator accounts.'
      or terms.campaign_id is distinct from campaign or terms.version is distinct from 4
      or terms.creator_account_setup is distinct from 'existing_account' or terms.follower_minimum is distinct from 300
      or terms.account_age_minimum is distinct from '3_months' then
      raise exception 'the native projection did not return the pinned UGC terms for reviewer %',actor;
    end if;
  end loop;

  begin
    perform * from public.get_brand_applicant(
      'fcbe5059-348b-4f14-8294-a3a8f4ec0086', current_setting('cosign.test.ugc_unassigned')::uuid
    );
    raise exception 'the assigned reviewer opened an applicant on a different campaign';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_application_unavailable' then raise; end if;
  end;
end;
$$;
select 'brand_applicant_pinned_ugc_requirements PASS' as result;

select set_config('request.jwt.claim.sub', 'fcbe5059-348b-4f14-8294-a3a8f4ec0082', true);
reset role;
delete from public.brand_workspace_campaign_assignments
where campaign_id = current_setting('cosign.test.ugc_assigned')::uuid
  and user_id = 'fcbe5059-348b-4f14-8294-a3a8f4ec0082';
set local role authenticated;
do $$
begin
  begin
    perform pg_temp.save_ugc_edit(current_setting('cosign.test.ugc_assigned')::uuid, 2,
      'fcbe5059-348b-4f14-8294-a3a8f4ec0084');
    raise exception 'revoked assignment replayed a UGC write';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;
rollback;
select 'assigned_ugc_campaign_drafts PASS' as result;

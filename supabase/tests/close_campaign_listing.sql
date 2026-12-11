-- Run after the full campaign migration chain in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.close_campaign_listing(uuid,integer,public.cosign_campaign_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.close_campaign_listing(uuid,integer,public.cosign_campaign_state,uuid)',
        'execute')
      or has_table_privilege('authenticated',
        'public.campaigns', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.campaign_close_requests', 'select,insert,update,delete')
      or not (select rowsecurity from pg_catalog.pg_tables
        where schemaname = 'cosign_private'
          and tablename = 'campaign_close_requests') then
    raise exception 'campaign close grants or RLS are wrong';
  end if;
end;
$$;

-- Restore the synthetic Brand owner revoked by the earlier publication suite.
update public.brand_memberships membership set revoked_at = null
from public.brand_workspaces workspace
join public.profiles brand on brand.id = workspace.profile_id
where membership.workspace_id = workspace.id
  and brand.handle = 'verified_email_brand'
  and membership.user_id = '00000000-0000-0000-0000-000000000025';

select set_config('cosign.test.close_ugc_id', campaign.id::text, false)
from public.campaigns campaign
where campaign.create_request_id = '91000000-0000-0000-0000-000000000003';
select set_config('cosign.test.close_ugc_workspace', campaign.brand_workspace_id::text, false)
from public.campaigns campaign
where campaign.create_request_id = '91000000-0000-0000-0000-000000000003';

-- An unrelated Creator cannot close a Brand listing.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  begin
    perform public.close_campaign_listing(
      current_setting('cosign.test.close_ugc_id')::uuid, 2, 'published',
      'ac300000-0000-4000-8000-000000000001'
    );
    raise exception 'Creator closed a Brand listing' using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
end;
$$;
reset role;

-- The preceding outreach test deliberately left one application waiting after
-- acceptance hit the configured cap. This lifecycle fixture needs a closed
-- synthetic queue so it can isolate listing retirement behavior. Normalize
-- only that synthetic row as the database owner; its accepted deal stays linked.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
do $$
begin
  update public.campaign_applications set state = 'passed'
    where id = 'a9300000-0000-0000-0000-000000000092'
      and state = 'submitted';
  if not found then
    raise exception 'outreach fixture application was not in submitted state';
  end if;
end;
$$;

-- Owner close is versioned, retry-safe, auditable, and leaves linked records
-- untouched. It also releases the one-public-UGC slot for a new campaign.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.close_ugc_id')::uuid;
  v_workspace uuid := current_setting('cosign.test.close_ugc_workspace')::uuid;
  v_request uuid := 'ac300000-0000-4000-8000-000000000002';
  v_application_count bigint;
  v_deal_count bigint;
  v_new_campaign uuid;
begin
  if (select state from public.campaigns where id = v_campaign) <> 'published'
      or (select published_version from public.campaigns where id = v_campaign) <> 2
      or exists (select 1 from public.campaign_applications
        where campaign_id = v_campaign and state in ('submitted', 'under_review')) then
    raise exception 'published UGC close fixture is not ready (state=%, published_version=%, pending_applications=%)',
      (select state from public.campaigns where id = v_campaign),
      (select published_version from public.campaigns where id = v_campaign),
      (select count(*) from public.campaign_applications
        where campaign_id = v_campaign and state in ('submitted', 'under_review'));
  end if;
  select count(*) into v_application_count
    from public.campaign_applications where campaign_id = v_campaign;
  select count(*) into v_deal_count
    from public.deals where campaign_id = v_campaign;

  if public.close_campaign_listing(v_campaign, 2, 'published', v_request)
        <> 'filled_or_closed'
      or public.close_campaign_listing(v_campaign, 2, 'published', v_request)
        <> 'filled_or_closed' then
    raise exception 'owner close or exact retry failed';
  end if;
  begin
    perform public.close_campaign_listing(v_campaign, 2, 'paused', v_request);
    raise exception 'changed close retry was accepted' using errcode = 'PT000';
  exception when unique_violation then
    if sqlerrm <> 'campaign_close_request_conflict' then raise; end if;
  end;
  begin
    perform public.close_campaign_listing(v_campaign, 2, 'published',
      'ac300000-0000-4000-8000-000000000003');
    raise exception 'a new request bypassed the closed state' using errcode = 'PT000';
  exception when raise_exception then
    if sqlerrm <> 'campaign_close_state_conflict' then raise; end if;
  end;
  if (select state from public.campaigns where id = v_campaign) <> 'filled_or_closed'
      or (select application_intake from public.campaigns where id = v_campaign) <> 'closed'
      or (select published_version from public.campaigns where id = v_campaign) <> 2
      or (select count(*) from public.campaign_applications where campaign_id = v_campaign)
        <> v_application_count
      or (select count(*) from public.deals where campaign_id = v_campaign) <> v_deal_count then
    raise exception 'close changed campaign history or duplicated its audit';
  end if;

  v_new_campaign := public.create_campaign_draft(
    v_workspace, 'ugc', 'public', 'ac100000-0000-4000-8000-000000000001'
  );
  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id => v_new_campaign,
      p_expected_version => 1,
      p_request_id => 'ac110000-0000-4000-8000-000000000001',
      p_title => 'Replacement public UGC campaign',
      p_brief => 'Replacement brief for the close-slot regression.',
      p_deliverables_summary => 'One short-form video',
      p_flat_pay_minor => 12500, p_currency_code => 'USD',
      p_posting_model => 'creator posts', p_usage_terms => 'Organic use',
      p_creator_account_setup => 'new_account'
    ) <> 2
      or public.publish_public_campaign(v_new_campaign, 2,
        'ac120000-0000-4000-8000-000000000001') <> 2 then
    raise exception 'closed UGC listing did not release its public slot';
  end if;
  perform set_config('cosign.test.close_new_ugc_id', v_new_campaign::text, false);
end;
$$;
reset role;

-- Audit rows are operator-only; inspect them as the disposable DB owner.
do $$
begin
  if (select count(*) from public.audit_events
      where action = 'campaign_listing_closed'
        and subject_id = current_setting('cosign.test.close_ugc_id')::uuid) <> 1 then
    raise exception 'campaign close audit was missing or duplicated';
  end if;
end;
$$;

-- The fixture writes its pending application with the test database owner;
-- application insert is intentionally unavailable to authenticated clients.
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state
) values (
  'ac200000-0000-4000-8000-000000000001',
  current_setting('cosign.test.close_new_ugc_id')::uuid, 2,
  '00000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001', 'submitted'
), (
  'ac200000-0000-4000-8000-000000000002',
  current_setting('cosign.test.close_new_ugc_id')::uuid, 1,
  '00000000-0000-0000-0000-000000000001',
  '10000000-0000-0000-0000-000000000001', 'under_review'
);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare v_new_campaign uuid := current_setting('cosign.test.close_new_ugc_id')::uuid;
begin
  -- The close endpoint refuses to strand a submitted application.
  begin
    perform public.close_campaign_listing(v_new_campaign, 2, 'published',
      'ac300000-0000-4000-8000-000000000004');
    raise exception 'listing with pending application was closed' using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_pending_applications' then raise; end if;
  end;
  if (select state from public.campaigns where id = v_new_campaign) <> 'published'
      or (select application_intake from public.campaigns where id = v_new_campaign) <> 'open' then
    raise exception 'pending application rejection mutated the listing';
  end if;
end;
$$;
reset role;

-- Closed public listings disappear from public discovery; their published
-- version remains available to the Brand's private campaign history.
set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Verified UGC campaign')) <> 0
      or (select count(*) from public.list_public_campaign_cards(
        p_search => 'Replacement public UGC campaign')) <> 1 then
    raise exception 'public campaign feed did not hide closed listing';
  end if;
end;
$$;
reset role;

-- The replacement listing already has a real first-publication receipt.
-- Roll back its additional lifecycle changes so the next fixtures keep v2.
begin;
update public.campaign_applications set state = 'passed'
where campaign_id = current_setting('cosign.test.close_new_ugc_id')::uuid
  and state in ('submitted','under_review');
insert into auth.users (id) values ('ac400000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id,user_id,role)
values (current_setting('cosign.test.close_ugc_workspace')::uuid,'ac400000-0000-4000-8000-000000000001','editor');
insert into public.brand_workspace_member_access (workspace_id,user_id,can_view_campaigns,can_edit_campaigns,updated_by_user_id)
values (current_setting('cosign.test.close_ugc_workspace')::uuid,'ac400000-0000-4000-8000-000000000001',true,true,
  '00000000-0000-0000-0000-000000000025');
insert into public.brand_workspace_campaign_assignments (workspace_id,user_id,campaign_id,assigned_by_user_id)
values (current_setting('cosign.test.close_ugc_workspace')::uuid,'ac400000-0000-4000-8000-000000000001',
  current_setting('cosign.test.close_new_ugc_id')::uuid,'00000000-0000-0000-0000-000000000025');

select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000025',true);
set local role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.close_new_ugc_id')::uuid;
begin
  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id => v_campaign, p_expected_version => 2, p_request_id => gen_random_uuid(),
      p_title => 'Later published UGC campaign', p_brief => 'Updated public terms for the receipt fixture.',
      p_deliverables_summary => 'Two short-form videos', p_flat_pay_minor => 22500, p_currency_code => 'USD',
      p_posting_model => 'creator posts', p_usage_terms => 'Organic use', p_creator_account_setup => 'new_account'
    ) is distinct from 3 then
    raise exception 'owner could not save the newer publication draft';
  end if;
  if public.publish_public_campaign(v_campaign,3,'ac120000-0000-4000-8000-000000000002') is distinct from 3 then
    raise exception 'owner could not publish the newer version';
  end if;
  if public.set_campaign_application_intake(v_campaign,3,'open','paused',gen_random_uuid()) is distinct from 'paused' then
    raise exception 'owner could not pause intake for the newer version';
  end if;
end;
$$;
reset role;
select set_config('cosign.test.publication_audit_before_replay',jsonb_agg(to_jsonb(event) order by event.id)::text,true)
from public.audit_events event where event.subject_id = current_setting('cosign.test.close_new_ugc_id')::uuid;

set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.close_new_ugc_id')::uuid;
  v_original_request constant uuid := 'ac120000-0000-4000-8000-000000000001';
  v_close_request constant uuid := 'ac300000-0000-4000-8000-000000000005';
  v_before record;
  v_after record;
begin
  select state,application_intake,latest_version,published_version,published_at,updated_at into strict v_before
  from public.campaigns where id = v_campaign;
  if v_before.state is distinct from 'published' or v_before.application_intake is distinct from 'paused'
    or v_before.latest_version is distinct from 3 or v_before.published_version is distinct from 3 then
    raise exception 'the newer published version or paused intake was missing before replay';
  end if;
  if public.publish_public_campaign(v_campaign,2,v_original_request) is distinct from 2 then
    raise exception 'the old publication did not return its original receipt while intake was paused';
  end if;
  begin
    perform public.publish_public_campaign(v_campaign,3,v_original_request);
    raise exception 'the original publication request accepted a different version';
  exception when unique_violation then
    if sqlerrm <> 'campaign_request_conflict' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','ac400000-0000-4000-8000-000000000001',true);
  if not exists (select 1 from public.campaigns where id = v_campaign and published_version = 3) then
    raise exception 'the assigned editor could not read the current publication';
  end if;
  begin
    perform public.publish_public_campaign(v_campaign,2,v_original_request);
    raise exception 'an assigned editor recovered the owner''s publication receipt';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000025',true);
  select state,application_intake,latest_version,published_version,published_at,updated_at into strict v_after
  from public.campaigns where id = v_campaign;
  if v_after is distinct from v_before then
    raise exception 'publication replay changed the live version, intake, or listing state';
  end if;

  if public.close_campaign_listing(v_campaign,3,'published',v_close_request) is distinct from 'filled_or_closed' then
    raise exception 'the owner could not close the later publication';
  end if;
  select state,application_intake,latest_version,published_version,published_at,updated_at into strict v_before
  from public.campaigns where id = v_campaign;
  if v_before.state is distinct from 'filled_or_closed' or v_before.application_intake is distinct from 'closed'
    or v_before.latest_version is distinct from 3 or v_before.published_version is distinct from 3 then
    raise exception 'closing the listing changed its published version or failed to close intake';
  end if;
  if public.publish_public_campaign(v_campaign,2,v_original_request) is distinct from 2 then
    raise exception 'the old publication receipt could not be recovered after closure';
  end if;
  select state,application_intake,latest_version,published_version,published_at,updated_at into strict v_after
  from public.campaigns where id = v_campaign;
  if v_after is distinct from v_before then
    raise exception 'publication replay changed the closed listing or its published pointer';
  end if;
end;
$$;
reset role;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.close_new_ugc_id')::uuid;
  v_close_request constant uuid := 'ac300000-0000-4000-8000-000000000005';
begin
  if (select jsonb_agg(to_jsonb(event) order by event.id) from public.audit_events event
      where event.subject_id = v_campaign and event.request_id is distinct from v_close_request)
      is distinct from current_setting('cosign.test.publication_audit_before_replay')::jsonb
    or (select count(*) from public.audit_events where subject_id = v_campaign and request_id = v_close_request) <> 1
    or not exists (select 1 from public.audit_events where subject_id = v_campaign and request_id = v_close_request
      and action = 'campaign_listing_closed' and details->>'previous_intake' = 'paused' and details->>'published_version' = '3')
    or (select count(*) from cosign_private.campaign_publish_requests where campaign_id = v_campaign) <> 2 then
    raise exception 'publication retries changed the lifecycle audit or duplicated a publication receipt';
  end if;
end;
$$;
rollback;
select 'campaign_publication_receipt_after_lifecycle_changes PASS' as result;

select 'close_campaign_listing PASS' as result;

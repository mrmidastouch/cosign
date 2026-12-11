-- Run after 20261111000400 in the ordered disposable campaign database.
-- Verify the summary RPC applies per-campaign visibility, applicant-review,
-- and budget permissions independently for a real synthetic workspace member.

begin;
do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_campaign_summaries(uuid,timestamptz,uuid,integer)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_campaign_summaries(uuid,timestamptz,uuid,integer)',
        'execute') then
    raise exception 'campaign summary grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.summary_scope_workspace', workspace.id::text, true)
from public.brand_workspaces workspace
join public.profiles brand on brand.id = workspace.profile_id
where brand.handle = 'verified_email_brand';
select set_config('cosign.test.summary_scope_campaign', campaign.id::text, true)
from public.campaigns campaign
where campaign.create_request_id = '91000000-0000-0000-0000-000000000003';

do $$
declare
  v_summary record;
  v_workspace uuid := current_setting('cosign.test.summary_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.summary_scope_campaign')::uuid;
  v_owner_campaign_count integer;
begin
  perform set_config('request.jwt.claim.sub',
    '00000000-0000-0000-0000-000000000025', true);
  select count(*) into v_owner_campaign_count
    from public.list_brand_campaign_summaries(v_workspace, p_limit => 50);
  select * into v_summary
    from public.list_brand_campaign_summaries(v_workspace, p_limit => 50)
    where campaign_id = v_campaign;
  if v_owner_campaign_count < 2 or not found
      or v_summary.budget_visible is not true
      or v_summary.flat_pay_minor <> 15000
      or v_summary.currency_code <> 'USD'
      or v_summary.title <> 'Verified UGC campaign' then
    raise exception 'Brand owner lost full campaign summary access';
  end if;
end;
$$;

insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000198');
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  current_setting('cosign.test.summary_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000198', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_review_applications,
  can_view_budget, updated_by_user_id
) values (
  current_setting('cosign.test.summary_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000198', true, false, false,
  '00000000-0000-0000-0000-000000000025'
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.summary_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000198',
  current_setting('cosign.test.summary_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000025'
);

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000198', true);
set local role authenticated;
do $$
declare
  v_summary record;
  v_workspace uuid := current_setting('cosign.test.summary_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.summary_scope_campaign')::uuid;
  v_count integer;
begin
  select count(*) into v_count
    from public.list_brand_campaign_summaries(v_workspace, p_limit => 50);
  select * into v_summary
    from public.list_brand_campaign_summaries(v_workspace, p_limit => 50);
  if v_count <> 1 or not found or v_summary.campaign_id <> v_campaign
      or v_summary.title <> 'Verified UGC campaign'
      or v_summary.budget_visible is not false
      or v_summary.flat_pay_minor is not null
      or v_summary.currency_code is not null
      or v_summary.commission_terms is not null
      or v_summary.product_terms is not null
      or v_summary.reimbursement_terms is not null
      or v_summary.applicant_count <> 0
      or v_summary.pending_review_count <> 0
      or v_summary.all_pending_review_count <> 0 then
    raise exception 'campaign-only member received an unassigned row or restricted fields';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_review_applications = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.summary_scope_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';
set local role authenticated;
do $$
declare v_summary record;
begin
  select * into v_summary from public.list_brand_campaign_summaries(
    current_setting('cosign.test.summary_scope_workspace')::uuid, p_limit => 50
  );
  if not found or v_summary.applicant_count <= 0
      or v_summary.budget_visible is not false
      or v_summary.flat_pay_minor is not null then
    raise exception 'review permission did not reveal applicant counts independently of budget';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_view_budget = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.summary_scope_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';
set local role authenticated;
do $$
declare v_summary record;
begin
  select * into v_summary from public.list_brand_campaign_summaries(
    current_setting('cosign.test.summary_scope_workspace')::uuid, p_limit => 50
  );
  if not found or v_summary.budget_visible is not true
      or v_summary.flat_pay_minor <> 15000
      or v_summary.currency_code <> 'USD' then
    raise exception 'assigned budget permission did not reveal compensation';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_view_campaigns = false, can_review_applications = false,
    can_view_budget = false, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.summary_scope_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_campaign_summaries(
      current_setting('cosign.test.summary_scope_workspace')::uuid,
      p_limit => 50
    )) <> 0 then
    raise exception 'member without campaign-view access still received summaries';
  end if;
end;
$$;
reset role;
rollback;

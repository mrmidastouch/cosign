begin;

select set_config('cosign.test.billing_workspace', workspace.id::text, true)
from public.brand_workspaces workspace
join public.deals deal on deal.brand_workspace_id = workspace.id
where workspace.created_by_user_id = '00000000-0000-0000-0000-000000000006'
group by workspace.id
having count(distinct deal.campaign_id) > 1
limit 1;

-- Pin acceptance timestamps to prove that the ID tie-breaker never skips or
-- repeats a deal as the workspace owner reads successive pages.
update public.deals
set accepted_at = '2026-10-01 12:00:00.123456+00'
where brand_workspace_id = current_setting('cosign.test.billing_workspace')::uuid;

select set_config('cosign.test.billing_ids', array_agg(id order by id desc)::text, true)
from public.deals
where brand_workspace_id = current_setting('cosign.test.billing_workspace')::uuid;

select set_config('cosign.test.billing_campaign', campaign_id::text, true),
       set_config('cosign.test.billing_assigned_ids', array_agg(id order by id desc)::text, true)
from public.deals
where brand_workspace_id = current_setting('cosign.test.billing_workspace')::uuid
group by campaign_id
order by count(*), campaign_id
limit 1;

do $$
begin
  if has_function_privilege('anon', 'public.list_brand_billing_deals(uuid,timestamptz,uuid,integer)', 'execute')
    or not has_function_privilege('authenticated', 'public.list_brand_billing_deals(uuid,timestamptz,uuid,integer)', 'execute') then
    raise exception 'Brand Billing execute grants are incorrect';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.billing_workspace')::uuid;
  v_expected uuid[] := current_setting('cosign.test.billing_ids')::uuid[];
  v_first record;
  v_tail uuid[];
begin
  select * into strict v_first from public.list_brand_billing_deals(v_workspace, null, null, 1);
  select array_agg(deal_id order by accepted_at desc, deal_id desc) into v_tail
  from public.list_brand_billing_deals(v_workspace, v_first.accepted_at, v_first.deal_id, 50);
  if v_first.deal_id <> v_expected[1]
      or array_prepend(v_first.deal_id, v_tail) is distinct from v_expected
      or v_first.creator_display_name is null
      or (select count(*) from jsonb_object_keys(to_jsonb(v_first))) <> 5
      or not to_jsonb(v_first) ?& array['deal_id', 'campaign_title', 'creator_display_name', 'creator_handle', 'accepted_at']
    then raise exception 'Owner Billing order, cursor, or response projection is incorrect';
  end if;
  begin
    perform public.list_brand_billing_deals(v_workspace, null, v_first.deal_id, 20);
    raise exception 'Brand Billing accepted an incomplete cursor';
  exception when invalid_parameter_value then null;
  end;
end;
$$;
reset role;

insert into auth.users (id) values ('00000000-0000-0000-0000-000000000198');
insert into public.brand_memberships (workspace_id, user_id, role)
values (current_setting('cosign.test.billing_workspace')::uuid, '00000000-0000-0000-0000-000000000198', 'editor');
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_view_budget, can_message_creators, updated_by_user_id
) values (
  current_setting('cosign.test.billing_workspace')::uuid, '00000000-0000-0000-0000-000000000198',
  true, true, false, '00000000-0000-0000-0000-000000000006'
);
insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
values (
  current_setting('cosign.test.billing_workspace')::uuid, '00000000-0000-0000-0000-000000000198',
  current_setting('cosign.test.billing_campaign')::uuid, '00000000-0000-0000-0000-000000000006'
);

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000198', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.billing_workspace')::uuid;
  v_assigned uuid[] := current_setting('cosign.test.billing_assigned_ids')::uuid[];
begin
  if (select array_agg(deal_id order by accepted_at desc, deal_id desc)
      from public.list_brand_billing_deals(v_workspace)) is distinct from v_assigned
      or exists (select 1 from public.list_brand_private_inbox(v_workspace)) then
    raise exception 'Assigned budget scope did not restrict Billing independently of Inbox';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_view_budget = false, can_message_creators = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.billing_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';

set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.billing_workspace')::uuid;
begin
  if not exists (select 1 from public.list_brand_private_inbox(v_workspace)) then
    raise exception 'Messaging-only test actor has no Inbox access';
  end if;
  begin
    perform public.list_brand_billing_deals(v_workspace);
    raise exception 'Messaging-only access exposed Billing';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_view_budget = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.billing_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';
update public.brand_memberships
set revoked_at = now()
where workspace_id = current_setting('cosign.test.billing_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000198';

set local role authenticated;
do $$
begin
  perform public.list_brand_billing_deals(current_setting('cosign.test.billing_workspace')::uuid);
  raise exception 'Revoked membership retained Billing access';
exception when insufficient_privilege then null;
end;
$$;

rollback;
select 'brand_billing_deals PASS' as result;

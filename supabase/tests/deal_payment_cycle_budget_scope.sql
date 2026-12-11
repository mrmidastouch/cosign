-- Uses the ordered signed two-installment fixture and reads financial data
-- through the normal RPCs. Membership and permission changes roll back.
begin;

do $$
begin
  if has_function_privilege('anon', 'public.list_deal_payment_cycles(uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.list_deal_payment_cycles(uuid)', 'execute')
      or has_function_privilege('authenticated', 'cosign_private.list_deal_payment_cycles(uuid)', 'execute')
      or has_function_privilege('service_role', 'cosign_private.list_deal_payment_cycles(uuid)', 'execute') then
    raise exception 'installment reader grants expose the unchecked implementation';
  end if;
end;
$$;

select set_config('cosign.test.installment_scope_deal', deal.id::text, true),
  set_config('cosign.test.installment_scope_workspace', deal.brand_workspace_id::text, true),
  set_config('cosign.test.installment_scope_campaign', deal.campaign_id::text, true),
  set_config('cosign.test.installment_scope_creator', deal.creator_user_id::text, true),
  set_config('cosign.test.installment_scope_owner', owner.user_id::text, true)
from public.deals deal
join lateral (
  select membership.user_id from public.brand_memberships membership
  where membership.workspace_id = deal.brand_workspace_id
    and membership.role = 'owner' and membership.revoked_at is null
  order by membership.user_id limit 1
) owner on true
where deal.id = '97000000-0000-0000-0000-000000000100';

insert into auth.users (id) values ('b3200000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role) values (
  current_setting('cosign.test.installment_scope_workspace')::uuid,
  'b3200000-0000-4000-8000-000000000001', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_approve_deliverables,
  can_view_budget, can_manage_spend, updated_by_user_id
) values (
  current_setting('cosign.test.installment_scope_workspace')::uuid,
  'b3200000-0000-4000-8000-000000000001', true, true, false, false,
  current_setting('cosign.test.installment_scope_owner')::uuid
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.installment_scope_workspace')::uuid,
  'b3200000-0000-4000-8000-000000000001',
  current_setting('cosign.test.installment_scope_campaign')::uuid,
  current_setting('cosign.test.installment_scope_owner')::uuid
);

select set_config('request.jwt.claim.sub', 'b3200000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_deal_payment_cycles(current_setting('cosign.test.installment_scope_deal')::uuid);
    raise exception 'an assigned review-only Brand member read the installment amounts';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_view_budget = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.installment_scope_workspace')::uuid
  and user_id = 'b3200000-0000-4000-8000-000000000001';

set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_scope_deal')::uuid;
  v_actor text;
  v_cycles integer;
  v_amount bigint;
  v_preflight record;
begin
  foreach v_actor in array array[
    'b3200000-0000-4000-8000-000000000001',
    current_setting('cosign.test.installment_scope_creator'),
    current_setting('cosign.test.installment_scope_owner')
  ] loop
    perform set_config('request.jwt.claim.sub', v_actor, true);
    select count(*), sum(cycle.amount_minor) into v_cycles, v_amount
    from public.list_deal_payment_cycles(v_deal) cycle where cycle.contract_version = 2;
    select * into strict v_preflight from public.get_deal_payment_preflight(v_deal);
    if v_cycles <> 2 or v_amount is distinct from 10001::bigint
        or v_preflight.contract_version <> 2 or v_preflight.obligation_id is null
        or not exists (
          select 1 from public.list_deal_payment_cycles(v_deal) cycle
          where cycle.obligation_id = v_preflight.obligation_id
            and cycle.amount_minor = v_preflight.amount_minor
        ) then
      raise exception 'an authorized party did not receive the exact current signed installments';
    end if;
  end loop;
end;
$$;
reset role;

-- The membership and budget permission are still active after unassignment.
delete from public.brand_workspace_campaign_assignments
where workspace_id = current_setting('cosign.test.installment_scope_workspace')::uuid
  and user_id = 'b3200000-0000-4000-8000-000000000001';

select set_config('request.jwt.claim.sub', 'b3200000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.installment_scope_deal')::uuid;
begin
  begin
    perform * from public.list_deal_payment_cycles(v_deal);
    raise exception 'an unassigned budget member retained installment access';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_deal_payment_preflight(v_deal);
    raise exception 'an unassigned budget member retained preflight access';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_payment_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'deal_payment_cycle_budget_scope PASS' as result;

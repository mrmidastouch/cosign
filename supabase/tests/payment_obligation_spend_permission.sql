-- Run after 20261104000500_payment_obligation_spend_permission.sql in the
-- disposable database assembled by test-campaign-migrations.sh.

do $$
begin
  if has_function_privilege('anon',
        'public.create_deal_payment_obligation(uuid,integer,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.create_deal_payment_obligation(uuid,integer,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.create_deal_payment_obligation_unverified(uuid,integer,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.record_brand_payment_submission(uuid,integer,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.record_brand_payment_submission(uuid,integer,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.record_brand_payment_submission_unverified(uuid,integer,uuid)', 'execute') then
    raise exception 'Brand spend guard grants are too broad or missing';
  end if;
end;
$$;

begin;
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000099');
insert into public.brand_memberships (workspace_id, user_id, role)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000099', 'editor'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000098';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_edit_campaigns,
  can_review_applications, can_approve_deliverables, can_message_creators,
  can_view_budget, can_manage_spend, can_invite_members, updated_by_user_id
)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000099',
  true, false, false, false, false, true, false, false,
  '00000000-0000-0000-0000-000000000006'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000098';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select deal.brand_workspace_id, '00000000-0000-0000-0000-000000000099',
  deal.campaign_id, '00000000-0000-0000-0000-000000000006'
from public.deals deal
where deal.id = '97000000-0000-0000-0000-000000000098';

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000099', true);
set local role authenticated;
do $$
declare
  v_denied boolean := false;
  v_preflight_rows integer;
  v_history_rows integer;
begin
  begin
    perform * from public.create_deal_payment_obligation(
      '97000000-0000-0000-0000-000000000098', 1,
      'f4000000-0000-0000-0000-000000000099'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_payment_permission_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'budget-only member created or accessed a payment obligation';
  end if;

  -- Budget visibility is deliberately separate from payment mutation access.
  select pg_catalog.count(*) into v_preflight_rows
  from public.get_deal_payment_preflight(
    '97000000-0000-0000-0000-000000000098'
  );
  if v_preflight_rows <> 1 then
    raise exception 'budget-only member could not read payment preflight';
  end if;
  select pg_catalog.count(*) into v_history_rows
  from public.list_deal_payment_event_history(
    '97000000-0000-0000-0000-000000000098', null, 10
  );
  if v_history_rows = 0 then
    raise exception 'budget-only member could not read the safe payment history';
  end if;
  perform * from public.get_brand_payment_obligation_summary(
    current_setting('cosign.test.brand_verification_workspace')::uuid
  );

  begin
    perform * from public.record_brand_payment_submission(
      '97000000-0000-0000-0000-000000000098', 1,
      'f4000000-0000-0000-0000-000000000100'
    );
    raise exception 'budget-only member submitted a payment report';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_payment_permission_required' then raise; end if;
  end;
  begin
    perform * from public.record_brand_payment_submission_cancellation(
      '97000000-0000-0000-0000-000000000098', 1,
      'f4000000-0000-0000-0000-000000000101'
    );
    raise exception 'budget-only member cancelled a payment report';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_payment_permission_required' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_manage_spend = true
where user_id = '00000000-0000-0000-0000-000000000099';

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000099', true);
set local role authenticated;
do $$
declare
  v_result record;
begin
  select * into v_result from public.create_deal_payment_obligation(
    '97000000-0000-0000-0000-000000000098', 1,
    'f4000000-0000-0000-8000-000000000099'
  );
  if v_result.deal_id <> '97000000-0000-0000-0000-000000000098'
      or v_result.amount_minor <> 12500
      or v_result.currency_code <> 'USD' then
    raise exception 'campaign-assigned spend member did not receive the signed obligation';
  end if;
end;
$$;
reset role;
rollback;

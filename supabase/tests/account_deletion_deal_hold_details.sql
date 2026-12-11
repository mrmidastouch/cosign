-- Rollback-only account deletion preflight and exact deal hold coverage.
begin;
set constraints all deferred;
select set_config('request.jwt.claim.sub', '', true);

insert into auth.users (id, email) values
  ('ad160000-0000-4000-8000-000000000001', 'hold-creator@example.test'),
  ('ad160000-0000-4000-8000-000000000002', 'hold-current-owner@example.test'),
  ('ad160000-0000-4000-8000-000000000003', 'hold-historical-owner@example.test'),
  ('ad160000-0000-4000-8000-000000000004', 'hold-budget-member@example.test'),
  ('ad160000-0000-4000-8000-000000000005', 'hold-other-brand@example.test'),
  ('ad160000-0000-4000-8000-000000000006', 'hold-other-creator@example.test'),
  ('ad160000-0000-4000-8000-000000000007', 'hold-unrelated@example.test');

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('ad160000-0000-4000-8000-000000000011', 'creator', 'deal_hold_creator', 'Hold Creator', 'ad160000-0000-4000-8000-000000000001'),
  ('ad160000-0000-4000-8000-000000000013', 'brand', 'deal_hold_brand', 'Hold Brand', 'ad160000-0000-4000-8000-000000000003'),
  ('ad160000-0000-4000-8000-000000000015', 'brand', 'other_deal_hold_brand', 'Other Brand', 'ad160000-0000-4000-8000-000000000005'),
  ('ad160000-0000-4000-8000-000000000016', 'creator', 'other_deal_hold_creator', 'Other Creator', 'ad160000-0000-4000-8000-000000000006');
insert into public.creator_accounts (user_id, profile_id)
select owner_user_id, id from public.profiles where id in (
  'ad160000-0000-4000-8000-000000000011', 'ad160000-0000-4000-8000-000000000016'
);

-- The historical profile attribution still counts in preflight. Only the
-- live Brand owner membership may receive its deal details.
insert into public.brand_workspaces (id, profile_id, created_by_user_id) values
  ('ad160000-0000-4000-8000-000000000023', 'ad160000-0000-4000-8000-000000000013', 'ad160000-0000-4000-8000-000000000003'),
  ('ad160000-0000-4000-8000-000000000025', 'ad160000-0000-4000-8000-000000000015', 'ad160000-0000-4000-8000-000000000005');
insert into public.brand_memberships (workspace_id, user_id, role, revoked_at) values
  ('ad160000-0000-4000-8000-000000000023', 'ad160000-0000-4000-8000-000000000002', 'owner', null),
  ('ad160000-0000-4000-8000-000000000023', 'ad160000-0000-4000-8000-000000000003', 'owner', now()),
  ('ad160000-0000-4000-8000-000000000023', 'ad160000-0000-4000-8000-000000000004', 'member', null),
  ('ad160000-0000-4000-8000-000000000025', 'ad160000-0000-4000-8000-000000000005', 'owner', null);
insert into public.brand_workspace_member_access (workspace_id, user_id, can_view_budget, updated_by_user_id)
values ('ad160000-0000-4000-8000-000000000023', 'ad160000-0000-4000-8000-000000000004', true,
  'ad160000-0000-4000-8000-000000000002');

create temporary table account_deletion_hold_fixture on commit drop as
select seed.*, gen_random_uuid() as campaign_id, gen_random_uuid() as application_id, gen_random_uuid() as deal_id,
  ('Pinned campaign title ' || seed.n) as pinned_title,
  (case when seed.n = 6 then 'ad160000-0000-4000-8000-000000000025' else 'ad160000-0000-4000-8000-000000000023' end)::uuid as workspace_id,
  (case when seed.n = 6 then 'ad160000-0000-4000-8000-000000000005' else 'ad160000-0000-4000-8000-000000000002' end)::uuid as brand_id,
  (case when seed.n = 6 then 'ad160000-0000-4000-8000-000000000006' else 'ad160000-0000-4000-8000-000000000001' end)::uuid as creator_id,
  (case when seed.n = 6 then 'ad160000-0000-4000-8000-000000000016' else 'ad160000-0000-4000-8000-000000000011' end)::uuid as creator_profile_id
from (values
  (1, 'contract_pending'::public.cosign_deal_stage, '2026-11-10T12:00:00Z'::timestamptz, true, false),
  (2, 'in_progress', '2026-11-10T12:00:00Z', true, true),
  (3, 'read_only_archive', '2026-11-09T12:00:00Z', false, true),
  (4, 'read_only_archive', '2026-11-11T12:00:00Z', false, false),
  (5, 'completed', '2026-11-11T12:00:00Z', false, false),
  (6, 'payment_due', '2026-11-12T12:00:00Z', true, true),
  (7, 'read_only_archive', '2026-11-11T12:00:00Z', false, false)
) seed(n, stage, accepted_at, held_active, held_payment);

insert into public.campaigns (id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id)
select campaign_id, workspace_id, 'ugc', 'invite_only', 2, brand_id, gen_random_uuid()
from account_deletion_hold_fixture;
insert into public.campaign_versions (campaign_id, version, kind, title, brief)
select campaign_id, version, 'ugc',
  case when version = 1 then pinned_title else 'Later draft title ' || n end, 'Disposable hold fixture brief'
from account_deletion_hold_fixture cross join (values (1), (2)) versions(version);
insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
select workspace_id, 'ad160000-0000-4000-8000-000000000004', campaign_id, brand_id
from account_deletion_hold_fixture where n <> 6;

insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state, pitch)
select application_id, campaign_id, 1, creator_id, creator_profile_id, 'accepted', 'Disposable hold fixture application'
from account_deletion_hold_fixture;
insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id, accepted_at)
select deal_id, application_id, campaign_id, 1, workspace_id, creator_id, creator_profile_id, stage, 1, brand_id, accepted_at
from account_deletion_hold_fixture;
insert into public.contract_versions (deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at)
select deal_id, 1, 'signed', '{"flat_pay_minor":12500,"currency_code":"USD"}', 'disposable-hold-fixture',
  brand_id, accepted_at, accepted_at from account_deletion_hold_fixture;
insert into public.deal_payment_obligations (
  deal_id, contract_version, amount_minor, currency_code, funding_status, created_by_user_id,
  installment_sequence, payment_cycle_schedule, installment_due_on,
  processor_funds_received_at, processor_funds_cleared_at, processor_funds_returned_at
)
select fixture.deal_id, 1, 12500, 'USD', payment.status, fixture.brand_id, payment.sequence, 'weekly', date '2026-11-20',
  case when payment.status <> 'not_received' then fixture.accepted_at end,
  case when payment.status = 'cleared' then fixture.accepted_at end,
  case when payment.status = 'returned' then fixture.accepted_at end
from account_deletion_hold_fixture fixture join (values
  (2, 1, 'not_received'), (2, 2, 'received'), (3, 1, 'received'),
  (4, 1, 'cleared'), (5, 1, 'returned'), (6, 1, 'not_received')
) payment(n, sequence, status) using (n);
set constraints all immediate;

do $$
declare
  v_rpc regprocedure := 'public.list_my_account_deletion_deal_holds(timestamptz,uuid,integer)'::regprocedure;
  v_helper regprocedure := 'cosign_private.account_deletion_deal_holds_for(uuid)'::regprocedure;
  v_actor record;
  v_candidates jsonb;
  v_expected jsonb;
  v_visible jsonb;
  v_status jsonb;
  v_before_at timestamptz;
  v_before_id uuid;
  v_page jsonb;
  v_budget_campaign uuid;
  v_invalid record;
begin
  if has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('service_role', v_rpc, 'execute')
      or not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute with grant option')
      or has_function_privilege('anon', v_helper, 'execute')
      or has_function_privilege('authenticated', v_helper, 'execute')
      or has_function_privilege('service_role', v_helper, 'execute')
      or exists (
        select 1 from pg_catalog.pg_proc p cross join lateral pg_catalog.aclexplode(p.proacl) acl
        where p.oid = v_rpc and acl.grantee not in (p.proowner, 'authenticated'::regrole::oid)
      ) then
    raise exception 'Deal hold list or private helper has unexpected grants';
  end if;
  select campaign_id into strict v_budget_campaign from account_deletion_hold_fixture where n = 2;

  for v_actor in select * from (values
    ('ad160000-0000-4000-8000-000000000001', 'creator', 0, 2, 3, 1, 3),
    ('ad160000-0000-4000-8000-000000000002', 'brand', 1, 2, 3, 1, 3),
    ('ad160000-0000-4000-8000-000000000003', 'historical', 1, 2, 3, 0, 0),
    ('ad160000-0000-4000-8000-000000000004', 'budget member', 0, 0, 0, 0, 0),
    ('ad160000-0000-4000-8000-000000000005', 'brand', 1, 1, 1, 6, 6),
    ('ad160000-0000-4000-8000-000000000006', 'creator', 0, 1, 1, 6, 6),
    ('ad160000-0000-4000-8000-000000000007', 'unrelated', 0, 0, 0, 0, 0)
  ) expected(actor_id, actor_kind, workspace_count, active_count, payment_count, first_seed, last_seed) loop
    select coalesce(jsonb_agg(jsonb_build_object('deal_id', deal_id,
        'workspace_id', case when v_actor.actor_kind = 'brand' then workspace_id end,
        'campaign_title', pinned_title, 'accepted_at', accepted_at,
        'active_deal', held_active, 'unresolved_payment', held_payment)
      order by accepted_at desc, deal_id desc), '[]'::jsonb) into v_candidates
    from account_deletion_hold_fixture where n between v_actor.first_seed and v_actor.last_seed;

    perform set_config('request.jwt.claim.sub', v_actor.actor_id, true);
    set local role authenticated;
    v_status := public.get_my_account_deletion_status() -> 'preflight';
    v_expected := jsonb_build_object('workspace_ownership_transfer_count', v_actor.workspace_count,
      'active_deal_count', v_actor.active_count, 'unresolved_payment_count', v_actor.payment_count,
      'open_safety_case_count', 0, 'connected_social_account_count', 0,
      'unresolved_support_ticket_count', 0, 'open_wallet_withdrawal_count', 0,
      'eligible', v_actor.workspace_count + v_actor.active_count + v_actor.payment_count = 0);
    if v_status is distinct from v_expected then
      raise exception 'Aggregate preflight changed for %: %', v_actor.actor_kind, v_status;
    end if;
    if v_actor.actor_kind = 'budget member' and not cosign_private.brand_workspace_member_has_permission(
        'ad160000-0000-4000-8000-000000000023', v_actor.actor_id::uuid, 'view_budget', v_budget_campaign) then
      raise exception 'Budget delegate fixture has no effective campaign budget access';
    end if;

    select coalesce(jsonb_agg(to_jsonb(hold) - 'ordinality' order by hold.ordinality), '[]'::jsonb) into v_visible
    from public.list_my_account_deletion_deal_holds() with ordinality hold;
    if v_visible is distinct from v_candidates then
      raise exception 'Deal hold visibility, pinned title, or reason flags are wrong for %', v_actor.actor_kind;
    end if;

    -- Limit one crosses both equal accepted_at rows using the UUID tiebreaker.
    v_before_at := null;
    v_before_id := null;
    for page_index in 0..jsonb_array_length(v_candidates) loop
      select to_jsonb(hold), hold.accepted_at, hold.deal_id into v_page, v_before_at, v_before_id
      from public.list_my_account_deletion_deal_holds(v_before_at, v_before_id, 1) hold;
      if v_page is distinct from v_candidates->page_index then
        raise exception 'Deal hold cursor skipped, overlapped or leaked a row for % at page %', v_actor.actor_kind, page_index;
      end if;
    end loop;
    reset role;
  end loop;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', 'ad160000-0000-4000-8000-000000000001', true);
  for v_invalid in select * from (values
    (null::timestamptz, null::uuid, 0), (null, null, 51), (null, null, null),
    (now(), null, 1), (null, gen_random_uuid(), 1)
  ) invalid(before_at, before_id, max_rows) loop
    begin
      perform * from public.list_my_account_deletion_deal_holds(v_invalid.before_at, v_invalid.before_id, v_invalid.max_rows);
      raise exception 'Invalid deal hold cursor or page limit succeeded';
    exception when invalid_parameter_value then
      if sqlerrm <> 'invalid_account_deletion_deal_hold_page' then raise; end if;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform * from public.list_my_account_deletion_deal_holds();
    raise exception 'Deal hold RPC accepted the API role without a signed-in account';
  exception when invalid_authorization_specification then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
  reset role;
end;
$$;

rollback;
select 'account_deletion_deal_hold_details PASS' as result;

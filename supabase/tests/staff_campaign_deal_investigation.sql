-- Run after 20261106000100_staff_campaign_deal_investigation.sql in the
-- disposable migration chain. The payment fixtures come from the preceding
-- installment regression and contain two synthetic obligations for one deal.
begin;

-- The previous legal lifecycle fixture is intentionally rolled back. Create a
-- separate synthetic deal with no obligations so the null-summary path is also
-- exercised without depending on a rolled-back fixture.
set constraints deals_current_contract_version_fk deferred;
insert into auth.users (id)
values ('00000000-0000-0000-0000-000000000103');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  '10000000-0000-0000-0000-000000000103', 'creator',
  'investigation_test_creator', 'Investigation Test Creator',
  '00000000-0000-0000-0000-000000000103', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  '00000000-0000-0000-0000-000000000103',
  '10000000-0000-0000-0000-000000000103'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state, pitch
)
select
  '96000000-0000-0000-0000-000000000103', source.campaign_id,
  source.campaign_version, '00000000-0000-0000-0000-000000000103',
  '10000000-0000-0000-0000-000000000103', 'accepted',
  'Disposable no-payment investigation fixture'
from public.deals source
where source.id = '97000000-0000-0000-0000-000000000100';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select
  '97000000-0000-0000-0000-000000000103', application.id,
  application.campaign_id, application.campaign_version,
  source.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'contract_pending', 1,
  '00000000-0000-0000-0000-000000000026'
from public.campaign_applications application
join public.deals source on source.id = '97000000-0000-0000-0000-000000000100'
where application.id = '96000000-0000-0000-0000-000000000103';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, created_by_user_id
) values (
  '97000000-0000-0000-0000-000000000103', 1, 'draft_generated',
  '{"flat_pay_minor":10001,"currency_code":"USD"}'::jsonb,
  '00000000-0000-0000-0000-000000000026'
);

insert into auth.users (id, email, email_confirmed_at) values
  ('f6100000-0000-0000-0000-000000000001', 'investigator@example.test', now());
select set_config('request.jwt.claim.sub', 'f6100000-0000-0000-0000-000000000001', false);
select set_config('request.jwt.claim.aal', 'aal2', false);
insert into cosign_private.staff_accounts(user_id)
values ('f6100000-0000-0000-0000-000000000001');
insert into cosign_private.staff_capabilities(user_id, capability)
values ('f6100000-0000-0000-0000-000000000001', 'campaign_deals:investigate');

do $$
begin
  if (select count(*) from public.deal_payment_obligations obligation
      where obligation.deal_id = '97000000-0000-0000-0000-000000000100') <> 2 then
    raise exception 'multi-installment fixture did not create two payment obligations';
  end if;
end;
$$;

set role authenticated;
do $$
declare
  v_multi jsonb;
  v_single jsonb;
  v_deal_id uuid := '97000000-0000-0000-0000-000000000100';
  v_single_id uuid;
  v_failed boolean := false;
begin
  v_multi := public.get_staff_campaign_deal_investigation('deal', v_deal_id);
  if v_multi ->> 'found' <> 'true'
      or v_multi #>> '{payment,total}' <> '2'
      or v_multi #>> '{payment,funding_status_counts,not_received}' <> '2'
      or v_multi #>> '{payment,submission_status_counts,not_reported}' <> '2'
      or (select count(*) from pg_catalog.jsonb_object_keys(v_multi -> 'payment')) <> 3 then
    raise exception 'multi-installment payment summary is incomplete or malformed: %', v_multi -> 'payment';
  end if;
  if (v_multi -> 'payment') ?| array[
      'amount_minor', 'obligation_id', 'provider_payment_id', 'processor_reference'
    ] then
    raise exception 'payment summary returned financial or provider identifiers';
  end if;

  v_single_id := '97000000-0000-0000-0000-000000000103';
  v_single := public.get_staff_campaign_deal_investigation('deal', v_single_id);
  if v_single -> 'payment' is distinct from 'null'::jsonb then
    raise exception 'deal without obligations should have a null payment summary';
  end if;

  begin
    perform public.get_staff_campaign_deal_investigation(
      'deal', '97000000-0000-0000-0000-000000000999'
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if v_failed then raise exception 'authorized investigation was denied'; end if;

  if not has_function_privilege('authenticated',
        'public.get_staff_campaign_deal_investigation(text,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.get_staff_campaign_deal_investigation(text,uuid)', 'execute') then
    raise exception 'campaign/deal investigation RPC grants are incorrect';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.aal', 'aal1', false);
set role authenticated;
do $$
declare v_failed boolean := false;
begin
  begin
    perform public.get_staff_campaign_deal_investigation(
      'deal', '97000000-0000-0000-0000-000000000100'
    );
  exception when insufficient_privilege then
    v_failed := true;
  end;
  if not v_failed then raise exception 'AAL1 Staff user investigated a deal'; end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events event
      where event.actor_user_id = 'f6100000-0000-0000-0000-000000000001'
        and event.action = 'staff_campaign_deal_investigation'
        and event.subject_type = 'deal') <> 3 then
    raise exception 'found, no-payment, and not-found investigations were not all audited';
  end if;
end;
$$;

select 'staff_campaign_deal_investigation PASS' as result;
rollback;

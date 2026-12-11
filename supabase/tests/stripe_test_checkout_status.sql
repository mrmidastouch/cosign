-- Rollback-only readback regression. Run after the prior Stripe Test fixture
-- and 20261127001500_stripe_test_checkout_status.sql in the ordered DB suite.
begin;

do $$
begin
  if has_function_privilege('anon', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
      or has_function_privilege('service_role', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_stripe_test_checkout_status(uuid,uuid,uuid,text)', 'execute')
      or has_table_privilege('authenticated', 'cosign_private.stripe_test_payment_charge_receipts', 'select') then
    raise exception 'checkout status grants or receipt privacy are wrong';
  end if;
end;
$$;

-- Preserve an exact quote on the preceding generic-funded fixture. Its old
-- ledger event predates the strict receipt key format and is not a Stripe
-- charge receipt, so recovery must report closed rather than verified.
insert into cosign_private.stripe_test_payment_fee_quotes (
  quote_id, obligation_id, contract_version, creator_amount_minor,
  currency_code, cosign_fee_basis_points, cosign_fee_minor,
  stripe_fee_basis_points, stripe_fee_fixed_minor, stripe_processing_fee_minor,
  brand_total_minor, fee_schedule_reference, fee_schedule_verified_at,
  fee_schedule_valid_until
)
select '98000000-0000-0000-0000-000000000098', intent.obligation_id,
  intent.contract_version, intent.amount_minor, intent.currency_code,
  50, pg_catalog.round(intent.amount_minor::numeric * 50 / 10000)::bigint,
  0, 0, 0,
  intent.amount_minor + pg_catalog.round(intent.amount_minor::numeric * 50 / 10000)::bigint,
  'local-checkout-status-test', pg_catalog.clock_timestamp(),
  pg_catalog.clock_timestamp() + interval '1 day'
from cosign_private.stripe_test_payment_intents intent
where intent.payment_intent_id = 'pi_staging98';
select set_config('cosign.test.checkout_status_generic_obligation', (
  select intent.obligation_id::text from cosign_private.stripe_test_payment_intents intent
  where intent.payment_intent_id = 'pi_staging98'
), false);

-- Separate generic-funded fixture: same Brand campaign, distinct Creator and
-- exact bound intent/quote, but no Stripe receipt row.
set constraints deals_current_contract_version_fk deferred;
insert into auth.users (id) values ('00000000-0000-0000-0000-000000000099');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('10000000-0000-0000-0000-000000000099', 'creator',
  'stripe_checkout_status_creator_99', 'Checkout Status Creator 99',
  '00000000-0000-0000-0000-000000000099', pg_catalog.clock_timestamp());
insert into public.creator_accounts (user_id, profile_id)
values ('00000000-0000-0000-0000-000000000099',
  '10000000-0000-0000-0000-000000000099');
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state, pitch
)
select '96000000-0000-0000-0000-000000000099', deal.campaign_id,
  deal.campaign_version, '00000000-0000-0000-0000-000000000099',
  '10000000-0000-0000-0000-000000000099', 'accepted', 'Disposable status fixture'
from public.deals deal where deal.id = '97000000-0000-0000-0000-000000000098';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version, accepted_by_user_id
)
select '97000000-0000-0000-0000-000000000099', application.id,
  application.campaign_id, application.campaign_version, base.brand_workspace_id,
  application.creator_user_id, application.creator_profile_id, 'payment_due', 1,
  '00000000-0000-0000-0000-000000000006'
from public.campaign_applications application
join public.deals base on base.id = '97000000-0000-0000-0000-000000000098'
where application.id = '96000000-0000-0000-0000-000000000099';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  '97000000-0000-0000-0000-000000000099', 1, 'signed',
  pg_catalog.jsonb_build_object('flat_pay_minor', 12500, 'currency_code', 'USD',
    'commission_terms', null, 'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'on_completion')),
  'local-checkout-status-test-v1', '00000000-0000-0000-0000-000000000006',
  pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp()
);
\if :{?test_stripe_receipt_isolation}
-- Earlier fixtures may predate structured campaign checklists. The cycle
-- reader requires pinned work, including for the one-time flat payment.
insert into public.deal_deliverables (deal_id, campaign_item_id, position, title)
select deal.id, '44d70000-0000-4000-8000-000000000002', 1, 'Receipt fixture work'
from public.deals deal
where deal.id in ('97000000-0000-0000-0000-000000000098', '97000000-0000-0000-0000-000000000099')
  and not exists (select 1 from public.deal_deliverables item where item.deal_id = deal.id);
\endif
insert into public.deal_payment_obligations (
  id, deal_id, contract_version, amount_minor, currency_code, created_by_user_id, deliverable_ids
) values (
  '99000000-0000-0000-0000-000000000099',
  '97000000-0000-0000-0000-000000000099', 1, 12500, 'USD',
  '00000000-0000-0000-0000-000000000006',
  array(select item.id from public.deal_deliverables item
    where item.deal_id = '97000000-0000-0000-0000-000000000099' order by item.position, item.id)
);
insert into cosign_private.stripe_test_payment_intents (
  obligation_id, contract_version, amount_minor, currency_code, idempotency_key
) values (
  '99000000-0000-0000-0000-000000000099', 1, 12500, 'USD',
  'cosign_staging_pi_99000000-0000-0000-0000-000000000099'
);
\if :{?test_stripe_jwt_claims}
-- The claims fixture will bind this reservation through the service RPC.
\else
update cosign_private.stripe_test_payment_intents set
  payment_intent_id = 'pi_terminal99', payment_intent_status = 'requires_payment_method',
  bound_at = pg_catalog.clock_timestamp()
where obligation_id = '99000000-0000-0000-0000-000000000099';
\endif
insert into cosign_private.stripe_test_payment_fee_quotes (
  quote_id, obligation_id, contract_version, creator_amount_minor, currency_code,
  cosign_fee_basis_points, cosign_fee_minor, stripe_fee_basis_points,
  stripe_fee_fixed_minor, stripe_processing_fee_minor, brand_total_minor,
  fee_schedule_reference, fee_schedule_verified_at, fee_schedule_valid_until
) values (
  '98000000-0000-0000-0000-000000000099',
  '99000000-0000-0000-0000-000000000099', 1, 12500, 'USD',
  50, 63, 0, 0, 0, 12563, 'local-checkout-status-test',
  pg_catalog.clock_timestamp(), pg_catalog.clock_timestamp() + interval '1 day'
);

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
begin
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099',
      '99000000-0000-0000-0000-000000000099',
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99') <> 'unverified' then
    raise exception 'exact bound checkout must remain unverified before a Stripe receipt';
  end if;
end;
$$;
reset role;

\if :{?test_stripe_receipt_isolation}
-- The obligation above was seeded directly. Give it its ordinary creation
-- event so the receipt projection also runs through a nonempty second page.
insert into cosign_private.deal_payment_events (
  obligation_id, event_type, actor_user_id, request_id, occurred_at
) values (
  '99000000-0000-0000-0000-000000000099', 'obligation_created',
  '00000000-0000-0000-0000-000000000006',
  '44d70000-0000-4000-8000-000000000001', pg_catalog.clock_timestamp()
);
\endif

select set_config('cosign.test.checkout_status_obligation',
  '99000000-0000-0000-0000-000000000099', false);
select set_config('cosign.test.checkout_status_gross', '12563', false);
select set_config('cosign.test.checkout_status_event_time', (
  pg_catalog.date_trunc('second', pg_catalog.clock_timestamp()) + interval '2 seconds'
)::text, false);
\if :{?test_stripe_jwt_claims}
\ir stripe_test_service_role_jwt.sql
\else
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_result record;
begin
  select * into v_result from public.apply_verified_stripe_test_payment_succeeded_event(
    '99000000-0000-0000-0000-000000000099', 'evt_checkout99',
    current_setting('cosign.test.checkout_status_event_time')::timestamptz,
    current_setting('cosign.test.checkout_status_gross')::bigint,
    'USD', repeat('e', 64), 'pi_terminal99',
    '98000000-0000-0000-0000-000000000099'
  );
  if v_result.duplicate or v_result.funding_status <> 'received' then
    raise exception 'canonical exact Stripe Test charge receipt was not applied';
  end if;
end;
$$;
reset role;
\endif

select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.checkout_status_obligation')::uuid;
begin
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099', v_obligation,
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99') <> 'verified' then
    raise exception 'exact immutable charge receipt did not return verified';
  end if;
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099', v_obligation,
      '98000000-0000-0000-0000-000000000098', 'pi_staging98') <> 'unverified'
      or public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099', v_obligation,
      '98000000-0000-0000-0000-000000000099', 'pi_other98') <> 'unverified'
      or public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099', v_obligation,
      null, 'pi_terminal99') <> 'unverified' then
    raise exception 'mismatched quote/intent or malformed scope was not fail closed';
  end if;
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000098',
      current_setting('cosign.test.checkout_status_generic_obligation')::uuid,
      '98000000-0000-0000-0000-000000000098', 'pi_staging98') <> 'closed' then
    raise exception 'generic terminal funding without a Stripe receipt was not closed';
  end if;
end;
$$;
reset role;

insert into auth.users (id) values ('b2d66987-68a7-4c7f-acea-17a754927111');
insert into public.brand_memberships (workspace_id, user_id, role)
select deal.brand_workspace_id, 'b2d66987-68a7-4c7f-acea-17a754927111', 'member'
from public.deals deal where deal.id = '97000000-0000-0000-0000-000000000099';
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_view_budget, can_manage_spend,
  access_version, updated_by_user_id
)
select deal.brand_workspace_id, 'b2d66987-68a7-4c7f-acea-17a754927111', true, true, false,
  1, '00000000-0000-0000-0000-000000000006'
from public.deals deal where deal.id = '97000000-0000-0000-0000-000000000099';
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
)
select deal.brand_workspace_id, 'b2d66987-68a7-4c7f-acea-17a754927111', deal.campaign_id,
  '00000000-0000-0000-0000-000000000006'
from public.deals deal where deal.id = '97000000-0000-0000-0000-000000000099';

select set_config('request.jwt.claim.sub', 'b2d66987-68a7-4c7f-acea-17a754927111', false);
set role authenticated;
do $$
begin
  begin
    perform public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099',
      '99000000-0000-0000-0000-000000000099',
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99'
    );
    raise exception 'view-only teammate read checkout status';
  exception when insufficient_privilege then
    if sqlerrm <> 'stripe_test_payment_checkout_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
update public.brand_workspace_member_access access set can_manage_spend = true,
  access_version = 2
where access.user_id = 'b2d66987-68a7-4c7f-acea-17a754927111'
  and access.workspace_id = (select deal.brand_workspace_id from public.deals deal
    where deal.id = '97000000-0000-0000-0000-000000000099');
set role authenticated;
do $$
begin
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099',
      '99000000-0000-0000-0000-000000000099',
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99') <> 'verified' then
    raise exception 'view-and-spend teammate could not read checkout status';
  end if;
end;
$$;
reset role;
update public.brand_workspace_member_access access set can_manage_spend = false,
  access_version = 3
where access.user_id = 'b2d66987-68a7-4c7f-acea-17a754927111'
  and access.workspace_id = (select deal.brand_workspace_id from public.deals deal
    where deal.id = '97000000-0000-0000-0000-000000000099');
set role authenticated;
do $$
begin
  begin
    perform public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099',
      '99000000-0000-0000-0000-000000000099',
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99'
    );
    raise exception 'revoked spend grant retained checkout status access';
  exception when insufficient_privilege then
    if sqlerrm <> 'stripe_test_payment_checkout_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

\if :{?test_stripe_jwt_claims}
-- The historical local clear below deliberately predates receipt isolation.
\elif :{?test_stripe_receipt_isolation}
\ir stripe_test_receipt_isolation.sql
\else
-- Reversal requires an exact-PaymentIntent provider adjustment receipt. The
-- local_test clear only supplies the prerequisite the adjustment RPC requires.
insert into cosign_private.deal_payment_provider_adapters (provider_code, verified_events_enabled)
values ('local_test', true)
on conflict (provider_code) do update set verified_events_enabled = true;
select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.checkout_status_obligation')::uuid;
  v_result record;
begin
  select * into v_result from public.apply_verified_deal_payment_provider_event(
    v_obligation, 'local_test', 'evt_clearcheckout99', 'funds_cleared',
    current_setting('cosign.test.checkout_status_event_time')::timestamptz + interval '1 second',
    12500, 'USD', repeat('c', 64), null
  );
  if v_result.funding_status <> 'cleared' then raise exception 'clear prerequisite failed'; end if;
  select * into v_result from public.apply_verified_stripe_test_payment_adjustment_provider_event(
    'evt_refundcheckout99', 'refund',
    current_setting('cosign.test.checkout_status_event_time')::timestamptz + interval '2 seconds',
    12500, 'USD', repeat('d', 64), 'pi_terminal99', 're_checkout99'
  );
  if v_result.total_adjusted_minor <> 12500 then raise exception 'refund evidence missing'; end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare v_obligation uuid := current_setting('cosign.test.checkout_status_obligation')::uuid;
begin
  if public.get_my_stripe_test_checkout_status(
      '97000000-0000-0000-0000-000000000099', v_obligation,
      '98000000-0000-0000-0000-000000000099', 'pi_terminal99') <> 'reversed' then
    raise exception 'exact full-principal adjustment did not return reversed';
  end if;
end;
$$;
reset role;
\endif

rollback;
\if :{?test_stripe_jwt_claims}
select 'stripe_test_service_role_jwt PASS' as result;
\elif :{?test_stripe_receipt_isolation}
select 'stripe_test_receipt_isolation PASS' as result;
\else
select 'stripe_test_checkout_status PASS' as result;
\endif

-- Disposable referral policy and ledger fixtures. All writes roll back.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('8e100000-0000-4000-8000-000000000001', 'referral-release-owner@example.test', now(), now(), now()),
  ('8e100000-0000-4000-8000-000000000002', 'referral-release-brand@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('8e200000-0000-4000-8000-000000000001', 'creator', 'referral_release_owner', 'Referral Release Owner', '8e100000-0000-4000-8000-000000000001'),
  ('8e200000-0000-4000-8000-000000000002', 'brand', 'referral_release_brand', 'Referral Release Brand', '8e100000-0000-4000-8000-000000000002');

-- Establish a genuine historical claim before introducing the elapsed reward.
update cosign_private.referral_program_configuration
set program_enabled = true, launch_at = now() - interval '1 day',
    refund_dispute_window_days = 30, has_ever_been_enabled = true
where singleton;

insert into cosign_private.referral_rewards
  (receiver_user_id, idempotency_key, reward_type, currency_code, amount_minor, status, eligible_at, available_at)
values ('8e100000-0000-4000-8000-000000000001', 'referral-release-history', 'creator_earnings_100', 'USD',
        500, 'available', now() - interval '2 days', now() - interval '1 day');

select set_config('request.jwt.claim.sub', '8e100000-0000-4000-8000-000000000001', true);
set local role authenticated;
select claim_id as historical_claim_id
from public.claim_referral_rewards('8e300000-0000-4000-8000-000000000001', 'USD') \gset
reset role;
select set_config('test.referral_historical_claim_id', :'historical_claim_id', true);

insert into cosign_private.referral_rewards
  (receiver_user_id, idempotency_key, reward_type, currency_code, amount_minor, status, eligible_at, available_at)
values
  ('8e100000-0000-4000-8000-000000000001', 'referral-release-due', 'creator_earnings_1000', 'USD', 700, 'pending', now() - interval '1 hour', null),
  ('8e100000-0000-4000-8000-000000000001', 'referral-release-future', 'creator_earnings_5000', 'USD', 80, 'pending', now() + interval '1 day', null),
  ('8e100000-0000-4000-8000-000000000001', 'referral-release-existing', 'transaction_commission', 'EUR', 27, 'available', now() - interval '2 days', now() - interval '1 day'),
  ('8e100000-0000-4000-8000-000000000002', 'referral-release-brand', 'brand_first_paid_campaign', 'USD', 150, 'pending', now() - interval '1 hour', null);

create function pg_temp.assert_referral_release_blocked(p_program_enabled boolean, p_claim_error text)
returns void language plpgsql as $$
declare
  v_dashboard jsonb;
  v_receipt record;
  v_retry record;
  v_claim_id uuid := current_setting('test.referral_historical_claim_id')::uuid;
  v_request_id uuid := '8e300000-0000-4000-8000-000000000002';
begin
  v_dashboard := public.get_referral_dashboard();
  if (v_dashboard ->> 'program_enabled')::boolean is distinct from p_program_enabled
    or (v_dashboard ->> 'referral_access_enabled')::boolean is distinct from false
    or v_dashboard -> 'summary' is distinct from '{"signups":0,"qualified":0,"pending":{"USD":780},"available":{"EUR":27},"claimed":{"USD":500},"balance":{"USD":500}}'::jsonb
    or (select count(*) from jsonb_array_elements(v_dashboard -> 'rewards') as reward
        where reward ->> 'status' = 'pending') <> 2 then
    raise exception 'gated dashboard changed reward visibility or balances';
  end if;

  begin
    -- EUR is already available; an elapsed-pending-only assertion would miss this case.
    perform public.claim_referral_rewards(v_request_id, 'EUR');
    raise exception 'new claim succeeded behind the referral gate';
  exception when sqlstate '55000' or insufficient_privilege then
    if sqlerrm is distinct from p_claim_error then raise; end if;
  end;

  select * into strict v_receipt from public.get_my_referral_claim_receipts(array[
    '8e300000-0000-4000-8000-000000000001'::uuid, v_request_id
  ]);
  select * into strict v_retry from public.claim_referral_rewards(
    '8e300000-0000-4000-8000-000000000001', 'USD');
  if v_receipt.claim_id is distinct from v_claim_id or v_receipt.amount_minor is distinct from 500::bigint
    or v_receipt.currency_code is distinct from 'USD'
    or v_retry.claim_id is distinct from v_claim_id or v_retry.amount_minor is distinct from 500::bigint
    or v_retry.currency_code is distinct from 'USD' then
    raise exception 'historical claim failed exact receipt or retry under the gate';
  end if;
end;
$$;

update cosign_private.referral_program_configuration set program_enabled = false where singleton;
set local role authenticated;
select pg_temp.assert_referral_release_blocked(false, 'referral_program_not_available');
reset role;

update cosign_private.referral_program_configuration
set program_enabled = true, launch_at = now() + interval '1 day'
where singleton;
set local role authenticated;
select pg_temp.assert_referral_release_blocked(false, 'referral_program_not_available');
reset role;

update cosign_private.referral_program_configuration set launch_at = now() - interval '1 day' where singleton;
-- Test the guard even if an elapsed reward still exists after the code was disabled.
update cosign_private.referral_codes set disabled_at = now()
where owner_user_id = '8e100000-0000-4000-8000-000000000001';
set local role authenticated;
select pg_temp.assert_referral_release_blocked(true, 'referral_access_disabled');
reset role;

do $$
begin
  if (select count(*) from cosign_private.referral_rewards reward
      where reward.idempotency_key in ('referral-release-due', 'referral-release-future', 'referral-release-brand')
        and reward.status = 'pending' and reward.available_at is null and reward.claimed_at is null) <> 3
    or (select count(*) from cosign_private.referral_claims claim
        where claim.user_id = '8e100000-0000-4000-8000-000000000001') <> 1
    or (select count(*) from cosign_private.creator_wallet_ledger_entries entry
        where entry.owner_user_id = '8e100000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'gated dashboard or claim persisted an unauthorized transition or credit';
  end if;
end;
$$;

update cosign_private.referral_codes set disabled_at = null
where owner_user_id = '8e100000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare
  v_dashboard jsonb;
  v_claim record;
  v_retry record;
  v_request_id uuid := '8e300000-0000-4000-8000-000000000002';
begin
  v_dashboard := public.get_referral_dashboard();
  if (v_dashboard ->> 'referral_access_enabled')::boolean is distinct from true
    or v_dashboard -> 'summary' is distinct from '{"signups":0,"qualified":0,"pending":{"USD":80},"available":{"EUR":27,"USD":700},"claimed":{"USD":500},"balance":{"USD":500}}'::jsonb then
    raise exception 'active dashboard did not release only the elapsed own reward';
  end if;

  select * into strict v_claim from public.claim_referral_rewards(v_request_id, 'USD');
  select * into strict v_retry from public.claim_referral_rewards(v_request_id, 'USD');
  if v_claim.amount_minor is distinct from 700::bigint or v_claim.currency_code is distinct from 'USD'
    or v_claim.claim_id is distinct from v_retry.claim_id or v_claim.amount_minor is distinct from v_retry.amount_minor
    or (public.get_referral_dashboard() #>> '{summary,balance,USD}')::bigint is distinct from 1200::bigint then
    raise exception 'active Creator wallet claim did not credit the exact net reward once';
  end if;

  perform set_config('request.jwt.claim.sub', '8e100000-0000-4000-8000-000000000002', true);
  if exists (select 1 from public.get_my_referral_claim_receipts(array[v_request_id])) then
    raise exception 'different account read the Creator claim';
  end if;
  -- Direct claim must also release the current Brand's elapsed reward without a dashboard visit.
  select * into strict v_claim from public.claim_referral_rewards(v_request_id, 'USD');
  if v_claim.amount_minor is distinct from 150::bigint or v_claim.claim_id is not distinct from v_retry.claim_id then
    raise exception 'direct active claim did not release only the Brand reward';
  end if;
end;
$$;
reset role;

do $$
begin
  if has_function_privilege('anon', 'cosign_private.lock_active_referral_reward_program()', 'EXECUTE')
    or has_function_privilege('authenticated', 'cosign_private.lock_active_referral_reward_program()', 'EXECUTE')
    or has_function_privilege('service_role', 'cosign_private.lock_active_referral_reward_program()', 'EXECUTE') then
    raise exception 'private referral program lock was granted to a client role';
  end if;

  if (select count(*) from cosign_private.referral_claim_items item
      join cosign_private.referral_rewards reward on reward.id = item.reward_id
      where (reward.idempotency_key, item.amount_minor) in (('referral-release-due', 700), ('referral-release-brand', 150))
        and reward.status = 'claimed' and reward.available_at is not null and reward.claimed_at is not null) <> 2
    or (select count(*) from cosign_private.creator_wallet_ledger_entries entry
        where entry.entry_type = 'referral_claim'
          and entry.owner_user_id in ('8e100000-0000-4000-8000-000000000001', '8e100000-0000-4000-8000-000000000002')) <> 3
    or not exists (select 1 from cosign_private.referral_rewards reward
        where reward.idempotency_key = 'referral-release-future'
          and reward.status = 'pending' and reward.available_at is null) then
    raise exception 'active claim and replay did not preserve exact reward and ledger rows';
  end if;
end;
$$;

rollback;
select 'referral_reward_release_gate PASS' as result;

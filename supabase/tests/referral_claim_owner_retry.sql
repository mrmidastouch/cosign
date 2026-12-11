-- Disposable local claim fixture. The arbitrary test hold, activation and
-- ledger entries roll back; this does not select a real release period.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('8d100000-0000-4000-8000-000000000001', 'referral-claim-owner@example.test', now(), now(), now()),
  ('8d100000-0000-4000-8000-000000000002', 'referral-claim-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('8d200000-0000-4000-8000-000000000001', 'creator', 'referral_claim_owner', 'Referral Owner', '8d100000-0000-4000-8000-000000000001'),
  ('8d200000-0000-4000-8000-000000000002', 'creator', 'referral_claim_other', 'Referral Other', '8d100000-0000-4000-8000-000000000002');
insert into cosign_private.referral_rewards
  (receiver_user_id, idempotency_key, reward_type, currency_code, amount_minor, status, eligible_at, available_at)
values ('8d100000-0000-4000-8000-000000000001', 'local-claim-owner-test', 'creator_earnings_100', 'USD', 500, 'available', now(), now());

select pg_catalog.set_config('request.jwt.claim.sub', '8d100000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$ begin
  if exists (select 1 from public.get_my_referral_claim_receipts(
      array['8d300000-0000-4000-8000-000000000001'::uuid])) then
    raise exception 'uncommitted request returned a receipt';
  end if;
  begin
    perform public.claim_referral_rewards('8d300000-0000-4000-8000-000000000001', 'USD');
    raise exception 'disabled program allowed a claim';
  exception when sqlstate '55000' then
    if sqlerrm <> 'referral_program_not_available' then raise; end if;
  end;
end $$;
reset role;
update cosign_private.referral_program_configuration
set program_enabled = true, launch_at = now() - interval '1 day',
    refund_dispute_window_days = 30, has_ever_been_enabled = true
where singleton;
set local role authenticated;
do $$
declare first_claim record; retry_claim record;
begin
  select * into first_claim from public.claim_referral_rewards('8d300000-0000-4000-8000-000000000001', 'USD');
  select * into retry_claim from public.claim_referral_rewards('8d300000-0000-4000-8000-000000000001', 'USD');
  if first_claim.claim_id is distinct from retry_claim.claim_id or first_claim.amount_minor <> 500
      or retry_claim.amount_minor <> 500 then raise exception 'claim retry changed receipt'; end if;
  begin
    perform public.claim_referral_rewards('8d300000-0000-4000-8000-000000000001', 'EUR');
    raise exception 'claim request reused for a different currency';
  exception when sqlstate '22023' then
    if sqlerrm <> 'referral_claim_request_reused' then raise; end if;
  end;
end $$;
select pg_catalog.set_config('request.jwt.claim.sub', '8d100000-0000-4000-8000-000000000002', true);
do $$ begin
  if exists (select 1 from public.get_my_referral_claim_receipts(
      array['8d300000-0000-4000-8000-000000000001'::uuid])) then
    raise exception 'another authenticated account saw the receipt';
  end if;
  begin
    perform public.claim_referral_rewards('8d300000-0000-4000-8000-000000000001', 'USD');
    raise exception 'other owner received claim or reward';
  exception when sqlstate '55000' then
    if sqlerrm <> 'no_referral_rewards_available' then raise; end if;
  end;
end $$;
reset role;
update cosign_private.referral_program_configuration set program_enabled = false where singleton;
select pg_catalog.set_config('request.jwt.claim.sub', '8d100000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare receipt record;
begin
  select * into strict receipt from public.get_my_referral_claim_receipts(array[
    '8d300000-0000-4000-8000-000000000001'::uuid, '8d300000-0000-4000-8000-000000000002'::uuid]);
  if receipt.request_id <> '8d300000-0000-4000-8000-000000000001'::uuid
      or receipt.amount_minor <> 500 or receipt.currency_code <> 'USD' then
    raise exception 'historical claim receipt did not match the original credit';
  end if;
  begin
    perform public.get_my_referral_claim_receipts(array[null::uuid]);
    raise exception 'invalid receipt request was accepted';
  exception when sqlstate '22023' then
    if sqlerrm <> 'invalid_referral_claim_receipt_request' then raise; end if;
  end;
end $$;
reset role;
do $$ begin
  if has_function_privilege('anon', 'public.get_my_referral_claim_receipts(uuid[])', 'execute')
    or has_function_privilege('service_role', 'public.get_my_referral_claim_receipts(uuid[])', 'execute') then
    raise exception 'claim receipt lookup granted to an unexpected role';
  end if;
  if (select count(*) from cosign_private.referral_claims where user_id = '8d100000-0000-4000-8000-000000000001') <> 1
    or (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id = '8d100000-0000-4000-8000-000000000001' and entry_type = 'referral_claim') <> 1 then
    raise exception 'retry created duplicate claim or ledger entry';
  end if;
end $$;
rollback;
select 'referral_claim_owner_retry PASS' as result;

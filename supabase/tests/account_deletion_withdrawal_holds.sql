-- Read-only holds use existing wallet records and work before profile setup.
-- All synthetic rows are rolled back, with withdrawal execution left off.
begin;

insert into auth.users (id, email)
values ('a7180000-0000-4000-8000-000000000001', 'deletion-hold-owner@example.test'),
       ('a7180000-0000-4000-8000-000000000002', 'deletion-hold-other@example.test'),
       ('a7180000-0000-4000-8000-000000000003', 'deletion-hold-empty@example.test');

insert into cosign_private.creator_wallet_accounts (owner_user_id, currency_code)
select id, 'USD' from auth.users where id in (
  'a7180000-0000-4000-8000-000000000001', 'a7180000-0000-4000-8000-000000000002'
);

insert into cosign_private.creator_wallet_withdrawal_quotes (
  wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor,
  stripe_fee_minor, payout_amount_minor, wallet_revision, minimum_amount_minor,
  fee_schedule_reference, expires_at
)
select wallet_id, owner_user_id, 'USD', position * 1000, 10, 20, position * 1000 - 30,
  revision, 100, 'rollback-only fixture', now() + interval '5 minutes'
from cosign_private.creator_wallet_accounts
cross join generate_series(1, 4) position
where (owner_user_id = 'a7180000-0000-4000-8000-000000000001' and position <= 3)
   or (owner_user_id = 'a7180000-0000-4000-8000-000000000002' and position = 4);

insert into cosign_private.creator_wallet_withdrawal_requests (
  withdrawal_id, request_id, quote_id, wallet_id, owner_user_id, currency_code,
  amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor, fee_schedule_reference,
  status, payout_state, payout_attempt, requested_at, cancelled_at
)
select ('a7181000-0000-4000-8000-00000000000' || (amount_minor / 1000)::text)::uuid,
  gen_random_uuid(), quote_id, wallet_id, owner_user_id, currency_code,
  amount_minor, cosign_fee_minor, stripe_fee_minor, payout_amount_minor, fee_schedule_reference,
  case when amount_minor = 3000 then 'cancelled' else 'requested' end,
  case when amount_minor = 3000 then 'cancelled'
       when amount_minor = 1000 then 'pending' else 'not_started' end,
  case when amount_minor = 1000 then 1 else 0 end,
  case when amount_minor < 3000 then timestamptz '2026-01-01 10:00:00.000001+00'
       else timestamptz '2026-01-02 10:00:00+00' end,
  case when amount_minor = 3000 then timestamptz '2026-01-02 12:00:00+00' end
from cosign_private.creator_wallet_withdrawal_quotes
where owner_user_id in ('a7180000-0000-4000-8000-000000000001', 'a7180000-0000-4000-8000-000000000002');

do $$
begin
  if has_function_privilege('anon', 'public.list_my_account_deletion_withdrawal_holds(timestamptz,uuid,integer)', 'execute')
      or (select withdrawals_enabled from cosign_private.creator_wallet_withdrawal_policy where singleton) then
    raise exception 'Withdrawal reads must require authentication and keep writes gated';
  end if;
end;
$$;

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub', 'a7180000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare
  v_first record;
  v_second record;
  v_status jsonb := public.get_my_account_deletion_status();
begin
  if v_status #>> '{preflight,open_wallet_withdrawal_count}' is distinct from '2'
      or v_status #>> '{preflight,eligible}' is distinct from 'false'
      or v_status -> 'request' is distinct from 'null'::jsonb then
    raise exception 'Expected two withdrawal holds without a deletion request';
  end if;

  select * into strict v_first from public.list_my_account_deletion_withdrawal_holds(p_limit => 1);
  select * into strict v_second from public.list_my_account_deletion_withdrawal_holds(
    v_first.occurred_at, v_first.entry_id, 2);
  if v_first.amount_minor <> 2000 or v_first.payout_state <> 'not_started'
      or v_second.amount_minor <> 1000 or v_second.payout_state <> 'pending'
      or exists (select 1 from public.list_my_account_deletion_withdrawal_holds(
        v_second.occurred_at, v_second.entry_id, 2)) then
    raise exception 'Withdrawal holds leaked closed/other-owner rows or failed stable paging';
  end if;

  begin
    perform public.list_my_account_deletion_withdrawal_holds(p_before_at => v_first.occurred_at);
    raise exception 'A partial cursor was accepted';
  exception when invalid_parameter_value then null;
  end;
  if public.get_my_account_deletion_status() is distinct from v_status then
    raise exception 'Reading holds changed deletion status';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a7180000-0000-4000-8000-000000000002', true);
do $$
declare v_only record;
begin
  select * into strict v_only from public.list_my_account_deletion_withdrawal_holds();
  if v_only.amount_minor <> 4000 then raise exception 'Expected only the active actor’s withdrawal'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'a7180000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from public.list_my_account_deletion_withdrawal_holds()) then
    raise exception 'An account with no open withdrawals received another owner’s data';
  end if;
end;
$$;
reset role;
rollback;
select 'account_deletion_withdrawal_holds PASS' as result;

-- Return lifetime campaign earnings from the complete immutable wallet ledger.
-- This is gross campaign money that actually entered the Cosign Wallet; it is
-- independent of the bounded recent-activity list and is not reduced by later
-- withdrawals or adjustments. Referral credits remain separately itemized.
create or replace function public.get_my_creator_wallet_snapshot()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_balances jsonb;
  v_entries jsonb;
  v_lifetime_campaign_earnings jsonb;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.profiles profile
    where profile.owner_user_id = v_user_id and profile.kind = 'creator'
  ) then
    raise exception 'creator_profile_required' using errcode = '42501';
  end if;

  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'currency_code', balance.currency_code,
      'balance_minor', least(
        greatest(balance.balance_minor, -9007199254740991::numeric),
        9007199254740991::numeric
      )::bigint
    ) order by balance.currency_code
  ), '[]'::jsonb)
  into v_balances
  from (
    select entry.currency_code, sum(entry.amount_minor)::numeric as balance_minor
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_user_id
    group by entry.currency_code
  ) balance;

  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'currency_code', earning.currency_code,
      'amount_minor', least(
        greatest(earning.amount_minor, 0::numeric),
        9007199254740991::numeric
      )::bigint
    ) order by earning.currency_code
  ), '[]'::jsonb)
  into v_lifetime_campaign_earnings
  from (
    select entry.currency_code, sum(entry.amount_minor)::numeric as amount_minor
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_user_id
      and entry.entry_type = 'creator_payment'
      and entry.amount_minor > 0
    group by entry.currency_code
  ) earning;

  select coalesce(pg_catalog.jsonb_agg(
    pg_catalog.jsonb_build_object(
      'entry_id', recent.id,
      'currency_code', recent.currency_code,
      'amount_minor', recent.amount_minor,
      'entry_type', recent.entry_type,
      'deal_id', recent.deal_id,
      'created_at', recent.created_at
    ) order by recent.created_at desc, recent.id desc
  ), '[]'::jsonb)
  into v_entries
  from (
    select entry.id, entry.currency_code, entry.amount_minor,
      entry.entry_type, entry.deal_id, entry.created_at
    from cosign_private.creator_wallet_ledger_entries entry
    where entry.owner_user_id = v_user_id
    order by entry.created_at desc, entry.id desc
    limit 40
  ) recent;

  return pg_catalog.jsonb_build_object(
    'balances', v_balances,
    'entries', v_entries,
    'lifetime_campaign_earnings', v_lifetime_campaign_earnings
  );
end;
$$;
revoke all on function public.get_my_creator_wallet_snapshot()
  from public, anon;
grant execute on function public.get_my_creator_wallet_snapshot()
  to authenticated;

comment on function public.get_my_creator_wallet_snapshot() is
  'Returns owner-scoped recorded wallet balances, the latest 40 ledger rows, and gross lifetime campaign payments credited to the internal wallet by currency. Lifetime campaign earnings exclude pending obligations, referral credits, and withdrawals.';

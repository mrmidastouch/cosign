-- Include the Creator's own withdrawal history and short-lived fee quotes in
-- account export. Match the owner-facing Wallet fields while excluding wallet
-- internals, fee schedule references, connected-account IDs, and Stripe IDs.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_creator_withdrawals_base;
revoke all on function public.export_my_account_data_creator_withdrawals_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_data jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  v_export := public.export_my_account_data_creator_withdrawals_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v4',
    'data', v_data || pg_catalog.jsonb_build_object(
      'creator_wallet_withdrawal_quotes', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'quote_id', quote.quote_id,
          'currency_code', quote.currency_code,
          'amount_minor', quote.amount_minor,
          'cosign_fee_minor', quote.cosign_fee_minor,
          'stripe_fee_minor', quote.stripe_fee_minor,
          'payout_amount_minor', quote.payout_amount_minor,
          'minimum_amount_minor', quote.minimum_amount_minor,
          'quoted_at', quote.quoted_at,
          'expires_at', quote.expires_at,
          'consumed_at', quote.consumed_at,
          'consumed', quote.consumed_at is not null
        ) order by quote.quoted_at, quote.quote_id)
        from cosign_private.creator_wallet_withdrawal_quotes quote
        where quote.owner_user_id = v_actor
      ), '[]'::jsonb),
      'creator_wallet_withdrawals', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'withdrawal_id', withdrawal.withdrawal_id,
          'request_id', withdrawal.request_id,
          'quote_id', withdrawal.quote_id,
          'currency_code', withdrawal.currency_code,
          'amount_minor', withdrawal.amount_minor,
          'cosign_fee_minor', withdrawal.cosign_fee_minor,
          'stripe_fee_minor', withdrawal.stripe_fee_minor,
          'payout_amount_minor', withdrawal.payout_amount_minor,
          'status', withdrawal.status,
          'payout_state', withdrawal.payout_state,
          'provider_error_code', withdrawal.provider_error_code,
          'requested_at', withdrawal.requested_at,
          'cancelled_at', withdrawal.cancelled_at,
          'paid_at', withdrawal.paid_at
        ) order by withdrawal.requested_at desc, withdrawal.withdrawal_id desc)
        from cosign_private.creator_wallet_withdrawal_requests withdrawal
        where withdrawal.owner_user_id = v_actor
      ), '[]'::jsonb)
    ),
    'exclusions', coalesce(v_export -> 'exclusions', '[]'::jsonb)
      || pg_catalog.jsonb_build_array(
        'Stripe connected-account and transfer/payout identifiers, raw provider events, and internal payout fee-schedule references are excluded.'
      )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v4';
comment on function public.export_my_account_data(uuid) is
  'Returns the authenticated owner allowlist and authorized deal records, Brand team access, and the requester’s own withdrawal quotes and complete withdrawal history. Provider account identifiers, Stripe IDs, and internal fee schedule references are excluded.';

commit;

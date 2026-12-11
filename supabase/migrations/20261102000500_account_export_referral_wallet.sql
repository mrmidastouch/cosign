-- Include the newly added referral and wallet records in the existing
-- owner-scoped account export. Keep the original allowlisted exporter as the
-- source for profiles, campaigns, contracts, messages, and payment records;
-- this wrapper adds only records owned by the authenticated account.

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_base;
revoke all on function public.export_my_account_data_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_existing_data jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  v_export := public.export_my_account_data_base(p_request_id);
  v_existing_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-02.v2',
    'data', v_existing_data || pg_catalog.jsonb_build_object(
      'referral_codes', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'code', code.code,
          'created_at', code.created_at,
          'disabled_at', code.disabled_at
        ))
        from cosign_private.referral_codes code
        where code.owner_user_id = v_actor
      ), '[]'::jsonb),
      'referral_attributions', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_strip_nulls(
          pg_catalog.jsonb_build_object(
            'direction', case when attribution.referrer_user_id = v_actor
              then 'referrer' else 'referred' end,
            'referral_code', attribution.referral_code,
            'attributed_at', attribution.attributed_at,
            'qualified_at', attribution.qualified_at,
            'other_member', case when attribution.referrer_user_id = v_actor
              then pg_catalog.jsonb_build_object(
                'display_name', coalesce(profile.display_name, 'Cosign member'),
                'role', profile.kind
              ) else null end
          )
        ) order by attribution.attributed_at)
        from cosign_private.referral_attributions attribution
        left join lateral (
          select candidate.display_name, candidate.kind
          from public.profiles candidate
          where candidate.owner_user_id = attribution.referred_user_id
          order by candidate.created_at desc
          limit 1
        ) profile on true
        where attribution.referrer_user_id = v_actor
          or attribution.referred_user_id = v_actor
      ), '[]'::jsonb),
      'referral_rewards', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'reward_type', reward.reward_type,
          'currency_code', reward.currency_code,
          'amount_minor', reward.amount_minor,
          'status', reward.status,
          'eligible_at', reward.eligible_at,
          'created_at', reward.created_at,
          'available_at', reward.available_at,
          'claimed_at', reward.claimed_at,
          'reversed_at', reward.reversed_at,
          'deal_id', reward.deal_id
        ) order by reward.created_at)
        from cosign_private.referral_rewards reward
        where reward.receiver_user_id = v_actor
      ), '[]'::jsonb),
      'referral_claims', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'currency_code', claim.currency_code,
          'amount_minor', claim.amount_minor,
          'created_at', claim.created_at
        ) order by claim.created_at)
        from cosign_private.referral_claims claim
        where claim.user_id = v_actor
      ), '[]'::jsonb),
      'creator_wallet_ledger', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'currency_code', entry.currency_code,
          'amount_minor', entry.amount_minor,
          'entry_type', entry.entry_type,
          'deal_id', entry.deal_id,
          'created_at', entry.created_at
        ) order by entry.created_at)
        from cosign_private.creator_wallet_ledger_entries entry
        where entry.owner_user_id = v_actor
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;
comment on function public.export_my_account_data(uuid) is
  'Returns the original allowlisted account export plus the signed-in owner’s referral, reward, claim, and wallet-ledger records; excludes other users’ IDs and provider payloads.';

-- The 14-day review submission window was a source default, not an Owner
-- decision. Keep already-open windows intact, but do not open new review
-- windows until an authorized operator configures a duration after approval.
begin;

do $$
declare
  v_window_seconds integer;
begin
  select configuration.submission_window_seconds into v_window_seconds
  from cosign_private.deal_review_configuration configuration
  where configuration.singleton;

  if v_window_seconds is not null and v_window_seconds <> 14 * 24 * 60 * 60 then
    raise exception 'deal_review_window_configuration_changed';
  end if;
end;
$$;

alter table cosign_private.deal_review_configuration
  alter column submission_window_seconds drop not null;

update cosign_private.deal_review_configuration
set submission_window_seconds = null,
    configured_at = pg_catalog.clock_timestamp()
where singleton
  and submission_window_seconds = 14 * 24 * 60 * 60;

create or replace function public.set_deal_review_submission_window(p_seconds integer)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if p_seconds is not null and (p_seconds < 60 or p_seconds > 31536000) then
    raise exception 'invalid_review_window' using errcode = '22023';
  end if;

  insert into cosign_private.deal_review_configuration(
    singleton, submission_window_seconds, configured_at
  ) values (true, p_seconds, pg_catalog.clock_timestamp())
  on conflict (singleton) do update set
    submission_window_seconds = excluded.submission_window_seconds,
    configured_at = excluded.configured_at;

  if p_seconds is null then
    return;
  end if;

  perform cosign_private.ensure_deal_review_window(eligible.deal_id)
  from (
    select distinct entry.deal_id
    from cosign_private.creator_wallet_ledger_entries entry
    join public.deals deal on deal.id = entry.deal_id
    where entry.entry_type = 'creator_payment'
      and entry.amount_minor > 0
      and deal.stage = 'completed'
  ) eligible;
end;
$$;
revoke all on function public.set_deal_review_submission_window(integer)
  from public, anon, authenticated;
grant execute on function public.set_deal_review_submission_window(integer)
  to service_role;
comment on function public.set_deal_review_submission_window(integer) is
  'Sets or clears the optional double-blind deal review window. NULL keeps new review windows closed until an approved duration is configured; only the service role can change it.';

commit;

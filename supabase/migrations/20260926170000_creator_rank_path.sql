-- Full Creator rank-path read for the Office preview. Rank names, thresholds,
-- and unlocks come only from active founder-configured milestones.
-- Client access is owner-scoped through auth.uid(); configuration stays private.

create function public.get_my_creator_rank_path()
returns table (
  credits_balance bigint,
  private_campaign_access boolean,
  rank_path jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_balance bigint;
  v_private_campaign_access boolean;
begin
  perform cosign_private.require_complete_creator(v_actor);

  select coalesce(sum(entry.amount), 0)::bigint into v_balance
    from cosign_private.creator_credit_ledger_entries entry
    join lateral (
      select event.state from cosign_private.creator_credit_ledger_events event
        where event.entry_id = entry.entry_id
        order by event.event_id desc limit 1
    ) latest on latest.state = 'posted'
    where entry.creator_user_id = v_actor;

  select coalesce((
    select milestone.private_campaign_access
      from cosign_private.creator_rank_milestones milestone
      where milestone.active and milestone.credits_required <= v_balance
      order by milestone.credits_required desc, milestone.sort_order desc
      limit 1
  ), false) into v_private_campaign_access;

  credits_balance := v_balance;
  private_campaign_access := v_private_campaign_access;
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'rank_key', milestone.rank_key,
      'display_name', milestone.display_name,
      'credits_required', milestone.credits_required,
      'sort_order', milestone.sort_order,
      'private_campaign_access', milestone.private_campaign_access
    ) order by milestone.credits_required, milestone.sort_order
  ), '[]'::jsonb) into rank_path
    from cosign_private.creator_rank_milestones milestone
    where milestone.active;
  return next;
end;
$$;
revoke all on function public.get_my_creator_rank_path()
  from public, anon, authenticated;
grant execute on function public.get_my_creator_rank_path() to authenticated;
comment on function public.get_my_creator_rank_path() is
  'Returns only the signed-in Creator’s verified Credits balance and active founder-configured rank milestones.';

begin;

-- The starting rank is not an earned milestone. Keep this denominator aligned
-- with milestones_completed and Circle eligibility without changing rank rules.
create or replace function public.get_my_creator_progression()
returns table (
  credits_balance bigint,
  rank_configured boolean,
  current_rank_key text,
  current_rank_name text,
  current_rank_credits integer,
  next_rank_key text,
  next_rank_name text,
  next_rank_credits integer,
  credits_to_next_rank bigint,
  milestones_completed integer,
  milestones_total integer,
  private_campaign_access boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_balance bigint;
  v_total integer;
  v_current cosign_private.creator_rank_milestones%rowtype;
  v_next cosign_private.creator_rank_milestones%rowtype;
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

  select count(*)::integer into v_total
    from cosign_private.creator_rank_milestones milestone where milestone.active;
  select * into v_current
    from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.credits_required <= v_balance
    order by milestone.credits_required desc, milestone.sort_order desc limit 1;
  select * into v_next
    from cosign_private.creator_rank_milestones milestone
    where milestone.active and milestone.credits_required > v_balance
    order by milestone.credits_required, milestone.sort_order limit 1;

  credits_balance := v_balance;
  rank_configured := v_total > 0;
  current_rank_key := v_current.rank_key;
  current_rank_name := v_current.display_name;
  current_rank_credits := v_current.credits_required;
  next_rank_key := v_next.rank_key;
  next_rank_name := v_next.display_name;
  next_rank_credits := v_next.credits_required;
  credits_to_next_rank := case when v_next.rank_key is null then null
    else greatest(v_next.credits_required::bigint - v_balance, 0) end;
  milestones_total := (
    select count(*)::integer from cosign_private.creator_rank_milestones milestone
      where milestone.active and milestone.credits_required > 0
  );
  milestones_completed := (
    select count(*)::integer from cosign_private.creator_rank_milestones milestone
      where milestone.active and milestone.credits_required > 0
        and milestone.credits_required <= v_balance
  );
  private_campaign_access := coalesce(v_current.private_campaign_access, false);
  return next;
end;
$$;

commit;

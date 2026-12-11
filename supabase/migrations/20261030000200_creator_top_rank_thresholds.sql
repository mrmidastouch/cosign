-- Finalize the top of the Creator rank ladder using the founder-delegated
-- product reference: Featured at 3,500 and Icon at 5,000 Credits. Both top
-- ranks unlock private invite-only campaign access. Credits remain sourced
-- only from the existing server-verified progression ledger.

do $$
begin
  if exists (
    select 1
      from cosign_private.creator_rank_milestones milestone
      where (milestone.credits_required in (3500, 5000)
          or milestone.sort_order in (6, 7))
        and milestone.rank_key not in ('featured', 'icon')
  ) then
    raise exception 'creator_rank_threshold_conflict';
  end if;
end;
$$;

insert into cosign_private.creator_rank_milestones (
  rank_key, display_name, credits_required, sort_order,
  private_campaign_access, active
)
values
  ('featured', 'Featured', 3500, 6, true, true),
  ('icon', 'Icon', 5000, 7, true, true)
on conflict (rank_key) do update
  set display_name = excluded.display_name,
      credits_required = excluded.credits_required,
      sort_order = excluded.sort_order,
      private_campaign_access = excluded.private_campaign_access,
      active = excluded.active;

comment on table cosign_private.creator_rank_milestones is
  'Server-only Creator rank configuration. Featured (3,500 Credits) and Icon (5,000 Credits) are the two ranks that unlock private invite-only campaigns.';

-- Run after 20261030000200_creator_top_rank_thresholds.sql.
begin;
do $$
declare
  v_featured cosign_private.creator_rank_milestones%rowtype;
  v_icon cosign_private.creator_rank_milestones%rowtype;
begin
  select * into v_featured
    from cosign_private.creator_rank_milestones
    where rank_key = 'featured';
  if not found then
    raise exception 'featured rank is missing';
  end if;
  select * into v_icon
    from cosign_private.creator_rank_milestones
    where rank_key = 'icon';
  if not found then
    raise exception 'icon rank is missing';
  end if;
  if v_featured.display_name <> 'Featured'
      or v_featured.credits_required <> 3500
      or v_featured.sort_order <> 6
      or not v_featured.private_campaign_access
      or not v_featured.active then
    raise exception 'Featured must be active at 3,500 Credits with private campaign access';
  end if;
  if v_icon.display_name <> 'Icon'
      or v_icon.credits_required <> 5000
      or v_icon.sort_order <> 7
      or not v_icon.private_campaign_access
      or not v_icon.active then
    raise exception 'Icon must be active at 5,000 Credits with private campaign access';
  end if;
  if exists (
    select 1 from cosign_private.creator_rank_milestones milestone
      where milestone.active
        and milestone.rank_key in (
          'starter', 'rising', 'trusted', 'proven', 'standout'
        )
        and milestone.private_campaign_access
  ) then
    raise exception 'private campaign access must stay limited to the top two ranks';
  end if;
end;
$$;
rollback;

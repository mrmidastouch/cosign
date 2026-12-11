-- Activate Credits awards for database-verified Creator progression events,
-- add only the lower non-private reference ranks, and expose an owner-scoped
-- task snapshot. The two private-campaign ranks remain intentionally unset.

insert into cosign_private.creator_credit_award_rules (
  source_type, amount, reason_code, active
) values
  ('creator_profile_completed', 100, 'creator_profile_published', true),
  ('campaign_application_submitted', 10, 'campaign_application_submitted', true),
  ('deal_deliverable_approved', 25, 'deal_deliverable_approved', true)
on conflict (source_type) do nothing;

-- These are the lower five names and thresholds from the documented reference
-- ladder. They carry no private-campaign access; Featured and Icon remain open.
insert into cosign_private.creator_rank_milestones (
  rank_key, display_name, credits_required, sort_order,
  private_campaign_access, active
)
select defaults.rank_key, defaults.display_name, defaults.credits_required,
  defaults.sort_order, defaults.private_campaign_access, defaults.active
from (values
  ('starter'::text, 'Starter'::text, 0, 1::smallint, false, true),
  ('rising'::text, 'Rising'::text, 250, 2::smallint, false, true),
  ('trusted'::text, 'Trusted'::text, 750, 3::smallint, false, true),
  ('proven'::text, 'Proven'::text, 1500, 4::smallint, false, true),
  ('standout'::text, 'Standout'::text, 2500, 5::smallint, false, true)
) as defaults (
  rank_key, display_name, credits_required, sort_order,
  private_campaign_access, active
)
where not exists (
  select 1 from cosign_private.creator_rank_milestones
)
on conflict do nothing;

create function public.get_my_creator_quests()
returns table (
  task_key text,
  title text,
  description text,
  completed_count bigint,
  reward_credits integer,
  repeatable boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  perform cosign_private.require_complete_creator(v_actor);

  return query
    with task_catalog (
      task_key, title, description, source_type, repeatable, display_order
    ) as (
      values
        ('profile_publish'::text, 'Publish your profile'::text,
          'Earn Credits when your Creator profile is published.'::text,
          'creator_profile_completed'::text, false, 1),
        ('campaign_application'::text, 'Apply to a campaign'::text,
          'Earn Credits for each campaign application you submit.'::text,
          'campaign_application_submitted'::text, true, 2),
        ('approved_deliverable'::text, 'Get a deliverable approved'::text,
          'Earn Credits when a brand approves a deliverable.'::text,
          'deal_deliverable_approved'::text, true, 3)
    ), event_counts as (
      select event.source_type, pg_catalog.count(*)::bigint as completed_count
        from cosign_private.creator_verified_progress_events event
        where event.creator_user_id = v_actor
        group by event.source_type
    )
    select task.task_key,
      task.title,
      task.description,
      coalesce(events.completed_count, 0::bigint),
      case when rule.active then rule.amount else 0 end,
      task.repeatable
    from task_catalog task
    left join event_counts events on events.source_type = task.source_type
    left join cosign_private.creator_credit_award_rules rule
      on rule.source_type = task.source_type
    order by task.display_order;
end;
$$;
revoke all on function public.get_my_creator_quests()
  from public, anon, authenticated;
grant execute on function public.get_my_creator_quests() to authenticated;
comment on function public.get_my_creator_quests() is
  'Returns the signed-in complete Creator’s verified profile, application, and approved-deliverable task counts with current active per-event Credits rewards.';

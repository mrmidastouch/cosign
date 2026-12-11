-- The widget selects across the Creator's active deals, independently of
-- which pages they have loaded in Calendar.
create function public.get_my_creator_deadline_widget()
returns table (
  deal_id uuid,
  title text,
  brand_display_name text,
  due_at timestamptz
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_now timestamptz := pg_catalog.statement_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  return query
  select deal.id, version.title, brand.display_name, version.due_at
  from public.deals deal
  join public.campaign_versions version
    on version.campaign_id = deal.campaign_id and version.version = deal.campaign_version
  join public.brand_workspaces workspace on workspace.id = deal.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
    and brand.kind = 'brand'::public.cosign_profile_kind
  where deal.creator_user_id = v_actor
    and deal.stage in (
      'signed_pre_start'::public.cosign_deal_stage,
      'in_progress'::public.cosign_deal_stage,
      'creator_marked_complete'::public.cosign_deal_stage,
      'brand_dispute'::public.cosign_deal_stage
    )
    and pg_catalog.isfinite(version.due_at)
  order by (version.due_at < v_now),
    case when version.due_at >= v_now then version.due_at end asc,
    case when version.due_at < v_now then version.due_at end desc,
    deal.id
  limit 1;
end;
$$;

revoke all on function public.get_my_creator_deadline_widget()
  from public, anon, authenticated, service_role;
grant execute on function public.get_my_creator_deadline_widget() to authenticated;

comment on function public.get_my_creator_deadline_widget() is
  'Returns the next pinned active Creator deal deadline, or the most recent overdue deadline if none are upcoming.';

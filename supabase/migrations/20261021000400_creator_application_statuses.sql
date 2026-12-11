-- Batch the signed-in Creator's own application states for the public Board.
-- This lets clients replace a misleading Apply action without exposing the
-- application table or issuing one request per campaign card.

create function public.get_creator_application_statuses(
  p_campaign_ids uuid[],
  p_campaign_versions integer[]
)
returns table (
  campaign_id uuid,
  campaign_version integer,
  application_id uuid,
  application_state public.cosign_application_state
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_requested_count integer;
begin
  if v_user_id is null then
    raise exception 'Authentication required' using errcode = '28000';
  end if;

  if p_campaign_ids is null
      or p_campaign_versions is null
      or cardinality(p_campaign_ids) = 0
      or cardinality(p_campaign_ids) > 50
      or cardinality(p_campaign_ids) <> cardinality(p_campaign_versions) then
    raise exception 'Invalid campaign status query' using errcode = '22023';
  end if;

  if exists (
    select 1
    from unnest(p_campaign_ids, p_campaign_versions)
      as requested(requested_campaign_id, requested_version)
    where requested_campaign_id is null or requested_version is null
      or requested_version <= 0
  ) then
    raise exception 'Invalid campaign status query' using errcode = '22023';
  end if;

  select count(*) into v_requested_count
  from (
    select requested_campaign_id, requested_version
    from unnest(p_campaign_ids, p_campaign_versions)
      as requested(requested_campaign_id, requested_version)
    group by requested_campaign_id, requested_version
  ) as unique_requests;

  if v_requested_count <> cardinality(p_campaign_ids) then
    raise exception 'Duplicate campaign status query' using errcode = '22023';
  end if;

  return query
  select application.campaign_id,
         application.campaign_version,
         application.id,
         application.state
  from public.campaign_applications as application
  join unnest(p_campaign_ids, p_campaign_versions)
    as requested(requested_campaign_id, requested_version)
    on requested.requested_campaign_id = application.campaign_id
    and requested.requested_version = application.campaign_version
  where application.creator_user_id = v_user_id;
end;
$$;

revoke all on function public.get_creator_application_statuses(uuid[], integer[])
  from public, anon, authenticated;
grant execute on function public.get_creator_application_statuses(uuid[], integer[])
  to authenticated;

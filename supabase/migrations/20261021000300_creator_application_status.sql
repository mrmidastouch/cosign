-- Let a Creator read the status of their own application for one brief version.
-- This adds no table access and does not expose another Creator's application.

create function public.get_creator_application_status(
  p_campaign_id uuid,
  p_campaign_version integer
)
returns table (
  application_id uuid,
  application_state public.cosign_application_state
)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_campaign_id is null or p_campaign_version is null
      or p_campaign_version <= 0 then
    raise exception 'invalid_application_status_request'
      using errcode = '22023';
  end if;

  return query
    select application.id, application.state
    from public.campaign_applications application
    where application.creator_user_id = v_actor
      and application.campaign_id = p_campaign_id
      and application.campaign_version = p_campaign_version;
end;
$$;

revoke all on function public.get_creator_application_status(uuid, integer)
  from public, anon;
grant execute on function public.get_creator_application_status(uuid, integer)
  to authenticated;

begin;
-- Evidence only. One manual, provider-verified report refresh can be counted
-- in the frozen Creator day regardless of how many channels or providers were
-- refreshed. It does not establish that the report was viewed or award Credits.
create function cosign_private.daily_quest_metric_refresh_evidence(
  p_creator uuid, p_start timestamptz, p_end timestamptz, p_as_of timestamptz
) returns text[] language plpgsql stable security definer set search_path = '' as $$
declare v_id text;
begin
  if p_creator is null or p_start is null or p_end is null or p_as_of is null
      or p_end <= p_start or p_end - p_start > interval '26 hours'
      or p_as_of < p_start or p_as_of > p_end then
    raise exception 'invalid_daily_quest_progress_window' using errcode = '22023';
  end if;
  select evidence.id into v_id from (
    select 'youtube:' || event.id::text as id, event.observed_at
      from cosign_private.daily_quest_youtube_metric_refresh_evidence event
      where event.creator_user_id = p_creator and event.observed_at >= p_start
        and event.observed_at < p_end and event.observed_at <= p_as_of
    union all
    select event.platform || ':' || event.id::text as id, event.observed_at
      from cosign_private.daily_quest_social_metric_refresh_evidence event
      where event.creator_user_id = p_creator and event.observed_at >= p_start
        and event.observed_at < p_end and event.observed_at <= p_as_of
  ) evidence order by evidence.observed_at, evidence.id limit 1;
  return case when v_id is null then array[]::text[] else array[v_id] end;
end;
$$;
revoke all on function cosign_private.daily_quest_metric_refresh_evidence(uuid,timestamptz,timestamptz,timestamptz)
  from public, anon, authenticated, service_role;
comment on function cosign_private.daily_quest_metric_refresh_evidence(uuid,timestamptz,timestamptz,timestamptz) is
  'Internal owner-scoped manual verified refresh evidence, capped at one per frozen day; no assignment, view proof or award.';
commit;

begin;

-- Internal evidence only. Include verified Instagram public posts from active
-- Instagram connections alongside YouTube and TikTok public posts.
-- Prefix IDs by provider so identical IDs across networks cannot collide.
create or replace function cosign_private.daily_quest_public_post_evidence(
  p_creator uuid, p_start timestamptz, p_end timestamptz, p_as_of timestamptz
) returns text[] language plpgsql stable security definer set search_path = '' as $$
declare v_ids text[];
begin
  if p_creator is null or p_start is null or p_end is null or p_as_of is null
      or p_end <= p_start or p_end - p_start > interval '26 hours'
      or p_as_of < p_start or p_as_of > p_end then
    raise exception 'invalid_daily_quest_progress_window' using errcode = '22023';
  end if;
  select coalesce(array_agg(evidence_id order by evidence_id), array[]::text[]) into v_ids from (
    select distinct 'youtube:' || media.video_id as evidence_id
      from cosign_private.youtube_campaign_media_snapshots media
      where media.creator_user_id = p_creator and media.verified
        and media.published_at >= p_start and media.published_at < p_end
        and media.published_at <= p_as_of and media.retrieved_at <= p_as_of
    union
    select distinct 'tiktok:' || media.content_id as evidence_id
      from cosign_private.creator_performance_snapshots media
      where media.creator_user_id = p_creator and media.provider = 'tiktok' and media.verified
        and media.granted_scopes @> array['video.list']::text[]
        and media.content_created_at >= p_start and media.content_created_at < p_end
        and media.content_created_at <= p_as_of and media.retrieved_at <= p_as_of
    union
    select distinct 'instagram:' || media.content_id as evidence_id
      from cosign_private.instagram_campaign_media_snapshots media
      join public.creator_social_connections connection
        on connection.id = media.connection_id
        and connection.creator_user_id = media.creator_user_id
        and connection.platform = 'instagram'::public.cosign_social_platform
        and connection.state in (
          'connected'::public.cosign_social_connection_state,
          'healthy'::public.cosign_social_connection_state,
          'permission_limited'::public.cosign_social_connection_state
        )
      where media.creator_user_id = p_creator and media.verified
        and media.content_created_at >= p_start and media.content_created_at < p_end
        and media.content_created_at <= p_as_of and media.retrieved_at <= p_as_of
  ) evidence;
  return v_ids;
end;
$$;
revoke all on function cosign_private.daily_quest_public_post_evidence(uuid,timestamptz,timestamptz,timestamptz)
  from public, anon, authenticated, service_role;
comment on function cosign_private.daily_quest_public_post_evidence(uuid,timestamptz,timestamptz,timestamptz) is
  'Internal provider-verified YouTube, TikTok, and Instagram public post evidence; does not assign or award Credits.';

create or replace function cosign_private.process_daily_quest_instagram_snapshot()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.verified then
    perform cosign_private.process_daily_quest_evidence(new.creator_user_id, 'public_posts');
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.process_daily_quest_instagram_snapshot()
  from public, anon, authenticated, service_role;

drop trigger if exists daily_quest_instagram_snapshot on cosign_private.instagram_campaign_media_snapshots;
create trigger daily_quest_instagram_snapshot
  after insert or update on cosign_private.instagram_campaign_media_snapshots
  for each row execute function cosign_private.process_daily_quest_instagram_snapshot();

commit;

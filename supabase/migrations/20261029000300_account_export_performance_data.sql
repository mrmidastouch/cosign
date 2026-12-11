-- Extend the signed-in owner's allowlisted export with personal Creator
-- performance snapshots and the Daily Featured opt-in preference.
-- Provider tokens, account/channel identifiers, scopes, and other members'
-- messages remain excluded.
-- Backfill: none; prior export files are immutable and are not regenerated.
-- Access: the existing authenticated RPC retains its reauthentication and
-- owner checks; every added query filters by auth.uid().
-- Repair: forward-only; restore the migration and the prior export function.

begin;

do $$
declare
  v_definition text;
  v_original text;
  v_preference_marker constant text := $marker$    'deletion_requests', coalesce(($marker$;
  v_preference_fields constant text := $fields$    'creator_daily_featured_preference', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'opted_in', preference.opted_in,
        'updated_at', preference.updated_at
      ) order by preference.updated_at desc)
      from cosign_private.creator_daily_featured_preferences preference
      where preference.owner_user_id = v_actor
    ), '[]'::jsonb),
    'creator_tiktok_performance_snapshots', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'content_url', snapshot.content_url,
        'content_created_at', snapshot.content_created_at,
        'reporting_period', snapshot.reporting_period,
        'period_start_at', snapshot.period_start_at,
        'period_end_at', snapshot.period_end_at,
        'view_count', snapshot.view_count,
        'like_count', snapshot.like_count,
        'comment_count', snapshot.comment_count,
        'share_count', snapshot.share_count,
        'provider_returned_at', snapshot.provider_returned_at,
        'retrieved_at', snapshot.retrieved_at,
        'verified', snapshot.verified
      ) order by snapshot.retrieved_at desc, snapshot.content_created_at desc)
      from cosign_private.creator_performance_snapshots snapshot
      where snapshot.creator_user_id = v_actor
    ), '[]'::jsonb),
    'creator_youtube_performance_snapshots', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'content_url', 'https://www.youtube.com/watch?v=' || snapshot.video_id,
        'reporting_period', snapshot.reporting_period,
        'period_start', snapshot.period_start,
        'period_end', snapshot.period_end,
        'view_count', snapshot.view_count,
        'like_count', snapshot.like_count,
        'comment_count', snapshot.comment_count,
        'share_count', snapshot.share_count,
        'estimated_minutes_watched', snapshot.estimated_minutes_watched,
        'retrieved_at', snapshot.retrieved_at,
        'verified', snapshot.verified
      ) order by snapshot.period_end desc, snapshot.retrieved_at desc)
      from cosign_private.youtube_performance_snapshots snapshot
      where snapshot.creator_user_id = v_actor
    ), '[]'::jsonb),
$fields$;
begin
  select pg_catalog.pg_get_functiondef(
    'public.export_my_account_data(uuid)'::regprocedure
  ) into v_definition;
  v_original := v_definition;
  if pg_catalog.strpos(v_definition, v_preference_marker) = 0 then
    raise exception 'account export allowlist changed; reconcile Creator data fields manually';
  end if;
  v_definition := pg_catalog.replace(
    v_definition, v_preference_marker, v_preference_fields || v_preference_marker
  );
  if v_definition = v_original then
    raise exception 'account export Creator data fields did not change';
  end if;
  if pg_catalog.strpos(v_definition, '2026-10-23.v1') = 0 then
    raise exception 'account export version changed; reconcile version markers manually';
  end if;
  v_definition := pg_catalog.replace(v_definition, '2026-10-23.v1', '2026-10-29.v2');
  execute v_definition;
end;
$$;

alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-10-29.v2';

comment on function public.export_my_account_data(uuid) is
  'Creates a content-free export request receipt and returns the signed-in user’s explicit allowlist, including verified Creator performance snapshots without provider credentials or account identifiers.';

commit;

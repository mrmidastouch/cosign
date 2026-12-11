-- Disposable-only regression for newly allowlisted, owner-only export fields.
begin;

insert into auth.users (id, email, encrypted_password, created_at, updated_at,
  confirmed_at, last_sign_in_at, identities, user_metadata, app_metadata,
  recovery_token, confirmation_token)
values (
  'f8000000-0000-4000-8000-000000000001', 'export-owner@example.test',
  'must-not-export-password-hash', now(), now(), now(), now(),
  '[{"provider":"google","identity_data":{"email":"export-owner@example.test"}}]'::jsonb,
  '{"private":"must-not-export-user-metadata"}'::jsonb,
  '{"provider_token":"must-not-export-provider-token"}'::jsonb,
  'must-not-export-recovery-token', 'must-not-export-confirmation-token'
);
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('f8100000-0000-4000-8000-000000000001', 'creator', 'export_owner',
  'Export Owner', 'f8000000-0000-4000-8000-000000000001');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('f8000000-0000-4000-8000-000000000001',
  'f8100000-0000-4000-8000-000000000001', 'complete');
insert into cosign_private.creator_daily_featured_preferences (
  owner_user_id, profile_id, opted_in
) values (
  'f8000000-0000-4000-8000-000000000001',
  'f8100000-0000-4000-8000-000000000001', true
);
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle, state
) values
  ('f8200000-0000-4000-8000-000000000001',
    'f8000000-0000-4000-8000-000000000001', 'tiktok',
    'must-not-export-tiktok-account-id', '@export_owner', 'authorization_pending'),
  ('f8200000-0000-4000-8000-000000000002',
    'f8000000-0000-4000-8000-000000000001', 'youtube',
    'must-not-export-youtube-channel-id', '@export_owner', 'authorization_pending');
insert into cosign_private.creator_performance_snapshots (
  creator_user_id, connection_id, provider, provider_account_id, content_id,
  content_url, content_created_at, period_start_at, period_end_at,
  view_count, like_count, comment_count, share_count, provider_returned_at,
  retrieved_at, granted_scopes
) values (
  'f8000000-0000-4000-8000-000000000001',
  'f8200000-0000-4000-8000-000000000001', 'tiktok',
  'must-not-export-tiktok-account-id', '123456789',
  'https://www.tiktok.com/@export_owner/video/123456789',
  '2026-10-20 12:00:00+00', '2026-10-20 12:00:00+00',
  '2026-10-29 12:00:00+00', 1234, 56, 7, 8, '2026-10-29 12:00:00+00',
  '2026-10-29 12:00:00+00', array['video.list']::text[]
);
insert into cosign_private.youtube_performance_snapshots (
  creator_user_id, connection_id, channel_id, video_id, period_start,
  period_end, view_count, like_count, comment_count, share_count,
  estimated_minutes_watched
) values (
  'f8000000-0000-4000-8000-000000000001',
  'f8200000-0000-4000-8000-000000000002',
  'must-not-export-youtube-channel-id', 'abcdefghijk',
  '2026-10-01', '2026-10-28', 4321, 65, 9, 10, 876
);

select pg_catalog.set_config('request.jwt.claim.sub',
  'f8000000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.auth_time',
  pg_catalog.date_part('epoch', pg_catalog.now())::bigint::text, true);
set local role authenticated;

do $$
declare
  v_export jsonb;
  v_repeat jsonb;
  v_request_id constant uuid := 'f8300000-0000-4000-8000-000000000001';
begin
  v_export := public.export_my_account_data(v_request_id);
  v_repeat := public.export_my_account_data(v_request_id);

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-10-29.v3'
      or v_repeat ->> 'request_id' <> v_export ->> 'request_id' then
    raise exception 'new account export version or owner-scoped retry failed';
  end if;

  if v_export #>> '{data,creator_daily_featured_preference,0,opted_in}' <> 'true'
      or v_export #>> '{data,creator_tiktok_performance_snapshots,0,view_count}' <> '1234'
      or v_export #>> '{data,creator_youtube_performance_snapshots,0,view_count}' <> '4321'
      or v_export #>> '{data,creator_youtube_performance_snapshots,0,content_url}'
        <> 'https://www.youtube.com/watch?v=abcdefghijk' then
    raise exception 'owner performance or Daily Featured fields are missing';
  end if;

  if v_export::text like '%must-not-export%'
      or (v_export #> '{data,creator_tiktok_performance_snapshots,0}')
        ? 'provider_account_id'
      or (v_export #> '{data,creator_youtube_performance_snapshots,0}')
        ? 'channel_id' then
    raise exception 'account export exposed a secret or provider account identifier';
  end if;
end;
$$;
reset role;
do $$
begin
  if (select count(*) from cosign_private.account_data_export_requests
      where owner_user_id = 'f8000000-0000-4000-8000-000000000001'
        and request_id = 'f8300000-0000-4000-8000-000000000001'
        and export_version = '2026-10-29.v3') <> 1 then
    raise exception 'owner export request did not persist the current version';
  end if;
end;
$$;
rollback;

select 'account_export_performance_data PASS' as result;

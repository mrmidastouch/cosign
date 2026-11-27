-- Disposable-only service boundary for the daily public-upload refresh.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000008981', 'youtube-daily-owner@example.test', now(), now(), now()),
 ('71000000-0000-4000-8000-000000008982', 'youtube-daily-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000008981', 'creator', 'youtube-daily-owner', 'Daily Owner', '71000000-0000-4000-8000-000000008981', now()),
 ('72000000-0000-4000-8000-000000008982', 'creator', 'youtube-daily-other', 'Daily Other', '71000000-0000-4000-8000-000000008982', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
 ('71000000-0000-4000-8000-000000008981', '72000000-0000-4000-8000-000000008981', 'complete'),
 ('71000000-0000-4000-8000-000000008982', '72000000-0000-4000-8000-000000008982', 'complete');
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000008981', '71000000-0000-4000-8000-000000008981', 'youtube', 'daily-owner-channel', 'daily_owner', 'connected', now());
insert into cosign_private.youtube_connection_credentials
 (connection_id, creator_user_id, channel_id, encrypted_tokens, nonce, access_expires_at, granted_scopes)
 values ('73000000-0000-4000-8000-000000008981', '71000000-0000-4000-8000-000000008981',
 'daily-owner-channel', 'synthetic-encrypted-token-material', '0123456789abcdef', now() + interval '1 hour',
 array['https://www.googleapis.com/auth/youtube.readonly', 'https://www.googleapis.com/auth/yt-analytics.readonly']);
do $$ begin
 if has_function_privilege('authenticated', 'public.begin_youtube_campaign_media_sync(uuid,uuid)', 'execute')
   or has_function_privilege('anon', 'public.begin_youtube_campaign_media_sync(uuid,uuid)', 'execute')
   or not has_function_privilege('service_role', 'public.begin_youtube_campaign_media_sync(uuid,uuid)', 'execute') then
   raise exception 'daily sync credential function grants are incorrect'; end if;
end $$;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ declare result jsonb; begin
 result := public.begin_youtube_campaign_media_sync('71000000-0000-4000-8000-000000008982', '73000000-0000-4000-8000-000000008981');
 if result->>'status' <> 'connection_unavailable' or result ? 'encrypted_tokens' then
   raise exception 'foreign creator obtained channel material'; end if;
 result := public.begin_youtube_campaign_media_sync('71000000-0000-4000-8000-000000008981', '73000000-0000-4000-8000-000000008981');
 if result->>'status' <> 'ready' or result->>'channel_id' <> 'daily-owner-channel' then
   raise exception 'owner could not start daily sync'; end if;
 result := public.begin_youtube_campaign_media_sync('71000000-0000-4000-8000-000000008981', '73000000-0000-4000-8000-000000008981');
 if result->>'status' <> 'sync_in_progress' or result ? 'encrypted_tokens' then
   raise exception 'overlapping sync was not blocked'; end if;
end $$;
reset role;
update public.creator_social_connections set state = 'disconnected', disconnected_at = clock_timestamp()
 where id = '73000000-0000-4000-8000-000000008981';
set local role service_role;
do $$ declare result jsonb; begin
 result := public.begin_youtube_campaign_media_sync('71000000-0000-4000-8000-000000008981', '73000000-0000-4000-8000-000000008981');
 if result->>'status' <> 'connection_unavailable' or result ? 'encrypted_tokens' then
   raise exception 'disconnected channel could start a sync'; end if;
end $$;
reset role;
rollback;
select 'youtube_daily_sync_owner PASS' as result;

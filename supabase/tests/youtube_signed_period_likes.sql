-- Disposable-only regression: preserve signed period likes without weakening other counts.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000008991', 'youtube-signed-likes@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000008991', 'creator', 'youtube-signed-likes', 'Signed likes', '71000000-0000-4000-8000-000000008991', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
 ('71000000-0000-4000-8000-000000008991', '72000000-0000-4000-8000-000000008991', 'complete');
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000008991', '71000000-0000-4000-8000-000000008991', 'youtube', 'signed-likes-channel', 'signed_likes', 'connected', now());
insert into cosign_private.youtube_connection_credentials (connection_id, creator_user_id, channel_id, encrypted_tokens, nonce, access_expires_at, granted_scopes) values
 ('73000000-0000-4000-8000-000000008991', '71000000-0000-4000-8000-000000008991', 'signed-likes-channel', 'synthetic-encrypted-token-material', '0123456789abcdef', now() + interval '1 hour', array['https://www.googleapis.com/auth/youtube.readonly', 'https://www.googleapis.com/auth/yt-analytics.readonly']);
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare result integer;
begin
 result := public.record_youtube_performance_snapshot('71000000-0000-4000-8000-000000008991', '73000000-0000-4000-8000-000000008991', 'signed-likes-channel', current_date - 30, current_date - 3,
 '[{"video_id":"abcdefghijk","view_count":20,"like_count":-2,"comment_count":0,"share_count":0,"estimated_minutes_watched":5}]'::jsonb);
 if result <> 1 then raise exception 'signed_likes_not_stored'; end if;
 begin
  perform public.record_youtube_performance_snapshot('71000000-0000-4000-8000-000000008991', '73000000-0000-4000-8000-000000008991', 'signed-likes-channel', current_date - 30, current_date - 3,
  '[{"video_id":"abcdefghijk","view_count":-1,"like_count":-2,"comment_count":0,"share_count":0,"estimated_minutes_watched":5}]'::jsonb);
  raise exception 'negative_views_accepted';
 exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$ begin
 if not exists (select 1 from cosign_private.youtube_performance_snapshots where connection_id='73000000-0000-4000-8000-000000008991' and like_count=-2 and view_count=20) then raise exception 'signed_likes_or_rollback_incorrect'; end if;
end $$;
rollback;
select 'youtube_signed_period_likes PASS' as result;

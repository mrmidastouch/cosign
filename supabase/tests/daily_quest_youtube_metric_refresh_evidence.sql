-- Disposable database only. Synthetic provider data; never contacts YouTube.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
 ('71000000-0000-4000-8000-000000009981', 'metric-owner@example.test', now(), now(), now()),
 ('71000000-0000-4000-8000-000000009982', 'metric-other@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
 ('72000000-0000-4000-8000-000000009981', 'creator', 'metric-owner', 'Metric Owner', '71000000-0000-4000-8000-000000009981', now()),
 ('72000000-0000-4000-8000-000000009982', 'creator', 'metric-other', 'Metric Other', '71000000-0000-4000-8000-000000009982', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
 ('71000000-0000-4000-8000-000000009981', '72000000-0000-4000-8000-000000009981', 'complete'),
 ('71000000-0000-4000-8000-000000009982', '72000000-0000-4000-8000-000000009982', 'complete');
insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
 ('73000000-0000-4000-8000-000000009981', '71000000-0000-4000-8000-000000009981', 'youtube', 'metric-channel', 'metric_owner', 'connected', now());
insert into cosign_private.youtube_connection_credentials
 (connection_id, creator_user_id, channel_id, encrypted_tokens, nonce, access_expires_at, granted_scopes)
 values ('73000000-0000-4000-8000-000000009981', '71000000-0000-4000-8000-000000009981',
 'metric-channel', 'synthetic-encrypted-token-material', '0123456789abcdef', now() + interval '1 hour',
 array['https://www.googleapis.com/auth/youtube.readonly', 'https://www.googleapis.com/auth/yt-analytics.readonly']);
do $$ begin
 if has_function_privilege('authenticated', 'public.record_youtube_performance_snapshot_with_daily_evidence(uuid,uuid,text,date,date,jsonb)', 'execute')
   or has_function_privilege('anon', 'public.record_youtube_performance_snapshot_with_daily_evidence(uuid,uuid,text,date,date,jsonb)', 'execute')
   or not has_function_privilege('service_role', 'public.record_youtube_performance_snapshot_with_daily_evidence(uuid,uuid,text,date,date,jsonb)', 'execute') then
   raise exception 'unexpected evidence writer grants'; end if;
end $$;
select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$ declare n integer; begin
 begin
  perform public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009982', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[]'::jsonb);
  raise exception 'foreign owner was accepted';
 exception when insufficient_privilege then null; end;
 n := public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009981', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[]'::jsonb);
 if n <> 0 then raise exception 'empty report count incorrect'; end if;
 n := public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009981', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[{"video_id":"abcdefghijk","view_count":100,"like_count":10,"comment_count":2,"share_count":1,"estimated_minutes_watched":50}]'::jsonb);
 if n <> 1 then raise exception 'valid report not stored'; end if;
 begin
  perform public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009981', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[{"video_id":"invalid","view_count":1,"like_count":0,"comment_count":0,"share_count":0,"estimated_minutes_watched":0}]'::jsonb);
  raise exception 'malformed report was accepted';
 exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_youtube_metric_refresh_evidence where creator_user_id='71000000-0000-4000-8000-000000009981') <> 1 then raise exception 'expected exactly one nonempty report evidence'; end if;
 if (select count(*) from cosign_private.youtube_performance_snapshots where creator_user_id='71000000-0000-4000-8000-000000009981') <> 1 then raise exception 'validated report missing'; end if;
 if exists (select 1 from cosign_private.daily_quest_completions where creator_user_id='71000000-0000-4000-8000-000000009981') then raise exception 'evidence must not award a quest'; end if;
end $$;
create function pg_temp.reject_metric_evidence() returns trigger language plpgsql as $$ begin raise exception 'simulated_evidence_failure'; end $$;
create trigger test_reject_metric_evidence before insert on cosign_private.daily_quest_youtube_metric_refresh_evidence for each row execute function pg_temp.reject_metric_evidence();
set local role service_role;
do $$ begin
 begin
  perform public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009981', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[{"video_id":"abcdefghijk","view_count":200,"like_count":10,"comment_count":2,"share_count":1,"estimated_minutes_watched":50}]'::jsonb);
  raise exception 'simulated failure did not roll back';
 exception when raise_exception then
  if sqlerrm <> 'simulated_evidence_failure' then raise; end if;
 end;
end $$;
reset role;
drop trigger test_reject_metric_evidence on cosign_private.daily_quest_youtube_metric_refresh_evidence;
do $$ begin
 if (select view_count from cosign_private.youtube_performance_snapshots where creator_user_id='71000000-0000-4000-8000-000000009981') <> 100 then raise exception 'report changed after evidence failure'; end if;
 if (select count(*) from cosign_private.daily_quest_youtube_metric_refresh_evidence where creator_user_id='71000000-0000-4000-8000-000000009981') <> 1 then raise exception 'evidence changed after failure'; end if;
end $$;
update public.creator_social_connections set state='disconnected', disconnected_at=clock_timestamp() where id='73000000-0000-4000-8000-000000009981';
set local role service_role;
do $$ begin
 begin
  perform public.record_youtube_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009981', '73000000-0000-4000-8000-000000009981', 'metric-channel', current_date - 30, current_date - 3, '[]'::jsonb);
  raise exception 'disconnected connection was accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;
select 'daily_quest_youtube_metric_refresh_evidence PASS' as result;

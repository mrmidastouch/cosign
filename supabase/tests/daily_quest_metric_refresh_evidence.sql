-- Disposable synthetic evidence; no provider request or Credits are created.
begin;
insert into auth.users (id,email,created_at,updated_at,confirmed_at) values
 ('71000000-0000-4000-8000-000000009961','metric-window-owner@example.test',now(),now(),now()),
 ('71000000-0000-4000-8000-000000009962','metric-window-other@example.test',now(),now(),now());
insert into public.profiles (id,kind,handle,display_name,owner_user_id,published_at) values
 ('72000000-0000-4000-8000-000000009961','creator','metric-window-owner','Metric Owner','71000000-0000-4000-8000-000000009961',now()),
 ('72000000-0000-4000-8000-000000009962','creator','metric-window-other','Metric Other','71000000-0000-4000-8000-000000009962',now());
insert into public.creator_accounts (user_id,profile_id,onboarding_state) values
 ('71000000-0000-4000-8000-000000009961','72000000-0000-4000-8000-000000009961','complete'),
 ('71000000-0000-4000-8000-000000009962','72000000-0000-4000-8000-000000009962','complete');
insert into public.creator_social_connections (id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at) values
 ('73000000-0000-4000-8000-000000009961','71000000-0000-4000-8000-000000009961','youtube','metric-channel','metric_owner','connected',now()),
 ('73000000-0000-4000-8000-000000009962','71000000-0000-4000-8000-000000009961','instagram','metric-instagram','metric_owner_ig','connected',now()),
 ('73000000-0000-4000-8000-000000009963','71000000-0000-4000-8000-000000009962','tiktok','metric-other','metric_other','connected',now());
insert into cosign_private.daily_quest_youtube_metric_refresh_evidence (id,creator_user_id,connection_id,period_start,period_end,verified_video_count,observed_at) values
 ('74000000-0000-4000-8000-000000009961','71000000-0000-4000-8000-000000009961','73000000-0000-4000-8000-000000009961','2039-11-01','2039-11-28',1,'2040-01-01 01:00+00');
insert into cosign_private.daily_quest_social_metric_refresh_evidence (id,creator_user_id,connection_id,platform,observed_at) values
 ('74000000-0000-4000-8000-000000009962','71000000-0000-4000-8000-000000009961','73000000-0000-4000-8000-000000009962','instagram','2040-01-01 02:00+00'),
 ('74000000-0000-4000-8000-000000009963','71000000-0000-4000-8000-000000009962','73000000-0000-4000-8000-000000009963','tiktok','2040-01-01 01:00+00'),
 ('74000000-0000-4000-8000-000000009964','71000000-0000-4000-8000-000000009961','73000000-0000-4000-8000-000000009962','instagram','2040-01-02 00:00+00');
do $$ begin
 if cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-01-01 00:00+00','2040-01-02 00:00+00','2040-01-01 00:30+00') <> array[]::text[]
 or cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-01-01 00:00+00','2040-01-02 00:00+00','2040-01-01 03:00+00') <> array['youtube:74000000-0000-4000-8000-000000009961']
 or cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009962','2040-01-01 00:00+00','2040-01-02 00:00+00','2040-01-01 03:00+00') <> array['tiktok:74000000-0000-4000-8000-000000009963']
 or cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-01-02 00:00+00','2040-01-03 00:00+00','2040-01-02 00:00+00') <> array['instagram:74000000-0000-4000-8000-000000009964']
 or has_function_privilege('authenticated','cosign_private.daily_quest_metric_refresh_evidence(uuid,timestamptz,timestamptz,timestamptz)','execute') then
  raise exception 'metric evidence owner, time, boundary or one-per-day check failed'; end if;
 if cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-03-11 05:00+00','2040-03-12 04:00+00','2040-03-11 06:00+00') <> array[]::text[]
 or cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-11-04 04:00+00','2040-11-05 05:00+00','2040-11-04 06:00+00') <> array[]::text[] then raise exception 'valid 23- or 25-hour window rejected'; end if;
 begin
  perform cosign_private.daily_quest_metric_refresh_evidence('71000000-0000-4000-8000-000000009961','2040-01-01','2040-01-03','2040-01-01');
  raise exception 'oversized window accepted';
 exception when invalid_parameter_value then null; end;
end $$;
rollback;
select 'daily_quest_metric_refresh_evidence PASS' as result;

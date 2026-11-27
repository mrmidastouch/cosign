-- Disposable database only; all accounts and provider metrics are synthetic.
begin;
insert into auth.users (id,email,created_at,updated_at,confirmed_at) values
 ('71000000-0000-4000-8000-000000009971','social-metric-owner@example.test',now(),now(),now()),
 ('71000000-0000-4000-8000-000000009972','social-metric-other@example.test',now(),now(),now());
insert into public.profiles (id,kind,handle,display_name,owner_user_id,published_at) values
 ('72000000-0000-4000-8000-000000009971','creator','social-metric-owner','Metric Owner','71000000-0000-4000-8000-000000009971',now()),
 ('72000000-0000-4000-8000-000000009972','creator','social-metric-other','Metric Other','71000000-0000-4000-8000-000000009972',now());
insert into public.creator_accounts (user_id,profile_id,onboarding_state) values
 ('71000000-0000-4000-8000-000000009971','72000000-0000-4000-8000-000000009971','complete'),
 ('71000000-0000-4000-8000-000000009972','72000000-0000-4000-8000-000000009972','complete');
insert into public.creator_social_connections (id,creator_user_id,platform,provider_account_id,display_handle,state,ownership_verified_at) values
 ('73000000-0000-4000-8000-000000009971','71000000-0000-4000-8000-000000009971','tiktok','metric-tiktok','metric_tiktok','connected',now()),
 ('73000000-0000-4000-8000-000000009972','71000000-0000-4000-8000-000000009971','instagram','metric-instagram','metric_instagram','connected',now());
insert into cosign_private.tiktok_connection_credentials (connection_id,creator_user_id,encrypted_tokens,nonce,access_expires_at,refresh_expires_at,granted_scopes) values
 ('73000000-0000-4000-8000-000000009971','71000000-0000-4000-8000-000000009971','synthetic-encrypted-token-material','0123456789abcdef',now()+interval '1 hour',now()+interval '1 day',array['user.info.basic','video.list']);
insert into cosign_private.instagram_performance_sync_state (connection_id,creator_user_id,state) values
 ('73000000-0000-4000-8000-000000009972','71000000-0000-4000-8000-000000009971','syncing');
do $$ begin
 if has_table_privilege('authenticated','cosign_private.daily_quest_social_metric_refresh_evidence','select')
  or has_table_privilege('service_role','cosign_private.daily_quest_social_metric_refresh_evidence','insert')
  or has_function_privilege('authenticated','public.finish_instagram_performance_sync_with_daily_evidence(uuid,uuid,bigint,bigint,timestamptz)','execute')
  or has_function_privilege('anon','public.record_tiktok_performance_snapshot_with_daily_evidence(uuid,uuid,text,text[],jsonb,boolean)','execute')
  or not has_function_privilege('service_role','public.finish_instagram_performance_sync_with_daily_evidence(uuid,uuid,bigint,bigint,timestamptz)','execute')
  or not has_function_privilege('service_role','public.record_tiktok_performance_snapshot_with_daily_evidence(uuid,uuid,text,text[],jsonb,boolean)','execute') then raise exception 'unexpected writer grants'; end if;
end $$;
select set_config('request.jwt.claim.role','service_role',true);
set local role service_role;
do $$ declare n integer; saved boolean; begin
 saved:=public.finish_instagram_performance_sync_with_daily_evidence('71000000-0000-4000-8000-000000009972','73000000-0000-4000-8000-000000009972',1,1,clock_timestamp());
 if saved then raise exception 'foreign Instagram owner accepted'; end if;
 begin
  perform public.record_tiktok_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009972','73000000-0000-4000-8000-000000009971','metric-tiktok',array['user.info.basic','video.list'],'[]'::jsonb,true);
  raise exception 'foreign TikTok owner accepted';
 exception when insufficient_privilege then null; end;
 saved:=public.finish_instagram_performance_sync_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009972',0,0,clock_timestamp());
 if not saved then raise exception 'valid Instagram counters rejected'; end if;
 n:=public.record_tiktok_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009971','metric-tiktok',array['user.info.basic','video.list'],'[]'::jsonb,true);
 if n<>0 then raise exception 'empty TikTok report returned unexpected count'; end if;
 n:=public.record_tiktok_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009971','metric-tiktok',array['user.info.basic','video.list'],jsonb_build_array(jsonb_build_object('content_id','9876543210','content_url','https://www.tiktok.com/@creator/video/9876543210','content_created_at',now()-interval '1 day','view_count',100,'like_count',10,'comment_count',2,'share_count',1)),true);
 if n<>1 then raise exception 'valid TikTok metrics rejected'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from cosign_private.daily_quest_social_metric_refresh_evidence where creator_user_id='71000000-0000-4000-8000-000000009971' and platform='instagram')<>1
 or (select count(*) from cosign_private.daily_quest_social_metric_refresh_evidence where creator_user_id='71000000-0000-4000-8000-000000009971' and platform='tiktok')<>1 then raise exception 'unexpected evidence counts'; end if;
 if exists (select 1 from cosign_private.daily_quest_completions where creator_user_id='71000000-0000-4000-8000-000000009971') then raise exception 'evidence must not award a quest'; end if;
end $$;
create function pg_temp.reject_social_metric_evidence() returns trigger language plpgsql as $$ begin raise exception 'simulated_evidence_failure'; end $$;
create trigger reject_social_metric_evidence before insert on cosign_private.daily_quest_social_metric_refresh_evidence for each row execute function pg_temp.reject_social_metric_evidence();
set local role service_role;
do $$ begin
 begin
  perform public.finish_instagram_performance_sync_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009972',99,1,clock_timestamp());
  raise exception 'Instagram failure not propagated';
 exception when raise_exception then if sqlerrm <> 'simulated_evidence_failure' then raise; end if; end;
 begin
  perform public.record_tiktok_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009971','metric-tiktok',array['user.info.basic','video.list'],jsonb_build_array(jsonb_build_object('content_id','9876543210','content_url','https://www.tiktok.com/@creator/video/9876543210','content_created_at',now()-interval '1 day','view_count',200,'like_count',10,'comment_count',2,'share_count',1)),true);
  raise exception 'TikTok failure not propagated';
 exception when raise_exception then if sqlerrm <> 'simulated_evidence_failure' then raise; end if; end;
end $$;
reset role;
drop trigger reject_social_metric_evidence on cosign_private.daily_quest_social_metric_refresh_evidence;
do $$ begin
 if (select follower_count from cosign_private.instagram_performance_snapshots where connection_id='73000000-0000-4000-8000-000000009972')<>0
 or (select view_count from cosign_private.creator_performance_snapshots where connection_id='73000000-0000-4000-8000-000000009971')<>100 then raise exception 'report changed after evidence failure'; end if;
end $$;
update public.creator_social_connections set state='disconnected',disconnected_at=clock_timestamp() where id in ('73000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009972');
set local role service_role;
do $$ begin
 if public.finish_instagram_performance_sync_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009972',1,1,clock_timestamp()) then raise exception 'disconnected Instagram accepted'; end if;
 begin
  perform public.record_tiktok_performance_snapshot_with_daily_evidence('71000000-0000-4000-8000-000000009971','73000000-0000-4000-8000-000000009971','metric-tiktok',array['user.info.basic','video.list'],'[]'::jsonb,true);
  raise exception 'disconnected TikTok accepted';
 exception when insufficient_privilege then null; end;
end $$;
reset role;
rollback;
select 'daily_quest_social_metric_refresh_evidence PASS' as result;

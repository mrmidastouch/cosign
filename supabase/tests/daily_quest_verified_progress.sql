-- Ordered disposable database only. These rows are rolled back.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('71000000-0000-4000-8000-000000000201', 'daily-evidence@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('72000000-0000-4000-8000-000000000201', 'creator', 'daily-evidence', 'Daily Evidence', '71000000-0000-4000-8000-000000000201', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('71000000-0000-4000-8000-000000000201', '72000000-0000-4000-8000-000000000201', 'complete');
-- Two versions of one campaign must count once; a row without a verified
-- submission event must never count as completed evidence.
with selected_campaign as (
  select campaign_id from public.campaign_versions group by campaign_id
  having count(*) >= 2 order by campaign_id limit 1
), selected_versions as (
  select version.campaign_id, version.version, row_number() over (order by version.version) as n
  from public.campaign_versions version join selected_campaign using (campaign_id)
  order by version.version limit 2
)
insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
select ('74000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid, campaign_id, version,
  '71000000-0000-4000-8000-000000000201', '72000000-0000-4000-8000-000000000201', 'under_review'
from selected_versions;
insert into cosign_private.creator_verified_progress_events (source_type, source_event_id, creator_user_id, occurred_at)
select 'campaign_application_submitted', id, creator_user_id, '2040-01-01 12:00:00+00'
from public.campaign_applications where creator_user_id = '71000000-0000-4000-8000-000000000201';
insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
select '74000000-0000-4000-8000-000000000003', version.campaign_id, version.version,
  '71000000-0000-4000-8000-000000000201', '72000000-0000-4000-8000-000000000201', 'under_review'
from public.campaign_versions version join public.campaigns campaign on campaign.id = version.campaign_id
where version.campaign_id not in (
  select campaign_id from public.campaign_applications where creator_user_id = '71000000-0000-4000-8000-000000000201'
)
and campaign.brand_workspace_id <> (
  select original.brand_workspace_id from public.campaign_applications first_app
  join public.campaigns original on original.id = first_app.campaign_id
  where first_app.id = '74000000-0000-4000-8000-000000000001'
)
order by version.campaign_id, version.version limit 1;
do $$ begin
  if cosign_private.daily_quest_verified_progress('71000000-0000-4000-8000-000000000201',
      'campaign_applications', '2040-01-01 00:00+00', '2040-01-02 00:00+00') <> 1 then
    raise exception 'application evidence counted duplicate versions or an unverified row';
  end if;
end $$;
-- A Creator's opening message is not a reply. Only a later message after the
-- Brand has spoken may contribute evidence.
insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, accepted_by_user_id)
select '75000000-0000-4000-8000-000000000201', app.id, app.campaign_id, app.campaign_version,
  campaign.brand_workspace_id, app.creator_user_id, app.creator_profile_id, campaign.created_by_user_id
from public.campaign_applications app join public.campaigns campaign on campaign.id = app.campaign_id
where app.id = '74000000-0000-4000-8000-000000000001';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '76000000-0000-4000-8000-000000000201', deal.id, thread.id, deal.creator_user_id,
  'Opening message', '2040-01-01 10:00+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000201';
do $$ begin
  if cosign_private.daily_quest_verified_progress('71000000-0000-4000-8000-000000000201',
      'distinct_brand_replies', '2040-01-01 00:00+00', '2040-01-02 00:00+00') <> 0 then
    raise exception 'an opening message was counted as a reply';
  end if;
end $$;
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '76000000-0000-4000-8000-000000000202', deal.id, thread.id, deal.accepted_by_user_id,
  'Brand response', '2040-01-01 10:01+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000201';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '76000000-0000-4000-8000-000000000203', deal.id, thread.id, deal.creator_user_id,
  'Creator reply', '2040-01-01 10:02+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000201';
do $$ begin
  if cosign_private.daily_quest_verified_progress('71000000-0000-4000-8000-000000000201',
      'distinct_brand_replies', '2040-01-01 00:00+00', '2040-01-02 00:00+00') <> 1 then
    raise exception 'a reply after a Brand message was not counted';
  end if;
end $$;
do $$
declare
  v_actor uuid := '00000000-0000-0000-0000-000000000001';
  v_time timestamptz;
begin
  select event.occurred_at into strict v_time
  from cosign_private.creator_verified_progress_events event
  join public.campaign_applications app on app.id = event.source_event_id
    and app.creator_user_id = event.creator_user_id
  where event.creator_user_id = v_actor and event.source_type = 'campaign_application_submitted'
  order by event.occurred_at limit 1;
  if cosign_private.daily_quest_verified_progress(v_actor, 'campaign_applications',
       v_time, v_time + interval '1 microsecond') <> 1
     or cosign_private.daily_quest_verified_progress(v_actor, 'campaign_applications',
       v_time - interval '1 microsecond', v_time) <> 0
     or cosign_private.daily_quest_verified_progress('61000000-0000-4000-8000-000000000201',
       'campaign_applications', v_time, v_time + interval '1 microsecond') <> 0 then
    raise exception 'application evidence is not owner-scoped and half-open';
  end if;
end $$;

-- Create a second deal for the same Creator in a distinct Brand workspace.
insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, accepted_by_user_id)
select '75000000-0000-4000-8000-000000000202', app.id, app.campaign_id, app.campaign_version,
  campaign.brand_workspace_id, app.creator_user_id, app.creator_profile_id, campaign.created_by_user_id
from public.campaign_applications app join public.campaigns campaign on campaign.id = app.campaign_id
where app.id = '74000000-0000-4000-8000-000000000003';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '77000000-0000-4000-8000-000000000201', deal.id, thread.id, deal.accepted_by_user_id,
  'Second Brand message', '2040-01-01 12:00+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000202';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '77000000-0000-4000-8000-000000000202', deal.id, thread.id, deal.creator_user_id,
  'Second Brand reply', '2040-01-01 12:01+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000202';
insert into public.deal_private_messages (id, deal_id, thread_id, sender_user_id, body, sent_at)
select '77000000-0000-4000-8000-000000000203', deal.id, thread.id, deal.creator_user_id,
  'Another reply to the same Brand', '2040-01-01 12:02+00'
from public.deals deal join public.deal_private_threads thread on thread.deal_id = deal.id
where deal.id = '75000000-0000-4000-8000-000000000202';
do $$ begin
  if cosign_private.daily_quest_verified_progress('71000000-0000-4000-8000-000000000201',
      'distinct_brand_replies', '2040-01-01 10:00+00', '2040-01-01 12:03+00') <> 2
     or cosign_private.daily_quest_verified_progress('71000000-0000-4000-8000-000000000201',
      'distinct_brand_replies', '2040-01-01 12:02+00', '2040-01-01 12:03+00') <> 1
     or cosign_private.daily_quest_verified_progress('00000000-0000-0000-0000-000000000001',
      'distinct_brand_replies', '2040-01-01 12:00+00', '2040-01-01 12:03+00') <> 0 then
    raise exception 'brand reply evidence did not deduplicate or respect its owner/window';
  end if;
  begin
    perform cosign_private.daily_quest_verified_progress('00000000-0000-0000-0000-000000000007',
      'distinct_brand_replies', '2040-01-01 00:00+00', '2040-01-03 00:00+00');
    raise exception 'oversized window accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform cosign_private.daily_quest_verified_progress('00000000-0000-0000-0000-000000000007',
      'unknown', '2040-01-01 00:00+00', '2040-01-02 00:00+00');
    raise exception 'unknown evidence type accepted';
  exception when invalid_parameter_value then null;
  end;
  if has_function_privilege('authenticated',
      'cosign_private.daily_quest_verified_progress(uuid,text,timestamptz,timestamptz)', 'execute')
      or has_function_privilege('anon',
      'cosign_private.daily_quest_verified_progress(uuid,text,timestamptz,timestamptz)', 'execute')
      or has_function_privilege('service_role',
      'cosign_private.daily_quest_verified_progress(uuid,text,timestamptz,timestamptz)', 'execute') then
    raise exception 'private evidence counter is callable by a client';
  end if;
end $$;
rollback;

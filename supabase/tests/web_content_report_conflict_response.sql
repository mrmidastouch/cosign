begin;

do $$ begin
  if has_function_privilege('anon', 'public.submit_content_safety_report_web(text,uuid,uuid,integer,text,text,uuid)', 'execute')
    or not has_function_privilege('authenticated', 'public.submit_content_safety_report_web(text,uuid,uuid,integer,text,text,uuid)', 'execute') then
    raise exception 'unexpected report wrapper privileges';
  end if;
end $$;

insert into auth.users (id, email, email_confirmed_at) values
  ('8e4d0000-0000-4000-8000-000000000001', 'content-reporter@example.test', now()),
  ('8e4d0000-0000-4000-8000-000000000002', 'content-peer@example.test', now()),
  ('8e4d0000-0000-4000-8000-000000000003', 'content-reviewer@example.test', now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'content_reporter_' || right(id::text, 1), 'Disposable Creator', id, now()
from auth.users where email in ('content-reporter@example.test', 'content-peer@example.test');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle like 'content_reporter_%';

insert into public.creator_profile_details (profile_id, experience, campaign_types, niches, creative_signature, work_example_urls)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://studio.example/three}'
from public.profiles where handle like 'content_reporter_%';

do $$
declare
  v_actor uuid := '8e4d0000-0000-4000-8000-000000000001';
  v_peer uuid := '8e4d0000-0000-4000-8000-000000000002';
  v_staff uuid := '8e4d0000-0000-4000-8000-000000000003';
  v_profile uuid;
  v_peer_profile uuid;
  v_campaign public.campaigns%rowtype;
  v_owner uuid;
  v_deal uuid;
  v_deal_message uuid := gen_random_uuid();
  v_creator_deal_message uuid := gen_random_uuid();
  v_room_message uuid := gen_random_uuid();
  v_creator_room_message uuid := gen_random_uuid();
  v_friend_connection uuid;
  v_friend_thread uuid;
  v_friend_message uuid := gen_random_uuid();
  v_request uuid;
  v_creator_deal_report_request uuid;
  v_creator_room_report_request uuid;
  v_report uuid;
  v_report_ids uuid[] := '{}';
  v_case record;
begin
  select id into strict v_profile from public.profiles where owner_user_id = v_actor;
  select id into strict v_peer_profile from public.profiles where owner_user_id = v_peer;
  select campaign.* into strict v_campaign from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand' and campaign.kind = 'ugc'
    and campaign.visibility = 'public' and campaign.state = 'published';
  select user_id into strict v_owner from public.brand_memberships
    where workspace_id = v_campaign.brand_workspace_id and role = 'owner' and revoked_at is null;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  v_deal := public.send_campaign_outreach_offer(v_owner, v_campaign.brand_workspace_id,
    v_campaign.id, v_campaign.published_version, v_profile, gen_random_uuid(), v_deal_message,
    'Disposable Brand message body, not part of the report.');
  perform public.send_campaign_room_message(v_campaign.id, v_room_message, 'announcement', 'Disposable room announcement');
  insert into public.creator_friend_connections (user_low_id, user_high_id, requested_by_user_id, state)
    values (v_actor, v_peer, v_actor, 'accepted') returning id into v_friend_connection;
  select id into strict v_friend_thread from public.creator_friend_threads where connection_id = v_friend_connection;
  insert into public.creator_friend_messages(id, thread_id, sender_user_id, body)
    values (v_friend_message, v_friend_thread, v_peer, 'Disposable friend message body');
  insert into cosign_private.staff_accounts (user_id) values (v_staff);
  insert into cosign_private.staff_capabilities (user_id, capability)
    values (v_staff, 'creator_safety_reports:review');

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  begin
    perform public.submit_content_safety_report_web('deal_message', v_deal_message, v_deal, null,
      'spam', 'Guessed message reference', gen_random_uuid());
    raise exception 'unrelated account reported a private deal message';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('campaign_message', v_room_message, v_campaign.id, null,
      'spam', 'Non-member guessed room message', gen_random_uuid());
    raise exception 'unrelated account reported a private campaign room message';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.list_deal_private_messages(v_deal);
    raise exception 'unrelated account read a private deal conversation';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
  begin
    perform * from public.list_campaign_room_messages(v_campaign.id, 'main');
    raise exception 'unrelated account read a private campaign room';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
  begin
    perform public.submit_content_safety_report_web('friend_message', v_friend_message, v_friend_thread, null,
      'spam', 'My own sent message', gen_random_uuid());
    raise exception 'sender reported their own friend message';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  perform public.send_deal_private_message(v_deal, v_creator_deal_message,
    'Disposable Creator-authored deal message');
  perform public.send_campaign_room_message(v_campaign.id, v_creator_room_message, 'main',
    'Disposable Creator-authored room message');
  if not exists (select 1 from public.list_deal_private_messages(v_deal)
      where message_id = v_deal_message and not sent_by_me)
      or not exists (select 1 from public.list_deal_private_messages(v_deal)
      where message_id = v_creator_deal_message and sent_by_me)
      or not exists (select 1 from public.list_campaign_room_messages(v_campaign.id, 'announcement')
      where message_id = v_room_message and not sent_by_me)
      or not exists (select 1 from public.list_campaign_room_messages(v_campaign.id, 'main')
      where message_id = v_creator_room_message and sent_by_me) then
    raise exception 'the Creator list RPCs did not expose the same exact participant messages and author direction';
  end if;
  begin
    perform public.submit_content_safety_report_web('deal_message', v_creator_deal_message, v_deal, null,
      'spam', 'Creator cannot report their own deal message', gen_random_uuid());
    raise exception 'deal message author reported their own message';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('campaign_message', v_creator_room_message, v_campaign.id, null,
      'spam', 'Creator cannot report their own room message', gen_random_uuid());
    raise exception 'campaign room message author reported their own message';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  begin
    perform public.submit_content_safety_report_web('deal_message', v_deal_message, v_deal, null,
      'spam', 'Brand cannot report its own deal message', gen_random_uuid());
    raise exception 'deal message Brand author reported its own message';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('campaign_message', v_room_message, v_campaign.id, null,
      'spam', 'Brand cannot report its own room message', gen_random_uuid());
    raise exception 'campaign room Brand author reported its own message';
  exception when insufficient_privilege then null;
  end;
  v_creator_deal_report_request := gen_random_uuid();
  v_report := public.submit_content_safety_report_web('deal_message', v_creator_deal_message, v_deal, null,
    'spam', 'Other party report of Creator-authored deal message', v_creator_deal_report_request);
  v_report_ids := array_append(v_report_ids, v_report);
  if v_report is null or v_report is distinct from public.get_my_content_report_receipt(v_creator_deal_report_request)
      or (select count(*) from public.audit_events where request_id = v_creator_deal_report_request
        and action = 'content_safety_report_submitted') <> 1 then
    raise exception 'authorized Brand could not report or retry its Creator-authored deal message';
  end if;
  v_creator_room_report_request := gen_random_uuid();
  v_report := public.submit_content_safety_report_web('campaign_message', v_creator_room_message, v_campaign.id, null,
    'spam', 'Other party report of Creator-authored campaign room message', v_creator_room_report_request);
  v_report_ids := array_append(v_report_ids, v_report);
  if v_report is null or v_report is distinct from public.get_my_content_report_receipt(v_creator_room_report_request)
      or (select count(*) from public.audit_events where request_id = v_creator_room_report_request
        and action = 'content_safety_report_submitted') <> 1 then
    raise exception 'authorized Brand could not report or retry its Creator-authored campaign room message';
  end if;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  begin
    perform public.submit_content_safety_report_web('profile', v_profile, null, null,
      'spam', 'Report targeting own public profile', gen_random_uuid());
    raise exception 'profile report accepted its own reporter as target';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('campaign_message', v_room_message, gen_random_uuid(), null,
      'spam', 'Wrong room context', gen_random_uuid());
    raise exception 'campaign message accepted a different campaign context';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('campaign', v_campaign.id, null, v_campaign.published_version + 1,
      'spam', 'Changed campaign version', gen_random_uuid());
    raise exception 'stale campaign report was accepted';
  exception when raise_exception then if sqlerrm <> 'content_report_campaign_changed' then raise; end if;
  end;
  begin
    perform public.submit_content_safety_report_web('deal_message', v_deal_message, gen_random_uuid(), null,
      'spam', 'Wrong conversation context', gen_random_uuid());
    raise exception 'deal message accepted a different conversation context';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.submit_content_safety_report_web('friend_message', v_friend_message, gen_random_uuid(), null,
      'spam', 'Wrong friend thread', gen_random_uuid());
    raise exception 'friend message accepted a different thread';
  exception when insufficient_privilege then null;
  end;

  for v_case in select * from (values
    ('profile', v_peer_profile, null::uuid, null::integer, v_peer),
    ('campaign', v_campaign.id, null, v_campaign.published_version, v_owner),
    ('deal_message', v_deal_message, v_deal, null, v_owner),
    ('campaign_message', v_room_message, v_campaign.id, null, v_owner),
    ('friend_message', v_friend_message, v_friend_thread, null, v_peer)
  ) as fixtures(kind, id, context_id, version, target_user_id)
  loop
    v_request := gen_random_uuid();
    v_report := public.submit_content_safety_report_web(v_case.kind, v_case.id, v_case.context_id,
      v_case.version, 'spam', 'Private reason entered by the reporter', v_request);
    v_report_ids := array_append(v_report_ids, v_report);
    if v_report is null or v_report is distinct from public.get_my_content_report_receipt(v_request)
        or v_report is distinct from public.submit_content_safety_report_web(v_case.kind, v_case.id, v_case.context_id,
          v_case.version, 'spam', 'Private reason entered by the reporter', v_request)
        or not exists (select 1 from cosign_private.creator_safety_reports report
          where report.id = v_report and report.reporter_user_id = v_actor and report.target_user_id = v_case.target_user_id
            and report.details = 'Private reason entered by the reporter'
            and report.content_kind = v_case.kind and report.content_id = v_case.id
            and report.content_context_id is not distinct from v_case.context_id
            and report.content_version is not distinct from v_case.version)
        or (select count(*) from public.audit_events where request_id = v_request
          and action = 'content_safety_report_submitted' and details = jsonb_build_object('kind', v_case.kind)) <> 1 then
      raise exception 'report context or exact retry was not preserved';
    end if;
  end loop;
  begin
    perform public.submit_content_safety_report_web('profile', v_peer_profile, null, null,
      'spam', 'Different details on the same request', v_request);
    raise exception 'request key accepted changed report content';
  exception when unique_violation then null;
  end;
  begin
    perform public.submit_content_safety_report_web('profile', v_peer_profile, null, null,
      'spam', 'Sixth report in one day', gen_random_uuid());
    raise exception 'reporter exceeded the daily limit';
  exception when program_limit_exceeded then null;
  end;

  insert into public.creator_friend_blocks (blocker_user_id, blocked_user_id) values (v_peer, v_actor);
  begin
    perform public.submit_content_safety_report_web('friend_message', v_friend_message, v_friend_thread, null,
      'spam', 'New report after the thread was blocked', gen_random_uuid());
    raise exception 'blocked friend thread accepted a new message report';
  exception when insufficient_privilege then null;
  end;
  if v_report is distinct from public.get_my_content_report_receipt(v_request) then
    raise exception 'blocking the friend hid the reporter’s existing receipt';
  end if;

  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  if public.get_my_content_report_receipt(v_request) is not null then
    raise exception 'another account received the reporter receipt';
  end if;
  perform set_config('request.jwt.claim.sub', v_staff::text, true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
  begin
    perform * from public.list_safety_report_content(v_report_ids);
    raise exception 'single-factor staff read private report targets';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.aal', 'aal2', true);
  if (select count(*) from public.list_safety_report_content(v_report_ids)) <> 7 then
    raise exception 'authorized staff did not receive the seven exact target references';
  end if;
  if not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'profile' and content_id = v_peer_profile and context_id is null and content_version is null)
      or not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'campaign' and content_id = v_campaign.id
        and context_id is null and content_version = v_campaign.published_version)
      or not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'deal_message' and content_id = v_deal_message and context_id = v_deal)
      or not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'campaign_message' and content_id = v_room_message and context_id = v_campaign.id)
      or not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'deal_message' and content_id = v_creator_deal_message and context_id = v_deal)
      or not exists (select 1 from public.list_safety_report_content(v_report_ids)
      where content_kind = 'campaign_message' and content_id = v_creator_room_message and context_id = v_campaign.id) then
    raise exception 'AAL2 staff content lookup omitted an exact reported content reference';
  end if;
  update cosign_private.creator_safety_reports set details = 'Details removed after account deletion.'
    where id = v_report;
  if exists (select 1 from public.list_safety_report_content(array[v_report])) then
    raise exception 'erased report retained a content reference';
  end if;
end;
$$;

rollback;
select 'contextual_content_safety_reports PASS' as result;

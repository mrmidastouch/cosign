-- Run after Brand Inbox tests in a disposable database.
do $$
begin
  if (select count(*) from public.campaign_rooms)
      <> (select count(*) from public.campaigns)
      or (select count(*) from pg_catalog.pg_tables
        where schemaname = 'public'
          and tablename in ('campaign_rooms', 'campaign_room_messages')
          and rowsecurity) <> 2
      or has_table_privilege('authenticated',
        'public.campaign_room_messages', 'select')
      or has_table_privilege('authenticated',
        'public.campaign_room_messages', 'insert')
      or has_table_privilege('authenticated',
        'cosign_private.campaign_room_notification_outbox', 'select')
      or has_function_privilege('anon',
        'public.send_campaign_room_message(uuid,uuid,text,text)', 'execute')
      or has_function_privilege('anon',
        'public.list_campaign_room_messages(uuid,text,timestamptz,uuid,integer)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.send_campaign_room_message(uuid,uuid,text,text)', 'execute')
      then
    raise exception 'campaign room backfill, RLS, or grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
  v_announcement uuid := 'a1000000-0000-0000-0000-000000000001';
  v_main uuid := 'a1000000-0000-0000-0000-000000000002';
begin
  if public.send_campaign_room_message(
    v_campaign, v_announcement, 'announcement', '  Launch update  '
  ) <> v_announcement
      or public.send_campaign_room_message(
        v_campaign, v_announcement, 'announcement', 'Launch update'
      ) <> v_announcement
      or public.send_campaign_room_message(
        v_campaign, v_main, 'main', 'Brand hello'
      ) <> v_main then
    raise exception 'Brand room send or exact retry failed';
  end if;
  if (select count(*) from public.list_campaign_room_messages(
      v_campaign, 'announcement')) <> 1
      or (select sender_role from public.list_campaign_room_messages(
        v_campaign, 'announcement')) <> 'brand'
      or (select count(*) from public.list_campaign_room_messages(
        v_campaign, 'main')) <> 1 then
    raise exception 'Brand did not read both room channels';
  end if;
  begin
    perform public.send_campaign_room_message(
      v_campaign, v_announcement, 'main', 'Launch update');
    raise exception 'announcement ID reused for main chat';
  exception when unique_violation then
    if sqlerrm <> 'campaign_room_request_conflict' then raise; end if;
  end;
  begin
    perform public.send_campaign_room_message(
      v_campaign, 'a1000000-0000-0000-0000-000000000009',
      'announcement', E'\t\n');
    raise exception 'whitespace-only broadcast accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_campaign_room_message' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
  v_message uuid := 'a1000000-0000-0000-0000-000000000003';
  v_first record;
begin
  if (select body from public.list_campaign_room_messages(
      v_campaign, 'announcement')) <> 'Launch update'
      or public.send_campaign_room_message(
        v_campaign, v_message, 'main', 'Creator hello'
      ) <> v_message
      or public.send_campaign_room_message(
        v_campaign, v_message, 'main', 'Creator hello'
      ) <> v_message then
    raise exception 'accepted Creator could not read broadcast or send main chat';
  end if;
  select * into v_first from public.list_campaign_room_messages(
    v_campaign, 'main', p_limit => 1);
  if v_first.message_id <> v_message
      or v_first.sender_role <> 'creator'
      or not v_first.sent_by_me
      or (select count(*) from public.list_campaign_room_messages(
        v_campaign, 'main', p_before_at => v_first.sent_at,
        p_before_id => v_first.message_id, p_limit => 1
      )) <> 1 then
    raise exception 'room main chat cursor or sender role is wrong';
  end if;
  begin
    perform public.send_campaign_room_message(
      v_campaign, 'a1000000-0000-0000-0000-000000000004',
      'announcement', 'Creator announcement');
    raise exception 'Creator posted an announcement';
  exception when insufficient_privilege then
    if sqlerrm <> 'announcement_permission_denied' then raise; end if;
  end;
  begin
    perform * from public.list_campaign_room_messages(
      v_campaign, 'main', p_limit => 51);
    raise exception 'unbounded room page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_campaign_room_query' then raise; end if;
  end;
  begin
    perform * from public.list_campaign_room_messages(
      current_setting('cosign.test.ugc_id')::uuid, 'announcement');
    raise exception 'Creator read a campaign without an accepted deal';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000007', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_campaign_room_messages(
    current_setting('cosign.test.shop_id')::uuid, 'main')) <> 2
      or (select count(*) from public.list_campaign_room_messages(
        current_setting('cosign.test.shop_id')::uuid, 'announcement')) <> 1 then
    raise exception 'second accepted Creator could not read shared room';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_campaign_room_messages(
      current_setting('cosign.test.shop_id')::uuid, 'main');
    raise exception 'unrelated user read campaign room';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.campaign_room_messages) <> 3
      or (select count(*) from public.audit_events
        where action in (
          'campaign_room_message_sent', 'campaign_announcement_posted'
        )) <> 3
      or (select count(*) from
        cosign_private.campaign_room_notification_outbox) <> 6
      or exists (
        select 1 from cosign_private.campaign_room_notification_outbox
        where recipient_user_id = '00000000-0000-0000-0000-000000000003'
      )
      or exists (
        select 1 from public.audit_events
        where action in (
          'campaign_room_message_sent', 'campaign_announcement_posted'
        ) and (details::text like '%Launch update%'
          or details::text like '%Creator hello%')
      ) then
    raise exception 'room retry duplicated rows, leaked body, or queued revoked staff';
  end if;
end;
$$;

-- A Creator with a passed application has no campaign room membership.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_campaign_room_messages(
      current_setting('cosign.test.shop_id')::uuid, 'announcement');
    raise exception 'passed applicant read campaign room';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform public.send_campaign_room_message(
      current_setting('cosign.test.shop_id')::uuid,
      'a1000000-0000-0000-0000-000000000005', 'announcement',
      'Revoked staff');
    raise exception 'revoked Brand member posted broadcast';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Archived rooms remain readable and exact retries stay confirmable.
begin;
update public.campaigns set state = 'archived',
  application_intake = 'closed'
  where id = current_setting('cosign.test.shop_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
begin
  if (select count(*) from public.list_campaign_room_messages(
    v_campaign, 'announcement')) <> 1
      or public.send_campaign_room_message(
        v_campaign, 'a1000000-0000-0000-0000-000000000001',
        'announcement', 'Launch update') is null then
    raise exception 'archived room history or exact retry failed';
  end if;
  begin
    perform public.send_campaign_room_message(
      v_campaign, 'a1000000-0000-0000-0000-000000000006',
      'announcement', 'After archive');
    raise exception 'archived room accepted a new broadcast';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_room_read_only' then raise; end if;
  end;
end;
$$;
rollback;

-- A completed Creator keeps read access and exact retry, but cannot add work.
begin;
update public.deals set stage = 'completed'
  where creator_user_id = '00000000-0000-0000-0000-000000000001'
    and campaign_id = current_setting('cosign.test.shop_id')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
begin
  if (select count(*) from public.list_campaign_room_messages(
    v_campaign, 'main')) <> 2
      or public.send_campaign_room_message(
        v_campaign, 'a1000000-0000-0000-0000-000000000003',
        'main', 'Creator hello') is null then
    raise exception 'completed Creator lost room history or exact retry';
  end if;
  begin
    perform public.send_campaign_room_message(
      v_campaign, 'a1000000-0000-0000-0000-000000000007',
      'main', 'After completion');
    raise exception 'completed Creator posted new main chat';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_room_read_only' then raise; end if;
  end;
end;
$$;
rollback;

-- Future campaigns create their room in the same transaction.
begin;
insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, created_by_user_id,
  create_request_id
) values (
  'a2000000-0000-0000-0000-000000000001',
  current_setting('cosign.test.brand_workspace_id')::uuid,
  'ugc', 'invite_only',
  '00000000-0000-0000-0000-000000000006',
  'a2000000-0000-0000-0000-000000000002'
);
do $$
begin
  if (select count(*) from public.campaign_rooms
    where campaign_id = 'a2000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'new campaign did not create one shared room';
  end if;
end;
$$;
rollback;

select 'campaign_rooms PASS' as result;

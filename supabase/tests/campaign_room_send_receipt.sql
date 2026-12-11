-- Run last on the disposable ordered test database. Commit the first send so
-- a new transaction can recover it after simulating a lost response.
begin;
do $$
declare
  v_workspace uuid;
  v_owner uuid;
  v_campaign uuid;
  v_other_campaign uuid;
  v_sender constant uuid := 'a3100000-0000-4000-8000-000000000001';
begin
  if not has_function_privilege('authenticated','public.get_my_campaign_room_send_receipt(uuid,text,uuid)','execute')
    or has_function_privilege('anon','public.get_my_campaign_room_send_receipt(uuid,text,uuid)','execute')
    or has_function_privilege('service_role','public.get_my_campaign_room_send_receipt(uuid,text,uuid)','execute') then
    raise exception 'Campaign Room receipts are not limited to the authenticated role';
  end if;

  select campaign.id, campaign.brand_workspace_id, workspace.created_by_user_id
    into strict v_campaign, v_workspace, v_owner
  from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
  select campaign.id into strict v_other_campaign from public.campaigns campaign
  where campaign.brand_workspace_id = v_workspace
    and campaign.create_request_id = 'a0000000-0000-0000-0000-000000000002';
  insert into auth.users (id) values (v_sender);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace, v_sender, 'editor');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_message_creators, updated_by_user_id)
    values (v_workspace, v_sender, true, v_owner);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
    values (v_workspace, v_sender, v_campaign, v_owner), (v_workspace, v_sender, v_other_campaign, v_owner);
  perform set_config('cosign.test.room_receipt_campaign', v_campaign::text, false);
  perform set_config('cosign.test.room_receipt_other_campaign', v_other_campaign::text, false);
end;
$$;

select set_config('request.jwt.claim.sub','a3100000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare v_message constant uuid := 'a3200000-0000-4000-8000-000000000001';
begin
  if public.send_campaign_room_message(
      current_setting('cosign.test.room_receipt_campaign')::uuid, v_message, 'main', E'  Original receipt text\n'
    ) is distinct from v_message then
    raise exception 'the initial Campaign Room send did not commit the client message ID';
  end if;
end;
$$;
commit;

begin;
select set_config('request.jwt.claim.sub','a3100000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.room_receipt_campaign')::uuid;
  v_other_campaign uuid := current_setting('cosign.test.room_receipt_other_campaign')::uuid;
  v_message constant uuid := 'a3200000-0000-4000-8000-000000000001';
  v_creator_message constant uuid := 'a1000000-0000-0000-0000-000000000003';
  v_receipt record;
begin
  for v_index in 1..24 loop
    perform public.send_campaign_room_message(
      v_campaign, gen_random_uuid(), 'main', 'Newer room message ' || v_index
    );
  end loop;
  if (select count(*) from public.list_campaign_room_messages(v_campaign,'main')) <> 20
    or exists (select 1 from public.list_campaign_room_messages(v_campaign,'main') where message_id = v_message) then
    raise exception 'the original message was still on the first Campaign Room page';
  end if;
  select * into strict v_receipt from public.get_my_campaign_room_send_receipt(v_campaign,'main',v_message);
  if v_receipt.message_id is distinct from v_message or v_receipt.body is distinct from 'Original receipt text' then
    raise exception 'the committed Campaign Room receipt did not return the exact ID and normalized body';
  end if;

  -- This sender can read both campaigns and channels. Only the exact message
  -- scope can recover the send, even if the substituted room is authorized.
  perform * from public.list_campaign_room_messages(v_other_campaign,'main');
  perform * from public.list_campaign_room_messages(v_campaign,'announcement');
  if exists (select 1 from public.get_my_campaign_room_send_receipt(v_other_campaign,'main',v_message))
    or exists (select 1 from public.get_my_campaign_room_send_receipt(v_campaign,'announcement',v_message))
    or exists (select 1 from public.get_my_campaign_room_send_receipt(v_campaign,'main',gen_random_uuid()))
    or exists (select 1 from public.get_my_campaign_room_send_receipt(v_campaign,'main',v_creator_message)) then
    raise exception 'an incorrect campaign, channel, message ID, or sender resolved a receipt';
  end if;
  if public.send_campaign_room_message(v_campaign, v_message, 'main', 'Original receipt text')
      is distinct from v_message then
    raise exception 'an exact Campaign Room replay could not confirm the original send';
  end if;

  perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
  if not exists (select 1 from public.list_campaign_room_messages(v_campaign,'main',p_limit => 50)
      where message_id = v_message and not sent_by_me)
    or exists (select 1 from public.get_my_campaign_room_send_receipt(v_campaign,'main',v_message)) then
    raise exception 'a different authorized room participant could not read history or recovered another sender''s receipt';
  end if;
  select * into strict v_receipt from public.get_my_campaign_room_send_receipt(v_campaign,'main',v_creator_message);
  if v_receipt.message_id is distinct from v_creator_message or v_receipt.body is distinct from 'Creator hello' then
    raise exception 'the accepted Creator could not recover their own exact send';
  end if;
end;
$$;
reset role;

do $$
declare v_message constant uuid := 'a3200000-0000-4000-8000-000000000001';
begin
  if (select count(*) from public.campaign_room_messages where id = v_message) <> 1
    or (select count(*) from public.audit_events
      where action = 'campaign_room_message_sent' and request_id = v_message) <> 1 then
    raise exception 'receipt recovery or exact replay duplicated the Campaign Room message or audit event';
  end if;
end;
$$;

delete from public.brand_workspace_campaign_assignments
where campaign_id = current_setting('cosign.test.room_receipt_campaign')::uuid
  and user_id = 'a3100000-0000-4000-8000-000000000001';
select set_config('request.jwt.claim.sub','a3100000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare v_campaign uuid := current_setting('cosign.test.room_receipt_campaign')::uuid;
begin
  perform * from public.list_campaign_room_messages(current_setting('cosign.test.room_receipt_other_campaign')::uuid,'main');
  if exists (select 1 from public.get_my_campaign_room_send_receipt(v_campaign,'main','a3200000-0000-4000-8000-000000000001')) then
    raise exception 'the Brand sender recovered a receipt after losing access to that campaign';
  end if;
  begin
    perform * from public.list_campaign_room_messages(v_campaign,'main');
    raise exception 'the revoked Brand assignment left room history visible';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;
end;
$$;
rollback;

select 'campaign_room_send_receipt PASS' as result;

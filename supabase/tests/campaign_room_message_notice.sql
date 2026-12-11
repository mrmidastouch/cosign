-- Disposable acceptance for exact recipient-bound room notifications.
begin;

do $$
declare
  v_deal public.deals%rowtype;
  v_brand uuid;
  v_editor uuid := gen_random_uuid();
  v_original constant uuid := '07390000-0000-4000-8000-000000000001';
  v_announcement uuid := gen_random_uuid();
  v_creator_notice uuid;
  v_brand_notice uuid;
  v_announcement_notice uuid;
  v_result record;
begin
  if not has_function_privilege('authenticated',
      'public.get_my_campaign_room_message_notice(uuid,uuid,uuid,text,uuid,uuid)', 'execute')
      or has_function_privilege('anon',
      'public.get_my_campaign_room_message_notice(uuid,uuid,uuid,text,uuid,uuid)', 'execute')
      or has_function_privilege('service_role',
      'public.get_my_campaign_room_message_notice(uuid,uuid,uuid,text,uuid,uuid)', 'execute') then
    raise exception 'Room notification reads must be limited to authenticated recipients';
  end if;

  select deal.* into strict v_deal
  from public.deals deal
  join public.in_app_notifications notice on notice.deal_id = deal.id
  where notice.recipient_role = 'creator'
    and notice.recipient_user_id = '00000000-0000-0000-0000-000000000001'
    and notice.source_message_id = 'a1000000-0000-0000-0000-000000000001';
  select created_by_user_id into strict v_brand from public.brand_workspaces
  where id = v_deal.brand_workspace_id;
  insert into auth.users(id) values (v_editor);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_deal.brand_workspace_id, v_editor, 'editor');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_message_creators, updated_by_user_id)
  values (v_deal.brand_workspace_id, v_editor, true, v_brand);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_deal.brand_workspace_id, v_editor, v_deal.campaign_id, v_brand);

  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  perform public.send_campaign_room_message(v_deal.campaign_id, v_original, 'main', 'Original room message');
  perform public.send_campaign_room_message(v_deal.campaign_id, v_announcement, 'announcement', 'Original announcement');
  for v_index in 1..24 loop
    -- These writes share a transaction timestamp. Their IDs order them after the original.
    perform public.send_campaign_room_message(v_deal.campaign_id,
      ('f7390000-0000-4000-8000-' || lpad(v_index::text, 12, '0'))::uuid,
      'main', 'New message ' || v_index);
  end loop;
  reset role;

  select id into strict v_creator_notice from public.in_app_notifications
  where recipient_user_id = v_deal.creator_user_id and source_message_id = v_original;
  select id into strict v_brand_notice from public.in_app_notifications
  where recipient_user_id = v_editor and source_message_id = v_original;
  select id into strict v_announcement_notice from public.in_app_notifications
  where recipient_user_id = v_deal.creator_user_id and source_message_id = v_announcement;

  perform set_config('request.jwt.claim.sub', v_deal.creator_user_id::text, true);
  set local role authenticated;
  if exists (select 1 from public.list_campaign_room_messages(v_deal.campaign_id, 'main')
      where message_id = v_original) then
    raise exception 'The original room message should be older than the first page';
  end if;
  select * into strict v_result from public.get_my_campaign_room_message_notice(
    v_creator_notice, v_deal.campaign_id, v_original, 'main', v_deal.id);
  if v_result.message_id is distinct from v_original or v_result.channel is distinct from 'main'
      or v_result.sender_role is distinct from 'brand' or v_result.body is distinct from 'Original room message' then
    raise exception 'Creator notice did not resolve the older room message';
  end if;
  if not exists (select 1 from public.get_my_campaign_room_message_notice(
        v_announcement_notice, v_deal.campaign_id, v_announcement, 'announcement', v_deal.id)
        where body = 'Original announcement')
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_creator_notice, v_deal.campaign_id, v_original, 'announcement', v_deal.id))
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_creator_notice, v_deal.campaign_id, v_announcement, 'main', v_deal.id))
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_creator_notice, gen_random_uuid(), v_original, 'main', v_deal.id))
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_creator_notice, v_deal.campaign_id, v_original, 'main', gen_random_uuid()))
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_brand_notice, v_deal.campaign_id, v_original, 'main', null, v_deal.brand_workspace_id)) then
    raise exception 'A room notice crossed the message, channel, campaign, deal, or recipient boundary';
  end if;
  reset role;

  perform set_config('request.jwt.claim.sub', v_editor::text, true);
  set local role authenticated;
  if not exists (select 1 from public.get_my_campaign_room_message_notice(
        v_brand_notice, v_deal.campaign_id, v_original, 'main', null, v_deal.brand_workspace_id)
        where message_id = v_original and body = 'Original room message')
      or exists (select 1 from public.get_my_campaign_room_message_notice(
        v_brand_notice, v_deal.campaign_id, v_original, 'main', null, gen_random_uuid())) then
    raise exception 'Brand notice did not enforce the assigned workspace';
  end if;
  reset role;

  delete from public.brand_workspace_campaign_assignments
  where workspace_id = v_deal.brand_workspace_id and user_id = v_editor and campaign_id = v_deal.campaign_id;
  set local role authenticated;
  if exists (select 1 from public.get_my_campaign_room_message_notice(
    v_brand_notice, v_deal.campaign_id, v_original, 'main', null, v_deal.brand_workspace_id)) then
    raise exception 'Formerly assigned Brand editor still resolved the room notification';
  end if;
  reset role;
end;
$$;

rollback;
select 'campaign_room_message_notice PASS' as result;

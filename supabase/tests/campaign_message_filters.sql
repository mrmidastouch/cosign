-- Reuse the ordered harness's active deal and room; roll back all new writes.
begin;

select pg_catalog.set_config('request.jwt.claim.sub', '', true);
select pg_catalog.set_config('request.jwt.claim.role', '', true);
select pg_catalog.set_config('request.jwt.claims', '', true);

do $$
declare
  v_deal public.deals%rowtype;
  v_brand uuid;
  v_editor uuid := pg_catalog.gen_random_uuid();
  v_outsider uuid := pg_catalog.gen_random_uuid();
  v_role text;
  v_right text;
  v_message uuid;
  v_channel text;
  v_expected_error text;
  v_prior_deal constant uuid := '7f9e0000-0000-4000-8000-000000000101';
  v_prior_main constant uuid := '7f9e0000-0000-4000-8000-000000000102';
  v_prior_announcement constant uuid := '7f9e0000-0000-4000-8000-000000000103';
  v_accepted_deal constant uuid := '7f9e0000-0000-4000-8000-000000000104';
  v_accepted_room constant uuid := '7f9e0000-0000-4000-8000-000000000105';
  v_blocked_deal constant uuid := '7f9e0000-0000-4000-8000-000000000201';
  v_blocked_main constant uuid := '7f9e0000-0000-4000-8000-000000000202';
  v_blocked_announcement constant uuid := '7f9e0000-0000-4000-8000-000000000203';
  v_blocked_deal_body constant text := 'A ＤＥＡＬ---only Fixture PHRASE.';
  v_blocked_room_body constant text := 'A ＲＯＯＭ—only Fixture PHRASE.';
  v_before_deal_outbox integer;
  v_before_room_outbox integer;
  v_before_notices integer;
  v_rejected constant uuid[] := array[
    v_blocked_deal, v_blocked_main, v_blocked_announcement,
    '7f9e0000-0000-4000-8000-000000000204'::uuid, '7f9e0000-0000-4000-8000-000000000205'::uuid,
    '7f9e0000-0000-4000-8000-000000000206'::uuid, '7f9e0000-0000-4000-8000-000000000207'::uuid,
    '7f9e0000-0000-4000-8000-000000000208'::uuid, '7f9e0000-0000-4000-8000-000000000209'::uuid
  ];
begin
  if exists (select 1 from cosign_private.campaign_message_filter_rules)
      or not exists (select 1 from pg_catalog.pg_class
        where oid = 'cosign_private.campaign_message_filter_rules'::regclass and relrowsecurity) then
    raise exception 'Campaign message rules must start empty and private';
  end if;
  foreach v_role in array array['anon', 'authenticated'] loop
    foreach v_right in array array['SELECT', 'INSERT', 'UPDATE', 'DELETE'] loop
      if has_table_privilege(v_role, 'cosign_private.campaign_message_filter_rules', v_right) then
        raise exception 'A client role can access campaign message filter rules';
      end if;
    end loop;
  end loop;

  select deal.* into strict v_deal
  from public.deals deal
  join public.in_app_notifications notice on notice.deal_id = deal.id
  where notice.recipient_role = 'creator'
    and notice.recipient_user_id = '00000000-0000-0000-0000-000000000001'
    and notice.source_message_id = 'a1000000-0000-0000-0000-000000000001';
  select created_by_user_id into strict v_brand from public.brand_workspaces
  where id = v_deal.brand_workspace_id;

  insert into auth.users (id) values (v_editor), (v_outsider);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_deal.brand_workspace_id, v_editor, 'editor');
  insert into public.brand_workspace_member_access (
    workspace_id, user_id, can_view_campaigns, updated_by_user_id
  ) values (v_deal.brand_workspace_id, v_editor, true, v_brand);
  insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
  values (v_deal.brand_workspace_id, v_editor, v_deal.campaign_id, v_brand);

  perform pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
  perform pg_catalog.set_config('request.jwt.claim.sub', v_brand::text, true);
  set local role authenticated;
  if public.send_deal_private_message(v_deal.id, v_prior_deal, 'Earlier Deal synthetic message.')
      is distinct from v_prior_deal
      or public.send_campaign_room_message(v_deal.campaign_id, v_prior_main, 'main', 'Earlier Room synthetic message.')
        is distinct from v_prior_main
      or public.send_campaign_room_message(v_deal.campaign_id, v_prior_announcement, 'announcement', 'Earlier Room synthetic message.')
        is distinct from v_prior_announcement then
    raise exception 'An original send did not return its exact receipt';
  end if;
  reset role;

  select count(*) into v_before_deal_outbox from cosign_private.deal_message_notification_outbox
  where message_id = v_prior_deal;
  select count(*) into v_before_room_outbox from cosign_private.campaign_room_notification_outbox
  where message_id in (v_prior_main, v_prior_announcement);
  select count(*) into v_before_notices from public.in_app_notifications
  where source_message_id in (v_prior_deal, v_prior_main, v_prior_announcement);
  if least(v_before_deal_outbox, v_before_room_outbox, v_before_notices) = 0 then
    raise exception 'Accepted fixture sends must exercise delivery as well as storage';
  end if;

  insert into cosign_private.campaign_message_filter_rules (surface, phrase, approval_reference) values
    ('deal_conversation', 'earlier deal synthetic message', 'disposable fixture'),
    ('deal_conversation', 'deal only fixture phrase', 'disposable fixture'),
    ('campaign_room', 'earlier room synthetic message', 'disposable fixture'),
    ('campaign_room', 'room only fixture phrase', 'disposable fixture');

  set local role authenticated;
  if public.send_deal_private_message(v_deal.id, v_prior_deal, '  Earlier Deal synthetic message. ')
      is distinct from v_prior_deal
      or public.send_campaign_room_message(v_deal.campaign_id, v_prior_main, 'main', '  Earlier Room synthetic message. ')
        is distinct from v_prior_main
      or public.send_campaign_room_message(v_deal.campaign_id, v_prior_announcement, 'announcement', '  Earlier Room synthetic message. ')
        is distinct from v_prior_announcement then
    raise exception 'A new rule blocked recovery of a previously committed send';
  end if;
  begin
    perform public.send_deal_private_message(v_deal.id, v_blocked_deal, v_blocked_deal_body);
    raise exception 'A normalized Deal message bypassed its rule';
  exception when invalid_parameter_value then
    if sqlerrm <> 'campaign_message_filtered' then raise; end if;
  end;
  for v_message, v_channel in values (v_blocked_main, 'main'), (v_blocked_announcement, 'announcement') loop
    begin
      perform public.send_campaign_room_message(v_deal.campaign_id, v_message, v_channel, v_blocked_room_body);
      raise exception 'A normalized message bypassed the Campaign Room % rule', v_channel;
    exception when invalid_parameter_value then
      if sqlerrm <> 'campaign_message_filtered' then raise; end if;
    end;
    if exists (select 1 from public.get_my_campaign_room_send_receipt(v_deal.campaign_id, v_channel, v_message)) then
      raise exception 'A filtered Campaign Room message has a send receipt';
    end if;
  end loop;
  if exists (select 1 from public.get_my_deal_private_send_receipt(v_deal.id, v_blocked_deal)) then
    raise exception 'A filtered Deal message has a send receipt';
  end if;

  if public.send_deal_private_message(v_deal.id, v_accepted_deal,
      'Room only fixture phrase, followed by deal only fixture phrasebook.') is distinct from v_accepted_deal
      or public.send_campaign_room_message(v_deal.campaign_id, v_accepted_room, 'main',
        'Deal only fixture phrase, followed by room only fixture phrasebook.') is distinct from v_accepted_room then
    raise exception 'Message filtering crossed surfaces or matched a partial phrase';
  end if;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform public.send_deal_private_message(v_deal.id, '7f9e0000-0000-4000-8000-000000000204', v_blocked_deal_body);
    raise exception 'An outsider sent to the Deal';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_thread_unavailable' then raise; end if;
  end;
  begin
    perform public.send_campaign_room_message(v_deal.campaign_id, '7f9e0000-0000-4000-8000-000000000205', 'main', v_blocked_room_body);
    raise exception 'An outsider sent to the Campaign Room';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_room_unavailable' then raise; end if;
  end;

  perform pg_catalog.set_config('request.jwt.claim.sub', v_editor::text, true);
  begin
    perform public.send_deal_private_message(v_deal.id, '7f9e0000-0000-4000-8000-000000000206', v_blocked_deal_body);
    raise exception 'A view-only Brand editor sent to the Deal';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_creator_messaging_scope_required' then raise; end if;
  end;
  for v_message, v_channel, v_expected_error in values
    ('7f9e0000-0000-4000-8000-000000000207'::uuid, 'main', 'brand_creator_messaging_scope_required'),
    ('7f9e0000-0000-4000-8000-000000000208'::uuid, 'announcement', 'brand_creator_messaging_scope_required'),
    ('7f9e0000-0000-4000-8000-000000000209'::uuid, 'announcement', 'announcement_permission_denied')
  loop
    if v_expected_error = 'announcement_permission_denied' then
      perform pg_catalog.set_config('request.jwt.claim.sub', v_deal.creator_user_id::text, true);
    end if;
    begin
      perform public.send_campaign_room_message(v_deal.campaign_id, v_message, v_channel, v_blocked_room_body);
      raise exception 'An unauthorized actor posted to the Campaign Room % channel', v_channel;
    exception when insufficient_privilege then
      if sqlerrm <> v_expected_error then raise; end if;
    end;
  end loop;
  reset role;

  if exists (select 1 from public.deal_private_messages where id = any(v_rejected))
      or exists (select 1 from public.campaign_room_messages where id = any(v_rejected))
      or exists (select 1 from public.audit_events where request_id = any(v_rejected))
      or exists (select 1 from cosign_private.deal_message_notification_outbox where message_id = any(v_rejected))
      or exists (select 1 from cosign_private.campaign_room_notification_outbox where message_id = any(v_rejected))
      or exists (select 1 from public.in_app_notifications where source_message_id = any(v_rejected)) then
    raise exception 'A rejected send created a transcript, audit record, or delivery';
  end if;
  foreach v_message in array array[v_prior_deal, v_prior_main, v_prior_announcement, v_accepted_deal, v_accepted_room] loop
    if (select count(*) from public.audit_events where request_id = v_message) <> 1 then
      raise exception 'An accepted or replayed send must have one exact audit event';
    end if;
  end loop;
  if (select count(*) from cosign_private.deal_message_notification_outbox where message_id = v_prior_deal) <> v_before_deal_outbox
      or (select count(*) from cosign_private.campaign_room_notification_outbox
        where message_id in (v_prior_main, v_prior_announcement)) <> v_before_room_outbox
      or (select count(*) from public.in_app_notifications
        where source_message_id in (v_prior_deal, v_prior_main, v_prior_announcement)) <> v_before_notices then
    raise exception 'Exact replays changed the original delivery records';
  end if;
end;
$$;

rollback;
select 'PASS campaign message filters, exact replay, access order, and delivery isolation' as result;

do $$
begin
  if has_function_privilege('authenticated',
      'public.list_my_in_app_notifications(timestamptz,uuid,integer)',
      'execute')
      or has_function_privilege('authenticated',
        'public.count_my_unread_in_app_notifications()', 'execute')
      or has_function_privilege('anon',
        'public.list_my_in_app_notifications_for_role(text,timestamptz,uuid,integer)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.list_my_in_app_notifications_for_role(text,timestamptz,uuid,integer)',
        'execute') then
    raise exception 'role-scoped notification grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role(
      'creator')) < 2
      or (select count(*) from public.list_my_in_app_notifications_for_role(
        'brand')) <> 0
      or public.count_my_unread_in_app_notifications_for_role('brand') <> 0
      or public.count_my_unread_in_app_notifications_for_role('creator') < 1 then
    raise exception 'Creator/Brand feeds were mixed';
  end if;
  begin
    perform * from public.list_my_in_app_notifications_for_role('staff');
    raise exception 'invalid notification role accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_notification_page' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role(
      'brand')) < 1
      or (select count(*) from public.list_my_in_app_notifications_for_role(
        'creator')) <> 0 then
    raise exception 'Brand feed scope is wrong';
  end if;
end;
$$;
reset role;

-- One account can hold a Creator deal and an active Brand membership.
-- A newly addressed Brand notification must stay out of Creator's feed.
begin;
insert into public.brand_memberships (workspace_id, user_id, role)
  select brand_workspace_id,
    '00000000-0000-0000-0000-000000000001', 'editor'
  from public.deals
  where id = current_setting('cosign.test.deal_one_id')::uuid
  on conflict (workspace_id, user_id) do update
    set revoked_at = null;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
select public.send_campaign_room_message(
  current_setting('cosign.test.shop_id')::uuid,
  'a1000000-0000-0000-0000-000000000098',
  'main', 'Cross-role check');
reset role;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_my_in_app_notifications_for_role(
      'brand') where source_message_id =
        'a1000000-0000-0000-0000-000000000098') <> 1
      or (select count(*) from public.list_my_in_app_notifications_for_role(
        'creator') where source_message_id =
        'a1000000-0000-0000-0000-000000000098') <> 0 then
    raise exception 'dual-role notification was mixed into Creator feed';
  end if;
end;
$$;
rollback;

select 'role_scoped_message_notifications PASS' as result;

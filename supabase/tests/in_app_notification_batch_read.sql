-- Disposable notices from actual private-message and Wallet producers. Load
-- first, then shift the feed and revoke access before marking the exact IDs.
begin;
set constraints deals_current_contract_version_fk deferred;

create function pg_temp.expect_invalid_mark_loaded(p_role text, p_ids uuid[])
returns void language plpgsql as $$
begin
  perform * from public.mark_my_in_app_notifications_read(p_role, p_ids);
  raise exception 'Invalid notification batch was accepted';
exception when invalid_parameter_value then null;
end;
$$;

do $$
declare
  v_rpc constant regprocedure := 'public.mark_my_in_app_notifications_read(text,uuid[])'::regprocedure;
  v_actor constant uuid := 'd9a00000-0000-4000-8000-000000000001';
  v_brand_owner constant uuid := 'd9a00000-0000-4000-8000-000000000002';
  v_peer constant uuid := 'd9a00000-0000-4000-8000-000000000003';
  v_workspace constant uuid := 'd9a10000-0000-4000-8000-000000000001';
  v_campaign_active constant uuid := 'd9a20000-0000-4000-8000-000000000001';
  v_campaign_revoked constant uuid := 'd9a20000-0000-4000-8000-000000000002';
  v_deal_active constant uuid := 'd9a30000-0000-4000-8000-000000000001';
  v_deal_revoked constant uuid := 'd9a30000-0000-4000-8000-000000000002';
  v_send_active constant uuid := 'd9a40000-0000-4000-8000-000000000001';
  v_send_revoked constant uuid := 'd9a40000-0000-4000-8000-000000000002';
  v_credit_unread constant uuid := 'd9a50000-0000-4000-8000-000000000001';
  v_credit_read constant uuid := 'd9a50000-0000-4000-8000-000000000002';
  v_credit_older constant uuid := 'd9a50000-0000-4000-8000-000000000003';
  v_credit_other constant uuid := 'd9a50000-0000-4000-8000-000000000004';
  v_credit_late constant uuid := 'd9a50000-0000-4000-8000-000000000005';
  v_missing constant uuid := 'd9a60000-0000-4000-8000-000000000001';
  v_old_read_at timestamptz := clock_timestamp() - interval '1 hour';
  v_actor_profile uuid;
  v_brand_profile uuid;
  v_peer_profile uuid;
  v_fixture record;
  v_notice_unread uuid;
  v_notice_read uuid;
  v_notice_older uuid;
  v_notice_other uuid;
  v_notice_late uuid;
  v_notice_brand uuid;
  v_notice_revoked uuid;
  v_notice_other_brand uuid;
  v_brand_read_at timestamptz;
  v_first_read_at timestamptz;
  v_loaded_creator uuid[];
  v_loaded_brand uuid[];
  v_at_limit uuid[];
  v_result jsonb;
  v_old_row_version tid;
  v_marked_row_version tid;
  v_outbox_before bigint;
  v_broadcasts_before bigint;
begin
  if not has_function_privilege('authenticated', v_rpc, 'execute')
    or has_function_privilege('anon', v_rpc, 'execute')
    or has_function_privilege('service_role', v_rpc, 'execute')
    or has_table_privilege('authenticated', 'public.in_app_notifications', 'update')
    or pg_get_function_result(v_rpc) <> 'TABLE(notification_id uuid, read_at timestamp with time zone)' then
    raise exception 'Batch reader grants, direct access, or return shape changed';
  end if;

  insert into auth.users (id) values (v_actor), (v_brand_owner), (v_peer);
  insert into public.profiles (kind, handle, display_name, owner_user_id) values
    ('creator', 'loaded_mark_actor_fixture', 'Loaded Mark Creator', v_actor) returning id into strict v_actor_profile;
  insert into public.profiles (kind, handle, display_name, owner_user_id) values
    ('creator', 'loaded_mark_peer_fixture', 'Loaded Mark Peer', v_peer) returning id into strict v_peer_profile;
  insert into public.profiles (kind, handle, display_name, owner_user_id) values
    ('brand', 'loaded_mark_brand_fixture', 'Loaded Mark Brand', v_brand_owner) returning id into strict v_brand_profile;
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
    values (v_actor, v_actor_profile, 'complete'), (v_peer, v_peer_profile, 'complete');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id) values (v_workspace, v_brand_profile, v_brand_owner);
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace, v_brand_owner, 'owner'), (v_workspace, v_actor, 'editor');
  insert into public.brand_workspace_member_access (workspace_id, user_id, can_view_campaigns, can_message_creators, updated_by_user_id)
    values (v_workspace, v_actor, true, true, v_brand_owner);
  for v_fixture in select * from (values (v_campaign_active, v_deal_active), (v_campaign_revoked, v_deal_revoked)) rows(campaign_id, deal_id) loop
    insert into public.campaigns (id, brand_workspace_id, kind, visibility, state, application_intake, created_by_user_id, create_request_id)
      values (v_fixture.campaign_id, v_workspace, 'tiktok_shop', 'invite_only', 'draft', 'closed', v_brand_owner, gen_random_uuid());
    insert into public.campaign_versions (campaign_id, version, kind, title)
      values (v_fixture.campaign_id, 1, 'tiktok_shop', 'Loaded notice fixture');
    insert into public.campaign_shop_details (campaign_id, version) values (v_fixture.campaign_id, 1);
    insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
      values (v_workspace, v_actor, v_fixture.campaign_id, v_brand_owner);
    insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
      values (v_fixture.deal_id, v_fixture.campaign_id, 1, v_peer, v_peer_profile, 'accepted');
    insert into public.deals (id, application_id, campaign_id, campaign_version, brand_workspace_id, creator_user_id,
      creator_profile_id, stage, current_contract_version, accepted_by_user_id)
      values (v_fixture.deal_id, v_fixture.deal_id, v_fixture.campaign_id, 1, v_workspace, v_peer,
        v_peer_profile, 'in_progress', 1, v_brand_owner);
    insert into public.contract_versions (deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at)
      values (v_fixture.deal_id, 1, 'signed', '{"flat_pay_minor":10000,"currency_code":"USD"}', 'loaded-notice-fixture',
        v_brand_owner, now(), now());
  end loop;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  set local role authenticated;
  perform * from public.send_deal_private_message(v_deal_active, v_send_active, 'Active campaign fixture notice');
  perform * from public.send_deal_private_message(v_deal_revoked, v_send_revoked, 'Soon revoked campaign fixture notice');
  reset role;
  select id into strict v_notice_brand from public.in_app_notifications
    where recipient_user_id = v_actor and recipient_role = 'brand' and source_kind = 'private' and deal_id = v_deal_active;
  select id into strict v_notice_revoked from public.in_app_notifications
    where recipient_user_id = v_actor and recipient_role = 'brand' and source_kind = 'private' and deal_id = v_deal_revoked;
  select id into strict v_notice_other_brand from public.in_app_notifications
    where recipient_user_id = v_brand_owner and recipient_role = 'brand' and source_kind = 'private' and deal_id = v_deal_active;

  insert into cosign_private.creator_wallet_ledger_entries (id, owner_user_id, currency_code, amount_minor, entry_type, source_key, created_at)
  values (v_credit_unread, v_actor, 'USD', 1800, 'creator_payment', 'loaded-mark-unread', v_old_read_at - interval '1 minute'),
    (v_credit_read, v_actor, 'USD', 2000, 'creator_payment', 'loaded-mark-already-read', v_old_read_at - interval '2 minutes'),
    (v_credit_older, v_actor, 'USD', 2100, 'creator_payment', 'loaded-mark-older-page', v_old_read_at - interval '3 minutes'),
    (v_credit_other, v_peer, 'USD', 2000, 'creator_payment', 'loaded-mark-other-actor', v_old_read_at - interval '2 minutes');
  select id into strict v_notice_unread from public.in_app_notifications where source_message_id = v_credit_unread;
  select id into strict v_notice_read from public.in_app_notifications where source_message_id = v_credit_read;
  select id into strict v_notice_older from public.in_app_notifications where source_message_id = v_credit_older;
  select id into strict v_notice_other from public.in_app_notifications where source_message_id = v_credit_other;
  update public.in_app_notifications set read_at = v_old_read_at where id = v_notice_read returning ctid into strict v_old_row_version;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  set local role authenticated;
  select array_agg(notification_id order by created_at desc, notification_id desc) into strict v_loaded_creator
    from public.list_my_in_app_notifications_for_role('creator', null, null, 2);
  select array_agg(notification_id order by notification_id) into strict v_loaded_brand
    from public.list_my_in_app_notifications_for_role('brand', null, null, 20);
  if v_loaded_creator is distinct from array[v_notice_unread, v_notice_read]
    or cardinality(v_loaded_brand) is distinct from 2
    or not (v_notice_brand = any(v_loaded_brand) and v_notice_revoked = any(v_loaded_brand)) then
    raise exception 'The real loaded Creator and Brand windows did not contain their known fixture notices';
  end if;
  reset role;

  insert into cosign_private.creator_wallet_ledger_entries (id, owner_user_id, currency_code, amount_minor, entry_type, source_key, created_at)
    values (v_credit_late, v_actor, 'USD', 2300, 'creator_payment', 'loaded-mark-arrived-later', clock_timestamp());
  select id into strict v_notice_late from public.in_app_notifications where source_message_id = v_credit_late;
  delete from public.brand_workspace_campaign_assignments
    where workspace_id = v_workspace and user_id = v_actor and campaign_id = v_campaign_revoked;
  select count(*) into v_broadcasts_before from realtime.messages where topic = 'user:' || v_actor::text || ':notifications';
  select count(*) into v_outbox_before from cosign_private.notification_delivery_outbox;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform * from public.mark_my_in_app_notifications_read('creator', array[v_notice_unread]);
    raise exception 'Batch marking did not require an owner claim';
  exception when invalid_authorization_specification then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_actor::text, true);
  select array_prepend(v_notice_unread, array_agg(gen_random_uuid())) into strict v_at_limit
    from generate_series(1, 99);
  for v_fixture in select * from (values
      (null::text, array[v_notice_unread]),
      ('staff', array[v_notice_unread]),
      ('creator', null::uuid[]),
      ('creator', '{}'::uuid[]),
      ('creator', array[v_notice_unread, null::uuid]),
      ('creator', array[v_notice_unread, v_notice_unread]),
      ('creator', array[[v_notice_unread, v_notice_read], [v_notice_other, v_missing]]),
      ('creator', array_append(v_at_limit, gen_random_uuid()))
    ) invalid_batch(role, ids) loop
    perform pg_temp.expect_invalid_mark_loaded(v_fixture.role, v_fixture.ids);
  end loop;
  if public.count_my_unread_in_app_notifications_for_role('creator') is distinct from 3
    or public.count_my_unread_in_app_notifications_for_role('brand') is distinct from 1
    or exists (select from public.list_my_in_app_notifications_for_role('brand') where notification_id = v_notice_revoked) then
    raise exception 'Invalid inputs or campaign revocation did not preserve the correct unread feed';
  end if;

  select jsonb_object_agg(result.notification_id::text, result.read_at) into v_result
  from public.mark_my_in_app_notifications_read('creator', v_loaded_creator
    || array[v_notice_brand, v_notice_revoked, v_notice_other, v_notice_other_brand, v_missing]) result;
  v_first_read_at := (v_result->>v_notice_unread::text)::timestamptz;
  if v_first_read_at is null or v_first_read_at <= v_old_read_at
    or v_result is distinct from jsonb_build_object(v_notice_unread::text, v_first_read_at, v_notice_read::text, v_old_read_at)
    or public.count_my_unread_in_app_notifications_for_role('creator') is distinct from 2
    or public.count_my_unread_in_app_notifications_for_role('brand') is distinct from 1 then
    raise exception 'Mixed Creator marking did not return precisely the loaded current-role notices and first timestamps';
  end if;
  reset role;
  select ctid into strict v_marked_row_version from public.in_app_notifications where id = v_notice_unread;
  if (select ctid from public.in_app_notifications where id = v_notice_read) is distinct from v_old_row_version then
    raise exception 'Initial mixed batch rewrote its already-read notice';
  end if;

  set local role authenticated;
  select jsonb_object_agg(result.notification_id::text, result.read_at) into v_result
    from public.mark_my_in_app_notifications_read('creator', v_at_limit) result;
  if v_result is distinct from jsonb_build_object(v_notice_unread::text, v_first_read_at) then
    raise exception 'The 100-ID boundary did not return exactly the currently readable existing row';
  end if;
  select jsonb_object_agg(result.notification_id::text, result.read_at) into v_result
    from public.mark_my_in_app_notifications_read('creator', array_fill(v_notice_read, array[1], array[5])) result;
  if v_result is distinct from jsonb_build_object(v_notice_read::text, v_old_read_at) then
    raise exception 'A valid one-dimensional batch with a nonstandard lower index changed an existing timestamp';
  end if;
  select jsonb_object_agg(result.notification_id::text, result.read_at) into v_result
    from public.mark_my_in_app_notifications_read('creator', array[v_notice_read, v_notice_unread]) result;
  if v_result is distinct from jsonb_build_object(v_notice_unread::text, v_first_read_at, v_notice_read::text, v_old_read_at) then
    raise exception 'Reordered replay did not preserve the exact initial read timestamps';
  end if;
  select jsonb_object_agg(result.notification_id::text, result.read_at) into v_result
    from public.mark_my_in_app_notifications_read('brand', v_loaded_brand
      || array[v_notice_unread, v_notice_read, v_notice_other_brand, v_missing]) result;
  v_brand_read_at := (v_result->>v_notice_brand::text)::timestamptz;
  if v_brand_read_at is null or v_result is distinct from jsonb_build_object(v_notice_brand::text, v_brand_read_at)
    or public.count_my_unread_in_app_notifications_for_role('brand') is distinct from 0
    or exists (select from public.mark_my_in_app_notifications_read('brand', array[v_notice_revoked, v_notice_other_brand, v_missing])) then
    raise exception 'Mixed Brand marking exposed a missing, foreign, revoked, or wrong-role notification';
  end if;
  perform set_config('request.jwt.claim.sub', v_peer::text, true);
  if exists (select from public.mark_my_in_app_notifications_read('creator', v_loaded_creator))
    or exists (select from public.mark_my_in_app_notifications_read('brand', v_loaded_brand)) then
    raise exception 'Another account received or modified the original recipient’s loaded state';
  end if;
  reset role;

  if (select ctid from public.in_app_notifications where id = v_notice_unread) is distinct from v_marked_row_version
    or (select ctid from public.in_app_notifications where id = v_notice_read) is distinct from v_old_row_version
    or exists (select from public.in_app_notifications where id in (
      v_notice_older, v_notice_late, v_notice_revoked, v_notice_other, v_notice_other_brand
    ) and read_at is not null)
    or (select count(*) from realtime.messages where topic = 'user:' || v_actor::text || ':notifications') <> v_broadcasts_before + 2
    or (select count(*) from cosign_private.notification_delivery_outbox) <> v_outbox_before then
    raise exception 'Batch or retry rewrote already-read, new, unloaded, or hidden notices or changed outbound delivery';
  end if;
  begin
    -- A prior device may have marked the notice while access was valid.
    -- Revocation must still hide that already-read row from batch replay.
    update public.in_app_notifications set read_at = v_old_read_at where id = v_notice_revoked;
    perform set_config('request.jwt.claim.sub', v_actor::text, true);
    set local role authenticated;
    if exists (select from public.mark_my_in_app_notifications_read('brand', array[v_notice_revoked])) then
      raise exception 'An already-read row bypassed current campaign authorization on replay';
    end if;
    reset role;
    raise exception 'Restore unread revoked notice for the disposable race fixture' using errcode = 'P5012';
  exception when sqlstate 'P5012' then null;
  end;
end;
$$;

rollback;
select 'in_app_notification_batch_read PASS' as result;

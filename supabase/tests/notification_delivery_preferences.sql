begin;

insert into auth.users (id) values
  ('e1000000-0000-0000-0000-000000000001'),
  ('e1000000-0000-0000-0000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('e2000000-0000-0000-0000-000000000001', 'creator', 'notify_creator',
    'Notification Creator', 'e1000000-0000-0000-0000-000000000001', now()),
  ('e2000000-0000-0000-0000-000000000002', 'brand', 'notify_brand',
    'Notification Brand', 'e1000000-0000-0000-0000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
  values ('e1000000-0000-0000-0000-000000000001',
    'e2000000-0000-0000-0000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
  values ('e3000000-0000-0000-0000-000000000001',
    'e2000000-0000-0000-0000-000000000002',
    'e1000000-0000-0000-0000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role)
  values ('e3000000-0000-0000-0000-000000000001',
    'e1000000-0000-0000-0000-000000000001', 'owner');

do $$
begin
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'public'
        and tablename = 'notification_preferences'
        and rowsecurity) <> 1
      or has_table_privilege('authenticated',
        'public.notification_preferences', 'select')
      or has_table_privilege('authenticated',
        'public.notification_preferences', 'insert')
      or has_table_privilege('authenticated',
        'public.notification_preferences', 'update')
      or has_table_privilege('anon',
        'public.notification_preferences', 'select')
      or not has_function_privilege('authenticated',
        'public.get_my_notification_preferences(text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.save_my_notification_preferences(text,boolean,jsonb,integer,uuid)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.save_my_notification_preferences_for_owner(uuid,text,boolean,jsonb,integer,uuid)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.save_my_notification_email_preference_for_owner(uuid,text,boolean,integer,uuid)',
        'execute')
      or has_function_privilege('anon',
        'public.get_my_notification_preferences(text)', 'execute')
      or has_function_privilege('anon',
        'public.save_my_notification_preferences(text,boolean,jsonb,integer,uuid)',
        'execute')
      or has_function_privilege('anon',
        'public.save_my_notification_preferences_for_owner(uuid,text,boolean,jsonb,integer,uuid)',
        'execute')
      or has_function_privilege('anon',
        'public.save_my_notification_email_preference_for_owner(uuid,text,boolean,integer,uuid)',
        'execute') then
    raise exception 'notification preference grants or RLS are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'e1000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_push boolean;
  v_categories jsonb;
  v_version integer;
  v_updated timestamptz;
  v_creator_categories jsonb := '{
    "campaigns": true, "deals": true, "payments": true,
    "community": false, "progression": true, "support": true
  }'::jsonb;
  v_brand_categories jsonb := '{
    "campaigns": true, "deals": false, "payments": true, "support": true
  }'::jsonb;
  v_request uuid := 'e4000000-0000-0000-0000-000000000001';
begin
  select push_enabled, category_preferences, version, updated_at
    into v_push, v_categories, v_version, v_updated
    from public.get_my_notification_preferences('creator');
  if v_push is not false or v_version <> 0 or v_updated is not null
      or v_categories <> '{
        "campaigns": true, "deals": true, "payments": true,
        "community": true, "progression": true, "support": true
      }'::jsonb then
    raise exception 'Creator preferences did not default to push off and categories on';
  end if;

  -- A stale owner captured by the client must never mutate whichever account
  -- happens to be active when this request reaches Postgres.
  begin
    perform * from public.save_my_notification_preferences_for_owner(
      'e1000000-0000-0000-0000-000000000002', 'creator', true,
      v_creator_categories, 0, 'e4000000-0000-0000-0000-000000000006'
    );
    raise exception 'push preference owner mismatch was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_preference_owner_changed' then raise; end if;
  end;
  begin
    perform * from public.save_my_notification_email_preference_for_owner(
      'e1000000-0000-0000-0000-000000000002', 'creator', true, 0,
      'e4000000-0000-0000-0000-000000000007'
    );
    raise exception 'email preference owner mismatch was accepted';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_preference_owner_changed' then raise; end if;
  end;
  select push_enabled, category_preferences, version, updated_at
    into v_push, v_categories, v_version, v_updated
    from public.save_my_notification_preferences(
      'creator', true, v_creator_categories, 0, v_request
    );
  if v_push is not true or v_categories <> v_creator_categories
      or v_version <> 1 or v_updated is null then
    raise exception 'Creator preferences were not authoritatively saved';
  end if;

  -- The exact request is safe to repeat after an uncertain response.
  select push_enabled, category_preferences, version, updated_at
    into v_push, v_categories, v_version, v_updated
    from public.save_my_notification_preferences(
      'creator', true, v_creator_categories, 0, v_request
    );
  if v_push is not true or v_categories <> v_creator_categories or v_version <> 1 then
    raise exception 'exact preference retry changed its confirmed result';
  end if;

  -- Role preferences are independent for an account with both workspaces.
  select push_enabled, category_preferences, version, updated_at
    into v_push, v_categories, v_version, v_updated
    from public.save_my_notification_preferences(
      'brand', false, v_brand_categories, 0,
      'e4000000-0000-0000-0000-000000000002'
    );
  if v_push is not false or v_categories <> v_brand_categories or v_version <> 1 then
    raise exception 'Brand preferences were not isolated from Creator preferences';
  end if;
  select push_enabled, category_preferences, version
    into v_push, v_categories, v_version
    from public.get_my_notification_preferences('creator');
  if v_push is not true or v_categories <> v_creator_categories or v_version <> 1 then
    raise exception 'Brand preference update overwrote Creator settings';
  end if;

  select push_enabled, category_preferences, version
    into v_push, v_categories, v_version
    from public.save_my_notification_preferences(
      'creator', true,
      '{"campaigns":true,"deals":true,"payments":false,"community":false,"progression":true,"support":true}'::jsonb,
      1, 'e4000000-0000-0000-0000-000000000003'
    );
  if v_push is not true or v_categories -> 'payments' <> 'false'::jsonb
      or v_version <> 2 then
    raise exception 'Creator preference revision did not advance';
  end if;

  begin
    perform * from public.save_my_notification_preferences(
      'creator', true, v_creator_categories, 1,
      'e4000000-0000-0000-0000-000000000004'
    );
    raise exception 'stale preference revision was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'stale_notification_preferences' then raise; end if;
  end;

  begin
    perform * from public.save_my_notification_preferences(
      'creator', false, v_creator_categories, 0, v_request
    );
    raise exception 'changed idempotency payload was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'notification_preferences_idempotency_conflict' then raise; end if;
  end;

  begin
    perform * from public.save_my_notification_preferences(
      'creator', true,
      '{"campaigns":true,"deals":true,"payments":true,"community":true,"progression":true,"support":true,"unexpected":true}'::jsonb,
      2, 'e4000000-0000-0000-0000-000000000005'
    );
    raise exception 'unknown preference category was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_notification_preferences' then raise; end if;
  end;

  -- Correctly bound retries still use the existing idempotency contract.
  select push_enabled, category_preferences, version
    into v_push, v_categories, v_version
    from public.save_my_notification_preferences_for_owner(
      'e1000000-0000-0000-0000-000000000001', 'creator', true,
      '{"campaigns":true,"deals":true,"payments":false,"community":false,"progression":true,"support":true}'::jsonb,
      2, 'e4000000-0000-0000-0000-000000000008'
    );
  if v_push is not true or v_categories -> 'payments' <> 'false'::jsonb
      or v_version <> 2 then
    raise exception 'owner-bound push preference save did not preserve the confirmed version';
  end if;
  select email_enabled, version
    into v_push, v_version
    from public.save_my_notification_email_preference_for_owner(
      'e1000000-0000-0000-0000-000000000001', 'creator', false, 2,
      'e4000000-0000-0000-0000-000000000009'
    );
  if v_push is not false or v_version <> 2 then
    raise exception 'owner-bound email preference save did not preserve the confirmed version';
  end if;

end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.notification_preferences
      where user_id = 'e1000000-0000-0000-0000-000000000001') <> 2
      or (select count(*) from public.audit_events
        where actor_user_id = 'e1000000-0000-0000-0000-000000000001'
          and action = 'notification_preferences.updated') <> 3
      or (select count(*) from cosign_private.notification_preference_requests
        where actor_user_id = 'e1000000-0000-0000-0000-000000000001') <> 4
      or (select count(*) from cosign_private.notification_email_preference_requests
        where actor_user_id = 'e1000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'preference state, audit, or idempotency receipts are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  'e1000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_my_notification_preferences('creator');
    raise exception 'account without a Creator role accessed preferences';
  exception when insufficient_privilege then
    if sqlerrm <> 'notification_preferences_unavailable' then raise; end if;
  end;
  begin
    perform * from public.get_my_notification_preferences('staff');
    raise exception 'invalid notification role was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_notification_role' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.get_my_notification_preferences('creator');
    raise exception 'unauthenticated preference read was accepted';
  exception when invalid_authorization_specification then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
end;
$$;
reset role;

rollback;
select 'notification_delivery_preferences PASS' as result;

begin;

insert into auth.users (id) values
  ('c2200000-0000-4000-8000-000000000001'),
  ('c2200000-0000-4000-8000-000000000002');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('c2200000-0000-4000-8000-000000000003', 'creator', 'notifyatomic',
  'Notification Settings Test', 'c2200000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('c2200000-0000-4000-8000-000000000001', 'c2200000-0000-4000-8000-000000000003', 'complete');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('c2200000-0000-4000-8000-000000000008', 'brand', 'notifyatomicbrand',
  'Brand Notification Settings Test', 'c2200000-0000-4000-8000-000000000002', now());
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('c2200000-0000-4000-8000-000000000009', 'c2200000-0000-4000-8000-000000000008',
  'c2200000-0000-4000-8000-000000000002');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('c2200000-0000-4000-8000-000000000009', 'c2200000-0000-4000-8000-000000000002', 'owner');

create function pg_temp.reject_settings_audit()
returns trigger language plpgsql as $$
begin
  raise check_violation using message = 'fixture audit failure';
end;
$$;
create trigger fixture_notification_settings_rollback before insert on public.audit_events
for each row when (new.request_id = 'c2200000-0000-4000-8000-000000000007'::uuid)
execute function pg_temp.reject_settings_audit();

do $$
begin
  if has_function_privilege('anon', 'public.get_my_notification_settings(text)', 'execute')
      or has_function_privilege('anon', 'public.save_my_notification_settings_for_owner_web(uuid,text,boolean,boolean,jsonb,integer,uuid)', 'execute')
      or not has_function_privilege('authenticated', 'public.get_my_notification_settings(text)', 'execute')
      or not has_function_privilege('authenticated', 'public.save_my_notification_settings_for_owner_web(uuid,text,boolean,boolean,jsonb,integer,uuid)', 'execute') then
    raise exception 'notification settings grants are wrong';
  end if;
end;
$$;
select set_config('request.jwt.claim.sub', 'c2200000-0000-4000-8000-000000000001', true);
set local role authenticated;

do $$
declare
  v_owner constant uuid := 'c2200000-0000-4000-8000-000000000001';
  v_other constant uuid := 'c2200000-0000-4000-8000-000000000002';
  v_request constant uuid := 'c2200000-0000-4000-8000-000000000004';
  v_legacy constant uuid := 'c2200000-0000-4000-8000-000000000005';
  v_noop constant uuid := 'c2200000-0000-4000-8000-000000000006';
  v_failed constant uuid := 'c2200000-0000-4000-8000-000000000007';
  v_categories constant jsonb := '{"campaigns":false,"deals":true,"payments":true,"community":true,"progression":true,"support":true}';
  v_saved record;
  v_replayed record;
  v_latest record;
begin
  select * into strict v_latest from public.get_my_notification_settings('creator');
  if v_latest.version <> 0 or v_latest.push_enabled or v_latest.email_enabled
      or v_latest.updated_at is not null or v_latest.category_preferences->>'campaigns' <> 'true' then
    raise exception 'notification defaults changed';
  end if;
  begin
    perform public.save_my_notification_settings_for_owner_web(v_other, 'creator', true, true, v_categories, 0, v_request);
    raise exception 'another account could save preferences';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_my_notification_settings_for_owner_web(v_owner, 'brand', true, true, v_categories, 0, v_request);
    raise exception 'an unauthorized role could save preferences';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.save_my_notification_settings_for_owner_web(v_owner, 'creator', true, true, v_categories, 0, v_failed);
    raise exception 'the fixture should roll back the transaction';
  exception when check_violation then null;
  end;
  select * into strict v_latest from public.get_my_notification_settings('creator');
  if v_latest.version <> 0 or v_latest.push_enabled or v_latest.email_enabled then
    raise exception 'a failed atomic save left partially updated notification settings';
  end if;

  select * into strict v_saved from public.save_my_notification_settings_for_owner_web(
    v_owner, 'creator', true, true, v_categories, 0, v_request);
  if v_saved.version <> 1 or not v_saved.push_enabled or not v_saved.email_enabled
      or v_saved.category_preferences <> v_categories then
    raise exception 'an atomic save did not write the complete requested state';
  end if;
  perform public.save_my_notification_email_preference_for_owner(v_owner, 'creator', false, 1, v_legacy);
  select * into strict v_replayed from public.save_my_notification_settings_for_owner_web(
    v_owner, 'creator', true, true, v_categories, 0, v_request);
  if row(v_replayed.push_enabled, v_replayed.email_enabled, v_replayed.category_preferences,
      v_replayed.version, v_replayed.updated_at) is distinct from
      row(v_saved.push_enabled, v_saved.email_enabled, v_saved.category_preferences,
      v_saved.version, v_saved.updated_at) then
    raise exception 'exact retry lost its original version and choices';
  end if;
  begin
    perform public.save_my_notification_settings_for_owner_web(v_owner, 'creator', true, false, v_categories, 0, v_request);
    raise exception 'the same request ID accepted different email consent';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_my_notification_settings_for_owner_web(v_owner, 'creator', true, false, v_categories, 1, v_noop);
    raise exception 'a new request replaced a newer choice';
  exception when raise_exception then
    if sqlerrm <> 'stale_notification_preferences' then raise; end if;
  end;

  select * into strict v_latest from public.get_my_notification_settings('creator');
  if v_latest.version <> 2 or not v_latest.push_enabled or v_latest.email_enabled
      or v_latest.category_preferences <> v_categories then
    raise exception 'retry replaced newer settings or legacy writes stopped interoperating';
  end if;
  select * into strict v_latest from public.save_my_notification_settings_for_owner_web(
    v_owner, 'creator', true, false, v_categories, 2, v_noop);
  if v_latest.version <> 2 then raise exception 'an unchanged save advanced the version'; end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c2200000-0000-4000-8000-000000000002', true);
do $$
declare
  v_owner constant uuid := 'c2200000-0000-4000-8000-000000000002';
  v_request constant uuid := 'c2200000-0000-4000-8000-000000000010';
  v_initial_categories constant jsonb := '{"campaigns":false,"deals":true,"payments":true,"support":true}';
  v_later_categories constant jsonb := '{"campaigns":true,"deals":false,"payments":true,"support":true}';
  v_legacy_categories constant jsonb := '{"campaigns":true,"deals":false,"payments":false,"support":true}';
  v_initial record;
  v_later record;
  v_replayed record;
  v_latest record;
  v_legacy_push record;
  v_legacy_email record;
begin
  select * into strict v_latest from public.get_my_notification_settings('brand');
  if v_latest.version is distinct from 0 or v_latest.push_enabled is distinct from false
    or v_latest.email_enabled is distinct from false or v_latest.updated_at is not null
    or v_latest.category_preferences is distinct from '{"campaigns":true,"deals":true,"payments":true,"support":true}'::jsonb then
    raise exception 'Brand notification defaults or category shape changed';
  end if;
  select * into strict v_initial from public.save_my_notification_settings_for_owner_web(
    v_owner,'brand',true,false,v_initial_categories,0,v_request);
  if v_initial.version is distinct from 1 or v_initial.push_enabled is distinct from true
    or v_initial.email_enabled is distinct from false or v_initial.category_preferences is distinct from v_initial_categories then
    raise exception 'Brand atomic save lost the first preferences';
  end if;
  select * into strict v_later from public.save_my_notification_settings_for_owner_web(
    v_owner,'brand',true,true,v_later_categories,1,gen_random_uuid());
  if v_later.version is distinct from 2 or v_later.push_enabled is distinct from true
    or v_later.email_enabled is distinct from true or v_later.category_preferences is distinct from v_later_categories then
    raise exception 'the second Brand edit did not persist its full state';
  end if;
  select * into strict v_replayed from public.save_my_notification_settings_for_owner_web(
    v_owner,'brand',true,false,v_initial_categories,0,v_request);
  select * into strict v_latest from public.get_my_notification_settings('brand');
  if v_replayed is distinct from v_initial or v_latest is distinct from v_later then
    raise exception 'the original Brand retry lost its receipt or changed the newer snapshot';
  end if;

  select * into strict v_legacy_push from public.save_my_notification_preferences_for_owner(
    v_owner,'brand',false,v_legacy_categories,2,gen_random_uuid());
  select * into strict v_legacy_email from public.get_my_notification_email_preference('brand');
  select * into strict v_latest from public.get_my_notification_settings('brand');
  if v_legacy_push.version is distinct from 3 or v_legacy_email.version is distinct from 3
    or v_legacy_email.email_enabled is distinct from true
    or v_latest.version is distinct from 3 or v_latest.push_enabled is distinct from false
    or v_latest.email_enabled is distinct from true or v_latest.category_preferences is distinct from v_legacy_categories then
    raise exception 'the Brand legacy push save did not share the version or preserve email consent';
  end if;
  select * into strict v_latest from public.save_my_notification_settings_for_owner_web(
    v_owner,'brand',false,false,v_legacy_categories,3,gen_random_uuid());
  if v_latest.version is distinct from 4 or v_latest.push_enabled is distinct from false
    or v_latest.email_enabled is distinct from false or v_latest.category_preferences is distinct from v_legacy_categories then
    raise exception 'the atomic writer could not continue from the legacy Brand version';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where request_id = 'c2200000-0000-4000-8000-000000000004'
        and details->>'email_enabled' = 'true') <> 1
      or (select count(*) from public.audit_events
      where request_id = 'c2200000-0000-4000-8000-000000000010'
        and details->>'role' = 'brand' and details->>'version' = '1') <> 1
      or exists (select 1 from public.audit_events where request_id in (
        'c2200000-0000-4000-8000-000000000006', 'c2200000-0000-4000-8000-000000000007'))
      or exists (select 1 from cosign_private.notification_preference_requests
        where request_id = 'c2200000-0000-4000-8000-000000000007') then
    raise exception 'incorrect atomic save audit or rollback';
  end if;
end;
$$;
rollback;
select 'web_notification_settings_conflict_response PASS' as result;

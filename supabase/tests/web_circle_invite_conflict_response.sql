-- Run after 20261113000300 in the disposable campaign migration chain.
begin;

-- Use a dedicated eligible synthetic owner. The shared chain intentionally
-- swaps rank ladders in other tests, so do not depend on another fixture's
-- Creator balance or Circle state.
insert into auth.users (id) values
  ('f0000000-0000-4000-8000-000000000098'),
  ('f0000000-0000-4000-8000-000000000099');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
  ('f1000000-0000-4000-8000-000000000098','creator','circle_policy_other',
   'Circle Policy Other','f0000000-0000-4000-8000-000000000098'),
  ('f1000000-0000-4000-8000-000000000099','creator','circle_policy_owner',
   'Circle Policy Owner','f0000000-0000-4000-8000-000000000099');
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('f0000000-0000-4000-8000-000000000098',
   'f1000000-0000-4000-8000-000000000098','complete'),
  ('f0000000-0000-4000-8000-000000000099',
   'f1000000-0000-4000-8000-000000000099','complete');
do $$
declare v_eligible_balance integer;
begin
  select max(credits_required) into v_eligible_balance
    from cosign_private.creator_rank_milestones
    where active and credits_required > 0;
  if v_eligible_balance is null then
    raise exception 'Circle invite-policy test requires active positive rank milestones';
  end if;
  insert into cosign_private.creator_credit_ledger_entries (
    entry_id, creator_user_id, entry_type, source_type, source_event_id, amount, reason_code
  ) values (
    'f2000000-0000-4000-8000-000000000099',
    'f0000000-0000-4000-8000-000000000099', 'award',
    'creator_profile_completed', 'f3000000-0000-4000-8000-000000000099',
    v_eligible_balance, 'test_circle_policy'
  );
  insert into cosign_private.creator_credit_ledger_events (entry_id, state, reason_code)
  values ('f2000000-0000-4000-8000-000000000099','posted','test_circle_policy');
end;
$$;

do $$
begin
  if has_function_privilege('anon',
        'public.update_creator_circle_invite_policy(uuid,text,text,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.update_creator_circle_invite_policy(uuid,text,text,uuid)', 'execute') then
    raise exception 'Circle invite-policy update grants are not restricted to signed-in users';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000099',true);
set role authenticated;
do $$
declare
  v_circle_id uuid;
  first_version integer;
  retry_version integer;
begin
  v_circle_id := public.create_creator_circle(
    'Policy Test Circle','shop',null,'A disposable invite-policy test.','public',
    'managers_only','f7000000-0000-4000-8000-000000000001');
  perform pg_catalog.set_config('cosign.test.circle_invite_policy',v_circle_id::text,true);

  first_version := public.update_creator_circle_invite_policy(
    v_circle_id, 'managers_only', 'members',
    'f7000000-0000-4000-8000-000000000002');
  retry_version := public.update_creator_circle_invite_policy(
    v_circle_id, 'managers_only', 'members',
    'f7000000-0000-4000-8000-000000000002');
  if first_version <> 2 or retry_version <> first_version then
    raise exception 'Circle invite-policy update retry was not idempotent';
  end if;
  if (select invite_policy from public.list_my_creator_circles()
      where circle_id = v_circle_id) <> 'members' then
    raise exception 'Circle invite policy did not update';
  end if;

  begin
    perform public.update_creator_circle_invite_policy(
      v_circle_id, 'managers_only', 'members',
      'f7000000-0000-4000-8000-000000000003');
    raise exception 'stale expected Circle policy was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'creator_circle_invite_policy_changed' then raise; end if;
  end;
  begin
    perform public.update_creator_circle_invite_policy(
      v_circle_id, 'members', 'unrestricted',
      'f7000000-0000-4000-8000-000000000004');
    raise exception 'unsupported Circle invite policy was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_circle_invite_policy' then raise; end if;
  end;
  begin
    perform public.update_creator_circle_invite_policy(
      v_circle_id, null, 'managers_only',
      'f7000000-0000-4000-8000-000000000006');
    raise exception 'null expected Circle policy was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_circle_invite_policy' then raise; end if;
  end;
  begin
    perform public.update_creator_circle_invite_policy(
      v_circle_id, 'members', null,
      'f7000000-0000-4000-8000-000000000007');
    raise exception 'null replacement Circle policy was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_circle_invite_policy' then raise; end if;
  end;
end;
$$;
\if :{?web_wallet_circle_checks}
savepoint web_circle_policy_fixture;
do $$
declare
  v_circle uuid := current_setting('cosign.test.circle_invite_policy')::uuid;
  v_start integer;
  v_changed integer;
  v_restored integer;
  v_request uuid := 'f7000000-0000-4000-8000-000000000011';
begin
  select circle_version into strict v_start from public.get_creator_circle_management_state(v_circle);
  v_changed := public.update_creator_circle_invite_policy_version_web(v_circle,v_start,'members','managers_only',v_request);
  v_restored := public.update_creator_circle_invite_policy_version_web(v_circle,v_changed,'managers_only','members',
    'f7000000-0000-4000-8000-000000000012');
  if v_changed <> v_start + 1 or v_restored <> v_changed + 1
    or public.update_creator_circle_invite_policy_version_web(v_circle,v_start,'members','managers_only',v_request) <> v_changed
    or not exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_request)
      where operation = 'update_invite_policy' and version = v_changed) then
    raise exception 'original versioned settings receipt changed after another owner action';
  end if;
  begin
    perform public.update_creator_circle_invite_policy_version_web(v_circle,v_start,'members','managers_only',
      'f7000000-0000-4000-8000-000000000013');
    raise exception 'a recycled invite setting allowed an obsolete version';
  exception when raise_exception then if sqlerrm <> 'creator_circle_invite_policy_changed' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000098',true);
  if exists (select 1 from public.get_my_creator_circle_management_receipt(v_circle,v_request)) then
    raise exception 'unrelated user read an invitation-setting receipt';
  end if;
end;
$$;
rollback to savepoint web_circle_policy_fixture;
release savepoint web_circle_policy_fixture;
select 'web_creator_circle_versioned_invite_policy PASS' as result;
\endif
reset role;

-- Audit tables remain inaccessible to the authenticated caller; verify them
-- from the disposable database owner after the RPC checks finish.
do $$
declare v_circle_id uuid := current_setting('cosign.test.circle_invite_policy')::uuid;
begin
  if (select invite_policy from public.creator_circles where id = v_circle_id) <> 'members' then
    raise exception 'Circle invite policy did not persist';
  end if;
  if (select count(*) from cosign_private.creator_circle_membership_events
      where circle_id = v_circle_id and request_id = 'f7000000-0000-4000-8000-000000000002'
        and action = 'invite_policy_updated') <> 1 then
    raise exception 'Circle policy retry created duplicate membership audit history';
  end if;
  if (select count(*) from public.audit_events
      where action = 'creator_circle_invite_policy_updated'
        and subject_id = v_circle_id
        and request_id = 'f7000000-0000-4000-8000-000000000002') <> 1 then
    raise exception 'Circle policy change was not audited exactly once';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub','f0000000-0000-4000-8000-000000000098',true);
set role authenticated;
do $$
begin
  begin
    perform public.update_creator_circle_invite_policy(
      current_setting('cosign.test.circle_invite_policy')::uuid,
      'members','managers_only','f7000000-0000-4000-8000-000000000005');
    raise exception 'non-owner changed Circle invite policy';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_circle_invite_policy_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

rollback;

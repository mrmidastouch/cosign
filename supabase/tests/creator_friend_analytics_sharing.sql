-- Run after migrations through 20260929061658 in an empty local database.
do $$
begin
  if has_table_privilege('authenticated','public.creator_friend_analytics_share_state','select')
    or has_table_privilege('authenticated','public.creator_friend_analytics_share_state','insert')
    or has_table_privilege('authenticated','cosign_private.creator_friend_analytics_share_actions','select')
    or has_function_privilege('anon','public.get_creator_friend_analytics_sharing(uuid)','execute')
    or has_function_privilege('anon','public.set_creator_friend_analytics_sharing(uuid,boolean,integer,uuid)','execute')
    or not has_function_privilege('authenticated','public.get_creator_friend_analytics_sharing(uuid)','execute')
    or not has_function_privilege('authenticated','public.set_creator_friend_analytics_sharing(uuid,boolean,integer,uuid)','execute') then
    raise exception 'friend analytics consent grants are incorrect';
  end if;
  if not (select relrowsecurity from pg_catalog.pg_class
      where oid='public.creator_friend_analytics_share_state'::regclass)
    or not (select relrowsecurity from pg_catalog.pg_class
      where oid='cosign_private.creator_friend_analytics_share_actions'::regclass) then
    raise exception 'friend analytics consent RLS is not enabled';
  end if;
end;
$$;

-- The preceding safety suite removes the original test friendship. Create a
-- fresh accepted connection so this test owns its exact fixture state.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare sent record;
begin
  select * into sent from public.send_creator_friend_request(
    'c1000000-0000-0000-0000-000000000042',
    'a2000000-0000-0000-0000-000000000001');
  if sent.state <> 'pending' then raise exception 'test friend request was not created'; end if;
  perform pg_catalog.set_config(
    'cosign.test.analytics_connection', sent.connection_id::text, false
  );
  perform pg_catalog.set_config(
    'cosign.test.analytics_connection_version', sent.version::text, false
  );
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000042',false);
set role authenticated;
do $$
declare accepted record;
begin
  select * into accepted from public.transition_creator_friend_connection(
    current_setting('cosign.test.analytics_connection')::uuid,
    'accept',
    current_setting('cosign.test.analytics_connection_version')::integer,
    'a2000000-0000-0000-0000-000000000002');
  if accepted.state <> 'accepted' then raise exception 'test friend connection was not accepted'; end if;
  perform pg_catalog.set_config(
    'cosign.test.analytics_connection_version', accepted.version::text, false
  );
end;
$$;
reset role;

-- Alice's consent is off by default; her opt-in is directed only to Bea.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare state record; enabled record; retry record;
begin
  select * into state from public.get_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042');
  if state.shared_by_me or state.shared_with_me or state.my_version <> 0
      or state.their_version <> 0 then
    raise exception 'friend analytics consent is not private by default';
  end if;

  select * into enabled from public.set_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042', true, 0,
    'a1000000-0000-0000-0000-000000000001');
  select * into retry from public.set_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042', true, 0,
    'a1000000-0000-0000-0000-000000000001');
  if not enabled.shared or enabled.version <> 1
      or retry.shared <> enabled.shared or retry.version <> enabled.version then
    raise exception 'share consent or exact retry failed';
  end if;

  begin
    perform * from public.set_creator_friend_analytics_sharing(
      'c1000000-0000-0000-0000-000000000042', false, 0,
      'a1000000-0000-0000-0000-000000000001');
    raise exception 'idempotency key accepted a changed payload';
  exception when unique_violation then
    if sqlerrm <> 'creator_friend_analytics_share_request_conflict' then raise; end if;
  end;

  begin
    perform * from public.set_creator_friend_analytics_sharing(
      'c1000000-0000-0000-0000-000000000042', false, 0,
      'a1000000-0000-0000-0000-000000000002');
    raise exception 'stale share version was accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'creator_friend_analytics_share_state_conflict' then raise; end if;
  end;

  select * into state from public.get_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042');
  if not state.shared_by_me or state.shared_with_me
      or state.my_version <> 1 or state.their_version <> 0 then
    raise exception 'friend sharing reader returned the wrong directed state';
  end if;

end;
$$;
reset role;

-- Bea can see only whether Alice has explicitly opted in for her; she cannot
-- change Alice's directed setting or read the private consent tables.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000042',false);
set role authenticated;
do $$
declare state record; own record;
begin
  select * into state from public.get_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000041');
  if state.shared_by_me is null or state.shared_by_me
      or not state.shared_with_me
      or state.my_version <> 0 or state.their_version <> 1 then
    raise exception 'recipient did not receive the correct consent state';
  end if;

  select * into own from public.set_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000041', true, 0,
    'a1000000-0000-0000-0000-000000000004');
  if not own.shared or own.version <> 1 then
    raise exception 'recipient cannot make a separate directed consent choice';
  end if;

end;
$$;
reset role;

-- Alice can later revoke consent; Bea sees the new state on the next read.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare disabled record;
begin
  select * into disabled from public.set_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042', false, 1,
    'a1000000-0000-0000-0000-000000000003');
  if disabled.shared or disabled.version <> 2 then
    raise exception 'creator could not revoke previously granted consent';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000042',false);
set role authenticated;
do $$
declare state record;
begin
  select * into state from public.get_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000041');
  if not state.shared_by_me or state.shared_with_me
      or state.my_version <> 1 or state.their_version <> 2 then
    raise exception 'revoked consent did not converge across friend profiles';
  end if;
end;
$$;
reset role;

-- Non-friends cannot query or create consent state.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000043',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_creator_friend_analytics_sharing(
      'c1000000-0000-0000-0000-000000000041')) <> 0 then
    raise exception 'non-friend read analytics consent state';
  end if;
  begin
    perform * from public.set_creator_friend_analytics_sharing(
      'c1000000-0000-0000-0000-000000000041', true, 0,
      'a1000000-0000-0000-0000-000000000005');
    raise exception 'non-friend changed analytics consent';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_friend_analytics_share_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Ending the friendship revokes both directions. A later friendship between
-- the same people must not revive consent from the prior relationship.
select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000041',false);
set role authenticated;
do $$
declare enabled record; removed record; sent record;
begin
  select * into enabled from public.set_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000042', true, 2,
    'a1000000-0000-0000-0000-000000000006');
  if not enabled.shared or enabled.version <> 3 then
    raise exception 'test could not enable consent before ending friendship';
  end if;
  select * into removed from public.transition_creator_friend_connection(
    current_setting('cosign.test.analytics_connection')::uuid,
    'remove',
    current_setting('cosign.test.analytics_connection_version')::integer,
    'a2000000-0000-0000-0000-000000000003');
  if removed.state <> 'removed' then
    raise exception 'friendship removal did not complete';
  end if;
  select * into sent from public.send_creator_friend_request(
    'c1000000-0000-0000-0000-000000000042',
    'a2000000-0000-0000-0000-000000000004');
  if sent.state <> 'pending' then
    raise exception 're-friend request did not start a new connection';
  end if;
  perform pg_catalog.set_config(
    'cosign.test.analytics_connection', sent.connection_id::text, false
  );
  perform pg_catalog.set_config(
    'cosign.test.analytics_connection_version', sent.version::text, false
  );
end;
$$;
reset role;

select set_config('request.jwt.claim.sub','c0000000-0000-0000-0000-000000000042',false);
set role authenticated;
do $$
declare accepted record; state record;
begin
  select * into accepted from public.transition_creator_friend_connection(
    current_setting('cosign.test.analytics_connection')::uuid,
    'accept',
    current_setting('cosign.test.analytics_connection_version')::integer,
    'a2000000-0000-0000-0000-000000000005');
  if accepted.state <> 'accepted' then raise exception 're-friend connection was not accepted'; end if;
  select * into state from public.get_creator_friend_analytics_sharing(
    'c1000000-0000-0000-0000-000000000041');
  if state.shared_by_me or state.shared_with_me
      or state.my_version <> 2 or state.their_version <> 4 then
    raise exception 'consent from a previous friendship was restored';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'creator_friend_analytics_sharing_revoked'
        and subject_type = 'creator_friend_analytics_share') < 2 then
    raise exception 'friendship end did not audit both consent revocations';
  end if;
end;
$$;

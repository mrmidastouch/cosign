-- Run after creator_featured_accounts.sql in the ordered disposable database.
begin;
do $$
begin
  if has_function_privilege('anon', 'public.set_my_creator_featured_accounts_web(uuid,bigint,uuid,uuid[])', 'execute') then
    raise exception 'anonymous featured-account wrapper execution is allowed';
  end if;
end $$;
select set_config('request.jwt.claim.sub', '51000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  p uuid := '52000000-0000-0000-0000-000000000001';
  a uuid := '53000000-0000-0000-0000-000000000001';
  b uuid := '53000000-0000-0000-0000-000000000002';
  before_revision bigint; first_revision bigint; next_revision bigint; replay_revision bigint; latest jsonb;
begin
  before_revision := (public.get_my_creator_account_settings(p)->>'profile_revision')::bigint;
  begin
    perform public.set_my_creator_featured_accounts_web(p, before_revision - 1, gen_random_uuid(), array[a]);
    raise exception 'stale featured edit unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'profile_changed' then raise; end if;
  end;
  begin
    perform public.set_my_creator_featured_accounts(p, before_revision - 1, gen_random_uuid(), array[a]);
    raise exception 'legacy RPC changed its conflict contract';
  exception when serialization_failure then
    if sqlerrm <> 'profile_changed' then raise; end if;
  end;
  first_revision := public.set_my_creator_featured_accounts_web(p, before_revision,
    'b3000000-0000-0000-0000-000000000001', array[a]);
  next_revision := public.set_my_creator_featured_accounts_web(p, first_revision,
    'b3000000-0000-0000-0000-000000000002', array[b]);
  replay_revision := public.set_my_creator_featured_accounts_web(p, before_revision,
    'b3000000-0000-0000-0000-000000000001', array[a]);
  latest := public.get_my_creator_account_settings(p);
  if replay_revision <> first_revision or (latest->>'profile_revision')::bigint <> next_revision
     or not exists (select 1 from jsonb_array_elements(latest->'connections') item
       where item->>'connection_id' = b::text and (item->>'is_featured')::boolean) then
    raise exception 'featured-account replay did not preserve the later selection';
  end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub', '51000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
begin
  begin
    perform public.set_my_creator_featured_accounts_web(
      '52000000-0000-0000-0000-000000000001', 4, gen_random_uuid(), array[]::uuid[]);
    raise exception 'another Creator changed featured accounts';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
rollback;
select 'web_featured_account_conflict_response PASS' as result;

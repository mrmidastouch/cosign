-- Run after the ordered migration suite on a disposable database.
begin;
do $$
begin
  if has_function_privilege('anon', 'public.complete_creator_onboarding_web(uuid,bigint,uuid)', 'execute')
     or has_function_privilege('anon', 'public.complete_brand_onboarding_web(uuid,bigint,uuid)', 'execute') then
    raise exception 'anonymous completion wrapper execution is allowed';
  end if;
end $$;

insert into auth.users (id) values
  ('b2000000-0000-0000-0000-000000000001'),
  ('b2000000-0000-0000-0000-000000000002');
select set_config('request.jwt.claim.sub', 'b2000000-0000-0000-0000-000000000001', false);
set role authenticated;
select public.begin_creator_signup('web_conflict_creator', 'Web Conflict Creator');
do $$
declare p uuid;
begin
  select profile_id into p from public.creator_accounts where user_id = auth.uid();
  insert into public.creator_onboarding_drafts (profile_id, owner_user_id)
    values (p, auth.uid());
  begin
    perform public.complete_creator_onboarding_web(p, 2, gen_random_uuid());
    raise exception 'stale Creator completion unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'onboarding_draft_changed' then raise; end if;
  end;
  begin
    perform public.complete_creator_onboarding(p, 2, gen_random_uuid());
    raise exception 'legacy Creator RPC did not preserve its conflict';
  exception when serialization_failure then
    if sqlerrm <> 'onboarding_draft_changed' then raise; end if;
  end;
end $$;
reset role;
select set_config('cosign.test.web_conflict_creator',
  (select profile_id::text from public.creator_accounts where user_id = 'b2000000-0000-0000-0000-000000000001'), false);

select set_config('request.jwt.claim.sub', 'b2000000-0000-0000-0000-000000000002', false);
set role authenticated;
select public.begin_brand_signup('web_conflict_brand', 'Web Conflict Brand');
do $$
declare p uuid;
begin
  select profile_id into p from public.brand_workspaces where created_by_user_id = auth.uid();
  insert into public.brand_onboarding_drafts (profile_id, owner_user_id)
    values (p, auth.uid());
  begin
    perform public.complete_brand_onboarding_web(p, 2, gen_random_uuid());
    raise exception 'stale Brand completion unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'onboarding_draft_changed' then raise; end if;
  end;
  begin
    perform public.complete_brand_onboarding(p, 2, gen_random_uuid());
    raise exception 'legacy Brand RPC did not preserve its conflict';
  exception when serialization_failure then
    if sqlerrm <> 'onboarding_draft_changed' then raise; end if;
  end;
  begin
    perform public.complete_creator_onboarding_web(
      current_setting('cosign.test.web_conflict_creator')::uuid,
      2, gen_random_uuid());
    raise exception 'cross-owner completion unexpectedly succeeded';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- The existing completed fixtures must still resolve an exact lost-response retry.
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000017', false);
set role authenticated;
do $$
declare p uuid;
begin
  select profile_id into p from public.creator_accounts where user_id = auth.uid();
  if public.complete_creator_onboarding_web(p, 1, '30000000-0000-0000-0000-000000000017') is distinct from p then
    raise exception 'Creator completion replay did not return its profile';
  end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000018', false);
set role authenticated;
do $$
declare p uuid;
begin
  select profile_id into p from public.brand_workspaces where created_by_user_id = auth.uid();
  if public.complete_brand_onboarding_web(p, 1, '30000000-0000-0000-0000-000000000019') is distinct from p then
    raise exception 'Brand completion replay did not return its profile';
  end if;
end $$;
reset role;
rollback;
select 'web_onboarding_conflict_response PASS' as result;

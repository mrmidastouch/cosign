-- Run after 20261113000500 on a disposable migration-chain database.
begin;

do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_discoverable_creators(uuid,text,text,timestamptz,uuid,integer)',
      'execute')
    or not has_function_privilege('authenticated',
      'public.list_brand_discoverable_creators(uuid,text,text,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'Creator discovery grants are wrong';
  end if;
end;
$$;

update public.profiles set published_at = now()
  where id = '10000000-0000-0000-0000-000000000002';
insert into auth.users (id) values
  ('b9500000-0000-4000-8000-000000000001'),
  ('b9500000-0000-4000-8000-000000000002');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'b9600000-0000-4000-8000-000000000001', 'creator',
  'scope_discovery_qa', 'Scope Discovery QA',
  'b9500000-0000-4000-8000-000000000002', now()
);
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values (
  'b9500000-0000-4000-8000-000000000002',
  'b9600000-0000-4000-8000-000000000001', 'complete'
);
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values (
  'b9600000-0000-4000-8000-000000000001', 'QA experience',
  array['ugc'], array['qa'], array['storytelling'], array[]::text[]
);
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  '20000000-0000-0000-0000-000000000001',
  'b9500000-0000-4000-8000-000000000001', 'editor'
);

select set_config('request.jwt.claim.sub',
  'b9500000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001', p_limit => 1
    );
    raise exception 'Unscoped Brand editor browsed Creator directory';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_discovery_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, updated_by_user_id
) values (
  '20000000-0000-0000-0000-000000000001',
  'b9500000-0000-4000-8000-000000000001', true,
  '00000000-0000-0000-0000-000000000002'
);

set local role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001', p_search => 'Scope Discovery QA'
    )) <> 1 then
    raise exception 'Scoped Brand editor could not browse Creator directory';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001', p_search => 'Scope Discovery QA'
    )) <> 1 then
    raise exception 'Brand owner lost Creator directory access';
  end if;
end;
$$;
reset role;
rollback;

select 'brand_creator_discovery_member_scope PASS' as result;

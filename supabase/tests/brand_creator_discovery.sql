-- Run last in the disposable campaign suite. Keep fixture changes isolated.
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
  ('00000000-0000-0000-0000-000000000090'),
  ('00000000-0000-0000-0000-000000000091'),
  ('00000000-0000-0000-0000-000000000092'),
  ('00000000-0000-0000-0000-000000000093');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values
  ('19000000-0000-0000-0000-000000000090', 'creator',
    'discovery_shop', 'Discovery Shop',
    '00000000-0000-0000-0000-000000000090', now()),
  ('19000000-0000-0000-0000-000000000091', 'creator',
    'discovery_ugc', 'Discovery UGC',
    '00000000-0000-0000-0000-000000000091', now()),
  ('19000000-0000-0000-0000-000000000092', 'creator',
    'discovery_hidden', 'Discovery Hidden',
    '00000000-0000-0000-0000-000000000092', null),
  ('19000000-0000-0000-0000-000000000093', 'creator',
    'discovery_incomplete', 'Discovery Incomplete',
    '00000000-0000-0000-0000-000000000093', now());
insert into public.creator_accounts (
  user_id, profile_id, onboarding_state
) values
  ('00000000-0000-0000-0000-000000000090',
    '19000000-0000-0000-0000-000000000090', 'complete'),
  ('00000000-0000-0000-0000-000000000091',
    '19000000-0000-0000-0000-000000000091', 'complete'),
  ('00000000-0000-0000-0000-000000000092',
    '19000000-0000-0000-0000-000000000092', 'complete'),
  ('00000000-0000-0000-0000-000000000093',
    '19000000-0000-0000-0000-000000000093', 'in_progress');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values
  ('19000000-0000-0000-0000-000000000090', 'Shop experience',
    array['tiktok_shop'], array['discovery_beauty'],
    array['storytelling', 'editing', 'voiceover'],
    array['https://example.test/secret-work']),
  ('19000000-0000-0000-0000-000000000091', 'UGC experience',
    array['ugc'], array['home'],
    array['editing', 'voiceover', 'storytelling'],
    array['https://example.test/other-work']),
  ('19000000-0000-0000-0000-000000000092', 'Hidden experience',
    array['ugc'], array['home'],
    array['editing', 'voiceover', 'storytelling'], array[]::text[]),
  ('19000000-0000-0000-0000-000000000093', 'Incomplete experience',
    array['ugc'], array['home'],
    array['editing', 'voiceover', 'storytelling'], array[]::text[]);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := '20000000-0000-0000-0000-000000000001';
  v_first record;
  v_second record;
begin
  if (select count(*) from public.list_brand_discoverable_creators(
      v_workspace, p_search => 'Discovery')) <> 2
    or (select count(*) from public.list_brand_discoverable_creators(
      v_workspace, p_campaign_type => 'ugc', p_search => 'Discovery')) <> 1
    or (select count(*) from public.list_brand_discoverable_creators(
      v_workspace, p_search => 'DISCOVERY_BEAUTY')) <> 1 then
    raise exception 'Creator publication, category, or niche search failed';
  end if;
  select * into v_first from public.list_brand_discoverable_creators(
    v_workspace, p_search => 'Discovery', p_limit => 1);
  select * into v_second from public.list_brand_discoverable_creators(
    v_workspace, p_search => 'Discovery',
    p_before_at => v_first.published_at,
    p_before_id => v_first.creator_profile_id, p_limit => 1);
  if v_first.creator_profile_id <> '19000000-0000-0000-0000-000000000091'
    or v_second.creator_profile_id <> '19000000-0000-0000-0000-000000000090'
    or v_second.creator_niches <> array['discovery_beauty']
    or pg_catalog.to_jsonb(v_first) ? 'owner_user_id'
    or pg_catalog.to_jsonb(v_first) ? 'work_example_urls'
    or pg_catalog.to_jsonb(v_first) ? 'provider_account_id' then
    raise exception 'Creator discovery cursor or public field boundary failed';
  end if;
  begin
    perform * from public.list_brand_discoverable_creators(
      v_workspace, p_limit => 51);
    raise exception 'unbounded Creator discovery accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_discovery_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_discoverable_creators(
      v_workspace, p_before_at => now());
    raise exception 'half a Creator discovery cursor accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_discovery_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_discoverable_creators(
      v_workspace, p_campaign_type => 'unknown');
    raise exception 'unknown Creator campaign type accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_creator_discovery_query' then raise; end if;
  end;
end;
$$;

-- A Creator, a revoked Brand member, and an unpublished Brand cannot list.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', true);
do $$
begin
  begin
    perform * from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001');
    raise exception 'Creator was admitted to Brand discovery';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_discovery_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
update public.brand_memberships set revoked_at = now()
  where workspace_id = '20000000-0000-0000-0000-000000000001'
    and user_id = '00000000-0000-0000-0000-000000000003';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001');
    raise exception 'revoked Brand member was admitted';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_discovery_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
update public.profiles set published_at = null
  where id = '10000000-0000-0000-0000-000000000002';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000002', true);
set local role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_discoverable_creators(
      '20000000-0000-0000-0000-000000000001');
    raise exception 'unpublished Brand was admitted';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_discovery_unavailable' then raise; end if;
  end;
end;
$$;
rollback;

select 'brand_creator_discovery PASS' as result;

-- Exercise the wrappers against the published profile fixtures from profile_editing.sql.
begin;
do $$
begin
  if has_function_privilege('anon', 'public.update_my_creator_profile_web(uuid,bigint,uuid,text,text,text,text,text,text[],text[],text[],text[])', 'execute')
     or has_function_privilege('anon', 'public.update_my_brand_profile_web(uuid,bigint,uuid,text,text,text,text,integer,text,text,text[],text)', 'execute') then
    raise exception 'anonymous wrapper execution grant exists';
  end if;
end $$;

select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare p record; latest record; first_revision bigint; second_revision bigint; replay_revision bigint;
begin
  select * into p from public.get_my_creator_profile_for_edit('21000000-0000-0000-0000-000000000001');
  begin
    perform public.update_my_creator_profile_web(p.profile_id, p.profile_revision - 1, gen_random_uuid(),
      p.handle, p.display_name, p.avatar_path, p.bio, p.experience, p.campaign_types, p.niches,
      p.creative_signature, p.work_example_urls);
    raise exception 'stale Creator save unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'profile_changed' then raise; end if;
  end;
  first_revision := public.update_my_creator_profile_web(p.profile_id, p.profile_revision,
    '30000000-0000-0000-0000-000000000201', p.handle, p.display_name, p.avatar_path,
    'First wrapper edit', p.experience, p.campaign_types, p.niches, p.creative_signature, p.work_example_urls);
  second_revision := public.update_my_creator_profile_web(p.profile_id, first_revision,
    '30000000-0000-0000-0000-000000000202', p.handle, p.display_name, p.avatar_path,
    'Newer wrapper edit', p.experience, p.campaign_types, p.niches, p.creative_signature, p.work_example_urls);
  replay_revision := public.update_my_creator_profile_web(p.profile_id, p.profile_revision,
    '30000000-0000-0000-0000-000000000201', p.handle, p.display_name, p.avatar_path,
    'First wrapper edit', p.experience, p.campaign_types, p.niches, p.creative_signature, p.work_example_urls);
  select * into latest from public.get_my_creator_profile_for_edit(p.profile_id);
  if replay_revision <> first_revision or latest.profile_revision <> second_revision or latest.bio <> 'Newer wrapper edit' then
    raise exception 'Creator replay changed the later profile';
  end if;
end $$;
reset role;

select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare p record; latest record; first_revision bigint; second_revision bigint; replay_revision bigint;
begin
  select * into p from public.get_my_brand_profile_for_edit('21000000-0000-0000-0000-000000000002');
  begin
    perform public.update_my_brand_profile_web(p.profile_id, p.profile_revision - 1, gen_random_uuid(),
      p.handle, p.display_name, p.avatar_path, p.website, p.years_in_business, p.industry,
      p.about, p.campaign_types, p.partnership_goal);
    raise exception 'stale Brand save unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm <> 'profile_changed' then raise; end if;
  end;
  first_revision := public.update_my_brand_profile_web(p.profile_id, p.profile_revision,
    '30000000-0000-0000-0000-000000000203', p.handle, p.display_name, p.avatar_path, p.website,
    p.years_in_business, p.industry, 'First wrapper edit', p.campaign_types, p.partnership_goal);
  second_revision := public.update_my_brand_profile_web(p.profile_id, first_revision,
    '30000000-0000-0000-0000-000000000204', p.handle, p.display_name, p.avatar_path, p.website,
    p.years_in_business, p.industry, 'Newer wrapper edit', p.campaign_types, p.partnership_goal);
  replay_revision := public.update_my_brand_profile_web(p.profile_id, p.profile_revision,
    '30000000-0000-0000-0000-000000000203', p.handle, p.display_name, p.avatar_path, p.website,
    p.years_in_business, p.industry, 'First wrapper edit', p.campaign_types, p.partnership_goal);
  select * into latest from public.get_my_brand_profile_for_edit(p.profile_id);
  if replay_revision <> first_revision or latest.profile_revision <> second_revision or latest.about <> 'Newer wrapper edit' then
    raise exception 'Brand replay changed the later profile';
  end if;
end $$;
reset role;
rollback;
select 'web_profile_conflict_response PASS' as result;

-- Exercise the wrappers against the published profile fixtures from profile_editing.sql.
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
declare p record;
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
end $$;
reset role;

select set_config('request.jwt.claim.sub', '20000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare p record;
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
end $$;
reset role;
select 'web_profile_conflict_response PASS' as result;

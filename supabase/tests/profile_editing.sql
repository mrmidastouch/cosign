-- Disposable PostgreSQL contract for published profile editing.
do $$
begin
  if has_function_privilege('anon',
      'public.get_my_creator_profile_for_edit(uuid)', 'execute')
      or has_function_privilege('anon',
        'public.get_my_brand_profile_for_edit(uuid)', 'execute')
      or has_function_privilege('anon',
        'public.update_my_creator_profile(uuid,bigint,uuid,text,text,text,text,text,text[],text[],text[],text[])',
        'execute')
      or has_function_privilege('anon',
        'public.update_my_brand_profile(uuid,bigint,uuid,text,text,text,text,integer,text,text,text[],text)',
        'execute') then
    raise exception 'anonymous profile editor execution grant exists';
  end if;
  if not has_function_privilege('authenticated',
      'public.update_my_creator_profile(uuid,bigint,uuid,text,text,text,text,text,text[],text[],text[],text[])',
      'execute')
      or not has_function_privilege('authenticated',
        'public.update_my_brand_profile(uuid,bigint,uuid,text,text,text,text,integer,text,text,text[],text)',
        'execute')
      or has_table_privilege('authenticated',
        'cosign_private.profile_update_requests', 'select')
      or has_column_privilege('authenticated', 'public.profiles',
        'profile_revision', 'select') then
    raise exception 'profile editor grants expose private state';
  end if;
end;
$$;

insert into auth.users (id) values
  ('20000000-0000-0000-0000-000000000001'),
  ('20000000-0000-0000-0000-000000000002'),
  ('20000000-0000-0000-0000-000000000003');

insert into public.profiles (
  id, kind, handle, display_name, avatar_path, bio, owner_user_id, published_at
) values
  ('21000000-0000-0000-0000-000000000001', 'creator', 'profile_creator',
   'Profile Creator', 'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
   'Original Creator bio', '20000000-0000-0000-0000-000000000001', now()),
  ('21000000-0000-0000-0000-000000000002', 'brand', 'profile_brand',
   'Profile Brand', 'brand-public-media/21000000-0000-0000-0000-000000000002/22000000-0000-0000-0000-000000000002.png',
   'Original Brand about', '20000000-0000-0000-0000-000000000002', now());

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('20000000-0000-0000-0000-000000000001',
  '21000000-0000-0000-0000-000000000001', 'complete');
insert into public.brand_workspaces (id, profile_id, created_by_user_id, contact_email)
values ('23000000-0000-0000-0000-000000000002',
  '21000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000002', 'team@brand.example');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('23000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000002', 'owner');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches,
  creative_signature, work_example_urls
) values (
  '21000000-0000-0000-0000-000000000001', 'Experienced', array['ugc'],
  array['beauty'], array['storytelling', 'editing', 'voiceover'],
  array['https://example.com/work-a', 'https://example.com/work-b',
    'https://example.com/work-c']
);
insert into public.brand_profile_details (
  profile_id, website, years_in_business, industry, about,
  campaign_types, partnership_goal
) values (
  '21000000-0000-0000-0000-000000000002', 'https://brand.example', 4,
  'Beauty', 'Original Brand about', array['ugc'], 'Find creative partners'
);
insert into public.profile_media_records (
  profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at
) values
  ('21000000-0000-0000-0000-000000000001', 'creator',
   '20000000-0000-0000-0000-000000000001', 'public-profile-media',
   'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg', now()),
  ('21000000-0000-0000-0000-000000000002', 'brand',
   '20000000-0000-0000-0000-000000000002', 'brand-public-media',
   'brand-public-media/21000000-0000-0000-0000-000000000002/22000000-0000-0000-0000-000000000002.png', now());
insert into cosign_private.brand_work_email_verifications (
  profile_id, owner_user_id, verified_email, verification_id
) values (
  '21000000-0000-0000-0000-000000000002',
  '20000000-0000-0000-0000-000000000002', 'team@brand.example',
  '24000000-0000-0000-0000-000000000002'
);

select set_config('request.jwt.claim.sub',
  '20000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_profile uuid := '21000000-0000-0000-0000-000000000001';
  v_revision bigint;
  v_editor record;
begin
  select * into v_editor from public.get_my_creator_profile_for_edit(v_profile);
  if v_editor.profile_id <> v_profile or v_editor.profile_revision <> 1
      or v_editor.handle <> 'profile_creator'
      or v_editor.creative_signature <> array['storytelling', 'editing', 'voiceover'] then
    raise exception 'creator editor did not load the owner profile';
  end if;

  v_revision := public.update_my_creator_profile(
    v_profile, 1, '30000000-0000-0000-0000-000000000001',
    'creator_updated', 'Creator Updated',
    'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
    'Updated Creator bio', 'Experienced with beauty', array['ugc', 'meta_ads'],
    array['beauty', 'skincare'], array['storytelling', 'editing', 'voiceover'],
    array['https://example.com/work-a', 'https://example.com/work-b',
      'https://example.com/work-c']
  );
  if v_revision <> 2 then raise exception 'creator revision did not advance'; end if;

  if public.update_my_creator_profile(
    v_profile, 1, '30000000-0000-0000-0000-000000000001',
    'creator_updated', 'Creator Updated',
    'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
    'Updated Creator bio', 'Experienced with beauty', array['ugc', 'meta_ads'],
    array['beauty', 'skincare'], array['storytelling', 'editing', 'voiceover'],
    array['https://example.com/work-a', 'https://example.com/work-b',
      'https://example.com/work-c']
  ) <> 2 then raise exception 'creator exact retry was not idempotent'; end if;

  begin
    perform public.update_my_creator_profile(
      v_profile, 1, '30000000-0000-0000-0000-000000000001',
      'creator_updated', 'Creator Updated',
      'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
      'Different payload', 'Experienced with beauty', array['ugc', 'meta_ads'],
      array['beauty', 'skincare'], array['storytelling', 'editing', 'voiceover'],
      array['https://example.com/work-a', 'https://example.com/work-b',
        'https://example.com/work-c']
    );
    raise exception 'creator accepted an idempotency key with a different payload';
  exception when invalid_parameter_value then
    if sqlerrm <> 'profile_update_request_reused' then raise; end if;
  end;

  begin
    perform public.update_my_creator_profile(
      v_profile, 1, '30000000-0000-0000-0000-000000000011',
      'creator_stale', 'Creator Updated',
      'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
      'Updated Creator bio', 'Experienced with beauty', array['ugc'],
      array['beauty'], array['storytelling', 'editing', 'voiceover'],
      array['https://example.com/work-a', 'https://example.com/work-b',
        'https://example.com/work-c']
    );
    raise exception 'creator accepted a stale profile revision';
  exception when serialization_failure then
    if sqlerrm <> 'profile_changed' then raise; end if;
  end;

  begin
    perform public.update_my_creator_profile(
      v_profile, 2, '30000000-0000-0000-0000-000000000012',
      'creator_updated', 'Creator Updated',
      'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000099.jpg',
      'Updated Creator bio', 'Experienced with beauty', array['ugc'],
      array['beauty'], array['storytelling', 'editing', 'voiceover'],
      array['https://example.com/work-a', 'https://example.com/work-b',
        'https://example.com/work-c']
    );
    raise exception 'creator selected unregistered media';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_profile_invalid' then raise; end if;
  end;

  begin
    perform public.update_my_creator_profile(
      v_profile, 2, '30000000-0000-0000-0000-000000000013',
      'creator_updated', 'Creator Updated',
      'public-profile-media/21000000-0000-0000-0000-000000000001/22000000-0000-0000-0000-000000000001.jpg',
      'Updated Creator bio', 'Experienced with beauty', array['ugc'],
      array['beauty'], array['storytelling', 'editing'],
      array['https://example.com/work-a', 'https://example.com/work-b',
        'https://example.com/work-c']
    );
    raise exception 'creator saved too few Creative Signature traits';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_profile_invalid' then raise; end if;
  end;

  if (select count(*) from public.get_my_brand_profile_for_edit(
      '21000000-0000-0000-0000-000000000002')) <> 0 then
    raise exception 'Creator read another role profile through the editor';
  end if;
  begin
    update public.profiles set handle = 'direct_write'
      where id = v_profile;
    raise exception 'authenticated user directly updated profile identity';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '20000000-0000-0000-0000-000000000002', false);
set role authenticated;
do $$
declare
  v_profile uuid := '21000000-0000-0000-0000-000000000002';
  v_revision bigint;
  v_editor record;
begin
  select * into v_editor from public.get_my_brand_profile_for_edit(v_profile);
  if v_editor.profile_id <> v_profile or v_editor.profile_revision <> 1
      or v_editor.contact_email <> 'team@brand.example'
      or not v_editor.work_email_verified then
    raise exception 'Brand editor did not load private contact verification state';
  end if;

  v_revision := public.update_my_brand_profile(
    v_profile, 1, '30000000-0000-0000-0000-000000000002',
    'brand_updated', 'Brand Updated',
    'brand-public-media/21000000-0000-0000-0000-000000000002/22000000-0000-0000-0000-000000000002.png',
    null, 0, 'Beauty', null, array['ugc', 'tiktok_shop'], null
  );
  if v_revision <> 2 then raise exception 'Brand revision did not advance'; end if;
  if (select workspace.contact_email from public.brand_workspaces workspace
      where workspace.profile_id = v_profile) <> 'team@brand.example' then
    raise exception 'ordinary profile save changed the verified work email';
  end if;
  select * into v_editor from public.get_my_brand_profile_for_edit(v_profile);
  if not v_editor.work_email_verified or v_editor.about is not null
      or v_editor.partnership_goal is not null
      or v_editor.profile_revision <> 2 then
    raise exception 'Brand optional fields or verification state did not persist';
  end if;

  begin
    perform public.update_my_brand_profile(
      v_profile, 2, '30000000-0000-0000-0000-000000000022',
      'brand_updated', 'Brand Updated',
      'brand-public-media/21000000-0000-0000-0000-000000000002/22000000-0000-0000-0000-000000000099.png',
      null, 0, 'Beauty', null, array['ugc'], null
    );
    raise exception 'Brand selected unregistered logo';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_profile_invalid' then raise; end if;
  end;

  begin
    perform public.update_my_brand_profile(
      v_profile, 2, '30000000-0000-0000-0000-000000000023',
      'brand_updated', 'Brand Updated',
      'brand-public-media/21000000-0000-0000-0000-000000000002/22000000-0000-0000-0000-000000000002.png',
      null, 0, 'Beauty', null, array['not_a_campaign'], null
    );
    raise exception 'Brand selected an unsupported campaign type';
  exception when invalid_parameter_value then
    if sqlerrm <> 'brand_profile_invalid' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where action =
      'creator_profile_updated' and subject_id =
      '21000000-0000-0000-0000-000000000001') <> 1
      or (select count(*) from public.audit_events where action =
        'brand_profile_updated' and subject_id =
        '21000000-0000-0000-0000-000000000002') <> 1 then
    raise exception 'profile update audit event was duplicated or missing';
  end if;
  if exists (
    select 1 from public.audit_events
    where action in ('creator_profile_updated', 'brand_profile_updated')
      and (details ? 'bio' or details ? 'about'
        or details::text ilike '%Updated Creator bio%')
  ) then
    raise exception 'profile audit event stored edited content';
  end if;
  if (select profile_revision from public.profiles
      where id = '21000000-0000-0000-0000-000000000001') <> 2
      or (select profile_revision from public.profiles
        where id = '21000000-0000-0000-0000-000000000002') <> 2 then
    raise exception 'published profile revision did not persist';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '20000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.get_my_creator_profile_for_edit(
      '21000000-0000-0000-0000-000000000001')) <> 0 then
    raise exception 'another user loaded a private editor record';
  end if;
  begin
    perform public.update_my_creator_profile(
      '21000000-0000-0000-0000-000000000001', 2,
      '30000000-0000-0000-0000-000000000099',
      'stolen_handle', 'Stolen Profile', null, null, 'Experienced',
      array['ugc'], array['beauty'], array['storytelling', 'editing', 'voiceover'],
      array['https://example.com/work-a', 'https://example.com/work-b',
        'https://example.com/work-c']);
    raise exception 'another user edited a Creator profile';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_profile_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  if (select count(*) from public.profiles
      where id = '21000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'published Creator profile stopped being public';
  end if;
end;
$$;
reset role;

select 'profile_editing PASS' as result;

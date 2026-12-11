-- Disposable regression for finalized Creator work-sample integrity.
do $$
begin
  if cosign_private.creator_work_example_urls_are_valid(array[
      'https://portfolio.example/work',
      'HTTPS://PORTFOLIO.EXAMPLE:443/work',
      'https://other.example/work'
    ]) then
    raise exception 'canonical duplicate work samples were accepted';
  end if;
  if cosign_private.creator_work_example_urls_are_valid(array[
      'https://example.com/work-a',
      'https://sample.example.com/work-b',
      'https://other.example/work-c'
    ]) then
    raise exception 'reserved example.com work sample was accepted';
  end if;
  if not cosign_private.creator_work_example_urls_are_valid(array[
      'https://portfolio.example/work-a',
      'https://portfolio.example/work-b',
      'https://other.example/work-c'
    ]) then
    raise exception 'distinct shareable Creator work samples were rejected';
  end if;
  if not cosign_private.valid_onboarding_url('https://example.com') then
    raise exception 'Creator-only rule changed Brand website URL validation';
  end if;
end;
$$;

-- The existing published test Creator exercises the profile-edit RPC. The
-- trigger must reject new canonical duplicates without leaking submitted URLs.
select set_config('request.jwt.claim.sub',
  '20000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_profile uuid := '21000000-0000-0000-0000-000000000001';
  v_editor record;
begin
  select * into v_editor from public.get_my_creator_profile_for_edit(v_profile);
  begin
    perform public.update_my_creator_profile(
      v_profile, v_editor.profile_revision,
      '30000000-0000-0000-0000-000000000040',
      v_editor.handle, v_editor.display_name, v_editor.avatar_path,
      v_editor.bio, v_editor.experience, v_editor.campaign_types,
      v_editor.niches, v_editor.creative_signature,
      array[
        'https://portfolio.example/work',
        'HTTPS://PORTFOLIO.EXAMPLE:443/work',
        'https://other.example/work'
      ]
    );
    raise exception 'profile editor accepted canonical duplicate samples';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_work_examples_invalid' then raise; end if;
  end;

  select * into v_editor from public.get_my_creator_profile_for_edit(v_profile);
  begin
    perform public.update_my_creator_profile(
      v_profile, v_editor.profile_revision,
      '30000000-0000-0000-0000-000000000041',
      v_editor.handle, v_editor.display_name, v_editor.avatar_path,
      v_editor.bio, v_editor.experience, v_editor.campaign_types,
      v_editor.niches, v_editor.creative_signature,
      array[
        'https://example.com/work-a',
        'https://sample.example.com/work-b',
        'https://other.example/work-c'
      ]
    );
    raise exception 'profile editor accepted reserved example.com samples';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_work_examples_invalid' then raise; end if;
  end;
end;
$$;
reset role;

-- A partial draft can retain duplicate sample input. Only the final profile
-- insert is guarded, and a rejected attempt leaves the private draft intact.
insert into auth.users (id)
values ('50000000-0000-0000-0000-000000000001');
select set_config('request.jwt.claim.sub',
  '50000000-0000-0000-0000-000000000001', false);
set role authenticated;
select set_config('cosign.test.creator_profile_id',
  public.begin_creator_signup('work_sample_guard', 'Work Sample Guard')::text,
  false);
insert into public.creator_onboarding_drafts (
  profile_id, owner_user_id, current_screen, work_example_urls
) values (
  current_setting('cosign.test.creator_profile_id')::uuid, auth.uid(),
  'CON-ONB-004', array['https://portfolio.example/work',
    'HTTPS://PORTFOLIO.EXAMPLE:443/work']
);
do $$
begin
  if (select work_example_urls from public.creator_onboarding_drafts
      where profile_id = current_setting('cosign.test.creator_profile_id')::uuid)
      <> array['https://portfolio.example/work',
        'HTTPS://PORTFOLIO.EXAMPLE:443/work'] then
    raise exception 'partial duplicate draft was not preserved';
  end if;
end;
$$;
update public.creator_onboarding_drafts set
  current_screen = 'CON-ONB-005', experience = 'Experienced',
  campaign_types = array['ugc'], niches = array['beauty'],
  creative_signature = array['storytelling', 'editing', 'voiceover'],
  work_example_urls = array[
    'https://portfolio.example/work',
    'HTTPS://PORTFOLIO.EXAMPLE:443/work',
    'https://other.example/work'
  ]
where profile_id = current_setting('cosign.test.creator_profile_id')::uuid;
reset role;

insert into public.creator_social_connections (
  creator_user_id, platform, provider_account_id, state, ownership_verified_at
) values (
  '50000000-0000-0000-0000-000000000001', 'instagram',
  'work-sample-guard-account', 'healthy', now()
);

select set_config('request.jwt.claim.sub',
  '50000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
declare
  v_profile uuid := current_setting('cosign.test.creator_profile_id')::uuid;
  v_revision bigint;
begin
  select revision into v_revision from public.creator_onboarding_drafts
    where profile_id = v_profile;
  begin
    perform public.complete_creator_onboarding(
      v_profile, v_revision, '30000000-0000-0000-0000-000000000042');
    raise exception 'completion RPC published canonical duplicate samples';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_work_examples_invalid' then raise; end if;
  end;
  if (select published_at from public.profiles where id = v_profile) is not null
      or not exists (select 1 from public.creator_onboarding_drafts
        where profile_id = v_profile and owner_user_id = auth.uid()) then
    raise exception 'failed completion changed publication or discarded draft';
  end if;

  update public.creator_onboarding_drafts set work_example_urls = array[
    'https://example.com/work-a',
    'https://sample.example.com/work-b',
    'https://other.example/work-c'
  ] where profile_id = v_profile;
  select revision into v_revision from public.creator_onboarding_drafts
    where profile_id = v_profile;
  begin
    perform public.complete_creator_onboarding(
      v_profile, v_revision, '30000000-0000-0000-0000-000000000043');
    raise exception 'completion RPC published reserved example.com samples';
  exception when invalid_parameter_value then
    if sqlerrm <> 'creator_work_examples_invalid' then raise; end if;
  end;
end;
$$;
reset role;

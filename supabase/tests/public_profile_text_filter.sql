-- New profiles use the actual signup, saved draft, completion and editor paths.
-- Proof records and contact details exist only in this rollback transaction.
begin;

create function pg_temp.edit_fixture_creator(p_profile uuid, p_revision bigint, p_request uuid,
  p_saved jsonb, p_field text, p_value text
) returns bigint language sql as $$
  select public.update_my_creator_profile(p_profile, p_revision, p_request,
    case when p_field = 'handle' then p_value else p_saved->>'handle' end,
    case when p_field = 'name' then p_value else p_saved->>'display_name' end,
    p_saved->>'avatar_path',
    case when p_field = 'bio' then p_value else p_saved->>'bio' end,
    case when p_field = 'experience' then p_value else p_saved->>'experience' end,
    case when p_field = 'campaign_types' then array['ugc', 'meta_ads']
      else array(select pg_catalog.jsonb_array_elements_text(p_saved->'campaign_types')) end,
    case when p_field = 'niches' then array[p_value]
      else array(select pg_catalog.jsonb_array_elements_text(p_saved->'niches')) end,
    case when p_field = 'signature' then array['editing', 'storytelling', p_value]
      else array(select pg_catalog.jsonb_array_elements_text(p_saved->'creative_signature')) end,
    case when p_field = 'url' then array[p_value, 'https://example.test/second', 'https://example.test/third']
      else array(select pg_catalog.jsonb_array_elements_text(p_saved->'work_example_urls')) end
  );
$$;

create function pg_temp.edit_fixture_brand(p_profile uuid, p_revision bigint, p_request uuid,
  p_saved jsonb, p_field text, p_value text
) returns bigint language sql as $$
  select public.update_my_brand_profile(p_profile, p_revision, p_request,
    case when p_field = 'handle' then p_value else p_saved->>'handle' end,
    case when p_field = 'name' then p_value else p_saved->>'display_name' end,
    p_saved->>'avatar_path',
    case when p_field = 'url' then p_value else p_saved->>'website' end,
    (p_saved->>'years_in_business')::integer,
    case when p_field = 'industry' then p_value else p_saved->>'industry' end,
    case when p_field = 'about' then p_value else p_saved->>'about' end,
    case when p_field = 'campaign_types' then array['ugc', 'meta_ads']
      else array(select pg_catalog.jsonb_array_elements_text(p_saved->'campaign_types')) end,
    case when p_field = 'goal' then p_value else p_saved->>'partnership_goal' end
  );
$$;
grant execute on function pg_temp.edit_fixture_creator(uuid,bigint,uuid,jsonb,text,text),
  pg_temp.edit_fixture_brand(uuid,bigint,uuid,jsonb,text,text) to authenticated;

create function pg_temp.profile_filter_fixture_state(p_creator uuid, p_brand uuid, p_workspace uuid)
returns jsonb language sql stable as $$
  select pg_catalog.jsonb_build_object(
    'profiles', (select pg_catalog.jsonb_agg(p order by p.id) from public.profiles p
      where p.id in (p_creator, p_brand)),
    'creator_account', (select pg_catalog.to_jsonb(a) from public.creator_accounts a where a.profile_id = p_creator),
    'workspace', (select pg_catalog.to_jsonb(w) from public.brand_workspaces w where w.id = p_workspace),
    'creator_details', (select pg_catalog.to_jsonb(d) from public.creator_profile_details d where d.profile_id = p_creator),
    'brand_details', (select pg_catalog.to_jsonb(d) from public.brand_profile_details d where d.profile_id = p_brand),
    'creator_draft', (select pg_catalog.to_jsonb(d) from public.creator_onboarding_drafts d where d.profile_id = p_creator),
    'brand_draft', (select pg_catalog.to_jsonb(d) from public.brand_onboarding_drafts d where d.profile_id = p_brand),
    'audits', (select count(*) from public.audit_events),
    'edit_receipts', (select count(*) from cosign_private.profile_update_requests)
  );
$$;

do $$
declare
  v_creator_owner constant uuid := 'd9100000-0000-4000-8000-000000000001';
  v_brand_owner constant uuid := 'd9100000-0000-4000-8000-000000000002';
  v_outsider constant uuid := 'd9100000-0000-4000-8000-000000000003';
  v_creator_block constant text := 'A ＣＲＥＡＴＯＲ---Filtered Phrase for local QA';
  v_brand_block constant text := 'A ＢＲＡＮＤ---Filtered Phrase for local QA';
  v_creator_history constant text := 'Creator receipt history phrase';
  v_brand_history constant text := 'Brand receipt history phrase';
  v_creator_handle constant text := 'public_filter_creator';
  v_brand_handle constant text := 'public_filter_brand';
  v_creator_corrected constant text := 'moderation_qa_creator';
  v_brand_corrected constant text := 'moderation_qa_brand';
  v_email constant text := 'brand-filtered-phrase@example.test';
  v_creator uuid;
  v_brand uuid;
  v_workspace uuid;
  v_logo text;
  v_before jsonb;
  v_audits bigint;
  v_creator_initial jsonb;
  v_brand_initial jsonb;
  v_creator_current jsonb;
  v_brand_current jsonb;
  v_creator_complete uuid := pg_catalog.gen_random_uuid();
  v_brand_complete uuid := pg_catalog.gen_random_uuid();
  v_creator_edit uuid := pg_catalog.gen_random_uuid();
  v_brand_edit uuid := pg_catalog.gen_random_uuid();
  v_revision integer;
  v_role text;
  v_field text;
  v_error text;
  v_detail text;
  v_hint text;
  v_signup record;
  v_after jsonb;
begin
  if exists (select 1 from cosign_private.public_profile_text_filter_rules)
      or not exists (select 1 from pg_catalog.pg_class
          where oid = 'cosign_private.public_profile_text_filter_rules'::regclass and relrowsecurity)
      or has_table_privilege('anon', 'cosign_private.public_profile_text_filter_rules', 'select,insert,update,delete')
      or has_table_privilege('authenticated', 'cosign_private.public_profile_text_filter_rules', 'select,insert,update,delete') then
    raise exception 'profile rules must ship empty and remain private';
  end if;
  insert into auth.users (id) values (v_creator_owner), (v_brand_owner), (v_outsider);
  insert into cosign_private.public_profile_text_filter_rules (profile_kind, phrase, approval_reference) values
    ('creator', 'creator filtered phrase', 'disposable profile QA'),
    ('brand', 'brand filtered phrase', 'disposable profile QA'),
    ('creator', 'meta ads', 'disposable profile QA'), ('brand', 'meta ads', 'disposable profile QA'),
    ('brand', '777 777', 'disposable private contact exclusion');

  select count(*) into v_audits from public.audit_events;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  set local role authenticated;
  for v_signup in select * from (values
      ('creator', v_creator_owner, 'creator_filtered_phrase', 'Allowed name'),
      ('creator', v_creator_owner, v_creator_handle, v_creator_block),
      ('brand', v_brand_owner, 'brand_filtered_phrase', 'Allowed name'),
      ('brand', v_brand_owner, v_brand_handle, v_brand_block)
    ) fixture(kind, owner_id, handle, display_name) loop
    perform set_config('request.jwt.claim.sub', v_signup.owner_id::text, true);
    begin
      if v_signup.kind = 'creator' then
        perform public.begin_creator_signup(v_signup.handle, v_signup.display_name);
      else
        perform public.begin_brand_signup(v_signup.handle, v_signup.display_name);
      end if;
      raise exception 'filtered initial % identity was accepted', v_signup.kind;
    exception when invalid_parameter_value then
      get stacked diagnostics v_detail = pg_exception_detail, v_hint = pg_exception_hint;
      if sqlerrm <> 'profile_public_identity_filtered'
          or coalesce(v_detail, '') <> '' or coalesce(v_hint, '') <> '' then raise; end if;
    end;
  end loop;
  reset role;
  if exists (select 1 from public.profiles where owner_user_id in (v_creator_owner, v_brand_owner))
      or exists (select 1 from public.creator_accounts where user_id = v_creator_owner)
      or exists (select 1 from public.brand_workspaces where created_by_user_id = v_brand_owner)
      or (select count(*) from public.audit_events) <> v_audits then
    raise exception 'failed identity creation left profile, role, workspace, or audit state';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  v_creator := public.begin_creator_signup(v_creator_handle, v_brand_block);
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  v_workspace := public.begin_brand_signup(v_brand_handle, v_creator_block);
  reset role;
  select profile_id into strict v_brand from public.brand_workspaces where id = v_workspace;
  v_logo := 'brand-public-media/' || v_brand::text || '/brand-filtered-phrase.png';
  insert into storage.objects (bucket_id, name, owner_id, metadata)
  values ('brand-public-media', v_brand::text || '/brand-filtered-phrase.png',
    v_brand_owner::text, '{"mimetype":"image/png"}'::jsonb);
  insert into public.profile_media_records (profile_id, profile_kind, owner_user_id, bucket_id, storage_path, verified_at)
  values (v_brand, 'brand', v_brand_owner, 'brand-public-media', v_logo, now());
  insert into cosign_private.brand_work_email_verifications (profile_id, owner_user_id, verified_email, verification_id)
  values (v_brand, v_brand_owner, v_email, pg_catalog.gen_random_uuid());
  insert into public.creator_social_connections (creator_user_id, platform, provider_account_id, state, ownership_verified_at)
  values (v_creator_owner, 'instagram', 'public-profile-filter-fixture', 'healthy', now());

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  insert into public.creator_onboarding_drafts (profile_id, owner_user_id, current_screen,
    bio, experience, campaign_types, niches, creative_signature, work_example_urls)
  values (v_creator, v_creator_owner, 'CON-ONB-005', v_creator_block, 'Experienced', array['ugc'],
    array['editing'], array['editing', 'storytelling', 'voiceover'],
    array['https://example.test/creator-filtered-phrase', 'https://example.test/second', 'https://example.test/third']);
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  insert into public.brand_onboarding_drafts (profile_id, owner_user_id, current_screen, logo_path,
    work_email, website, phone, years_in_business, industry, about, campaign_types, partnership_goal)
  values (v_brand, v_brand_owner, 'BR-ONB-003', v_logo, v_email,
    'https://example.test/brand-filtered-phrase', '+1 777 777 0000', 4, 'Consumer products',
    v_brand_block, array['ugc'], 'Find creative partners');
  reset role;

  -- Revision 1 blocks the profile bio/about. Revision 2 has a clean bio/about
  -- but blocks another public detail. Both revisions remain editable drafts.
  for v_revision in 1..2 loop
    v_before := pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace);
    set local role authenticated;
    perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
    begin
      perform public.complete_creator_onboarding(v_creator, v_revision, v_creator_complete);
      raise exception 'Creator published filtered draft revision %', v_revision;
    exception when invalid_parameter_value then
      if sqlerrm <> 'profile_public_content_filtered' then raise; end if;
    end;
    perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
    begin
      perform public.complete_brand_onboarding(v_brand, v_revision, v_brand_complete);
      raise exception 'Brand published filtered draft revision %', v_revision;
    exception when invalid_parameter_value then
      if sqlerrm <> 'profile_public_content_filtered' then raise; end if;
    end;
    reset role;
    if pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace) is distinct from v_before
        or v_before->'creator_details' is distinct from 'null'::jsonb
        or v_before->'brand_details' is distinct from 'null'::jsonb then
      raise exception 'blocked onboarding did not preserve unpublished profile, latest draft, workspace, or audit';
    end if;

    set local role authenticated;
    perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
    update public.creator_onboarding_drafts set bio = v_brand_block,
      experience = case when v_revision = 1 then v_creator_block else 'Experienced' end
    where profile_id = v_creator and revision = v_revision;
    if not found then raise exception 'Creator could not correct the saved draft'; end if;
    perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
    update public.brand_onboarding_drafts set about = v_creator_block,
      partnership_goal = case when v_revision = 1 then v_brand_block else 'Collaborate on creative work' end
    where profile_id = v_brand and revision = v_revision;
    if not found then raise exception 'Brand could not correct the saved draft'; end if;
    reset role;
  end loop;

  -- A late policy can invalidate a reserved identity before it goes public.
  insert into cosign_private.public_profile_text_filter_rules (profile_kind, phrase, approval_reference) values
    ('creator', 'public filter creator', 'disposable reserved-identity correction'),
    ('brand', 'public filter brand', 'disposable reserved-identity correction');

  v_before := pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace);
  set local role authenticated;
  for v_signup in select * from (values
      ('creator', v_creator_owner, v_creator, null::uuid, v_creator_handle, v_creator_corrected, v_brand_block, v_creator_complete),
      ('brand', v_brand_owner, v_brand, v_workspace, v_brand_handle, v_brand_corrected, v_creator_block, v_brand_complete)
    ) fixture(kind, owner_id, profile_id, workspace_id, old_handle, new_handle, display_name, completion_id) loop
    perform set_config('request.jwt.claim.sub', v_signup.owner_id::text, true);
    begin
      if v_signup.kind = 'creator' then
        perform public.complete_creator_onboarding(v_signup.profile_id, 3, v_signup.completion_id);
      else
        perform public.complete_brand_onboarding(v_signup.profile_id, 3, v_signup.completion_id);
      end if;
      raise exception 'a pre-rule identity bypassed final % publication screening', v_signup.kind;
    exception when invalid_parameter_value then
      if sqlerrm <> 'profile_public_identity_filtered' then raise; end if;
    end;
    begin
      perform public.update_my_onboarding_profile_identity(v_signup.profile_id, 1, v_signup.old_handle,
        v_signup.display_name, v_signup.workspace_id);
      raise exception 'unsafe replacement identity was accepted';
    exception when invalid_parameter_value then
      if sqlerrm <> 'profile_public_identity_filtered' then raise; end if;
    end;
    begin
      perform public.update_my_onboarding_profile_identity(v_signup.profile_id, 2, v_signup.new_handle,
        v_signup.display_name, v_signup.workspace_id);
      raise exception 'an inexact revision changed the unpublished identity';
    exception when serialization_failure then
      if sqlerrm <> 'onboarding_profile_identity_changed' then raise; end if;
    end;
    begin
      perform public.update_my_onboarding_profile_identity(v_signup.profile_id, 1, v_signup.new_handle,
        v_signup.display_name, pg_catalog.gen_random_uuid());
      raise exception 'wrong workspace changed an unpublished identity';
    exception when insufficient_privilege then
      if sqlerrm <> 'onboarding_profile_identity_unavailable' then raise; end if;
    end;
    perform set_config('request.jwt.claim.sub', v_outsider::text, true);
    begin
      perform public.update_my_onboarding_profile_identity(v_signup.profile_id, 1, v_signup.new_handle,
        v_signup.display_name, v_signup.workspace_id);
      raise exception 'unrelated actor changed an unpublished identity';
    exception when insufficient_privilege then
      if sqlerrm <> 'onboarding_profile_identity_unavailable' then raise; end if;
    end;
  end loop;
  reset role;
  if pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace) is distinct from v_before then
    raise exception 'blocked identity operations changed draft, profile, receipt, workspace, or audit';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  if public.update_my_onboarding_profile_identity(v_creator, 1, v_creator_corrected, v_brand_block) is distinct from 2 then
    raise exception 'Creator could not correct the reserved identity';
  end if;
  if public.update_my_onboarding_profile_identity(v_creator, 1, v_creator_corrected, v_brand_block) is distinct from 2 then
    raise exception 'exact Creator identity correction did not replay';
  end if;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  if public.update_my_onboarding_profile_identity(v_brand, 1, v_brand_corrected, v_creator_block, v_workspace) is distinct from 2 then
    raise exception 'Brand could not correct the reserved identity';
  end if;
  if public.update_my_onboarding_profile_identity(v_brand, 1, v_brand_corrected, v_creator_block, v_workspace) is distinct from 2 then
    raise exception 'exact Brand identity correction did not replay';
  end if;
  reset role;
  v_after := pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace);
  if (v_after - array['profiles', 'audits']) is distinct from (v_before - array['profiles', 'audits'])
      or (v_after->>'audits')::bigint is distinct from (v_before->>'audits')::bigint + 2
      or (select count(*) from public.audit_events where action = 'onboarding_profile_identity_updated'
        and subject_id in (v_creator, v_brand) and details = '{"revision":2}'::jsonb) <> 2
      or exists (select 1 from public.profiles where id in (v_creator, v_brand)
        and (published_at is not null or profile_revision <> 2)) then
    raise exception 'identity correction changed a draft or added a replay/content audit';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform public.complete_creator_onboarding(v_creator, 3, v_creator_complete);
    raise exception 'unrelated actor completed Creator onboarding';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_profile_unavailable' then raise; end if;
  end;
  begin
    perform public.complete_brand_onboarding(v_brand, 3, v_brand_complete);
    raise exception 'unrelated actor completed Brand onboarding';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_profile_unavailable' then raise; end if;
  end;

  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  if public.complete_creator_onboarding(v_creator, 3, v_creator_complete) is distinct from v_creator then
    raise exception 'Creator corrected draft could not complete';
  end if;
  select pg_catalog.to_jsonb(profile) into strict v_creator_initial from public.get_my_creator_profile_for_edit(v_creator) profile;
  if v_creator_initial->>'bio' is distinct from v_brand_block
      or v_creator_initial->>'display_name' is distinct from v_brand_block
      or v_creator_initial->>'handle' is distinct from v_creator_corrected
      or v_creator_initial->'work_example_urls'->>0 is distinct from 'https://example.test/creator-filtered-phrase' then
    raise exception 'Creator publication changed role-scoped text or excluded work URL';
  end if;
  if pg_temp.edit_fixture_creator(v_creator, 2, v_creator_edit, v_creator_initial, 'bio', v_creator_history) is distinct from 3 then
    raise exception 'Creator historical edit did not commit';
  end if;

  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  if public.complete_brand_onboarding(v_brand, 3, v_brand_complete) is distinct from v_brand then
    raise exception 'Brand corrected draft could not complete';
  end if;
  select pg_catalog.to_jsonb(profile) into strict v_brand_initial from public.get_my_brand_profile_for_edit(v_brand) profile;
  if v_brand_initial->>'about' is distinct from v_creator_block
      or v_brand_initial->>'display_name' is distinct from v_creator_block
      or v_brand_initial->>'handle' is distinct from v_brand_corrected
      or v_brand_initial->>'contact_email' is distinct from v_email
      or v_brand_initial->>'avatar_path' is distinct from v_logo then
    raise exception 'Brand publication changed role-scoped text or excluded proof fields';
  end if;
  if pg_temp.edit_fixture_brand(v_brand, 2, v_brand_edit, v_brand_initial, 'about', v_brand_history) is distinct from 3 then
    raise exception 'Brand historical edit did not commit';
  end if;
  reset role;

  insert into cosign_private.public_profile_text_filter_rules (profile_kind, phrase, approval_reference) values
    ('creator', 'creator receipt history phrase', 'disposable exact-replay QA'),
    ('brand', 'brand receipt history phrase', 'disposable exact-replay QA'),
    ('creator', 'brand filtered phrase', 'disposable historical display-name QA'),
    ('brand', 'creator filtered phrase', 'disposable historical display-name QA');

  v_before := pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  if public.complete_creator_onboarding(v_creator, 3, v_creator_complete) is distinct from v_creator then
    raise exception 'new rules changed the existing Creator completion receipt';
  end if;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  if public.complete_brand_onboarding(v_brand, 3, v_brand_complete) is distinct from v_brand then
    raise exception 'new rules changed the existing Brand completion receipt';
  end if;
  reset role;
  if pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace) is distinct from v_before then
    raise exception 'completion retries changed profile or receipt state';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  select pg_catalog.to_jsonb(profile) into strict v_creator_current from public.get_my_creator_profile_for_edit(v_creator) profile;
  if pg_temp.edit_fixture_creator(v_creator, 3, pg_catalog.gen_random_uuid(), v_creator_current,
      'url', 'https://example.test/creator-filtered-phrase/edited') is distinct from 4 then
    raise exception 'new Creator work URL failed with unchanged pre-rule public text';
  end if;
  select pg_catalog.to_jsonb(profile) into strict v_creator_current from public.get_my_creator_profile_for_edit(v_creator) profile;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  select pg_catalog.to_jsonb(profile) into strict v_brand_current from public.get_my_brand_profile_for_edit(v_brand) profile;
  if pg_temp.edit_fixture_brand(v_brand, 3, pg_catalog.gen_random_uuid(), v_brand_current,
      'url', 'https://example.test/brand-filtered-phrase/edited') is distinct from 4 then
    raise exception 'new Brand website failed with unchanged pre-rule public text';
  end if;
  select pg_catalog.to_jsonb(profile) into strict v_brand_current from public.get_my_brand_profile_for_edit(v_brand) profile;
  reset role;
  if v_creator_current->>'bio' is distinct from v_creator_history
      or v_brand_current->>'about' is distinct from v_brand_history then
    raise exception 'unrelated edit rewrote historical public text';
  end if;

  v_before := pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace);
  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  if pg_temp.edit_fixture_creator(v_creator, 2, v_creator_edit, v_creator_initial, 'bio', v_creator_history) is distinct from 3 then
    raise exception 'Creator edit lost exact receipt after the newer edit and rule';
  end if;
  begin
    perform public.update_my_onboarding_profile_identity(v_creator, 4, 'published_creator_attempt', 'Safe new identity');
    raise exception 'unpublished identity RPC changed a published Creator profile';
  exception when insufficient_privilege then
    if sqlerrm <> 'onboarding_profile_identity_unavailable' then raise; end if;
  end;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  if pg_temp.edit_fixture_brand(v_brand, 2, v_brand_edit, v_brand_initial, 'about', v_brand_history) is distinct from 3 then
    raise exception 'Brand edit lost exact receipt after the newer edit and rule';
  end if;
  begin
    perform public.update_my_onboarding_profile_identity(v_brand, 4, 'published_brand_attempt', 'Safe new identity', v_workspace);
    raise exception 'unpublished identity RPC changed a published Brand profile';
  exception when insufficient_privilege then
    if sqlerrm <> 'onboarding_profile_identity_unavailable' then raise; end if;
  end;

  foreach v_role in array array['creator', 'brand'] loop
    perform set_config('request.jwt.claim.sub', case v_role when 'creator' then v_creator_owner else v_brand_owner end::text, true);
    foreach v_field in array case v_role when 'creator' then
        array['handle', 'name', 'bio', 'experience', 'niches', 'signature', 'campaign_types'] else
        array['handle', 'name', 'about', 'industry', 'goal', 'campaign_types'] end loop
      v_error := case when v_field in ('handle', 'name') then 'profile_public_identity_filtered'
        else 'profile_public_content_filtered' end;
      begin
        if v_role = 'creator' then
          perform pg_temp.edit_fixture_creator(v_creator, 4, pg_catalog.gen_random_uuid(), v_creator_current, v_field,
            case when v_field = 'handle' then 'creator_filtered_phrase' else v_creator_block end);
        else
          perform pg_temp.edit_fixture_brand(v_brand, 4, pg_catalog.gen_random_uuid(), v_brand_current, v_field,
            case when v_field = 'handle' then 'brand_filtered_phrase' else v_brand_block end);
        end if;
        raise exception 'published % edit accepted filtered %', v_role, v_field;
      exception when invalid_parameter_value then
        get stacked diagnostics v_detail = pg_exception_detail, v_hint = pg_exception_hint;
        if sqlerrm <> v_error or coalesce(v_detail, '') <> '' or coalesce(v_hint, '') <> '' then raise; end if;
      end;
    end loop;
  end loop;

  perform set_config('request.jwt.claim.sub', v_outsider::text, true);
  begin
    perform pg_temp.edit_fixture_creator(v_creator, 4, pg_catalog.gen_random_uuid(), v_creator_current, 'bio', v_creator_block);
    raise exception 'unrelated editor reached Creator moderation';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_profile_unavailable' then raise; end if;
  end;
  begin
    perform pg_temp.edit_fixture_brand(v_brand, 4, pg_catalog.gen_random_uuid(), v_brand_current, 'about', v_brand_block);
    raise exception 'unrelated editor reached Brand moderation';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_profile_unavailable' then raise; end if;
  end;
  reset role;
  if pg_temp.profile_filter_fixture_state(v_creator, v_brand, v_workspace) is distinct from v_before then
    raise exception 'blocked or replayed edit changed profile, details, workspace, draft, audit, or receipt';
  end if;

  set local role authenticated;
  perform set_config('request.jwt.claim.sub', v_creator_owner::text, true);
  if pg_temp.edit_fixture_creator(v_creator, 4, pg_catalog.gen_random_uuid(), v_creator_current,
      'bio', 'Creator filtered phrases are mentioned in plural') is distinct from 5 then
    raise exception 'Creator whole-phrase boundary rejected the corrected edit';
  end if;
  perform set_config('request.jwt.claim.sub', v_brand_owner::text, true);
  if pg_temp.edit_fixture_brand(v_brand, 4, pg_catalog.gen_random_uuid(), v_brand_current,
      'about', 'Brand filtered phrases are mentioned in plural') is distinct from 5 then
    raise exception 'Brand whole-phrase boundary rejected the corrected edit';
  end if;
  reset role;
end;
$$;

rollback;
select 'public_profile_text_filter PASS' as result;

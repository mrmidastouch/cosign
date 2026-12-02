begin;

insert into auth.users (id) values
  ('c1500000-0000-4000-8000-000000000001'),
  ('c1500000-0000-4000-8000-000000000002'),
  ('c1500000-0000-4000-8000-000000000003');

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000001', true);
select public.begin_brand_signup('pinned_photo_brand', 'Pinned Photo Brand');
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000002', true);
select public.begin_creator_signup('pinned_photo_creator', 'Pinned Photo Creator');
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000003', true);
select public.begin_creator_signup('pinned_photo_applicant', 'Pinned Photo Applicant');
reset role;
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000001', true);

do $$
declare
  v_brand uuid := 'c1500000-0000-4000-8000-000000000001';
  v_creator uuid := 'c1500000-0000-4000-8000-000000000002';
  v_applicant uuid := 'c1500000-0000-4000-8000-000000000003';
  v_campaign uuid := 'c1500000-0000-4000-8000-000000000004';
  v_application uuid := 'c1500000-0000-4000-8000-000000000005';
  v_deal uuid := 'c1500000-0000-4000-8000-000000000006';
  v_workspace uuid;
  v_names text[];
begin
  select id into strict v_workspace from public.brand_workspaces where created_by_user_id = v_brand;
  update public.profiles set published_at = now() where owner_user_id = v_brand;
  insert into public.campaigns
    (id, brand_workspace_id, kind, visibility, state, latest_version, created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'tiktok_shop', 'public', 'draft', 3, v_brand, gen_random_uuid());
  insert into public.campaign_versions (campaign_id, version, kind)
    select v_campaign, version, 'tiktok_shop' from generate_series(1, 3) as version;
  insert into public.campaign_shop_details (campaign_id, version)
    select v_campaign, version from generate_series(1, 3) as version;
  select array_agg(v_campaign::text || '/c1500000-0000-4000-8000-00000000001' || version || '.png' order by version)
    into v_names from generate_series(1, 5) as version;
  insert into storage.objects (bucket_id, name, owner_id, metadata)
    select 'campaign-shop-media', name, v_brand::text, '{"mimetype":"image/png"}'
    from unnest(v_names) as name;
  insert into public.campaign_shop_media_records
    (campaign_id, owner_user_id, storage_path, registration_request_id)
    select v_campaign, v_brand, 'campaign-shop-media/' || name, gen_random_uuid()
    from unnest(v_names) as name;
  -- Version one is deliberately inserted out of position and filename order.
  insert into public.campaign_shop_images (campaign_id, version, position, storage_path) values
    (v_campaign, 1, 7, 'campaign-shop-media/' || v_names[5]),
    (v_campaign, 1, 3, 'campaign-shop-media/' || v_names[1]),
    (v_campaign, 1, 1, 'campaign-shop-media/' || v_names[4]),
    (v_campaign, 2, 1, 'campaign-shop-media/' || v_names[2]),
    (v_campaign, 3, 1, 'campaign-shop-media/' || v_names[3]);
  update public.campaigns set state = 'published', published_at = now(), published_version = 1
    where id = v_campaign;

  insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    select v_application, v_campaign, 1, user_id, profile_id, 'accepted'
    from public.creator_accounts where user_id = v_creator;
  insert into public.campaign_applications (campaign_id, campaign_version, creator_user_id, creator_profile_id)
    select v_campaign, 1, user_id, profile_id from public.creator_accounts where user_id = v_applicant;
  insert into public.deals
    (id, application_id, campaign_id, campaign_version, brand_workspace_id, creator_user_id, creator_profile_id, accepted_by_user_id)
    select v_deal, v_application, v_campaign, 1, v_workspace, user_id, profile_id, v_brand
    from public.creator_accounts where user_id = v_creator;
  update public.campaigns set published_version = 2 where id = v_campaign;

  if has_function_privilege('anon', 'cosign_private.can_read_creator_deal_shop_photo(text)', 'execute')
    or has_function_privilege('anon', 'public.get_creator_deal_workspace(uuid)', 'execute') then
    raise exception 'pinned photo permission is callable by the anonymous role';
  end if;
  perform set_config('cosign.test.shop_photo_campaign', v_campaign::text, true);
  perform set_config('cosign.test.shop_photo_deal', v_deal::text, true);
  perform set_config('cosign.test.shop_photo_pinned_names', array[v_names[1],v_names[4],v_names[5]]::text, true);
  perform set_config('cosign.test.shop_photo_manifest', jsonb_build_array(
    jsonb_build_object('position',1,'storage_path','campaign-shop-media/' || v_names[4]),
    jsonb_build_object('position',3,'storage_path','campaign-shop-media/' || v_names[1]),
    jsonb_build_object('position',7,'storage_path','campaign-shop-media/' || v_names[5])
  )::text, true);
  perform set_config('cosign.test.shop_photo_public', v_names[2], true);
end;
$$;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000002', true);
do $$
declare
  v_deal uuid := current_setting('cosign.test.shop_photo_deal')::uuid;
  v_pinned_names text[] := current_setting('cosign.test.shop_photo_pinned_names')::text[];
  v_public text := current_setting('cosign.test.shop_photo_public');
  v_workspace record;
begin
  select * into strict v_workspace from public.get_creator_deal_workspace(v_deal);
  if v_workspace.deal_id is distinct from v_deal
    or v_workspace.campaign_id is distinct from current_setting('cosign.test.shop_photo_campaign')::uuid
    or v_workspace.campaign_version is distinct from 1 or v_workspace.campaign_type is distinct from 'tiktok_shop'
    or v_workspace.shop_images is distinct from current_setting('cosign.test.shop_photo_manifest')::jsonb then
    raise exception 'the exact Creator deal did not expose its ordered original Shop manifest after republication';
  end if;
  if (select array_agg(name order by name) from storage.objects
      where bucket_id = 'campaign-shop-media'
        and name like current_setting('cosign.test.shop_photo_campaign') || '/%')
    is distinct from array(select name from unnest(array_append(v_pinned_names,v_public)) name order by name)
  then
    raise exception 'Creator could not read both the accepted photos and the live gallery only';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000003', true);
do $$
begin
  if (select array_agg(name order by name) from storage.objects
      where bucket_id = 'campaign-shop-media'
        and name like current_setting('cosign.test.shop_photo_campaign') || '/%')
    is distinct from array[current_setting('cosign.test.shop_photo_public')]
  then
    raise exception 'unaccepted applicant could read a private Shop photo';
  end if;
  begin
    perform * from public.get_creator_deal_workspace(current_setting('cosign.test.shop_photo_deal')::uuid);
    raise exception 'an unaccepted applicant opened the Creator deal manifest';
  exception when insufficient_privilege then
    if sqlerrm <> 'creator_deal_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub', '', true);
set local role anon;
do $$
begin
  if (select array_agg(name) from storage.objects
      where bucket_id = 'campaign-shop-media'
        and name like current_setting('cosign.test.shop_photo_campaign') || '/%')
    is distinct from array[current_setting('cosign.test.shop_photo_public')]
  then
    raise exception 'public Shop image visibility changed';
  end if;
end;
$$;
reset role;

update public.campaigns set state = 'filled_or_closed', application_intake = 'closed'
where id = current_setting('cosign.test.shop_photo_campaign')::uuid;

set local role authenticated;
select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000002', true);
do $$
declare
  v_deal uuid := current_setting('cosign.test.shop_photo_deal')::uuid;
  v_workspace record;
begin
  select * into strict v_workspace from public.get_creator_deal_workspace(v_deal);
  if v_workspace.campaign_version is distinct from 1
    or v_workspace.shop_images is distinct from current_setting('cosign.test.shop_photo_manifest')::jsonb then
    raise exception 'closing the listing changed the original Shop manifest or its stored positions';
  end if;
  if (select array_agg(name order by name) from storage.objects
      where bucket_id = 'campaign-shop-media'
        and name like current_setting('cosign.test.shop_photo_campaign') || '/%')
    is distinct from current_setting('cosign.test.shop_photo_pinned_names')::text[]
  then
    raise exception 'the closed listing did not preserve only the accepted photos for its Creator';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub', 'c1500000-0000-4000-8000-000000000003', true);
do $$
begin
  if exists (select 1 from storage.objects where bucket_id = 'campaign-shop-media'
      and name like current_setting('cosign.test.shop_photo_campaign') || '/%') then
    raise exception 'an unaccepted applicant retained Shop photos after listing closure';
  end if;
end;
$$;

rollback;

select 'creator_deal_pinned_shop_photos PASS' as result;

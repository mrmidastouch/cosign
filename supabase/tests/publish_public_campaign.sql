-- Run after all earlier campaign tests in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.publish_public_campaign(uuid,integer,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.publish_public_campaign(uuid,integer,uuid)', 'execute')
      or has_table_privilege('authenticated',
        'cosign_private.campaign_publish_requests', 'select') then
    raise exception 'campaign publication grants are wrong';
  end if;
  if not exists (
    select 1 from pg_catalog.pg_tables
    where schemaname = 'cosign_private'
      and tablename = 'campaign_publish_requests' and rowsecurity
  ) then raise exception 'campaign publish requests lack RLS'; end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_workspace uuid;
  v_shop uuid;
  v_second_shop uuid;
  v_ugc uuid;
  v_meta uuid;
  v_private uuid;
  v_incomplete uuid;
  v_name text;
  v_paths text[];
  v_prefix text;
  v_campaign uuid;
begin
  select w.id into v_workspace from public.brand_workspaces w
    join public.profiles p on p.id = w.profile_id
    where p.handle = 'verified_email_brand';
  if v_workspace is null then raise exception 'verified Brand fixture missing'; end if;
  v_shop := public.create_campaign_draft(v_workspace, 'tiktok_shop',
    'public', '91000000-0000-0000-0000-000000000001');
  v_second_shop := public.create_campaign_draft(v_workspace, 'tiktok_shop',
    'public', '91000000-0000-0000-0000-000000000002');
  v_ugc := public.create_campaign_draft(v_workspace, 'ugc',
    'public', '91000000-0000-0000-0000-000000000003');
  v_meta := public.create_campaign_draft(v_workspace, 'meta_ads',
    'public', '91000000-0000-0000-0000-000000000004');
  v_private := public.create_campaign_draft(v_workspace, 'ugc',
    'invite_only', '91000000-0000-0000-0000-000000000005');
  v_incomplete := public.create_campaign_draft(v_workspace, 'ugc',
    'public', '91000000-0000-0000-0000-000000000006');
  perform set_config('cosign.test.publish_shop', v_shop::text, false);
  perform set_config('cosign.test.publish_second_shop', v_second_shop::text, false);
  perform set_config('cosign.test.publish_ugc', v_ugc::text, false);
  perform set_config('cosign.test.publish_meta', v_meta::text, false);

  if public.save_ugc_campaign_draft(v_ugc, 1,
      '92000000-0000-0000-0000-000000000003',
      p_title => 'Verified UGC campaign', p_brief => 'Full UGC brief',
      p_deliverables_summary => 'Two creator videos',
      p_flat_pay_minor => 15000, p_currency_code => 'USD',
      p_posting_model => 'creator posts', p_usage_terms => '90-day use'
    ) <> 2 then raise exception 'UGC fixture save failed'; end if;
  if public.save_meta_ads_campaign_draft(v_meta, 1,
      '92000000-0000-0000-0000-000000000004',
      p_title => 'Verified Meta campaign', p_brief => 'Full Meta brief',
      p_deliverables_summary => 'Three paid creative concepts',
      p_flat_pay_minor => 24000, p_currency_code => 'USD',
      p_creative_scope => 'Three concepts', p_usage_terms => 'Six-month ad license'
    ) <> 2 then raise exception 'Meta fixture save failed'; end if;

  for v_campaign, v_prefix in
    select v_shop, '93000000' union all
    select v_second_shop, '94000000'
  loop
    v_paths := '{}'::text[];
    for i in 1..3 loop
      v_name := v_campaign::text || '/' || v_prefix
        || '-0000-0000-0000-' || pg_catalog.lpad(i::text, 12, '0') || '.jpg';
      insert into storage.objects (bucket_id, name, owner_id, metadata)
        values ('campaign-shop-media', v_name, auth.uid()::text,
          '{"mimetype":"image/jpeg"}'::jsonb);
      v_paths := pg_catalog.array_append(v_paths,
        public.register_shop_campaign_media(v_campaign, v_name,
          (v_prefix || '-0000-0000-0001-'
            || pg_catalog.lpad(i::text, 12, '0'))::uuid));
    end loop;
    if public.save_shop_campaign_draft(v_campaign, 1,
        (v_prefix || '-0000-0000-0002-000000000001')::uuid,
        p_title => case when v_campaign = v_shop
          then 'Verified Shop campaign' else 'Second Shop campaign' end,
        p_brief => 'Full product brief',
        p_deliverables_summary => 'Three product videos',
        p_product_terms => 'Product provided',
        p_product_name => 'Serum',
        p_shop_product_url => 'https://shop.example.test/serum',
        p_product_image_paths => v_paths
      ) <> 2 then raise exception 'Shop fixture save failed'; end if;
  end loop;

  begin
    perform public.publish_public_campaign(v_ugc, 1,
      '95000000-0000-0000-0000-000000000001');
    raise exception 'stale UGC version was published';
  exception when raise_exception then
    if sqlerrm <> 'campaign_version_conflict' then raise; end if;
  end;
  begin
    perform public.publish_public_campaign(v_incomplete, 1,
      '95000000-0000-0000-0000-000000000002');
    raise exception 'empty UGC placeholder was published';
  exception when invalid_parameter_value then
    if sqlerrm <> 'campaign_brief_incomplete' then raise; end if;
  end;
  begin
    perform public.publish_public_campaign(v_private, 1,
      '95000000-0000-0000-0000-000000000003');
    raise exception 'rank-gated private campaign was published by public RPC';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_not_publishable' then raise; end if;
  end;
end;
$$;
reset role;

-- A Brand draft without verified completion cannot go public, even with a
-- complete listing.
insert into auth.users (id) values
  ('00000000-0000-0000-0000-000000000051');
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000051', false);
set role authenticated;
select public.begin_brand_signup('unverified_publish_brand', 'Unverified Publish Brand');
do $$
declare v_workspace uuid; v_campaign uuid;
begin
  select w.id into v_workspace from public.brand_workspaces w
    join public.profiles p on p.id = w.profile_id
    where p.handle = 'unverified_publish_brand';
  v_campaign := public.create_campaign_draft(v_workspace, 'ugc', 'public',
    '91000000-0000-0000-0000-000000000031');
  perform public.save_ugc_campaign_draft(v_campaign, 1,
    '92000000-0000-0000-0000-000000000031',
    p_title => 'Unverified Brand UGC', p_brief => 'Brief',
    p_deliverables_summary => 'One video', p_flat_pay_minor => 10000,
    p_currency_code => 'USD', p_posting_model => 'creator posts',
    p_usage_terms => '30 days');
  begin
    perform public.publish_public_campaign(v_campaign, 2,
      '95000000-0000-0000-0000-000000000031');
    raise exception 'Brand without email proof published a campaign';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_not_verified_for_publication' then raise; end if;
  end;
end;
$$;
reset role;

-- An active Brand editor may read a draft but cannot publish it.
insert into public.brand_memberships (workspace_id, user_id, role)
select w.id, '00000000-0000-0000-0000-000000000026', 'editor'
from public.brand_workspaces w join public.profiles p on p.id = w.profile_id
where p.handle = 'verified_email_brand';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
begin
  begin
    perform public.publish_public_campaign(
      current_setting('cosign.test.publish_ugc')::uuid, 2,
      '95000000-0000-0000-0000-000000000026');
    raise exception 'Brand editor published owner campaign';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
declare
  v_shop uuid := current_setting('cosign.test.publish_shop')::uuid;
  v_second_shop uuid := current_setting('cosign.test.publish_second_shop')::uuid;
  v_ugc uuid := current_setting('cosign.test.publish_ugc')::uuid;
  v_meta uuid := current_setting('cosign.test.publish_meta')::uuid;
begin
  if public.publish_public_campaign(v_shop, 2,
      '95000000-0000-0000-0000-000000000010') <> 2
      or public.publish_public_campaign(v_ugc, 2,
        '95000000-0000-0000-0000-000000000011') <> 2
      or public.publish_public_campaign(v_meta, 2,
        '95000000-0000-0000-0000-000000000012') <> 2 then
    raise exception 'valid initial publication failed';
  end if;
  if public.publish_public_campaign(v_shop, 2,
      '95000000-0000-0000-0000-000000000010') <> 2 then
    raise exception 'exact publication retry changed result';
  end if;
  begin
    perform public.publish_public_campaign(v_ugc, 2,
      '95000000-0000-0000-0000-000000000010');
    raise exception 'publication key was reused for another campaign';
  exception when unique_violation then
    if sqlerrm <> 'campaign_request_conflict' then raise; end if;
  end;
  begin
    perform public.publish_public_campaign(v_second_shop, 2,
      '95000000-0000-0000-0000-000000000013');
    raise exception 'second active public Shop listing was published';
  exception when unique_violation then null;
  end;
  if (select state from public.campaigns where id = v_second_shop) <> 'draft'
      or (select published_version from public.campaigns
        where id = v_second_shop) is not null then
    raise exception 'failed second Shop publication mutated its draft';
  end if;
  if public.save_ugc_campaign_draft(v_ugc, 2,
      '92000000-0000-0000-0000-000000000013',
      p_title => 'New private UGC draft', p_brief => 'Revised brief',
      p_deliverables_summary => 'Three videos',
      p_flat_pay_minor => 16000, p_currency_code => 'USD',
      p_posting_model => 'creator posts', p_usage_terms => '90-day use'
    ) <> 3 then raise exception 'post-publication draft save failed'; end if;
  if public.publish_public_campaign(v_ugc, 2,
      '95000000-0000-0000-0000-000000000011') <> 2 then
    raise exception 'retry changed prior publication after newer private edit';
  end if;
  begin
    perform public.publish_public_campaign(v_ugc, 3,
      '95000000-0000-0000-0000-000000000014');
    raise exception 'initial publish RPC republished an existing listing';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'campaign_not_publishable' then raise; end if;
  end;
end;
$$;
reset role;

-- A past application deadline or missing original object cannot be published.
update public.campaigns set applications_close_at = now() - interval '1 day'
where id = current_setting('cosign.test.publish_second_shop')::uuid;
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
begin
  begin
    perform public.publish_public_campaign(
      current_setting('cosign.test.publish_second_shop')::uuid, 2,
      '95000000-0000-0000-0000-000000000015');
    raise exception 'past application deadline was published';
  exception when invalid_parameter_value then
    if sqlerrm <> 'campaign_brief_incomplete' then raise; end if;
  end;
end;
$$;
reset role;
update public.campaigns set applications_close_at = null
where id = current_setting('cosign.test.publish_second_shop')::uuid;
delete from storage.objects object
where object.bucket_id = 'campaign-shop-media'
  and object.name = current_setting('cosign.test.publish_second_shop')
    || '/94000000-0000-0000-0000-000000000001.jpg';
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.publish_second_shop')::uuid;
  v_path text := 'campaign-shop-media/'
    || current_setting('cosign.test.publish_second_shop')
    || '/94000000-0000-0000-0000-000000000002.jpg';
begin
  begin
    perform public.publish_public_campaign(
      v_campaign, 2,
      '95000000-0000-0000-0000-000000000016');
    raise exception 'missing Shop image object was published';
  exception when invalid_parameter_value then
    if sqlerrm <> 'shop_campaign_images_incomplete' then raise; end if;
  end;
  perform public.save_shop_campaign_draft(v_campaign, 2,
    '92000000-0000-0000-0000-000000000017',
    p_title => 'Two-photo Shop draft', p_brief => 'Full product brief',
    p_deliverables_summary => 'Three videos', p_product_terms => 'Product provided',
    p_product_name => 'Serum',
    p_shop_product_url => 'https://shop.example.test/serum',
    p_product_image_paths => array[v_path,
      'campaign-shop-media/' || v_campaign::text
      || '/94000000-0000-0000-0000-000000000003.jpg']);
  begin
    perform public.publish_public_campaign(v_campaign, 3,
      '95000000-0000-0000-0000-000000000017');
    raise exception 'two-photo Shop draft was published';
  exception when invalid_parameter_value then
    if sqlerrm <> 'shop_campaign_images_incomplete' then raise; end if;
  end;
  perform public.save_shop_campaign_draft(v_campaign, 3,
    '92000000-0000-0000-0000-000000000018',
    p_title => 'Repeated-photo Shop draft', p_brief => 'Full product brief',
    p_deliverables_summary => 'Three videos', p_product_terms => 'Product provided',
    p_product_name => 'Serum',
    p_shop_product_url => 'https://shop.example.test/serum',
    p_product_image_paths => array[v_path, v_path, v_path]);
  begin
    perform public.publish_public_campaign(v_campaign, 4,
      '95000000-0000-0000-0000-000000000018');
    raise exception 'repeated Shop photo counted as three images';
  exception when invalid_parameter_value then
    if sqlerrm <> 'shop_campaign_images_incomplete' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  if (select count(*) from public.list_public_campaign_cards(
      p_search => 'Verified Shop campaign')) <> 1
      or (select count(*) from public.list_public_campaign_cards(
        p_search => 'Verified UGC campaign')) <> 1
      or (select count(*) from public.list_public_campaign_cards(
        p_search => 'Verified Meta campaign')) <> 1
      or (select count(*) from public.list_public_campaign_cards(
        p_search => 'New private UGC draft')) <> 0 then
    raise exception 'public Board did not preserve published version visibility';
  end if;
  if (select count(*) from public.campaigns c
      where c.id in (
        current_setting('cosign.test.publish_shop')::uuid,
        current_setting('cosign.test.publish_ugc')::uuid,
        current_setting('cosign.test.publish_meta')::uuid
      ) and c.state = 'published' and c.application_intake = 'open'
      and c.published_version = 2 and c.published_at is not null) <> 3 then
    raise exception 'published campaigns are not open for applications';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from cosign_private.campaign_publish_requests
      where actor_user_id = '00000000-0000-0000-0000-000000000025') <> 3
      or (select count(*) from public.audit_events
        where action = 'campaign_published'
          and actor_user_id = '00000000-0000-0000-0000-000000000025') <> 3 then
    raise exception 'publication retry duplicated request or audit records';
  end if;
end;
$$;

update public.brand_memberships membership set revoked_at = now()
from public.brand_workspaces workspace
join public.profiles brand on brand.id = workspace.profile_id
where membership.workspace_id = workspace.id
  and brand.handle = 'verified_email_brand'
  and membership.user_id = '00000000-0000-0000-0000-000000000025';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000025', false);
set role authenticated;
do $$
begin
  begin
    perform public.publish_public_campaign(
      current_setting('cosign.test.publish_shop')::uuid, 2,
      '95000000-0000-0000-0000-000000000010');
    raise exception 'revoked owner received prior publication result';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_workspace_forbidden' then raise; end if;
  end;
end;
$$;
reset role;

select 'publish_public_campaign PASS' as result;

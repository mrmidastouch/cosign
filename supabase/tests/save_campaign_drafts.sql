-- Run after campaign_foundation.sql and save_campaign_drafts.sql in a
-- disposable PostgreSQL database with the Supabase Auth test stand-in.
do $$
begin
  if has_function_privilege('anon',
      'public.save_shop_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,text[])',
      'execute')
    or has_function_privilege('anon',
      'public.save_ugc_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,integer)',
      'execute')
    or has_function_privilege('anon',
      'public.save_meta_ads_campaign_draft(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,bigint,text,text)',
      'execute') then
    raise exception 'anonymous campaign save is executable';
  end if;
  if has_table_privilege('authenticated',
      'cosign_private.campaign_draft_save_requests', 'select,insert,update,delete')
    or not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'cosign_private'
        and tablename = 'campaign_draft_save_requests') then
    raise exception 'campaign save request ledger is exposed';
  end if;
  if has_function_privilege('authenticated',
      'cosign_private.begin_campaign_draft_save(uuid,integer,uuid,public.cosign_campaign_type,jsonb)',
      'execute')
    or has_function_privilege('authenticated',
      'cosign_private.is_optional_http_url(text)', 'execute')
    or has_function_privilege('authenticated',
      'cosign_private.insert_campaign_draft_common(uuid,integer,public.cosign_campaign_type,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[])',
      'execute')
    or has_function_privilege('authenticated',
      'cosign_private.finish_campaign_draft_save(uuid,uuid,uuid,integer,jsonb)',
      'execute') then
    raise exception 'client can invoke private campaign save helpers';
  end if;
end;
$$;

-- The foundation test ran in an earlier psql process. Recover its stable
-- fixture IDs from the owner-only creation request keys.
select set_config('cosign.test.shop_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000001';
select set_config('cosign.test.ugc_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000002';
select set_config('cosign.test.meta_id', id::text, false)
  from public.campaigns where create_request_id =
    'a0000000-0000-0000-0000-000000000003';

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_shop uuid := current_setting('cosign.test.shop_id')::uuid;
  v_ugc uuid := current_setting('cosign.test.ugc_id')::uuid;
  v_meta uuid := current_setting('cosign.test.meta_id')::uuid;
  v_shop_version integer;
  v_ugc_version integer;
  v_meta_version integer;
begin
  v_shop_version := public.save_shop_campaign_draft(
    p_campaign_id := v_shop, p_expected_version := 2,
    p_request_id := 'b0000000-0000-0000-0000-000000000001',
    p_title := 'Shop private v3', p_brief := 'Product launch brief',
    p_flat_pay_minor := 12500, p_currency_code := 'USD',
    p_product_name := 'New product',
    p_product_image_paths := array['shop/new-1.jpg', 'shop/new-2.jpg'],
    p_example_urls := array['https://example.com/one'],
    p_example_notes := array['Reference one']
  );
  if v_shop_version <> 3 then
    raise exception 'Shop save did not advance to v3';
  end if;
  if public.save_shop_campaign_draft(
    p_campaign_id := v_shop, p_expected_version := 2,
    p_request_id := 'b0000000-0000-0000-0000-000000000001',
    p_title := 'Shop private v3', p_brief := 'Product launch brief',
    p_flat_pay_minor := 12500, p_currency_code := 'USD',
    p_product_name := 'New product',
    p_product_image_paths := array['shop/new-1.jpg', 'shop/new-2.jpg'],
    p_example_urls := array['https://example.com/one'],
    p_example_notes := array['Reference one']
  ) <> 3 then
    raise exception 'Shop retry did not return original version';
  end if;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 2,
      p_request_id := 'b0000000-0000-0000-0000-000000000001',
      p_title := 'Changed retry'
    );
    raise exception 'changed retry was accepted' using errcode = 'PT000';
  exception when unique_violation then null;
  end;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 2,
      p_request_id := 'b0000000-0000-0000-0000-000000000002',
      p_title := 'Stale edit'
    );
    raise exception 'stale version was accepted' using errcode = 'PT000';
  exception when sqlstate 'P0001' then null;
  end;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000003',
      p_product_image_paths := array['', 'shop/valid.jpg']
    );
    raise exception 'invalid image path was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000004',
      p_example_urls := array['https://example.com/a'],
      p_example_notes := array[]::text[]
    );
    raise exception 'unpaired examples were accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000005',
      p_shop_product_url := 'javascript:bad'
    );
    raise exception 'invalid product URL was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then null;
  end;
  v_ugc_version := public.save_ugc_campaign_draft(
    p_campaign_id := v_ugc, p_expected_version := 1,
    p_request_id := 'b0000000-0000-0000-0000-000000000006',
    p_title := 'UGC private v2', p_posting_model := 'brand usage',
    p_required_platform := 'TikTok', p_revision_rounds := 2
  );
  v_meta_version := public.save_meta_ads_campaign_draft(
    p_campaign_id := v_meta, p_expected_version := 1,
    p_request_id := 'b0000000-0000-0000-0000-000000000007',
    p_title := 'Meta private v2', p_creative_scope := 'Two ad concepts',
    p_planned_ad_budget_minor := 500000,
    p_ad_budget_currency_code := 'USD'
  );
  if v_ugc_version <> 2 or v_meta_version <> 2 then
    raise exception 'UGC or Meta save did not advance to v2';
  end if;
  begin
    perform public.save_ugc_campaign_draft(
      p_campaign_id := v_shop, p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000008'
    );
    raise exception 'wrong campaign type was accepted' using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
  if (select latest_version from public.campaigns where id = v_shop) <> 3
      or (select latest_version from public.campaigns where id = v_ugc) <> 2
      or (select latest_version from public.campaigns where id = v_meta) <> 2 then
    raise exception 'failed/retried save changed campaign versions';
  end if;
  if (select array_agg(storage_path order by position)
      from public.campaign_shop_images
      where campaign_id = v_shop and version = 3)
      <> array['shop/new-1.jpg', 'shop/new-2.jpg']
    or (select count(*) from public.campaign_examples
      where campaign_id = v_shop and version = 3
        and note = 'Reference one') <> 1
    or (select revision_rounds from public.campaign_ugc_details
      where campaign_id = v_ugc and version = 2) <> 2
    or (select planned_ad_budget_minor from public.campaign_meta_ads_details
      where campaign_id = v_meta and version = 2) <> 500000 then
    raise exception 'typed campaign details were not saved';
  end if;
end;
$$;
reset role;

-- Draft saves must not shift a public listing's published pointer or expose
-- the new version to visitors and unrelated authenticated users.
set role anon;
do $$
begin
  if (select count(*) from public.campaign_versions) <> 3
    or (select count(*) from public.campaign_shop_details) <> 1
    or (select count(*) from public.campaign_ugc_details) <> 1
    or (select count(*) from public.campaign_meta_ads_details) <> 1 then
    raise exception 'anonymous reader saw unpublished campaign save';
  end if;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = null
  where user_id = '00000000-0000-0000-0000-000000000003'
    and workspace_id = (select brand_workspace_id from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.campaign_versions
      where campaign_id = current_setting('cosign.test.shop_id')::uuid) <> 3 then
    raise exception 'active editor could not read draft history';
  end if;
  begin
    perform public.save_shop_campaign_draft(
      p_campaign_id := current_setting('cosign.test.shop_id')::uuid,
      p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000009'
    );
    raise exception 'editor saved brand campaign' using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  begin
    perform public.save_meta_ads_campaign_draft(
      p_campaign_id := current_setting('cosign.test.meta_id')::uuid,
      p_expected_version := 2,
      p_request_id := 'b0000000-0000-0000-0000-000000000010'
    );
    raise exception 'unrelated creator saved campaign' using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'campaign_draft_saved') <> 3
    or (select count(*) from cosign_private.campaign_draft_save_requests) <> 3
    or (select count(*) from public.campaign_versions
      where campaign_id = current_setting('cosign.test.shop_id')::uuid) <> 3
    or (select published_version from public.campaigns
      where id = current_setting('cosign.test.shop_id')::uuid) <> 1 then
    raise exception 'campaign draft save final invariants failed';
  end if;
end;
$$;
select 'save_campaign_drafts PASS' as result;

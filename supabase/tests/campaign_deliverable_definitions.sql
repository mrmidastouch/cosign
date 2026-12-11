select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_campaign uuid := current_setting('cosign.test.shop_id')::uuid;
  v_items jsonb := '[
    {"id":"10000000-0000-0000-0000-000000000001",
     "title":"Product demo video","instructions":"Show the item in use."},
    {"id":"10000000-0000-0000-0000-000000000002",
     "title":"Unboxing clip","instructions":null}
  ]'::jsonb;
  v_version integer;
begin
  v_version := public.save_shop_campaign_draft_with_deliverables(
    p_campaign_id := v_campaign,
    p_expected_version := 3,
    p_request_id := 'b0000000-0000-0000-0000-000000000021',
    p_title := 'Shop with checklist',
    p_deliverables_summary := 'Two deliverables, on the campaign schedule.',
    p_deliverable_items := v_items
  );
  if v_version <> 4 then raise exception 'save did not advance to version four'; end if;
  if (select deliverable_items from public.campaign_versions
      where campaign_id = v_campaign and version = 4) <> v_items then
    raise exception 'structured items were not saved with their campaign version';
  end if;
  if (select latest_version from public.campaigns where id = v_campaign) <> 4
      or (select published_version from public.campaigns where id = v_campaign) <> 1 then
    raise exception 'checklist changed publication state';
  end if;

  if public.save_shop_campaign_draft_with_deliverables(
      p_campaign_id := v_campaign,
      p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000021',
      p_title := 'Shop with checklist',
      p_deliverables_summary := 'Two deliverables, on the campaign schedule.',
      p_deliverable_items := v_items
    ) <> 4 then raise exception 'exact retry changed the saved version'; end if;

  begin
    perform public.save_shop_campaign_draft_with_deliverables(
      p_campaign_id := v_campaign,
      p_expected_version := 3,
      p_request_id := 'b0000000-0000-0000-0000-000000000021',
      p_title := 'Shop with checklist',
      p_deliverables_summary := 'Two deliverables, on the campaign schedule.',
      p_deliverable_items := jsonb_set(v_items, '{0,title}', '"Changed"')
    );
    raise exception 'changed checklist reused an idempotency key' using errcode = 'PT000';
  exception when sqlstate '23505' then null;
  end;

  begin
    perform public.save_ugc_campaign_draft_with_deliverables(
      p_campaign_id := current_setting('cosign.test.ugc_id')::uuid,
      p_expected_version := 2,
      p_request_id := 'b0000000-0000-0000-0000-000000000022',
      p_deliverable_items := '[{"id":"bad","title":"Clip"}]'::jsonb
    );
    raise exception 'malformed checklist item was accepted' using errcode = 'PT000';
  exception when sqlstate '22023' then null;
  end;

  begin
    perform public.save_meta_ads_campaign_draft_with_deliverables(
      p_campaign_id := current_setting('cosign.test.meta_id')::uuid,
      p_expected_version := 2,
      p_request_id := 'b0000000-0000-0000-0000-000000000023',
      p_deliverable_items := '[
        {"id":"10000000-0000-0000-0000-000000000003","title":"One"},
        {"id":"10000000-0000-0000-0000-000000000003","title":"Two"}
      ]'::jsonb
    );
    raise exception 'duplicate checklist IDs were accepted' using errcode = 'PT000';
  exception when sqlstate '22023' then null;
  end;
end;
$$;
reset role;

-- Read clients receive items from the exact public version and deal-pinned
-- version. A fresh capacity-one campaign keeps the race fixture untouched.
do $$
declare
  v_items jsonb := '[
    {"id":"10000000-0000-0000-0000-000000000001",
     "title":"Product demo video","instructions":"Show the item in use."},
    {"id":"10000000-0000-0000-0000-000000000002",
     "title":"Unboxing clip","instructions":null}
  ]'::jsonb;
  v_workspace uuid;
  v_campaign uuid;
  v_version integer;
  v_brand_profile uuid;
  v_detail jsonb;
begin
  select id into v_workspace from public.brand_workspaces
    where created_by_user_id = auth.uid();
  v_campaign := public.create_campaign_draft(
    v_workspace, 'ugc', 'public', 'b0000000-0000-0000-0000-000000000024'
  );
  v_version := public.save_ugc_campaign_draft_with_deliverables(
    p_campaign_id := v_campaign,
    p_expected_version := 1,
    p_request_id := 'b0000000-0000-0000-0000-000000000025',
    p_title := 'Public checklist fixture',
    p_deliverable_items := v_items
  );
  if v_version <> 2 then raise exception 'public fixture did not save'; end if;
  select profile.id into v_brand_profile
    from public.profiles profile
    join public.brand_workspaces workspace on workspace.profile_id = profile.id
    where workspace.id = v_workspace;
  update public.profiles set published_at = coalesce(published_at, now())
    where id = v_brand_profile;
  update public.campaigns set state = 'published', published_version = v_version,
      published_at = now(), capacity = 1
    where id = v_campaign;
  perform set_config('cosign.test.deliverable_campaign', v_campaign::text, false);
  perform set_config('cosign.test.deliverable_workspace', v_workspace::text, false);
  v_detail := public.get_public_campaign_detail(v_campaign);
  if v_detail->'deliverable_items' <> v_items then
    raise exception 'public detail did not return published checklist items';
  end if;

end;
$$;

-- Prepare a real pinned deal before migration forty-one so its backfill can
-- snapshot the checklist without changing the published campaign version.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
select set_config('cosign.test.deliverable_deal',
  public.send_campaign_outreach_offer(
    '00000000-0000-0000-0000-000000000006',
    current_setting('cosign.test.deliverable_workspace')::uuid,
    current_setting('cosign.test.deliverable_campaign')::uuid,
    (select published_version from public.campaigns
      where id = current_setting('cosign.test.deliverable_campaign')::uuid),
    '10000000-0000-0000-0000-000000000091',
    'b0000000-0000-0000-0000-000000000026',
    'b0000000-0000-0000-0000-000000000027',
    'Test link-based deliverables.'
  )::text, false);
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000090', false);
set role authenticated;
do $$
declare
  v_workspace record;
begin
  select * into v_workspace from public.get_creator_deal_workspace(
    current_setting('cosign.test.outreach_deal')::uuid
  );
  if not found or jsonb_typeof(v_workspace.deliverable_items) <> 'array' then
    raise exception 'deal workspace did not return the pinned checklist field';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'campaign_deliverables_saved'
        and request_id = 'b0000000-0000-0000-0000-000000000021') <> 1
      or (select count(*) from cosign_private.campaign_deliverable_save_requests) <> 2
      or has_table_privilege('authenticated',
        'cosign_private.campaign_deliverable_save_requests', 'select,insert,update,delete')
      or not (select rowsecurity from pg_catalog.pg_tables
        where schemaname = 'cosign_private'
          and tablename = 'campaign_deliverable_save_requests')
      or has_function_privilege('anon',
        'public.save_shop_campaign_draft_with_deliverables(uuid,integer,uuid,text,text,text,text,text,text,bigint,text,text,text,text,timestamptz,text[],text[],text,text,text,text[],jsonb)',
        'execute')
      or has_function_privilege('authenticated',
        'cosign_private.begin_campaign_deliverable_save(uuid,integer,uuid,jsonb)',
        'execute') then
    raise exception 'campaign deliverable permissions or audit invariant failed';
  end if;
end;
$$;
select 'campaign_deliverable_definitions PASS' as result;

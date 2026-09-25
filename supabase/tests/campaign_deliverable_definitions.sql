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

do $$
begin
  if (select count(*) from public.audit_events
      where action = 'campaign_deliverables_saved'
        and request_id = 'b0000000-0000-0000-0000-000000000021') <> 1
      or (select count(*) from cosign_private.campaign_deliverable_save_requests) <> 1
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

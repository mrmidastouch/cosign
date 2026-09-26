-- Run after brand_contract_draft_terms.sql; existing test fixtures include an
-- active Brand workspace owned by user 26 and unrelated workspaces.
do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_contract_templates(uuid,timestamptz,uuid,integer)', 'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_contract_templates(uuid,timestamptz,uuid,integer)', 'execute')
      or has_function_privilege('anon',
        'public.save_brand_contract_template(uuid,uuid,integer,uuid,text,public.cosign_campaign_type,text,text)', 'execute')
      or not has_function_privilege('authenticated',
        'public.save_brand_contract_template(uuid,uuid,integer,uuid,text,public.cosign_campaign_type,text,text)', 'execute')
      or has_table_privilege('authenticated', 'public.brand_contract_templates', 'insert')
      or has_table_privilege('authenticated', 'public.brand_contract_templates', 'update')
      or has_table_privilege('authenticated', 'public.brand_contract_templates', 'delete')
      or has_table_privilege('authenticated', 'cosign_private.brand_contract_template_requests', 'select') then
    raise exception 'Brand contract template grants are wrong';
  end if;
end;
$$;

select set_config('cosign.test.template_workspace', (
  select deal.brand_workspace_id::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), false);
select set_config('cosign.test.template_contract_version', (
  select deal.current_contract_version::text from public.deals deal
  where deal.application_id = 'a9300000-0000-0000-0000-000000000091'
), false);

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.template_workspace')::uuid;
  v_template record;
  v_saved record;
  v_count integer;
begin
  select count(*) into v_count from public.list_brand_contract_templates(
    v_workspace, null, null, 50
  );
  if v_count <> 0 then raise exception 'template test workspace was not empty'; end if;

  select * into v_saved from public.save_brand_contract_template(
    v_workspace, null, 0, 'b5200000-0000-0000-0000-000000000001',
    'TikTok launch', 'tiktok_shop', 'monthly', 'Post two launch videos.'
  );
  if v_saved.version <> 1 or v_saved.name <> 'TikTok launch'
      or v_saved.campaign_kind <> 'tiktok_shop'
      or v_saved.payment_schedule <> 'monthly'
      or v_saved.additional_terms <> 'Post two launch videos.' then
    raise exception 'template create returned unexpected values';
  end if;

  select * into v_template from public.save_brand_contract_template(
    v_workspace, null, 0, 'b5200000-0000-0000-0000-000000000001',
    '  TikTok launch  ', 'tiktok_shop', 'monthly', '  Post two launch videos.  '
  );
  if v_template.template_id <> v_saved.template_id or v_template.version <> 1 then
    raise exception 'normalized exact retry created another template';
  end if;
  begin
    perform * from public.save_brand_contract_template(
      v_workspace, null, 0, 'b5200000-0000-0000-0000-000000000001',
      'Different name', 'tiktok_shop', 'monthly', 'Post two launch videos.'
    );
    raise exception 'changed template content reused an idempotency key';
  exception when unique_violation then
    if sqlerrm <> 'brand_contract_template_request_conflict' then raise; end if;
  end;

  select * into v_template from public.save_brand_contract_template(
    v_workspace, v_saved.template_id, 1,
    'b5200000-0000-0000-0000-000000000002',
    'TikTok launch — seasonal', 'tiktok_shop', 'weekly',
    'Send final links by Friday.'
  );
  if v_template.template_id <> v_saved.template_id or v_template.version <> 2
      or v_template.name <> 'TikTok launch — seasonal'
      or v_template.payment_schedule <> 'weekly' then
    raise exception 'template update did not advance its revision';
  end if;
  begin
    perform * from public.save_brand_contract_template(
      v_workspace, v_saved.template_id, 1,
      'b5200000-0000-0000-0000-000000000003',
      'Stale edit', 'tiktok_shop', 'weekly', ''
    );
    raise exception 'stale template edit was accepted';
  exception when serialization_failure then
    if sqlerrm <> 'brand_contract_template_version_changed' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_template(
      v_workspace, null, 0, 'b5200000-0000-0000-0000-000000000004',
      'x', 'tiktok_shop', 'quarterly', ''
    );
    raise exception 'unsupported template schedule was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_template_request' then raise; end if;
  end;
  begin
    perform * from public.save_brand_contract_template(
      v_workspace, null, 0, 'b5200000-0000-0000-0000-000000000005',
      'Oversized terms', 'ugc', 'monthly', pg_catalog.repeat('x', 5001)
    );
    raise exception 'oversized template terms were accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_template_request' then raise; end if;
  end;
  begin
    insert into public.brand_contract_templates (
      workspace_id, created_by_user_id, name, campaign_kind,
      payment_schedule
    ) values (
      v_workspace, auth.uid(), 'Direct insert', 'ugc', 'weekly'
    );
    raise exception 'authenticated user directly inserted a template';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.brand_contract_templates set name = 'Direct update'
      where id = v_saved.template_id;
    raise exception 'authenticated user directly updated a template';
  exception when insufficient_privilege then null;
  end;

  select count(*) into v_count from public.list_brand_contract_templates(
    v_workspace, null, null, 50
  );
  if v_count <> 1 then raise exception 'template list leaked duplicate versions'; end if;
  select * into v_template from public.list_brand_contract_templates(
    v_workspace, null, null, 50
  );
  if v_template.version <> 2 or v_template.name <> 'TikTok launch — seasonal'
      or v_template.additional_terms <> 'Send final links by Friday.' then
    raise exception 'template list omitted the current safe fields';
  end if;
  begin
    perform * from public.list_brand_contract_templates(v_workspace, null, null, 0);
    raise exception 'invalid template page size was accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_contract_template_list_request' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare v_details jsonb;
begin
  select pg_catalog.jsonb_agg(event.details) into v_details
    from public.audit_events event
    where event.action = 'brand_contract_template_saved'
      and event.subject_type = 'brand_contract_template';
  if coalesce(pg_catalog.jsonb_array_length(v_details), 0) <> 2
      or v_details::text like '%Post two launch videos.%'
      or v_details::text like '%Send final links by Friday.%' then
    raise exception 'template audit is missing metadata or contains saved terms';
  end if;
end;
$$;

do $$
begin
  if (select deal.current_contract_version::text from public.deals deal
      where deal.application_id = 'a9300000-0000-0000-0000-000000000091')
      <> current_setting('cosign.test.template_contract_version') then
    raise exception 'template save changed a deal-specific contract version';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.brand_contract_templates) then
    raise exception 'Creator directly read private Brand templates';
  end if;
  begin
    perform * from public.list_brand_contract_templates(
      current_setting('cosign.test.template_workspace')::uuid, null, null, 50
    );
    raise exception 'Creator listed a Brand workspace template';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_template_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000093', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_contract_templates(
      current_setting('cosign.test.template_workspace')::uuid, null, null, 50
    );
    raise exception 'unrelated Brand listed a private template';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_template_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_memberships set revoked_at = pg_catalog.now()
where workspace_id = current_setting('cosign.test.template_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000026';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.save_brand_contract_template(
      current_setting('cosign.test.template_workspace')::uuid,
      null, 0, 'b5200000-0000-0000-0000-000000000001',
      'TikTok launch', 'tiktok_shop', 'monthly', 'Post two launch videos.'
    );
    raise exception 'revoked Brand member replayed an earlier template save';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_contract_template_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;
update public.brand_memberships set revoked_at = null
where workspace_id = current_setting('cosign.test.template_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000026';

select 'brand_contract_templates PASS' as result;

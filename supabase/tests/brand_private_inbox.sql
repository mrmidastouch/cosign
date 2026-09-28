-- Run after the private message tests in a disposable database.
select set_config('cosign.test.brand_workspace_id', (
  select id::text from public.brand_workspaces
  where created_by_user_id = '00000000-0000-0000-0000-000000000006'
    and id in (
      select brand_workspace_id from public.deals
      where creator_user_id = '00000000-0000-0000-0000-000000000001'
    )
  order by id
  limit 1
), false);
select set_config('cosign.test.deal_one_id', (
  select id::text from public.deals
  where creator_user_id = '00000000-0000-0000-0000-000000000001'
), false);

do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_private_inbox(uuid,timestamptz,uuid,integer)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_private_inbox(uuid,timestamptz,uuid,integer)',
        'execute') then
    raise exception 'Brand Inbox read grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_workspace_id')::uuid;
  v_first record;
begin
  if (select count(*) from public.list_brand_private_inbox(v_workspace)) <> 2
      or (select count(*) from public.list_brand_private_inbox(v_workspace)
        where campaign_type = 'tiktok_shop') <> 2
      or (select count(*) from public.list_brand_private_inbox(v_workspace)
        where last_message_preview is null) <> 1 then
    raise exception 'Brand Inbox omitted accepted private threads';
  end if;
  select * into v_first from public.list_brand_private_inbox(
    v_workspace, p_limit => 1);
  if v_first.deal_id <> current_setting('cosign.test.deal_one_id')::uuid
      or v_first.last_message_preview <> 'Brand reply'
      or v_first.last_message_sender_role <> 'brand'
      or v_first.creator_display_name <> 'Creator One'
      or v_first.campaign_title <> 'Shop public v1'
      or v_first.activity_at <> v_first.last_message_at
      or pg_catalog.to_jsonb(v_first) ? 'creator_user_id'
      or pg_catalog.to_jsonb(v_first) ? 'sender_user_id'
      or pg_catalog.to_jsonb(v_first) ? 'brand_workspace_id'
      or (select count(*) from public.list_brand_private_inbox(
        v_workspace, p_before_at => v_first.activity_at,
        p_before_id => v_first.deal_id, p_limit => 1
      )) <> 1 then
    raise exception 'Brand Inbox preview, privacy, or cursor is wrong';
  end if;
  begin
    perform * from public.list_brand_private_inbox(v_workspace, p_limit => 51);
    raise exception 'unbounded Inbox page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_private_inbox_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_private_inbox(
      v_workspace, p_before_at => pg_catalog.now());
    raise exception 'half a Brand Inbox cursor accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_private_inbox_query' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_private_inbox(
      current_setting('cosign.test.brand_workspace_id')::uuid);
    raise exception 'revoked Brand member saw Inbox';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_private_inbox(
      current_setting('cosign.test.brand_workspace_id')::uuid);
    raise exception 'Creator saw Brand Inbox';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_private_inbox(
      current_setting('cosign.test.brand_workspace_id')::uuid);
    raise exception 'outsider saw Brand Inbox';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'brand_private_inbox PASS' as result;

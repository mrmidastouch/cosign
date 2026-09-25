-- Run after all earlier campaign tests in the disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_campaign_summaries(uuid,timestamptz,uuid,integer)',
      'execute') or not has_function_privilege('authenticated',
      'public.list_brand_campaign_summaries(uuid,timestamptz,uuid,integer)',
      'execute') then
    raise exception 'Brand campaign summary grant is wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.workspace_id')::uuid;
  v_first record;
begin
  if (select count(*) from public.list_brand_campaign_summaries(v_workspace))
      <> (select count(*) from public.campaigns
        where brand_workspace_id = v_workspace) then
    raise exception 'Brand list dropped own campaigns';
  end if;
  if not exists (select 1 from public.list_brand_campaign_summaries(v_workspace)
      where applicant_count > 0)
      or exists (
        select 1 from public.list_brand_campaign_summaries(v_workspace) summary
        where summary.applicant_count <> (
          select count(*) from public.campaign_applications application
          where application.campaign_id = summary.campaign_id
            and application.campaign_version = summary.published_version
        ) or summary.pending_review_count <> (
          select count(*) from public.campaign_applications application
          where application.campaign_id = summary.campaign_id
            and application.campaign_version = summary.published_version
            and application.state in ('submitted', 'under_review')
        )
      ) then
    raise exception 'Brand applicant counts do not match current published version';
  end if;
  if (select count(*) from public.list_brand_campaign_summaries(
      v_workspace, p_limit => 2
    )) <> 2 then
    raise exception 'Brand list page size was not applied';
  end if;
  select * into v_first from public.list_brand_campaign_summaries(
    v_workspace, p_limit => 1
  );
  if (select count(*) from public.list_brand_campaign_summaries(
      v_workspace, v_first.updated_at, v_first.campaign_id
    )) <> (select count(*) from public.campaigns
      where brand_workspace_id = v_workspace) - 1 then
    raise exception 'Brand list cursor repeated or skipped campaigns';
  end if;
  begin
    perform * from public.list_brand_campaign_summaries(
      v_workspace, p_limit => 51
    );
    raise exception 'unbounded Brand page accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_campaign_query' then raise; end if;
  end;
  begin
    perform * from public.list_brand_campaign_summaries(
      v_workspace, p_before_at => now()
    );
    raise exception 'half a Brand cursor accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_brand_campaign_query' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000041', false);
set role authenticated;
do $$
declare v_summary record;
begin
  select * into v_summary from public.list_brand_campaign_summaries(
    current_setting('cosign.test.detail_workspace')::uuid
  ) where campaign_id = current_setting('cosign.test.detail_campaign')::uuid;
  if not found or v_summary.title <> 'Published UGC brief'
      or v_summary.latest_draft_title <> 'Unpublished revised brief'
      or v_summary.published_version <> 2
      or v_summary.latest_version <> 3
      or v_summary.applicant_count <> 0
      or v_summary.pending_review_count <> 0 then
    raise exception 'Brand list confused published listing with private draft';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000042', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_campaign_summaries(
      current_setting('cosign.test.detail_workspace')::uuid
    );
    raise exception 'outsider read Brand campaign summaries';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Existing editor from the campaign foundation test may read, then loses
-- access immediately when its membership is revoked.
update public.brand_memberships set revoked_at = null
where workspace_id = current_setting('cosign.test.workspace_id')::uuid
  and user_id = '00000000-0000-0000-0000-000000000003';
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_campaign_summaries(
      current_setting('cosign.test.workspace_id')::uuid
    )) = 0 then
    raise exception 'active Brand editor could not read campaigns';
  end if;
end;
$$;
reset role;
update public.brand_memberships set revoked_at = now()
where workspace_id = current_setting('cosign.test.workspace_id')::uuid
  and user_id = '00000000-0000-0000-0000-000000000003';
set role authenticated;
do $$
begin
  begin
    perform * from public.list_brand_campaign_summaries(
      current_setting('cosign.test.workspace_id')::uuid
    );
    raise exception 'revoked Brand editor retained summary access';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'brand_campaign_summaries PASS' as result;

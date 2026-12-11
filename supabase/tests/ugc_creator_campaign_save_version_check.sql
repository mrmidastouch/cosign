-- Regression: a complete UGC save must not compare the new version against
-- the stale campaign row image captured before the nested draft writer ran.
-- All fixture writes roll back in this disposable migration database.
begin;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_workspace uuid;
  v_campaign uuid;
  v_request uuid := 'd4b00000-0000-0000-0000-000000000001';
  v_version integer;
begin
  select id into v_workspace from public.brand_workspaces
    where created_by_user_id = auth.uid();
  if v_workspace is null then raise exception 'synthetic Brand workspace is missing'; end if;

  v_campaign := public.create_campaign_draft(
    v_workspace, 'ugc', 'public',
    'd4b00000-0000-0000-0000-000000000002'
  );
  v_version := public.save_ugc_campaign_draft_with_creator_requirements(
    p_campaign_id := v_campaign,
    p_expected_version := 1,
    p_request_id := v_request,
    p_title := 'UGC Creator-condition save regression',
    p_brief := 'Create one short-form video and a caption.',
    p_deliverables_summary := 'One short-form video concept and one caption.',
    p_flat_pay_minor := 12500,
    p_currency_code := 'USD',
    p_posting_model := 'Creator delivers content without posting',
    p_usage_terms := 'Staging-only review; no external publishing or paid usage.',
    p_creator_account_setup := 'new_account'
  );

  if v_version <> 2
      or (select latest_version from public.campaigns where id = v_campaign) <> 2
      or (select creator_account_setup from public.campaign_ugc_details
          where campaign_id = v_campaign and version = 2) <> 'new_account'
      or (select published_version from public.campaigns where id = v_campaign) is not null then
    raise exception 'UGC Creator-condition draft did not save as unpublished version 2';
  end if;

  if public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id := v_campaign,
      p_expected_version := 1,
      p_request_id := v_request,
      p_title := 'UGC Creator-condition save regression',
      p_brief := 'Create one short-form video and a caption.',
      p_deliverables_summary := 'One short-form video concept and one caption.',
      p_flat_pay_minor := 12500,
      p_currency_code := 'USD',
      p_posting_model := 'Creator delivers content without posting',
      p_usage_terms := 'Staging-only review; no external publishing or paid usage.',
      p_creator_account_setup := 'new_account'
    ) <> 2 then
    raise exception 'exact UGC save retry did not return version 2';
  end if;

  begin
    perform public.save_ugc_campaign_draft_with_creator_requirements(
      p_campaign_id := v_campaign,
      p_expected_version := 1,
      p_request_id := v_request,
      p_title := 'UGC Creator-condition save regression',
      p_brief := 'Create one short-form video and a caption.',
      p_deliverables_summary := 'One short-form video concept and one caption.',
      p_flat_pay_minor := 12500,
      p_currency_code := 'USD',
      p_posting_model := 'Creator delivers content without posting',
      p_usage_terms := 'Staging-only review; no external publishing or paid usage.',
      p_creator_account_setup := 'existing_account',
      p_account_age_minimum := 'none'
    );
    raise exception 'changed Creator-condition retry reused its request key'
      using errcode = 'PT000';
  exception when unique_violation then null;
  end;
end;
$$;
reset role;
rollback;

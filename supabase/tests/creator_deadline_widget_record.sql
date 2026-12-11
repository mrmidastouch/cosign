-- Disposable read regression. Synthetic Creator deals, brief versions and
-- contracts exist only for the duration of this transaction.
begin;
set constraints deals_current_contract_version_fk deferred;

do $$
declare
  v_now constant timestamptz := statement_timestamp();
  v_creator constant uuid := gen_random_uuid();
  v_creator_profile constant uuid := gen_random_uuid();
  v_other_creator constant uuid := gen_random_uuid();
  v_other_profile constant uuid := gen_random_uuid();
  v_brand constant uuid := gen_random_uuid();
  v_brand_profile constant uuid := gen_random_uuid();
  v_workspace constant uuid := gen_random_uuid();
  v_brand_name constant text := 'Deadline Widget Brand';
  v_case record;
  v_campaign uuid;
  v_application uuid;
  v_deal uuid;
  v_next uuid;
  v_later uuid;
  v_due_now uuid;
  v_latest_overdue uuid;
  v_other_deal uuid;
  v_widget jsonb;
  v_calendar_count bigint;
  v_calendar_all_overdue boolean;
  v_anon_denied boolean := false;
begin
  if not has_function_privilege('authenticated', 'public.get_my_creator_deadline_widget()', 'execute')
      or has_function_privilege('anon', 'public.get_my_creator_deadline_widget()', 'execute')
      or has_function_privilege('service_role', 'public.get_my_creator_deadline_widget()', 'execute') then
    raise exception 'Creator deadline widget grants are not authenticated-only';
  end if;
  set local role anon;
  begin
    perform * from public.get_my_creator_deadline_widget();
  exception when insufficient_privilege then
    v_anon_denied := true;
  end;
  reset role;
  if not v_anon_denied then
    raise exception 'Anonymous role could execute the Creator deadline widget read';
  end if;

  insert into auth.users (id) values (v_creator), (v_other_creator), (v_brand);
  insert into public.profiles (id, kind, handle, display_name, owner_user_id)
  values (v_creator_profile, 'creator', 'deadline_widget_creator', 'Widget Creator', v_creator),
    (v_other_profile, 'creator', 'deadline_widget_other', 'Other Widget Creator', v_other_creator),
    (v_brand_profile, 'brand', 'deadline_widget_brand', v_brand_name, v_brand);
  insert into public.creator_accounts (user_id, profile_id, onboarding_state)
  values (v_creator, v_creator_profile, 'complete'), (v_other_creator, v_other_profile, 'complete');
  insert into public.brand_workspaces (id, profile_id, created_by_user_id)
  values (v_workspace, v_brand_profile, v_brand);
  insert into public.brand_memberships (workspace_id, user_id, role)
  values (v_workspace, v_brand, 'owner');

  for v_case in
    select 'Overdue day ' || n as title, v_now - n * interval '1 day' as due_at,
      'in_progress'::public.cosign_deal_stage as stage, v_creator as creator, v_creator_profile as profile
    from generate_series(1, 32) as days(n)
    union all
    select * from (values
      ('Pinned campaign brief', v_now + interval '2 hours', 'signed_pre_start'::public.cosign_deal_stage,
        v_creator, v_creator_profile),
      ('Later active campaign', v_now + interval '3 hours', 'brand_dispute', v_creator, v_creator_profile),
      ('Other Creator deal', v_now + interval '5 minutes', 'in_progress', v_other_creator, v_other_profile),
      ('Completed deal', v_now + interval '6 minutes', 'completed', v_creator, v_creator_profile),
      ('Unsigned deal', v_now + interval '7 minutes', 'contract_pending', v_creator, v_creator_profile),
      ('Due at query time', v_now, 'completed', v_creator, v_creator_profile),
      ('No due date', null, 'in_progress', v_creator, v_creator_profile),
      ('Infinity', 'infinity', 'in_progress', v_creator, v_creator_profile),
      ('Negative infinity', '-infinity', 'in_progress', v_creator, v_creator_profile)
    ) as cases(title, due_at, stage, creator, profile)
  loop
    v_campaign := gen_random_uuid();
    v_application := gen_random_uuid();
    v_deal := gen_random_uuid();
    insert into public.campaigns (id, brand_workspace_id, kind, visibility, created_by_user_id, create_request_id)
    values (v_campaign, v_workspace, 'ugc', 'invite_only', v_brand, gen_random_uuid());
    insert into public.campaign_versions (campaign_id, version, kind, title, due_at)
    values (v_campaign, 1, 'ugc', v_case.title, v_case.due_at);
    insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
    values (v_campaign, 1, 'instagram', 'new_account');
    update public.campaigns set state = 'published', published_version = 1, published_at = v_now
    where id = v_campaign;
    insert into public.campaign_applications (id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state)
    values (v_application, v_campaign, 1, v_case.creator, v_case.profile, 'accepted');
    insert into public.deals (
      id, application_id, campaign_id, campaign_version, brand_workspace_id, creator_user_id,
      creator_profile_id, stage, current_contract_version, accepted_by_user_id
    ) values (v_deal, v_application, v_campaign, 1, v_workspace, v_case.creator,
      v_case.profile, v_case.stage, 1, v_brand);
    if v_case.stage = 'contract_pending' then
      insert into public.contract_versions (deal_id, version, state, commercial_terms, created_by_user_id)
      values (v_deal, 1, 'draft_generated', '{}', v_brand);
    else
      insert into public.contract_versions (
        deal_id, version, state, commercial_terms, legal_template_version, created_by_user_id, sent_at, signed_at
      ) values (v_deal, 1, 'signed', '{}', 'deadline-widget-fixture-v1', v_brand, v_now, v_now);
    end if;

    case v_case.title
      when 'Pinned campaign brief' then
        v_next := v_deal;
        insert into public.campaign_versions (campaign_id, version, kind, title, due_at)
        values (v_campaign, 2, 'ugc', 'Edited published brief', v_now + interval '4 hours');
        insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
        values (v_campaign, 2, 'instagram', 'new_account');
        update public.campaigns set latest_version = 2, published_version = 2 where id = v_campaign;
      when 'Later active campaign' then v_later := v_deal;
      when 'Overdue day 1' then v_latest_overdue := v_deal;
      when 'Other Creator deal' then v_other_deal := v_deal;
      when 'Due at query time' then v_due_now := v_deal;
      else null;
    end case;
  end loop;

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  select count(*), bool_and(deadline.due_at < v_now) into v_calendar_count, v_calendar_all_overdue
  from public.list_my_creator_campaign_deadlines(null, null, 30) deadline;
  if v_calendar_count <> 30 or v_calendar_all_overdue is distinct from true then
    raise exception 'The Calendar first page must contain 30 overdue rows';
  end if;
  select to_jsonb(widget) into strict v_widget from public.get_my_creator_deadline_widget() widget;
  if v_widget is distinct from jsonb_build_object(
    'deal_id', v_next, 'title', 'Pinned campaign brief', 'brand_display_name', v_brand_name,
    'due_at', v_now + interval '2 hours'
  ) then
    raise exception 'Widget missed the nearest upcoming deal beyond the first page, used a newer brief, or returned extra fields: %', v_widget;
  end if;
  perform set_config('request.jwt.claim.sub', v_other_creator::text, true);
  select to_jsonb(widget) into strict v_widget from public.get_my_creator_deadline_widget() widget;
  if v_widget->>'deal_id' is distinct from v_other_deal::text then
    raise exception 'The second Creator did not receive only their own deadline';
  end if;
  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  if exists (select from public.get_my_creator_deadline_widget()) then
    raise exception 'Owning the Brand workspace exposed Creator deadlines';
  end if;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform * from public.get_my_creator_deadline_widget();
    raise exception 'An authenticated role without an account identity reached the widget read';
  exception when invalid_authorization_specification then
    if sqlerrm <> 'authentication_required' then raise; end if;
  end;
  reset role;

  -- Exercise exactly-now eligibility without changing an immutable brief.
  update public.deals set stage = 'creator_marked_complete' where id = v_due_now;
  perform set_config('request.jwt.claim.sub', v_creator::text, true);
  set local role authenticated;
  select to_jsonb(widget) into strict v_widget from public.get_my_creator_deadline_widget() widget;
  if v_widget->>'deal_id' is distinct from v_due_now::text then
    raise exception 'A deadline exactly at the query timestamp was not treated as upcoming';
  end if;
  reset role;

  update public.deals set stage = 'completed' where id in (v_next, v_later, v_due_now);
  set local role authenticated;
  select to_jsonb(widget) into strict v_widget from public.get_my_creator_deadline_widget() widget;
  if v_widget->>'deal_id' is distinct from v_latest_overdue::text then
    raise exception 'Widget did not fall back to the most recent overdue eligible deal';
  end if;
  reset role;

  update public.deals set stage = 'completed'
  where creator_user_id = v_creator and campaign_id in (
    select campaign_id from public.campaign_versions where title like 'Overdue day %'
  );
  set local role authenticated;
  if exists (select from public.get_my_creator_deadline_widget()) then
    raise exception 'Widget returned a deadline after only completed, unsigned, or non-finite deal dates remained';
  end if;
  reset role;
end;
$$;

rollback;
select 'creator_deadline_widget_record PASS' as result;

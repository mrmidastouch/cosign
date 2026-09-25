-- Run after the prior campaign/applicant fixtures in a disposable database.
do $$
begin
  if has_function_privilege('anon',
      'public.pass_campaign_application(uuid,public.cosign_application_state,uuid)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.pass_campaign_application(uuid,public.cosign_application_state,uuid)',
        'execute')
      or has_table_privilege('authenticated',
        'public.campaign_applications', 'update')
      or has_table_privilege('authenticated',
        'cosign_private.application_decision_requests', 'select') then
    raise exception 'application decision grants are wrong';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_application uuid := '96000000-0000-0000-0000-000000000005';
  v_request uuid := '98000000-0000-0000-0000-000000000001';
  v_result public.cosign_application_state;
begin
  v_result := public.pass_campaign_application(
    v_application, 'under_review', v_request);
  if v_result <> 'passed' then
    raise exception 'private Pass transition failed';
  end if;
  v_result := public.pass_campaign_application(
    v_application, 'under_review', v_request);
  if v_result <> 'passed'
      or (select state from public.campaign_applications
          where id = v_application) <> 'passed'
      or (select count(*) from public.list_brand_applicants(
        current_setting('cosign.test.shop_id')::uuid, 1, 'passed')) <> 1 then
    raise exception 'private Pass transition or exact retry failed';
  end if;
  begin
    perform public.pass_campaign_application(
      v_application, 'submitted', v_request);
    raise exception 'changed payload reused Pass request key';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.pass_campaign_application(
      current_setting('cosign.test.shop_application_id')::uuid,
      'submitted', v_request);
    raise exception 'Pass request key reused for another application';
  exception when unique_violation then
    if sqlerrm <> 'application_decision_request_conflict' then raise; end if;
  end;
  begin
    perform public.pass_campaign_application(
      v_application, 'under_review',
      '98000000-0000-0000-0000-000000000002');
    raise exception 'second Pass accepted after terminal state';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;
  begin
    perform public.pass_campaign_application(
      current_setting('cosign.test.shop_application_id')::uuid,
      'under_review',
      '98000000-0000-0000-0000-000000000003');
    raise exception 'stale expected state accepted';
  exception when sqlstate 'P0001' then
    if sqlerrm <> 'application_decision_state_conflict' then raise; end if;
  end;
  begin
    perform public.pass_campaign_application(
      v_application, 'accepted',
      '98000000-0000-0000-0000-000000000004');
    raise exception 'terminal expected state accepted';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_application_decision' then raise; end if;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events
      where subject_type = 'application'
        and subject_id = '96000000-0000-0000-0000-000000000005'
        and action = 'campaign_application_passed') <> 1
      or (select count(*) from cosign_private.application_decision_requests
      where application_id = '96000000-0000-0000-0000-000000000005') <> 1 then
    raise exception 'Pass retry duplicated audit or decision record';
  end if;
end;
$$;

-- Revocation and unrelated roles cannot call the definer, even on replay.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003', false);
set role authenticated;
do $$
begin
  begin
    perform public.pass_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '98000000-0000-0000-0000-000000000005');
    raise exception 'revoked Brand member passed application';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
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
    perform public.pass_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '98000000-0000-0000-0000-000000000006');
    raise exception 'Creator passed own application';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
  if public.get_application_receipt(
      current_setting('cosign.test.shop_id')::uuid, 1)
      <> '96000000-0000-0000-0000-000000000005'::uuid then
    raise exception 'Creator receipt changed after private Pass';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000004', false);
set role authenticated;
do $$
begin
  begin
    perform public.pass_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '98000000-0000-0000-0000-000000000007');
    raise exception 'outsider passed application';
  exception when insufficient_privilege then
    if sqlerrm <> 'application_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

set role anon;
do $$
begin
  begin
    perform public.pass_campaign_application(
      '96000000-0000-0000-0000-000000000005', 'under_review',
      '98000000-0000-0000-0000-000000000008');
    raise exception 'anonymous Pass succeeded';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select 'pass_campaign_application PASS' as result;

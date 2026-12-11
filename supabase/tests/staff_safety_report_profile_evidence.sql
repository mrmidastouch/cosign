-- Run in the disposable ordered suite. All identities and reports roll back.
begin;

create function pg_temp.profile_evidence_state(p_profiles uuid[], p_reports uuid[])
returns jsonb language sql stable as $$
  select jsonb_build_object(
    'profiles', (select jsonb_agg(profile order by profile.id) from public.profiles profile
      where profile.id = any(p_profiles)),
    'reports', (select jsonb_agg(report order by report.id) from cosign_private.creator_safety_reports report
      where report.id = any(p_reports)),
    'review_receipts', (select count(*) from cosign_private.creator_safety_report_review_requests),
    'notifications', (select count(*) from public.in_app_notifications),
    'other_audits', (select count(*) from public.audit_events
      where action <> 'creator_safety_report_profile_evidence_read')
  );
$$;

do $$
declare
  v_reporter constant uuid := 'ca210000-0000-4000-8000-000000000001';
  v_creator_owner constant uuid := 'ca210000-0000-4000-8000-000000000002';
  v_brand_owner constant uuid := 'ca210000-0000-4000-8000-000000000003';
  v_reviewer constant uuid := 'ca210000-0000-4000-8000-000000000004';
  v_revoked constant uuid := 'ca210000-0000-4000-8000-000000000005';
  v_other_staff constant uuid := 'ca210000-0000-4000-8000-000000000006';
  v_replacement_owner constant uuid := 'ca210000-0000-4000-8000-000000000007';
  v_creator constant uuid := 'ca210000-0000-4000-8000-000000000010';
  v_brand constant uuid := 'ca210000-0000-4000-8000-000000000011';
  v_profiles constant uuid[] := array[v_creator, v_brand];
  v_read_action constant text := 'creator_safety_report_profile_evidence_read';
  v_rpc constant regprocedure := 'public.get_staff_safety_report_profile_evidence(uuid)'::regprocedure;
  v_creator_report uuid;
  v_brand_report uuid;
  v_erased_report uuid;
  v_wrong_kind uuid := gen_random_uuid();
  v_legacy_report uuid := gen_random_uuid();
  v_report_id uuid;
  v_reports uuid[];
  v_context record;
  v_evidence jsonb;
  v_audits jsonb;
  v_before jsonb;
begin
  if has_function_privilege('anon', v_rpc, 'execute')
      or not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_table_privilege('authenticated', 'cosign_private.creator_safety_reports', 'select') then
    raise exception 'Staff profile evidence grants exposed private evidence';
  end if;

  insert into auth.users (id, email)
  values (v_reporter, 'profile-evidence-reporter@example.test'),
    (v_creator_owner, 'profile-evidence-creator@example.test'),
    (v_brand_owner, 'profile-evidence-brand@example.test'),
    (v_reviewer, 'profile-evidence-reviewer@example.test'),
    (v_revoked, 'profile-evidence-revoked@example.test'),
    (v_other_staff, 'profile-evidence-other-staff@example.test'),
    (v_replacement_owner, 'profile-evidence-replacement@example.test');
  insert into public.profiles (id, kind, owner_user_id, handle, display_name, bio, avatar_path, published_at, updated_at)
  values (v_creator, 'creator', v_creator_owner, 'evidence_fixture_creator', 'Fixture Creator',
      'Creator bio before the edit', 'outside-evidence/creator.png', now(), now() - interval '1 day'),
    (v_brand, 'brand', v_brand_owner, 'evidence_fixture_brand', 'Fixture Brand',
      null, 'outside-evidence/brand.png', now(), now());
  insert into cosign_private.staff_accounts (user_id, revoked_at)
    values (v_reviewer, null), (v_revoked, now()), (v_other_staff, null);
  insert into cosign_private.staff_capabilities (user_id, capability)
    values (v_reviewer, 'creator_safety_reports:review'), (v_revoked, 'creator_safety_reports:review');

  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', v_reporter::text, true);
  perform set_config('request.jwt.claim.aal', 'aal1', true);
  set local role authenticated;
  v_creator_report := public.submit_content_safety_report(
    'profile', v_creator, null, null, 'other', 'Private Creator report details.', gen_random_uuid());
  v_brand_report := public.submit_content_safety_report(
    'profile', v_brand, null, null, 'other', 'Private Brand report details.', gen_random_uuid());
  v_erased_report := public.submit_content_safety_report(
    'profile', v_brand, null, null, 'unsafe_content', 'Details to erase from this report.', gen_random_uuid());
  reset role;

  -- The transaction clock is constant during rollback fixtures. Put the
  -- Creator report between the original profile timestamp and its next edit.
  update cosign_private.creator_safety_reports set created_at = now() - interval '1 hour'
  where id = v_creator_report;
  -- Wrong-kind and legacy historical references cannot be created by the
  -- profile report envelope. The report-erasure trigger clears real references.
  insert into cosign_private.creator_safety_reports
    (id, request_id, reporter_user_id, target_user_id, category, content_kind, content_id, content_version)
  values (v_wrong_kind, gen_random_uuid(), v_reporter, v_creator_owner, 'other', 'campaign', v_creator, 1),
    (v_legacy_report, gen_random_uuid(), v_reporter, v_creator_owner, 'other', null, null, null);
  update cosign_private.creator_safety_reports set details = 'Details removed after account deletion.'
  where id = v_erased_report;
  if not exists (
    select from cosign_private.creator_safety_reports
    where id = v_erased_report and content_kind is null and content_id is null
  ) then
    raise exception 'Erasure fixture did not clear the reported profile reference';
  end if;
  v_reports := array[v_creator_report, v_brand_report, v_erased_report, v_wrong_kind, v_legacy_report];
  v_before := pg_temp.profile_evidence_state(v_profiles, v_reports);

  set local role authenticated;
  for v_context in select * from (values
    (v_reporter, 'aal2', 'reporter'),
    (v_creator_owner, 'aal2', 'reported Creator'),
    (v_brand_owner, 'aal2', 'reported Brand'),
    (v_reviewer, 'aal1', 'single-factor reviewer'),
    (v_revoked, 'aal2', 'revoked reviewer'),
    (v_other_staff, 'aal2', 'Staff without review capability'),
    (null::uuid, 'aal2', 'missing identity')
  ) as denied(actor_id, assurance, label) loop
    perform set_config('request.jwt.claim.sub', coalesce(v_context.actor_id::text, ''), true);
    perform set_config('request.jwt.claim.aal', v_context.assurance, true);
    foreach v_report_id in array array[v_creator_report, v_brand_report] loop
      begin
        perform * from public.get_staff_safety_report_profile_evidence(v_report_id);
        raise exception '% read a private evidence record', v_context.label;
      exception when insufficient_privilege then
        if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
      end;
    end loop;
  end loop;

  perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
  perform set_config('request.jwt.claim.aal', 'aal2', true);
  for v_context in select * from (values
    (v_creator_report, v_creator, 'creator', 'evidence_fixture_creator', 'Fixture Creator', 'Creator bio before the edit'),
    (v_brand_report, v_brand, 'brand', 'evidence_fixture_brand', 'Fixture Brand', null)
  ) as expected(report_id, profile_id, kind, handle, display_name, bio) loop
    select to_jsonb(evidence) into strict v_evidence
    from public.get_staff_safety_report_profile_evidence(v_context.report_id) evidence;
    if v_evidence is distinct from jsonb_build_object(
      'report_id', v_context.report_id, 'profile_id', v_context.profile_id, 'profile_kind', v_context.kind,
      'display_name', v_context.display_name, 'handle', v_context.handle, 'bio', v_context.bio,
      'updated_since_report', false
    ) then
      raise exception 'The % evidence omitted public fields or exposed fields outside its contract', v_context.kind;
    end if;
  end loop;
  foreach v_report_id in array array[v_creator, v_brand, v_erased_report, v_wrong_kind, v_legacy_report,
      gen_random_uuid(), null] loop
    if exists (select from public.get_staff_safety_report_profile_evidence(v_report_id)) then
      raise exception 'Wrong, erased, or unknown report reference exposed profile evidence: %', v_report_id;
    end if;
  end loop;
  reset role;
  if pg_temp.profile_evidence_state(v_profiles, v_reports) is distinct from v_before then
    raise exception 'Reading profile evidence changed report, profile, receipt, notification or unrelated audit state';
  end if;

  update public.profiles set display_name = 'Current Creator', handle = 'evidence_fixture_creator_updated',
    bio = 'Creator bio after the edit' where id = v_creator;
  v_before := pg_temp.profile_evidence_state(v_profiles, v_reports);
  set local role authenticated;
  select to_jsonb(evidence) into strict v_evidence from public.get_staff_safety_report_profile_evidence(v_creator_report) evidence;
  reset role;
  if v_evidence is distinct from jsonb_build_object(
    'report_id', v_creator_report, 'profile_id', v_creator, 'profile_kind', 'creator',
    'display_name', 'Current Creator', 'handle', 'evidence_fixture_creator_updated',
    'bio', 'Creator bio after the edit', 'updated_since_report', true
  ) or pg_temp.profile_evidence_state(v_profiles, v_reports) is distinct from v_before then
    raise exception 'An updated profile did not return exactly its current public fields and the update marker';
  end if;

  update public.profiles set published_at = null where id = v_creator;
  update public.profiles set owner_user_id = v_replacement_owner where id = v_brand;
  v_before := pg_temp.profile_evidence_state(v_profiles, v_reports);
  set local role authenticated;
  if exists (select from public.get_staff_safety_report_profile_evidence(v_creator_report))
      or exists (select from public.get_staff_safety_report_profile_evidence(v_brand_report)) then
    raise exception 'An unpublished profile or a new owner exposed historical profile evidence';
  end if;
  reset role;
  if pg_temp.profile_evidence_state(v_profiles, v_reports) is distinct from v_before then
    raise exception 'Unavailable profile reads modified report, profile, receipt, notification or unrelated audit state';
  end if;

  delete from public.profiles where id = v_creator;
  v_before := pg_temp.profile_evidence_state(v_profiles, v_reports);
  set local role authenticated;
  if exists (select from public.get_staff_safety_report_profile_evidence(v_creator_report)) then
    raise exception 'A report for a missing profile returned evidence';
  end if;
  reset role;
  if pg_temp.profile_evidence_state(v_profiles, v_reports) is distinct from v_before then
    raise exception 'The missing-profile read changed other database state';
  end if;

  if exists (select from public.audit_events where action = v_read_action and (
      actor_user_id is distinct from v_reviewer or subject_type is distinct from 'creator_safety_report'
      or request_id is not null or subject_id is null
    )) then
    raise exception 'A profile evidence audit exposed the wrong actor, subject or request';
  end if;
  select jsonb_agg(jsonb_build_object('report_id', subject_id, 'details', details)
    order by subject_id, details->>'updated_since_report') into v_audits
  from public.audit_events where action = v_read_action;
  if v_audits is distinct from (
    select jsonb_agg(jsonb_build_object('report_id', report_id,
      'details', jsonb_build_object('profile_kind', kind, 'updated_since_report', changed))
      order by report_id, changed)
    from (values (v_creator_report, 'creator', false), (v_creator_report, 'creator', true),
      (v_brand_report, 'brand', false)) expected(report_id, kind, changed)
  ) then
    raise exception 'Each successful evidence read must write one redacted audit, and unavailable reads write none';
  end if;
end;
$$;

rollback;
select 'staff_safety_report_profile_evidence PASS' as result;

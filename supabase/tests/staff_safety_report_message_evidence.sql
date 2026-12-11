-- Run after the ordered campaign migrations in a disposable database.
begin;
set constraints all deferred;
select set_config('request.jwt.claim.sub', '', true);

insert into auth.users (id, email, email_confirmed_at) values
  ('ca150000-0000-4000-8000-000000000001', 'message-evidence-reporter@example.test', now()),
  ('ca150000-0000-4000-8000-000000000002', 'message-evidence-peer@example.test', now()),
  ('ca150000-0000-4000-8000-000000000003', 'message-evidence-reviewer@example.test', now()),
  ('ca150000-0000-4000-8000-000000000004', 'message-evidence-revoked@example.test', now()),
  ('ca150000-0000-4000-8000-000000000005', 'message-evidence-staff@example.test', now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
select gen_random_uuid(), 'creator', 'message_evidence_' || right(id::text, 1), 'Disposable Creator', id, now()
from auth.users where email in ('message-evidence-reporter@example.test', 'message-evidence-peer@example.test');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
select owner_user_id, id, 'complete' from public.profiles where handle in ('message_evidence_1', 'message_evidence_2');

insert into public.creator_profile_details (profile_id, experience, campaign_types, niches, creative_signature, work_example_urls)
select id, 'Experienced', '{ugc}', '{beauty}', '{storytelling,editing,demos}',
  '{https://work.example/one,https://work.example/two,https://studio.example/three}'
from public.profiles where handle in ('message_evidence_1', 'message_evidence_2');

insert into cosign_private.staff_accounts (user_id, revoked_at) values
  ('ca150000-0000-4000-8000-000000000003', null),
  ('ca150000-0000-4000-8000-000000000004', now()),
  ('ca150000-0000-4000-8000-000000000005', null);
insert into cosign_private.staff_capabilities (user_id, capability) values
  ('ca150000-0000-4000-8000-000000000003', 'creator_safety_reports:review'),
  ('ca150000-0000-4000-8000-000000000004', 'creator_safety_reports:review'),
  ('ca150000-0000-4000-8000-000000000005', 'support_tickets:review');

do $$
declare
  v_rpc regprocedure := 'public.get_staff_safety_report_message_evidence(uuid)'::regprocedure;
  v_table regclass;
begin
  if has_function_privilege('anon', v_rpc, 'execute')
      or has_function_privilege('service_role', v_rpc, 'execute')
      or not has_function_privilege('authenticated', v_rpc, 'execute')
      or has_function_privilege('authenticated', v_rpc, 'execute with grant option')
      or exists (
        select 1 from pg_catalog.pg_proc p cross join lateral pg_catalog.aclexplode(p.proacl) acl
        where p.oid = v_rpc and acl.grantee not in (p.proowner, 'authenticated'::regrole::oid)
      ) then
    raise exception 'Staff message evidence has unexpected function grants';
  end if;
  foreach v_table in array array[
    'cosign_private.creator_safety_reports'::regclass,
    'public.deal_private_messages'::regclass,
    'public.campaign_room_messages'::regclass,
    'public.creator_friend_messages'::regclass
  ] loop
    if has_table_privilege('anon', v_table, 'select') or has_table_privilege('authenticated', v_table, 'select')
        or has_any_column_privilege('anon', v_table, 'select')
        or has_any_column_privilege('authenticated', v_table, 'select') then
      raise exception 'Staff message evidence exposes direct evidence table access: %', v_table;
    end if;
  end loop;
end;
$$;

do $$
declare
  v_reporter uuid := 'ca150000-0000-4000-8000-000000000001';
  v_peer uuid := 'ca150000-0000-4000-8000-000000000002';
  v_reviewer uuid := 'ca150000-0000-4000-8000-000000000003';
  v_historical_reporter uuid := 'ca150000-0000-4000-8000-000000000005';
  v_reporter_profile uuid;
  v_peer_profile uuid;
  v_campaign public.campaigns%rowtype;
  v_brand uuid;
  v_deal uuid;
  v_deal_message uuid := gen_random_uuid();
  v_room_message uuid := gen_random_uuid();
  v_friend_message uuid := gen_random_uuid();
  v_unreported_message uuid := gen_random_uuid();
  v_deal_body text := E'Deal\tmessage\nwith  two spaces and café';
  v_room_body text := E'Room\nannouncement\twith 猫';
  v_friend_body text := E'Friend message\nwith an emoji 🙂 and  two spaces';
  v_friend_connection uuid;
  v_friend_thread uuid;
  v_case record;
  v_denied record;
  v_evidence jsonb;
  v_report_id uuid;
  v_report_ids uuid[] := '{}';
  v_hidden_ids uuid[] := '{}';
  v_audited jsonb;
  v_expected_audits jsonb := '{}';
  v_erased_report uuid := gen_random_uuid();
begin
  select id into strict v_reporter_profile from public.profiles where owner_user_id = v_reporter;
  select id into strict v_peer_profile from public.profiles where owner_user_id = v_peer;
  select campaign.* into strict v_campaign from public.campaigns campaign
  join public.brand_workspaces workspace on workspace.id = campaign.brand_workspace_id
  join public.profiles brand on brand.id = workspace.profile_id
  where brand.handle = 'verified_email_brand' and campaign.kind = 'ugc'
    and campaign.visibility = 'public' and campaign.state = 'published';
  select user_id into strict v_brand from public.brand_memberships
  where workspace_id = v_campaign.brand_workspace_id and role = 'owner' and revoked_at is null;

  perform set_config('request.jwt.claim.sub', v_brand::text, true);
  v_deal := public.send_campaign_outreach_offer(v_brand, v_campaign.brand_workspace_id,
    v_campaign.id, v_campaign.published_version, v_reporter_profile, gen_random_uuid(), v_deal_message, v_deal_body);
  perform public.send_campaign_room_message(v_campaign.id, v_room_message, 'announcement', v_room_body);

  insert into public.creator_friend_connections (user_low_id, user_high_id, requested_by_user_id, state)
  values (v_reporter, v_peer, v_reporter, 'accepted') returning id into v_friend_connection;
  select id into strict v_friend_thread from public.creator_friend_threads where connection_id = v_friend_connection;
  insert into public.creator_friend_messages (id, thread_id, sender_user_id, body)
  values (v_friend_message, v_friend_thread, v_peer, v_friend_body),
    (v_unreported_message, v_friend_thread, v_peer, 'Disposable message without a safety report');

  perform set_config('request.jwt.claim.sub', v_reporter::text, true);
  set local role authenticated;
  v_hidden_ids := array_append(v_hidden_ids, public.submit_content_safety_report(
    'profile', v_peer_profile, null, null, 'other', 'Disposable profile report', gen_random_uuid()));
  for v_case in select * from (values
    ('deal_message', v_deal_message, v_deal, v_brand, v_deal_body),
    ('campaign_message', v_room_message, v_campaign.id, v_brand, v_room_body),
    ('friend_message', v_friend_message, v_friend_thread, v_peer, v_friend_body)
  ) as item(kind, message_id, context_id, sender_id, body) loop
    perform set_config('request.jwt.claim.sub', v_reporter::text, true);
    v_report_id := public.submit_content_safety_report(v_case.kind, v_case.message_id,
      v_case.context_id, null, 'other', 'Private report details stay out of evidence.', gen_random_uuid());
    if v_report_id is null then raise exception 'Unable to report fixture: %', v_case.kind; end if;
    v_report_ids := array_append(v_report_ids, v_report_id);
    v_expected_audits := v_expected_audits || jsonb_build_object(v_report_id::text, jsonb_build_object(
      'kind', v_case.kind, 'reads', case when v_case.kind = 'deal_message' then 2 else 1 end
    ));

    perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
    perform set_config('request.jwt.claim.aal', 'aal2', true);
    for v_attempt in 1..case when v_case.kind = 'deal_message' then 2 else 1 end loop
      select to_jsonb(evidence) into strict v_evidence
      from public.get_staff_safety_report_message_evidence(v_report_id) evidence;
      if v_evidence is distinct from jsonb_build_object('report_id', v_report_id,
          'content_kind', v_case.kind, 'content_id', v_case.message_id,
          'context_id', v_case.context_id, 'body', v_case.body)
          or convert_to(v_evidence->>'body', 'UTF8') is distinct from convert_to(v_case.body, 'UTF8') then
        raise exception 'Evidence changed the reported message bytes or returned extra fields: %', v_case.kind;
      end if;
    end loop;

    reset role;
    -- Model stale or inconsistent historical metadata without weakening the submit RPC.
    for v_denied in select * from (values
      (v_case.kind, gen_random_uuid(), v_case.context_id, v_case.sender_id),
      (v_case.kind, v_case.message_id, gen_random_uuid(), v_case.sender_id),
      (v_case.kind, v_case.message_id, v_case.context_id, v_reviewer),
      ('profile', v_case.message_id, null::uuid, v_case.sender_id)
    ) as denied(kind, message_id, context_id, sender_id) loop
      insert into cosign_private.creator_safety_reports
        (request_id, reporter_user_id, target_user_id, category, content_kind, content_id, content_context_id)
      values (gen_random_uuid(), v_historical_reporter, v_denied.sender_id, 'other', v_denied.kind,
        v_denied.message_id, v_denied.context_id) returning id into v_report_id;
      v_hidden_ids := array_append(v_hidden_ids, v_report_id);
    end loop;
    -- Even a reported message ID cannot serve as a report lookup key.
    v_hidden_ids := array_append(v_hidden_ids, v_case.message_id);
    set local role authenticated;
  end loop;
  reset role;

  insert into cosign_private.creator_safety_reports
    (id, request_id, reporter_user_id, target_user_id, category, content_kind, content_id, content_context_id)
  values (v_erased_report, v_erased_report, v_reporter, v_brand, 'other', 'deal_message', v_deal_message, v_deal);
  update cosign_private.creator_safety_reports set details = 'Details removed after account deletion.'
  where id = v_erased_report;
  v_hidden_ids := array_append(v_hidden_ids, v_erased_report);

  set local role authenticated;
  foreach v_report_id in array v_hidden_ids || array[v_unreported_message, gen_random_uuid(), null::uuid] loop
    if exists (select from public.get_staff_safety_report_message_evidence(v_report_id)) then
      raise exception 'Historical, missing, malformed, or unrelated report exposed evidence: %', v_report_id;
    end if;
  end loop;

  for v_denied in select * from (values
    (v_reporter, 'aal2', 'ordinary requester'),
    (v_reviewer, 'aal1', 'single-factor reviewer'),
    ('ca150000-0000-4000-8000-000000000004'::uuid, 'aal2', 'revoked reviewer'),
    ('ca150000-0000-4000-8000-000000000005'::uuid, 'aal2', 'staff without review capability')
  ) as actor(actor_id, assurance, label) loop
    perform set_config('request.jwt.claim.sub', v_denied.actor_id::text, true);
    perform set_config('request.jwt.claim.aal', v_denied.assurance, true);
    begin
      perform * from public.get_staff_safety_report_message_evidence(v_report_ids[1]);
      raise exception '% read reported evidence without current authorization', v_denied.label;
    exception when insufficient_privilege then
      if sqlerrm <> 'staff_operation_unavailable' then raise; end if;
    end;
  end loop;
  reset role;

  -- Replace only disposable message bodies to model each source's redacted state.
  update public.deal_private_messages set body = '[Message removed after account deletion]' where id = v_deal_message;
  update public.campaign_room_messages set body = '[Message removed after account deletion]' where id = v_room_message;
  update public.creator_friend_messages set body = '[Message removed after account deletion]' where id = v_friend_message;
  perform set_config('request.jwt.claim.sub', v_reviewer::text, true);
  perform set_config('request.jwt.claim.aal', 'aal2', true);
  set local role authenticated;
  foreach v_report_id in array v_report_ids loop
    if exists (select from public.get_staff_safety_report_message_evidence(v_report_id)) then
      raise exception 'Redacted message still exposed evidence: %', v_report_id;
    end if;
  end loop;
  reset role;

  if (select count(*) from public.audit_events
      where action = 'creator_safety_report_message_evidence_read') <> 4
      or exists (select 1 from public.audit_events
        where action = 'creator_safety_report_message_evidence_read' and (
          actor_user_id is distinct from v_reviewer or subject_type <> 'creator_safety_report'
          or request_id is not null or not (subject_id = any(v_report_ids))
          or details is distinct from jsonb_build_object('kind', v_expected_audits->subject_id::text->>'kind')
        )) then
    raise exception 'Audit rows must contain only the Staff actor, report ID, and exact kind for successful reads';
  end if;
  select jsonb_object_agg(subject_id::text, jsonb_build_object('kind', kind, 'reads', reads)) into v_audited
  from (select subject_id, details->>'kind' as kind, count(*) as reads from public.audit_events
    where action = 'creator_safety_report_message_evidence_read' group by 1, 2) reads_by_report;
  if v_audited is distinct from v_expected_audits then
    raise exception 'Each successful evidence read must write one audit row for the matching report';
  end if;
end;
$$;

rollback;
select 'staff_safety_report_message_evidence PASS' as result;

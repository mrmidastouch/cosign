-- Run after campaign_deliverable_definitions.sql on a disposable database.
do $$
begin
  if (select count(*) from pg_catalog.pg_tables
      where schemaname = 'public' and tablename in (
        'deal_deliverables', 'deal_deliverable_submissions',
        'deal_deliverable_review_events'
      ) and rowsecurity) <> 3
      or has_table_privilege('authenticated',
        'public.deal_deliverables', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'public.deal_deliverable_submissions', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'public.deal_deliverable_review_events', 'select,insert,update,delete')
      or has_table_privilege('authenticated',
        'cosign_private.deal_deliverable_requests', 'select')
      or has_function_privilege('anon',
        'public.submit_deal_deliverable_link(uuid,uuid,integer,uuid,text)',
        'execute')
      or not has_function_privilege('authenticated',
        'public.submit_deal_deliverable_link(uuid,uuid,integer,uuid,text)',
        'execute')
      or has_function_privilege('authenticated',
        'cosign_private.mutate_deal_deliverable(text,uuid,uuid,integer,uuid,text,text)',
        'execute') then
    raise exception 'deliverable RLS or grants are wrong';
  end if;
end;
$$;

-- Migration forty's test created a published version with an explicit item
-- and a real pinned deal. Migration forty-one must backfill its snapshot.
do $$
begin
  if not exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = current_setting('cosign.test.deliverable_deal')::uuid
      and item.campaign_item_id = '10000000-0000-0000-0000-000000000001'
      and item.position = 1 and item.title = 'Product demo video'
      and item.instructions = 'Show the item in use.'
  ) then
    raise exception 'migration did not backfill the pinned campaign checklist';
  end if;
end;
$$;
select set_config('cosign.test.deliverable_id', (
  select id::text from public.deal_deliverables
  where deal_id = current_setting('cosign.test.deliverable_deal')::uuid
  order by position limit 1
), false);

update public.deals set stage = 'in_progress'
where id = current_setting('cosign.test.deliverable_deal')::uuid;
update public.contract_versions set
  state = 'signed', legal_template_version = 'test-only',
  sent_at = now() - interval '1 minute', signed_at = now()
where deal_id = current_setting('cosign.test.deliverable_deal')::uuid
  and version = (select current_contract_version from public.deals
    where id = current_setting('cosign.test.deliverable_deal')::uuid);

-- Creator submits and replaces before review. The original link is retained
-- privately but only the current version is exposed until review starts.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
  v_result record;
  v_read record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 0,
    'b2000000-0000-0000-0000-000000000001',
    'https://creator.example/video/one'
  );
  if v_result.state <> 'submitted' or v_result.current_version <> 1 then
    raise exception 'first submission did not start at version one';
  end if;
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 0,
    'b2000000-0000-0000-0000-000000000001',
    'https://creator.example/video/one'
  );
  if v_result.state <> 'submitted' or v_result.current_version <> 1 then
    raise exception 'exact submission retry was not confirmed';
  end if;
  begin
    perform * from public.submit_deal_deliverable_link(
      v_deal, v_item, 0,
      'b2000000-0000-0000-0000-000000000001',
      'https://creator.example/video/changed'
    );
    raise exception 'changed submit reused an idempotency key' using errcode = 'PT000';
  exception when unique_violation then
    if sqlerrm <> 'deal_deliverable_request_conflict' then raise; end if;
  end;
  begin
    perform * from public.submit_deal_deliverable_link(
      v_deal, v_item, 1, 'b2000000-0000-0000-0000-000000000002',
      'javascript:alert(1)'
    );
    raise exception 'non-HTTPS link was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_deliverable_input' then raise; end if;
  end;
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 1, 'b2000000-0000-0000-0000-000000000003',
    'https://creator.example/video/two'
  );
  if v_result.state <> 'replaced_pre_review' or v_result.current_version <> 2 then
    raise exception 'pre-review replacement did not advance history';
  end if;
  select * into v_read from public.list_deal_deliverables(v_deal)
    where deliverable_id = v_item;
  if jsonb_array_length(v_read.submission_history) <> 1
      or v_read.current_url <> 'https://creator.example/video/two' then
    raise exception 'pre-review read exposed stale link history';
  end if;
  if not exists (
    select 1 from jsonb_array_elements(v_read.submission_history) submission
    where (submission->>'version')::integer = v_read.current_version
      and submission->>'url' = v_read.current_url
      and (submission->>'request_id')::uuid = v_read.current_request_id
      and (submission->>'submitted_at')::timestamptz = v_read.current_submitted_at
      and (submission->>'submitted_by_me')::boolean = v_read.current_submitted_by_me
  ) then
    raise exception 'current submission projection differs from same-version history';
  end if;
end;
$$;
reset role;

-- Brand starts review for the exact current version. The item lock means a
-- concurrent Creator replacement either wins before this call or is rejected.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
  v_result record;
  v_read record;
begin
  select * into v_result from public.begin_deal_deliverable_review(
    v_deal, v_item, 2, 'b2000000-0000-0000-0000-000000000004'
  );
  if v_result.state <> 'in_review' or v_result.current_version <> 2 then
    raise exception 'Brand review did not lock version two';
  end if;
  select * into v_result from public.begin_deal_deliverable_review(
    v_deal, v_item, 2, 'b2000000-0000-0000-0000-000000000004'
  );
  if v_result.state <> 'in_review' then
    raise exception 'exact review-start retry was not confirmed';
  end if;
  select * into v_read from public.list_deal_deliverables(v_deal)
    where deliverable_id = v_item;
  if jsonb_array_length(v_read.submission_history) <> 2
      or v_read.reviewed_version <> 2 then
    raise exception 'review did not reveal version history or pin its version';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.submit_deal_deliverable_link(
      current_setting('cosign.test.deliverable_deal')::uuid,
      current_setting('cosign.test.deliverable_id')::uuid, 2,
      'b2000000-0000-0000-0000-000000000005',
      'https://creator.example/video/three'
    );
    raise exception 'Creator replaced a link while it was in review'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_deliverable_not_replaceable' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
  v_result record;
begin
  select * into v_result from public.request_deal_deliverable_revision(
    v_deal, v_item, 2, 'b2000000-0000-0000-0000-000000000006',
    'Please show the product label clearly.'
  );
  if v_result.state <> 'revision_requested' or v_result.current_version <> 2 then
    raise exception 'revision request changed the submitted version';
  end if;
  begin
    perform public.request_deal_deliverable_revision(
      v_deal, v_item, 2, 'b2000000-0000-0000-0000-000000000007', '   '
    );
    raise exception 'blank revision feedback was accepted' using errcode = 'PT000';
  exception when invalid_parameter_value then
    if sqlerrm <> 'invalid_deal_deliverable_input' then raise; end if;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000091', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
  v_result record;
  v_read record;
begin
  select * into v_result from public.submit_deal_deliverable_link(
    v_deal, v_item, 2, 'b2000000-0000-0000-0000-000000000008',
    'https://creator.example/video/revised'
  );
  if v_result.state <> 'resubmitted' or v_result.current_version <> 3 then
    raise exception 'revision submission did not create version three';
  end if;
  select * into v_read from public.list_deal_deliverables(v_deal)
    where deliverable_id = v_item;
  if jsonb_array_length(v_read.submission_history) <> 3
      or jsonb_array_length(v_read.review_history) <> 2
      or not exists (
        select 1 from jsonb_array_elements(v_read.review_history) event
        where event->>'feedback' = 'Please show the product label clearly.'
      ) then
    raise exception 'revision history is incomplete or feedback is missing';
  end if;
  if not exists (
    select 1 from jsonb_array_elements(v_read.submission_history) submission
    where (submission->>'version')::integer = v_read.current_version
      and submission->>'url' = v_read.current_url
      and (submission->>'request_id')::uuid = v_read.current_request_id
      and (submission->>'submitted_at')::timestamptz = v_read.current_submitted_at
      and (submission->>'submitted_by_me')::boolean = v_read.current_submitted_by_me
  ) then
    raise exception 'resubmitted projection differs from same-version history';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_deal')::uuid;
  v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
  v_result record;
begin
  select * into v_result from public.begin_deal_deliverable_review(
    v_deal, v_item, 3, 'b2000000-0000-0000-0000-000000000009'
  );
  if v_result.state <> 'in_review' then
    raise exception 'Brand could not review the revised version';
  end if;
  select * into v_result from public.approve_deal_deliverable(
    v_deal, v_item, 3, 'b2000000-0000-0000-0000-000000000010'
  );
  if v_result.state <> 'approved' or v_result.current_version <> 3 then
    raise exception 'final review did not approve version three';
  end if;
  if (select stage from public.deals where id = v_deal) <> 'in_progress' then
    raise exception 'per-item approval changed the deal or payment state';
  end if;
  begin
    perform * from public.approve_deal_deliverable(
      v_deal, v_item, 3, 'b2000000-0000-0000-0000-000000000011'
    );
    raise exception 'duplicate approval transition succeeded'
      using errcode = 'PT000';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'deal_deliverable_not_in_review' then raise; end if;
  end;
end;
$$;
reset role;

do $$
declare v_item uuid := current_setting('cosign.test.deliverable_id')::uuid;
begin
  if (select count(*) from public.in_app_notifications
      where source_kind = 'deliverable'
        and recipient_user_id = '00000000-0000-0000-0000-000000000006'
        and event_type = 'deliverable_submitted') <> 3
      or (select count(*) from public.in_app_notifications
        where source_kind = 'deliverable'
          and recipient_user_id = '00000000-0000-0000-0000-000000000091'
          and event_type in ('revision_requested', 'deliverable_approved')) <> 2
      or (select count(*) from public.audit_events
        where subject_type = 'deal_deliverable'
          and subject_id = v_item) < 7 then
    raise exception 'deliverable events, notifications, or audit are missing';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000026', false);
set role authenticated;
do $$
begin
  begin
    perform * from public.list_deal_deliverables(
      current_setting('cosign.test.deliverable_deal')::uuid
    );
    raise exception 'unrelated Brand read another workspace''s deliverables'
      using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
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
    perform * from public.list_deal_deliverables(
      current_setting('cosign.test.deliverable_deal')::uuid
    );
    raise exception 'unrelated Creator read another deal''s deliverables'
      using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
  begin
    perform * from public.submit_deal_deliverable_link(
      current_setting('cosign.test.deliverable_deal')::uuid,
      current_setting('cosign.test.deliverable_id')::uuid, 3,
      'b2000000-0000-0000-0000-000000000012',
      'https://creator.example/video/four'
    );
    raise exception 'unrelated Creator submitted on another deal'
      using errcode = 'PT000';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

select 'deal_deliverable_submissions PASS' as result;

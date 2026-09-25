-- Deal-pinned deliverables have a link submission/review workflow with an
-- immutable version history. Work is permitted only for the signed current
-- contract on an in-progress deal. Per-item approval never changes payment.
-- Existing deals receive rows from their pinned checklist; no checklist is
-- inferred from the legacy summary. No client table writes are granted.
-- Tests: deal_deliverable_submissions.sql covers roles, history, retries,
-- link validation, version races, notifications, and unchanged deal/payment.

create type public.cosign_deliverable_state as enum (
  'not_started', 'submitted', 'replaced_pre_review', 'in_review',
  'revision_requested', 'resubmitted', 'approved'
);
grant usage on type public.cosign_deliverable_state to authenticated;

create table public.deal_deliverables (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  campaign_item_id uuid not null,
  position integer not null check (position between 1 and 50),
  title text not null check (char_length(title) between 1 and 120),
  instructions text check (instructions is null
    or char_length(instructions) <= 2000),
  state public.cosign_deliverable_state not null default 'not_started',
  current_version integer not null default 0 check (current_version >= 0),
  reviewed_version integer,
  review_started_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (deal_id, campaign_item_id),
  constraint deal_deliverables_state_version_check check (
    (state = 'not_started' and current_version = 0
      and reviewed_version is null and review_started_at is null)
    or (state in ('submitted', 'replaced_pre_review')
      and current_version > 0 and reviewed_version is null
      and review_started_at is null)
    or (state in ('in_review', 'revision_requested', 'resubmitted', 'approved')
      and current_version > 0 and reviewed_version is not null
      and review_started_at is not null)
  ),
  constraint deal_deliverables_reviewed_version_check check (
    reviewed_version is null or reviewed_version between 1 and current_version
  )
);
create index deal_deliverables_deal_position_idx
  on public.deal_deliverables (deal_id, position, id);
alter table public.deal_deliverables enable row level security;
revoke all on public.deal_deliverables from public, anon, authenticated;

create trigger deal_deliverables_updated_at before update
  on public.deal_deliverables for each row
  execute function cosign_private.set_updated_at();

create table public.deal_deliverable_submissions (
  deliverable_id uuid not null
    references public.deal_deliverables (id) on delete restrict,
  version integer not null check (version > 0),
  submitted_by_user_id uuid not null
    references auth.users (id) on delete restrict,
  url text not null check (
    char_length(url) between 12 and 2048
    and url ~* '^https://[^/?#[:space:]]+([/?#][^[:space:]]*)?$'
    and position('@' in split_part(
      split_part(substring(url from 9), '/', 1), '?', 1
    )) = 0
  ),
  submitted_at timestamptz not null default now(),
  request_id uuid not null,
  primary key (deliverable_id, version),
  unique (deliverable_id, request_id)
);
create index deal_deliverable_submissions_history_idx
  on public.deal_deliverable_submissions (deliverable_id, version desc);
alter table public.deal_deliverable_submissions enable row level security;
revoke all on public.deal_deliverable_submissions
  from public, anon, authenticated;

create table public.deal_deliverable_review_events (
  id uuid primary key default gen_random_uuid(),
  deliverable_id uuid not null
    references public.deal_deliverables (id) on delete restrict,
  submission_version integer not null check (submission_version > 0),
  event_type text not null check (event_type in (
    'review_started', 'revision_requested', 'approved'
  )),
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  feedback text check (feedback is null or
    (char_length(feedback) between 1 and 2000
      and feedback = pg_catalog.btrim(feedback))),
  request_id uuid not null,
  occurred_at timestamptz not null default now(),
  unique (deliverable_id, submission_version, event_type),
  unique (deliverable_id, request_id),
  constraint deliverable_review_feedback_check check (
    (event_type = 'revision_requested' and feedback is not null)
    or (event_type <> 'revision_requested' and feedback is null)
  )
);
create index deal_deliverable_review_history_idx
  on public.deal_deliverable_review_events
    (deliverable_id, occurred_at, id);
alter table public.deal_deliverable_review_events enable row level security;
revoke all on public.deal_deliverable_review_events
  from public, anon, authenticated;

create table cosign_private.deal_deliverable_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in (
    'submit_link', 'begin_review', 'request_revision', 'approve'
  )),
  deliverable_id uuid not null
    references public.deal_deliverables (id) on delete restrict,
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  resulting_state public.cosign_deliverable_state not null,
  resulting_version integer not null check (resulting_version >= 0),
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.deal_deliverable_requests enable row level security;
revoke all on cosign_private.deal_deliverable_requests
  from public, anon, authenticated;

-- Snapshot the explicit checklist on each deal so later campaign edits do not
-- change accepted work. Trigger and backfill share one idempotent seeder.
create function cosign_private.seed_deal_deliverables(p_deal_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.deal_deliverables (
    deal_id, campaign_item_id, position, title, instructions
  )
    select deal.id, (item.value->>'id')::uuid,
      item.ordinality::integer, item.value->>'title',
      nullif(item.value->>'instructions', '')
    from public.deals deal
    join public.campaign_versions version
      on version.campaign_id = deal.campaign_id
        and version.version = deal.campaign_version
    cross join lateral pg_catalog.jsonb_array_elements(
      version.deliverable_items
    ) with ordinality as item(value, ordinality)
    where deal.id = p_deal_id
  on conflict (deal_id, campaign_item_id) do nothing;
end;
$$;
revoke all on function cosign_private.seed_deal_deliverables(uuid)
  from public, anon, authenticated;

create function cosign_private.seed_deal_deliverables_after_insert()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform cosign_private.seed_deal_deliverables(new.id);
  return new;
end;
$$;
revoke all on function cosign_private.seed_deal_deliverables_after_insert()
  from public, anon, authenticated;
create trigger deals_seed_deliverables
  after insert on public.deals for each row
  execute function cosign_private.seed_deal_deliverables_after_insert();

do $$
declare v_deal record;
begin
  for v_deal in select id from public.deals loop
    perform cosign_private.seed_deal_deliverables(v_deal.id);
  end loop;
end;
$$;

-- Expand the existing durable role-specific in-app feed with the locked
-- deliverable events. Deep links identify the exact deal and deliverable.
alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check
  check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check
  check (source_kind in ('private', 'room', 'accept', 'application', 'deliverable'));

create function cosign_private.record_deliverable_notification(
  p_event_type text, p_request_id uuid, p_deal_id uuid,
  p_deliverable_id uuid, p_recipient_role text
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare v_deal public.deals%rowtype;
begin
  if p_event_type not in (
      'deliverable_submitted', 'revision_requested', 'deliverable_approved'
    ) or p_recipient_role not in ('brand', 'creator') then
    raise exception 'invalid_deliverable_notification'
      using errcode = '22023';
  end if;
  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null or not exists (
      select 1 from public.deal_deliverables item
      where item.id = p_deliverable_id and item.deal_id = v_deal.id
    ) then
    return;
  end if;

  if p_recipient_role = 'creator' then
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    ) values (
      v_deal.creator_user_id, 'creator', p_event_type, 'deliverable',
      p_request_id, v_deal.campaign_id, v_deal.id,
      v_deal.brand_workspace_id,
      '/deals/' || v_deal.id::text || '#deliverable-' || p_deliverable_id::text,
      now()
    ) on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
  else
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind,
      source_message_id, campaign_id, deal_id, brand_workspace_id,
      target_path, created_at
    )
      select membership.user_id, 'brand', p_event_type, 'deliverable',
        p_request_id, v_deal.campaign_id, v_deal.id,
        v_deal.brand_workspace_id,
        '/brand/inbox/' || v_deal.id::text || '?workspace='
          || v_deal.brand_workspace_id::text || '#deliverable-'
          || p_deliverable_id::text,
        now()
      from public.brand_memberships membership
      where membership.workspace_id = v_deal.brand_workspace_id
        and membership.revoked_at is null
        and membership.user_id <> v_deal.creator_user_id
    on conflict (source_kind, source_message_id, recipient_user_id)
      do nothing;
  end if;
end;
$$;
revoke all on function cosign_private.record_deliverable_notification(
  text, uuid, uuid, uuid, text
) from public, anon, authenticated;

create function cosign_private.mutate_deal_deliverable(
  p_operation text, p_deal_id uuid, p_deliverable_id uuid,
  p_expected_version integer, p_request_id uuid,
  p_url text default null, p_feedback text default null
)
returns table (
  deliverable_id uuid,
  state public.cosign_deliverable_state,
  current_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_item public.deal_deliverables%rowtype;
  v_prior cosign_private.deal_deliverable_requests%rowtype;
  v_payload jsonb;
  v_url text := pg_catalog.btrim(p_url);
  v_feedback text := pg_catalog.btrim(p_feedback);
  v_next_state public.cosign_deliverable_state;
  v_next_version integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_operation not in (
      'submit_link', 'begin_review', 'request_revision', 'approve'
    ) or p_deal_id is null or p_deliverable_id is null
      or p_expected_version is null or p_expected_version < 0
      or p_request_id is null then
    raise exception 'invalid_deal_deliverable_request'
      using errcode = '22023';
  end if;
  if (p_operation = 'submit_link' and (
        p_feedback is not null or v_url is null
        or char_length(v_url) < 12 or char_length(v_url) > 2048
        or v_url !~* '^https://[^/?#[:space:]]+([/?#][^[:space:]]*)?$'
        or position('@' in split_part(
          split_part(substring(v_url from 9), '/', 1), '?', 1
        )) > 0
      )) or (p_operation <> 'submit_link' and p_url is not null)
      or (p_operation = 'request_revision' and (
        p_feedback is null or char_length(v_feedback) < 1
        or char_length(v_feedback) > 2000
      )) or (p_operation <> 'request_revision' and p_feedback is not null) then
    raise exception 'invalid_deal_deliverable_input'
      using errcode = '22023';
  end if;

  -- A single deal row lock serializes replacement against Brand review.
  select * into v_deal from public.deals deal
    where deal.id = p_deal_id for update;
  if v_deal.id is null or not (
      v_deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_deal.brand_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      )
    ) then
    raise exception 'deal_deliverable_unavailable' using errcode = '42501';
  end if;
  if (p_operation = 'submit_link' and v_actor <> v_deal.creator_user_id)
      or (p_operation <> 'submit_link' and not exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = v_deal.brand_workspace_id
          and membership.user_id = v_actor
          and membership.revoked_at is null
      )) then
    raise exception 'deal_deliverable_action_unavailable'
      using errcode = '42501';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'operation', p_operation, 'deal_id', p_deal_id,
    'deliverable_id', p_deliverable_id,
    'expected_version', p_expected_version, 'url', v_url,
    'feedback', v_feedback
  );
  select * into v_prior from cosign_private.deal_deliverable_requests request
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> p_operation
        or v_prior.deliverable_id <> p_deliverable_id
        or v_prior.payload <> v_payload then
      raise exception 'deal_deliverable_request_conflict'
        using errcode = '23505';
    end if;
    return query select p_deliverable_id,
      v_prior.resulting_state, v_prior.resulting_version;
    return;
  end if;

  if v_deal.stage <> 'in_progress'::public.cosign_deal_stage
      or not exists (
        select 1 from public.contract_versions contract
        where contract.deal_id = v_deal.id
          and contract.version = v_deal.current_contract_version
          and contract.state = 'signed'::public.cosign_contract_state
          and contract.signed_at is not null
      ) then
    raise exception 'deal_not_ready_for_deliverables'
      using errcode = '55000';
  end if;

  select * into v_item from public.deal_deliverables item
    where item.id = p_deliverable_id and item.deal_id = v_deal.id
    for update;
  if v_item.id is null then
    raise exception 'deal_deliverable_unavailable' using errcode = '42501';
  end if;
  if p_expected_version <> v_item.current_version then
    raise exception 'deal_deliverable_version_changed'
      using errcode = '40001';
  end if;

  if p_operation = 'submit_link' then
    if v_item.state not in (
        'not_started', 'submitted', 'replaced_pre_review',
        'revision_requested', 'resubmitted'
      ) then
      raise exception 'deal_deliverable_not_replaceable'
        using errcode = '55000';
    end if;
    v_next_version := v_item.current_version + 1;
    v_next_state := case
      when v_item.review_started_at is not null
        then 'resubmitted'::public.cosign_deliverable_state
      when v_item.current_version = 0
        then 'submitted'::public.cosign_deliverable_state
      else 'replaced_pre_review'::public.cosign_deliverable_state
    end;
    insert into public.deal_deliverable_submissions (
      deliverable_id, version, submitted_by_user_id, url, request_id
    ) values (
      v_item.id, v_next_version, v_actor, v_url, p_request_id
    );
    update public.deal_deliverables item set
      current_version = v_next_version, state = v_next_state
      where item.id = v_item.id;
    perform cosign_private.record_deliverable_notification(
      'deliverable_submitted', p_request_id, v_deal.id, v_item.id, 'brand'
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_deliverable_link_submitted', 'deal_deliverable',
      v_item.id, p_request_id,
      pg_catalog.jsonb_build_object('version', v_next_version)
    );
  elsif p_operation = 'begin_review' then
    if v_item.state not in ('submitted', 'replaced_pre_review', 'resubmitted')
        or p_expected_version < 1 then
      raise exception 'deal_deliverable_not_reviewable'
        using errcode = '55000';
    end if;
    v_next_version := v_item.current_version;
    v_next_state := 'in_review'::public.cosign_deliverable_state;
    update public.deal_deliverables item set state = v_next_state,
      reviewed_version = v_item.current_version,
      review_started_at = coalesce(item.review_started_at, now())
      where item.id = v_item.id;
    insert into public.deal_deliverable_review_events (
      deliverable_id, submission_version, event_type, actor_user_id, request_id
    ) values (v_item.id, v_next_version, 'review_started', v_actor, p_request_id);
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_deliverable_review_started', 'deal_deliverable',
      v_item.id, p_request_id,
      pg_catalog.jsonb_build_object('version', v_next_version)
    );
  elsif p_operation = 'request_revision' then
    if v_item.state <> 'in_review'
        or v_item.reviewed_version <> p_expected_version then
      raise exception 'deal_deliverable_not_in_review'
        using errcode = '55000';
    end if;
    v_next_version := v_item.current_version;
    v_next_state := 'revision_requested'::public.cosign_deliverable_state;
    update public.deal_deliverables item set state = v_next_state
      where item.id = v_item.id;
    insert into public.deal_deliverable_review_events (
      deliverable_id, submission_version, event_type, actor_user_id,
      feedback, request_id
    ) values (
      v_item.id, p_expected_version, 'revision_requested', v_actor,
      v_feedback, p_request_id
    );
    perform cosign_private.record_deliverable_notification(
      'revision_requested', p_request_id, v_deal.id, v_item.id, 'creator'
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_deliverable_revision_requested', 'deal_deliverable',
      v_item.id, p_request_id,
      pg_catalog.jsonb_build_object('version', p_expected_version)
    );
  else
    if v_item.state <> 'in_review'
        or v_item.reviewed_version <> p_expected_version then
      raise exception 'deal_deliverable_not_in_review'
        using errcode = '55000';
    end if;
    v_next_version := v_item.current_version;
    v_next_state := 'approved'::public.cosign_deliverable_state;
    update public.deal_deliverables item set state = v_next_state
      where item.id = v_item.id;
    insert into public.deal_deliverable_review_events (
      deliverable_id, submission_version, event_type, actor_user_id, request_id
    ) values (
      v_item.id, p_expected_version, 'approved', v_actor, p_request_id
    );
    perform cosign_private.record_deliverable_notification(
      'deliverable_approved', p_request_id, v_deal.id, v_item.id, 'creator'
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'deal_deliverable_approved', 'deal_deliverable',
      v_item.id, p_request_id,
      pg_catalog.jsonb_build_object('version', p_expected_version)
    );
  end if;

  insert into cosign_private.deal_deliverable_requests (
    actor_user_id, request_id, operation, deliverable_id, payload,
    resulting_state, resulting_version
  ) values (
    v_actor, p_request_id, p_operation, v_item.id, v_payload,
    v_next_state, v_next_version
  );
  return query select v_item.id, v_next_state, v_next_version;
end;
$$;
revoke all on function cosign_private.mutate_deal_deliverable(
  text, uuid, uuid, integer, uuid, text, text
) from public, anon, authenticated;

create function public.submit_deal_deliverable_link(
  p_deal_id uuid, p_deliverable_id uuid, p_expected_version integer,
  p_request_id uuid, p_url text
)
returns table (
  deliverable_id uuid, state public.cosign_deliverable_state,
  current_version integer
)
language sql security definer set search_path = ''
as $$
  select * from cosign_private.mutate_deal_deliverable(
    'submit_link', p_deal_id, p_deliverable_id, p_expected_version,
    p_request_id, p_url, null
  );
$$;
revoke all on function public.submit_deal_deliverable_link(
  uuid, uuid, integer, uuid, text
) from public, anon, authenticated;
grant execute on function public.submit_deal_deliverable_link(
  uuid, uuid, integer, uuid, text
) to authenticated;

create function public.begin_deal_deliverable_review(
  p_deal_id uuid, p_deliverable_id uuid, p_expected_version integer,
  p_request_id uuid
)
returns table (
  deliverable_id uuid, state public.cosign_deliverable_state,
  current_version integer
)
language sql security definer set search_path = ''
as $$
  select * from cosign_private.mutate_deal_deliverable(
    'begin_review', p_deal_id, p_deliverable_id, p_expected_version,
    p_request_id, null, null
  );
$$;
revoke all on function public.begin_deal_deliverable_review(
  uuid, uuid, integer, uuid
) from public, anon, authenticated;
grant execute on function public.begin_deal_deliverable_review(
  uuid, uuid, integer, uuid
) to authenticated;

create function public.request_deal_deliverable_revision(
  p_deal_id uuid, p_deliverable_id uuid, p_expected_version integer,
  p_request_id uuid, p_feedback text
)
returns table (
  deliverable_id uuid, state public.cosign_deliverable_state,
  current_version integer
)
language sql security definer set search_path = ''
as $$
  select * from cosign_private.mutate_deal_deliverable(
    'request_revision', p_deal_id, p_deliverable_id, p_expected_version,
    p_request_id, null, p_feedback
  );
$$;
revoke all on function public.request_deal_deliverable_revision(
  uuid, uuid, integer, uuid, text
) from public, anon, authenticated;
grant execute on function public.request_deal_deliverable_revision(
  uuid, uuid, integer, uuid, text
) to authenticated;

create function public.approve_deal_deliverable(
  p_deal_id uuid, p_deliverable_id uuid, p_expected_version integer,
  p_request_id uuid
)
returns table (
  deliverable_id uuid, state public.cosign_deliverable_state,
  current_version integer
)
language sql security definer set search_path = ''
as $$
  select * from cosign_private.mutate_deal_deliverable(
    'approve', p_deal_id, p_deliverable_id, p_expected_version,
    p_request_id, null, null
  );
$$;
revoke all on function public.approve_deal_deliverable(
  uuid, uuid, integer, uuid
) from public, anon, authenticated;
grant execute on function public.approve_deal_deliverable(
  uuid, uuid, integer, uuid
) to authenticated;

create function public.list_deal_deliverables(p_deal_id uuid)
returns table (
  deliverable_id uuid,
  campaign_item_id uuid,
  item_position integer,
  title text,
  instructions text,
  state public.cosign_deliverable_state,
  current_version integer,
  workflow_open boolean,
  reviewed_version integer,
  review_started_at timestamptz,
  current_url text,
  current_request_id uuid,
  current_submitted_at timestamptz,
  current_submitted_by_me boolean,
  submission_history jsonb,
  review_history jsonb
)
language plpgsql stable security definer set search_path = ''
as $$
declare v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or not exists (
      select 1 from public.deals deal
      where deal.id = p_deal_id and (
        deal.creator_user_id = v_actor or exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = v_actor and membership.revoked_at is null
        )
      )
    ) then
    raise exception 'deal_deliverable_unavailable' using errcode = '42501';
  end if;

  return query
    select item.id, item.campaign_item_id, item.position, item.title,
      item.instructions, item.state, item.current_version,
      (deal.stage = 'in_progress'::public.cosign_deal_stage and exists (
        select 1 from public.contract_versions contract
        where contract.deal_id = deal.id
          and contract.version = deal.current_contract_version
          and contract.state = 'signed'::public.cosign_contract_state
          and contract.signed_at is not null
      )),
      item.reviewed_version, item.review_started_at,
      current_submission.url, current_submission.request_id,
      current_submission.submitted_at,
      coalesce(current_submission.submitted_by_user_id = v_actor, false),
      coalesce(history.submissions, '[]'::jsonb),
      coalesce(reviews.events, '[]'::jsonb)
    from public.deal_deliverables item
    join public.deals deal on deal.id = item.deal_id
    left join public.deal_deliverable_submissions current_submission
      on current_submission.deliverable_id = item.id
        and current_submission.version = item.current_version
    left join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'version', submission.version,
        'url', submission.url,
        'request_id', submission.request_id,
        'submitted_at', submission.submitted_at,
        'submitted_by_me', submission.submitted_by_user_id = v_actor
      ) order by submission.version desc) as submissions
      from public.deal_deliverable_submissions submission
      where submission.deliverable_id = item.id
        and (item.review_started_at is not null
          or submission.version = item.current_version)
    ) history on true
    left join lateral (
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
        'version', event.submission_version,
        'event', event.event_type,
        'feedback', event.feedback,
        'occurred_at', event.occurred_at,
        'by_me', event.actor_user_id = v_actor
      ) order by event.occurred_at, event.id) as events
      from public.deal_deliverable_review_events event
      where event.deliverable_id = item.id
    ) reviews on true
    where item.deal_id = p_deal_id
    order by item.position, item.id;
end;
$$;
revoke all on function public.list_deal_deliverables(uuid)
  from public, anon, authenticated;
grant execute on function public.list_deal_deliverables(uuid)
  to authenticated;

-- Completion disputes are private, party-scoped records mediated by an AAL2
-- Cosign operator. The flow is source-only until the contract policy is ready
-- and the native preview flag is explicitly enabled. No payment is initiated.

begin;

create table cosign_private.deal_completion_disputes (
  id uuid primary key default gen_random_uuid(),
  deal_id uuid not null references public.deals (id) on delete restrict,
  creator_user_id uuid references auth.users (id) on delete restrict,
  brand_workspace_id uuid not null references public.brand_workspaces (id) on delete restrict,
  brand_filed_by_user_id uuid references auth.users (id) on delete restrict,
  contract_version integer not null check (contract_version > 0),
  deliverable_id uuid not null references public.deal_deliverables (id) on delete restrict,
  deliverable_version integer not null check (deliverable_version > 0),
  reason_code text not null check (reason_code in (
    'scope_mismatch', 'missing_work', 'quality_concern', 'other'
  )),
  brand_statement text not null check (
    char_length(brand_statement) between 20 and 4000
    and brand_statement = pg_catalog.btrim(brand_statement)
  ),
  status text not null default 'open' check (status in (
    'open', 'creator_responded', 'creator_upheld', 'brand_upheld'
  )),
  version integer not null default 1 check (version > 0),
  filed_request_id uuid not null unique,
  filed_at timestamptz not null default pg_catalog.clock_timestamp(),
  creator_response text check (creator_response is null or (
    char_length(creator_response) between 20 and 4000
    and creator_response = pg_catalog.btrim(creator_response)
  )),
  response_request_id uuid unique,
  responded_at timestamptz,
  outcome text check (outcome is null or outcome in (
    'creator_upheld', 'brand_upheld'
  )),
  resolution_summary text check (resolution_summary is null or (
    char_length(resolution_summary) between 20 and 2000
    and resolution_summary = pg_catalog.btrim(resolution_summary)
  )),
  resolved_by_user_id uuid references auth.users (id) on delete restrict,
  resolution_request_id uuid unique,
  resolved_at timestamptz,
  constraint deal_completion_dispute_party_keys unique (id, deal_id),
  constraint deal_completion_dispute_resolution_shape check (
    (status in ('open', 'creator_responded') and outcome is null
      and resolution_summary is null and resolved_by_user_id is null
      and resolution_request_id is null and resolved_at is null)
    or (status in ('creator_upheld', 'brand_upheld') and outcome = status
      and resolution_summary is not null
      and resolution_request_id is not null and resolved_at is not null)
  ),
  constraint deal_completion_dispute_response_shape check (
    (creator_response is null and response_request_id is null and responded_at is null)
    or (creator_response is not null and response_request_id is not null and responded_at is not null)
  ),
  constraint deal_completion_dispute_status_version check (
    (status = 'open' and version = 1 and creator_response is null)
    or (status = 'creator_responded' and version = 2 and creator_response is not null)
    or (status in ('creator_upheld', 'brand_upheld') and (
      (creator_response is null and version = 2)
      or (creator_response is not null and version = 3)
    ))
  )
);
create unique index deal_completion_disputes_one_active_per_deal
  on cosign_private.deal_completion_disputes (deal_id)
  where status in ('open', 'creator_responded');
create index deal_completion_disputes_staff_queue_idx
  on cosign_private.deal_completion_disputes (filed_at desc, id desc);
alter table cosign_private.deal_completion_disputes enable row level security;
revoke all on cosign_private.deal_completion_disputes
  from public, anon, authenticated;

create table cosign_private.deal_completion_dispute_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in ('file', 'respond', 'resolve')),
  deal_id uuid not null references public.deals (id) on delete restrict,
  dispute_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  resulting_status text not null check (resulting_status in (
    'open', 'creator_responded', 'creator_upheld', 'brand_upheld'
  )),
  resulting_stage public.cosign_deal_stage not null,
  created_at timestamptz not null default pg_catalog.clock_timestamp(),
  primary key (actor_user_id, request_id),
  foreign key (dispute_id, deal_id)
    references cosign_private.deal_completion_disputes (id, deal_id) on delete restrict
);
alter table cosign_private.deal_completion_dispute_requests enable row level security;
revoke all on cosign_private.deal_completion_dispute_requests
  from public, anon, authenticated;

-- The relational erasure worker nulls non-key Auth references and retains
-- required case history. Replace party-authored narrative with a fixed marker
-- when the corresponding account is erased; never copy it into audit details.
create function cosign_private.redact_deal_completion_dispute_for_account_deletion()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_owner uuid := nullif(pg_catalog.current_setting(
    'cosign.account_deletion_owner_user_id', true
  ), '')::uuid;
begin
  if cosign_private.account_deletion_redaction_context() and v_owner is not null then
    if old.creator_user_id = v_owner and new.creator_user_id is null then
      new.creator_response := case when old.creator_response is null then null
        else '[redacted after account deletion]' end;
    end if;
    if old.brand_filed_by_user_id = v_owner and new.brand_filed_by_user_id is null then
      new.brand_statement := '[redacted after account deletion]';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.redact_deal_completion_dispute_for_account_deletion()
  from public, anon, authenticated, service_role;
create trigger deal_completion_dispute_account_redaction
  before update of creator_user_id, brand_filed_by_user_id, resolved_by_user_id
  on cosign_private.deal_completion_disputes
  for each row execute function cosign_private.redact_deal_completion_dispute_for_account_deletion();

create function cosign_private.deal_completion_dispute_contract_ready(p_deal_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    policy.ready
    and contract.state = 'signed'::public.cosign_contract_state
    and contract.signed_at is not null
    and contract.signing_policy_version = policy.policy_version
    and artifact.policy_version = policy.policy_version
    and artifact.legal_template_sha256 = policy.legal_template_sha256
    and artifact.consent_statement_sha256 = policy.consent_statement_sha256
    and contract.legal_template_sha256 = artifact.legal_template_sha256
    and contract.commercial_terms_sha256 = evidence.terms_sha256,
    false
  )
  from public.deals deal
  join public.contract_versions contract
    on contract.deal_id = deal.id and contract.version = deal.current_contract_version
  join cosign_private.deal_contract_lifecycle_artifacts artifact
    on artifact.deal_id = contract.deal_id and artifact.contract_version = contract.version
  join cosign_private.deal_contract_signature_evidence evidence
    on evidence.deal_id = contract.deal_id and evidence.contract_version = contract.version
  cross join lateral cosign_private.contract_policy_ready() policy
  where deal.id = p_deal_id
$$;
revoke all on function cosign_private.deal_completion_dispute_contract_ready(uuid)
  from public, anon, authenticated;

-- The original signed-contract stage guard permits start only from
-- signed_pre_start. Add one narrowly checked exception for the staff mediator
-- restoring a Brand-upheld dispute to in_progress. The transaction marker by
-- itself is insufficient: the matching resolved case and staff actor must
-- exist, and the current signed contract evidence is rechecked.
create or replace function cosign_private.guard_signed_contract_deal_stage()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_resolution_id uuid := nullif(pg_catalog.current_setting(
    'cosign.deal_completion_dispute_resolution', true
  ), '')::uuid;
  v_valid_signed_contract boolean;
  v_brand_upheld_resolution boolean := false;
begin
  if new.stage is not distinct from old.stage then return new; end if;
  if new.stage = 'signed_pre_start'::public.cosign_deal_stage then
    if old.stage not in (
        'contract_pending'::public.cosign_deal_stage,
        'accepted_or_outreach'::public.cosign_deal_stage
      ) or not exists (
        select 1 from public.contract_versions contract
        join cosign_private.deal_contract_signature_evidence evidence
          on evidence.deal_id = contract.deal_id
            and evidence.contract_version = contract.version
        where contract.deal_id = new.id
          and contract.version = new.current_contract_version
          and contract.state = 'signed'::public.cosign_contract_state
          and contract.signed_at is not null
          and contract.commercial_terms_sha256 = evidence.terms_sha256
      ) then
      raise exception 'signed_pre_start_requires_current_creator_signature'
        using errcode = '55000';
    end if;
  elsif new.stage = 'in_progress'::public.cosign_deal_stage then
    select exists (
      select 1 from public.contract_versions contract
      join cosign_private.deal_contract_signature_evidence evidence
        on evidence.deal_id = contract.deal_id
          and evidence.contract_version = contract.version
      where contract.deal_id = new.id
        and contract.version = new.current_contract_version
        and contract.state = 'signed'::public.cosign_contract_state
        and contract.signed_at is not null
        and contract.commercial_terms_sha256 = evidence.terms_sha256
    ) into v_valid_signed_contract;
    if old.stage = 'brand_dispute'::public.cosign_deal_stage
        and v_resolution_id is not null then
      select exists (
        select 1 from cosign_private.deal_completion_disputes dispute
        where dispute.id = v_resolution_id
          and dispute.deal_id = new.id
          and dispute.status = 'brand_upheld'
          and dispute.outcome = 'brand_upheld'
          and dispute.resolved_by_user_id = auth.uid()
      ) into v_brand_upheld_resolution;
    end if;
    if not coalesce(v_valid_signed_contract, false) or not (
        old.stage = 'signed_pre_start'::public.cosign_deal_stage
        or v_brand_upheld_resolution
      ) then
      raise exception 'deal_start_requires_signed_current_contract'
        using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_signed_contract_deal_stage()
  from public, anon, authenticated;

create function public.get_my_deal_completion_dispute(p_deal_id uuid)
returns table (
  dispute_id uuid,
  deal_id uuid,
  status text,
  version integer,
  reason_code text,
  brand_statement text,
  deliverable_id uuid,
  deliverable_title text,
  deliverable_version integer,
  creator_response text,
  outcome text,
  resolution_summary text,
  filed_at timestamptz,
  responded_at timestamptz,
  resolved_at timestamptz,
  creator_response_deadline_at timestamptz,
  creator_can_respond boolean
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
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
          and cosign_private.brand_workspace_member_has_permission(
            deal.brand_workspace_id, v_actor,
            'approve_deliverables', deal.campaign_id
          )
      )
    )
  ) then
    raise exception 'deal_completion_dispute_unavailable' using errcode = '42501';
  end if;
  return query
    select dispute.id, dispute.deal_id, dispute.status, dispute.version,
      dispute.reason_code, dispute.brand_statement, dispute.deliverable_id,
      item.title, dispute.deliverable_version, dispute.creator_response,
      dispute.outcome, dispute.resolution_summary, dispute.filed_at,
      dispute.responded_at, dispute.resolved_at,
      dispute.filed_at + interval '168 hours',
      dispute.status = 'open' and dispute.creator_response is null
        and dispute.filed_at > pg_catalog.statement_timestamp() - interval '168 hours'
    from cosign_private.deal_completion_disputes dispute
    join public.deal_deliverables item
      on item.id = dispute.deliverable_id and item.deal_id = dispute.deal_id
    where dispute.deal_id = p_deal_id
    order by dispute.filed_at desc, dispute.id desc
    limit 1;
end;
$$;
revoke all on function public.get_my_deal_completion_dispute(uuid)
  from public, anon;
grant execute on function public.get_my_deal_completion_dispute(uuid)
  to authenticated;

create function public.file_deal_completion_dispute(
  p_deal_id uuid,
  p_expected_stage public.cosign_deal_stage,
  p_deliverable_id uuid,
  p_expected_deliverable_version integer,
  p_reason_code text,
  p_statement text,
  p_request_id uuid
)
returns table (
  dispute_id uuid,
  status text,
  version integer,
  deal_stage public.cosign_deal_stage,
  filed_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_item public.deal_deliverables%rowtype;
  v_dispute cosign_private.deal_completion_disputes%rowtype;
  v_prior cosign_private.deal_completion_dispute_requests%rowtype;
  v_statement text := pg_catalog.btrim(p_statement);
  v_payload jsonb;
  v_hash text;
  v_policy record;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_deliverable_id is null
      or p_expected_deliverable_version is null or p_expected_deliverable_version < 1
      or p_request_id is null
      or p_expected_stage is distinct from 'creator_marked_complete'::public.cosign_deal_stage
      or p_reason_code is null
      or p_reason_code not in ('scope_mismatch', 'missing_work', 'quality_concern', 'other')
      or p_statement is null or pg_catalog.char_length(v_statement) < 20
      or pg_catalog.char_length(v_statement) > 4000 or p_statement <> v_statement then
    raise exception 'invalid_deal_completion_dispute' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
  where deal.id = p_deal_id and exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  ) for update of deal;
  if v_deal.id is null or not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
    raise exception 'deal_completion_dispute_unavailable' using errcode = '42501';
  end if;
  v_payload := pg_catalog.jsonb_build_object(
    'deal_id', p_deal_id, 'expected_stage', p_expected_stage,
    'deliverable_id', p_deliverable_id,
    'expected_deliverable_version', p_expected_deliverable_version,
    'reason_code', p_reason_code,
    'statement', v_statement
  );
  v_hash := pg_catalog.encode(pg_catalog.sha256(
    pg_catalog.convert_to(v_payload::text, 'UTF8')
  ), 'hex');
  select * into v_prior from cosign_private.deal_completion_dispute_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.operation <> 'file' or v_prior.deal_id <> p_deal_id
        or v_prior.payload_sha256 <> v_hash then
      raise exception 'deal_completion_dispute_request_conflict' using errcode = '23505';
    end if;
    select * into v_dispute from cosign_private.deal_completion_disputes dispute
      where dispute.id = v_prior.dispute_id;
    return query select v_dispute.id, v_dispute.status, v_dispute.version,
      v_deal.stage, v_dispute.filed_at;
    return;
  end if;
  if v_deal.stage <> p_expected_stage then
    raise exception 'deal_completion_dispute_stage_changed' using errcode = '40001';
  end if;
  if not cosign_private.deal_completion_dispute_contract_ready(v_deal.id) then
    raise exception 'deal_completion_dispute_legal_policy_unavailable' using errcode = '55000';
  end if;
  if exists (
    select 1 from public.deal_deliverables item
    where item.deal_id = v_deal.id and item.state <> 'approved'
  ) then
    raise exception 'deal_completion_dispute_deliverables_changed' using errcode = '55000';
  end if;
  select * into v_item from public.deal_deliverables item
    where item.id = p_deliverable_id and item.deal_id = v_deal.id
      and item.state = 'approved'
    for update;
  if v_item.id is null or v_item.current_version <> p_expected_deliverable_version then
    raise exception 'deal_completion_dispute_deliverable_changed' using errcode = '40001';
  end if;
  if v_item.current_version < 1 then
    raise exception 'deal_completion_dispute_deliverable_unavailable' using errcode = '42501';
  end if;
  if exists (
    select 1 from cosign_private.deal_completion_disputes dispute
    where dispute.deal_id = v_deal.id and dispute.status in ('open', 'creator_responded')
  ) then
    raise exception 'deal_completion_dispute_already_open' using errcode = '55000';
  end if;
  if exists (
    select 1 from cosign_private.deal_completion_disputes dispute
    where dispute.deal_id = v_deal.id
      and dispute.contract_version = v_deal.current_contract_version
      and dispute.deliverable_id = v_item.id
      and dispute.deliverable_version = v_item.current_version
      and dispute.outcome = 'creator_upheld'
  ) then
    raise exception 'deal_completion_dispute_already_upheld' using errcode = '55000';
  end if;
  select * into v_policy from cosign_private.contract_policy_ready();
  insert into cosign_private.deal_completion_disputes (
    deal_id, creator_user_id, brand_workspace_id, brand_filed_by_user_id,
    contract_version, deliverable_id, deliverable_version, reason_code,
    brand_statement, filed_request_id
  ) values (
    v_deal.id, v_deal.creator_user_id, v_deal.brand_workspace_id, v_actor,
    v_deal.current_contract_version, v_item.id, v_item.current_version,
    p_reason_code, v_statement, p_request_id
  ) returning * into v_dispute;
  update public.deals deal set stage = 'brand_dispute'::public.cosign_deal_stage
    where deal.id = v_deal.id;
  insert into cosign_private.deal_completion_dispute_requests (
    actor_user_id, request_id, operation, deal_id, dispute_id,
    expected_version, payload_sha256, resulting_status, resulting_stage
  ) values (
    v_actor, p_request_id, 'file', v_deal.id, v_dispute.id,
    1, v_hash, v_dispute.status, 'brand_dispute'
  );
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) select
    v_deal.creator_user_id, 'creator', 'completion_disputed', 'dispute',
    p_request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '/messages', v_dispute.filed_at
  where v_deal.creator_user_id is not null
  on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_completion_dispute_filed', 'deal_completion_dispute',
    v_dispute.id, p_request_id,
    pg_catalog.jsonb_build_object(
      'deal_id', v_deal.id, 'contract_version', v_deal.current_contract_version,
      'deliverable_id', v_item.id, 'deliverable_version', v_item.current_version,
      'reason_code', p_reason_code, 'policy_version', v_policy.policy_version
    )
  );
  return query select v_dispute.id, v_dispute.status, v_dispute.version,
    'brand_dispute'::public.cosign_deal_stage, v_dispute.filed_at;
end;
$$;
revoke all on function public.file_deal_completion_dispute(
  uuid, public.cosign_deal_stage, uuid, integer, text, text, uuid
) from public, anon;
grant execute on function public.file_deal_completion_dispute(
  uuid, public.cosign_deal_stage, uuid, integer, text, text, uuid
) to authenticated;

create function public.respond_to_deal_completion_dispute(
  p_dispute_id uuid,
  p_expected_version integer,
  p_response text,
  p_request_id uuid
)
returns table (dispute_id uuid, status text, version integer, responded_at timestamptz)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_dispute cosign_private.deal_completion_disputes%rowtype;
  v_prior cosign_private.deal_completion_dispute_requests%rowtype;
  v_response text := pg_catalog.btrim(p_response);
  v_payload jsonb;
  v_hash text;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_dispute_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or p_response is null
      or pg_catalog.char_length(v_response) < 20
      or pg_catalog.char_length(v_response) > 4000 or p_response <> v_response then
    raise exception 'invalid_deal_completion_dispute_response' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
  join cosign_private.deal_completion_disputes dispute on dispute.deal_id = deal.id
  where dispute.id = p_dispute_id and deal.creator_user_id = v_actor
  for update of deal;
  if v_deal.id is null then
    raise exception 'deal_completion_dispute_unavailable' using errcode = '42501';
  end if;
  select * into v_dispute from cosign_private.deal_completion_disputes dispute
    where dispute.id = p_dispute_id for update;
  v_payload := pg_catalog.jsonb_build_object(
    'dispute_id', p_dispute_id, 'expected_version', p_expected_version,
    'response', v_response
  );
  v_hash := pg_catalog.encode(pg_catalog.sha256(
    pg_catalog.convert_to(v_payload::text, 'UTF8')
  ), 'hex');
  select * into v_prior from cosign_private.deal_completion_dispute_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.operation <> 'respond' or v_prior.dispute_id <> p_dispute_id
        or v_prior.payload_sha256 <> v_hash then
      raise exception 'deal_completion_dispute_request_conflict' using errcode = '23505';
    end if;
    return query select v_dispute.id, v_dispute.status, v_dispute.version,
      v_dispute.responded_at;
    return;
  end if;
  if v_deal.stage <> 'brand_dispute'::public.cosign_deal_stage
      or v_dispute.status <> 'open' or v_dispute.version <> p_expected_version then
    raise exception 'deal_completion_dispute_changed' using errcode = '40001';
  end if;
  if v_dispute.filed_at <= pg_catalog.statement_timestamp() - interval '168 hours' then
    raise exception 'deal_completion_dispute_creator_response_window_closed'
      using errcode = '55000';
  end if;
  update cosign_private.deal_completion_disputes dispute set
    creator_response = v_response, response_request_id = p_request_id,
    responded_at = pg_catalog.clock_timestamp(), status = 'creator_responded',
    version = dispute.version + 1
  where dispute.id = v_dispute.id returning * into v_dispute;
  insert into cosign_private.deal_completion_dispute_requests (
    actor_user_id, request_id, operation, deal_id, dispute_id,
    expected_version, payload_sha256, resulting_status, resulting_stage
  ) values (
    v_actor, p_request_id, 'respond', v_deal.id, v_dispute.id,
    p_expected_version, v_hash, v_dispute.status, v_deal.stage
  );
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'dispute_response_received', 'dispute',
    p_request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/brand/inbox/' || v_deal.id::text || '?workspace=' || v_deal.brand_workspace_id::text,
    v_dispute.responded_at
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.revoked_at is null
    and cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, membership.user_id,
      'approve_deliverables', v_deal.campaign_id
    )
  on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_completion_dispute_response_received', 'deal_completion_dispute',
    v_dispute.id, p_request_id,
    pg_catalog.jsonb_build_object('deal_id', v_deal.id, 'version', v_dispute.version)
  );
  return query select v_dispute.id, v_dispute.status, v_dispute.version,
    v_dispute.responded_at;
end;
$$;
revoke all on function public.respond_to_deal_completion_dispute(uuid, integer, text, uuid)
  from public, anon;
grant execute on function public.respond_to_deal_completion_dispute(uuid, integer, text, uuid)
  to authenticated;

-- Permit the dispute resolver only to move the one disputed, approved item to
-- revision_requested. The capability-checked resolver sets this transaction
-- local marker after writing the matching Brand-upheld case result.
create or replace function cosign_private.guard_brand_deliverable_review_scope()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_dispute_id uuid;
begin
  if new.state is not distinct from old.state or v_actor is null then
    return new;
  end if;
  v_dispute_id := nullif(pg_catalog.current_setting(
    'cosign.deal_completion_dispute_resolution', true
  ), '')::uuid;
  if v_dispute_id is not null and old.state = 'approved'
      and new.state = 'revision_requested'
      and exists (
        select 1 from cosign_private.deal_completion_disputes dispute
        where dispute.id = v_dispute_id and dispute.deal_id = new.deal_id
          and dispute.deliverable_id = new.id
          and dispute.status = 'brand_upheld'
          and dispute.resolved_by_user_id = v_actor
          and dispute.deliverable_version = old.current_version
      ) then
    return new;
  end if;
  select * into v_deal from public.deals deal where deal.id = new.deal_id;
  if v_deal.id is null or v_actor = v_deal.creator_user_id then
    return new;
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'approve_deliverables', v_deal.campaign_id
  ) then
    raise exception 'brand_deliverable_review_scope_required' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_brand_deliverable_review_scope()
  from public, anon, authenticated;

create function public.list_staff_deal_completion_disputes(
  p_status text default 'open',
  p_before_at timestamptz default null,
  p_before_id uuid default null,
  p_limit integer default 26
)
returns table (
  dispute_id uuid,
  deal_id uuid,
  campaign_id uuid,
  brand_workspace_id uuid,
  brand_name text,
  creator_handle text,
  campaign_title text,
  status text,
  version integer,
  reason_code text,
  brand_statement text,
  deliverable_title text,
  deliverable_version integer,
  creator_response text,
  outcome text,
  resolution_summary text,
  filed_at timestamptz,
  responded_at timestamptz,
  resolved_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_dispute record;
  v_count integer := 0;
  v_page_id uuid := pg_catalog.gen_random_uuid();
begin
  if p_status is null or p_status not in ('open', 'creator_responded', 'resolved', 'all')
      or p_limit is null or p_limit < 1 or p_limit > 26
      or (p_before_at is null) <> (p_before_id is null) then
    raise exception 'invalid_deal_completion_dispute_page' using errcode = '22023';
  end if;
  for v_dispute in
    select dispute.*, deal.campaign_id, deal.brand_workspace_id,
      brand_profile.display_name as brand_name,
      creator_profile.handle as creator_handle,
      campaign_version.title as campaign_title,
      item.title as deliverable_title
    from cosign_private.deal_completion_disputes dispute
    join public.deals deal on deal.id = dispute.deal_id
    join public.brand_workspaces workspace on workspace.id = deal.brand_workspace_id
    join public.profiles brand_profile on brand_profile.id = workspace.profile_id
    left join public.profiles creator_profile on creator_profile.owner_user_id = deal.creator_user_id
      and creator_profile.kind = 'creator'
    join public.campaign_versions campaign_version
      on campaign_version.campaign_id = deal.campaign_id
      and campaign_version.version = deal.campaign_version
    join public.deal_deliverables item on item.id = dispute.deliverable_id
      and item.deal_id = dispute.deal_id
    where (p_status = 'all'
        or (p_status = 'resolved' and dispute.status in ('creator_upheld', 'brand_upheld'))
        or dispute.status = p_status)
      and (p_before_at is null
        or (dispute.filed_at, dispute.id) < (p_before_at, p_before_id))
    order by dispute.filed_at desc, dispute.id desc
    limit p_limit
  loop
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'deal_completion_dispute_viewed', 'deal_completion_dispute',
      v_dispute.id, pg_catalog.jsonb_build_object('status', v_dispute.status)
    );
    v_count := v_count + 1;
    dispute_id := v_dispute.id;
    deal_id := v_dispute.deal_id;
    campaign_id := v_dispute.campaign_id;
    brand_workspace_id := v_dispute.brand_workspace_id;
    brand_name := v_dispute.brand_name;
    creator_handle := v_dispute.creator_handle;
    campaign_title := v_dispute.campaign_title;
    status := v_dispute.status;
    version := v_dispute.version;
    reason_code := v_dispute.reason_code;
    brand_statement := v_dispute.brand_statement;
    deliverable_title := v_dispute.deliverable_title;
    deliverable_version := v_dispute.deliverable_version;
    creator_response := v_dispute.creator_response;
    outcome := v_dispute.outcome;
    resolution_summary := v_dispute.resolution_summary;
    filed_at := v_dispute.filed_at;
    responded_at := v_dispute.responded_at;
    resolved_at := v_dispute.resolved_at;
    return next;
  end loop;
  if v_count = p_limit then
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, details
    ) values (
      v_actor, 'deal_completion_dispute_page_loaded', 'deal_completion_dispute_page',
      v_page_id, pg_catalog.jsonb_build_object('status', p_status, 'limit', p_limit)
    );
  end if;
end;
$$;
revoke all on function public.list_staff_deal_completion_disputes(text, timestamptz, uuid, integer)
  from public, anon;
grant execute on function public.list_staff_deal_completion_disputes(text, timestamptz, uuid, integer)
  to authenticated;

create function public.resolve_deal_completion_dispute(
  p_dispute_id uuid,
  p_expected_version integer,
  p_outcome text,
  p_public_summary text,
  p_request_id uuid
)
returns table (
  dispute_id uuid,
  status text,
  version integer,
  deal_stage public.cosign_deal_stage,
  resolved_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('staff_access:manage');
  v_deal public.deals%rowtype;
  v_dispute cosign_private.deal_completion_disputes%rowtype;
  v_item public.deal_deliverables%rowtype;
  v_prior cosign_private.deal_completion_dispute_requests%rowtype;
  v_summary text := pg_catalog.btrim(p_public_summary);
  v_payload jsonb;
  v_hash text;
  v_next_stage public.cosign_deal_stage;
begin
  if p_dispute_id is null or p_expected_version is null or p_expected_version < 1
      or p_request_id is null or p_outcome is null
      or p_outcome not in ('creator_upheld', 'brand_upheld')
      or p_public_summary is null or pg_catalog.char_length(v_summary) < 20
      or pg_catalog.char_length(v_summary) > 2000 or p_public_summary <> v_summary then
    raise exception 'invalid_deal_completion_dispute_resolution' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
  join cosign_private.deal_completion_disputes dispute on dispute.deal_id = deal.id
  where dispute.id = p_dispute_id for update of deal;
  if v_deal.id is null then
    raise exception 'deal_completion_dispute_unavailable' using errcode = '42501';
  end if;
  select * into v_dispute from cosign_private.deal_completion_disputes dispute
    where dispute.id = p_dispute_id for update;
  v_payload := pg_catalog.jsonb_build_object(
    'dispute_id', p_dispute_id, 'expected_version', p_expected_version,
    'outcome', p_outcome, 'public_summary', v_summary
  );
  v_hash := pg_catalog.encode(pg_catalog.sha256(
    pg_catalog.convert_to(v_payload::text, 'UTF8')
  ), 'hex');
  select * into v_prior from cosign_private.deal_completion_dispute_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.operation <> 'resolve' or v_prior.dispute_id <> p_dispute_id
        or v_prior.payload_sha256 <> v_hash then
      raise exception 'deal_completion_dispute_request_conflict' using errcode = '23505';
    end if;
    return query select v_dispute.id, v_dispute.status, v_dispute.version,
      v_deal.stage, v_dispute.resolved_at;
    return;
  end if;
  if v_deal.stage <> 'brand_dispute'::public.cosign_deal_stage
      or v_dispute.status not in ('open', 'creator_responded')
      or v_dispute.version <> p_expected_version
      or v_deal.current_contract_version <> v_dispute.contract_version then
    raise exception 'deal_completion_dispute_changed' using errcode = '40001';
  end if;
  if v_dispute.status = 'open'
      and v_dispute.filed_at > pg_catalog.clock_timestamp() - interval '168 hours' then
    raise exception 'deal_completion_dispute_creator_response_window_open'
      using errcode = '55000';
  end if;
  if not cosign_private.deal_completion_dispute_contract_ready(v_deal.id) then
    raise exception 'deal_completion_dispute_legal_policy_unavailable' using errcode = '55000';
  end if;
  select * into v_item from public.deal_deliverables item
    where item.id = v_dispute.deliverable_id and item.deal_id = v_deal.id
    for update;
  if v_item.id is null or v_item.state <> 'approved'
      or v_item.current_version <> v_dispute.deliverable_version then
    raise exception 'deal_completion_dispute_deliverable_changed' using errcode = '40001';
  end if;
  if p_outcome = 'brand_upheld' and exists (
    select 1 from public.deal_deliverable_review_events event
    where event.deliverable_id = v_item.id
      and event.submission_version = v_dispute.deliverable_version
      and event.event_type = 'revision_requested'
  ) then
    raise exception 'deal_completion_dispute_revision_already_requested'
      using errcode = '55000';
  end if;
  update cosign_private.deal_completion_disputes dispute set
    status = p_outcome, outcome = p_outcome, resolution_summary = v_summary,
    resolved_by_user_id = v_actor, resolution_request_id = p_request_id,
    resolved_at = pg_catalog.clock_timestamp(), version = dispute.version + 1
  where dispute.id = v_dispute.id returning * into v_dispute;
  if p_outcome = 'creator_upheld' then
    v_next_stage := 'creator_marked_complete'::public.cosign_deal_stage;
    update public.deals deal set stage = v_next_stage where deal.id = v_deal.id;
  else
    v_next_stage := 'in_progress'::public.cosign_deal_stage;
    perform pg_catalog.set_config(
      'cosign.deal_completion_dispute_resolution', v_dispute.id::text, true
    );
    update public.deal_deliverables item set state = 'revision_requested'
      where item.id = v_item.id;
    insert into public.deal_deliverable_review_events (
      deliverable_id, submission_version, event_type, actor_user_id,
      feedback, request_id, occurred_at
    ) values (
      v_item.id, v_dispute.deliverable_version, 'revision_requested', v_actor,
      v_summary, p_request_id, v_dispute.resolved_at
    );
    update public.deals deal set stage = v_next_stage where deal.id = v_deal.id;
  end if;
  insert into cosign_private.deal_completion_dispute_requests (
    actor_user_id, request_id, operation, deal_id, dispute_id,
    expected_version, payload_sha256, resulting_status, resulting_stage
  ) values (
    v_actor, p_request_id, 'resolve', v_deal.id, v_dispute.id,
    p_expected_version, v_hash, v_dispute.status, v_next_stage
  );
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) select
    v_deal.creator_user_id, 'creator', 'dispute_resolved', 'dispute',
    p_request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/deals/' || v_deal.id::text || '/messages', v_dispute.resolved_at
  where v_deal.creator_user_id is not null
  on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'dispute_resolved', 'dispute',
    p_request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/brand/inbox/' || v_deal.id::text || '?workspace=' || v_deal.brand_workspace_id::text,
    v_dispute.resolved_at
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.revoked_at is null
    and cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, membership.user_id,
      'approve_deliverables', v_deal.campaign_id
    )
  on conflict (source_kind, source_message_id, recipient_user_id) do nothing;
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_completion_dispute_resolved', 'deal_completion_dispute',
    v_dispute.id, p_request_id,
    pg_catalog.jsonb_build_object(
      'deal_id', v_deal.id, 'outcome', p_outcome,
      'resulting_stage', v_next_stage,
      'deliverable_id', v_dispute.deliverable_id,
      'deliverable_version', v_dispute.deliverable_version
    )
  );
  return query select v_dispute.id, v_dispute.status, v_dispute.version,
    v_next_stage, v_dispute.resolved_at;
end;
$$;
revoke all on function public.resolve_deal_completion_dispute(uuid, integer, text, text, uuid)
  from public, anon;
grant execute on function public.resolve_deal_completion_dispute(uuid, integer, text, text, uuid)
  to authenticated;

alter table public.in_app_notifications
  drop constraint in_app_notifications_event_type_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_event_type_check check (event_type in (
    'private_message', 'campaign_announcement', 'campaign_room_message',
    'application_accepted', 'new_application', 'deliverable_submitted',
    'revision_requested', 'deliverable_approved', 'creator_friend_message',
    'circle_invite', 'campaign_outreach_response', 'application_under_review',
    'completion_submitted', 'support_ticket_reply', 'application_withdrawn',
    'application_passed', 'completion_approved', 'friend_request',
    'friend_accepted', 'circle_mention', 'circle_join_request',
    'circle_join_approved', 'circle_join_declined', 'contract_for_review',
    'campaign_post_linked', 'creator_payout_paid', 'creator_payout_failed',
    'payment_available', 'creator_contract_signed', 'campaign_due_soon',
    'campaign_deadline', 'completion_disputed', 'dispute_response_received',
    'dispute_resolved'
  ));
alter table public.in_app_notifications
  drop constraint in_app_notifications_source_kind_check;
alter table public.in_app_notifications
  add constraint in_app_notifications_source_kind_check check (source_kind in (
    'private', 'room', 'accept', 'application', 'deliverable', 'friend',
    'circle', 'outreach_response', 'application_review', 'completion',
    'support', 'application_withdrawal', 'application_passed',
    'friend_request', 'friend_accepted', 'circle_mention',
    'circle_join_request', 'circle_join_decision', 'contract',
    'campaign_post_link', 'wallet_paid', 'wallet_failed',
    'wallet_payment_available', 'deadline', 'dispute'
  ));
alter table public.in_app_notifications
  add constraint in_app_notifications_completion_dispute_shape check (
    (event_type not in (
      'completion_disputed', 'dispute_response_received', 'dispute_resolved'
    ) or (
      source_kind = 'dispute' and campaign_id is not null and deal_id is not null
      and brand_workspace_id is not null and (
        (recipient_role = 'creator'
          and target_path = '/deals/' || deal_id::text || '/messages')
        or (recipient_role = 'brand'
          and target_path = '/brand/inbox/' || deal_id::text
            || '?workspace=' || brand_workspace_id::text)
      )
    ))
    and (source_kind <> 'dispute' or event_type in (
      'completion_disputed', 'dispute_response_received', 'dispute_resolved'
    ))
  );

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_completion_dispute;
revoke all on function
  cosign_private.can_read_in_app_notification_pre_completion_dispute(uuid, uuid)
  from public, anon, authenticated;
create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_completion_dispute(
      p_notification_id, p_actor
    )
    or exists (
      select 1
      from public.in_app_notifications notification
      join cosign_private.deal_completion_disputes dispute
        on dispute.deal_id = notification.deal_id
      join public.deals deal on deal.id = dispute.deal_id
      where notification.id = p_notification_id
        and notification.recipient_user_id = p_actor
        and notification.source_kind = 'dispute'
        and notification.campaign_id = deal.campaign_id
        and notification.deal_id = deal.id
        and notification.brand_workspace_id = deal.brand_workspace_id
        and (
          (notification.recipient_role = 'creator'
            and deal.creator_user_id = p_actor
            and notification.target_path = '/deals/' || deal.id::text || '/messages'
            and (
              (notification.event_type = 'completion_disputed'
                and notification.source_message_id = dispute.filed_request_id
                and notification.created_at = dispute.filed_at)
              or (notification.event_type = 'dispute_resolved'
                and notification.source_message_id = dispute.resolution_request_id
                and notification.created_at = dispute.resolved_at)
            ))
          or (notification.recipient_role = 'brand'
            and notification.target_path = '/brand/inbox/' || deal.id::text
              || '?workspace=' || deal.brand_workspace_id::text
            and exists (
              select 1 from public.brand_memberships membership
              where membership.workspace_id = deal.brand_workspace_id
                and membership.user_id = p_actor and membership.revoked_at is null
                and cosign_private.brand_workspace_member_has_permission(
                  deal.brand_workspace_id, p_actor,
                  'approve_deliverables', deal.campaign_id
                )
            )
            and (
              (notification.event_type = 'dispute_response_received'
                and notification.source_message_id = dispute.response_request_id
                and notification.created_at = dispute.responded_at)
              or (notification.event_type = 'dispute_resolved'
                and notification.source_message_id = dispute.resolution_request_id
                and notification.created_at = dispute.resolved_at)
            ))
        )
    );
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

comment on table cosign_private.deal_completion_disputes is
  'Private Brand completion disputes, Creator responses, and mediated outcomes. Party reads and staff queue access are RPC-only; statement text is never copied into audit details.';
comment on function public.resolve_deal_completion_dispute(uuid, integer, text, text, uuid) is
  'AAL2 staff-only mediator decision. Creator-upheld restores Brand completion review; Brand-upheld reopens the disputed deliverable for revision. It never creates or charges a payment.';

commit;

-- Versioned Brand-send -> Creator-review/sign -> signed_pre_start -> in_progress.
-- This migration does not seed or enable a legal policy. Send, signature, and
-- start actions fail closed until an approved template and versioned signing,
-- consent, and retention policy are installed by the privileged operator.
-- No hosted database is changed by repository development or tests.

create table cosign_private.deal_contract_legal_policies (
  policy_version text primary key check (
    policy_version = pg_catalog.btrim(policy_version)
    and char_length(policy_version) between 1 and 80
  ),
  legal_template_version text not null check (
    legal_template_version = pg_catalog.btrim(legal_template_version)
    and char_length(legal_template_version) between 1 and 80
  ),
  legal_template text not null check (
    char_length(legal_template) between 1 and 30000
  ),
  legal_template_sha256 text not null check (
    legal_template_sha256 ~ '^[0-9a-f]{64}$'
    and legal_template_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(legal_template, 'UTF8')), 'hex'
    )
  ),
  consent_statement text not null check (
    consent_statement = pg_catalog.btrim(consent_statement)
    and char_length(consent_statement) between 1 and 2000
  ),
  consent_statement_sha256 text not null check (
    consent_statement_sha256 ~ '^[0-9a-f]{64}$'
    and consent_statement_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(consent_statement, 'UTF8')), 'hex'
    )
  ),
  signature_kind text not null check (signature_kind in ('typed_name', 'initials')),
  retention_policy_version text not null check (
    retention_policy_version = pg_catalog.btrim(retention_policy_version)
    and char_length(retention_policy_version) between 1 and 80
  ),
  legal_review_reference text not null check (
    legal_review_reference = pg_catalog.btrim(legal_review_reference)
    and char_length(legal_review_reference) between 1 and 160
  ),
  approved_by_user_id uuid not null references auth.users (id) on delete restrict,
  approved_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table cosign_private.deal_contract_legal_policies enable row level security;
revoke all on cosign_private.deal_contract_legal_policies
  from public, anon, authenticated;
grant select, insert, update, delete on cosign_private.deal_contract_legal_policies
  to service_role;

create table cosign_private.deal_contract_lifecycle_config (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false,
  active_policy_version text references cosign_private.deal_contract_legal_policies
    (policy_version) on delete restrict,
  updated_at timestamptz not null default now(),
  constraint deal_contract_lifecycle_config_enabled_check
    check (not enabled or active_policy_version is not null)
);
alter table cosign_private.deal_contract_lifecycle_config enable row level security;
revoke all on cosign_private.deal_contract_lifecycle_config
  from public, anon, authenticated;
grant select, insert, update, delete on cosign_private.deal_contract_lifecycle_config
  to service_role;

-- Deliberately no legal-policy or enabled-config row is installed here.
-- Policy versions are immutable; a legal revision must be a new approved row.
create function cosign_private.guard_deal_contract_legal_policy_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'deal_contract_legal_policy_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_legal_policy_update()
  from public, anon, authenticated;
create trigger deal_contract_legal_policies_immutable
  before update or delete on cosign_private.deal_contract_legal_policies
  for each row execute function cosign_private.guard_deal_contract_legal_policy_update();

alter table public.contract_versions
  add column legal_template_sha256 text check (
    legal_template_sha256 is null or legal_template_sha256 ~ '^[0-9a-f]{64}$'
  ),
  add column signing_policy_version text check (
    signing_policy_version is null or char_length(signing_policy_version) between 1 and 80
  ),
  add column commercial_terms_sha256 text check (
    commercial_terms_sha256 is null or commercial_terms_sha256 ~ '^[0-9a-f]{64}$'
  );

create table cosign_private.deal_contract_lifecycle_artifacts (
  deal_id uuid not null,
  contract_version integer not null,
  policy_version text not null references cosign_private.deal_contract_legal_policies
    (policy_version) on delete restrict,
  legal_template_version text not null,
  legal_template text not null,
  legal_template_sha256 text not null check (legal_template_sha256 ~ '^[0-9a-f]{64}$'),
  consent_statement text not null,
  consent_statement_sha256 text not null check (consent_statement_sha256 ~ '^[0-9a-f]{64}$'),
  signature_kind text not null check (signature_kind in ('typed_name', 'initials')),
  retention_policy_version text not null,
  legal_review_reference text not null,
  approved_by_user_id uuid not null references auth.users (id) on delete restrict,
  approved_at timestamptz not null,
  captured_at timestamptz not null default now(),
  primary key (deal_id, contract_version),
  foreign key (deal_id, contract_version)
    references public.contract_versions (deal_id, version) on delete restrict,
  constraint deal_contract_artifact_template_hash_check check (
    legal_template_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(legal_template, 'UTF8')), 'hex'
    )
  ),
  constraint deal_contract_artifact_consent_hash_check check (
    consent_statement_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(consent_statement, 'UTF8')), 'hex'
    )
  )
);
alter table cosign_private.deal_contract_lifecycle_artifacts enable row level security;
revoke all on cosign_private.deal_contract_lifecycle_artifacts
  from public, anon, authenticated;

create table cosign_private.deal_contract_signature_evidence (
  deal_id uuid not null,
  contract_version integer not null,
  signer_user_id uuid not null references auth.users (id) on delete restrict,
  signature_kind text not null check (signature_kind in ('typed_name', 'initials')),
  signature_value text not null check (
    signature_value = pg_catalog.btrim(signature_value)
    and char_length(signature_value) between 1 and 120
  ),
  consent_accepted boolean not null check (consent_accepted),
  policy_version text not null,
  terms_sha256 text not null check (terms_sha256 ~ '^[0-9a-f]{64}$'),
  legal_template_sha256 text not null check (legal_template_sha256 ~ '^[0-9a-f]{64}$'),
  consent_statement_sha256 text not null check (consent_statement_sha256 ~ '^[0-9a-f]{64}$'),
  signature_sha256 text not null check (signature_sha256 ~ '^[0-9a-f]{64}$'),
  request_id uuid not null,
  signed_at timestamptz not null,
  primary key (deal_id, contract_version),
  unique (signer_user_id, request_id),
  foreign key (deal_id, contract_version)
    references public.contract_versions (deal_id, version) on delete restrict,
  foreign key (deal_id, contract_version)
    references cosign_private.deal_contract_lifecycle_artifacts
      (deal_id, contract_version) on delete restrict
);
alter table cosign_private.deal_contract_signature_evidence enable row level security;
revoke all on cosign_private.deal_contract_signature_evidence
  from public, anon, authenticated;

create table cosign_private.deal_contract_lifecycle_events (
  event_id bigint generated always as identity primary key,
  deal_id uuid not null references public.deals (id) on delete restrict,
  contract_version integer not null,
  event_type text not null check (event_type in (
    'contract_sent', 'creator_reviewed', 'creator_signed', 'deal_started'
  )),
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  policy_version text not null references cosign_private.deal_contract_legal_policies
    (policy_version) on delete restrict,
  terms_sha256 text not null check (terms_sha256 ~ '^[0-9a-f]{64}$'),
  signature_sha256 text check (
    signature_sha256 is null or signature_sha256 ~ '^[0-9a-f]{64}$'
  ),
  occurred_at timestamptz not null,
  recorded_at timestamptz not null default now(),
  foreign key (deal_id, contract_version)
    references public.contract_versions (deal_id, version) on delete restrict,
  constraint deal_contract_lifecycle_event_signature_check check (
    (event_type = 'creator_signed' and signature_sha256 is not null)
    or (event_type <> 'creator_signed' and signature_sha256 is null)
  )
);
create unique index deal_contract_lifecycle_event_request_idx
  on cosign_private.deal_contract_lifecycle_events (actor_user_id, request_id);
create unique index deal_contract_lifecycle_event_once_idx
  on cosign_private.deal_contract_lifecycle_events (deal_id, contract_version, event_type);
create index deal_contract_lifecycle_events_deal_idx
  on cosign_private.deal_contract_lifecycle_events (deal_id, event_id);
alter table cosign_private.deal_contract_lifecycle_events enable row level security;
revoke all on cosign_private.deal_contract_lifecycle_events
  from public, anon, authenticated;

create table cosign_private.deal_contract_lifecycle_requests (
  actor_user_id uuid not null references auth.users (id) on delete restrict,
  request_id uuid not null,
  operation text not null check (operation in ('send', 'review', 'sign', 'start')),
  deal_id uuid not null references public.deals (id) on delete restrict,
  expected_contract_version integer not null check (expected_contract_version > 0),
  expected_stage public.cosign_deal_stage not null,
  payload_sha256 text not null check (payload_sha256 ~ '^[0-9a-f]{64}$'),
  resulting_contract_version integer not null check (resulting_contract_version > 0),
  resulting_contract_state public.cosign_contract_state not null,
  resulting_stage public.cosign_deal_stage not null,
  policy_version text not null references cosign_private.deal_contract_legal_policies
    (policy_version) on delete restrict,
  created_at timestamptz not null default now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.deal_contract_lifecycle_requests enable row level security;
revoke all on cosign_private.deal_contract_lifecycle_requests
  from public, anon, authenticated;

create function cosign_private.guard_deal_contract_lifecycle_artifact_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'deal_contract_lifecycle_artifacts_are_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_lifecycle_artifact_write()
  from public, anon, authenticated;
create trigger deal_contract_lifecycle_artifacts_immutable
  before update or delete on cosign_private.deal_contract_lifecycle_artifacts
  for each row execute function cosign_private.guard_deal_contract_lifecycle_artifact_write();

create function cosign_private.guard_deal_contract_signature_evidence_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'deal_contract_signature_evidence_is_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_signature_evidence_write()
  from public, anon, authenticated;
create trigger deal_contract_signature_evidence_immutable
  before update or delete on cosign_private.deal_contract_signature_evidence
  for each row execute function cosign_private.guard_deal_contract_signature_evidence_write();

create function cosign_private.guard_deal_contract_lifecycle_record_write()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  raise exception 'deal_contract_lifecycle_records_are_immutable'
    using errcode = '55000';
end;
$$;
revoke all on function cosign_private.guard_deal_contract_lifecycle_record_write()
  from public, anon, authenticated;
create trigger deal_contract_lifecycle_events_immutable
  before update or delete on cosign_private.deal_contract_lifecycle_events
  for each row execute function cosign_private.guard_deal_contract_lifecycle_record_write();
create trigger deal_contract_lifecycle_requests_immutable
  before update or delete on cosign_private.deal_contract_lifecycle_requests
  for each row execute function cosign_private.guard_deal_contract_lifecycle_record_write();

create function cosign_private.guard_contract_lifecycle_version_update()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if old.state in (
      'sent'::public.cosign_contract_state,
      'creator_review'::public.cosign_contract_state,
      'signed'::public.cosign_contract_state,
      'completed_archive'::public.cosign_contract_state
    ) and (
      new.commercial_terms is distinct from old.commercial_terms
      or new.legal_template_version is distinct from old.legal_template_version
      or new.legal_template_sha256 is distinct from old.legal_template_sha256
      or new.signing_policy_version is distinct from old.signing_policy_version
      or new.commercial_terms_sha256 is distinct from old.commercial_terms_sha256
      or new.sent_at is distinct from old.sent_at
      or (
        new.signed_at is distinct from old.signed_at
        and not (
          old.state = 'creator_review'::public.cosign_contract_state
          and new.state = 'signed'::public.cosign_contract_state
          and old.signed_at is null and new.signed_at is not null
        )
      )
    ) then
    raise exception 'sent_contract_terms_are_immutable' using errcode = '55000';
  end if;

  if new.state is distinct from old.state then
    if old.state = 'draft_generated'::public.cosign_contract_state
        and new.state = 'sent'::public.cosign_contract_state then
      if new.sent_at is null or new.signed_at is not null
          or new.legal_template_version is null
          or new.legal_template_sha256 is null
          or new.signing_policy_version is null
          or new.commercial_terms_sha256 is null
          or not exists (
            select 1 from cosign_private.deal_contract_lifecycle_artifacts artifact
            where artifact.deal_id = new.deal_id
              and artifact.contract_version = new.version
              and artifact.policy_version = new.signing_policy_version
              and artifact.legal_template_version = new.legal_template_version
              and artifact.legal_template_sha256 = new.legal_template_sha256
          ) then
        raise exception 'contract_send_requires_approved_legal_artifact'
          using errcode = '55000';
      end if;
    elsif old.state = 'sent'::public.cosign_contract_state
        and new.state = 'creator_review'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is not null then
        raise exception 'invalid_contract_review_transition' using errcode = '55000';
      end if;
    elsif old.state = 'creator_review'::public.cosign_contract_state
        and new.state = 'signed'::public.cosign_contract_state then
      if new.sent_at is distinct from old.sent_at or new.signed_at is null
          or not exists (
            select 1 from cosign_private.deal_contract_signature_evidence evidence
            where evidence.deal_id = new.deal_id
              and evidence.contract_version = new.version
              and evidence.policy_version = new.signing_policy_version
              and evidence.terms_sha256 = new.commercial_terms_sha256
          ) then
        raise exception 'contract_sign_requires_creator_evidence'
          using errcode = '55000';
      end if;
    elsif old.state = 'signed'::public.cosign_contract_state
        and new.state = 'completed_archive'::public.cosign_contract_state then
      if new.signed_at is distinct from old.signed_at then
        raise exception 'invalid_contract_archive_transition' using errcode = '55000';
      end if;
    else
      raise exception 'invalid_contract_lifecycle_transition'
        using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_contract_lifecycle_version_update()
  from public, anon, authenticated;
create trigger contract_versions_lifecycle_guard
  before update on public.contract_versions
  for each row execute function cosign_private.guard_contract_lifecycle_version_update();

create function cosign_private.guard_signed_contract_deal_stage()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.stage = 'signed_pre_start'::public.cosign_deal_stage
      and old.stage is distinct from new.stage then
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
  elsif new.stage = 'in_progress'::public.cosign_deal_stage
      and old.stage is distinct from new.stage then
    if old.stage <> 'signed_pre_start'::public.cosign_deal_stage
        or not exists (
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
      raise exception 'deal_start_requires_signed_current_contract'
        using errcode = '55000';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.guard_signed_contract_deal_stage()
  from public, anon, authenticated;
create trigger deals_signed_contract_stage_guard
  before update of stage on public.deals
  for each row execute function cosign_private.guard_signed_contract_deal_stage();

create function cosign_private.contract_policy_ready()
returns table (
  ready boolean,
  policy_version text,
  legal_template_version text,
  legal_template text,
  legal_template_sha256 text,
  consent_statement text,
  consent_statement_sha256 text,
  signature_kind text,
  retention_policy_version text,
  legal_review_reference text,
  approved_by_user_id uuid,
  approved_at timestamptz
)
language sql security definer set search_path = ''
as $$
  select coalesce(config.enabled, false) and policy.policy_version is not null,
    policy.policy_version, policy.legal_template_version, policy.legal_template,
    policy.legal_template_sha256, policy.consent_statement,
    policy.consent_statement_sha256, policy.signature_kind,
    policy.retention_policy_version, policy.legal_review_reference,
    policy.approved_by_user_id, policy.approved_at
  from (select true as singleton) slot
  left join cosign_private.deal_contract_lifecycle_config config
    on config.singleton = slot.singleton
  left join cosign_private.deal_contract_legal_policies policy
    on policy.policy_version = config.active_policy_version
  where slot.singleton
$$;
revoke all on function cosign_private.contract_policy_ready()
  from public, anon, authenticated;

create function public.get_deal_contract_lifecycle_status(p_deal_id uuid)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  lifecycle_enabled boolean,
  blocker_code text,
  can_send boolean,
  can_review boolean,
  can_sign boolean,
  can_start boolean,
  commercial_terms jsonb,
  legal_template_version text,
  legal_template text,
  legal_template_sha256 text,
  signing_policy_version text,
  consent_statement text,
  consent_statement_sha256 text,
  signature_kind text,
  retention_policy_version text,
  terms_sha256 text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_policy record;
  v_pinned_policy cosign_private.deal_contract_legal_policies%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_is_creator boolean := false;
  v_is_brand boolean := false;
  v_ready boolean := false;
  v_policy_matches boolean := false;
  v_terms jsonb;
  v_template_version text;
  v_template text;
  v_template_hash text;
  v_policy_version text;
  v_consent text;
  v_consent_hash text;
  v_signature_kind text;
  v_retention_version text;
  v_blocker text;
  v_can_send boolean := false;
  v_can_review boolean := false;
  v_can_sign boolean := false;
  v_can_start boolean := false;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_contract_lifecycle_request' using errcode = '22023';
  end if;

  select * into v_deal from public.deals deal where deal.id = p_deal_id;
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;
  v_is_creator := v_deal.creator_user_id = v_actor;
  v_is_brand := exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = v_deal.brand_workspace_id
      and membership.user_id = v_actor and membership.revoked_at is null
  );
  if not v_is_creator and not v_is_brand then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;

  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version;
  if v_contract.deal_id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;

  select * into v_policy from cosign_private.contract_policy_ready();
  v_ready := coalesce(v_policy.ready, false);
  if v_contract.signing_policy_version is not null then
    select * into v_artifact
      from cosign_private.deal_contract_lifecycle_artifacts artifact
      where artifact.deal_id = v_contract.deal_id
        and artifact.contract_version = v_contract.version;
    select * into v_pinned_policy
      from cosign_private.deal_contract_legal_policies policy
      where policy.policy_version = v_contract.signing_policy_version;
  end if;
  v_policy_matches := coalesce(v_ready
    and v_contract.signing_policy_version is not null
    and v_artifact.policy_version = v_contract.signing_policy_version
    and v_pinned_policy.policy_version = v_contract.signing_policy_version
    and v_pinned_policy.legal_template_sha256 = v_artifact.legal_template_sha256
    and v_pinned_policy.consent_statement_sha256 = v_artifact.consent_statement_sha256
    and v_artifact.legal_template_sha256 = v_contract.legal_template_sha256, false);

  if v_is_creator and v_contract.state in (
        'sent'::public.cosign_contract_state,
        'creator_review'::public.cosign_contract_state,
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      ) then
    v_terms := v_contract.commercial_terms;
  elsif v_is_brand then
    v_terms := v_contract.commercial_terms;
  else
    v_terms := null;
  end if;

  if v_contract.state in (
      'sent'::public.cosign_contract_state,
      'creator_review'::public.cosign_contract_state,
      'signed'::public.cosign_contract_state,
      'completed_archive'::public.cosign_contract_state
    ) and v_artifact.deal_id is not null then
    v_template_version := v_artifact.legal_template_version;
    v_template := v_artifact.legal_template;
    v_template_hash := v_artifact.legal_template_sha256;
    v_policy_version := v_artifact.policy_version;
    v_consent := v_artifact.consent_statement;
    v_consent_hash := v_artifact.consent_statement_sha256;
    v_signature_kind := v_artifact.signature_kind;
    v_retention_version := v_artifact.retention_policy_version;
  elsif v_is_brand and v_ready then
    v_template_version := v_policy.legal_template_version;
    v_template := v_policy.legal_template;
    v_template_hash := v_policy.legal_template_sha256;
    v_policy_version := v_policy.policy_version;
    v_consent := v_policy.consent_statement;
    v_consent_hash := v_policy.consent_statement_sha256;
    v_signature_kind := v_policy.signature_kind;
    v_retention_version := v_policy.retention_policy_version;
  end if;

  v_can_send := v_is_brand and v_ready
    and v_deal.stage in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    )
    and v_contract.state = 'draft_generated'::public.cosign_contract_state
    and coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}' in (
      'weekly', 'biweekly', 'monthly', 'on_completion'
    ), false);
  v_can_review := v_is_creator and v_policy_matches
    and v_contract.state = 'sent'::public.cosign_contract_state
    and v_deal.stage in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    );
  v_can_sign := v_is_creator and v_policy_matches
    and v_contract.state = 'creator_review'::public.cosign_contract_state
    and v_deal.stage in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    ) and v_contract.commercial_terms_sha256 = pg_catalog.encode(
      pg_catalog.sha256(pg_catalog.convert_to(v_contract.commercial_terms::text, 'UTF8')),
      'hex'
    );
  v_can_start := (v_is_creator or v_is_brand) and v_policy_matches
    and v_deal.stage = 'signed_pre_start'::public.cosign_deal_stage
    and v_contract.state = 'signed'::public.cosign_contract_state
    and exists (
      select 1 from cosign_private.deal_contract_signature_evidence evidence
      where evidence.deal_id = v_deal.id
        and evidence.contract_version = v_contract.version
        and evidence.terms_sha256 = v_contract.commercial_terms_sha256
    );

  if not v_ready then
    v_blocker := 'legal_approval_required';
  elsif v_is_creator and v_contract.state = 'draft_generated'
      then v_blocker := 'agreement_not_sent';
  elsif v_deal.stage = 'brand_dispute'::public.cosign_deal_stage
      or v_contract.state in (
        'withdrawn_pre_start'::public.cosign_contract_state,
        'voided'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      ) then v_blocker := 'lifecycle_transition_unavailable';
  elsif v_is_brand and v_contract.state = 'draft_generated'
      and not v_can_send then v_blocker := 'draft_terms_incomplete';
  else
    v_blocker := null;
  end if;

  return query select v_deal.id, v_contract.version, v_contract.state,
    v_deal.stage, v_ready, v_blocker, v_can_send, v_can_review, v_can_sign,
    v_can_start, v_terms, v_template_version, v_template, v_template_hash,
    v_policy_version, v_consent, v_consent_hash, v_signature_kind,
    v_retention_version, case when v_is_brand or (v_is_creator
      and v_contract.state in (
        'sent'::public.cosign_contract_state,
        'creator_review'::public.cosign_contract_state,
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      )) then coalesce(v_contract.commercial_terms_sha256,
        pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
          v_contract.commercial_terms::text, 'UTF8'
        )), 'hex')) else null end;
end;
$$;
revoke all on function public.get_deal_contract_lifecycle_status(uuid)
  from public, anon;
grant execute on function public.get_deal_contract_lifecycle_status(uuid)
  to authenticated;

create function public.send_deal_contract_for_creator_review(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_expected_terms_sha256 text,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  policy_version text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_policy record;
  v_prior cosign_private.deal_contract_lifecycle_requests%rowtype;
  v_payload_hash text;
  v_terms_hash text;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = ''
      or p_expected_terms_sha256 is null or p_expected_terms_sha256 !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_deal_contract_lifecycle_request' using errcode = '22023';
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
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;

  v_payload_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'operation', 'send', 'deal_id', p_deal_id,
      'contract_version', p_expected_contract_version,
      'policy_version', p_expected_policy_version,
      'terms_sha256', p_expected_terms_sha256
    )::text, 'UTF8'
  )), 'hex');
  select * into v_prior from cosign_private.deal_contract_lifecycle_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'send' or v_prior.deal_id <> p_deal_id
        or v_prior.expected_contract_version <> p_expected_contract_version
        or v_prior.payload_sha256 <> v_payload_hash then
      raise exception 'deal_contract_lifecycle_request_conflict' using errcode = '23505';
    end if;
    return query select p_deal_id, v_prior.resulting_contract_version,
      v_prior.resulting_contract_state, v_prior.resulting_stage, v_prior.policy_version;
    return;
  end if;

  select * into v_policy from cosign_private.contract_policy_ready();
  if not coalesce(v_policy.ready, false)
      or v_policy.policy_version <> p_expected_policy_version then
    raise exception 'contract_lifecycle_legal_approval_required'
      using errcode = '55000';
  end if;
  if v_deal.stage not in (
      'accepted_or_outreach'::public.cosign_deal_stage,
      'contract_pending'::public.cosign_deal_stage
    ) then
    raise exception 'contract_lifecycle_transition_unavailable' using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.version <> p_expected_contract_version then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  if v_contract.state <> 'draft_generated'::public.cosign_contract_state
      or v_contract.sent_at is not null or v_contract.signed_at is not null
      or v_contract.legal_template_version is not null then
    raise exception 'contract_lifecycle_transition_unavailable' using errcode = '55000';
  end if;
  if not coalesce(v_contract.commercial_terms #>> '{draft_terms,payment_schedule}' in (
        'weekly', 'biweekly', 'monthly', 'on_completion'
      ), false) then
    raise exception 'contract_lifecycle_transition_unavailable' using errcode = '55000';
  end if;
  v_terms_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_contract.commercial_terms::text, 'UTF8'
  )), 'hex');
  if v_terms_hash <> p_expected_terms_sha256 then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;

  insert into cosign_private.deal_contract_lifecycle_artifacts (
    deal_id, contract_version, policy_version, legal_template_version,
    legal_template, legal_template_sha256, consent_statement,
    consent_statement_sha256, signature_kind, retention_policy_version,
    legal_review_reference, approved_by_user_id, approved_at
  ) values (
    v_deal.id, v_contract.version, v_policy.policy_version,
    v_policy.legal_template_version, v_policy.legal_template,
    v_policy.legal_template_sha256, v_policy.consent_statement,
    v_policy.consent_statement_sha256, v_policy.signature_kind,
    v_policy.retention_policy_version, v_policy.legal_review_reference,
    v_policy.approved_by_user_id, v_policy.approved_at
  );
  update public.contract_versions as contract set state = 'sent', sent_at = v_now,
      legal_template_version = v_policy.legal_template_version,
      legal_template_sha256 = v_policy.legal_template_sha256,
      signing_policy_version = v_policy.policy_version,
      commercial_terms_sha256 = v_terms_hash
    where contract.deal_id = v_deal.id and contract.version = v_contract.version;
  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, occurred_at
  ) values (
    v_deal.id, v_contract.version, 'contract_sent', v_actor, p_request_id,
    v_policy.policy_version, v_terms_hash, v_now
  );
  insert into cosign_private.deal_contract_lifecycle_requests (
    actor_user_id, request_id, operation, deal_id, expected_contract_version,
    expected_stage, payload_sha256, resulting_contract_version,
    resulting_contract_state, resulting_stage, policy_version
  ) values (
    v_actor, p_request_id, 'send', v_deal.id, v_contract.version,
    v_deal.stage, v_payload_hash, v_contract.version, 'sent', v_deal.stage,
    v_policy.policy_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_contract_sent_for_creator_review', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'contract_version', v_contract.version,
      'policy_version', v_policy.policy_version,
      'terms_sha256', v_terms_hash
    )
  );
  return query select v_deal.id, v_contract.version,
    'sent'::public.cosign_contract_state, v_deal.stage, v_policy.policy_version;
end;
$$;
revoke all on function public.send_deal_contract_for_creator_review(uuid, integer, text, text, uuid)
  from public, anon;
grant execute on function public.send_deal_contract_for_creator_review(uuid, integer, text, text, uuid)
  to authenticated;

create function public.mark_creator_deal_contract_reviewed(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  policy_version text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_pinned_policy cosign_private.deal_contract_legal_policies%rowtype;
  v_policy record;
  v_prior cosign_private.deal_contract_lifecycle_requests%rowtype;
  v_payload_hash text;
  v_terms_hash text;
  v_state public.cosign_contract_state;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = '' then
    raise exception 'invalid_deal_contract_lifecycle_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
    for update;
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;
  v_payload_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'operation', 'review', 'deal_id', p_deal_id,
      'contract_version', p_expected_contract_version,
      'policy_version', p_expected_policy_version
    )::text, 'UTF8'
  )), 'hex');
  select * into v_prior from cosign_private.deal_contract_lifecycle_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'review' or v_prior.deal_id <> p_deal_id
        or v_prior.expected_contract_version <> p_expected_contract_version
        or v_prior.payload_sha256 <> v_payload_hash then
      raise exception 'deal_contract_lifecycle_request_conflict' using errcode = '23505';
    end if;
    return query select p_deal_id, v_prior.resulting_contract_version,
      v_prior.resulting_contract_state, v_prior.resulting_stage, v_prior.policy_version;
    return;
  end if;
  select * into v_policy from cosign_private.contract_policy_ready();
  if not coalesce(v_policy.ready, false) then
    raise exception 'contract_lifecycle_legal_approval_required'
      using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.version <> p_expected_contract_version
      or v_contract.state not in (
        'sent'::public.cosign_contract_state,
        'creator_review'::public.cosign_contract_state
      ) or v_contract.signing_policy_version <> p_expected_policy_version
      or v_deal.stage not in (
        'accepted_or_outreach'::public.cosign_deal_stage,
        'contract_pending'::public.cosign_deal_stage
      ) then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  select * into v_artifact from cosign_private.deal_contract_lifecycle_artifacts artifact
    where artifact.deal_id = v_deal.id and artifact.contract_version = v_contract.version;
  select * into v_pinned_policy from cosign_private.deal_contract_legal_policies policy
    where policy.policy_version = v_contract.signing_policy_version;
  v_terms_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_contract.commercial_terms::text, 'UTF8'
  )), 'hex');
  if v_artifact.policy_version <> p_expected_policy_version
      or v_artifact.legal_template_sha256 <> v_contract.legal_template_sha256
      or v_pinned_policy.policy_version <> p_expected_policy_version
      or v_pinned_policy.legal_template_sha256 <> v_artifact.legal_template_sha256
      or v_pinned_policy.consent_statement_sha256 <> v_artifact.consent_statement_sha256
      or v_contract.commercial_terms_sha256 <> v_terms_hash then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  if v_contract.state = 'sent'::public.cosign_contract_state then
    update public.contract_versions as contract set state = 'creator_review'
      where contract.deal_id = v_deal.id and contract.version = v_contract.version;
    insert into cosign_private.deal_contract_lifecycle_events (
      deal_id, contract_version, event_type, actor_user_id, request_id,
      policy_version, terms_sha256, occurred_at
    ) values (
      v_deal.id, v_contract.version, 'creator_reviewed', v_actor, p_request_id,
      v_contract.signing_policy_version, v_terms_hash, v_now
    );
    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor, 'creator_reviewed_deal_contract', 'deal', v_deal.id,
      p_request_id, pg_catalog.jsonb_build_object(
        'contract_version', v_contract.version,
        'policy_version', v_contract.signing_policy_version,
        'terms_sha256', v_terms_hash
      )
    );
    v_state := 'creator_review';
  else
    v_state := 'creator_review';
  end if;
  insert into cosign_private.deal_contract_lifecycle_requests (
    actor_user_id, request_id, operation, deal_id, expected_contract_version,
    expected_stage, payload_sha256, resulting_contract_version,
    resulting_contract_state, resulting_stage, policy_version
  ) values (
    v_actor, p_request_id, 'review', v_deal.id, v_contract.version,
    v_deal.stage, v_payload_hash, v_contract.version, v_state, v_deal.stage,
    v_contract.signing_policy_version
  );
  return query select v_deal.id, v_contract.version, v_state,
    v_deal.stage, v_contract.signing_policy_version;
end;
$$;
revoke all on function public.mark_creator_deal_contract_reviewed(uuid, integer, text, uuid)
  from public, anon;
grant execute on function public.mark_creator_deal_contract_reviewed(uuid, integer, text, uuid)
  to authenticated;

create function public.sign_current_deal_contract(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_expected_terms_sha256 text,
  p_expected_template_sha256 text,
  p_signature_kind text,
  p_signature_value text,
  p_consent_accepted boolean,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  signed_at timestamptz,
  terms_sha256 text,
  policy_version text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_pinned_policy cosign_private.deal_contract_legal_policies%rowtype;
  v_policy record;
  v_prior cosign_private.deal_contract_lifecycle_requests%rowtype;
  v_payload_hash text;
  v_terms_hash text;
  v_signature_hash text;
  v_signature_value text := pg_catalog.btrim(p_signature_value);
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = ''
      or p_expected_terms_sha256 is null or p_expected_terms_sha256 !~ '^[0-9a-f]{64}$'
      or p_expected_template_sha256 is null
        or p_expected_template_sha256 !~ '^[0-9a-f]{64}$'
      or p_signature_kind is null or p_signature_kind not in ('typed_name', 'initials')
      or v_signature_value is null or char_length(v_signature_value) not between 1 and 120
      or p_consent_accepted is distinct from true then
    raise exception 'invalid_deal_contract_signature' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and deal.creator_user_id = v_actor
    for update;
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;
  v_payload_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'operation', 'sign', 'deal_id', p_deal_id,
      'contract_version', p_expected_contract_version,
      'policy_version', p_expected_policy_version,
      'terms_sha256', p_expected_terms_sha256,
      'template_sha256', p_expected_template_sha256,
      'signature_kind', p_signature_kind,
      'signature_value', v_signature_value,
      'consent_accepted', p_consent_accepted
    )::text, 'UTF8'
  )), 'hex');
  select * into v_prior from cosign_private.deal_contract_lifecycle_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'sign' or v_prior.deal_id <> p_deal_id
        or v_prior.expected_contract_version <> p_expected_contract_version
        or v_prior.payload_sha256 <> v_payload_hash then
      raise exception 'deal_contract_lifecycle_request_conflict' using errcode = '23505';
    end if;
    return query select p_deal_id, v_prior.resulting_contract_version,
      v_prior.resulting_contract_state, v_prior.resulting_stage,
      (select contract.signed_at from public.contract_versions contract
        where contract.deal_id = p_deal_id
          and contract.version = v_prior.resulting_contract_version),
      (select contract.commercial_terms_sha256 from public.contract_versions contract
        where contract.deal_id = p_deal_id
          and contract.version = v_prior.resulting_contract_version),
      v_prior.policy_version;
    return;
  end if;
  select * into v_policy from cosign_private.contract_policy_ready();
  if not coalesce(v_policy.ready, false) then
    raise exception 'contract_lifecycle_legal_approval_required'
      using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.version <> p_expected_contract_version
      or v_contract.state <> 'creator_review'::public.cosign_contract_state
      or v_contract.signing_policy_version <> p_expected_policy_version
      or v_contract.legal_template_sha256 <> p_expected_template_sha256
      or v_deal.stage not in (
        'accepted_or_outreach'::public.cosign_deal_stage,
        'contract_pending'::public.cosign_deal_stage
      ) then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  select * into v_artifact from cosign_private.deal_contract_lifecycle_artifacts artifact
    where artifact.deal_id = v_deal.id and artifact.contract_version = v_contract.version;
  select * into v_pinned_policy from cosign_private.deal_contract_legal_policies policy
    where policy.policy_version = v_contract.signing_policy_version;
  v_terms_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_contract.commercial_terms::text, 'UTF8'
  )), 'hex');
  if v_artifact.policy_version <> p_expected_policy_version
      or v_artifact.legal_template_sha256 <> p_expected_template_sha256
      or v_pinned_policy.policy_version <> p_expected_policy_version
      or v_pinned_policy.legal_template_sha256 <> p_expected_template_sha256
      or v_pinned_policy.signature_kind <> p_signature_kind
      or v_artifact.consent_statement_sha256 <> v_pinned_policy.consent_statement_sha256
      or v_contract.commercial_terms_sha256 <> v_terms_hash
      or p_expected_terms_sha256 <> v_terms_hash then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;

  v_signature_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_actor::text || '|' || p_deal_id::text || '|' || v_contract.version::text || '|'
      || v_contract.signing_policy_version || '|' || v_terms_hash || '|'
      || v_artifact.consent_statement_sha256 || '|' || v_signature_value || '|'
      || p_request_id::text, 'UTF8'
  )), 'hex');
  insert into cosign_private.deal_contract_signature_evidence (
    deal_id, contract_version, signer_user_id, signature_kind,
    signature_value, consent_accepted, policy_version, terms_sha256,
    legal_template_sha256, consent_statement_sha256, signature_sha256,
    request_id, signed_at
  ) values (
      v_deal.id, v_contract.version, v_actor, p_signature_kind,
    v_signature_value, true, v_contract.signing_policy_version, v_terms_hash,
    v_artifact.legal_template_sha256, v_artifact.consent_statement_sha256,
    v_signature_hash, p_request_id, v_now
  );
  update public.contract_versions as contract set state = 'signed', signed_at = v_now
    where contract.deal_id = v_deal.id and contract.version = v_contract.version;
  update public.deals set stage = 'signed_pre_start'
    where id = v_deal.id;
  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, signature_sha256, occurred_at
  ) values (
    v_deal.id, v_contract.version, 'creator_signed', v_actor, p_request_id,
    v_contract.signing_policy_version, v_terms_hash, v_signature_hash, v_now
  );
  insert into cosign_private.deal_contract_lifecycle_requests (
    actor_user_id, request_id, operation, deal_id, expected_contract_version,
    expected_stage, payload_sha256, resulting_contract_version,
    resulting_contract_state, resulting_stage, policy_version
  ) values (
    v_actor, p_request_id, 'sign', v_deal.id, v_contract.version,
    v_deal.stage, v_payload_hash, v_contract.version, 'signed',
    'signed_pre_start', v_contract.signing_policy_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'creator_signed_current_deal_contract', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'contract_version', v_contract.version,
      'policy_version', v_contract.signing_policy_version,
      'terms_sha256', v_terms_hash,
      'signature_sha256', v_signature_hash,
      'consent_statement_sha256', v_artifact.consent_statement_sha256
    )
  );
  return query select v_deal.id, v_contract.version,
    'signed'::public.cosign_contract_state,
    'signed_pre_start'::public.cosign_deal_stage, v_now, v_terms_hash,
    v_contract.signing_policy_version;
end;
$$;
revoke all on function public.sign_current_deal_contract(
  uuid, integer, text, text, text, text, text, boolean, uuid
) from public, anon;
grant execute on function public.sign_current_deal_contract(
  uuid, integer, text, text, text, text, text, boolean, uuid
) to authenticated;

create function public.start_signed_deal(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_expected_stage public.cosign_deal_stage,
  p_request_id uuid
)
returns table (
  deal_id uuid,
  contract_version integer,
  contract_state public.cosign_contract_state,
  deal_stage public.cosign_deal_stage,
  policy_version text
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_deal public.deals%rowtype;
  v_contract public.contract_versions%rowtype;
  v_evidence cosign_private.deal_contract_signature_evidence%rowtype;
  v_artifact cosign_private.deal_contract_lifecycle_artifacts%rowtype;
  v_pinned_policy cosign_private.deal_contract_legal_policies%rowtype;
  v_policy record;
  v_prior cosign_private.deal_contract_lifecycle_requests%rowtype;
  v_payload_hash text;
  v_terms_hash text;
  v_now timestamptz := pg_catalog.clock_timestamp();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = ''
      or p_expected_stage is distinct from 'signed_pre_start'::public.cosign_deal_stage then
    raise exception 'invalid_deal_contract_lifecycle_request' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(
    v_actor::text || ':' || p_request_id::text, 0
  ));
  select deal.* into v_deal from public.deals deal
    where deal.id = p_deal_id and (
      deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = deal.brand_workspace_id
          and membership.user_id = v_actor and membership.revoked_at is null
      )
    ) for update of deal;
  if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;
  v_payload_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    pg_catalog.jsonb_build_object(
      'operation', 'start', 'deal_id', p_deal_id,
      'contract_version', p_expected_contract_version,
      'policy_version', p_expected_policy_version,
      'expected_stage', p_expected_stage
    )::text, 'UTF8'
  )), 'hex');
  select * into v_prior from cosign_private.deal_contract_lifecycle_requests request
    where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if v_prior.request_id is not null then
    if v_prior.operation <> 'start' or v_prior.deal_id <> p_deal_id
        or v_prior.expected_contract_version <> p_expected_contract_version
        or v_prior.payload_sha256 <> v_payload_hash then
      raise exception 'deal_contract_lifecycle_request_conflict' using errcode = '23505';
    end if;
    return query select p_deal_id, v_prior.resulting_contract_version,
      v_prior.resulting_contract_state, v_prior.resulting_stage, v_prior.policy_version;
    return;
  end if;
  select * into v_policy from cosign_private.contract_policy_ready();
  if not coalesce(v_policy.ready, false) then
    raise exception 'contract_lifecycle_legal_approval_required'
      using errcode = '55000';
  end if;
  select contract.* into v_contract from public.contract_versions contract
    where contract.deal_id = v_deal.id
      and contract.version = v_deal.current_contract_version for update;
  if v_contract.version <> p_expected_contract_version
      or v_deal.stage <> p_expected_stage
      or v_contract.state <> 'signed'::public.cosign_contract_state
      or v_contract.signing_policy_version <> p_expected_policy_version then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  select * into v_artifact from cosign_private.deal_contract_lifecycle_artifacts artifact
    where artifact.deal_id = v_deal.id and artifact.contract_version = v_contract.version;
  select * into v_pinned_policy from cosign_private.deal_contract_legal_policies policy
    where policy.policy_version = v_contract.signing_policy_version;
  select * into v_evidence from cosign_private.deal_contract_signature_evidence evidence
    where evidence.deal_id = v_deal.id
      and evidence.contract_version = v_contract.version;
  v_terms_hash := pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(
    v_contract.commercial_terms::text, 'UTF8'
  )), 'hex');
  if v_evidence.signer_user_id <> v_deal.creator_user_id
      or v_evidence.policy_version <> p_expected_policy_version
      or v_artifact.policy_version <> p_expected_policy_version
      or v_pinned_policy.policy_version <> p_expected_policy_version
      or v_artifact.legal_template_sha256 <> v_pinned_policy.legal_template_sha256
      or v_artifact.consent_statement_sha256 <> v_pinned_policy.consent_statement_sha256
      or v_evidence.terms_sha256 <> v_terms_hash
      or v_contract.commercial_terms_sha256 <> v_terms_hash then
    raise exception 'deal_contract_version_changed' using errcode = '40001';
  end if;
  update public.deals set stage = 'in_progress'
    where id = v_deal.id;
  insert into cosign_private.deal_contract_lifecycle_events (
    deal_id, contract_version, event_type, actor_user_id, request_id,
    policy_version, terms_sha256, occurred_at
  ) values (
    v_deal.id, v_contract.version, 'deal_started', v_actor, p_request_id,
    v_contract.signing_policy_version, v_terms_hash, v_now
  );
  insert into cosign_private.deal_contract_lifecycle_requests (
    actor_user_id, request_id, operation, deal_id, expected_contract_version,
    expected_stage, payload_sha256, resulting_contract_version,
    resulting_contract_state, resulting_stage, policy_version
  ) values (
    v_actor, p_request_id, 'start', v_deal.id, v_contract.version,
    p_expected_stage, v_payload_hash, v_contract.version, 'signed',
    'in_progress', v_contract.signing_policy_version
  );
  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'deal_started_after_signed_contract', 'deal', v_deal.id,
    p_request_id, pg_catalog.jsonb_build_object(
      'contract_version', v_contract.version,
      'policy_version', v_contract.signing_policy_version,
      'terms_sha256', v_terms_hash
    )
  );
  return query select v_deal.id, v_contract.version, v_contract.state,
    'in_progress'::public.cosign_deal_stage, v_contract.signing_policy_version;
end;
$$;
revoke all on function public.start_signed_deal(
  uuid, integer, text, public.cosign_deal_stage, uuid
) from public, anon;
grant execute on function public.start_signed_deal(
  uuid, integer, text, public.cosign_deal_stage, uuid
) to authenticated;

comment on function public.get_deal_contract_lifecycle_status(uuid) is
  'Returns the current deal contract and lifecycle readiness only to its Creator or an active Brand member. Draft terms remain Brand-only.';
comment on function public.send_deal_contract_for_creator_review(uuid, integer, text, text, uuid) is
  'Sends the exact current Brand draft only when the privileged legal template/signing policy gate is active; exact-retry safe and audited.';
comment on function public.mark_creator_deal_contract_reviewed(uuid, integer, text, uuid) is
  'Records Creator review of the sent current contract version; does not sign it.';
comment on function public.sign_current_deal_contract(uuid, integer, text, text, text, text, text, boolean, uuid) is
  'Records explicit Creator typed-name/initials consent only against the exact current sent template and commercial-terms hashes; advances the deal to signed_pre_start.';
comment on function public.start_signed_deal(uuid, integer, text, public.cosign_deal_stage, uuid) is
  'Advances a currently signed, version-matched deal from signed_pre_start to in_progress with active legal-policy gate, participant authorization, idempotency, and audit.';

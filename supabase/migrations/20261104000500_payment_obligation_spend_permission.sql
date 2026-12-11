-- Direct Brand payment-obligation creation requires campaign spend access.
-- Completion approval remains a separate review action and uses the private
-- implementation after its own campaign review permission is checked.

begin;

alter function public.create_deal_payment_obligation(uuid, integer, uuid)
  rename to create_deal_payment_obligation_unverified;
revoke all on function public.create_deal_payment_obligation_unverified(
  uuid, integer, uuid
) from public, anon, authenticated, service_role;
alter function public.create_deal_payment_obligation_unverified(uuid, integer, uuid)
  set schema cosign_private;

alter function public.record_brand_payment_submission(uuid, integer, uuid)
  rename to record_brand_payment_submission_unverified;
revoke all on function public.record_brand_payment_submission_unverified(
  uuid, integer, uuid
) from public, anon, authenticated, service_role;
alter function public.record_brand_payment_submission_unverified(uuid, integer, uuid)
  set schema cosign_private;

alter function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) rename to record_brand_payment_submission_cancellation_unverified;
revoke all on function public.record_brand_payment_submission_cancellation_unverified(
  uuid, integer, uuid
) from public, anon, authenticated, service_role;
alter function public.record_brand_payment_submission_cancellation_unverified(
  uuid, integer, uuid
) set schema cosign_private;

create function cosign_private.require_brand_campaign_spend_access(
  p_deal_id uuid,
  p_actor uuid
)
returns void
language plpgsql security definer set search_path = ''
as $$
declare
  v_workspace_id uuid;
  v_campaign_id uuid;
begin
  if p_actor is null or p_actor is distinct from auth.uid() then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  select deal.brand_workspace_id, deal.campaign_id
    into v_workspace_id, v_campaign_id
  from public.deals deal
  where deal.id = p_deal_id
    and exists (
      select 1 from public.brand_memberships membership
      where membership.workspace_id = deal.brand_workspace_id
        and membership.user_id = p_actor and membership.revoked_at is null
    );
  if v_workspace_id is null then
    raise exception 'deal_payment_brand_unavailable' using errcode = '42501';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_workspace_id, p_actor, 'manage_spend', v_campaign_id
  ) then
    raise exception 'brand_payment_permission_required' using errcode = '42501';
  end if;
end;
$$;
revoke all on function cosign_private.require_brand_campaign_spend_access(uuid, uuid)
  from public, anon, authenticated, service_role;

create function public.create_deal_payment_obligation(
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  contract_version integer,
  amount_minor bigint,
  currency_code text,
  funding_status text,
  submission_status text,
  payment_version integer
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_deal_id is null then
    raise exception 'invalid_deal_payment_request' using errcode = '22023';
  end if;
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);

  return query
    select * from cosign_private.create_deal_payment_obligation_unverified(
      p_deal_id, p_expected_contract_version, p_request_id
    );
end;
$$;
revoke all on function public.create_deal_payment_obligation(uuid, integer, uuid)
  from public, anon, service_role;
grant execute on function public.create_deal_payment_obligation(uuid, integer, uuid)
  to authenticated;

create function public.record_brand_payment_submission(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submitted_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  return query
    select * from cosign_private.record_brand_payment_submission_unverified(
      p_deal_id, p_expected_version, p_request_id
    );
end;
$$;
revoke all on function public.record_brand_payment_submission(uuid, integer, uuid)
  from public, anon, service_role;
grant execute on function public.record_brand_payment_submission(uuid, integer, uuid)
  to authenticated;

create function public.record_brand_payment_submission_cancellation(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submission_cancelled_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
begin
  perform cosign_private.require_brand_campaign_spend_access(p_deal_id, v_actor);
  return query
    select * from cosign_private.record_brand_payment_submission_cancellation_unverified(
      p_deal_id, p_expected_version, p_request_id
    );
end;
$$;
revoke all on function public.record_brand_payment_submission_cancellation(uuid, integer, uuid)
  from public, anon, service_role;
grant execute on function public.record_brand_payment_submission_cancellation(uuid, integer, uuid)
  to authenticated;

-- Preserve distinct campaign permissions for approving work versus managing
-- spend. Update the current approval routine to call the private implementation
-- directly after validating its review permission. Fail closed if its source
-- no longer matches this audited function shape.
do $$
declare
  v_definition text;
  v_payment_call_matches integer;
  v_unavailable_guard_matches integer;
  v_normalized_definition text;
  v_normalized_guard text;
  v_unavailable_guard_pattern text :=
    'if[[:space:]]+v_deal[.]id[[:space:]]+is[[:space:]]+null[[:space:]]+then[[:space:]]+raise[[:space:]]+exception[[:space:]]+''deal_completion_unavailable''[[:space:]]+using[[:space:]]+errcode[[:space:]]*=[[:space:]]*''42501'';[[:space:]]+end[[:space:]]+if;';
  v_payment_call text := 'public.create_deal_payment_obligation(';
  v_unavailable_guard text :=
    '  if v_deal.id is null then
    raise exception ''deal_completion_unavailable'' using errcode = ''42501'';
  end if;';
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)'::regprocedure
  );
  v_payment_call_matches := (
    pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.replace(v_definition, v_payment_call, ''))
  ) / pg_catalog.length(v_payment_call);
  v_normalized_definition := pg_catalog.regexp_replace(
    v_definition, '[[:space:]]+', ' ', 'g'
  );
  v_normalized_guard := pg_catalog.regexp_replace(
    v_unavailable_guard, '[[:space:]]+', ' ', 'g'
  );
  v_unavailable_guard_matches := (
    pg_catalog.length(v_normalized_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_normalized_definition, v_normalized_guard, ''
      ))
  ) / pg_catalog.length(v_normalized_guard);
  if v_payment_call_matches <> 1 or v_unavailable_guard_matches <> 1 then
    raise exception 'payment_obligation_permission_migration_definition_mismatch';
  end if;
  v_definition := pg_catalog.replace(
    v_definition,
    v_payment_call,
    'cosign_private.create_deal_payment_obligation_unverified('
  );
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    v_unavailable_guard_pattern,
    v_unavailable_guard || E'\n  if not cosign_private.brand_workspace_member_has_permission(\n'
      || E'      v_deal.brand_workspace_id, v_actor, ''approve_deliverables'', v_deal.campaign_id\n'
      || E'  ) then\n'
      || E'    raise exception ''deal_completion_unavailable'' using errcode = ''42501'';\n'
      || E'  end if;',
    'g'
  );
  execute v_definition;
end;
$$;

-- Keep read-only preflight behavior aligned with the write gate.
do $$
declare
  v_definition text;
  v_gate_matches integer;
  v_normalized_definition text;
  v_normalized_gate text;
  v_gate_pattern text :=
    'elsif[[:space:]]+v_reason[[:space:]]+is[[:space:]]+null[[:space:]]+and[[:space:]]+not[[:space:]]+v_is_brand[[:space:]]+then[[:space:]]+v_reason[[:space:]]*:=[[:space:]]*''brand_action_required'';[[:space:]]*elsif[[:space:]]+v_reason[[:space:]]+is[[:space:]]+null[[:space:]]+then[[:space:]]+v_can_create[[:space:]]*:=[[:space:]]*true;';
  v_gate text :=
    '  elsif v_reason is null and not v_is_brand then
    v_reason := ''brand_action_required'';
  elsif v_reason is null then
    v_can_create := true;';
  v_replacement text :=
    '  elsif v_reason is null and not v_is_brand then
    v_reason := ''brand_action_required'';
  elsif v_reason is null and not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, ''manage_spend'', v_deal.campaign_id
  ) then
    v_reason := ''brand_payment_permission_required'';
  elsif v_reason is null then
    v_can_create := true;';
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_deal_payment_preflight(uuid)'::regprocedure
  );
  v_normalized_definition := pg_catalog.regexp_replace(
    v_definition, '[[:space:]]+', ' ', 'g'
  );
  v_normalized_gate := pg_catalog.regexp_replace(
    v_gate, '[[:space:]]+', ' ', 'g'
  );
  v_gate_matches := (
    pg_catalog.length(v_normalized_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_normalized_definition, v_normalized_gate, ''
      ))
  ) / pg_catalog.length(v_normalized_gate);
  if v_gate_matches <> 1 then
    raise exception 'payment_preflight_permission_migration_definition_mismatch';
  end if;
  execute pg_catalog.regexp_replace(v_definition, v_gate_pattern, v_replacement, 'g');
end;
$$;

-- Payment amounts and history are budget data. Respect the explicit budget
-- scope when loading the preflight instead of treating workspace membership
-- alone as authorization.
do $$
declare
  v_definition text;
  v_membership_gate_matches integer;
  v_normalized_definition text;
  v_normalized_membership_gate text;
  v_membership_gate_pattern text :=
    'deal[.]creator_user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+or[[:space:]]+exists[[:space:]]*[(][[:space:]]*select[[:space:]]+1[[:space:]]+from[[:space:]]+public[.]brand_memberships[[:space:]]+membership[[:space:]]+where[[:space:]]+membership[.]workspace_id[[:space:]]*=[[:space:]]*deal[.]brand_workspace_id[[:space:]]+and[[:space:]]+membership[.]user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+and[[:space:]]+membership[.]revoked_at[[:space:]]+is[[:space:]]+null[[:space:]]*[)]';
  v_membership_gate text :=
    'deal.creator_user_id = v_actor or exists (
        select 1 from public.brand_memberships membership
        where membership.workspace_id = deal.brand_workspace_id
          and membership.user_id = v_actor and membership.revoked_at is null
      )';
  v_budget_gate text :=
    'deal.creator_user_id = v_actor or cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, v_actor, ''view_budget'', deal.campaign_id
      )';
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_deal_payment_preflight(uuid)'::regprocedure
  );
  v_normalized_definition := pg_catalog.regexp_replace(
    v_definition, '[[:space:]]+', ' ', 'g'
  );
  v_normalized_membership_gate := pg_catalog.regexp_replace(
    v_membership_gate, '[[:space:]]+', ' ', 'g'
  );
  v_membership_gate_matches := (
    pg_catalog.length(v_normalized_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_normalized_definition, v_normalized_membership_gate, ''
      ))
  ) / pg_catalog.length(v_normalized_membership_gate);
  if v_membership_gate_matches <> 1 then
    raise exception 'payment_preflight_budget_migration_definition_mismatch';
  end if;
  execute pg_catalog.regexp_replace(
    v_definition, v_membership_gate_pattern, v_budget_gate, 'g'
  );
end;
$$;

-- Keep the paged event projection available to budget-authorized Brand
-- members, while respecting per-campaign assignments.
do $$
declare
  v_definition text;
  v_owner_gate_matches integer;
  v_normalized_definition text;
  v_normalized_owner_gate text;
  v_owner_gate_pattern text :=
    'or[[:space:]]+exists[[:space:]]*[(][[:space:]]*select[[:space:]]+1[[:space:]]+from[[:space:]]+public[.]brand_memberships[[:space:]]+membership[[:space:]]+where[[:space:]]+membership[.]workspace_id[[:space:]]*=[[:space:]]*deal[.]brand_workspace_id[[:space:]]+and[[:space:]]+membership[.]user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+and[[:space:]]+membership[.]role[[:space:]]*=[[:space:]]*''owner''[[:space:]]+and[[:space:]]+membership[.]revoked_at[[:space:]]+is[[:space:]]+null[[:space:]]*[)]';
  v_owner_gate text :=
    'or exists (
          select 1
          from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = v_actor
            and membership.role = ''owner''
            and membership.revoked_at is null
        )';
  v_budget_gate text :=
    'or cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, v_actor, ''view_budget'', deal.campaign_id
        )';
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.list_deal_payment_event_history(uuid,bigint,integer)'::regprocedure
  );
  v_normalized_definition := pg_catalog.regexp_replace(
    v_definition, '[[:space:]]+', ' ', 'g'
  );
  v_normalized_owner_gate := pg_catalog.regexp_replace(
    v_owner_gate, '[[:space:]]+', ' ', 'g'
  );
  v_owner_gate_matches := (
    pg_catalog.length(v_normalized_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_normalized_definition, v_normalized_owner_gate, ''
      ))
  ) / pg_catalog.length(v_normalized_owner_gate);
  if v_owner_gate_matches <> 1 then
    raise exception 'payment_history_budget_migration_definition_mismatch';
  end if;
  execute pg_catalog.regexp_replace(v_definition, v_owner_gate_pattern, v_budget_gate, 'g');
end;
$$;
comment on function public.list_deal_payment_event_history(uuid, bigint, integer) is
  'Read-only newest-first payment-event projection for the deal Creator or active Brand members with campaign budget access; exposes no actor, provider, request, amount, or payload metadata and returns at most 50 rows.';

-- The workspace billing summary is budget data too. Migration 012 already
-- applies its workspace-level and campaign-assignment checks. Verify those
-- guards here rather than attempting to rewrite a function that is already
-- in the intended state.
do $$
declare
  v_definition text;
  v_workspace_budget_guard_matches integer;
  v_campaign_budget_filter_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_brand_payment_obligation_summary(uuid)'::regprocedure
  );
  v_workspace_budget_guard_matches := (
    pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_definition, 'v_actor, ''view_budget'', null', ''
      ))
  ) / pg_catalog.length('v_actor, ''view_budget'', null');
  v_campaign_budget_filter_matches := (
    pg_catalog.length(v_definition)
    - pg_catalog.length(pg_catalog.replace(
        v_definition,
        'v_actor, ''view_budget'', deal.campaign_id',
        ''
      ))
  ) / pg_catalog.length('v_actor, ''view_budget'', deal.campaign_id');
  if v_workspace_budget_guard_matches <> 1
      or v_campaign_budget_filter_matches <> 1 then
    raise exception 'payment_summary_budget_migration_definition_mismatch';
  end if;
end;
$$;
comment on function public.get_brand_payment_obligation_summary(uuid) is
  'Returns read-only signed-obligation totals only for the active Brand member’s campaigns with budget access; never initiates or confirms a transfer.';

comment on function public.create_deal_payment_obligation(uuid, integer, uuid) is
  'Creates one idempotent flat obligation from the signed current contract only for an assigned Brand member with campaign manage_spend access; completion approval uses the private implementation after its separate review-access check.';

commit;

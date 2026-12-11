-- Scope Brand contract and payment-plan access to the workspace's existing
-- per-campaign budget and spend permissions. Creator party access is unchanged.
-- Backfill: none. Existing cards stay canonical and are filtered at read time.
-- Repair: forward migration; inaccessible historical rows remain intact.
-- Test: targeted assigned-member acceptance remains open; do not infer it from
-- the earlier membership-only contract fixtures.

begin;

-- Contract cards contain compensation and other budget terms. Keep the
-- workspace membership gate, then return only campaigns with budget access.
do $$
declare
  v_definition text;
  v_normalized text;
  v_needle text;
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.list_brand_contract_cards(uuid,timestamptz,uuid,integer)'::regprocedure
  );
  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'where deal.brand_workspace_id = p_workspace_id';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'brand_contract_list_budget_scope_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'where[[:space:]]+deal[.]brand_workspace_id[[:space:]]*=[[:space:]]*p_workspace_id',
    'where deal.brand_workspace_id = p_workspace_id and cosign_private.brand_workspace_member_has_permission(p_workspace_id, v_actor, ''view_budget'', deal.campaign_id)',
    'g'
  );
  execute v_definition;

  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_brand_contract_card(uuid,uuid)'::regprocedure
  );
  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'where deal.brand_workspace_id = p_workspace_id and deal.id = p_deal_id';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'brand_contract_detail_budget_scope_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'where[[:space:]]+deal[.]brand_workspace_id[[:space:]]*=[[:space:]]*p_workspace_id[[:space:]]+and[[:space:]]+deal[.]id[[:space:]]*=[[:space:]]*p_deal_id',
    'where deal.brand_workspace_id = p_workspace_id and deal.id = p_deal_id and cosign_private.brand_workspace_member_has_permission(p_workspace_id, v_actor, ''view_budget'', deal.campaign_id)',
    'g'
  );
  execute v_definition;
end;
$$;

-- Signed PDFs expose the full commercial agreement. Creators retain access as
-- deal parties; Brand members need view_budget on that exact campaign.
do $$
declare
  v_definition text;
  v_normalized text;
  v_needle text;
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_signed_deal_contract_record(uuid)'::regprocedure
  );
  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'v_is_party := v_actor = v_deal.creator_user_id or exists ( select 1 from public.brand_memberships membership where membership.workspace_id = v_deal.brand_workspace_id and membership.user_id = v_actor and membership.revoked_at is null );';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'signed_contract_budget_scope_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'v_is_party[[:space:]]*:=[[:space:]]*v_actor[[:space:]]*=[[:space:]]*v_deal[.]creator_user_id[[:space:]]+or[[:space:]]+exists[[:space:]]*[(][[:space:]]*select[[:space:]]+1[[:space:]]+from[[:space:]]+public[.]brand_memberships[[:space:]]+membership[[:space:]]+where[[:space:]]+membership[.]workspace_id[[:space:]]*=[[:space:]]*v_deal[.]brand_workspace_id[[:space:]]+and[[:space:]]+membership[.]user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+and[[:space:]]+membership[.]revoked_at[[:space:]]+is[[:space:]]+null[[:space:]]*[)][[:space:]]*;',
    'v_is_party := v_actor = v_deal.creator_user_id or cosign_private.brand_workspace_member_has_permission(v_deal.brand_workspace_id, v_actor, ''view_budget'', v_deal.campaign_id);',
    'g'
  );
  execute v_definition;
end;
$$;

-- Lifecycle status includes the full commercial agreement. A Brand member
-- needs campaign budget access to read it, and spend access to send/sign it.
do $$
declare
  v_definition text;
  v_normalized text;
  v_needle text;
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.get_deal_contract_lifecycle_status(uuid)'::regprocedure
  );
  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'v_is_brand := exists ( select 1 from public.brand_memberships membership where membership.workspace_id = v_deal.brand_workspace_id and membership.user_id = v_actor and membership.revoked_at is null );';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'contract_lifecycle_budget_scope_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'v_is_brand[[:space:]]*:=[[:space:]]*exists[[:space:]]*[(][[:space:]]*select[[:space:]]+1[[:space:]]+from[[:space:]]+public[.]brand_memberships[[:space:]]+membership[[:space:]]+where[[:space:]]+membership[.]workspace_id[[:space:]]*=[[:space:]]*v_deal[.]brand_workspace_id[[:space:]]+and[[:space:]]+membership[.]user_id[[:space:]]*=[[:space:]]*v_actor[[:space:]]+and[[:space:]]+membership[.]revoked_at[[:space:]]+is[[:space:]]+null[[:space:]]*[)][[:space:]]*;',
    'v_is_brand := cosign_private.brand_workspace_member_has_permission(v_deal.brand_workspace_id, v_actor, ''view_budget'', v_deal.campaign_id);',
    'g'
  );

  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'v_can_send := v_is_brand and v_ready';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'contract_lifecycle_spend_scope_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'v_can_send[[:space:]]*:=[[:space:]]*v_is_brand[[:space:]]+and[[:space:]]+v_ready',
    'v_can_send := v_is_brand and cosign_private.brand_workspace_member_has_permission(v_deal.brand_workspace_id, v_actor, ''manage_spend'', v_deal.campaign_id) and v_ready',
    'g'
  );

  v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
  v_needle := 'elsif v_is_brand and v_contract.state = ''draft_generated'' and not v_can_send then v_blocker := ''draft_terms_incomplete'';';
  v_matches := (
    pg_catalog.length(v_normalized)
    - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
  ) / pg_catalog.length(v_needle);
  if v_matches <> 1 then
    raise exception 'contract_lifecycle_spend_blocker_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition,
    'elsif[[:space:]]+v_is_brand[[:space:]]+and[[:space:]]+v_contract[.]state[[:space:]]*=[[:space:]]*''draft_generated''[[:space:]]+and[[:space:]]+not[[:space:]]+v_can_send[[:space:]]+then[[:space:]]+v_blocker[[:space:]]*:=[[:space:]]*''draft_terms_incomplete''[[:space:]]*;',
    'elsif v_is_brand and v_contract.state = ''draft_generated'' and not cosign_private.brand_workspace_member_has_permission(v_deal.brand_workspace_id, v_actor, ''manage_spend'', v_deal.campaign_id) then v_blocker := ''brand_spend_permission_required''; elsif v_is_brand and v_contract.state = ''draft_generated'' and not v_can_send then v_blocker := ''draft_terms_incomplete'';',
    'g'
  );
  execute v_definition;
end;
$$;

-- Editing private Brand contract drafts changes payment terms. Keep the
-- membership-filtered row lookup to avoid exposing deals to nonmembers, then
-- require manage_spend before both new writes and idempotent retries.
do $$
declare
  v_signature regprocedure;
  v_definition text;
  v_normalized text;
  v_needle text;
  v_matches integer;
  v_pattern text :=
    'if[[:space:]]+v_deal[.]id[[:space:]]+is[[:space:]]+null[[:space:]]+then[[:space:]]+raise[[:space:]]+exception[[:space:]]+''brand_contract_unavailable''[[:space:]]+using[[:space:]]+errcode[[:space:]]*=[[:space:]]*''42501''[[:space:]]*;[[:space:]]+end[[:space:]]+if[[:space:]]*;';
  v_replacement text := $replacement$if v_deal.id is null then
    raise exception 'brand_contract_unavailable' using errcode = '42501';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'manage_spend', v_deal.campaign_id
  ) then
    raise exception 'brand_spend_permission_required' using errcode = '42501';
  end if;$replacement$;
begin
  foreach v_signature in array ARRAY[
    'public.save_brand_contract_draft_terms(uuid,integer,uuid,text,text)'::regprocedure,
    'public.save_brand_contract_draft_payment_plan(uuid,integer,uuid,text,jsonb,text)'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_signature);
    v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
    v_needle := 'if v_deal.id is null then raise exception ''brand_contract_unavailable'' using errcode = ''42501''; end if;';
    v_matches := (
      pg_catalog.length(v_normalized)
      - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
    ) / pg_catalog.length(v_needle);
    if v_matches <> 1 then
      raise exception 'brand_contract_draft_spend_guard_definition_mismatch: %', v_signature;
    end if;
    v_definition := pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
    execute v_definition;
  end loop;
end;
$$;

-- A workspace owner or a campaign assignee with manage_spend can put a draft
-- into signature circulation. Check permission before the idempotent retry.
do $$
declare
  v_signature regprocedure;
  v_definition text;
  v_normalized text;
  v_needle text;
  v_matches integer;
  v_pattern text :=
    'if[[:space:]]+v_deal[.]id[[:space:]]+is[[:space:]]+null[[:space:]]+then[[:space:]]+raise[[:space:]]+exception[[:space:]]+''deal_contract_unavailable''[[:space:]]+using[[:space:]]+errcode[[:space:]]*=[[:space:]]*''42501''[[:space:]]*;[[:space:]]+end[[:space:]]+if[[:space:]]*;';
  v_replacement text := $replacement$if v_deal.id is null then
    raise exception 'deal_contract_unavailable' using errcode = '42501';
  end if;
  if not cosign_private.brand_workspace_member_has_permission(
      v_deal.brand_workspace_id, v_actor, 'manage_spend', v_deal.campaign_id
  ) then
    raise exception 'brand_spend_permission_required' using errcode = '42501';
  end if;$replacement$;
begin
  foreach v_signature in array ARRAY[
    'public.send_deal_contract_for_creator_review(uuid,integer,text,text,uuid)'::regprocedure,
    'public.send_and_sign_deal_contract_for_creator_review(uuid,integer,text,text,text,text,boolean,uuid)'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_signature);
    v_normalized := pg_catalog.regexp_replace(v_definition, '[[:space:]]+', ' ', 'g');
    v_needle := 'if v_deal.id is null then raise exception ''deal_contract_unavailable'' using errcode = ''42501''; end if;';
    v_matches := (
      pg_catalog.length(v_normalized)
      - pg_catalog.length(pg_catalog.replace(v_normalized, v_needle, ''))
    ) / pg_catalog.length(v_needle);
    if v_matches <> 1 then
      raise exception 'contract_send_spend_guard_definition_mismatch: %', v_signature;
    end if;
    execute pg_catalog.regexp_replace(v_definition, v_pattern, v_replacement, 'g');
  end loop;
end;
$$;

-- Only owners and members with budget access on this campaign receive the
-- countersignature alert. Hide historical unscoped copies through the feed RLS
-- helper without deleting their audit records.
create or replace function cosign_private.record_creator_contract_signed_notification()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_deal public.deals%rowtype;
begin
  if new.event_type <> 'creator_signed' then
    return new;
  end if;

  select deal.* into v_deal
  from public.deals deal
  where deal.id = new.deal_id;

  if not found or v_deal.creator_user_id is distinct from new.actor_user_id then
    return new;
  end if;

  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  )
  select membership.user_id, 'brand', 'creator_contract_signed', 'contract',
    new.request_id, v_deal.campaign_id, v_deal.id, v_deal.brand_workspace_id,
    '/brand/contracts?workspace=' || v_deal.brand_workspace_id::text
      || '&deal=' || v_deal.id::text,
    new.occurred_at
  from public.brand_memberships membership
  where membership.workspace_id = v_deal.brand_workspace_id
    and membership.revoked_at is null
    and (
      membership.role = 'owner'
      or exists (
        select 1
        from public.brand_workspace_member_access access
        join public.brand_workspace_campaign_assignments assignment
          on assignment.workspace_id = access.workspace_id
          and assignment.user_id = access.user_id
          and assignment.campaign_id = v_deal.campaign_id
        where access.workspace_id = membership.workspace_id
          and access.user_id = membership.user_id
          and access.can_view_budget
      )
    )
  on conflict (source_kind, source_message_id, recipient_user_id)
    do nothing;

  return new;
end;
$$;
revoke all on function cosign_private.record_creator_contract_signed_notification()
  from public, anon, authenticated;

alter function cosign_private.can_read_in_app_notification(uuid, uuid)
  rename to can_read_in_app_notification_pre_contract_budget_scope;
revoke all on function cosign_private.can_read_in_app_notification_pre_contract_budget_scope(uuid, uuid)
  from public, anon, authenticated;

create function cosign_private.can_read_in_app_notification(
  p_notification_id uuid, p_actor uuid
)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select cosign_private.can_read_in_app_notification_pre_contract_budget_scope(
      p_notification_id, p_actor
    )
    and (
      notification.event_type <> 'creator_contract_signed'
      or cosign_private.brand_workspace_member_has_permission(
        notification.brand_workspace_id, p_actor, 'view_budget', notification.campaign_id
      )
    )
  from public.in_app_notifications notification
  where notification.id = p_notification_id
    and notification.recipient_user_id = p_actor;
$$;
revoke all on function cosign_private.can_read_in_app_notification(uuid, uuid)
  from public, anon, authenticated;

comment on function public.list_brand_contract_cards(uuid, timestamptz, uuid, integer) is
  'Returns current Brand contract cards only for campaigns with explicit view_budget access; workspace owners retain access.';
comment on function public.get_brand_contract_card(uuid, uuid) is
  'Returns one current Brand contract card only for its campaign when the caller has view_budget access.';
comment on function public.get_signed_deal_contract_record(uuid) is
  'Returns the exact signed agreement to its Creator party or a Brand workspace owner/member with campaign-scoped view_budget access.';
comment on function public.save_brand_contract_draft_terms(uuid, integer, uuid, text, text) is
  'Saves a private Brand contract draft only for an active workspace owner or a member with campaign-scoped manage_spend access.';
comment on function public.save_brand_contract_draft_payment_plan(uuid, integer, uuid, text, jsonb, text) is
  'Saves a private Brand payment-plan draft only for an active workspace owner or a member with campaign-scoped manage_spend access.';
comment on function public.get_deal_contract_lifecycle_status(uuid) is
  'Returns contract terms only to the Creator or an active Brand owner/member with campaign-scoped view_budget; sending requires manage_spend.';
comment on function public.send_and_sign_deal_contract_for_creator_review(uuid, integer, text, text, text, text, boolean, uuid) is
  'Sends and signs the exact current Brand draft only for an active workspace owner or a member with campaign-scoped manage_spend access.';
comment on function cosign_private.record_creator_contract_signed_notification() is
  'Creates an in-app agreement notice only for the workspace owner and active campaign assignees with view_budget; email and push remain disabled.';

commit;

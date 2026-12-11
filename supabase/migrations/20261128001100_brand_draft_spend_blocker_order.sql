-- Draft editing depends on campaign spend access. Keep that denial visible
-- when the separate signing policy also blocks legal actions.
begin;

do $$
declare
  v_definition text := pg_catalog.pg_get_functiondef(
    'public.get_deal_contract_lifecycle_status(uuid)'::regprocedure
  );
  v_spend_branch constant text := $branch$elsif v_is_brand and v_contract.state = 'draft_generated' and not cosign_private.brand_workspace_member_has_permission(v_deal.brand_workspace_id, v_actor, 'manage_spend', v_deal.campaign_id) then v_blocker := 'brand_spend_permission_required';$branch$;
  v_legal_pattern constant text :=
    'if[[:space:]]+not[[:space:]]+v_ready[[:space:]]+then[[:space:]]+v_blocker[[:space:]]*:=[[:space:]]*''legal_approval_required'';';
  v_legal_matches integer;
begin
  select count(*) into v_legal_matches
  from pg_catalog.regexp_matches(v_definition, v_legal_pattern, 'g');
  if v_legal_matches <> 1
      or pg_catalog.length(v_definition) -
         pg_catalog.length(pg_catalog.replace(v_definition, v_spend_branch, '')) <> pg_catalog.length(v_spend_branch) then
    raise exception 'brand_draft_spend_blocker_definition_mismatch';
  end if;

  v_definition := pg_catalog.replace(v_definition, v_spend_branch, '');
  execute pg_catalog.regexp_replace(v_definition, v_legal_pattern, $replacement$
if v_is_brand and not v_is_creator and v_contract.state = 'draft_generated'
      and not cosign_private.brand_workspace_member_has_permission(
        v_deal.brand_workspace_id, v_actor, 'manage_spend', v_deal.campaign_id
      ) then
    v_blocker := 'brand_spend_permission_required';
  elsif not v_ready then
    v_blocker := 'legal_approval_required';$replacement$);
end;
$$;

commit;

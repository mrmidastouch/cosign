-- Recover the original acknowledgement after the client loses its response.
-- Current deal state alone cannot identify the actor or request that advanced it.
create function public.get_my_deal_contract_lifecycle_receipt(
  p_operation text,
  p_deal_id uuid,
  p_expected_contract_version integer,
  p_expected_policy_version text,
  p_request_id uuid,
  p_expected_terms_sha256 text default null,
  p_expected_template_sha256 text default null,
  p_signature_kind text default null,
  p_signature_value text default null,
  p_consent_accepted boolean default null
)
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_payload jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_operation is null or p_operation not in ('send', 'review', 'sign', 'start')
      or p_deal_id is null or p_request_id is null
      or p_expected_contract_version is null or p_expected_contract_version < 1
      or p_expected_policy_version is null or p_expected_policy_version = '' then
    raise exception 'invalid_deal_contract_lifecycle_request' using errcode = '22023';
  end if;

  v_payload := pg_catalog.jsonb_build_object(
    'operation', p_operation, 'deal_id', p_deal_id,
    'contract_version', p_expected_contract_version, 'policy_version', p_expected_policy_version
  );
  if p_operation in ('send', 'sign') then
    v_payload := v_payload || pg_catalog.jsonb_build_object(
      'terms_sha256', p_expected_terms_sha256, 'signature_kind', p_signature_kind,
      'signature_value', pg_catalog.btrim(p_signature_value), 'consent_accepted', p_consent_accepted
    );
  end if;
  if p_operation = 'sign' then
    v_payload := v_payload || pg_catalog.jsonb_build_object('template_sha256', p_expected_template_sha256);
  elsif p_operation = 'start' then
    v_payload := v_payload || pg_catalog.jsonb_build_object('expected_stage', 'signed_pre_start');
  end if;

  return exists (
    select 1
    from cosign_private.deal_contract_lifecycle_requests request
    join public.deals deal on deal.id = request.deal_id
    where request.actor_user_id = v_actor
      and request.request_id = p_request_id
      and request.operation = p_operation
      and request.deal_id = p_deal_id
      and request.expected_contract_version = p_expected_contract_version
      and request.policy_version = p_expected_policy_version
      and request.payload_sha256 = pg_catalog.encode(
        pg_catalog.sha256(pg_catalog.convert_to(v_payload::text, 'UTF8')), 'hex'
      )
      and (
        (p_operation in ('review', 'sign', 'start') and deal.creator_user_id = v_actor)
        or (p_operation = 'send' and cosign_private.brand_workspace_member_has_permission(
          deal.brand_workspace_id, v_actor, 'manage_spend', deal.campaign_id
        ))
        -- Match the existing Start work authorization for a historical acknowledgement.
        or (p_operation = 'start' and exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = deal.brand_workspace_id
            and membership.user_id = v_actor and membership.revoked_at is null
        ))
      )
  );
end;
$$;

revoke all on function public.get_my_deal_contract_lifecycle_receipt(
  text, uuid, integer, text, uuid, text, text, text, text, boolean
) from public, anon, authenticated;
grant execute on function public.get_my_deal_contract_lifecycle_receipt(
  text, uuid, integer, text, uuid, text, text, text, text, boolean
) to authenticated;

begin;

create function public.get_persona_brand_verification_creation_anchor(
  p_workspace_id uuid,
  p_actor_user_id uuid,
  p_attempt_id uuid
)
returns timestamptz
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service_role_required' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.brand_memberships membership
    where membership.workspace_id = p_workspace_id
      and membership.user_id = p_actor_user_id
      and membership.role = 'owner' and membership.revoked_at is null
  ) then
    raise exception 'brand_workspace_owner_required' using errcode = '42501';
  end if;

  return (
    select attempt.created_at
    from cosign_private.brand_business_verification_attempts attempt
    where attempt.id = p_attempt_id and attempt.workspace_id = p_workspace_id
      and attempt.provider_code = 'persona' and attempt.status = 'creating'
      and attempt.provider_reference is null
  );
end;
$$;

revoke all on function public.get_persona_brand_verification_creation_anchor(uuid, uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.get_persona_brand_verification_creation_anchor(uuid, uuid, uuid)
  to service_role;

commit;

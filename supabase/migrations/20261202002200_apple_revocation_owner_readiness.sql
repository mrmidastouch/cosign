-- A signed-in owner can tell whether Cosign has the matching Apple grant.
-- The check returns a boolean and never reads another owner's record.
create function public.get_my_apple_sign_in_revocation_readiness()
returns boolean language plpgsql stable security definer set search_path = ''
as $$
declare
  v_owner uuid := auth.uid();
begin
  if v_owner is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  return exists (
    select 1 from cosign_private.apple_sign_in_revocation_credentials credential
    where credential.owner_user_id = v_owner
      and (select pg_catalog.array_agg(identity.provider_id)
           from auth.identities identity
           where identity.user_id = v_owner and identity.provider = 'apple') = array[credential.apple_subject]
  );
end;
$$;

revoke all on function public.get_my_apple_sign_in_revocation_readiness() from public, anon, authenticated, service_role;
grant execute on function public.get_my_apple_sign_in_revocation_readiness() to authenticated;

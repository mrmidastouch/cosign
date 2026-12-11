-- Supabase access tokens carry authentication time in the AMR entries. They do
-- not reliably include the OIDC `auth_time` claim, so a fresh password/OAuth
-- sign-in must be recognized without treating a routine token refresh as fresh
-- authentication.
create or replace function cosign_private.current_user_recently_reauthenticated()
returns boolean
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_auth_epoch bigint;
  v_now_epoch bigint := pg_catalog.date_part('epoch', pg_catalog.now())::bigint;
  v_amr jsonb := auth.jwt() -> 'amr';
begin
  if pg_catalog.jsonb_typeof(v_amr) <> 'array' then
    return false;
  end if;

  select pg_catalog.max(
    case when (entry ->> 'timestamp') ~ '^[0-9]{1,12}$'
      then (entry ->> 'timestamp')::bigint else null end
  )
    into v_auth_epoch
    from pg_catalog.jsonb_array_elements(v_amr) as amr(entry)
   where entry ->> 'method' in (
     'password', 'oauth', 'otp', 'totp', 'magiclink', 'sso/saml', 'webauthn'
   );

  if v_auth_epoch is null then
    return false;
  end if;

  return v_auth_epoch <= v_now_epoch + 30
    and v_auth_epoch >= v_now_epoch - 600;
end;
$$;

revoke all on function cosign_private.current_user_recently_reauthenticated()
  from public, anon, authenticated, service_role;

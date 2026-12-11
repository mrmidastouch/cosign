-- Transfer one app installation when a different signed-in owner enables push.
-- Re-registration replaces a rotated APNs token and removes the previous
-- owner's registration for this same Keychain installation and bundle.
-- No tokens are backfilled; APNs delivery remains provider-config dependent.
-- RLS and public RPC grants remain owner-authenticated.
-- Repair: forward-only; preserve registrations for other devices and bundles.
-- Test: apns_device_registration.sql exercises rotated-token account transfer.

begin;

create or replace function public.register_my_apns_device(
  p_device_id uuid,
  p_device_token text,
  p_environment text,
  p_bundle_id text
)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_token text := pg_catalog.lower(pg_catalog.btrim(p_device_token));
  v_bundle_id text := pg_catalog.btrim(p_bundle_id);
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_device_id is null or p_device_token is null or p_environment is null
      or p_environment not in ('development', 'production')
      or p_bundle_id is null
      or pg_catalog.char_length(v_bundle_id) not between 1 and 255
      or v_bundle_id !~ '^[A-Za-z0-9][A-Za-z0-9.-]*$'
      or pg_catalog.char_length(v_token) not between 64 and 512
      or pg_catalog.char_length(v_token) % 2 <> 0
      or v_token !~ '^[0-9a-f]+$' then
    raise exception 'invalid_apns_device_registration' using errcode = '22023';
  end if;
  if not cosign_private.user_has_push_notification_consent(v_actor) then
    raise exception 'push_consent_required' using errcode = '42501';
  end if;

  -- The Keychain installation ID stays stable across token rotations and
  -- account changes. Remove only this installation's previous bundle owner.
  delete from cosign_private.apns_device_registrations registration
    where registration.device_id = p_device_id
      and registration.bundle_id = v_bundle_id
      and registration.user_id <> v_actor;

  -- APNs tokens may also move to a fresh installation identity after restore.
  delete from cosign_private.apns_device_registrations registration
    where registration.environment = p_environment
      and registration.bundle_id = v_bundle_id
      and registration.device_token = v_token
      and (registration.user_id <> v_actor or registration.device_id <> p_device_id);

  insert into cosign_private.apns_device_registrations (
    user_id, device_id, environment, bundle_id, device_token
  ) values (
    v_actor, p_device_id, p_environment, v_bundle_id, v_token
  )
  on conflict (user_id, device_id) do update
    set environment = excluded.environment,
        bundle_id = excluded.bundle_id,
        device_token = excluded.device_token,
        updated_at = pg_catalog.clock_timestamp();
  return true;
end;
$$;
revoke all on function public.register_my_apns_device(uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.register_my_apns_device(uuid, text, text, text)
  to authenticated;

commit;

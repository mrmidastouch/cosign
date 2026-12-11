-- Remove stale push registrations for this app installation when a different
-- account signs in after the previous session expired or was replaced.
-- The caller must be authenticated and possess the installation UUID stored in
-- this installation's device-only Keychain. This does not register a token or
-- enable push consent for the current account.
-- Backfill: none. RLS and private APNs token storage remain unchanged.
-- Repair: forward-only; only rows for this installation and app bundle that
-- belong to another user are removed.

begin;

create function public.clear_previous_owner_apns_installation(
  p_device_id uuid,
  p_bundle_id text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := auth.uid();
  v_bundle_id text := pg_catalog.btrim(p_bundle_id);
  v_deleted integer;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  if p_device_id is null or p_bundle_id is null
      or v_bundle_id <> 'com.join-cosign.ios' then
    raise exception 'invalid_apns_device_registration' using errcode = '22023';
  end if;

  delete from cosign_private.apns_device_registrations registration
  where registration.device_id = p_device_id
    and registration.bundle_id = v_bundle_id
    and registration.user_id <> v_actor;
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

revoke all on function public.clear_previous_owner_apns_installation(uuid, text)
  from public, anon, authenticated;
grant execute on function public.clear_previous_owner_apns_installation(uuid, text)
  to authenticated;

commit;

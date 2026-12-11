-- Allow the already verified Instagram Business Login flow to finish in the
-- authenticated web profile settings page. OAuth attempts remain private,
-- single-use, owner-bound, and short-lived.

alter table cosign_private.instagram_oauth_attempts
  drop constraint instagram_oauth_attempts_completion_surface_check;
alter table cosign_private.instagram_oauth_attempts
  add constraint instagram_oauth_attempts_completion_surface_check
  check (completion_surface in ('ios', 'web'));

create function public.create_instagram_oauth_attempt_for_surface(
  p_state_hash text,
  p_creator_user_id uuid,
  p_completion_surface text
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_recent integer;
  v_expiry timestamptz;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$'
      or p_creator_user_id is null or p_completion_surface is distinct from 'web' then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_creator_user_id::text, 710240003)
  );
  if not exists (
    select 1 from public.creator_accounts creator
    where creator.user_id = p_creator_user_id
  ) then
    raise exception 'instagram_creator_required' using errcode = '42501';
  end if;
  delete from cosign_private.instagram_oauth_attempts attempt
    where attempt.created_at < v_now - interval '24 hours';
  select pg_catalog.count(*)::integer into v_recent
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.creator_user_id = p_creator_user_id
      and attempt.created_at >= v_now - interval '1 hour';
  if v_recent >= 5 then
    raise exception 'instagram_oauth_rate_limited' using errcode = '54000';
  end if;
  v_expiry := v_now + interval '10 minutes';
  insert into cosign_private.instagram_oauth_attempts (
    state_hash, creator_user_id, completion_surface, created_at, expires_at
  ) values (p_state_hash, p_creator_user_id, 'web', v_now, v_expiry);
  return v_expiry;
end;
$$;
revoke all on function public.create_instagram_oauth_attempt_for_surface(text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.create_instagram_oauth_attempt_for_surface(text, uuid, text)
  to service_role;

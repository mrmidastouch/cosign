-- Allow the existing owner-bound YouTube OAuth flow to return to the web
-- Performance route as well as the native app. The callback origin is stored
-- only for a server-created attempt and is checked against the Edge Function's
-- exact allowlist again before redirecting.

alter table cosign_private.youtube_oauth_attempts
  add column completion_surface text not null default 'ios'
    check (completion_surface in ('ios', 'web')),
  add column completion_web_origin text,
  add constraint youtube_oauth_completion_origin_shape check (
    completion_web_origin is null
    or (char_length(completion_web_origin) <= 300
      and completion_web_origin ~ '^https?://[^/?#]+$')
  ),
  add constraint youtube_oauth_completion_surface_origin check (
    (completion_surface = 'ios' and completion_web_origin is null)
    or (completion_surface = 'web' and completion_web_origin is not null)
  );

create or replace function public.create_youtube_web_oauth_attempt(
  p_state_hash text,
  p_creator_user_id uuid,
  p_code_verifier text,
  p_redirect_uri text,
  p_web_origin text
)
returns timestamptz
language plpgsql security definer set search_path = ''
as $$
declare
  v_expiry timestamptz;
  v_updated integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  if p_web_origin is null or char_length(p_web_origin) > 300
      or p_web_origin !~ '^https?://[^/?#]+$' then
    raise exception 'invalid_youtube_web_origin' using errcode = '22023';
  end if;

  v_expiry := public.create_youtube_oauth_attempt(
    p_state_hash, p_creator_user_id, p_code_verifier, p_redirect_uri
  );
  update cosign_private.youtube_oauth_attempts attempt
    set completion_surface = 'web', completion_web_origin = p_web_origin
    where attempt.state_hash = p_state_hash
      and attempt.creator_user_id = p_creator_user_id
      and attempt.status = 'pending';
  get diagnostics v_updated = row_count;
  if v_updated <> 1 then
    raise exception 'youtube_web_oauth_attempt_unavailable' using errcode = '42501';
  end if;
  return v_expiry;
end;
$$;
revoke all on function public.create_youtube_web_oauth_attempt(text, uuid, text, text, text)
  from public, anon, authenticated;
grant execute on function public.create_youtube_web_oauth_attempt(text, uuid, text, text, text)
  to service_role;

create or replace function public.claim_youtube_oauth_attempt(p_state_hash text)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_attempt cosign_private.youtube_oauth_attempts%rowtype;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'youtube_service_role_required' using errcode = '42501';
  end if;
  update cosign_private.youtube_oauth_attempts attempt
    set status = 'processing', claimed_at = pg_catalog.clock_timestamp()
    where attempt.state_hash = p_state_hash
      and attempt.status = 'pending'
      and attempt.expires_at > pg_catalog.clock_timestamp()
    returning attempt.* into v_attempt;
  if v_attempt.state_hash is null then return null; end if;
  return pg_catalog.jsonb_build_object(
    'creator_user_id', v_attempt.creator_user_id,
    'code_verifier', v_attempt.code_verifier,
    'redirect_uri', v_attempt.redirect_uri,
    'completion_surface', v_attempt.completion_surface,
    'completion_web_origin', v_attempt.completion_web_origin
  );
end;
$$;
revoke all on function public.claim_youtube_oauth_attempt(text) from public, anon, authenticated;
grant execute on function public.claim_youtube_oauth_attempt(text) to service_role;

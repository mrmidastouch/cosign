-- Preserve callback claim failures without mislabeling them as user cancellation.
-- Backfill: none; existing OAuth attempts retain their current terminal status.
-- RLS: unchanged. Only the service role can mark a still-pending attempt failed.
-- Repair: retries create a new one-use attempt; this function is callback-only.
-- Test: instagram_oauth_claim_failure_state.sql checks pending-only semantics.

create function public.fail_instagram_oauth_claim_attempt(p_state_hash text)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare
  v_count integer;
begin
  if coalesce(auth.jwt() ->> 'role', '') <> 'service_role' then
    raise exception 'instagram_service_role_required' using errcode = '42501';
  end if;
  if p_state_hash is null or p_state_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid_instagram_oauth_attempt' using errcode = '22023';
  end if;

  -- Only close attempts that the claim RPC left pending. If it committed but
  -- its response was lost, another callback may own `processing`; do not race it.
  update cosign_private.instagram_oauth_attempts attempt
    set status = 'failed', failure_code = 'callback_claim_failed'
    where attempt.state_hash = p_state_hash
      and attempt.status = 'pending';
  get diagnostics v_count = row_count;
  return v_count > 0;
end;
$$;
revoke all on function public.fail_instagram_oauth_claim_attempt(text)
  from public, anon, authenticated;
grant execute on function public.fail_instagram_oauth_claim_attempt(text)
  to service_role;

comment on function public.fail_instagram_oauth_claim_attempt(text) is
  'Marks a still-pending Instagram OAuth attempt as a callback claim failure; never alters a processing attempt.';

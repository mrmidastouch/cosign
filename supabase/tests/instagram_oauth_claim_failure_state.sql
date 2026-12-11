-- Disposable-only regression for callback claim failures that occur before an
-- attempt can transition from pending to processing.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('61000000-0000-4000-8000-000000000091',
  'instagram-claim-failure@example.test', now(), now(), now());

insert into cosign_private.instagram_oauth_attempts (
  state_hash, creator_user_id, created_at, expires_at, status, claimed_at, completed_at
) values
  (repeat('a', 64), '61000000-0000-4000-8000-000000000091', now(), now() + interval '5 minutes', 'pending', null, null),
  (repeat('b', 64), '61000000-0000-4000-8000-000000000091', now() - interval '20 minutes', now() - interval '10 minutes', 'pending', null, null),
  (repeat('c', 64), '61000000-0000-4000-8000-000000000091', now(), now() + interval '5 minutes', 'processing', now(), null),
  (repeat('d', 64), '61000000-0000-4000-8000-000000000091', now(), now() + interval '5 minutes', 'completed', now(), now());

select set_config('request.jwt.claim.role', 'service_role', false);
do $$
declare
  v_changed boolean;
  v_status text;
  v_failure_code text;
begin
  if not has_function_privilege(
      'service_role',
      'public.fail_instagram_oauth_claim_attempt(text)',
      'execute')
      or has_function_privilege(
        'authenticated',
        'public.fail_instagram_oauth_claim_attempt(text)',
        'execute') then
    raise exception 'claim-failure RPC grants are not service-role-only';
  end if;

  -- Keep each mutating RPC separate from its verification query. Combining
  -- them in one boolean expression lets PostgreSQL reorder the subqueries
  -- ahead of the function call, making the assertion depend on the plan.
  v_changed := public.fail_instagram_oauth_claim_attempt(repeat('a', 64));
  select attempt.status::text, attempt.failure_code
    into v_status, v_failure_code
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = repeat('a', 64);
  if not v_changed or v_status <> 'failed'
      or v_failure_code <> 'callback_claim_failed' then
    raise exception 'pending callback attempt did not retain the claim failure stage';
  end if;

  -- An expired callback can still be safely closed with a diagnostic stage.
  v_changed := public.fail_instagram_oauth_claim_attempt(repeat('b', 64));
  select attempt.status::text into v_status
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = repeat('b', 64);
  if not v_changed or v_status <> 'failed' then
    raise exception 'expired pending callback attempt was left unresolved';
  end if;

  v_changed := public.fail_instagram_oauth_claim_attempt(repeat('c', 64));
  select attempt.status::text, attempt.failure_code
    into v_status, v_failure_code
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = repeat('c', 64);
  if v_changed or v_status <> 'processing' or v_failure_code is not null then
    raise exception 'claim-failure RPC altered an in-flight callback';
  end if;

  v_changed := public.fail_instagram_oauth_claim_attempt(repeat('d', 64));
  select attempt.status::text into v_status
    from cosign_private.instagram_oauth_attempts attempt
    where attempt.state_hash = repeat('d', 64);
  if v_changed or v_status <> 'completed' then
    raise exception 'claim-failure RPC altered a completed callback';
  end if;

  begin
    perform public.fail_instagram_oauth_claim_attempt('not-a-state-hash');
    raise exception 'claim-failure RPC accepted an invalid state hash';
  exception when sqlstate '22023' then
    null;
  end;
end;
$$;

reset role;
rollback;
select 'instagram_oauth_claim_failure_state PASS' as result;

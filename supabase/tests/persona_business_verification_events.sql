-- Disposable regression for the signed Persona webhook RPC. The surrounding
-- migration test chain runs this after the Persona intake and verification
-- gate migrations; the transaction leaves no fixture or quote state behind.
begin;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_verification_workspace')::uuid;
  v_owner uuid := '00000000-0000-0000-0000-000000000006';
  v_occurred_at timestamptz := pg_catalog.clock_timestamp();
  v_attempt_id uuid;
  v_conflict_rejected boolean := false;
begin
  select attempt_id into v_attempt_id
    from public.reserve_brand_business_verification_attempt(
      v_workspace, v_owner, 'b7140000-0000-4000-8000-000000000001'
    );
  if v_attempt_id is null then raise exception 'Persona attempt fixture was not reserved'; end if;
  if not public.bind_brand_business_verification_attempt(
    v_attempt_id, v_owner, 'inq_PersonaEventRegression001', v_occurred_at - interval '1 day'
  ) then
    raise exception 'Persona attempt fixture was not bound';
  end if;
  perform pg_catalog.set_config('cosign.test.persona_event_time', v_occurred_at::text, true);

  perform public.record_persona_brand_business_verification_event(
    'evt_PersonaReview001', v_workspace, 'inq_PersonaEventRegression001',
    'under_review', v_occurred_at, pg_catalog.repeat('a', 64)
  );
  -- Exact webhook retries are idempotent.
  perform public.record_persona_brand_business_verification_event(
    'evt_PersonaReview001', v_workspace, 'inq_PersonaEventRegression001',
    'under_review', v_occurred_at, pg_catalog.repeat('a', 64)
  );
  -- A later-arriving older provider event is retained in the event log but
  -- must not replace the current review status.
  perform public.record_persona_brand_business_verification_event(
    'evt_PersonaActionOlder', v_workspace, 'inq_PersonaEventRegression001',
    'action_required', v_occurred_at - interval '1 minute', pg_catalog.repeat('b', 64)
  );
  begin
    perform public.record_persona_brand_business_verification_event(
      'evt_PersonaReview001', v_workspace, 'inq_PersonaEventRegression001',
      'verified', v_occurred_at, pg_catalog.repeat('c', 64)
    );
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_business_verification_event_conflict' then raise; end if;
    v_conflict_rejected := true;
  end;
  if not v_conflict_rejected then
    raise exception 'conflicting Persona retry reused a provider event ID';
  end if;

end;
$$;

reset role;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_verification_workspace')::uuid;
  v_event_time timestamptz := current_setting('cosign.test.persona_event_time')::timestamptz;
  v_status text;
begin
  select verification.status into v_status
    from cosign_private.brand_business_verifications verification
    where verification.workspace_id = v_workspace;
  if v_status is distinct from 'under_review' then
    raise exception 'late or conflicting Persona event changed the current status';
  end if;
  if not exists (
    select 1 from cosign_private.brand_business_verification_attempts attempt
    where attempt.workspace_id = v_workspace
      and attempt.provider_reference = 'inq_PersonaEventRegression001'
      and attempt.status = 'under_review'
      and attempt.provider_occurred_at = v_event_time
  ) then
    raise exception 'Persona attempt status or timestamp regressed';
  end if;
end;
$$;

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.brand_verification_obligation')::uuid;
  v_denied boolean := false;
begin
  begin
    perform * from public.quote_my_stripe_test_payment_intent(v_obligation);
    raise exception 'Persona under-review state prepared a payment quote';
  exception when object_not_in_prerequisite_state then
    if sqlerrm <> 'brand_business_verification_required' then raise; end if;
    v_denied := true;
  end;
  if not v_denied then
    raise exception 'under-review quote was not denied';
  end if;
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.brand_verification_workspace')::uuid;
  v_event_time timestamptz := current_setting('cosign.test.persona_event_time')::timestamptz
    + interval '1 minute';
begin
  -- Only a newer, signed-adapter event can mark this workspace verified.
  perform public.record_persona_brand_business_verification_event(
    'evt_PersonaVerified001', v_workspace, 'inq_PersonaEventRegression001',
    'verified', v_event_time, pg_catalog.repeat('d', 64)
  );
end;
$$;

reset role;
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.brand_verification_obligation')::uuid;
  v_workspace uuid := current_setting('cosign.test.brand_verification_workspace')::uuid;
  v_status text;
begin
  select status into v_status
    from public.get_my_brand_business_verification_status(v_workspace);
  if v_status is distinct from 'verified' then
    raise exception 'newer Persona verified event did not update verification state';
  end if;
  -- Provider-confirmed verified state passes this gate; downstream quote
  -- checks may still reject the synthetic obligation for unrelated reasons.
  begin
    perform * from public.quote_my_stripe_test_payment_intent(v_obligation);
  exception when others then
    if sqlerrm = 'brand_business_verification_required' then raise; end if;
  end;
end;
$$;
reset role;
rollback;

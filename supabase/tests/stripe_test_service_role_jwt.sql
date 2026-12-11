-- Included by stripe_test_checkout_status.sql after seeding an exact signed
-- obligation, unbound Test reservation, and immutable fee quote.
do $$
declare
  v_rpc text;
begin
  foreach v_rpc in array array[
    'public.bind_stripe_test_payment_intent_fee_quote(uuid,uuid,text,bigint,text,text,boolean,uuid,integer,uuid)',
    'public.apply_verified_deal_payment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text,text)',
    'public.apply_verified_stripe_test_payment_succeeded_event(uuid,text,timestamptz,bigint,text,text,text,uuid)'
  ] loop
    if not has_function_privilege('service_role', v_rpc, 'execute')
        or has_function_privilege('authenticated', v_rpc, 'execute')
        or has_function_privilege('anon', v_rpc, 'execute') then
      raise exception 'payment service RPC grants changed for %', v_rpc;
    end if;
  end loop;
  if has_function_privilege('service_role',
      'public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer)', 'execute') then
    raise exception 'service role can bypass the fee quote binder';
  end if;
end;
$$;

-- A database role alone cannot stand in for the verified request JWT.
select set_config('request.jwt.claim.role', '', true);
set local role service_role;
do $$
declare
  v_obligation uuid := current_setting('cosign.test.checkout_status_obligation')::uuid;
  v_gross bigint := current_setting('cosign.test.checkout_status_gross')::bigint;
  v_occurred_at timestamptz := current_setting('cosign.test.checkout_status_event_time')::timestamptz;
  v_quote constant uuid := '98000000-0000-0000-0000-000000000099';
  v_intent constant text := 'pi_terminal99';
  v_event constant text := 'evt_checkout99';
  v_claims text;
  v_binding record;
  v_receipt record;
begin
  foreach v_claims in array array['', '{}', '{"role":"authenticated"}'] loop
    perform set_config('request.jwt.claims', v_claims, true);
    begin
      perform public.bind_stripe_test_payment_intent_fee_quote(
        v_obligation, v_quote, v_intent, v_gross, 'USD', 'requires_payment_method',
        false, v_obligation, 1, v_quote
      );
      raise exception 'missing or ordinary JWT bound the fee quote';
    exception when insufficient_privilege then
      if sqlerrm <> 'stripe_test_payment_intent_service_role_required' then raise; end if;
    end;
    begin
      perform public.apply_verified_stripe_test_payment_succeeded_event(
        v_obligation, v_event, v_occurred_at, v_gross, 'USD', repeat('e', 64), v_intent, v_quote
      );
      raise exception 'missing or ordinary JWT applied a verified Test charge';
    exception when insufficient_privilege then
      if sqlerrm <> 'verified_payment_event_service_role_required' then raise; end if;
    end;
    begin
      perform public.apply_verified_deal_payment_provider_event(
        v_obligation, 'stripe_test', v_event, 'funds_received', v_occurred_at,
        12500, 'USD', repeat('e', 64), v_intent
      );
      raise exception 'missing or ordinary JWT applied a payment ledger event';
    exception when insufficient_privilege then
      if sqlerrm <> 'verified_payment_event_service_role_required' then raise; end if;
    end;
  end loop;

  -- These requests delegate to the older base binder and generic event
  -- reducer, so success exercises all four authorization checks.
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  select * into strict v_binding from public.bind_stripe_test_payment_intent_fee_quote(
    v_obligation, v_quote, v_intent, v_gross, 'USD', 'requires_payment_method',
    false, v_obligation, 1, v_quote
  );
  if v_binding.obligation_id is distinct from v_obligation
      or v_binding.quote_id is distinct from v_quote
      or v_binding.payment_intent_id is distinct from v_intent
      or v_binding.amount_minor is distinct from 12500::bigint
      or v_binding.brand_total_minor is distinct from v_gross then
    raise exception 'JSON service claim did not bind the exact quoted amount and intent';
  end if;
  select * into strict v_receipt from public.apply_verified_stripe_test_payment_succeeded_event(
    v_obligation, v_event, v_occurred_at, v_gross, 'USD', repeat('e', 64), v_intent, v_quote
  );
  if v_receipt.obligation_id is distinct from v_obligation
      or v_receipt.funding_status is distinct from 'received' or v_receipt.duplicate then
    raise exception 'JSON service claim did not apply the exact Test receipt';
  end if;
  perform set_config('request.jwt.claims', '', true);
end;
$$;
reset role;

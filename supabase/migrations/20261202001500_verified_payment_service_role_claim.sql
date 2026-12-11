-- Read the trusted request role through Supabase Auth. PostgREST can supply
-- the JWT claims as a JSON object without the legacy per-claim setting.
do $$
declare
  v_target regprocedure;
  v_definition text;
  v_legacy_guard constant text := $guard$coalesce(current_setting('request.jwt.claim.role', true), '') <> 'service_role'$guard$;
  v_current_guard constant text := $guard$coalesce(auth.role(), '') <> 'service_role'$guard$;
begin
  foreach v_target in array array[
    'public.bind_stripe_test_payment_intent(uuid,text,bigint,text,text,boolean,uuid,integer)'::regprocedure,
    'public.bind_stripe_test_payment_intent_fee_quote(uuid,uuid,text,bigint,text,text,boolean,uuid,integer,uuid)'::regprocedure,
    'public.apply_verified_deal_payment_provider_event(uuid,text,text,text,timestamptz,bigint,text,text,text)'::regprocedure,
    'public.apply_verified_stripe_test_payment_succeeded_event(uuid,text,timestamptz,bigint,text,text,text,uuid)'::regprocedure
  ] loop
    v_definition := pg_catalog.pg_get_functiondef(v_target);
    if length(v_definition) - length(replace(v_definition, v_legacy_guard, '')) <> length(v_legacy_guard) then
      raise exception 'Expected one legacy payment service-role guard in %', v_target;
    end if;

    -- Preserve the rest of each routine and its existing execution grants.
    execute replace(v_definition, v_legacy_guard, v_current_guard);
  end loop;
end;
$$;

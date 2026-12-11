-- Match the installment editor's minimum date to the date boundary used by
-- payment-cycle readiness and payout validation. Date-only terms are treated
-- as UTC calendar dates even when the SQL session runs in another time zone.

begin;

do $$
declare
  v_definition text;
  v_pattern text := 'if[[:space:]]+v_first_due[[:space:]]*<[[:space:]]*current_date[[:space:]]+then';
  v_replacement text := 'if v_first_due < (pg_catalog.clock_timestamp() at time zone ''UTC'')::date then';
  v_matches integer;
begin
  v_definition := pg_catalog.pg_get_functiondef(
    'public.save_brand_contract_draft_payment_plan(uuid,integer,uuid,text,jsonb,text)'::regprocedure
  );
  select pg_catalog.count(*)::integer into v_matches
  from pg_catalog.regexp_matches(v_definition, v_pattern, 'g');
  if v_matches <> 1 then
    raise exception 'brand_installment_utc_due_date_migration_definition_mismatch';
  end if;
  v_definition := pg_catalog.regexp_replace(
    v_definition, v_pattern, v_replacement, 'g'
  );
  execute v_definition;
end;
$$;

comment on function public.save_brand_contract_draft_payment_plan(
  uuid, integer, uuid, text, jsonb, text
) is
  'Saves immutable, private Brand draft terms with an exact installment allocation. Rejects first due dates earlier than the current UTC date. Sending remains blocked until the payment settlement model supports installments.';

commit;

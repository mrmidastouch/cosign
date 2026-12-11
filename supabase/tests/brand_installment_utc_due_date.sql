do $$
declare
  v_definition text := pg_catalog.pg_get_functiondef(
    'public.save_brand_contract_draft_payment_plan(uuid,integer,uuid,text,jsonb,text)'::regprocedure
  );
begin
  if pg_catalog.strpos(
      v_definition,
      'if v_first_due < (pg_catalog.clock_timestamp() at time zone ''UTC'')::date then'
    ) = 0
      or pg_catalog.strpos(v_definition, 'if v_first_due < current_date then') > 0 then
    raise exception 'brand installment due-date validation is not UTC-stable';
  end if;
end;
$$;

select 'brand_installment_utc_due_date PASS' as result;

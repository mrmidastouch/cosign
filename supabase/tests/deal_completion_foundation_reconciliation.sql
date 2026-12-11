-- Read-only verification for the forward repair migration.
do $$
begin
  if to_regclass('cosign_private.deal_completion_requests') is null
      or (select rowsecurity from pg_catalog.pg_tables
        where schemaname = 'cosign_private'
          and tablename = 'deal_completion_requests') is not true
      or has_table_privilege('authenticated',
        'cosign_private.deal_completion_requests', 'select,insert,update,delete')
      or has_table_privilege('anon',
        'cosign_private.deal_completion_requests', 'select,insert,update,delete') then
    raise exception 'completion request ledger RLS or grants are wrong';
  end if;

  if to_regprocedure('cosign_private.resolve_supported_deal_payment_terms(jsonb)') is null
      or to_regprocedure('public.mark_deal_completion(uuid,public.cosign_deal_stage,uuid)') is null
      or to_regprocedure('public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)') is null
      or has_function_privilege('anon',
        'public.mark_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.mark_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or has_function_privilege('anon',
        'public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or not has_function_privilege('authenticated',
        'public.approve_deal_completion(uuid,public.cosign_deal_stage,uuid)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.resolve_supported_deal_payment_terms(jsonb)', 'execute') then
    raise exception 'completion RPC or payment terms parser grants are wrong';
  end if;
end;
$$;

select 'deal_completion_foundation_reconciliation PASS' as result;

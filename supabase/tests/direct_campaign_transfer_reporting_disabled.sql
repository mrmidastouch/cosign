begin;

select pg_catalog.set_config(
  'request.jwt.claim.sub', '00000000-0000-0000-0000-000000009981', true
);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config(
  'request.jwt.claims',
  '{"sub":"00000000-0000-0000-0000-000000009981","role":"authenticated"}',
  true
);
set local role authenticated;

do $$
begin
  if not has_function_privilege(
      'authenticated',
      'public.record_brand_payment_submission(uuid,integer,uuid)',
      'execute'
    ) or not has_function_privilege(
      'authenticated',
      'public.record_brand_payment_submission_cancellation(uuid,integer,uuid)',
      'execute'
    ) then
    raise exception 'legacy client compatibility RPCs unexpectedly lost execute access';
  end if;

  begin
    perform public.record_brand_payment_submission(
      '00000000-0000-0000-0000-000000009982', 1,
      '00000000-0000-0000-0000-000000009983'
    );
    raise exception 'external transfer report was accepted';
  exception when sqlstate '55000' then
    if sqlerrm <> 'cosign_payment_processing_not_live' then raise; end if;
  end;

  begin
    perform public.record_brand_payment_submission_cancellation(
      '00000000-0000-0000-0000-000000009982', 1,
      '00000000-0000-0000-0000-000000009984'
    );
    raise exception 'external transfer report cancellation was accepted';
  exception when sqlstate '55000' then
    if sqlerrm <> 'cosign_payment_processing_not_live' then raise; end if;
  end;
end;
$$;

reset role;
rollback;

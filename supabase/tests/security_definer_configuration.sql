do $$
declare
  v_unsafe_functions text[];
begin
  select pg_catalog.array_agg(pg_catalog.format(
    '%I.%I(%s)', n.nspname, p.proname,
    pg_catalog.pg_get_function_identity_arguments(p.oid)
  ))
  into v_unsafe_functions
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where p.prosecdef
    and n.nspname in ('public', 'cosign_private')
    and (
      not ('search_path=""' = any(coalesce(p.proconfig, array[]::text[])))
      or exists (
        select 1
        from pg_catalog.aclexplode(coalesce(
          p.proacl, pg_catalog.acldefault('f', p.proowner)
        )) as acl(grantor, grantee, privilege_type, is_grantable)
        where acl.grantee = 0 and acl.privilege_type = 'EXECUTE'
      )
    );

  if v_unsafe_functions is not null then
    raise exception 'SECURITY DEFINER functions must set an empty search_path and must not grant EXECUTE to PUBLIC: %',
      v_unsafe_functions;
  end if;
end;
$$;

select 'security_definer_configuration PASS' as result;

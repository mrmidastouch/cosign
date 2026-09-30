-- Run after migration 20260930000556. The preceding integration tests exercise
-- the owner, selected-Brand, Creator, active-Brand, and revoked-Brand cases.
-- Confirm the forward migration retained both access paths in one policy.
do $$
declare
  v_social_policy_oid oid;
  v_social_qual text;
  v_deals_policy_oid oid;
  v_deals_qual text;
begin
  if (select count(*) from pg_catalog.pg_policy
      where polrelid = 'public.creator_social_connections'::regclass
        and polcmd = 'r'
        and polroles @> array['authenticated'::regrole::oid]) <> 1
      or exists (
        select 1 from pg_catalog.pg_policy
        where polrelid = 'public.creator_social_connections'::regclass
          and polname in (
            'creator_social_connections_owner_read',
            'creator_social_connections_selected_brand_read'
          )
      ) then
    raise exception 'social connection read policies were not consolidated';
  end if;

  select oid, pg_catalog.pg_get_expr(polqual, polrelid)
    into v_social_policy_oid, v_social_qual
    from pg_catalog.pg_policy
    where polrelid = 'public.creator_social_connections'::regclass
      and polname = 'creator_social_connections_owner_or_selected_brand_read';
  if v_social_qual is null
      or pg_catalog.strpos(v_social_qual, 'creator_user_id') = 0
      or pg_catalog.strpos(v_social_qual, 'application_account_selections') = 0
      or pg_catalog.strpos(v_social_qual, 'uid()') = 0
      or not exists (
        select 1
        from pg_catalog.pg_depend dependency
        join pg_catalog.pg_proc function on function.oid = dependency.refobjid
        join pg_catalog.pg_namespace function_schema on function_schema.oid = function.pronamespace
        where dependency.classid = 'pg_catalog.pg_policy'::regclass
          and dependency.objid = v_social_policy_oid
          and dependency.refclassid = 'pg_catalog.pg_proc'::regclass
          and function_schema.nspname = 'auth'
          and function.proname = 'uid'
          and pg_catalog.pg_get_function_identity_arguments(function.oid) = ''
      ) then
    raise exception 'combined social connection read predicate lost a branch';
  end if;

  if (select count(*) from pg_catalog.pg_policy
      where polrelid = 'public.deals'::regclass
        and polcmd = 'r'
        and polroles @> array['authenticated'::regrole::oid]) <> 1
      or exists (
        select 1 from pg_catalog.pg_policy
        where polrelid = 'public.deals'::regclass
          and polname in ('deals_creator_read', 'deals_brand_member_read')
      ) then
    raise exception 'deal read policies were not consolidated';
  end if;

  select oid, pg_catalog.pg_get_expr(polqual, polrelid)
    into v_deals_policy_oid, v_deals_qual
    from pg_catalog.pg_policy
    where polrelid = 'public.deals'::regclass
      and polname = 'deals_creator_or_brand_member_read';
  if v_deals_qual is null
      or pg_catalog.strpos(v_deals_qual, 'creator_user_id') = 0
      or pg_catalog.strpos(v_deals_qual, 'brand_memberships') = 0
      or pg_catalog.strpos(v_deals_qual, 'revoked_at') = 0
      or pg_catalog.strpos(v_deals_qual, 'uid()') = 0
      or not exists (
        select 1
        from pg_catalog.pg_depend dependency
        join pg_catalog.pg_proc function on function.oid = dependency.refobjid
        join pg_catalog.pg_namespace function_schema on function_schema.oid = function.pronamespace
        where dependency.classid = 'pg_catalog.pg_policy'::regclass
          and dependency.objid = v_deals_policy_oid
          and dependency.refclassid = 'pg_catalog.pg_proc'::regclass
          and function_schema.nspname = 'auth'
          and function.proname = 'uid'
          and pg_catalog.pg_get_function_identity_arguments(function.oid) = ''
      ) then
    raise exception 'combined deal read predicate lost a branch';
  end if;
end;
$$;

select 'merged_permissive_read_policies PASS' as result;

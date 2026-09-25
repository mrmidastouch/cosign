-- Run after brand_applicant_queue.sql in an empty disposable database.
do $$
begin
  if has_column_privilege('authenticated',
      'public.creator_social_connections', 'provider_account_id', 'select')
      or not has_column_privilege('authenticated',
        'public.creator_social_connections', 'display_handle', 'select')
      or has_column_privilege('anon',
        'public.creator_social_connections', 'display_handle', 'select') then
    raise exception 'social connection column grants expose provider identity';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if not exists (
      select 1 from public.creator_social_connections
      where display_handle = '@shop_five'
    ) or exists (
      select 1 from public.creator_social_connections
      where display_handle = '@insta_five'
    ) then
    raise exception 'Brand selected-account RLS changed';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if not exists (
      select 1 from public.creator_social_connections
      where display_handle = '@insta_five'
    ) then
    raise exception 'Creator owner connection read changed';
  end if;
end;
$$;
reset role;

select 'social_connection_column_privacy PASS' as result;

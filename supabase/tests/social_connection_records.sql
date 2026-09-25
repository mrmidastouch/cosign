-- Provider adapters will populate these records; fixtures here are test-only.
update public.creator_accounts set onboarding_state = 'complete'
  where user_id in (
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000005'
  );
update public.profiles set published_at = now()
  where owner_user_id = '00000000-0000-0000-0000-000000000005';
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('30000000-0000-0000-0000-000000000001',
   '00000000-0000-0000-0000-000000000001',
   'tiktok_shop', 'shop-one', '@shop_one', 'healthy', now()),
  ('30000000-0000-0000-0000-000000000002',
   '00000000-0000-0000-0000-000000000001',
   'instagram', 'instagram-one', '@insta_one', 'connected', now()),
  ('30000000-0000-0000-0000-000000000003',
   '00000000-0000-0000-0000-000000000001',
   'tiktok', 'tiktok-one', '@tiktok_one', 'sync_pending', now()),
  ('30000000-0000-0000-0000-000000000004',
   '00000000-0000-0000-0000-000000000001',
   'youtube', 'youtube-one', '@youtube_one', 'disconnected', now()),
  ('30000000-0000-0000-0000-000000000005',
   '00000000-0000-0000-0000-000000000005',
   'tiktok_shop', 'shop-five', '@shop_five', 'healthy', now()),
  ('30000000-0000-0000-0000-000000000006',
   '00000000-0000-0000-0000-000000000005',
   'instagram', 'instagram-five', '@insta_five', 'healthy', now());

do $$
begin
  if has_table_privilege('anon', 'public.creator_social_connections', 'select')
    or has_table_privilege('authenticated',
      'public.creator_social_connections', 'insert,update,delete')
    or not (select rowsecurity from pg_catalog.pg_tables
      where schemaname = 'public'
        and tablename = 'creator_social_connections') then
    raise exception 'social connection grants or RLS are wrong';
  end if;
  begin
    insert into public.creator_social_connections (
      creator_user_id, platform, provider_account_id, state
    ) values (
      '00000000-0000-0000-0000-000000000001',
      'tiktok', 'unverified', 'healthy'
    );
    raise exception 'unverified healthy connection accepted'
      using errcode = 'PT000';
  exception when check_violation then null;
  end;
  begin
    insert into public.creator_social_connections (
      creator_user_id, platform, provider_account_id, state,
      ownership_verified_at
    ) values (
      '00000000-0000-0000-0000-000000000005',
      'instagram', 'instagram-one', 'connected', now()
    );
    raise exception 'active provider identity connected twice'
      using errcode = 'PT000';
  exception when unique_violation then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.creator_social_connections) <> 4 then
    raise exception 'creator cannot read exactly own connections';
  end if;
  begin
    update public.creator_social_connections set state = 'healthy'
      where id = '30000000-0000-0000-0000-000000000004';
    raise exception 'creator directly changed provider state'
      using errcode = 'PT000';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000005', false);
set role authenticated;
do $$
begin
  if (select count(*) from public.creator_social_connections) <> 2 then
    raise exception 'second creator saw someone else account';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
begin
  if exists (select 1 from public.creator_social_connections) then
    raise exception 'brand saw unselected creator connections';
  end if;
end;
$$;
reset role;
select 'social_connection_records PASS' as result;

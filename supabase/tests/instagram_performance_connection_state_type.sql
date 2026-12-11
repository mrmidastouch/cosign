-- Disposable database only: exercise the public reader and its owner fence.
begin;
insert into auth.users (id, email, created_at, updated_at, confirmed_at) values
  ('61000000-0000-4000-8000-000000000101', 'instagram-metrics-a@example.test', now(), now(), now()),
  ('61000000-0000-4000-8000-000000000102', 'instagram-metrics-b@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at) values
  ('62000000-0000-4000-8000-000000000101', 'creator', 'instagram-metrics-a', 'Metrics A', '61000000-0000-4000-8000-000000000101', now()),
  ('62000000-0000-4000-8000-000000000102', 'creator', 'instagram-metrics-b', 'Metrics B', '61000000-0000-4000-8000-000000000102', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state) values
  ('61000000-0000-4000-8000-000000000101', '62000000-0000-4000-8000-000000000101', 'complete'),
  ('61000000-0000-4000-8000-000000000102', '62000000-0000-4000-8000-000000000102', 'complete');

select set_config('request.jwt.claim.sub', '61000000-0000-4000-8000-000000000101', true);
do $$ begin
  if (select count(*) from public.get_my_instagram_performance()) <> 0 then
    raise exception 'Expected an empty Instagram result';
  end if;
end $$;

insert into public.creator_social_connections (id, creator_user_id, platform, provider_account_id, display_handle, state, ownership_verified_at) values
  ('63000000-0000-4000-8000-000000000101', '61000000-0000-4000-8000-000000000101', 'instagram', 'metrics-a', 'metrics_a', 'connected', now()),
  ('63000000-0000-4000-8000-000000000102', '61000000-0000-4000-8000-000000000102', 'instagram', 'metrics-b', 'metrics_b', 'connected', now());
insert into cosign_private.instagram_performance_snapshots (connection_id, creator_user_id, follower_count, media_count, retrieved_at, verified)
values ('63000000-0000-4000-8000-000000000101', '61000000-0000-4000-8000-000000000101', 120, 3, now(), true);

set local role authenticated;
do $$ begin
  if (select count(*) from public.get_my_instagram_performance()) <> 1
    or not exists (select 1 from public.get_my_instagram_performance()
      where display_handle = 'metrics_a' and connection_state = 'connected'
        and sync_state = 'never_synced' and follower_count = 120 and media_count = 3 and verified) then
    raise exception 'Instagram result or owner scope is incorrect';
  end if;
end $$;
reset role;
do $$ begin
  if has_function_privilege('anon', 'public.get_my_instagram_performance()', 'execute')
    or not has_function_privilege('authenticated', 'public.get_my_instagram_performance()', 'execute') then
    raise exception 'Instagram reader grants changed';
  end if;
end $$;
rollback;

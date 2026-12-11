-- Disposable-only regression for binding TikTok performance OAuth to the
-- selected linked account. No provider calls or hosted database writes occur.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('69000000-0000-4000-8000-000000000001',
  'tiktok-target-binding@example.test', now(), now(), now()),
  ('69000000-0000-4000-8000-000000000002',
  'tiktok-first-performance@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('69100000-0000-4000-8000-000000000001', 'creator', 'tiktok-target-binding',
  'TikTok Target Binding', '69000000-0000-4000-8000-000000000001', now()),
  ('69100000-0000-4000-8000-000000000002', 'creator', 'tiktok-first-performance',
  'TikTok First Performance', '69000000-0000-4000-8000-000000000002', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('69000000-0000-4000-8000-000000000001',
  '69100000-0000-4000-8000-000000000001', 'complete'),
  ('69000000-0000-4000-8000-000000000002',
  '69100000-0000-4000-8000-000000000002', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_first_state constant text := pg_catalog.repeat('7', 64);
  v_first_success_state constant text := pg_catalog.repeat('8', 64);
  v_basic_a_state constant text := pg_catalog.repeat('1', 64);
  v_basic_b_state constant text := pg_catalog.repeat('2', 64);
  v_basic_c_state constant text := pg_catalog.repeat('6', 64);
  v_unbound_state constant text := pg_catalog.repeat('3', 64);
  v_mismatch_state constant text := pg_catalog.repeat('4', 64);
  v_match_state constant text := pg_catalog.repeat('5', 64);
  v_first_connection jsonb;
  v_basic_a jsonb;
  v_basic_b jsonb;
  v_basic_c jsonb;
  v_result jsonb;
  v_material jsonb;
  v_first_id uuid;
  v_connection_a uuid;
  v_connection_b uuid;
  v_connection_c uuid;
begin
  perform public.create_tiktok_performance_oauth_attempt(
    v_first_state, '69000000-0000-4000-8000-000000000002', 'ios', null);
  perform public.claim_tiktok_oauth_attempt(
    v_first_state, 'ios', '69000000-0000-4000-8000-000000000002');

  -- Both attempts start before the first account exists. Complete one, then
  -- prove the other cannot add an unbound account after that state changes.
  perform public.create_tiktok_performance_oauth_attempt(
    v_first_success_state, '69000000-0000-4000-8000-000000000002', 'ios', null);
  perform public.claim_tiktok_oauth_attempt(
    v_first_success_state, 'ios', '69000000-0000-4000-8000-000000000002');
  v_first_connection := public.store_tiktok_oauth_connection(
    v_first_success_state, 'tiktok-first-performance-account', 'First Performance Account',
    pg_catalog.repeat('F', 48), '0123456789abcdef', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']);
  v_first_id := (v_first_connection ->> 'id')::uuid;
  begin
    perform public.store_tiktok_oauth_connection(
      v_first_state, 'tiktok-late-unbound-account', 'Late Unbound Account',
      pg_catalog.repeat('G', 48), 'abcdef0123456789', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'unbound in-flight OAuth added an account after another link completed';
  exception when others then
    if sqlerrm = 'unbound in-flight OAuth added an account after another link completed'
        or sqlerrm not like '%tiktok_performance_target_required%' then
      raise;
    end if;
  end;

  perform public.create_tiktok_oauth_attempt(
    v_basic_a_state, '69000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    v_basic_a_state, 'ios', '69000000-0000-4000-8000-000000000001');
  v_basic_a := public.store_tiktok_oauth_connection(
    v_basic_a_state, 'tiktok-target-account-a', 'Target Account A',
    pg_catalog.repeat('A', 48), 'abcdefghijklmnop', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  v_connection_a := (v_basic_a ->> 'id')::uuid;

  perform public.create_tiktok_oauth_attempt(
    v_basic_b_state, '69000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    v_basic_b_state, 'ios', '69000000-0000-4000-8000-000000000001');
  v_basic_b := public.store_tiktok_oauth_connection(
    v_basic_b_state, 'tiktok-target-account-b', 'Target Account B',
    pg_catalog.repeat('B', 48), 'ponmlkjihgfedcba', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  v_connection_b := (v_basic_b ->> 'id')::uuid;

  perform public.create_tiktok_oauth_attempt(
    v_basic_c_state, '69000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    v_basic_c_state, 'ios', '69000000-0000-4000-8000-000000000001');
  v_basic_c := public.store_tiktok_oauth_connection(
    v_basic_c_state, 'tiktok-target-account-c', 'Target Account C',
    pg_catalog.repeat('C', 48), 'qrstuvwxyzabcdef', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  v_connection_c := (v_basic_c ->> 'id')::uuid;

  begin
    perform public.create_tiktok_performance_oauth_attempt(
      v_unbound_state, '69000000-0000-4000-8000-000000000001', 'ios', null);
    raise exception 'unbound performance OAuth was accepted with active linked accounts';
  exception when others then
    if sqlerrm = 'unbound performance OAuth was accepted with active linked accounts'
        or sqlerrm not like '%tiktok_performance_target_required%' then
      raise;
    end if;
  end;

  perform public.create_tiktok_performance_oauth_attempt(
    v_mismatch_state, '69000000-0000-4000-8000-000000000001', 'ios', v_connection_a);
  perform public.claim_tiktok_oauth_attempt(
    v_mismatch_state, 'ios', '69000000-0000-4000-8000-000000000001');
  begin
    perform public.store_tiktok_oauth_connection(
      v_mismatch_state, 'tiktok-target-account-b', 'Target Account B',
      pg_catalog.repeat('C', 48), 'qrstuvwxyzabcdef', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'OAuth for account A accepted provider identity B';
  exception when others then
    if sqlerrm = 'OAuth for account A accepted provider identity B'
        or sqlerrm not like '%tiktok_performance_account_mismatch%' then
      raise;
    end if;
  end;

  v_material := public.get_tiktok_disconnect_material(
    '69000000-0000-4000-8000-000000000001', v_connection_a);
  if v_material -> 'granted_scopes' <> '["user.info.basic"]'::jsonb
      or v_material ->> 'encrypted_tokens' <> pg_catalog.repeat('A', 48)
      or v_material ->> 'nonce' <> 'abcdefghijklmnop' then
    raise exception 'mismatched OAuth changed account A credentials';
  end if;
  perform public.finish_tiktok_disconnect(
    '69000000-0000-4000-8000-000000000001', v_connection_a, true);

  v_material := public.get_tiktok_disconnect_material(
    '69000000-0000-4000-8000-000000000001', v_connection_b);
  if v_material -> 'granted_scopes' <> '["user.info.basic"]'::jsonb
      or v_material ->> 'encrypted_tokens' <> pg_catalog.repeat('B', 48)
      or v_material ->> 'nonce' <> 'ponmlkjihgfedcba' then
    raise exception 'mismatched OAuth changed account B credentials';
  end if;
  perform public.finish_tiktok_disconnect(
    '69000000-0000-4000-8000-000000000001', v_connection_b, true);

  perform public.create_tiktok_performance_oauth_attempt(
    v_match_state, '69000000-0000-4000-8000-000000000001', 'ios', v_connection_c);
  perform public.claim_tiktok_oauth_attempt(
    v_match_state, 'ios', '69000000-0000-4000-8000-000000000001');
  v_result := public.store_tiktok_oauth_connection(
    v_match_state, 'tiktok-target-account-c', 'Target Account C',
    pg_catalog.repeat('E', 48), 'fedcbazyxwvutsrq', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']);
  if (v_result ->> 'id')::uuid <> v_connection_c then
    raise exception 'matching OAuth changed the selected connection ID';
  end if;

  v_material := public.get_tiktok_disconnect_material(
    '69000000-0000-4000-8000-000000000001', v_connection_c);
  if v_material -> 'granted_scopes' <> '["user.info.basic", "video.list"]'::jsonb
      or v_material ->> 'encrypted_tokens' <> pg_catalog.repeat('E', 48) then
    raise exception 'matching OAuth did not store the exact performance grant';
  end if;
  perform public.finish_tiktok_disconnect(
    '69000000-0000-4000-8000-000000000001', v_connection_c, true);

  v_material := public.get_tiktok_disconnect_material(
    '69000000-0000-4000-8000-000000000002', v_first_id);
  if v_material -> 'granted_scopes' <> '["user.info.basic", "video.list"]'::jsonb
      or v_material ->> 'encrypted_tokens' <> pg_catalog.repeat('F', 48) then
    raise exception 'first performance link did not store its exact consent';
  end if;
  perform public.finish_tiktok_disconnect(
    '69000000-0000-4000-8000-000000000002', v_first_id, true);
end;
$$;
reset role;
do $$
begin
  if exists (
    select 1 from public.creator_social_connections connection
    where connection.creator_user_id = '69000000-0000-4000-8000-000000000002'
      and connection.provider_account_id = 'tiktok-late-unbound-account'
  ) then
    raise exception 'late unbound OAuth created a second provider identity';
  end if;
end;
$$;
rollback;

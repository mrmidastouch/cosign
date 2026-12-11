begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('8c300000-0000-4000-8000-000000000001', 'youtube-reconnect@example.test', now(), now(), now()),
  ('8c300000-0000-4000-8000-000000000002', 'youtube-reconnect-outsider@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('8c400000-0000-4000-8000-000000000001', 'creator', 'youtube_reconnect', 'YouTube Reconnect',
    '8c300000-0000-4000-8000-000000000001'),
  ('8c400000-0000-4000-8000-000000000002', 'creator', 'youtube_reconnect_out', 'YouTube Reconnect Outsider',
    '8c300000-0000-4000-8000-000000000002');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('8c300000-0000-4000-8000-000000000001', '8c400000-0000-4000-8000-000000000001', 'complete'),
  ('8c300000-0000-4000-8000-000000000002', '8c400000-0000-4000-8000-000000000002', 'complete');
insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle, state,
  ownership_verified_at, disconnected_at, updated_at
)
values
  ('8c500000-0000-4000-8000-000000000001', '8c300000-0000-4000-8000-000000000001', 'youtube',
    'UCReconnect001', 'Reconnect target', 'revoked', now() - interval '2 days', now() - interval '1 day', now() - interval '1 day'),
  ('8c500000-0000-4000-8000-000000000002', '8c300000-0000-4000-8000-000000000001', 'youtube',
    'UCReconnect002', 'Active control', 'connected', now(), null, now());

do $$
declare
  v_function constant text := 'public.create_youtube_reconnect_oauth_attempt(text,uuid,text,text,uuid)';
begin
  if has_function_privilege('anon', v_function, 'execute')
    or has_function_privilege('authenticated', v_function, 'execute')
    or not has_function_privilege('service_role', v_function, 'execute') then
    raise exception 'Unexpected exact reconnect RPC grants';
  end if;
end;
$$;

select set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_owner constant uuid := '8c300000-0000-4000-8000-000000000001';
  v_target constant uuid := '8c500000-0000-4000-8000-000000000001';
  v_redirect constant text := 'https://project.supabase.co/functions/v1/youtube-connection/callback';
  v_attempt jsonb;
begin
  begin
    perform public.create_youtube_reconnect_oauth_attempt(
      repeat('b', 64), '8c300000-0000-4000-8000-000000000002', repeat('V', 43), v_redirect, v_target);
    raise exception 'Another Creator started this reconnect';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_reconnect_unavailable' then raise; end if;
  end;
  begin
    perform public.create_youtube_reconnect_oauth_attempt(
      repeat('c', 64), v_owner, repeat('V', 43), v_redirect, '8c500000-0000-4000-8000-000000000002');
    raise exception 'A healthy connection was eligible for reconnect';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_reconnect_unavailable' then raise; end if;
  end;
  perform public.create_youtube_reconnect_oauth_attempt(repeat('a', 64), v_owner, repeat('V', 43), v_redirect, v_target);
  v_attempt := public.claim_youtube_oauth_attempt(repeat('a', 64));
  if v_attempt->>'expected_channel_id' is distinct from 'UCReconnect001'
    or v_attempt->>'reconnect_connection_id' is distinct from v_target::text then
    raise exception 'Reconnect did not pin the exact saved channel';
  end if;
end;
$$;
reset role;

-- Changing the saved row after start invalidates the in-flight reconnect.
update public.creator_social_connections set display_handle = 'Updated outside this reconnect'
where id = '8c500000-0000-4000-8000-000000000001';

set local role service_role;
do $$
declare
  v_owner constant uuid := '8c300000-0000-4000-8000-000000000001';
  v_target constant uuid := '8c500000-0000-4000-8000-000000000001';
  v_redirect constant text := 'https://project.supabase.co/functions/v1/youtube-connection/callback';
  v_scopes constant text[] := array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ];
  v_receipt jsonb;
begin
  begin
    perform public.store_youtube_oauth_connection(repeat('a', 64), 'UCReconnect001', 'Stale result',
      'local-stale-oauth-bundle', '0123456789abcdef', now() + interval '1 hour', v_scopes);
    raise exception 'Stale attempt overwrote the saved connection';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_reconnect_unavailable' then raise; end if;
  end;
  perform public.create_youtube_reconnect_oauth_attempt(repeat('d', 64), v_owner, repeat('V', 43), v_redirect, v_target);
  perform public.claim_youtube_oauth_attempt(repeat('d', 64));
  begin
    perform public.store_youtube_oauth_connection(repeat('d', 64), 'UCReconnect002', 'Wrong channel',
      'local-wrong-oauth-bundle', '0123456789abcdef', now() + interval '1 hour', v_scopes);
    raise exception 'Reconnect committed the wrong channel';
  exception when insufficient_privilege then
    if sqlerrm <> 'youtube_campaign_channel_mismatch' then raise; end if;
  end;
  v_receipt := public.store_youtube_oauth_connection(repeat('d', 64), 'UCReconnect001', 'Restored target',
    'local-exact-oauth-bundle', '0123456789abcdef', now() + interval '1 hour', v_scopes);
  if v_receipt->>'id' is distinct from v_target::text or v_receipt->>'state' is distinct from 'connected' then
    raise exception 'Reconnect did not restore the exact existing row';
  end if;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.creator_social_connections where creator_user_id = '8c300000-0000-4000-8000-000000000001') <> 2
    or not exists (select from public.creator_social_connections
      where id = '8c500000-0000-4000-8000-000000000002' and display_handle = 'Active control')
    or not exists (select from cosign_private.youtube_connection_credentials
      where connection_id = '8c500000-0000-4000-8000-000000000001' and encrypted_tokens = 'local-exact-oauth-bundle')
    or exists (select from cosign_private.youtube_connection_credentials
      where connection_id = '8c500000-0000-4000-8000-000000000002') then
    raise exception 'Exact reconnect changed another channel or created a second row';
  end if;
end;
$$;

rollback;
select 'youtube_exact_account_reconnect PASS' as result;

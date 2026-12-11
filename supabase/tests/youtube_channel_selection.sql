-- Disposable-only checks for owner-bound YouTube channel choice and encrypted
-- OAuth handoff. All fixtures roll back; no provider or hosted account is used.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('8c100000-0000-4000-8000-000000000001', 'youtube-choice@example.test', now(), now(), now()),
  ('8c100000-0000-4000-8000-000000000002', 'youtube-choice-outsider@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('8c200000-0000-4000-8000-000000000001', 'creator', 'youtube_choice', 'YouTube Choice',
    '8c100000-0000-4000-8000-000000000001'),
  ('8c200000-0000-4000-8000-000000000002', 'creator', 'youtube_choice_out', 'YouTube Choice Outsider',
    '8c100000-0000-4000-8000-000000000002');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('8c100000-0000-4000-8000-000000000001', '8c200000-0000-4000-8000-000000000001', 'complete'),
  ('8c100000-0000-4000-8000-000000000002', '8c200000-0000-4000-8000-000000000002', 'complete');

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_attempt jsonb;
  v_scopes text[] := array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ]::text[];
begin
  perform public.create_youtube_oauth_attempt(
    pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000001',
    pg_catalog.repeat('V', 43),
    'https://project.supabase.co/functions/v1/youtube-connection/callback'
  );
  v_attempt := public.claim_youtube_oauth_attempt(pg_catalog.repeat('a', 64));
  if v_attempt ->> 'creator_user_id' <> '8c100000-0000-4000-8000-000000000001'
      or not public.save_youtube_oauth_channel_selection(
        pg_catalog.repeat('a', 64),
        '[{"channel_id":"UCchoice001","display_name":"Brand channel"},
          {"channel_id":"UCchoice002","display_name":"Personal channel"}]'::jsonb,
        'synthetic-encrypted-oauth-bundle', '0123456789abcdef', now() + interval '1 hour', v_scopes
      ) then
    raise exception 'channel options or encrypted server-side handoff were not saved';
  end if;

  perform public.create_youtube_oauth_attempt(
    pg_catalog.repeat('b', 64), '8c100000-0000-4000-8000-000000000001',
    pg_catalog.repeat('W', 43),
    'https://project.supabase.co/functions/v1/youtube-connection/callback'
  );
  perform public.claim_youtube_oauth_attempt(pg_catalog.repeat('b', 64));
  if not public.save_youtube_oauth_channel_selection(
    pg_catalog.repeat('b', 64),
    '[{"channel_id":"UCchoice003","display_name":"Other channel"},
      {"channel_id":"UCchoice004","display_name":"Another channel"}]'::jsonb,
    'synthetic-encrypted-oauth-bundle-two', '1123456789abcdef', now() + interval '1 hour', v_scopes
  ) then
    raise exception 'second channel-selection attempt was not saved';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '8c100000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare v_options jsonb;
begin
  v_options := public.get_youtube_oauth_channel_options(
    pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000001'
  );
  if v_options ->> 'status' <> 'ready'
      or pg_catalog.jsonb_array_length(v_options -> 'channels') <> 2
      or v_options::text like '%encrypted%'
      or v_options::text like '%refresh_token%' then
    raise exception 'owner channel list leaked OAuth material or omitted channels';
  end if;
  begin
    perform public.get_youtube_oauth_channel_options(
      pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000002'
    );
    raise exception 'another Creator read this owner’s channel options';
  exception when insufficient_privilege then
    null;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare
  v_material jsonb;
  v_saved jsonb;
  v_cancelled jsonb;
  v_scopes text[] := array[
    'https://www.googleapis.com/auth/youtube.readonly',
    'https://www.googleapis.com/auth/yt-analytics.readonly'
  ]::text[];
begin
  v_material := public.get_youtube_oauth_channel_selection_material(
    pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000001', 'UCchoice002'
  );
  if v_material ->> 'display_name' <> 'Personal channel'
      or v_material ->> 'encrypted_tokens' <> 'synthetic-encrypted-oauth-bundle'
      or public.get_youtube_oauth_channel_selection_material(
        pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000001', 'UCnot-selected'
      ) is not null then
    raise exception 'server-side selection material was not restricted to a listed channel';
  end if;
  begin
    perform public.store_youtube_oauth_connection(
      pg_catalog.repeat('a', 64), 'UCnot-selected', 'Unlisted channel',
      'synthetic-encrypted-channel-token-bundle', 'fedcba9876543210',
      now() + interval '1 hour', v_scopes
    );
    raise exception 'unlisted channel was connected';
  exception when insufficient_privilege then
    null;
  end;
  v_saved := public.store_youtube_oauth_connection(
    pg_catalog.repeat('a', 64), 'UCchoice002', 'Personal channel',
    'synthetic-encrypted-channel-token-bundle', 'fedcba9876543210',
    now() + interval '1 hour', v_scopes
  );
  if v_saved ->> 'platform' <> 'youtube'
      or v_saved ->> 'provider_account_id' <> 'UCchoice002'
      or v_saved ->> 'state' <> 'connected' then
    raise exception 'selected channel was not committed or pending credentials were retained';
  end if;

  v_cancelled := public.cancel_youtube_oauth_channel_selection(
    pg_catalog.repeat('b', 64), '8c100000-0000-4000-8000-000000000001'
  );
  if v_cancelled ->> 'ok' <> 'true'
      or v_cancelled ->> 'encrypted_tokens' <> 'synthetic-encrypted-oauth-bundle-two' then
    raise exception 'cancelling channel selection did not return revocation material and clear stored tokens';
  end if;
end;
$$;
reset role;

select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
select pg_catalog.set_config('request.jwt.claim.sub', '8c100000-0000-4000-8000-000000000001', true);
set local role authenticated;
do $$
declare v_receipt jsonb;
begin
  v_receipt := public.get_youtube_oauth_completion(
    pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000001'
  );
  if v_receipt ->> 'state' <> 'connected' or v_receipt::text like '%encrypted%'
      or v_receipt::text like '%provider_account_id%' then
    raise exception 'owner completion receipt is missing or exposes provider material';
  end if;
  begin
    perform public.get_youtube_oauth_completion(
      pg_catalog.repeat('a', 64), '8c100000-0000-4000-8000-000000000002'
    );
    raise exception 'another Creator read the completion receipt';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

select pg_catalog.set_config('cosign.test_connection_id', (
  select id::text from public.creator_social_connections
  where creator_user_id='8c100000-0000-4000-8000-000000000001'
    and platform='youtube' and provider_account_id='UCchoice002'
), true);
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
do $$
declare v_connection_id uuid; v_material jsonb;
begin
  v_connection_id := pg_catalog.current_setting('cosign.test_connection_id')::uuid;
  v_material := public.get_youtube_disconnect_material('8c100000-0000-4000-8000-000000000001', v_connection_id);
  if v_material ->> 'channel_id' <> 'UCchoice002'
      or public.get_youtube_disconnect_material('8c100000-0000-4000-8000-000000000002', v_connection_id) is not null then
    raise exception 'server-side channel identity was missing or crossed owners';
  end if;
end;
$$;
reset role;

do $$
begin
  if not exists (
    select 1 from cosign_private.youtube_oauth_attempts
    where state_hash = pg_catalog.repeat('a', 64) and status = 'completed'
      and channel_options is null and pending_encrypted_tokens is null
      and pending_nonce is null and selection_expires_at is null
  ) or not exists (
    select 1 from public.creator_social_connections connection
    join cosign_private.youtube_connection_credentials credentials
      on credentials.connection_id = connection.id
     and credentials.creator_user_id = connection.creator_user_id
    where connection.creator_user_id = '8c100000-0000-4000-8000-000000000001'
      and connection.platform = 'youtube'
      and connection.provider_account_id = 'UCchoice002'
      and credentials.channel_id = 'UCchoice002'
      and credentials.encrypted_tokens = 'synthetic-encrypted-channel-token-bundle'
  ) then
    raise exception 'selected channel was not committed or pending credentials were retained';
  end if;
  if not exists (
    select 1 from cosign_private.youtube_oauth_attempts
    where state_hash = pg_catalog.repeat('b', 64) and status = 'cancelled'
      and channel_options is null and pending_encrypted_tokens is null
      and pending_nonce is null and selection_expires_at is null
  ) then
    raise exception 'cancelling channel selection did not clear temporary OAuth credentials';
  end if;
end;
$$;

rollback;
select 'youtube_channel_selection PASS' as result;

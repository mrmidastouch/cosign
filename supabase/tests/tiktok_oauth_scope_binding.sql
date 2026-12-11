-- Disposable-only regression for binding TikTok token grants to user consent.
-- No provider calls, real credentials, or hosted database writes occur here.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values ('68000000-0000-4000-8000-000000000001',
  'tiktok-scope-binding@example.test', now(), now(), now());
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('68100000-0000-4000-8000-000000000001', 'creator', 'tiktok-scope-binding',
  'TikTok Scope Binding', '68000000-0000-4000-8000-000000000001', now());
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('68000000-0000-4000-8000-000000000001',
  '68100000-0000-4000-8000-000000000001', 'complete');

select set_config('request.jwt.claim.role', 'service_role', false);
set role service_role;
do $$
declare
  v_basic_state constant text := pg_catalog.repeat('1', 64);
  v_video_basic_state constant text := pg_catalog.repeat('6', 64);
  v_video_state constant text := pg_catalog.repeat('2', 64);
  v_basic_connection jsonb;
  v_video_basic_connection jsonb;
  v_video_connection jsonb;
  v_disconnect_material jsonb;
  v_basic_id uuid;
  v_video_id uuid;
begin
  perform public.create_tiktok_oauth_attempt(
    v_basic_state, '68000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    v_basic_state, 'ios', '68000000-0000-4000-8000-000000000001');
  begin
    perform public.store_tiktok_oauth_connection(
      v_basic_state, 'tiktok-basic-scope-binding', 'Identity-only test',
      pg_catalog.repeat('B', 48), 'abcdefghijklmnop', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'identity-only consent stored the unrequested video.list scope';
  exception when sqlstate '22023' then
    null;
  end;
  v_basic_connection := public.store_tiktok_oauth_connection(
    v_basic_state, 'tiktok-basic-scope-binding', 'Identity-only test',
    pg_catalog.repeat('C', 48), 'ponmlkjihgfedcba', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);
  v_basic_id := (v_basic_connection ->> 'id')::uuid;

  perform public.create_tiktok_oauth_attempt(
    v_video_basic_state, '68000000-0000-4000-8000-000000000001', 'ios');
  perform public.claim_tiktok_oauth_attempt(
    v_video_basic_state, 'ios', '68000000-0000-4000-8000-000000000001');
  v_video_basic_connection := public.store_tiktok_oauth_connection(
    v_video_basic_state, 'tiktok-video-scope-binding', 'Performance test',
    pg_catalog.repeat('D', 48), 'qrstuvwxyzabcdef', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic']);

  perform public.get_tiktok_disconnect_material(
    '68000000-0000-4000-8000-000000000001', v_basic_id);
  begin
    perform public.replace_tiktok_disconnect_credentials(
      '68000000-0000-4000-8000-000000000001', v_basic_id,
      pg_catalog.repeat('F', 48), '0123456789abcdef', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic', 'video.list']);
    raise exception 'identity-only token refresh added an unconsented scope';
  exception when sqlstate '22023' then
    null;
  end;

  perform public.create_tiktok_performance_oauth_attempt(
    v_video_state, '68000000-0000-4000-8000-000000000001', 'ios',
    (v_video_basic_connection ->> 'id')::uuid);
  perform public.claim_tiktok_oauth_attempt(
    v_video_state, 'ios', '68000000-0000-4000-8000-000000000001');
  begin
    perform public.store_tiktok_oauth_connection(
      v_video_state, 'tiktok-video-scope-binding', 'Performance test',
      pg_catalog.repeat('D', 48), 'qrstuvwxyzabcdef', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic']);
    raise exception 'performance consent stored a token without its requested video.list scope';
  exception when sqlstate '22023' then
    null;
  end;
  v_video_connection := public.store_tiktok_oauth_connection(
    v_video_state, 'tiktok-video-scope-binding', 'Performance test',
    pg_catalog.repeat('E', 48), 'fedcbazyxwvutsrq', now() + interval '1 day',
    now() + interval '365 days', array['user.info.basic', 'video.list']);
  v_video_id := (v_video_connection ->> 'id')::uuid;
  if v_video_id <> (v_video_basic_connection ->> 'id')::uuid then
    raise exception 'performance OAuth did not upgrade its selected connection';
  end if;

  perform public.get_tiktok_disconnect_material(
    '68000000-0000-4000-8000-000000000001', v_video_id);
  if not public.replace_tiktok_disconnect_credentials(
      '68000000-0000-4000-8000-000000000001', v_video_id,
      pg_catalog.repeat('G', 48), '1234567890abcdef', now() + interval '1 day',
      now() + interval '365 days', array['user.info.basic']) then
    raise exception 'refresh could not record a provider-revoked optional scope';
  end if;
  v_disconnect_material := public.get_tiktok_disconnect_material(
    '68000000-0000-4000-8000-000000000001', v_video_id);
  if (v_disconnect_material -> 'granted_scopes') <> '["user.info.basic"]'::jsonb then
    raise exception 'refresh did not reduce stored permissions to the provider grant';
  end if;

  perform public.finish_tiktok_disconnect(
    '68000000-0000-4000-8000-000000000001', v_basic_id, true);
  perform public.finish_tiktok_disconnect(
    '68000000-0000-4000-8000-000000000001', v_video_id, true);
end;
$$;
reset role;
rollback;

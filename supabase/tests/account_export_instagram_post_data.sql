-- Disposable-only regression for Creator-owned Instagram post export.
-- Export linked posts and provider-verified snapshots while excluding provider
-- account/content identifiers, OAuth tokens, and every other account's rows.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('68400000-0000-4000-8000-000000000001', 'instagram-export-owner@example.test', now(), now(), now()),
  ('68400000-0000-4000-8000-000000000002', 'instagram-export-other@example.test', now(), now(), now());

insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values
  ('68500000-0000-4000-8000-000000000001', 'creator', 'instagram-export-owner', 'Instagram Export Owner', '68400000-0000-4000-8000-000000000001'),
  ('68500000-0000-4000-8000-000000000002', 'brand', 'instagram-export-brand', 'Instagram Export Brand', '68400000-0000-4000-8000-000000000001'),
  ('68500000-0000-4000-8000-000000000003', 'creator', 'instagram-export-other', 'Instagram Export Other', '68400000-0000-4000-8000-000000000002');

insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values
  ('68400000-0000-4000-8000-000000000001', '68500000-0000-4000-8000-000000000001', 'complete'),
  ('68400000-0000-4000-8000-000000000002', '68500000-0000-4000-8000-000000000003', 'complete');

insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('68600000-0000-4000-8000-000000000001', '68500000-0000-4000-8000-000000000002', '68400000-0000-4000-8000-000000000001');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, state, application_intake,
  created_by_user_id, create_request_id
) values (
  '68700000-0000-4000-8000-000000000001', '68600000-0000-4000-8000-000000000001',
  'ugc', 'public', 'draft', 'closed', '68400000-0000-4000-8000-000000000001',
  '68800000-0000-4000-8000-000000000001'
);
insert into public.campaign_versions (campaign_id, version, kind, title)
values ('68700000-0000-4000-8000-000000000001', 1, 'ugc', 'Instagram export QA');
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id, creator_profile_id, state
) values (
  '68900000-0000-4000-8000-000000000001', '68700000-0000-4000-8000-000000000001',
  1, '68400000-0000-4000-8000-000000000001', '68500000-0000-4000-8000-000000000001',
  'accepted'
);
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, accepted_by_user_id
) values (
  '69000000-0000-4000-8000-000000000001', '68900000-0000-4000-8000-000000000001',
  '68700000-0000-4000-8000-000000000001', 1, '68600000-0000-4000-8000-000000000001',
  '68400000-0000-4000-8000-000000000001', '68500000-0000-4000-8000-000000000001',
  '68400000-0000-4000-8000-000000000001'
);
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, created_by_user_id
) values (
  '69000000-0000-4000-8000-000000000001', 1, 'draft_generated', '{}',
  '68400000-0000-4000-8000-000000000001'
);

insert into public.creator_social_connections (
  id, creator_user_id, platform, provider_account_id, display_handle,
  state, ownership_verified_at
) values
  ('69100000-0000-4000-8000-000000000001', '68400000-0000-4000-8000-000000000001',
   'instagram', 'must-not-export-instagram-account-id', 'qa_creator', 'connected', now()),
  ('69100000-0000-4000-8000-000000000002', '68400000-0000-4000-8000-000000000002',
   'instagram', 'must-not-export-other-account-id', 'other_creator', 'connected', now());

insert into cosign_private.instagram_campaign_media_snapshots (
  connection_id, creator_user_id, content_id, content_url, media_type,
  content_created_at, retrieved_at
) values
  ('69100000-0000-4000-8000-000000000001', '68400000-0000-4000-8000-000000000001',
   '17841400000000003', 'https://www.instagram.com/reel/OwnedMedia/',
   'VIDEO', now() - interval '2 days', now()),
  ('69100000-0000-4000-8000-000000000002', '68400000-0000-4000-8000-000000000002',
   '17841400000000004', 'https://www.instagram.com/p/OtherMedia/',
   'IMAGE', now() - interval '1 day', now());

insert into cosign_private.creator_instagram_campaign_post_links (
  deal_id, creator_user_id, connection_id, provider_content_id,
  provider_content_url, published_at
) values (
  '69000000-0000-4000-8000-000000000001', '68400000-0000-4000-8000-000000000001',
  '69100000-0000-4000-8000-000000000001', '17841400000000005',
  'https://www.instagram.com/reel/OwnedMedia/', now() - interval '2 days'
);

select pg_catalog.set_config('request.jwt.claim.sub',
  '68400000-0000-4000-8000-000000000001', true);
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;

do $$
declare
  v_export jsonb;
  v_snapshots jsonb;
  v_links jsonb;
begin
  v_export := public.export_my_account_data(
    '69200000-0000-4000-8000-000000000001');
  v_snapshots := v_export #> '{data,creator_instagram_post_snapshots}';
  v_links := v_export #> '{data,creator_campaign_linked_instagram_posts}';

  if v_export ->> 'status' <> 'ready'
      or v_export ->> 'export_version' <> '2026-11-03.v1'
      or pg_catalog.jsonb_array_length(v_snapshots) <> 1
      or pg_catalog.jsonb_array_length(v_links) <> 1
      or v_snapshots #>> '{0,content_url}' <> 'https://www.instagram.com/reel/OwnedMedia/'
      or v_links #>> '{0,deal_id}' <> '69000000-0000-4000-8000-000000000001'
      or v_links #>> '{0,content_url}' <> 'https://www.instagram.com/reel/OwnedMedia/' then
    raise exception 'Instagram export omitted or mis-scoped owner post data (version %, snapshots %, links %)',
      v_export ->> 'export_version', v_snapshots, v_links;
  end if;

  if (v_export::text like '%must-not-export-instagram-account-id%')
      or (v_export::text like '%must-not-export-other-account-id%')
      or (v_export::text like '%17841400000000003%')
      or (v_export::text like '%17841400000000004%')
      or (v_export::text like '%17841400000000005%')
      or (v_export::text like '%access_token%')
      or (v_export::text like '%encrypted_tokens%')
      or (v_export::text like '%OtherMedia%') then
    raise exception 'Instagram export leaked provider identifiers, credentials, or another Creator’s media';
  end if;
end;
$$;
reset role;

rollback;
select 'account_export_instagram_post_data PASS' as result;

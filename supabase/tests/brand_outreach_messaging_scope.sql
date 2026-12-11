begin;
set constraints all deferred;

insert into auth.users (id) values
  ('ba330000-0000-4000-8000-000000000001'),
  ('ba330000-0000-4000-8000-000000000002'),
  ('ba330000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id, published_at)
values ('ba330000-0000-4000-8000-000000000004', 'brand', 'outreach-grant-brand',
    'Disposable outreach Brand', 'ba330000-0000-4000-8000-000000000001', now()),
  ('ba330000-0000-4000-8000-000000000006', 'creator', 'outreach-grant-creator',
    'Disposable outreach Creator', 'ba330000-0000-4000-8000-000000000003', now());
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('ba330000-0000-4000-8000-000000000005', 'ba330000-0000-4000-8000-000000000004',
  'ba330000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('ba330000-0000-4000-8000-000000000005', 'ba330000-0000-4000-8000-000000000001', 'owner'),
  ('ba330000-0000-4000-8000-000000000005', 'ba330000-0000-4000-8000-000000000002', 'member');
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_message_creators, updated_by_user_id
) values ('ba330000-0000-4000-8000-000000000005', 'ba330000-0000-4000-8000-000000000002',
  true, false, 'ba330000-0000-4000-8000-000000000001');
insert into public.creator_accounts (user_id, profile_id, onboarding_state)
values ('ba330000-0000-4000-8000-000000000003', 'ba330000-0000-4000-8000-000000000006', 'complete');
insert into public.creator_profile_details (
  profile_id, experience, campaign_types, niches, creative_signature, work_example_urls
) values ('ba330000-0000-4000-8000-000000000006', 'Experienced', '{ugc}', '{beauty}',
  '{storytelling,editing,product}', '{https://example.test/work/one,https://example.test/work/two,https://example.test/work/three}');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id
)
select id, 'ba330000-0000-4000-8000-000000000005', kind::public.cosign_campaign_type,
  'public', latest_version, 'ba330000-0000-4000-8000-000000000001', id
from (values
  ('ba330000-0000-4000-8000-000000000010'::uuid, 'ugc', 2),
  ('ba330000-0000-4000-8000-000000000011', 'tiktok_shop', 1),
  ('ba330000-0000-4000-8000-000000000012', 'ugc', 1)
) as seed(id, kind, latest_version);
insert into public.campaign_versions (campaign_id, version, kind, title)
values ('ba330000-0000-4000-8000-000000000010', 1, 'ugc', 'Assigned published brief'),
  ('ba330000-0000-4000-8000-000000000010', 2, 'ugc', 'Unpublished edit'),
  ('ba330000-0000-4000-8000-000000000011', 1, 'tiktok_shop', 'Unassigned campaign'),
  ('ba330000-0000-4000-8000-000000000012', 1, 'ugc', 'Assigned draft');
insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
values ('ba330000-0000-4000-8000-000000000010', 1, 'instagram', 'new_account');
update public.campaigns set state = 'published', published_version = 1, published_at = now()
where id in ('ba330000-0000-4000-8000-000000000010', 'ba330000-0000-4000-8000-000000000011');
insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
select brand_workspace_id, 'ba330000-0000-4000-8000-000000000002', id, created_by_user_id
from public.campaigns where id in (
  'ba330000-0000-4000-8000-000000000010', 'ba330000-0000-4000-8000-000000000012'
);

select set_config('request.jwt.claim.sub', 'ba330000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba330000-0000-4000-8000-000000000005';
begin
  if exists (select 1 from public.list_brand_outreach_campaigns(v_workspace))
      or (select count(*) from public.list_brand_campaign_summaries(v_workspace)) <> 2 then
    raise exception 'view-only access must keep campaign summaries and exclude outreach choices';
  end if;
  begin
    perform public.send_campaign_outreach_offer(auth.uid(), v_workspace,
      'ba330000-0000-4000-8000-000000000010', 1, 'ba330000-0000-4000-8000-000000000006',
      'ba330000-0000-4000-8000-000000000020', 'ba330000-0000-4000-8000-000000000021',
      'Disposable invitation');
    raise exception 'view-only member was allowed to send outreach';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access set can_message_creators = true
where workspace_id = 'ba330000-0000-4000-8000-000000000005';
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba330000-0000-4000-8000-000000000005';
  v_creator constant uuid := 'ba330000-0000-4000-8000-000000000006';
  v_request constant uuid := 'ba330000-0000-4000-8000-000000000020';
  v_message constant uuid := 'ba330000-0000-4000-8000-000000000021';
  v_choice record;
begin
  select * into strict v_choice from public.list_brand_outreach_campaigns(v_workspace);
  if v_choice.title is distinct from 'Assigned published brief'
      or v_choice.published_version is distinct from 1
      or v_choice.campaign_id is distinct from 'ba330000-0000-4000-8000-000000000010'::uuid then
    raise exception 'delegated picker must return the assigned published version';
  end if;
  begin
    perform public.send_campaign_outreach_offer(auth.uid(), v_workspace,
      'ba330000-0000-4000-8000-000000000011', 1, v_creator, v_request, v_message, 'Disposable invitation');
    raise exception 'messaging grant was usable on an unassigned campaign';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
  perform set_config('cosign.test.scoped_outreach_deal', public.send_campaign_outreach_offer(auth.uid(), v_workspace,
    v_choice.campaign_id, 1, v_creator, v_request, v_message, 'Disposable invitation')::text, true);

  perform set_config('request.jwt.claim.sub', 'ba330000-0000-4000-8000-000000000001', true);
  select * into strict v_choice from public.list_brand_outreach_campaigns(v_workspace, p_limit => 1);
  if (select count(*) from public.list_brand_outreach_campaigns(v_workspace)) <> 2
      or (select count(*) from public.list_brand_outreach_campaigns(
        v_workspace, v_choice.updated_at, v_choice.campaign_id, 1
      )) <> 1 then
    raise exception 'owner must see both published campaigns in cursor order';
  end if;
  perform set_config('request.jwt.claim.sub', 'ba330000-0000-4000-8000-000000000003', true);
  begin
    perform from public.list_brand_outreach_campaigns(v_workspace);
    raise exception 'unrelated account saw the outreach picker';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

\if :{?test_outreach_receipt}
select set_config('request.jwt.claim.sub', 'ba330000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.scoped_outreach_deal')::uuid;
begin
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), 'ba330000-0000-4000-8000-000000000005',
      'ba330000-0000-4000-8000-000000000010', 1,
      'ba330000-0000-4000-8000-000000000006',
      'ba330000-0000-4000-8000-000000000020',
      'ba330000-0000-4000-8000-000000000021', 'Disposable invitation'
    ) is distinct from v_deal then
    raise exception 'assigned sender could not recover the exact outreach Deal';
  end if;
end;
$$;
reset role;
\endif

\if :{?test_outreach_receipt}
update public.brand_workspace_member_access
set can_message_creators = false,
    access_version = access_version + 1,
    updated_by_user_id = 'ba330000-0000-4000-8000-000000000001'
where workspace_id = 'ba330000-0000-4000-8000-000000000005'
  and user_id = 'ba330000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba330000-0000-4000-8000-000000000005';
begin
  if exists (select 1 from public.list_brand_outreach_campaigns(v_workspace))
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, 'ba330000-0000-4000-8000-000000000010', 1,
        'ba330000-0000-4000-8000-000000000006',
        'ba330000-0000-4000-8000-000000000020',
        'ba330000-0000-4000-8000-000000000021', 'Disposable invitation'
      ) is not null then
    raise exception 'revoked message_creators grant retained picker or receipt access';
  end if;
  begin
    perform public.send_campaign_outreach_offer(
      auth.uid(), v_workspace, 'ba330000-0000-4000-8000-000000000010', 1,
      'ba330000-0000-4000-8000-000000000006',
      'ba330000-0000-4000-8000-000000000020',
      'ba330000-0000-4000-8000-000000000021', 'Disposable invitation'
    );
    raise exception 'revoked message_creators grant allowed outreach retry';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_message_creators = true,
    access_version = access_version + 1,
    updated_by_user_id = 'ba330000-0000-4000-8000-000000000001'
where workspace_id = 'ba330000-0000-4000-8000-000000000005'
  and user_id = 'ba330000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba330000-0000-4000-8000-000000000005';
  v_deal uuid := current_setting('cosign.test.scoped_outreach_deal')::uuid;
begin
  if (select count(*) from public.list_brand_outreach_campaigns(v_workspace)) <> 1
      or public.get_my_brand_campaign_outreach_receipt(
        auth.uid(), v_workspace, 'ba330000-0000-4000-8000-000000000010', 1,
        'ba330000-0000-4000-8000-000000000006',
        'ba330000-0000-4000-8000-000000000020',
        'ba330000-0000-4000-8000-000000000021', 'Disposable invitation'
      ) is distinct from v_deal then
    raise exception 'restored message_creators grant did not restore picker and receipt access';
  end if;
end;
$$;
reset role;
\endif

delete from public.brand_workspace_campaign_assignments
where campaign_id = 'ba330000-0000-4000-8000-000000000010';
select set_config('request.jwt.claim.sub', 'ba330000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba330000-0000-4000-8000-000000000005';
begin
  if exists (select 1 from public.list_brand_outreach_campaigns(v_workspace)) then
    raise exception 'removed assignment stayed in the outreach picker';
  end if;
  begin
    perform public.send_campaign_outreach_offer(auth.uid(), v_workspace,
      'ba330000-0000-4000-8000-000000000010', 1, 'ba330000-0000-4000-8000-000000000006',
      'ba330000-0000-4000-8000-000000000020', 'ba330000-0000-4000-8000-000000000021',
      'Disposable invitation');
    raise exception 'removed assignment could still recover an outreach receipt';
  exception when insufficient_privilege then
    if sqlerrm <> 'campaign_outreach_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

\if :{?test_outreach_receipt}
set local role authenticated;
do $$
begin
  if public.get_my_brand_campaign_outreach_receipt(
      auth.uid(), 'ba330000-0000-4000-8000-000000000005',
      'ba330000-0000-4000-8000-000000000010', 1,
      'ba330000-0000-4000-8000-000000000006',
      'ba330000-0000-4000-8000-000000000020',
      'ba330000-0000-4000-8000-000000000021', 'Disposable invitation'
    ) is not null then
    raise exception 'removed campaign assignment retained the original sender receipt';
  end if;
end;
$$;
reset role;
\endif

do $$
begin
  if (select count(*) from cosign_private.campaign_outreach_requests
      where actor_user_id = 'ba330000-0000-4000-8000-000000000002'
        and deal_id = current_setting('cosign.test.scoped_outreach_deal')::uuid) <> 1
      or (select count(*) from public.deal_private_messages
        where deal_id = current_setting('cosign.test.scoped_outreach_deal')::uuid) <> 1 then
    raise exception 'scoped send must create exactly one receipt and initial message';
  end if;
  if has_function_privilege('anon',
        'public.list_brand_outreach_campaigns(uuid,timestamptz,uuid,integer)', 'execute')
      or has_function_privilege('authenticated',
        'cosign_private.send_campaign_outreach_offer(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)', 'execute')
      or has_function_privilege('anon',
        'public.send_campaign_outreach_offer(uuid,uuid,uuid,integer,uuid,uuid,uuid,text)', 'execute') then
    raise exception 'outreach function grants are too broad';
  end if;
end;
$$;

rollback;
select 'brand_outreach_messaging_scope PASS' as result;

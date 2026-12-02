begin;
set constraints all deferred;

insert into auth.users (id) values
  ('ba320000-0000-4000-8000-000000000001'),
  ('ba320000-0000-4000-8000-000000000002'),
  ('ba320000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id)
values ('ba320000-0000-4000-8000-000000000004', 'brand', 'room-list-scope',
  'Disposable room list', 'ba320000-0000-4000-8000-000000000001');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('ba320000-0000-4000-8000-000000000005', 'ba320000-0000-4000-8000-000000000004',
  'ba320000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id, user_id, role)
values ('ba320000-0000-4000-8000-000000000005', 'ba320000-0000-4000-8000-000000000001', 'owner'),
  ('ba320000-0000-4000-8000-000000000005', 'ba320000-0000-4000-8000-000000000002', 'member');
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_message_creators, updated_by_user_id
) values ('ba320000-0000-4000-8000-000000000005', 'ba320000-0000-4000-8000-000000000002',
  true, true, 'ba320000-0000-4000-8000-000000000001');

insert into public.campaigns (
  id, brand_workspace_id, kind, visibility, latest_version, created_by_user_id, create_request_id
)
select id, 'ba320000-0000-4000-8000-000000000005', 'ugc', 'invite_only', latest_version,
  'ba320000-0000-4000-8000-000000000001', id
from (values
  ('ba320000-0000-4000-8000-000000000010'::uuid, 1),
  ('ba320000-0000-4000-8000-000000000011', 2),
  ('ba320000-0000-4000-8000-000000000012', 1)
) as seed(id, latest_version);
insert into public.campaign_versions (campaign_id, version, kind, title)
values ('ba320000-0000-4000-8000-000000000010', 1, 'ugc', 'Assigned draft room'),
  ('ba320000-0000-4000-8000-000000000011', 1, 'ugc', 'Published room title'),
  ('ba320000-0000-4000-8000-000000000011', 2, 'ugc', 'Unpublished edit'),
  ('ba320000-0000-4000-8000-000000000012', 1, 'ugc', 'Unassigned room');
insert into public.campaign_ugc_details (campaign_id, version, required_platform, creator_account_setup)
values ('ba320000-0000-4000-8000-000000000011', 1, 'instagram', 'new_account');
update public.campaigns set state = 'published', published_version = 1, published_at = now()
where id = 'ba320000-0000-4000-8000-000000000011';
insert into public.brand_workspace_campaign_assignments (workspace_id, user_id, campaign_id, assigned_by_user_id)
select brand_workspace_id, 'ba320000-0000-4000-8000-000000000002', id, created_by_user_id
from public.campaigns where id in (
  'ba320000-0000-4000-8000-000000000010', 'ba320000-0000-4000-8000-000000000011'
);

select set_config('request.jwt.claim.sub', 'ba320000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba320000-0000-4000-8000-000000000005';
  v_first record;
  v_second record;
begin
  select * into strict v_first from public.list_brand_campaign_room_links(v_workspace, p_limit => 1);
  select * into strict v_second from public.list_brand_campaign_room_links(
    v_workspace, v_first.updated_at, v_first.campaign_id, 1
  );
  if v_first.title is distinct from 'Published room title'
      or v_second.title is distinct from 'Assigned draft room'
      or exists (select 1 from public.list_brand_campaign_room_links(
        v_workspace, v_second.updated_at, v_second.campaign_id, 1
      ))
      or (select count(*) from jsonb_object_keys(to_jsonb(v_first))) <> 4 then
    raise exception 'room projection, scoped pagination, or pinned title is wrong';
  end if;
  perform set_config('request.jwt.claim.sub', 'ba320000-0000-4000-8000-000000000001', true);
  if (select count(*) from public.list_brand_campaign_room_links(v_workspace)) <> 3 then
    raise exception 'owner did not receive all workspace rooms';
  end if;
  perform set_config('request.jwt.claim.sub', 'ba320000-0000-4000-8000-000000000003', true);
  begin
    perform from public.list_brand_campaign_room_links(v_workspace);
    raise exception 'unrelated account read workspace rooms';
  exception when insufficient_privilege then
    if sqlerrm <> 'brand_workspace_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

update public.brand_workspace_member_access set can_message_creators = false
where workspace_id = 'ba320000-0000-4000-8000-000000000005';
select set_config('request.jwt.claim.sub', 'ba320000-0000-4000-8000-000000000002', true);
set local role authenticated;
do $$
declare
  v_workspace constant uuid := 'ba320000-0000-4000-8000-000000000005';
begin
  if exists (select 1 from public.list_brand_campaign_room_links(v_workspace))
      or (select count(*) from public.list_brand_campaign_summaries(v_workspace)) <> 2 then
    raise exception 'messaging revocation altered campaign view or left room links';
  end if;
  if has_function_privilege('anon',
      'public.list_brand_campaign_room_links(uuid,timestamptz,uuid,integer)', 'execute') then
    raise exception 'anonymous sessions have room directory access';
  end if;
end;
$$;
reset role;

rollback;
select 'brand_campaign_room_inbox_scope PASS' as result;

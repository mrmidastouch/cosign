-- Run after 20261111000500 in the disposable campaign migration chain.
-- Verify the workspace inbox requires campaign-specific message permission.

begin;

select set_config('cosign.test.inbox_scope_workspace', workspace.id::text, true)
from public.brand_workspaces workspace
where workspace.created_by_user_id = '00000000-0000-0000-0000-000000000006'
  and exists (
    select 1 from public.deals deal
    where deal.brand_workspace_id = workspace.id
      and deal.creator_user_id = '00000000-0000-0000-0000-000000000001'
  )
order by workspace.id
limit 1;
select set_config('cosign.test.inbox_scope_campaign', campaign.id::text, true)
from public.deals deal
join public.campaigns campaign on campaign.id = deal.campaign_id
where deal.brand_workspace_id =
  current_setting('cosign.test.inbox_scope_workspace')::uuid
  and deal.creator_user_id = '00000000-0000-0000-0000-000000000001'
order by deal.id
limit 1;

do $$
begin
  if has_function_privilege('anon',
      'public.list_brand_private_inbox(uuid,timestamptz,uuid,integer)',
      'execute')
      or not has_function_privilege('authenticated',
        'public.list_brand_private_inbox(uuid,timestamptz,uuid,integer)',
        'execute') then
    raise exception 'Brand Inbox read grants are wrong';
  end if;
  if current_setting('cosign.test.inbox_scope_workspace', true) is null
      or current_setting('cosign.test.inbox_scope_campaign', true) is null then
    raise exception 'Brand Inbox assignment fixture is missing';
  end if;
end;
$$;

-- Owners retain all workspace conversations and receive explicit permission
-- evidence in the response consumed by the native client.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.inbox_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.inbox_scope_campaign')::uuid;
  v_count integer;
begin
  select count(*) into v_count
  from public.list_brand_private_inbox(v_workspace) inbox
  where inbox.campaign_id = v_campaign;
  if v_count < 1 or exists (
      select 1 from public.list_brand_private_inbox(v_workspace) inbox
      where inbox.message_creators_visible is not true
        or pg_catalog.to_jsonb(inbox) ? 'creator_user_id'
        or pg_catalog.to_jsonb(inbox) ? 'brand_workspace_id'
    ) then
    raise exception 'Brand owner inbox access or permission evidence changed';
  end if;
end;
$$;
reset role;

insert into auth.users (id)
values ('00000000-0000-0000-0000-000000000197');
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  current_setting('cosign.test.inbox_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000197', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_message_creators,
  updated_by_user_id
) values (
  current_setting('cosign.test.inbox_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000197', true, false,
  '00000000-0000-0000-0000-000000000006'
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.inbox_scope_workspace')::uuid,
  '00000000-0000-0000-0000-000000000197',
  current_setting('cosign.test.inbox_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000006'
);

select set_config('request.jwt.claim.role', 'authenticated', true);
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000197', true);
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.inbox_scope_workspace')::uuid;
begin
  if (select count(*) from public.list_brand_private_inbox(v_workspace)) <> 0 then
    raise exception 'campaign view access alone exposed private inbox previews';
  end if;
end;
$$;
reset role;

update public.brand_workspace_member_access
set can_message_creators = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.inbox_scope_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000197';
set local role authenticated;
do $$
declare
  v_workspace uuid := current_setting('cosign.test.inbox_scope_workspace')::uuid;
  v_campaign uuid := current_setting('cosign.test.inbox_scope_campaign')::uuid;
  v_expected integer;
  v_returned integer;
begin
  select count(*) into v_expected
  from public.deals deal
  where deal.brand_workspace_id = v_workspace
    and deal.campaign_id = v_campaign;
  select count(*) into v_returned
  from public.list_brand_private_inbox(v_workspace);
  if v_expected < 1 or v_returned <> v_expected or exists (
      select 1 from public.list_brand_private_inbox(v_workspace) inbox
      where inbox.campaign_id <> v_campaign
        or inbox.message_creators_visible is not true
        or pg_catalog.to_jsonb(inbox) ? 'creator_user_id'
        or pg_catalog.to_jsonb(inbox) ? 'brand_workspace_id'
    ) then
    raise exception 'assigned campaign inbox access is not properly scoped';
  end if;
end;
$$;
reset role;

delete from public.brand_workspace_campaign_assignments
where workspace_id = current_setting('cosign.test.inbox_scope_workspace')::uuid
  and user_id = '00000000-0000-0000-0000-000000000197';
set local role authenticated;
do $$
begin
  if (select count(*) from public.list_brand_private_inbox(
      current_setting('cosign.test.inbox_scope_workspace')::uuid
    )) <> 0 then
    raise exception 'unassigned campaign inbox previews remained visible';
  end if;
end;
$$;
reset role;

rollback;
select 'brand_private_inbox_assignment_scope PASS' as result;

-- Run after 20261123000200_brand_scoped_deal_deliverables.sql on the ordered
-- disposable migration database. Member, deal, and history changes roll back.
begin;

select set_config('cosign.test.deliverable_scope_deal', deal.id::text, true),
  set_config('cosign.test.deliverable_scope_workspace', deal.brand_workspace_id::text, true),
  set_config('cosign.test.deliverable_scope_campaign', deal.campaign_id::text, true)
from public.deals deal
where deal.creator_user_id = '00000000-0000-0000-0000-000000000091'
  and exists (
    select 1 from public.deal_deliverables item where item.deal_id = deal.id
  )
order by deal.id limit 1;

insert into auth.users (id) values ('c9000000-0000-4000-8000-000000000197');
insert into public.brand_memberships (workspace_id, user_id, role)
values (
  current_setting('cosign.test.deliverable_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197', 'editor'
);
insert into public.brand_workspace_member_access (
  workspace_id, user_id, can_view_campaigns, can_approve_deliverables,
  updated_by_user_id
) values (
  current_setting('cosign.test.deliverable_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197', true, false,
  '00000000-0000-0000-0000-000000000006'
);
insert into public.brand_workspace_campaign_assignments (
  workspace_id, user_id, campaign_id, assigned_by_user_id
) values (
  current_setting('cosign.test.deliverable_scope_workspace')::uuid,
  'c9000000-0000-4000-8000-000000000197',
  current_setting('cosign.test.deliverable_scope_campaign')::uuid,
  '00000000-0000-0000-0000-000000000006'
);

insert into public.deal_deliverables (
  id, deal_id, campaign_item_id, position, title, state, current_version
) values (
  'c9400000-0000-4000-8000-000000000197',
  current_setting('cosign.test.deliverable_scope_deal')::uuid,
  'c9410000-0000-4000-8000-000000000197', 50,
  'Private member-scope review item', 'submitted', 1
);
insert into public.deal_deliverable_submissions (
  deliverable_id, version, submitted_by_user_id, url, request_id
) values (
  'c9400000-0000-4000-8000-000000000197', 1,
  '00000000-0000-0000-0000-000000000091',
  'https://creator.example/scope-test', 'c9420000-0000-4000-8000-000000000197'
);

select set_config('request.jwt.claim.sub',
  'c9000000-0000-4000-8000-000000000197', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_scope_deal')::uuid;
  v_failed boolean;
begin
  v_failed := false;
  begin
    perform * from public.list_deal_deliverables(v_deal);
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'campaign-view member without review scope read submitted work';
  end if;

  v_failed := false;
  begin
    perform * from public.begin_deal_deliverable_review(
      v_deal, 'c9400000-0000-4000-8000-000000000197', 1,
      'c9430000-0000-4000-8000-000000000197'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_action_unavailable' then raise; end if;
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'campaign-view member without review scope began review';
  end if;
end;
$$;
reset role;

-- A campaign assignment and explicit review permission permit the workroom.
update public.brand_workspace_member_access
set can_approve_deliverables = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.deliverable_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_scope_deal')::uuid;
  v_count integer;
  v_state public.cosign_deliverable_state;
begin
  select count(*) into v_count from public.list_deal_deliverables(v_deal)
  where deliverable_id = 'c9400000-0000-4000-8000-000000000197';
  if v_count <> 1 then raise exception 'assigned reviewer could not read workroom'; end if;
  select state into v_state from public.begin_deal_deliverable_review(
    v_deal, 'c9400000-0000-4000-8000-000000000197', 1,
    'c9430000-0000-4000-8000-000000000197'
  );
  if v_state <> 'in_review' then raise exception 'assigned reviewer could not begin review'; end if;
end;
$$;
reset role;

-- A saved request cannot be replayed after review permission is revoked,
-- even though the workspace membership and campaign assignment remain active.
update public.brand_workspace_member_access
set can_approve_deliverables = false, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.deliverable_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_scope_deal')::uuid;
  v_failed boolean := false;
begin
  begin
    perform * from public.begin_deal_deliverable_review(
      v_deal, 'c9400000-0000-4000-8000-000000000197', 1,
      'c9430000-0000-4000-8000-000000000197'
    );
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_action_unavailable' then raise; end if;
    v_failed := true;
  end;
  if not v_failed then
    raise exception 'reviewer replayed a saved review after permission revocation';
  end if;
  begin
    perform * from public.list_deal_deliverables(v_deal);
    raise exception 'member without review permission retained submission-history access';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- A reviewer scope without the campaign assignment is also insufficient.
delete from public.brand_workspace_campaign_assignments
where workspace_id = current_setting('cosign.test.deliverable_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
update public.brand_workspace_member_access
set can_approve_deliverables = true, access_version = access_version + 1
where workspace_id = current_setting('cosign.test.deliverable_scope_workspace')::uuid
  and user_id = 'c9000000-0000-4000-8000-000000000197';
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_scope_deal')::uuid;
begin
  begin
    perform * from public.list_deal_deliverables(v_deal);
    raise exception 'unassigned reviewer read submitted work';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_unavailable' then raise; end if;
  end;
  begin
    perform * from public.request_deal_deliverable_revision(
      v_deal, 'c9400000-0000-4000-8000-000000000197', 1,
      'c9440000-0000-4000-8000-000000000197', 'Unassigned reviewer must fail'
    );
    raise exception 'unassigned reviewer requested a revision';
  exception when insufficient_privilege then
    if sqlerrm <> 'deal_deliverable_action_unavailable' then raise; end if;
  end;
end;
$$;
reset role;

-- Workspace owners retain their full review and read authority.
select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deliverable_scope_deal')::uuid;
  v_count integer;
begin
  select count(*) into v_count from public.list_deal_deliverables(v_deal)
  where deliverable_id = 'c9400000-0000-4000-8000-000000000197';
  if v_count <> 1 then raise exception 'workspace owner could not read deal deliverable'; end if;
end;
$$;
reset role;

rollback;
select 'deal_deliverable_member_scope PASS' as result;

-- Invalidate an open agreement view after a contract lifecycle transition.
-- The event carries no deal ID, agreement text, signature, or actor data;
-- clients reload only through the existing party-authorized status RPC.
-- Delivery is private to the Creator and active Brand workspace members.
-- Test: deal_contract_realtime_invalidation.sql.

create function cosign_private.broadcast_deal_contract_lifecycle_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_recipient uuid;
begin
  for v_recipient in
    select distinct party.user_id
    from (
      select deal.creator_user_id as user_id
      from public.deals deal
      where deal.id = new.deal_id
      union
      select workspace.created_by_user_id as user_id
      from public.deals deal
      join public.brand_workspaces workspace
        on workspace.id = deal.brand_workspace_id
      where deal.id = new.deal_id
      union
      select membership.user_id
      from public.deals deal
      join public.brand_memberships membership
        on membership.workspace_id = deal.brand_workspace_id
       and membership.revoked_at is null
      where deal.id = new.deal_id
    ) as party
    where party.user_id is not null
  loop
    perform realtime.send(
      '{}'::jsonb,
      'deal_contract_changed',
      'user:' || v_recipient::text || ':notifications',
      true
    );
  end loop;
  return new;
end;
$$;
revoke all on function cosign_private.broadcast_deal_contract_lifecycle_change()
  from public, anon, authenticated;

drop trigger if exists deal_contract_lifecycle_realtime_invalidation
  on cosign_private.deal_contract_lifecycle_events;
create trigger deal_contract_lifecycle_realtime_invalidation
  after insert on cosign_private.deal_contract_lifecycle_events
  for each row execute function
    cosign_private.broadcast_deal_contract_lifecycle_change();

comment on function cosign_private.broadcast_deal_contract_lifecycle_change() is
  'Emits an empty private agreement-status invalidation to the deal Creator and active Brand workspace members.';

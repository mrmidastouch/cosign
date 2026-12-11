-- The initial message was committed by the earlier private-message fixture.
begin;
do $$
declare
  v_deal public.deals%rowtype;
  v_editor constant uuid := 'a3300000-0000-4000-8000-000000000001';
  v_owner uuid;
begin
  if not has_function_privilege('authenticated','public.get_my_deal_private_send_receipt(uuid,uuid)','execute')
    or has_function_privilege('anon','public.get_my_deal_private_send_receipt(uuid,uuid)','execute')
    or has_function_privilege('service_role','public.get_my_deal_private_send_receipt(uuid,uuid)','execute') then
    raise exception 'deal send receipts must be limited to authenticated callers';
  end if;
  select deal.* into strict v_deal from public.deals deal
  join public.deal_private_messages message on message.deal_id = deal.id
  where message.id = '9a000000-0000-0000-0000-000000000001';
  select created_by_user_id into strict v_owner from public.brand_workspaces
  where id = v_deal.brand_workspace_id;
  insert into auth.users (id) values (v_editor);
  insert into public.brand_memberships (workspace_id,user_id,role)
    values (v_deal.brand_workspace_id,v_editor,'editor');
  insert into public.brand_workspace_member_access (workspace_id,user_id,can_message_creators,updated_by_user_id)
    values (v_deal.brand_workspace_id,v_editor,true,v_owner);
  insert into public.brand_workspace_campaign_assignments (workspace_id,user_id,campaign_id,assigned_by_user_id)
    values (v_deal.brand_workspace_id,v_editor,v_deal.campaign_id,v_owner);
  perform set_config('cosign.test.deal_receipt_deal',v_deal.id::text,true);
  perform set_config('cosign.test.deal_receipt_creator',v_deal.creator_user_id::text,true);
end;
$$;

select set_config('request.jwt.claim.sub','a3300000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_receipt_deal')::uuid;
  v_original constant uuid := '9a000000-0000-0000-0000-000000000001';
  v_editor_send constant uuid := 'a3300000-0000-4000-8000-000000000002';
begin
  if not exists (select 1 from public.list_deal_private_messages(v_deal) where message_id = v_original)
    or exists (select 1 from public.get_my_deal_private_send_receipt(v_deal,v_original)) then
    raise exception 'a recipient must see the conversation but cannot recover the sender receipt';
  end if;
  perform public.send_deal_private_message(v_deal,v_editor_send,'Editor receipt');
  if (select body from public.get_my_deal_private_send_receipt(v_deal,v_editor_send))
    is distinct from 'Editor receipt' then
    raise exception 'assigned Brand sender could not recover its receipt';
  end if;
end;
$$;

select set_config('request.jwt.claim.sub',current_setting('cosign.test.deal_receipt_creator'),true);
do $$
declare v_deal uuid := current_setting('cosign.test.deal_receipt_deal')::uuid;
begin
  for v_index in 1..24 loop
    perform public.send_deal_private_message(v_deal,gen_random_uuid(),'Newer deal message ' || v_index);
  end loop;
end;
$$;
reset role;
delete from public.brand_workspace_campaign_assignments
  where user_id = 'a3300000-0000-4000-8000-000000000001';
update public.deals set stage = 'read_only_archive'
  where id = current_setting('cosign.test.deal_receipt_deal')::uuid;

set local role authenticated;
do $$
declare
  v_deal uuid := current_setting('cosign.test.deal_receipt_deal')::uuid;
  v_original constant uuid := '9a000000-0000-0000-0000-000000000001';
begin
  if exists (select 1 from public.list_deal_private_messages(v_deal) where message_id = v_original)
    or (select body from public.get_my_deal_private_send_receipt(v_deal,v_original))
      is distinct from 'Hello Brand'
    or exists (select 1 from public.get_my_deal_private_send_receipt(v_deal,gen_random_uuid())) then
    raise exception 'archived deal receipt must recover the exact committed message beyond the newest page';
  end if;
  perform set_config('request.jwt.claim.sub','a3300000-0000-4000-8000-000000000001',true);
  begin
    perform * from public.get_my_deal_private_send_receipt(v_deal,'a3300000-0000-4000-8000-000000000002');
    raise exception 'unassigned Brand sender could recover a prior message';
  exception when insufficient_privilege then null;
  end;
end;
$$;
reset role;

do $$
begin
  if (select count(*) from public.audit_events where action = 'deal_private_message_sent'
    and request_id = '9a000000-0000-0000-0000-000000000001') <> 1 then
    raise exception 'receipt reads changed the original message audit count';
  end if;
end;
$$;
rollback;
select 'deal_private_send_receipt PASS' as result;

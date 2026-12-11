-- Uses the real two-party sends and notification outbox from the earlier suite.
begin;
create temporary table deal_notice_fixture on commit drop as
  select notice.id, notice.recipient_role, notice.recipient_user_id, notice.deal_id,
    notice.campaign_id, notice.source_message_id, notice.brand_workspace_id
  from public.in_app_notifications notice
  where notice.source_kind = 'private'
    and notice.source_message_id in ('9a000000-0000-0000-0000-000000000001',
                                     '9a000000-0000-0000-0000-000000000002')
    and notice.recipient_user_id in ('00000000-0000-0000-0000-000000000001',
                                     '00000000-0000-0000-0000-000000000006');
grant select on deal_notice_fixture to authenticated;

do $$
declare
  v_brand record;
  v_editor constant uuid := 'a3350000-0000-4000-8000-000000000001';
begin
  select * into strict v_brand from deal_notice_fixture where recipient_role = 'brand';
  insert into auth.users (id) values (v_editor);
  insert into public.brand_memberships (workspace_id,user_id,role)
    values (v_brand.brand_workspace_id,v_editor,'editor');
  insert into public.brand_workspace_member_access (workspace_id,user_id,can_message_creators,updated_by_user_id)
    values (v_brand.brand_workspace_id,v_editor,true,v_brand.recipient_user_id);
  insert into public.brand_workspace_campaign_assignments (workspace_id,user_id,campaign_id,assigned_by_user_id)
    values (v_brand.brand_workspace_id,v_editor,v_brand.campaign_id,v_brand.recipient_user_id);
end;
$$;

set local role authenticated;
do $$
declare v_creator record;
begin
  select * into strict v_creator from deal_notice_fixture where recipient_role = 'creator';
  perform set_config('request.jwt.claim.sub',v_creator.recipient_user_id::text,true);
  perform public.send_deal_private_message(v_creator.deal_id,
    'a3350000-0000-4000-8000-000000000002','Editor receives this exact message');
  for v_index in 1..24 loop
    perform public.send_deal_private_message(v_creator.deal_id,gen_random_uuid(),'Newer message ' || v_index);
  end loop;
end;
$$;
reset role;

insert into deal_notice_fixture
  select notice.id, notice.recipient_role, notice.recipient_user_id, notice.deal_id,
    notice.campaign_id, notice.source_message_id, notice.brand_workspace_id
  from public.in_app_notifications notice
  where notice.source_message_id = 'a3350000-0000-4000-8000-000000000002'
    and notice.recipient_user_id = 'a3350000-0000-4000-8000-000000000001';

update public.deals set stage = 'read_only_archive'
  where id in (select deal_id from deal_notice_fixture);

set local role authenticated;
do $$
declare
  v_creator record;
  v_brand record;
  v_editor record;
  v_message record;
begin
  select * into strict v_creator from deal_notice_fixture where recipient_role = 'creator';
  select * into strict v_brand from deal_notice_fixture
    where source_message_id = '9a000000-0000-0000-0000-000000000001';
  select * into strict v_editor from deal_notice_fixture
    where recipient_user_id = 'a3350000-0000-4000-8000-000000000001';
  perform set_config('request.jwt.claim.sub',v_creator.recipient_user_id::text,true);
  select * into strict v_message from public.get_my_deal_message_notice(
    v_creator.id, v_creator.deal_id, v_creator.campaign_id, v_creator.source_message_id, 'creator');
  if v_message.body is distinct from 'Brand reply'
    or v_message.message_id is distinct from v_creator.source_message_id
    or v_message.campaign_title is null
    or exists (select 1 from public.list_deal_private_messages(v_creator.deal_id)
      where message_id = v_creator.source_message_id) then
    raise exception 'Creator exact notification did not return its archived Brand message';
  end if;

  if exists (select 1 from public.get_my_deal_message_notice(
      v_creator.id, v_creator.deal_id, v_creator.campaign_id, v_brand.source_message_id, 'creator'))
    or exists (select 1 from public.get_my_deal_message_notice(
      v_creator.id, gen_random_uuid(), v_creator.campaign_id, v_creator.source_message_id, 'creator'))
    or exists (select 1 from public.get_my_deal_message_notice(
      v_creator.id, v_creator.deal_id, gen_random_uuid(), v_creator.source_message_id, 'creator'))
    or exists (select 1 from public.get_my_deal_message_notice(
      v_brand.id, v_brand.deal_id, v_brand.campaign_id, v_brand.source_message_id, 'brand',v_brand.brand_workspace_id)) then
    raise exception 'a different message, deal, campaign, or recipient opened a notice';
  end if;

  perform set_config('request.jwt.claim.sub',v_brand.recipient_user_id::text,true);
  select * into strict v_message from public.get_my_deal_message_notice(
    v_brand.id, v_brand.deal_id, v_brand.campaign_id, v_brand.source_message_id, 'brand',v_brand.brand_workspace_id);
  if v_message.body is distinct from 'Hello Brand'
    or exists (select 1 from public.get_my_deal_message_notice(
      v_brand.id, v_brand.deal_id, v_brand.campaign_id, v_brand.source_message_id, 'brand',gen_random_uuid()))
    or exists (select 1 from public.get_my_deal_message_notice(
      v_brand.id, v_brand.deal_id, v_brand.campaign_id, v_brand.source_message_id, 'creator')) then
    raise exception 'Brand notification scope accepted a different workspace or role';
  end if;

  perform set_config('request.jwt.claim.sub',v_editor.recipient_user_id::text,true);
  select * into strict v_message from public.get_my_deal_message_notice(
    v_editor.id, v_editor.deal_id, v_editor.campaign_id, v_editor.source_message_id, 'brand',v_editor.brand_workspace_id);
  if v_message.body is distinct from 'Editor receives this exact message' then
    raise exception 'an assigned Brand recipient could not read its exact notice';
  end if;
end;
$$;
reset role;

delete from public.brand_workspace_campaign_assignments
where user_id = 'a3350000-0000-4000-8000-000000000001';

set local role authenticated;
do $$
declare v_brand record;
begin
  select * into strict v_brand from deal_notice_fixture
    where recipient_user_id = 'a3350000-0000-4000-8000-000000000001';
  perform set_config('request.jwt.claim.sub',v_brand.recipient_user_id::text,true);
  if exists (select 1 from public.get_my_deal_message_notice(
    v_brand.id, v_brand.deal_id, v_brand.campaign_id, v_brand.source_message_id, 'brand',v_brand.brand_workspace_id)) then
    raise exception 'revoked Brand access could still open a previously received message';
  end if;
  if has_function_privilege('anon','public.get_my_deal_message_notice(uuid,uuid,uuid,uuid,text,uuid)','execute')
    or has_function_privilege('service_role','public.get_my_deal_message_notice(uuid,uuid,uuid,uuid,text,uuid)','execute') then
    raise exception 'the private notification reader grants access outside authenticated callers';
  end if;
end;
$$;
rollback;
select 'deal_message_notice_exact_target PASS' as result;

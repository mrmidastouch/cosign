-- Included inside the verified YouTube fixture, after provider disconnect.
set local role authenticated;
select set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000001',true);
do $$
declare
  v_deal constant uuid := '82600000-0000-4000-8000-000000000001';
  v_connection constant uuid := '82700000-0000-4000-8000-000000000001';
  v_request constant uuid := '82800000-0000-4000-8000-000000000001';
  v_receipt record;
begin
  if has_function_privilege('anon',
    'public.get_my_creator_campaign_post_link_receipt(uuid,uuid,text,uuid,text)','execute')
    or has_function_privilege('service_role',
    'public.get_my_creator_campaign_post_link_receipt(uuid,uuid,text,uuid,text)','execute') then
    raise exception 'post link receipts must only be available to signed-in recipients';
  end if;
  select * into strict v_receipt from public.get_my_creator_campaign_post_link_receipt(
    v_deal,v_connection,'QwErTy12345',v_request,'youtube');
  if v_receipt.provider_content_url is distinct from 'https://www.youtube.com/watch?v=QwErTy12345'
    or v_receipt.provider is distinct from 'youtube' or v_receipt.linked_at is null then
    raise exception 'exact saved link did not survive provider disconnect';
  end if;
  if exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    v_deal,v_connection,'qwErTy12345',v_request,'youtube'))
    or exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    v_deal,gen_random_uuid(),'QwErTy12345',v_request,'youtube'))
    or exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    v_deal,v_connection,'QwErTy12345',gen_random_uuid(),'youtube'))
    or exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    gen_random_uuid(),v_connection,'QwErTy12345',v_request,'youtube'))
    or exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    v_deal,v_connection,'QwErTy12345',v_request,'instagram')) then
    raise exception 'a substituted input recovered the original receipt';
  end if;
  perform set_config('request.jwt.claim.sub','82000000-0000-4000-8000-000000000003',true);
  if exists (select 1 from public.get_my_creator_campaign_post_link_receipt(
    v_deal,v_connection,'QwErTy12345',v_request,'youtube')) then
    raise exception 'another Creator could see the saved receipt';
  end if;
end;
$$;
reset role;
select 'creator_campaign_post_link_receipt PASS' as result;

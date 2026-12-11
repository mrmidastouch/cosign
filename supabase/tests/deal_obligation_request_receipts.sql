-- Rollback-only receipt test. A signed, approved payment_due deal already has
-- one local obligation; this verifies the direct actor/request receipt can be
-- recorded and replayed without creating provider or money side effects.
begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id) values
 ('d0000000-0000-4000-8000-000000000001'),
 ('d0000000-0000-4000-8000-000000000002'),
 ('d0000000-0000-4000-8000-000000000003');
insert into public.profiles (id, kind, handle, display_name, owner_user_id) values
 ('d0100000-0000-4000-8000-000000000001','brand','obligation_receipt_brand','Receipt Brand','d0000000-0000-4000-8000-000000000001'),
 ('d0100000-0000-4000-8000-000000000002','creator','obligation_receipt_creator','Receipt Creator','d0000000-0000-4000-8000-000000000002');
insert into public.brand_workspaces (id, profile_id, created_by_user_id)
values ('d0200000-0000-4000-8000-000000000001','d0100000-0000-4000-8000-000000000001','d0000000-0000-4000-8000-000000000001');
insert into public.brand_memberships (workspace_id,user_id,role)
values ('d0200000-0000-4000-8000-000000000001','d0000000-0000-4000-8000-000000000001','owner');
insert into public.creator_accounts (user_id,profile_id)
values ('d0000000-0000-4000-8000-000000000002','d0100000-0000-4000-8000-000000000002');
insert into public.campaigns (
 id,brand_workspace_id,kind,visibility,state,application_intake,created_by_user_id,create_request_id
) values (
 'd0300000-0000-4000-8000-000000000001','d0200000-0000-4000-8000-000000000001',
 'tiktok_shop','invite_only','draft','closed','d0000000-0000-4000-8000-000000000001',
 'd0400000-0000-4000-8000-000000000001');
insert into public.campaign_versions (campaign_id,version,kind,title,deliverable_items)
values ('d0300000-0000-4000-8000-000000000001',1,'tiktok_shop','Receipt fixture',
 '[{"id":"d0500000-0000-4000-8000-000000000001","title":"Approved QA deliverable"}]');
insert into public.campaign_shop_details (campaign_id,version)
values ('d0300000-0000-4000-8000-000000000001',1);
insert into public.campaign_applications (
 id,campaign_id,campaign_version,creator_user_id,creator_profile_id,state,pitch
) values (
 'd0600000-0000-4000-8000-000000000001','d0300000-0000-4000-8000-000000000001',1,
 'd0000000-0000-4000-8000-000000000002','d0100000-0000-4000-8000-000000000002',
 'accepted','local obligation receipt fixture');
insert into public.deals (
 id,application_id,campaign_id,campaign_version,brand_workspace_id,creator_user_id,
 creator_profile_id,stage,current_contract_version,accepted_by_user_id
) values (
 'd0700000-0000-4000-8000-000000000001','d0600000-0000-4000-8000-000000000001',
 'd0300000-0000-4000-8000-000000000001',1,'d0200000-0000-4000-8000-000000000001',
 'd0000000-0000-4000-8000-000000000002','d0100000-0000-4000-8000-000000000002',
 'in_progress',1,'d0000000-0000-4000-8000-000000000001');
insert into public.contract_versions (
 deal_id,version,state,commercial_terms,legal_template_version,created_by_user_id,sent_at,signed_at
) values (
 'd0700000-0000-4000-8000-000000000001',1,'signed',
 '{"flat_pay_minor":12300,"currency_code":"USD","commission_terms":null,"draft_terms":{"payment_schedule":"on_completion"}}',
 'obligation-receipt-test-v1','d0000000-0000-4000-8000-000000000001',now(),now());

-- Deal insertion pins one deliverable. The completion path requires it to be
-- reviewed and approved before it can create an obligation.
update public.deal_deliverables set id='d0500000-0000-4000-8000-000000000001'
where deal_id='d0700000-0000-4000-8000-000000000001'
 and campaign_item_id='d0500000-0000-4000-8000-000000000001';
insert into public.deal_deliverable_submissions (
 deliverable_id,version,submitted_by_user_id,url,request_id
) values ('d0500000-0000-4000-8000-000000000001',1,
 'd0000000-0000-4000-8000-000000000002','https://creator.example/video/approved',
 'd0800000-0000-4000-8000-000000000001');
insert into public.deal_deliverable_review_events (
 deliverable_id,submission_version,event_type,actor_user_id,request_id
) values
 ('d0500000-0000-4000-8000-000000000001',1,'review_started','d0000000-0000-4000-8000-000000000001','d0800000-0000-4000-8000-000000000002'),
 ('d0500000-0000-4000-8000-000000000001',1,'approved','d0000000-0000-4000-8000-000000000001','d0800000-0000-4000-8000-000000000003');
update public.deal_deliverables set state='approved',current_version=1,
 reviewed_version=1,review_started_at=now()
where deal_id='d0700000-0000-4000-8000-000000000001';

-- Creator and Brand complete the supported local workflow. It advances the
-- deal to payment_due and creates exactly one obligation without a direct
-- create_obligation request receipt.
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claim.role','authenticated',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
select * from public.submit_my_deal_completion_action(
 'd0700000-0000-4000-8000-000000000001','mark_complete','d0900000-0000-4000-8000-000000000001',1);
reset role;
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
select * from public.submit_my_deal_completion_action(
 'd0700000-0000-4000-8000-000000000001','approve_completion','d0900000-0000-4000-8000-000000000002',1);
reset role;
do $$
begin
 if (select stage from public.deals where id='d0700000-0000-4000-8000-000000000001') <> 'payment_due'
  or (select count(*) from public.deal_payment_obligations where deal_id='d0700000-0000-4000-8000-000000000001' and amount_minor=12300 and currency_code='USD') <> 1
  or exists (select 1 from cosign_private.deal_payment_requests where actor_user_id='d0000000-0000-4000-8000-000000000001' and request_id='d0900000-0000-4000-8000-000000000003') then
  raise exception 'signed approved payment_due fixture or missing receipt setup failed';
 end if;
end;
$$;

do $$
begin
 if has_function_privilege('anon','public.get_my_deal_obligation_receipt(uuid,integer,uuid)','execute')
  or not has_function_privilege('authenticated','public.get_my_deal_obligation_receipt(uuid,integer,uuid)','execute')
  or has_table_privilege('authenticated','cosign_private.deal_payment_requests','select') then
  raise exception 'obligation receipt grants are not least-privilege';
 end if;
end;
$$;
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare v_receipt record;
begin
 select * into v_receipt from public.get_my_deal_obligation_receipt(
  'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 if found then raise exception 'existing obligation was mistaken for a committed direct request'; end if;
end;
$$;

-- First direct request stores the receipt while reusing the existing
-- obligation. Exact replay and read return the same obligation after the
-- payment_due stage transition.
do $$
declare v_first record; v_retry record; v_receipt record;
begin
 select * into v_first from public.create_deal_payment_obligation(
  'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 select * into v_retry from public.create_deal_payment_obligation(
  'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 select * into v_receipt from public.get_my_deal_obligation_receipt(
  'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 if v_first.obligation_id is null or v_first.obligation_id <> v_retry.obligation_id
  or v_first.funding_status <> 'not_received' or v_first.submission_status <> 'not_reported'
  or v_receipt.request_id <> 'd0900000-0000-4000-8000-000000000003'
  or v_receipt.obligation_id <> v_first.obligation_id
  or v_receipt.deal_id <> 'd0700000-0000-4000-8000-000000000001'
  or v_receipt.contract_version <> 1 then
  raise exception 'direct obligation receipt/replay mismatch';
 end if;
end;
$$;

-- Reusing the actor/request key for a different version is rejected; exact
-- reads also reject wrong versions and absent request IDs.
do $$
declare v_blocked boolean:=false; v_receipt record;
begin
 begin
  perform public.create_deal_payment_obligation(
   'd0700000-0000-4000-8000-000000000001',2,'d0900000-0000-4000-8000-000000000003');
 exception when unique_violation then
  if sqlerrm <> 'deal_payment_request_conflict' then raise; end if;
  v_blocked:=true;
 end;
 if not v_blocked then raise exception 'request key accepted another version'; end if;
 select * into v_receipt from public.get_my_deal_obligation_receipt(
  'd0700000-0000-4000-8000-000000000001',2,'d0900000-0000-4000-8000-000000000003');
 if found then raise exception 'receipt lookup returned wrong version'; end if;
 select * into v_receipt from public.get_my_deal_obligation_receipt(
  'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000099');
 if found then raise exception 'receipt lookup returned nonexistent request'; end if;
end;
$$;
reset role;

-- Creator and unrelated actor cannot read the Brand's exact receipt.
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000002',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000002","role":"authenticated"}',true);
set local role authenticated;
do $$
declare v_denied boolean:=false;
begin
 begin
  perform * from public.get_my_deal_obligation_receipt(
   'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 exception when insufficient_privilege then
  if sqlerrm <> 'deal_payment_brand_unavailable' then raise; end if;
  v_denied:=true;
 end;
 if not v_denied then raise exception 'Creator read Brand receipt'; end if;
end;
$$;
reset role;
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000003',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000003","role":"authenticated"}',true);
set local role authenticated;
do $$
declare v_denied boolean:=false;
begin
 begin
  perform * from public.get_my_deal_obligation_receipt(
   'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 exception when insufficient_privilege then
  if sqlerrm <> 'deal_payment_brand_unavailable' then raise; end if;
  v_denied:=true;
 end;
 if not v_denied then raise exception 'unrelated actor read Brand receipt'; end if;
end;
$$;
reset role;

-- Removing the owner membership revokes receipt access without deleting the
-- durable actor/request row or creating a second obligation/event.
delete from public.brand_memberships where workspace_id='d0200000-0000-4000-8000-000000000001'
 and user_id='d0000000-0000-4000-8000-000000000001';
select set_config('request.jwt.claim.sub','d0000000-0000-4000-8000-000000000001',true);
select set_config('request.jwt.claims','{"sub":"d0000000-0000-4000-8000-000000000001","role":"authenticated"}',true);
set local role authenticated;
do $$
declare v_denied boolean:=false;
begin
 begin
  perform * from public.get_my_deal_obligation_receipt(
   'd0700000-0000-4000-8000-000000000001',1,'d0900000-0000-4000-8000-000000000003');
 exception when insufficient_privilege then
  if sqlerrm <> 'deal_payment_brand_unavailable' then raise; end if;
  v_denied:=true;
 end;
 if not v_denied then raise exception 'revoked Brand membership retained receipt access'; end if;
end;
$$;
reset role;
do $$
begin
 if (select count(*) from public.deal_payment_obligations where deal_id='d0700000-0000-4000-8000-000000000001') <> 1
  or (select count(*) from cosign_private.deal_payment_requests where actor_user_id='d0000000-0000-4000-8000-000000000001' and request_id='d0900000-0000-4000-8000-000000000003' and operation='create_obligation') <> 1
  or (select count(*) from cosign_private.deal_payment_events event join public.deal_payment_obligations obligation on obligation.id=event.obligation_id where obligation.deal_id='d0700000-0000-4000-8000-000000000001' and event.event_type='obligation_created') <> 1
  or exists (select 1 from cosign_private.deal_payment_events event join public.deal_payment_obligations obligation on obligation.id=event.obligation_id where obligation.deal_id='d0700000-0000-4000-8000-000000000001' and (event.provider_code is not null or event.event_type in ('funds_received','funds_cleared','funding_returned_to_brand')))
  or exists (select 1 from cosign_private.creator_wallet_ledger_entries where deal_id='d0700000-0000-4000-8000-000000000001') then
  raise exception 'receipt retry duplicated obligation or caused provider/money side effects';
 end if;
end;
$$;
rollback;
select 'deal_obligation_request_receipts PASS' as result;

-- Run after 20261023000900 in a disposable database. Exercise the Brand
-- approval transition and Creator-owned notice without contacting providers.
begin;
set constraints deals_current_contract_version_fk deferred;

insert into auth.users (id) values
  ('be000000-0000-4000-8000-000000000001');
insert into public.profiles (
  id, kind, handle, display_name, owner_user_id, published_at
) values (
  'be100000-0000-4000-8000-000000000001', 'creator',
  'approved_completion_notice_creator', 'Approved Completion Notice Creator',
  'be000000-0000-4000-8000-000000000001', now()
);
insert into public.creator_accounts (user_id, profile_id) values (
  'be000000-0000-4000-8000-000000000001',
  'be100000-0000-4000-8000-000000000001'
);
insert into public.campaign_applications (
  id, campaign_id, campaign_version, creator_user_id,
  creator_profile_id, state
)
select 'be200000-0000-4000-8000-000000000001', campaign.id, 1,
  'be000000-0000-4000-8000-000000000001',
  'be100000-0000-4000-8000-000000000001', 'accepted'
from public.campaigns campaign
where campaign.create_request_id = 'a0000000-0000-0000-0000-000000000001';
insert into public.deals (
  id, application_id, campaign_id, campaign_version, brand_workspace_id,
  creator_user_id, creator_profile_id, stage, current_contract_version,
  accepted_by_user_id
)
select 'be300000-0000-4000-8000-000000000001', application.id,
  application.campaign_id, application.campaign_version,
  campaign.brand_workspace_id, application.creator_user_id,
  application.creator_profile_id, 'in_progress', 1,
  '00000000-0000-0000-0000-000000000006'
from public.campaign_applications application
join public.campaigns campaign on campaign.id = application.campaign_id
where application.id = 'be200000-0000-4000-8000-000000000001';
insert into public.contract_versions (
  deal_id, version, state, commercial_terms, legal_template_version,
  created_by_user_id, sent_at, signed_at
) values (
  'be300000-0000-4000-8000-000000000001', 1, 'signed',
  pg_catalog.jsonb_build_object(
    'flat_pay_minor', 12500, 'currency_code', 'USD',
    'commission_terms', null,
    'draft_terms', pg_catalog.jsonb_build_object('payment_schedule', 'invoice')
  ), 'local-approved-completion-notification-fixture-v1',
  '00000000-0000-0000-0000-000000000006', now(), now()
);

select set_config('request.jwt.claim.sub',
  'be000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_result record;
begin
  select * into v_result from public.mark_deal_completion(
    'be300000-0000-4000-8000-000000000001', 'in_progress',
    'be400000-0000-4000-8000-000000000001'
  );
  if v_result.resulting_stage <> 'creator_marked_complete'
      or exists (select 1 from public.list_my_in_app_notifications_for_role('creator')
        where event_type = 'completion_approved') then
    raise exception 'Creator submission incorrectly implied Brand approval';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000006', false);
set role authenticated;
do $$
declare
  v_first record;
  v_retry record;
  v_deal uuid := 'be300000-0000-4000-8000-000000000001';
  v_request uuid := 'be400000-0000-4000-8000-000000000002';
begin
  select * into v_first from public.approve_deal_completion(
    v_deal, 'creator_marked_complete', v_request
  );
  select * into v_retry from public.approve_deal_completion(
    v_deal, 'creator_marked_complete', v_request
  );
  if v_first.resulting_stage <> 'approved'
      or v_first.payment_blocker <> 'unsupported_contract_payment_terms'
      or v_retry.resulting_stage <> v_first.resulting_stage then
    raise exception 'Approval transition or idempotent retry failed';
  end if;
  if exists (select 1 from public.list_my_in_app_notifications_for_role('brand')
      where event_type = 'completion_approved') then
    raise exception 'Brand received the Creator approval notice';
  end if;
end;
$$;
reset role;

select set_config('request.jwt.claim.sub',
  'be000000-0000-4000-8000-000000000001', false);
set role authenticated;
do $$
declare v_notice record;
begin
  select * into v_notice from public.list_my_in_app_notifications_for_role('creator')
    where event_type = 'completion_approved'
      and source_message_id = 'be400000-0000-4000-8000-000000000002';
  if v_notice.notification_id is null
      or v_notice.campaign_id is null
      or v_notice.deal_id <> 'be300000-0000-4000-8000-000000000001'
      or v_notice.target_path <> '/deals/be300000-0000-4000-8000-000000000001/messages'
      or (select count(*) from public.list_my_in_app_notifications_for_role('creator')
        where event_type = 'completion_approved'
          and source_message_id = 'be400000-0000-4000-8000-000000000002') <> 1
      or public.mark_my_in_app_notification_read(v_notice.notification_id) is null then
    raise exception 'Creator approval notice is missing, duplicated, or misrouted';
  end if;
end;
$$;
reset role;

do $$
begin
  if exists (
    select 1 from public.in_app_notifications notification
    where notification.source_kind = 'completion'
      and notification.source_message_id = 'be400000-0000-4000-8000-000000000002'
      and (notification.push_state <> 'not_configured'
        or notification.email_state <> 'not_configured')
  ) then
    raise exception 'Unconfigured delivery was reported as sent';
  end if;
end;
$$;
rollback;
select 'creator_completion_approved_notification PASS' as result;

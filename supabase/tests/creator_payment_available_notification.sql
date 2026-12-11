-- Disposable-only in-app notice test. These synthetic ledger entries are
-- rolled back; no real payment, email, push, or payout is performed.
begin;

insert into auth.users (id, email, created_at, updated_at, confirmed_at)
values
  ('98400000-0000-4000-8000-000000000001', 'payment-notice-owner@example.test', now(), now(), now()),
  ('98400000-0000-4000-8000-000000000002', 'payment-notice-other@example.test', now(), now(), now());

insert into cosign_private.creator_wallet_ledger_entries (
  id, owner_user_id, currency_code, amount_minor, entry_type, source_key
) values (
  '98500000-0000-4000-8000-000000000001',
  '98400000-0000-4000-8000-000000000001', 'USD', 12500,
  'creator_payment', 'creator-payment-notice-fixture'
);

do $$
declare
  v_notification public.in_app_notifications%rowtype;
  v_other_notification uuid;
begin
  select notification.* into v_notification
  from public.in_app_notifications notification
  where notification.source_kind = 'wallet_payment_available'
    and notification.source_message_id = '98500000-0000-4000-8000-000000000001'
    and notification.recipient_user_id = '98400000-0000-4000-8000-000000000001';

  if v_notification.id is null
      or v_notification.event_type <> 'payment_available'
      or v_notification.recipient_role <> 'creator'
      or v_notification.campaign_id is not null
      or v_notification.deal_id is not null
      or v_notification.brand_workspace_id is not null
      or v_notification.target_path <> '/app/creator/office/wallet'
      or v_notification.email_state <> 'not_configured'
      or v_notification.push_state <> 'not_configured' then
    raise exception 'verified wallet credit did not produce the expected in-app-only notice';
  end if;
  if not cosign_private.can_read_in_app_notification(
      v_notification.id, '98400000-0000-4000-8000-000000000001'
    )
      or cosign_private.can_read_in_app_notification(
        v_notification.id, '98400000-0000-4000-8000-000000000002'
      ) then
    raise exception 'payment notice read access is not bound to its wallet owner';
  end if;
  if exists (
      select 1 from cosign_private.notification_delivery_outbox job
      where job.notification_id = v_notification.id
    ) then
    raise exception 'payment-available event must not queue email or push before acceptance';
  end if;

  -- Same source key is idempotent and cannot create a second balance notice.
  insert into cosign_private.creator_wallet_ledger_entries (
    owner_user_id, currency_code, amount_minor, entry_type, source_key
  ) values (
    '98400000-0000-4000-8000-000000000001', 'USD', 12500,
    'creator_payment', 'creator-payment-notice-fixture'
  ) on conflict (source_key) do nothing;
  if (select count(*) from public.in_app_notifications notification
      where notification.source_kind = 'wallet_payment_available'
        and notification.source_message_id = '98500000-0000-4000-8000-000000000001'
        and notification.recipient_user_id = '98400000-0000-4000-8000-000000000001') <> 1 then
    raise exception 'retry duplicated the payment-available notice';
  end if;

  -- A forged row cannot be read without the matching wallet ledger credit.
  insert into public.in_app_notifications (
    recipient_user_id, recipient_role, event_type, source_kind,
    source_message_id, campaign_id, deal_id, brand_workspace_id,
    target_path, created_at
  ) values (
    '98400000-0000-4000-8000-000000000002', 'creator', 'payment_available',
    'wallet_payment_available', '98500000-0000-4000-8000-000000000099',
    null, null, null, '/app/creator/office/wallet', now()
  ) returning id into v_other_notification;
  if cosign_private.can_read_in_app_notification(
      v_other_notification, '98400000-0000-4000-8000-000000000002'
    ) then
    raise exception 'forged wallet alert passed read authorization';
  end if;
end;
$$;

\if :{?web_notice_checks}
insert into cosign_private.creator_wallet_ledger_entries (
  id, owner_user_id, currency_code, amount_minor, entry_type, source_key, created_at
) values (
  '98500000-0000-4000-8000-000000000002', '98400000-0000-4000-8000-000000000001',
  'EUR', 7200, 'creator_payment', 'creator-payment-notice-distinct-fixture', now() - interval '1 hour'
);
insert into cosign_private.creator_wallet_withdrawal_quotes (
  quote_id, wallet_id, owner_user_id, currency_code, amount_minor, cosign_fee_minor, stripe_fee_minor,
  payout_amount_minor, wallet_revision, minimum_amount_minor, fee_schedule_reference, expires_at
)
select '98600000-0000-4000-8000-000000000001', account.wallet_id, account.owner_user_id,
  'USD', 9000, 5, 45, 8950, account.revision, 1500, 'wallet-notice-fixture', now() + interval '1 hour'
from cosign_private.creator_wallet_accounts account
where account.owner_user_id = '98400000-0000-4000-8000-000000000001' and account.currency_code = 'USD';
insert into cosign_private.creator_wallet_withdrawal_requests (
  withdrawal_id, request_id, quote_id, wallet_id, owner_user_id, currency_code, amount_minor,
  cosign_fee_minor, stripe_fee_minor, payout_amount_minor, fee_schedule_reference,
  payout_state, payout_attempt, stripe_transfer_id, stripe_payout_id
)
select '98700000-0000-4000-8000-000000000001', gen_random_uuid(), quote.quote_id, quote.wallet_id,
  quote.owner_user_id, quote.currency_code, quote.amount_minor, quote.cosign_fee_minor, quote.stripe_fee_minor,
  quote.payout_amount_minor, quote.fee_schedule_reference, 'pending', 1, 'tr_WalletNoticeFixture', 'po_WalletNoticeFirst'
from cosign_private.creator_wallet_withdrawal_quotes quote
where quote.quote_id = '98600000-0000-4000-8000-000000000001';
-- Exercise the existing payout transition guard and in-app trigger with local facts only.
update cosign_private.creator_wallet_withdrawal_requests
set payout_state = 'failed', provider_error_code = 'provider_unavailable'
where withdrawal_id = '98700000-0000-4000-8000-000000000001';

select id as wallet_notice_id from public.in_app_notifications
  where event_type = 'payment_available' and source_message_id = '98500000-0000-4000-8000-000000000001'
    and recipient_user_id = '98400000-0000-4000-8000-000000000001' \gset
select id as other_credit_notice_id from public.in_app_notifications
  where event_type = 'payment_available' and source_message_id = '98500000-0000-4000-8000-000000000002'
    and recipient_user_id = '98400000-0000-4000-8000-000000000001' \gset
select id as failed_payout_notice_id, created_at as failed_payout_notice_time from public.in_app_notifications
  where event_type = 'creator_payout_failed' and source_message_id = '98700000-0000-4000-8000-000000000001'
    and recipient_user_id = '98400000-0000-4000-8000-000000000001' \gset
select set_config('cosign.test.web_wallet_notice', :'wallet_notice_id', true);
select set_config('cosign.test.web_wallet_other_credit_notice', :'other_credit_notice_id', true);
select set_config('cosign.test.web_wallet_failed_payout_notice', :'failed_payout_notice_id', true);
select set_config('cosign.test.web_wallet_failed_payout_time', :'failed_payout_notice_time', true);

-- Valid source IDs still belong exclusively to their wallet owner.
insert into public.in_app_notifications (
  id, recipient_user_id, recipient_role, event_type, source_kind, source_message_id, target_path, created_at
)
select seed.id, '98400000-0000-4000-8000-000000000002', 'creator', notice.event_type,
  notice.source_kind, notice.source_message_id, notice.target_path, notice.created_at
from (values
  ('98800000-0000-4000-8000-000000000001'::uuid, :'wallet_notice_id'::uuid),
  ('98800000-0000-4000-8000-000000000002'::uuid, :'failed_payout_notice_id'::uuid)
) seed(id,notice_id)
join public.in_app_notifications notice on notice.id = seed.notice_id;
do $$
begin
  begin
    insert into public.in_app_notifications (
      recipient_user_id, recipient_role, event_type, source_kind, source_message_id, target_path, created_at
    ) values (
      '98400000-0000-4000-8000-000000000002', 'brand', 'creator_payout_paid', 'wallet_paid',
      '98700000-0000-4000-8000-000000000001', '/app/creator/office/wallet', now()
    );
    raise exception 'the notification schema allowed a Creator wallet event in the Brand role';
  exception when check_violation then null;
  end;
end;
$$;

select set_config('request.jwt.claim.sub','98400000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare
  v_notice uuid := current_setting('cosign.test.web_wallet_notice')::uuid;
  v_other_credit uuid := current_setting('cosign.test.web_wallet_other_credit_notice')::uuid;
  v_failed uuid := current_setting('cosign.test.web_wallet_failed_payout_notice')::uuid;
begin
  if has_function_privilege('anon','public.get_my_creator_wallet_notice_record(uuid)','execute') then
    raise exception 'anonymous callers can invoke the Creator wallet notice lookup';
  end if;
  if (select count(*) from public.get_my_creator_wallet_notice_record(v_notice)) <> 1
    or not exists (select 1 from public.get_my_creator_wallet_notice_record(v_notice)
      where event_type = 'payment_available' and amount_minor = 12500 and currency_code = 'USD'
        and occurred_at = now() and payout_state is null and deal_id is null)
    or (select count(*) from public.get_my_creator_wallet_notice_record(v_other_credit)) <> 1
    or not exists (select 1 from public.get_my_creator_wallet_notice_record(v_other_credit)
      where event_type = 'payment_available' and amount_minor = 7200 and currency_code = 'EUR'
        and occurred_at = now() - interval '1 hour' and payout_state is null and deal_id is null) then
    raise exception 'the two payment notices did not each resolve their exact owned credit';
  end if;
  if not exists (select 1 from public.get_my_creator_wallet_notice_record(v_failed)
      where event_type = 'creator_payout_failed' and amount_minor = 8950 and currency_code = 'USD'
        and payout_state = 'failed' and deal_id is null) then
    raise exception 'the failed payout notice did not resolve its initial payout state and net amount';
  end if;
  perform set_config('request.jwt.claim.sub','98400000-0000-4000-8000-000000000002',true);
  if exists (select 1 from public.get_my_creator_wallet_notice_record(v_notice))
    or exists (select 1 from public.get_my_creator_wallet_notice_record(v_other_credit))
    or exists (select 1 from public.get_my_creator_wallet_notice_record(v_failed))
    or exists (select 1 from public.get_my_creator_wallet_notice_record('98800000-0000-4000-8000-000000000001'))
    or exists (select 1 from public.get_my_creator_wallet_notice_record('98800000-0000-4000-8000-000000000002')) then
    raise exception 'a credit or payout notice authorized another wallet recipient';
  end if;
end;
$$;
reset role;

update cosign_private.creator_wallet_withdrawal_requests
set payout_state = 'processing', payout_attempt = 2, stripe_payout_id = null, provider_error_code = null
where withdrawal_id = '98700000-0000-4000-8000-000000000001';
update cosign_private.creator_wallet_withdrawal_requests
set payout_state = 'pending', stripe_payout_id = 'po_WalletNoticeRetry'
where withdrawal_id = '98700000-0000-4000-8000-000000000001';
update cosign_private.creator_wallet_withdrawal_requests
set status = 'paid', payout_state = 'paid', paid_at = clock_timestamp()
where withdrawal_id = '98700000-0000-4000-8000-000000000001';
select id as paid_payout_notice_id from public.in_app_notifications
  where event_type = 'creator_payout_paid' and source_message_id = '98700000-0000-4000-8000-000000000001'
    and recipient_user_id = '98400000-0000-4000-8000-000000000001' \gset
select set_config('cosign.test.web_wallet_paid_payout_notice', :'paid_payout_notice_id', true);
select set_config('request.jwt.claim.sub','98400000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare
  v_failed uuid := current_setting('cosign.test.web_wallet_failed_payout_notice')::uuid;
  v_paid uuid := current_setting('cosign.test.web_wallet_paid_payout_notice')::uuid;
  v_failed_at timestamptz := current_setting('cosign.test.web_wallet_failed_payout_time')::timestamptz;
begin
  if not exists (select 1 from public.get_my_creator_wallet_notice_record(v_failed)
      where event_type = 'creator_payout_failed' and amount_minor = 8950 and currency_code = 'USD'
        and payout_state = 'paid' and occurred_at = v_failed_at and deal_id is null)
    or not exists (select 1 from public.get_my_creator_wallet_notice_record(v_paid)
      where event_type = 'creator_payout_paid' and amount_minor = 8950 and currency_code = 'USD'
        and payout_state = 'paid' and occurred_at > v_failed_at and deal_id is null) then
    raise exception 'payout notices did not preserve the original events while showing the current payout state';
  end if;
end;
$$;
reset role;

-- Model the final erasure steps. The private records survive without owner IDs.
delete from public.in_app_notifications where recipient_user_id = '98400000-0000-4000-8000-000000000001';
delete from auth.users where id = '98400000-0000-4000-8000-000000000001';
do $$
begin
  if (select count(*) from cosign_private.creator_wallet_ledger_entries where owner_user_id is null
      and id in ('98500000-0000-4000-8000-000000000001','98500000-0000-4000-8000-000000000002')) <> 2
    or not exists (select 1 from cosign_private.creator_wallet_withdrawal_requests
      where withdrawal_id = '98700000-0000-4000-8000-000000000001' and owner_user_id is null and payout_state = 'paid') then
    raise exception 'erasure failed to detach the wallet owner from retained records';
  end if;
end;
$$;
set local role authenticated;
do $$
begin
  if exists (select 1 from public.get_my_creator_wallet_notice_record(current_setting('cosign.test.web_wallet_notice')::uuid))
    or exists (select 1 from public.get_my_creator_wallet_notice_record(current_setting('cosign.test.web_wallet_failed_payout_notice')::uuid))
    or exists (select 1 from public.get_my_creator_wallet_notice_record(current_setting('cosign.test.web_wallet_paid_payout_notice')::uuid)) then
    raise exception 'an erased wallet owner retained notification read access';
  end if;
  perform set_config('request.jwt.claim.sub','98400000-0000-4000-8000-000000000002',true);
  if exists (select 1 from public.get_my_creator_wallet_notice_record('98800000-0000-4000-8000-000000000001'))
    or exists (select 1 from public.get_my_creator_wallet_notice_record('98800000-0000-4000-8000-000000000002')) then
    raise exception 'retained wallet records became available to a different recipient after erasure';
  end if;
end;
$$;
reset role;
select 'web_creator_wallet_notice_destination PASS' as result;
\endif

rollback;
select 'creator_payment_available_notification PASS' as result;

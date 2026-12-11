-- Cosign is the only campaign payment path. Keep the legacy self-report RPC
-- signatures readable for old clients, but reject every new external-transfer
-- report or cancellation until the provider-backed Cosign checkout is active.
-- Historical status and event rows remain available for audit/read-only UI.

create or replace function public.record_brand_payment_submission(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submitted_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  raise exception 'cosign_payment_processing_not_live' using errcode = '55000';
end;
$$;
revoke all on function public.record_brand_payment_submission(uuid, integer, uuid)
  from public, anon;
grant execute on function public.record_brand_payment_submission(uuid, integer, uuid)
  to authenticated;
comment on function public.record_brand_payment_submission(uuid, integer, uuid) is
  'Legacy compatibility endpoint. Rejects external-transfer reports; campaign payments must use Cosign provider checkout.';

create or replace function public.record_brand_payment_submission_cancellation(
  p_deal_id uuid,
  p_expected_version integer,
  p_request_id uuid
)
returns table (
  obligation_id uuid,
  deal_id uuid,
  funding_status text,
  submission_status text,
  payment_version integer,
  brand_submission_cancelled_at timestamptz
)
language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;
  raise exception 'cosign_payment_processing_not_live' using errcode = '55000';
end;
$$;
revoke all on function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) from public, anon;
grant execute on function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) to authenticated;
comment on function public.record_brand_payment_submission_cancellation(
  uuid, integer, uuid
) is 'Legacy compatibility endpoint. Rejects cancellation of external-transfer reports.';

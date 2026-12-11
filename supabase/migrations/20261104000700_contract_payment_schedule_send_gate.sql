-- Do not let a contract be sent for signature when its payment schedule
-- cannot be represented by the current immutable obligation and settlement
-- model. Currently that model supports one flat on-completion obligation.
-- Installment schedules need explicit signed allocation terms before they can
-- be enabled safely.

create function cosign_private.require_supported_payment_terms_to_send()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_supported boolean;
begin
  if old.state <> 'draft_generated'::public.cosign_contract_state
      or new.state <> 'sent'::public.cosign_contract_state then
    return new;
  end if;

  select supported.is_supported into v_supported
  from cosign_private.resolve_supported_deal_payment_terms(new.commercial_terms)
    as supported;

  if not coalesce(v_supported, false) then
    raise exception 'unsupported_contract_payment_terms'
      using errcode = '55000';
  end if;
  return new;
end;
$$;
revoke all on function cosign_private.require_supported_payment_terms_to_send()
  from public, anon, authenticated;

create trigger contract_versions_payment_terms_send_gate
  before update of state on public.contract_versions
  for each row
  execute function cosign_private.require_supported_payment_terms_to_send();

comment on function cosign_private.require_supported_payment_terms_to_send() is
  'Prevents sending unsupported payment schedules for signature until the signed installment model exists.';

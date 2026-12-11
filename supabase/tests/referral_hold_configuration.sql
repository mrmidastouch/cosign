-- Verify the unapproved hold stays unset and referral activation fails closed.
begin;

do $$
begin
  if not exists (
    select 1 from cosign_private.referral_program_configuration configuration
    where configuration.singleton
      and configuration.refund_dispute_window_days is null
      and configuration.program_enabled = false
      and configuration.launch_at is null
      and configuration.subscription_rewards_enabled = false
      and configuration.has_ever_been_enabled = false
  ) then
    raise exception 'unapproved referral release period or active program remains configured';
  end if;
  begin
    update cosign_private.referral_program_configuration configuration
    set program_enabled = true, launch_at = pg_catalog.now(), refund_dispute_window_days = null
    where configuration.singleton;
    raise exception 'referral program enabled without an approved hold period';
  exception when check_violation then
    null;
  end;
end;
$$;

rollback;

select 'referral_hold_configuration PASS' as result;

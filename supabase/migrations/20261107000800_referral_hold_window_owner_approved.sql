-- Record the Owner-approved 30-day referral hold in safe source/Staging
-- configuration. The referral program and launch date remain disabled/unset.
begin;

do $$
begin
  if not exists (
    select 1 from cosign_private.referral_program_configuration configuration
    where configuration.singleton
  ) then
    raise exception 'referral_program_configuration_missing';
  end if;
  if exists (
    select 1 from cosign_private.referral_program_configuration configuration
    where configuration.singleton and (
      configuration.program_enabled
      or configuration.launch_at is not null
      or configuration.subscription_rewards_enabled
      or (configuration.refund_dispute_window_days is not null
        and configuration.refund_dispute_window_days <> 30)
    )
  ) then
    raise exception 'referral_hold_configuration_requires_owner_review';
  end if;
end;
$$;

update cosign_private.referral_program_configuration configuration
  set refund_dispute_window_days = 30,
      updated_at = pg_catalog.now(),
      updated_by_user_id = null
  where configuration.singleton
    and configuration.refund_dispute_window_days is distinct from 30;

commit;

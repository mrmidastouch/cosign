-- The Owner's packet explicitly leaves the referral reward release period
-- undecided. The earlier source/Staging 30-day value was not approved.
-- Keep all referral gates off and remove only that inherited pending value.
begin;

do $$
declare
  v_config cosign_private.referral_program_configuration%rowtype;
begin
  select * into v_config
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton
  for update;

  if not found then
    raise exception 'referral_configuration_unavailable';
  end if;
  if v_config.program_enabled
      or v_config.launch_at is not null
      or v_config.subscription_rewards_enabled
      or v_config.has_ever_been_enabled then
    raise exception 'referral_program_requires_manual_review';
  end if;
  if v_config.refund_dispute_window_days is not null
      and v_config.refund_dispute_window_days <> 30 then
    raise exception 'referral_release_window_changed_requires_manual_review';
  end if;
end;
$$;

update cosign_private.referral_program_configuration configuration
set refund_dispute_window_days = null,
    configuration_version = configuration.configuration_version + 1,
    updated_at = pg_catalog.now(),
    updated_by_user_id = null
where configuration.singleton
  and configuration.refund_dispute_window_days = 30;

commit;

-- Give explicitly authorized Staff a narrow, audited referral launch control.
-- The existing referral program is left disabled by this migration.

alter table cosign_private.referral_program_configuration
  add column if not exists configuration_version integer not null default 1
    check (configuration_version > 0),
  add column if not exists has_ever_been_enabled boolean not null default false;

update cosign_private.referral_program_configuration configuration
set has_ever_been_enabled = true
where configuration.program_enabled and not configuration.has_ever_been_enabled;

alter table cosign_private.referral_program_configuration
  add constraint referral_program_enable_history_check
  check (not program_enabled or has_ever_been_enabled);

create table cosign_private.referral_program_configuration_requests (
  actor_user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  expected_version integer not null check (expected_version > 0),
  requested_enabled boolean not null,
  requested_launch_at timestamptz,
  requested_refund_dispute_window_days integer check (
    requested_refund_dispute_window_days is null
    or requested_refund_dispute_window_days between 1 and 365
  ),
  change_note text not null check (
    change_note = pg_catalog.btrim(change_note)
    and pg_catalog.char_length(change_note) between 10 and 500
  ),
  result_version integer not null check (result_version > 0),
  result_enabled boolean not null,
  result_launch_at timestamptz,
  result_refund_dispute_window_days integer check (
    result_refund_dispute_window_days is null
    or result_refund_dispute_window_days between 1 and 365
  ),
  result_has_ever_been_enabled boolean not null,
  result_updated_at timestamptz not null,
  changed boolean not null,
  created_at timestamptz not null default pg_catalog.now(),
  primary key (actor_user_id, request_id)
);
alter table cosign_private.referral_program_configuration_requests enable row level security;
revoke all on cosign_private.referral_program_configuration_requests from public, anon, authenticated;

create function public.get_staff_referral_program_configuration()
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('referral_program:review');
  v_config cosign_private.referral_program_configuration%rowtype;
  v_audit_id uuid := pg_catalog.gen_random_uuid();
begin
  select * into v_config
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton;
  if not found then
    raise exception 'referral_configuration_unavailable' using errcode = '55000';
  end if;

  insert into public.audit_events (
    actor_user_id, action, subject_type, subject_id, request_id, details
  ) values (
    v_actor, 'referral_configuration_read', 'referral_program', v_audit_id, v_audit_id,
    pg_catalog.jsonb_build_object('configuration_version', v_config.configuration_version)
  );

  return pg_catalog.jsonb_build_object(
    'configuration_version', v_config.configuration_version,
    'program_enabled', v_config.program_enabled,
    'launch_at', v_config.launch_at,
    'refund_dispute_window_days', v_config.refund_dispute_window_days,
    'subscription_rewards_enabled', v_config.subscription_rewards_enabled,
    'has_ever_been_enabled', v_config.has_ever_been_enabled,
    'updated_at', v_config.updated_at
  );
end;
$$;
revoke all on function public.get_staff_referral_program_configuration() from public, anon;
grant execute on function public.get_staff_referral_program_configuration() to authenticated;
comment on function public.get_staff_referral_program_configuration() is
  'AAL2 referral_program:review. Reads only the current launch configuration and audits every view.';

create function public.set_staff_referral_program_configuration(
  p_expected_version integer,
  p_program_enabled boolean,
  p_launch_at timestamptz,
  p_refund_dispute_window_days integer,
  p_change_note text,
  p_confirmation text,
  p_request_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('referral_program:review');
  v_config cosign_private.referral_program_configuration%rowtype;
  v_prior cosign_private.referral_program_configuration_requests%rowtype;
  v_note text := pg_catalog.btrim(coalesce(p_change_note, ''));
  v_changed boolean;
begin
  if p_expected_version is null or p_expected_version < 1
      or p_program_enabled is null or p_request_id is null
      or pg_catalog.char_length(v_note) < 10 or pg_catalog.char_length(v_note) > 500
      or (p_refund_dispute_window_days is not null
        and p_refund_dispute_window_days not between 1 and 365)
      or (p_program_enabled and (
        p_launch_at is null or p_refund_dispute_window_days is null
      ))
      or p_confirmation is distinct from (
        case when p_program_enabled then 'ENABLE REFERRALS' else 'SAVE REFERRAL SETTINGS' end
      ) then
    raise exception 'invalid_referral_configuration' using errcode = '22023';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(v_actor::text || p_request_id::text, 0)
  );
  select * into v_prior
  from cosign_private.referral_program_configuration_requests request
  where request.actor_user_id = v_actor and request.request_id = p_request_id;
  if found then
    if v_prior.expected_version <> p_expected_version
        or v_prior.requested_enabled <> p_program_enabled
        or v_prior.requested_launch_at is distinct from p_launch_at
        or v_prior.requested_refund_dispute_window_days
          is distinct from p_refund_dispute_window_days
        or v_prior.change_note <> v_note then
      raise exception 'referral_configuration_request_reused' using errcode = '22023';
    end if;
    return pg_catalog.jsonb_build_object(
      'configuration_version', v_prior.result_version,
      'program_enabled', v_prior.result_enabled,
      'launch_at', v_prior.result_launch_at,
      'refund_dispute_window_days', v_prior.result_refund_dispute_window_days,
      'subscription_rewards_enabled', false,
      'has_ever_been_enabled', v_prior.result_has_ever_been_enabled,
      'updated_at', v_prior.result_updated_at,
      'changed', v_prior.changed
    );
  end if;

  select * into v_config
  from cosign_private.referral_program_configuration configuration
  where configuration.singleton
  for update;
  if not found then
    raise exception 'referral_configuration_unavailable' using errcode = '55000';
  end if;
  if v_config.configuration_version <> p_expected_version then
    raise exception 'stale_referral_configuration' using errcode = '40001';
  end if;

  -- After first activation, this screen is a permanent kill switch. Published
  -- dates and hold periods cannot be revised, and the feature cannot be re-enabled.
  if v_config.has_ever_been_enabled and (
    p_program_enabled
    or p_launch_at is distinct from v_config.launch_at
    or p_refund_dispute_window_days is distinct from v_config.refund_dispute_window_days
  ) then
    raise exception 'live_referral_configuration_locked' using errcode = '42501';
  end if;

  v_changed := v_config.program_enabled is distinct from p_program_enabled
    or v_config.launch_at is distinct from p_launch_at
    or v_config.refund_dispute_window_days is distinct from p_refund_dispute_window_days
    or v_config.subscription_rewards_enabled;

  if v_changed then
    update cosign_private.referral_program_configuration configuration set
      program_enabled = p_program_enabled,
      launch_at = p_launch_at,
      refund_dispute_window_days = p_refund_dispute_window_days,
      subscription_rewards_enabled = false,
      has_ever_been_enabled = configuration.has_ever_been_enabled or p_program_enabled,
      configuration_version = configuration.configuration_version + 1,
      updated_at = pg_catalog.now(),
      updated_by_user_id = v_actor
    where configuration.singleton
    returning * into v_config;

    insert into public.audit_events (
      actor_user_id, action, subject_type, subject_id, request_id, details
    ) values (
      v_actor,
      case
        when p_program_enabled and p_launch_at > pg_catalog.now()
          then 'referral_program_activation_scheduled'
        when p_program_enabled then 'referral_program_enabled'
        else 'referral_configuration_updated'
      end,
      'referral_program', pg_catalog.gen_random_uuid(), p_request_id,
      pg_catalog.jsonb_build_object(
        'previous_version', p_expected_version,
        'configuration_version', v_config.configuration_version,
        'program_enabled', v_config.program_enabled,
        'launch_at', v_config.launch_at,
        'refund_dispute_window_days', v_config.refund_dispute_window_days,
        'subscription_rewards_enabled', false,
        'change_note', v_note
      )
    );
  end if;

  insert into cosign_private.referral_program_configuration_requests (
    actor_user_id, request_id, expected_version, requested_enabled,
    requested_launch_at, requested_refund_dispute_window_days, change_note,
    result_version, result_enabled, result_launch_at,
    result_refund_dispute_window_days, result_has_ever_been_enabled,
    result_updated_at, changed
  ) values (
    v_actor, p_request_id, p_expected_version, p_program_enabled,
    p_launch_at, p_refund_dispute_window_days, v_note,
    v_config.configuration_version, v_config.program_enabled, v_config.launch_at,
    v_config.refund_dispute_window_days, v_config.has_ever_been_enabled,
    v_config.updated_at, v_changed
  );

  return pg_catalog.jsonb_build_object(
    'configuration_version', v_config.configuration_version,
    'program_enabled', v_config.program_enabled,
    'launch_at', v_config.launch_at,
    'refund_dispute_window_days', v_config.refund_dispute_window_days,
    'subscription_rewards_enabled', false,
    'has_ever_been_enabled', v_config.has_ever_been_enabled,
    'updated_at', v_config.updated_at,
    'changed', v_changed
  );
end;
$$;
revoke all on function public.set_staff_referral_program_configuration(
  integer, boolean, timestamptz, integer, text, text, uuid
) from public, anon;
grant execute on function public.set_staff_referral_program_configuration(
  integer, boolean, timestamptz, integer, text, text, uuid
) to authenticated;
comment on function public.set_staff_referral_program_configuration(
  integer, boolean, timestamptz, integer, text, text, uuid
) is
  'AAL2 referral_program:review. Configures the launch date and 1–365 day refund/dispute hold with version checks, idempotent requests, audit records, and an explicit enable phrase. After first activation it is disable-only. Subscription rewards remain off.';

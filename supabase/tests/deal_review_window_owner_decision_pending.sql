-- Run after 20261113001000 in the disposable campaign migration chain.
-- The Owner has not selected a review-submission duration, so no new
-- double-blind review window may be created until service configuration is
-- set explicitly.
begin;

do $$
declare
  v_seconds integer;
begin
  select configuration.submission_window_seconds into v_seconds
  from cosign_private.deal_review_configuration configuration
  where configuration.singleton;
  if not found or v_seconds is not null then
    raise exception 'unapproved review submission duration remains configured';
  end if;

  if not exists (
    select 1 from information_schema.columns
    where table_schema = 'cosign_private'
      and table_name = 'deal_review_configuration'
      and column_name = 'submission_window_seconds'
      and is_nullable = 'YES'
  ) then
    raise exception 'review duration cannot be cleared';
  end if;

  if has_function_privilege('anon',
        'public.set_deal_review_submission_window(integer)', 'execute')
      or has_function_privilege('authenticated',
        'public.set_deal_review_submission_window(integer)', 'execute')
      or not has_function_privilege('service_role',
        'public.set_deal_review_submission_window(integer)', 'execute') then
    raise exception 'review duration setter is not service-role-only';
  end if;
end;
$$;

-- A signed-in account cannot configure or clear the review period.
select pg_catalog.set_config('request.jwt.claim.role', 'authenticated', true);
set local role authenticated;
do $$
begin
  begin
    perform public.set_deal_review_submission_window(null);
    raise exception 'authenticated caller changed the review duration';
  exception when insufficient_privilege then
    if sqlstate <> '42501' then raise; end if;
  end;
end;
$$;
reset role;

-- Clearing the setting is an authorized operator action and must not
-- backfill/open windows as a side effect.
select pg_catalog.set_config('request.jwt.claim.role', 'service_role', true);
set local role service_role;
select public.set_deal_review_submission_window(null);
reset role;

do $$
begin
  if exists (
    select 1 from cosign_private.deal_review_configuration configuration
    where configuration.singleton
      and configuration.submission_window_seconds is not null
  ) then
    raise exception 'service-role clear did not leave review period unset';
  end if;

  -- With an unset period the helper exits before looking up a deal or creating
  -- a window. This proves the default-off behavior without needing a live deal.
  perform cosign_private.ensure_deal_review_window(
    'f9000000-0000-4000-8000-000000000010'
  );
  if exists (
    select 1 from cosign_private.deal_review_windows review_window
    where review_window.deal_id = 'f9000000-0000-4000-8000-000000000010'
  ) then
    raise exception 'an unconfigured review window was opened';
  end if;
end;
$$;

rollback;

select 'deal_review_window_owner_decision_pending PASS' as result;

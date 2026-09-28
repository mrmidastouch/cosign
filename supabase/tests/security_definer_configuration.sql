do $$
declare
  v_unsafe_functions text[];
begin
  select pg_catalog.array_agg(pg_catalog.format(
    '%I.%I(%s)', n.nspname, p.proname,
    pg_catalog.pg_get_function_identity_arguments(p.oid)
  ))
  into v_unsafe_functions
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where p.prosecdef
    and n.nspname in ('public', 'cosign_private')
    and (
      not ('search_path=""' = any(coalesce(p.proconfig, array[]::text[])))
      or exists (
        select 1
        from pg_catalog.aclexplode(coalesce(
          p.proacl, pg_catalog.acldefault('f', p.proowner)
        )) as acl(grantor, grantee, privilege_type, is_grantable)
        where acl.grantee = 0 and acl.privilege_type = 'EXECUTE'
      )
    );

  if v_unsafe_functions is not null then
    raise exception 'SECURITY DEFINER functions must set an empty search_path and must not grant EXECUTE to PUBLIC: %',
      v_unsafe_functions;
  end if;
end;
$$;

select 'security_definer_configuration PASS' as result;

-- Anonymous reads are intentionally limited to published campaign browse
-- RPCs and explicitly featured public-profile fields. New SECURITY DEFINER
-- functions must not become anon APIs without reviewing the exposed response.
do $$
declare
  v_unexpected_functions text[];
begin
  select pg_catalog.array_agg(p.oid::pg_catalog.regprocedure::text)
  into v_unexpected_functions
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.prosecdef
    and has_function_privilege('anon', p.oid, 'EXECUTE')
    and p.oid not in (
      'public.get_public_campaign_detail(uuid)'::pg_catalog.regprocedure,
      'public.list_public_campaign_cards(public.cosign_campaign_type,text,timestamptz,uuid,integer)'::pg_catalog.regprocedure,
      'public.list_public_brand_campaign_cards(text,timestamptz,uuid,integer)'::pg_catalog.regprocedure,
      'public.list_public_creator_featured_accounts(text)'::pg_catalog.regprocedure
    );

  if v_unexpected_functions is not null then
    raise exception 'Unexpected anonymous SECURITY DEFINER APIs: %',
      v_unexpected_functions;
  end if;

  if not has_function_privilege(
        'anon',
        'public.get_public_campaign_detail(uuid)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'anon',
        'public.list_public_campaign_cards(public.cosign_campaign_type,text,timestamptz,uuid,integer)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'anon',
        'public.list_public_brand_campaign_cards(text,timestamptz,uuid,integer)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'anon',
        'public.list_public_creator_featured_accounts(text)',
        'EXECUTE'
      ) then
    raise exception 'A required public browse/profile grant is missing';
  end if;
end;
$$;

select 'public_anon_function_acl PASS' as result;

-- The private schema is usable by API roles because a few row-security and
-- Storage policies call narrow Boolean helpers. Keep that execution surface
-- explicit: a newly granted private SECURITY DEFINER function must receive a
-- deliberate review instead of inheriting broad API access unnoticed.
do $$
declare
  v_unexpected_functions text[];
begin
  select pg_catalog.array_agg(pg_catalog.format(
    '%s (anon=%s, authenticated=%s)',
    p.oid::pg_catalog.regprocedure,
    has_function_privilege('anon', p.oid, 'EXECUTE'),
    has_function_privilege('authenticated', p.oid, 'EXECUTE')
  ))
  into v_unexpected_functions
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'cosign_private'
    and (
      (has_function_privilege('anon', p.oid, 'EXECUTE') and p.oid not in (
        'cosign_private.can_read_public_campaign_version(uuid,integer)'::pg_catalog.regprocedure,
        'cosign_private.can_read_published_shop_media(text,text)'::pg_catalog.regprocedure
      ))
      or (has_function_privilege('authenticated', p.oid, 'EXECUTE') and p.oid not in (
        'cosign_private.can_read_public_campaign_version(uuid,integer)'::pg_catalog.regprocedure,
        'cosign_private.can_read_published_shop_media(text,text)'::pg_catalog.regprocedure,
        'cosign_private.can_read_member_campaign_version(uuid)'::pg_catalog.regprocedure,
        'cosign_private.can_access_shop_media(text,boolean)'::pg_catalog.regprocedure
      ))
    );

  if v_unexpected_functions is not null then
    raise exception 'Unexpected API execution grants in cosign_private: %',
      v_unexpected_functions;
  end if;

  if not has_function_privilege(
        'anon',
        'cosign_private.can_read_public_campaign_version(uuid,integer)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'anon',
        'cosign_private.can_read_published_shop_media(text,text)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'authenticated',
        'cosign_private.can_read_public_campaign_version(uuid,integer)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'authenticated',
        'cosign_private.can_read_member_campaign_version(uuid)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'authenticated',
        'cosign_private.can_access_shop_media(text,boolean)',
        'EXECUTE'
      )
      or not has_function_privilege(
        'authenticated',
        'cosign_private.can_read_published_shop_media(text,text)',
        'EXECUTE'
      ) then
    raise exception 'A required row-security helper grant is missing';
  end if;

  if has_function_privilege(
        'anon',
        'cosign_private.can_read_member_campaign_version(uuid)',
        'EXECUTE'
      )
      or has_function_privilege(
        'anon',
        'cosign_private.can_access_shop_media(text,boolean)',
        'EXECUTE'
      ) then
    raise exception 'Anon can execute an authenticated-only private helper';
  end if;
end;
$$;

select 'private_function_api_acl PASS' as result;

-- Supabase's advisor flags every authenticated SECURITY DEFINER RPC. Most bind
-- the actor directly with auth.uid(); reviewed RPCs may instead derive the
-- actor through a role- or ownership-checking private helper. Keep those
-- delegations explicit so a new RPC cannot silently become unscoped.
do $$
declare
  v_unreviewed text[];
  v_missing_guards text[];
  v_missing_wrappers text[];
  v_missing_writers text[];
begin
  select pg_catalog.array_agg(p.oid::pg_catalog.regprocedure::text)
  into v_unreviewed
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  where n.nspname = 'public'
    and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'EXECUTE')
    and p.prosrc !~* 'auth[.]uid[(]'
    and p.oid not in (
      'public.get_public_campaign_detail(uuid)'::pg_catalog.regprocedure,
      'public.list_public_campaign_cards(public.cosign_campaign_type,text,timestamptz,uuid,integer)'::pg_catalog.regprocedure,
      'public.list_public_brand_campaign_cards(text,timestamptz,uuid,integer)'::pg_catalog.regprocedure,
      'public.list_public_creator_featured_accounts(text)'::pg_catalog.regprocedure
    )
    and p.proname not in (
      'approve_deal_deliverable',
      'begin_deal_deliverable_review',
      'request_deal_deliverable_revision',
      'submit_deal_deliverable_link',
      'save_shop_campaign_draft',
      'save_ugc_campaign_draft',
      'save_meta_ads_campaign_draft',
      'save_shop_campaign_draft_with_deliverables',
      'save_ugc_campaign_draft_with_deliverables',
      'save_meta_ads_campaign_draft_with_deliverables',
      'list_creator_safety_reports',
      'transition_creator_safety_report',
      'list_support_tickets',
      'transition_support_ticket',
      'get_my_notification_preferences',
      'save_my_notification_preferences'
    );

  if v_unreviewed is not null then
    raise exception 'Authenticated SECURITY DEFINER functions must check auth.uid() or be explicitly reviewed wrappers: %',
      v_unreviewed;
  end if;

  with reviewed_wrappers(function_name, guard_call) as (
    values
      ('approve_deal_deliverable', 'cosign_private.mutate_deal_deliverable'),
      ('begin_deal_deliverable_review', 'cosign_private.mutate_deal_deliverable'),
      ('request_deal_deliverable_revision', 'cosign_private.mutate_deal_deliverable'),
      ('submit_deal_deliverable_link', 'cosign_private.mutate_deal_deliverable'),
      ('save_shop_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_ugc_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_meta_ads_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_shop_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('save_ugc_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('save_meta_ads_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('list_creator_safety_reports', 'cosign_private.require_staff_capability'),
      ('transition_creator_safety_report', 'cosign_private.require_staff_capability'),
      ('list_support_tickets', 'cosign_private.require_staff_capability'),
      ('transition_support_ticket', 'cosign_private.require_staff_capability'),
      ('get_my_notification_preferences', 'cosign_private.require_notification_preference_role'),
      ('save_my_notification_preferences', 'cosign_private.require_notification_preference_role')
  )
  select pg_catalog.array_agg(p.oid::pg_catalog.regprocedure::text)
  into v_missing_guards
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  join reviewed_wrappers reviewed on reviewed.function_name = p.proname
  where n.nspname = 'public'
    and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'EXECUTE')
    and coalesce(pg_catalog.strpos(
      pg_catalog.lower(p.prosrc), reviewed.guard_call
    ), 0) = 0;

  if v_missing_guards is not null then
    raise exception 'Reviewed SECURITY DEFINER wrapper is missing its authorization guard: %',
      v_missing_guards;
  end if;

  with reviewed_wrappers(function_name, guard_call) as (
    values
      ('approve_deal_deliverable', 'cosign_private.mutate_deal_deliverable'),
      ('begin_deal_deliverable_review', 'cosign_private.mutate_deal_deliverable'),
      ('request_deal_deliverable_revision', 'cosign_private.mutate_deal_deliverable'),
      ('submit_deal_deliverable_link', 'cosign_private.mutate_deal_deliverable'),
      ('save_shop_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_ugc_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_meta_ads_campaign_draft', 'cosign_private.begin_campaign_draft_save'),
      ('save_shop_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('save_ugc_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('save_meta_ads_campaign_draft_with_deliverables', 'cosign_private.begin_campaign_deliverable_save'),
      ('list_creator_safety_reports', 'cosign_private.require_staff_capability'),
      ('transition_creator_safety_report', 'cosign_private.require_staff_capability'),
      ('list_support_tickets', 'cosign_private.require_staff_capability'),
      ('transition_support_ticket', 'cosign_private.require_staff_capability'),
      ('get_my_notification_preferences', 'cosign_private.require_notification_preference_role'),
      ('save_my_notification_preferences', 'cosign_private.require_notification_preference_role')
  )
  select pg_catalog.array_agg(reviewed.function_name)
  into v_missing_wrappers
  from reviewed_wrappers reviewed
  where not exists (
    select 1 from pg_catalog.pg_proc p
    join pg_catalog.pg_namespace n on n.oid = p.pronamespace
    where n.nspname = 'public'
      and p.proname = reviewed.function_name
      and p.prosecdef
      and has_function_privilege('authenticated', p.oid, 'EXECUTE')
  );

  if v_missing_wrappers is not null then
    raise exception 'Expected reviewed SECURITY DEFINER wrappers are missing: %',
      v_missing_wrappers;
  end if;

  with compound_wrappers(function_name, writer_call) as (
    values
      ('save_shop_campaign_draft_with_deliverables', 'public.save_shop_campaign_draft('),
      ('save_ugc_campaign_draft_with_deliverables', 'public.save_ugc_campaign_draft('),
      ('save_meta_ads_campaign_draft_with_deliverables', 'public.save_meta_ads_campaign_draft(')
  )
  select pg_catalog.array_agg(p.oid::pg_catalog.regprocedure::text)
  into v_missing_writers
  from pg_catalog.pg_proc p
  join pg_catalog.pg_namespace n on n.oid = p.pronamespace
  join compound_wrappers compound on compound.function_name = p.proname
  where n.nspname = 'public'
    and p.prosecdef
    and has_function_privilege('authenticated', p.oid, 'EXECUTE')
    and coalesce(pg_catalog.strpos(
      pg_catalog.lower(p.prosrc), compound.writer_call
    ), 0) = 0;

  if v_missing_writers is not null then
    raise exception 'Deliverable wrapper must also invoke its owner-authorized campaign writer: %',
      v_missing_writers;
  end if;
end;
$$;

select 'authenticated_security_definer_delegation PASS' as result;

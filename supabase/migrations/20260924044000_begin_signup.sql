-- Atomic, authenticated entry points for the two distinct onboarding routes.
-- Forward intent: reserve the global handle by creating the role's private
-- in-progress identity and its initial ownership in one transaction.
-- Backfill: none; existing rows are not modified.
-- RLS: these narrow SECURITY DEFINER functions are the only client write path
-- for role identity; no direct table INSERT/UPDATE grant is added.
-- Indexes: relies on profiles_handle_case_insensitive_key and role PKs.
-- Repair: use a forward migration; published identities must never be dropped
-- to undo signup. A failed call rolls back its entire transaction.

create function public.begin_creator_signup(
  p_handle text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  -- Serialize retries for one identity, including two devices beginning at once.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:creator:' || v_user_id::text, 0)
  );

  select account.profile_id into v_profile_id
    from public.creator_accounts account
    where account.user_id = v_user_id;
  if v_profile_id is not null then
    return v_profile_id;
  end if;

  insert into public.profiles (kind, handle, display_name, owner_user_id)
    values ('creator', pg_catalog.btrim(p_handle), pg_catalog.btrim(p_display_name), v_user_id)
    returning id into v_profile_id;
  insert into public.creator_accounts (user_id, profile_id)
    values (v_user_id, v_profile_id);
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id)
    values (v_user_id, 'creator_signup_started', 'profile', v_profile_id);
  return v_profile_id;
end;
$$;

create function public.begin_brand_signup(
  p_handle text,
  p_display_name text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_profile_id uuid;
  v_workspace_id uuid;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  -- The caller can own more than one brand, but the profile handle itself is
  -- unique and makes a retry of the same request safe.
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('cosign:brand:' || v_user_id::text, 0)
  );
  select workspace.id into v_workspace_id
    from public.brand_workspaces workspace
    join public.profiles profile on profile.id = workspace.profile_id
    where workspace.created_by_user_id = v_user_id
      and pg_catalog.lower(profile.handle) = pg_catalog.lower(pg_catalog.btrim(p_handle));
  if v_workspace_id is not null then
    return v_workspace_id;
  end if;

  insert into public.profiles (kind, handle, display_name, owner_user_id)
    values ('brand', pg_catalog.btrim(p_handle), pg_catalog.btrim(p_display_name), v_user_id)
    returning id into v_profile_id;
  insert into public.brand_workspaces (profile_id, created_by_user_id)
    values (v_profile_id, v_user_id)
    returning id into v_workspace_id;
  insert into public.brand_memberships (workspace_id, user_id, role)
    values (v_workspace_id, v_user_id, 'owner');
  insert into public.audit_events (actor_user_id, action, subject_type, subject_id)
    values (v_user_id, 'brand_signup_started', 'workspace', v_workspace_id);
  return v_workspace_id;
end;
$$;

revoke all on function public.begin_creator_signup(text, text) from public;
revoke all on function public.begin_brand_signup(text, text) from public;
grant execute on function public.begin_creator_signup(text, text) to authenticated;
grant execute on function public.begin_brand_signup(text, text) to authenticated;

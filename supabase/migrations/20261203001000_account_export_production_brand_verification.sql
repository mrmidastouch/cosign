-- Share the workspace-visible Production verification state and owner-visible
-- history through the existing account export. Keep Persona material private.
begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_live_verification_base;
revoke all on function public.export_my_account_data_live_verification_base(uuid)
  from public, anon, authenticated, service_role;
alter function public.export_my_account_data_live_verification_base(uuid)
  set schema cosign_private;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_live_data jsonb;
begin
  v_export := cosign_private.export_my_account_data_live_verification_base(p_request_id);

  with workspaces as materialized (
    select membership.workspace_id, pg_catalog.bool_or(membership.role = 'owner') as is_owner
    from public.brand_memberships membership
    where membership.user_id = v_actor and membership.revoked_at is null
    group by membership.workspace_id
  )
  select pg_catalog.jsonb_build_object(
    'brand_business_verifications_live', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_strip_nulls(pg_catalog.jsonb_build_object(
        'workspace_id', workspace.workspace_id,
        'status', verification.status,
        'provider_code', verification.provider_code,
        'updated_at', verification.updated_at
      )) order by workspace.workspace_id)
      from workspaces workspace
      cross join lateral public.get_my_brand_business_verification_live_status(workspace.workspace_id) verification
    ), '[]'::jsonb),
    'brand_business_verification_live_attempts', coalesce((
      select pg_catalog.jsonb_agg(pg_catalog.jsonb_strip_nulls(pg_catalog.jsonb_build_object(
        'workspace_id', attempt.workspace_id,
        'status', case attempt.status when 'creating' then 'pending' else attempt.status end,
        'created_at', attempt.created_at,
        'updated_at', attempt.updated_at,
        'provider_occurred_at', attempt.provider_occurred_at
      )) order by attempt.created_at, attempt.id)
      from workspaces workspace
      join cosign_private.brand_business_verification_live_attempts attempt
        on attempt.workspace_id = workspace.workspace_id
      where workspace.is_owner
    ), '[]'::jsonb)
  ) into v_live_data;

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-12-03.v1',
    'data', (v_export -> 'data') || v_live_data
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid) from public, anon, authenticated, service_role;
grant execute on function public.export_my_account_data(uuid) to authenticated;

alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-12-03.v1';

comment on function public.export_my_account_data(uuid) is
  'Account export includes workspace-visible Production Brand verification and current-owner history without private Persona evidence.';

commit;

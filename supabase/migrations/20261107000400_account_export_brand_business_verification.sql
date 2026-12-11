-- Extend the owner-authorized account export with Brand verification state.
-- Export only workspace-visible status and timestamps; keep Persona inquiry
-- identifiers and provider references out of the downloadable account file.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_brand_verification_base;
revoke all on function public.export_my_account_data_brand_verification_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_data jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  v_export := public.export_my_account_data_brand_verification_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-07.v1',
    'data', v_data || pg_catalog.jsonb_build_object(
      'brand_business_verifications', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_strip_nulls(
          pg_catalog.jsonb_build_object(
            'workspace_id', workspace.id,
            'status', coalesce(verification.status, 'not_started'),
            'provider_code', verification.provider_code,
            'provider_occurred_at', verification.provider_occurred_at,
            'verified_at', verification.verified_at,
            'updated_at', verification.updated_at
          )
        ) order by workspace.id)
        from public.brand_workspaces workspace
        left join cosign_private.brand_business_verifications verification
          on verification.workspace_id = workspace.id
        where workspace.created_by_user_id = v_actor
          or exists (
            select 1 from public.brand_memberships membership
            where membership.workspace_id = workspace.id
              and membership.user_id = v_actor
              and membership.revoked_at is null
          )
      ), '[]'::jsonb),
      'brand_business_verification_attempts', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'workspace_id', attempt.workspace_id,
          'status', attempt.status,
          'provider_occurred_at', attempt.provider_occurred_at,
          'created_at', attempt.created_at,
          'updated_at', attempt.updated_at
        ) order by attempt.created_at)
        from cosign_private.brand_business_verification_attempts attempt
        where exists (
          select 1 from public.brand_memberships membership
          where membership.workspace_id = attempt.workspace_id
            and membership.user_id = v_actor
            and membership.role = 'owner'
            and membership.revoked_at is null
        )
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid) to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-07.v1';
comment on function public.export_my_account_data(uuid) is
  'Returns the owner allowlist including current Brand business-verification status and owner-visible inquiry history, without provider references or inquiry IDs.';

commit;

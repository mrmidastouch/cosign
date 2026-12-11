-- Include a Partner account's own provisioned-access state and Brand
-- assignments in its explicit data export without exposing manager identities.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_partner_access_base;
revoke all on function public.export_my_account_data_partner_access_base(uuid)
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

  v_export := public.export_my_account_data_partner_access_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v5',
    'data', v_data || pg_catalog.jsonb_build_object(
      'my_partner_access', coalesce((
        select pg_catalog.jsonb_build_object(
          'active', partner.revoked_at is null,
          'granted_at', partner.granted_at,
          'revoked_at', partner.revoked_at
        )
        from cosign_private.partner_accounts partner
        where partner.user_id = v_actor
      ), '{}'::jsonb),
      'my_partner_brand_assignments', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'workspace_id', assignment.brand_workspace_id,
          'relationship_kind', assignment.relationship_kind,
          'assigned_at', assignment.assigned_at,
          'revoked_at', assignment.revoked_at,
          'active', assignment.revoked_at is null
        ) order by assignment.assigned_at, assignment.id)
        from cosign_private.partner_brand_assignments assignment
        where assignment.partner_user_id = v_actor
      ), '[]'::jsonb)
    ),
    'exclusions', coalesce(v_export -> 'exclusions', '[]'::jsonb)
      || pg_catalog.jsonb_build_array(
        'Partner access exports omit the identities of people who provisioned or changed assignments.'
      )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v5';
comment on function public.export_my_account_data(uuid) is
  'Returns the authenticated owner allowlist, authorized deal records, Brand team access, Creator wallet withdrawal history, and the requester’s own Partner access and assignments. It excludes manager identities, provider identifiers, and internal secrets.';

commit;

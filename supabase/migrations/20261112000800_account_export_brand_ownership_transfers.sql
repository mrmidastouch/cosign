-- Include the authenticated Brand owner's workspace transfer history without
-- disclosing the other owner's account identity.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_brand_transfers_base;
revoke all on function public.export_my_account_data_brand_transfers_base(uuid)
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

  v_export := public.export_my_account_data_brand_transfers_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v7',
    'data', v_data || pg_catalog.jsonb_build_object(
      'my_brand_workspace_ownership_transfers', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'workspace_id', transfer.workspace_id,
          'my_role', case
            when transfer.previous_owner_user_id = v_actor then 'previous_owner'
            else 'new_owner'
          end,
          'previous_owner_version', transfer.previous_owner_version,
          'new_owner_version', transfer.new_owner_version,
          'transferred_at', transfer.created_at
        ) order by transfer.created_at, transfer.workspace_id, transfer.request_id)
        from cosign_private.brand_workspace_ownership_transfer_requests transfer
        where transfer.previous_owner_user_id = v_actor
           or transfer.new_owner_user_id = v_actor
      ), '[]'::jsonb)
    ),
    'exclusions', coalesce(v_export -> 'exclusions', '[]'::jsonb)
      || pg_catalog.jsonb_build_array(
        'Brand workspace transfer history reports the requester’s role but excludes the other workspace owner’s account identity.'
      )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v7';
comment on function public.export_my_account_data(uuid) is
  'Returns the authenticated owner allowlist plus authorized deal records, Brand team and ownership-transfer history, Creator withdrawal history, Partner access, and the requester’s own Circle participation and submitted safety reports. Other account identities, private report targets, staff notes, and internal secrets are excluded.';

commit;

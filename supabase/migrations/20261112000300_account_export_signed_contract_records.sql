-- Include the finalized signed contract record that deal parties can already
-- read and download in-app. Reuse that permission-checked read so exports
-- include its exact immutable terms and both signature proofs, never drafts.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_signed_contracts_base;
revoke all on function public.export_my_account_data_signed_contracts_base(uuid)
  from public, anon, authenticated;

create function public.export_my_account_data(p_request_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_export jsonb;
  v_data jsonb;
  v_signed_records jsonb := '[]'::jsonb;
  v_eligible record;
  v_signed_record jsonb;
begin
  if v_actor is null then
    raise exception 'authentication_required' using errcode = '28000';
  end if;

  v_export := public.export_my_account_data_signed_contracts_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  -- A legacy or partially migrated deal can still carry a signed-looking
  -- state without the immutable lifecycle artifact required by the in-app
  -- record reader. Skip only that explicit unavailable result so one stale
  -- record cannot prevent an otherwise complete owner export.
  for v_eligible in
    select
      deal.id,
      case
        when deal.creator_user_id = v_actor then 'creator'
        else 'brand_member'
      end as my_role
    from public.deals deal
    join public.contract_versions contract
      on contract.deal_id = deal.id
      and contract.version = deal.current_contract_version
    where (
      deal.creator_user_id = v_actor
      or cosign_private.brand_workspace_member_has_permission(
        deal.brand_workspace_id, v_actor, 'view_budget', deal.campaign_id
      )
    )
      and contract.state in (
        'signed'::public.cosign_contract_state,
        'completed_archive'::public.cosign_contract_state
      )
      and contract.signed_at is not null
    order by deal.id
  loop
    begin
      select pg_catalog.to_jsonb(signed_record)
        into v_signed_record
        from public.get_signed_deal_contract_record(v_eligible.id) signed_record;
      if found then
        v_signed_records := v_signed_records || pg_catalog.jsonb_build_array(
          v_signed_record || pg_catalog.jsonb_build_object('my_role', v_eligible.my_role)
        );
      end if;
    exception
      when sqlstate '42501' or sqlstate '55000' then
        if sqlerrm not in (
          'signed_contract_unavailable',
          'signed_contract_evidence_unavailable'
        ) then
          raise;
        end if;
        v_signed_record := null;
    end;
  end loop;

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v2',
    'data', v_data || pg_catalog.jsonb_build_object(
      'signed_contract_records', v_signed_records
    )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v2';
comment on function public.export_my_account_data(uuid) is
  'Returns the owner allowlist, authorized dispute information, and exact finalized signed contract records available to the requesting account; unsigned drafts and inaccessible Brand agreements are excluded.';

commit;

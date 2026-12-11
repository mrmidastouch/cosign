-- Include the materialized signed installment schedule in each deal-party
-- export. Provider identifiers remain outside the owner-facing allowlist.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_installment_base;
revoke all on function public.export_my_account_data_installment_base(uuid)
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

  v_export := public.export_my_account_data_installment_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-07.v2',
    'data', v_data || pg_catalog.jsonb_build_object(
      'payment_obligations', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id', obligation.id,
          'deal_id', obligation.deal_id,
          'contract_version', obligation.contract_version,
          'amount_minor', obligation.amount_minor,
          'currency_code', obligation.currency_code,
          'funding_status', obligation.funding_status,
          'submission_status', obligation.submission_status,
          'version', obligation.version,
          'brand_submitted_at', obligation.brand_submitted_at,
          'brand_submission_cancelled_at', obligation.brand_submission_cancelled_at,
          'processor_funds_received_at', obligation.processor_funds_received_at,
          'processor_funds_cleared_at', obligation.processor_funds_cleared_at,
          'processor_funds_returned_at', obligation.processor_funds_returned_at,
          'created_at', obligation.created_at,
          'updated_at', obligation.updated_at,
          'installment_sequence', obligation.installment_sequence,
          'payment_cycle_schedule', obligation.payment_cycle_schedule,
          'installment_due_on', obligation.installment_due_on,
          'deliverable_ids', obligation.deliverable_ids
        ) order by obligation.deal_id, obligation.contract_version,
          obligation.installment_sequence)
        from public.deal_payment_obligations obligation
        join public.deals deal on deal.id = obligation.deal_id
        where deal.creator_user_id = v_actor
          or exists (
            select 1 from public.brand_workspaces workspace
            where workspace.id = deal.brand_workspace_id
              and (workspace.created_by_user_id = v_actor or exists (
                select 1 from public.brand_memberships membership
                where membership.workspace_id = workspace.id
                  and membership.user_id = v_actor
                  and membership.revoked_at is null
              ))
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
  alter column export_version set default '2026-11-07.v2';
comment on function public.export_my_account_data(uuid) is
  'Returns the owner allowlist including Brand verification state and materialized installment schedule fields, without payment-provider identifiers.';

commit;

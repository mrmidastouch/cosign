-- Extend the account export with completion-dispute records visible to the
-- requesting account through the authorized dispute read. Keep internal staff
-- identity and staff-only notes out of the downloadable file.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_completion_disputes_base;
revoke all on function public.export_my_account_data_completion_disputes_base(uuid)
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

  v_export := public.export_my_account_data_completion_disputes_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v1',
    'data', v_data || pg_catalog.jsonb_build_object(
      'deal_completion_disputes', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_strip_nulls(
          pg_catalog.jsonb_build_object(
            'dispute_id', dispute.id,
            'deal_id', dispute.deal_id,
            'contract_version', dispute.contract_version,
            'deliverable_id', dispute.deliverable_id,
            'deliverable_title', deliverable.title,
            'deliverable_version', dispute.deliverable_version,
            'reason_code', dispute.reason_code,
            'status', dispute.status,
            'brand_statement', dispute.brand_statement,
            'creator_response', dispute.creator_response,
            'outcome', dispute.outcome,
            'resolution_summary', dispute.resolution_summary,
            'filed_at', dispute.filed_at,
            'creator_response_deadline_at',
              dispute.filed_at + interval '168 hours',
            'responded_at', dispute.responded_at,
            'resolved_at', dispute.resolved_at,
            'my_role', case
              when dispute.creator_user_id = v_actor then 'creator'
              when dispute.brand_filed_by_user_id = v_actor then 'brand_filer'
              else 'brand_reviewer'
            end
          )
        ) order by dispute.filed_at, dispute.id)
        from cosign_private.deal_completion_disputes dispute
        join public.deals deal on deal.id = dispute.deal_id
        join public.deal_deliverables deliverable
          on deliverable.id = dispute.deliverable_id
          and deliverable.deal_id = dispute.deal_id
        where dispute.creator_user_id = v_actor
          or dispute.brand_filed_by_user_id = v_actor
          or exists (
            select 1
            from public.brand_memberships membership
            where membership.workspace_id = deal.brand_workspace_id
              and membership.user_id = v_actor
              and membership.revoked_at is null
              and cosign_private.brand_workspace_member_has_permission(
                deal.brand_workspace_id, v_actor,
                'approve_deliverables', deal.campaign_id
              )
          )
      ), '[]'::jsonb)
    )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v1';
comment on function public.export_my_account_data(uuid) is
  'Returns the existing owner allowlist plus completion-dispute records visible to the requesting deal party, without internal staff identity or staff-only notes.';

commit;

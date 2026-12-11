-- Include a Brand account's own team permissions, campaign assignments, and
-- invitation records in its explicit account-data export. Never include
-- another member's permission rows or private invitation token material.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_brand_team_access_base;
revoke all on function public.export_my_account_data_brand_team_access_base(uuid)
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

  v_export := public.export_my_account_data_brand_team_access_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v3',
    'data', v_data || pg_catalog.jsonb_build_object(
      'my_brand_workspace_access', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'workspace_id', access.workspace_id,
          'can_view_campaigns', access.can_view_campaigns,
          'can_edit_campaigns', access.can_edit_campaigns,
          'can_review_applications', access.can_review_applications,
          'can_approve_deliverables', access.can_approve_deliverables,
          'can_message_creators', access.can_message_creators,
          'can_view_budget', access.can_view_budget,
          'can_manage_spend', access.can_manage_spend,
          'can_invite_members', access.can_invite_members,
          'access_version', access.access_version,
          'updated_at', access.updated_at
        ) order by access.workspace_id)
        from public.brand_workspace_member_access access
        where access.user_id = v_actor
      ), '[]'::jsonb),
      'my_brand_workspace_campaign_assignments', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'workspace_id', assignment.workspace_id,
          'campaign_id', assignment.campaign_id,
          'assigned_at', assignment.assigned_at
        ) order by assignment.workspace_id, assignment.campaign_id)
        from public.brand_workspace_campaign_assignments assignment
        where assignment.user_id = v_actor
      ), '[]'::jsonb),
      'my_brand_workspace_invitations', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'id', invitation.id,
          'workspace_id', invitation.workspace_id,
          'invited_email', invitation.invited_email,
          'role', invitation.role,
          'status', invitation.status,
          'created_at', invitation.created_at,
          'updated_at', invitation.updated_at,
          'expires_at', invitation.expires_at,
          'accepted_at', invitation.accepted_at,
          'my_role', case
            when invitation.invited_by_user_id = v_actor then 'inviter'
            else 'invitee'
          end
        ) order by invitation.created_at, invitation.id)
        from cosign_private.brand_workspace_invitations invitation
        where invitation.invited_by_user_id = v_actor
           or invitation.accepted_by_user_id = v_actor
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
  alter column export_version set default '2026-11-12.v3';
comment on function public.export_my_account_data(uuid) is
  'Returns the owner allowlist plus authorized deal records and the requester’s own Brand team access, campaign assignments, and invitations; other members’ access and invitation tokens are excluded.';

commit;

-- Export the authenticated Creator's own Circle invitations, participation
-- history, and safety reports they submitted. Omit counterpart identities,
-- report subjects, internal event details, and staff review notes.

begin;

alter function public.export_my_account_data(uuid)
  rename to export_my_account_data_circle_history_base;
revoke all on function public.export_my_account_data_circle_history_base(uuid)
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

  v_export := public.export_my_account_data_circle_history_base(p_request_id);
  v_data := coalesce(v_export -> 'data', '{}'::jsonb);

  return v_export || pg_catalog.jsonb_build_object(
    'export_version', '2026-11-12.v6',
    'data', v_data || pg_catalog.jsonb_build_object(
      'creator_circle_invitations', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'invitation_id', invitation.id,
          'circle_id', circle.id,
          'circle_name', circle.name,
          'circle_focus', circle.focus,
          'circle_visibility', circle.visibility,
          'status', invitation.status,
          'my_role', case
            when invitation.invited_by_user_id = v_actor then 'inviter'
            else 'invitee'
          end,
          'created_at', invitation.created_at,
          'updated_at', invitation.updated_at
        ) order by invitation.created_at, invitation.id)
        from cosign_private.creator_circle_invitations invitation
        join public.creator_circles circle on circle.id = invitation.circle_id
        where invitation.invited_by_user_id = v_actor
           or invitation.invited_user_id = v_actor
      ), '[]'::jsonb),
      'creator_circle_membership_history', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'circle_id', event.circle_id,
          'action', event.action,
          'my_role', case
            when event.actor_user_id = v_actor
              and event.target_user_id = v_actor then 'both'
            when event.actor_user_id = v_actor then 'actor'
            else 'target'
          end,
          'occurred_at', event.occurred_at
        ) order by event.occurred_at, event.event_id)
        from cosign_private.creator_circle_membership_events event
        where event.actor_user_id = v_actor
           or (event.target_user_id = v_actor and event.action <> 'reported')
      ), '[]'::jsonb),
      'creator_safety_reports_submitted', coalesce((
        select pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
          'category', report.category,
          'details', report.details,
          'status', report.state,
          'submitted_at', report.created_at,
          'updated_at', report.updated_at
        ) order by report.created_at, report.id)
        from cosign_private.creator_safety_reports report
        where report.reporter_user_id = v_actor
      ), '[]'::jsonb)
    ),
    'exclusions', coalesce(v_export -> 'exclusions', '[]'::jsonb)
      || pg_catalog.jsonb_build_array(
        'Circle invitation exports omit counterpart account identities; Circle history omits other participants’ identities and event details; safety reports include only reports submitted by the account and omit reported-person identity and staff review notes.'
      )
  );
end;
$$;

revoke all on function public.export_my_account_data(uuid)
  from public, anon, authenticated;
grant execute on function public.export_my_account_data(uuid)
  to authenticated;
alter table cosign_private.account_data_export_requests
  alter column export_version set default '2026-11-12.v6';
comment on function public.export_my_account_data(uuid) is
  'Returns the authenticated owner allowlist and authorized deal records, Brand team access, Creator withdrawal history, Partner access, and the requester’s own Circle invitations, membership history, and submitted safety reports. Other account identities, private report targets, staff notes, and internal secrets are excluded.';

commit;

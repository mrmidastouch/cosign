begin;

create function public.get_staff_safety_report_message_evidence(p_report_id uuid)
returns table (report_id uuid, content_kind text, content_id uuid, context_id uuid, body text)
language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := cosign_private.require_staff_capability('creator_safety_reports:review');
begin
  return query
    with report as (
      select r.id, r.content_kind, r.content_id, r.content_context_id, r.target_user_id
      from cosign_private.creator_safety_reports r
      where r.id = p_report_id
    ), messages as (
      select r.*, message.body
      from report r join public.deal_private_messages message
        on r.content_kind = 'deal_message' and message.id = r.content_id
        and message.deal_id = r.content_context_id and message.sender_user_id = r.target_user_id
      union all
      select r.*, message.body
      from report r join public.campaign_room_messages message
        on r.content_kind = 'campaign_message' and message.id = r.content_id
        and message.campaign_id = r.content_context_id and message.sender_user_id = r.target_user_id
      union all
      select r.*, message.body
      from report r join public.creator_friend_messages message
        on r.content_kind = 'friend_message' and message.id = r.content_id
        and message.thread_id = r.content_context_id and message.sender_user_id = r.target_user_id
    ), evidence as (
      select m.id, m.content_kind, m.content_id, m.content_context_id, m.body
      from messages m
      where m.body <> '[Message removed after account deletion]' and pg_catalog.btrim(m.body) <> ''
    ), audit as (
      insert into public.audit_events (actor_user_id, action, subject_type, subject_id, details)
      select v_actor, 'creator_safety_report_message_evidence_read', 'creator_safety_report', evidence.id,
        pg_catalog.jsonb_build_object('kind', evidence.content_kind)
      from evidence returning subject_id
    )
    select evidence.id, evidence.content_kind, evidence.content_id, evidence.content_context_id, evidence.body
    from evidence join audit on audit.subject_id = evidence.id;
end;
$$;

revoke all on function public.get_staff_safety_report_message_evidence(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.get_staff_safety_report_message_evidence(uuid) to authenticated;

commit;
